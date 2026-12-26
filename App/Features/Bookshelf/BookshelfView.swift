import SwiftUI
import UIKit
import SwiftData
import PhotosUI
import UniformTypeIdentifiers

/// 书架分类页签（v0.62.0：全部 / 正在读 / 想读 / 未读 / 已读完 / 弃置，按书的阅读状态分；
/// v0.63.0 加「私密」：私密书架解锁后才出现，只放私密书）
enum ShelfFilter: String, CaseIterable, Identifiable {
    case all, reading, want, unread, finished, abandoned, secret

    /// 平时显示的页签（不含「私密」）
    static let standard: [ShelfFilter] = [.all, .reading, .want, .unread, .finished, .abandoned]

    var id: String { rawValue }
    var name: String {
        switch self {
        case .all: return "全部"
        case .reading: return "正在读"
        case .want: return "想读"
        case .unread: return "未读"
        case .finished: return "已读完"
        case .abandoned: return "弃置"
        case .secret: return "私密"
        }
    }

    var status: BookStatus? {
        switch self {
        case .all, .secret: return nil
        case .reading: return .reading
        case .want: return .want
        case .unread: return .unread
        case .finished: return .finished
        case .abandoned: return .abandoned
        }
    }

    func contains(_ book: Book) -> Bool {
        guard let status else { return true }
        return book.effectiveStatus == status
    }
}

/// 书架上的一格：一本书，或叠成一格的一个系列
enum ShelfEntry: Identifiable {
    case book(Book)
    case series(ShelfSeriesItem)

    var id: UUID {
        switch self {
        case .book(let book): return book.id
        case .series(let item): return item.series.id
        }
    }
}

/// 书架上的一个系列格
struct ShelfSeriesItem {
    let series: ShelfStore.Series
    /// 这个系列在书架上的全部卷（按卷序）
    let volumes: [Book]
    /// 符合当前分类 / 筛选的卷（批量选择时点系列格选中的就是这些）
    let matching: [Book]

    /// 当前卷：正在读的里面最近读的；没有就是第一本没读完的；都读完了是第一卷
    var current: Book {
        let reading = volumes.filter { $0.effectiveStatus == .reading }
        if let recent = reading.max(by: { ($0.lastReadAt ?? .distantPast) < ($1.lastReadAt ?? .distantPast) }) { return recent }
        if let next = volumes.first(where: { $0.effectiveStatus != .finished && $0.effectiveStatus != .abandoned }) { return next }
        return volumes[0]
    }

    /// 封面用的那一卷：系列设了封面卷就用它，否则用当前卷
    var coverBook: Book {
        if let id = series.coverBookID, let book = volumes.first(where: { $0.id == id }) { return book }
        return current
    }

    /// 总进度：各卷进度按章数加权；读完（含手动标为已读完）的卷算 100%，没打开过的算 0
    var progress: Double { Self.progress(of: volumes) }

    static func progress(of volumes: [Book]) -> Double {
        var done = 0.0
        var total = 0.0
        for book in volumes {
            let weight = Double(max(book.chapterCount, 1))
            let value: Double
            if book.effectiveStatus == .finished { value = 1 } else if book.lastReadAt == nil { value = 0 } else { value = min(max(book.progress, 0), 1) }
            done += value * weight
            total += weight
        }
        return total > 0 ? done / total : 0
    }
}

/// 导入、合并之类操作之后依次弹出的提示（一次只弹一个，关掉一个再弹下一个）
enum ShelfPrompt: Identifiable {
    case message(title: String, text: String)
    case duplicates([PreparedBook], imported: [UUID])
    case series(SeriesDetector.Suggestion)

    var id: String {
        switch self {
        case .message(let title, let text): return "m|" + title + text
        case .duplicates(let items, _): return "d|" + items.map(\.id.uuidString).joined()
        case .series(let suggestion): return "s|" + suggestion.id.uuidString
        }
    }
}

struct BookshelfView: View {
    @Environment(\.appTheme) private var appTheme
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    /// 只在点按时读（开书取纸色等），不订阅变化（见 ReaderSettings.shared）
    private var settings: ReaderSettings { .shared }
    @Query private var books: [Book]
    @AppStorage("shelf.gridMode") private var gridMode = false
    /// 列表 / 网格 / 书脊（v0.68.0）。空：沿用旧的 gridMode（升级后保持原来的样子）
    @AppStorage("shelf.viewMode") private var viewModeRaw = ""
    /// 「…」卡片（v0.68.0 改成自己排版的卡片：视图切换 + 常用操作 + 排序二级页）
    @State private var showMoreCard = false
    @State private var morePage: ShelfMorePage = .main
    /// 书脊视图：点中的那本（下面弹出详情卡）
    @State private var spineFocus: UUID?
    /// 书脊视图可用的宽度（量出来的；还没量到时用屏幕宽）
    @State private var spineAreaWidth: CGFloat = 0
    /// 书脊拖动排序（v0.68.4，自定义排序下长按拖）：正在拖的那一格、手指位移、手指位置（书架坐标）
    @State private var spineDragID: UUID?
    @State private var spineDragTranslation: CGSize = .zero
    @State private var spineDragLocation: CGPoint?
    /// 每一格书脊在书架坐标里的位置（拖动时找落点）
    @State private var spineFrames: [UUID: CGRect] = [:]
    @AppStorage(ShelfSpineLayout.scatterKey) private var spineScatter = false
    @AppStorage("shelf.filter") private var filterRaw = ShelfFilter.all.rawValue
    /// 筛选面板：分组（单选，空 = 全部分组）与标签（多选，逗号分隔的 id，同时满足）
    @AppStorage("shelf.filterGroup") private var groupRaw = ""
    @AppStorage("shelf.selectedTags") private var tagsRaw = ""
    @AppStorage("shelf.sort") private var sortRaw = ShelfSort.recent.rawValue
    /// 排序方向是否和默认方向相反（v0.62.0：再点一次同一个排序项切换）
    @AppStorage("shelf.sortReversed") private var sortReversed = false
    @ObservedObject private var router = AppRouter.shared
    @ObservedObject private var shelfStore = ShelfStore.shared
    @ObservedObject private var privacy = PrivateShelf.shared
    /// 第一次把书设为私密时提示一次怎么找回来
    @AppStorage("shelf.privateHintShown") private var privateHintShown = false
    /// v0.64.0：旧版自动起的带章节号的系列名已经改过一次
    @AppStorage("shelf.seriesNameFix064") private var seriesNameFixed = false
    @State private var detailBook: Book?
    @State private var seriesPage: UUID?
    @State private var searchText = ""
    @State private var isImporting = false
    @State private var selecting = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var showGroups = false
    @State private var showTags = false
    @State private var showTrash = false
    @State private var showFilterPanel = false
    @State private var groupTargets: [UUID] = []
    @State private var showNewGroup = false
    @State private var newGroupName = ""
    @State private var tagTargets: ShelfTagTargets?
    @State private var seriesTargets: [UUID] = []
    @State private var showNewSeries = false
    @State private var newSeriesName = ""
    @State private var renamingSeries: UUID?
    @State private var seriesNameDraft = ""
    @State private var confirmBatchDelete = false
    @State private var confirmBatchReset = false
    /// 长按菜单里点了删除的那本书（先确认）
    @State private var pendingDeleteBook: Book?
    /// 长按弹出菜单的那一格（书或系列的 id）
    @State private var menuEntryID: UUID?
    /// 长按菜单里正在看的二级页（阅读状态 / 移到分组 / 系列）；nil = 一级菜单
    @State private var popoverPage: ShelfPopoverPage?
    /// 书的按下时间与长按是否已触发（引用类型：记录按压不引起书架重画）
    @State private var press = ShelfPressTracker()
    @State private var showAddBook = false
    @State private var showWiFiTransfer = false
    /// 随便翻一本（v0.63.0）
    @State private var randomPick: RandomPickRequest?
    /// 标为已读完后弹评分卡的那本书（v0.63.0，只在单本操作时弹）
    @State private var ratingBook: Book?
    @State private var promptQueue: [ShelfPrompt] = []
    @State private var activePrompt: ShelfPrompt?

    /// 「私密」页签现在可用：私密书架开着、已解锁、页签行显示着
    private var showsSecretTab: Bool { privacy.enabled && privacy.unlocked && showsShelfGroups }

    private var filter: ShelfFilter {
        let value = ShelfFilter(rawValue: filterRaw) ?? .all
        return value == .secret && !showsSecretTab ? .all : value
    }
    private var sort: ShelfSort { ShelfSort(rawValue: sortRaw) ?? .recent }
    private var sortAscending: Bool { sort.defaultAscending != sortReversed }

    /// 筛选面板选中的分组（分组被删掉时当作没选）
    private var selectedGroup: UUID? {
        guard let id = UUID(uuidString: groupRaw), shelfStore.groups.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    /// 筛选面板选中的标签（已删除的标签自动剔除）
    private var selectedTags: Set<UUID> {
        let ids = Set(tagsRaw.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
        guard !ids.isEmpty else { return [] }
        return ids.filter { id in shelfStore.tags.contains { $0.id == id } }
    }

    /// 外观主题 › 书架 › 顶部样式（经典主题：分类页签，无搜索框）
    private var showsShelfGroups: Bool { appTheme.isStandard || appTheme.customization.shelfTopStyle.showsGroups }
    private var showsShelfSearch: Bool { !appTheme.isStandard && appTheme.customization.shelfTopStyle.showsSearch }

    /// 正在生效的搜索词：外观主题把书架搜索框关掉后，之前输入的词不再悄悄筛掉书（v0.61.2）
    private var activeSearch: String {
        showsShelfSearch ? searchText.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    /// 生效中的分组、标签条件个数（筛选按钮的角标）。页签行不显示时不筛（v0.61.2 的规则：看不见的条件不悄悄生效）
    private var activePanelFilterCount: Int {
        guard showsShelfGroups else { return 0 }
        return (selectedGroup == nil ? 0 : 1) + selectedTags.count
    }

    static var importTypes: [UTType] {
        var types: [UTType] = [.plainText, .text, .epub, .pdf, .zip]
        for ext in ["txt", "epub", "md", "markdown", "cbz", "mobi", "azw3", "azw", "prc"] {
            if let type = UTType(filenameExtension: ext), !types.contains(type) { types.append(type) }
        }
        return types
    }

    // MARK: 筛选与排序

    /// 分组、标签条件（页签行不显示时不筛）
    private func passesPanel(_ book: Book) -> Bool {
        guard showsShelfGroups else { return true }
        if let group = selectedGroup, shelfStore.group(of: book.id) != group { return false }
        let tags = selectedTags
        if !tags.isEmpty, !tags.isSubset(of: shelfStore.tagIDs(of: book.id)) { return false }
        return true
    }

    private func matchesSearch(_ book: Book, _ query: String) -> Bool {
        if book.title.localizedCaseInsensitiveContains(query) || book.author.localizedCaseInsensitiveContains(query) { return true }
        // v0.62.0：搜索也找标签名
        return shelfStore.tagList(of: book.id).contains { $0.name.localizedCaseInsensitiveContains(query) }
    }

    /// 这个页签用到的书（v0.63.0）：「私密」页签只有私密书；其他页签不含私密书（解锁了也不混进来，私密书只在「私密」页签里）。
    /// 私密书架关掉时全部照常显示；页签行不显示（没有「私密」页签可去）时，解锁后私密书混在书架里
    private func pool(for tab: ShelfFilter) -> [Book] {
        guard privacy.enabled else { return tab == .secret ? [] : books }
        let ids = shelfStore.privateIDs
        if tab == .secret { return ids.isEmpty ? [] : books.filter { ids.contains($0.id) } }
        guard !ids.isEmpty else { return books }
        if privacy.unlocked && !showsShelfGroups { return books }
        return books.filter { !ids.contains($0.id) }
    }

    /// 书架上要显示的格子（已排好序）
    private func makeEntries() -> [ShelfEntry] {
        let tab = showsShelfGroups ? filter : .all
        let books = pool(for: tab)
        let base = books.filter { passesPanel($0) && tab.contains($0) }
        let query = activeSearch
        var entries: [ShelfEntry] = []
        var singles: [Book] = []
        if !query.isEmpty {
            // 搜索时直达卷：命中的卷单独显示（一点就开）；系列名命中时整个系列显示成一格
            var shownSeries = Set<UUID>()
            for series in shelfStore.series where series.name.localizedCaseInsensitiveContains(query) {
                let matching = base.filter { shelfStore.seriesID(of: $0.id) == series.id }
                let volumes = shelfStore.volumes(of: series.id, in: books)
                guard !matching.isEmpty, volumes.count >= 2 else { continue }
                shownSeries.insert(series.id)
                entries.append(.series(ShelfSeriesItem(series: series, volumes: volumes, matching: shelfStore.volumes(of: series.id, in: matching))))
            }
            for book in base where matchesSearch(book, query) {
                if let id = shelfStore.seriesID(of: book.id), shownSeries.contains(id) { continue }
                singles.append(book)
            }
        } else {
            var bySeries: [UUID: [Book]] = [:]
            for book in base {
                if let id = shelfStore.seriesID(of: book.id) { bySeries[id, default: []].append(book) } else { singles.append(book) }
            }
            for (id, matching) in bySeries {
                let volumes = shelfStore.volumes(of: id, in: books)
                if volumes.count >= 2, let series = shelfStore.seriesInfo(id) {
                    entries.append(.series(ShelfSeriesItem(series: series, volumes: volumes, matching: shelfStore.volumes(of: id, in: matching))))
                } else {
                    // 系列在书架上只剩一本（其余在回收站）：按单本显示
                    singles.append(contentsOf: matching)
                }
            }
        }
        entries.append(contentsOf: singles.map { ShelfEntry.book($0) })
        let pinned = shelfStore.pinned
        let ascending = sortAscending
        let manual = sort == .manual ? manualIndex : [:]
        return entries.sorted { a, b in
            let pa = pinned.contains(a.id), pb = pinned.contains(b.id)
            if pa != pb { return pa }
            let result = compare(a, b, manual: manual)
            if result == .orderedSame {
                return title(of: a).localizedStandardCompare(title(of: b)) == .orderedAscending
            }
            return ascending ? result == .orderedAscending : result == .orderedDescending
        }
    }

    private func title(of entry: ShelfEntry) -> String {
        switch entry {
        case .book(let book): return book.title
        case .series(let item): return item.series.name
        }
    }

    private func members(of entry: ShelfEntry) -> [Book] {
        switch entry {
        case .book(let book): return [book]
        case .series(let item): return item.volumes
        }
    }

    /// 自定义排序的位置（排序时每次比较都要用，算一次）
    private var manualIndex: [UUID: Int] {
        Dictionary(shelfStore.manualOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func compare(_ a: ShelfEntry, _ b: ShelfEntry, manual index: [UUID: Int]) -> ComparisonResult {
        func order<T: Comparable>(_ x: T, _ y: T) -> ComparisonResult {
            x < y ? .orderedAscending : (x > y ? .orderedDescending : .orderedSame)
        }
        let ma = members(of: a), mb = members(of: b)
        switch sort {
        case .recent:
            return order(ma.map { $0.lastReadAt ?? $0.addedAt }.max() ?? .distantPast,
                         mb.map { $0.lastReadAt ?? $0.addedAt }.max() ?? .distantPast)
        case .added:
            return order(ma.map(\.addedAt).max() ?? .distantPast, mb.map(\.addedAt).max() ?? .distantPast)
        case .title:
            return title(of: a).localizedStandardCompare(title(of: b))
        case .author:
            let x = ma.first?.author ?? "", y = mb.first?.author ?? ""
            // 没有作者的排在最后（不管升降）
            if x.isEmpty != y.isEmpty { return x.isEmpty == sortAscending ? .orderedDescending : .orderedAscending }
            return x.localizedStandardCompare(y)
        case .progress:
            return order(progress(of: a), progress(of: b))
        case .wordCount:
            return order(ma.reduce(0) { $0 + max($1.wordCount, 0) }, mb.reduce(0) { $0 + max($1.wordCount, 0) })
        case .fileSize:
            return order(ma.reduce(0) { $0 + max($1.fileSize, 0) }, mb.reduce(0) { $0 + max($1.fileSize, 0) })
        case .manual:
            // 自定义：按拖出来的顺序；不在顺序里的（新导入的）排在最前，之间按导入时间从新到旧
            let x = index[a.id], y = index[b.id]
            switch (x, y) {
            case let (x?, y?): return order(x, y)
            case (nil, _?): return .orderedAscending
            case (_?, nil): return .orderedDescending
            case (nil, nil):
                return order(mb.map(\.addedAt).max() ?? .distantPast, ma.map(\.addedAt).max() ?? .distantPast)
            }
        case .rating:
            let x = Self.rating(of: ma), y = Self.rating(of: mb)
            // 没评分的排在最后（不管升降）
            if (x == 0) != (y == 0) { return (x == 0) == sortAscending ? .orderedDescending : .orderedAscending }
            return order(x, y)
        }
    }

    /// 评分排序用：单本是它的星数；系列是评过分的卷的平均分（一卷都没评为 0）
    private static func rating(of members: [Book]) -> Double {
        let rated = members.map(\.stars).filter { $0 > 0 }
        guard !rated.isEmpty else { return 0 }
        return Double(rated.reduce(0, +)) / Double(rated.count)
    }

    private func progress(of entry: ShelfEntry) -> Double {
        switch entry {
        case .book(let book): return book.progress
        case .series(let item): return item.progress
        }
    }

    /// 格子里看得见的书（批量选择只在这些里选）
    private func visibleBookIDs(_ entries: [ShelfEntry]) -> Set<UUID> {
        var ids = Set<UUID>()
        for entry in entries {
            switch entry {
            case .book(let book): ids.insert(book.id)
            case .series(let item): ids.formUnion(item.matching.map(\.id))
            }
        }
        return ids
    }

    /// 页签上的计数：在分组、标签条件之内数（私密书只算在「私密」页签里）
    private func counts() -> [ShelfFilter: Int] {
        var result: [ShelfFilter: Int] = [:]
        if showsSecretTab { result[.secret] = pool(for: .secret).filter { passesPanel($0) }.count }
        for book in pool(for: .all) where passesPanel(book) {
            result[.all, default: 0] += 1
            switch book.effectiveStatus {
            case .reading: result[.reading, default: 0] += 1
            case .want: result[.want, default: 0] += 1
            case .unread: result[.unread, default: 0] += 1
            case .finished: result[.finished, default: 0] += 1
            case .abandoned: result[.abandoned, default: 0] += 1
            }
        }
        return result
    }

    // MARK: 页面

    var body: some View {
        NavigationStack { ThemePageContainer(scope: .shelf) {
            shelfRoot
        } }
        .onOpenURL { url in importFiles([url]) }
        // 批量选择时换了分类、筛选或搜索：看不见的书从选择里去掉，免得「删除」把屏幕上看不到的书也一起删了（v0.61.2）
        .onChange(of: filterRaw) { _, _ in pruneSelection() }
        .onChange(of: groupRaw) { _, _ in pruneSelection() }
        .onChange(of: tagsRaw) { _, _ in pruneSelection() }
        .onChange(of: searchText) { _, _ in pruneSelection() }
        // 私密书架重新隐藏（退后台、满 5 分钟、手动）或关掉：离开「私密」页签，收起这些书的详情页和菜单
        .onChange(of: showsSecretTab) { _, shows in
            if !shows, filterRaw == ShelfFilter.secret.rawValue { filterRaw = ShelfFilter.all.rawValue }
        }
        .onChange(of: privacy.hiding) { _, hiding in
            if hiding { privateDidHide() }
        }
        .onAppear {
            migrateLegacyFilter()
            fixLegacySeriesNames()
        }
        // 存量书的字数后台补算（v0.62.0）
        .task(id: books.count) { WordCountBackfill.run(context: context) }
    }

    /// 书架主体（拆成几段，免得一整串修饰符让编译器类型检查超时）
    private var shelfRoot: some View {
        let entries: [ShelfEntry] = books.isEmpty ? [] : makeEntries()
        let main = mainContent(entries)
        let sheeted = main
            .modifier(ShelfSheets(showAddBook: $showAddBook, showWiFiTransfer: $showWiFiTransfer, showGroups: $showGroups,
                                  showTags: $showTags, showTrash: $showTrash, showFilterPanel: $showFilterPanel,
                                  tagTargets: $tagTargets, groupRaw: $groupRaw, tagsRaw: $tagsRaw,
                                  secretTab: showsShelfGroups && filter == .secret,
                                  presentImporter: presentImporter, importFiles: importFiles, showError: showError))
        return extrasLayer(promptLayer(confirmLayer(alertLayer(sheeted), entries: entries)))
    }

    /// v0.63.0：随便翻一本、评分卡
    private func extrasLayer<V: View>(_ content: V) -> some View {
        content
            .sheet(item: $randomPick) { request in
                RandomBookSheet(candidates: request.candidates) { book in
                    randomPick = nil
                    // 等抽书卡收起后再翻书（从书架上这本书的格子翻开；格子不在屏幕上时从屏幕中间翻开）
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { open(book) }
                }
                .presentationDetents([.height(470), .large])
                .presentationDragIndicator(.visible)
                .glassSheetBackground()
            }
            .sheet(item: $ratingBook) { book in
                BookRatingSheet(book: book, afterFinishing: true)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .glassSheetBackground()
            }
    }

    private func mainContent(_ entries: [ShelfEntry]) -> some View {
        Group {
            if books.isEmpty {
                ContentUnavailableView {
                    Label("书架空空", systemImage: "books.vertical")
                } description: {
                    Text("从「文件」导入 TXT、EPUB、MOBI/AZW3、PDF、Markdown 或漫画 CBZ")
                } actions: {
                    Button("导入书籍") { presentImporter() }
                        .glassProminentButtonStyle()
                }
            } else {
                shelf(entries)
            }
        }
        // 「书架」两个字和右上角按钮在同一行（v0.62.0）：不用大标题，标题放在导航栏左侧
        .navigationTitle("书架")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $detailBook) { book in
            BookDetailView(book: book).hidesRootTabBar()
        }
        .navigationDestination(item: $seriesPage) { id in
            SeriesDetailView(seriesID: id).hidesRootTabBar()
        }
        .overlay {
            if isImporting {
                ProgressView("正在导入…")
                    .padding(.horizontal, 28)
                    .padding(.vertical, 20)
                    .glassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
        }
        .toolbar { toolbarContent(entries) }
        .safeAreaInset(edge: .bottom) {
            if selecting { batchBar(entries) }
        }
    }

    private func alertLayer<V: View>(_ content: V) -> some View {
        content
            .alert("新建分组", isPresented: $showNewGroup) {
                TextField("分组名称", text: $newGroupName)
                Button("取消", role: .cancel) { newGroupName = "" }
                Button("创建") {
                    let targets = groupTargets
                    if let group = shelfStore.addGroup(newGroupName), !targets.isEmpty {
                        shelfStore.setGroup(group.id, for: targets)
                        if selecting { endSelecting() }
                    }
                    newGroupName = ""
                }
            }
            .alert("合并为系列", isPresented: $showNewSeries) {
                TextField("系列名称", text: $newSeriesName)
                Button("取消", role: .cancel) { newSeriesName = "" }
                Button("合并") {
                    let ordered = SeriesDetector.ordered(books.filter { seriesTargets.contains($0.id) })
                    shelfStore.createSeries(named: newSeriesName, books: ordered.map(\.id))
                    newSeriesName = ""
                    if selecting { endSelecting() }
                }
            } message: {
                Text("同名的系列已经有了就并进那个系列。系列在书架上叠成一格，解散系列不会删书。")
            }
            .alert("重命名系列", isPresented: Binding(get: { renamingSeries != nil }, set: { if !$0 { renamingSeries = nil } })) {
                TextField("系列名称", text: $seriesNameDraft)
                Button("取消", role: .cancel) {}
                Button("保存") { if let id = renamingSeries { shelfStore.renameSeries(id, to: seriesNameDraft) } }
            }
    }

    private func confirmLayer<V: View>(_ content: V, entries: [ShelfEntry]) -> some View {
        content
            .confirmationDialog("删除选中的 \(selectedIDs.count) 本书？", isPresented: $confirmBatchDelete, titleVisibility: .visible) {
                Button("移到回收站", role: .destructive) {
                    let ids = selectedIDs.intersection(visibleBookIDs(entries))
                    deleteBooks(books.filter { ids.contains($0.id) })
                    endSelecting()
                }
            } message: {
                Text("书会先放进回收站，书籍文件、书签和笔记保留 30 天，可以在「我的 › 回收站」恢复。")
            }
            .confirmationDialog("重置选中的 \(selectedIDs.count) 本书的进度？", isPresented: $confirmBatchReset, titleVisibility: .visible) {
                Button("重置进度", role: .destructive) {
                    let ids = selectedIDs.intersection(visibleBookIDs(entries))
                    for book in books where ids.contains(book.id) { BookActions.resetProgress(book) }
                    try? context.save()
                    endSelecting()
                }
            } message: {
                Text("回到第一页、变成未读，阅读状态回到自动。书签、笔记和阅读时长都保留。")
            }
            .confirmationDialog("删除《\(pendingDeleteBook?.title ?? "")》？",
                                isPresented: Binding(get: { pendingDeleteBook != nil }, set: { if !$0 { pendingDeleteBook = nil } }),
                                titleVisibility: .visible) {
                Button("移到回收站", role: .destructive) {
                    if let book = pendingDeleteBook { deleteBooks([book]) }
                    pendingDeleteBook = nil
                }
                Button("取消", role: .cancel) { pendingDeleteBook = nil }
            } message: {
                Text("书会先放进回收站，书籍文件、书签和笔记保留 30 天，可以在「我的 › 回收站」恢复。")
            }
    }

    private func promptLayer<V: View>(_ content: V) -> some View {
        content
            .alert(activePromptTitle, isPresented: Binding(get: { activePrompt != nil }, set: { if !$0 { finishPrompt() } }),
                   presenting: activePrompt) { prompt in
                promptButtons(prompt)
            } message: { prompt in
                Text(promptMessage(prompt))
            }
    }

    /// v0.61 以前把选中的分组存在 shelf.filter（"group:<id>"）：挪到筛选面板的分组里，页签回到「全部」
    private func migrateLegacyFilter() {
        if filterRaw.hasPrefix("group:") {
            groupRaw = String(filterRaw.dropFirst(6))
            filterRaw = ShelfFilter.all.rawValue
        } else if ShelfFilter(rawValue: filterRaw) == nil || filterRaw == ShelfFilter.secret.rawValue {
            // 「私密」页签不跨启动保留（启动时私密书架总是锁着的）
            filterRaw = ShelfFilter.all.rawValue
        }
        // 失效的标签从保存的选择里去掉
        let valid = selectedTags
        let stored = Set(tagsRaw.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
        if stored != valid { tagsRaw = valid.map(\.uuidString).sorted().joined(separator: ",") }
        if !groupRaw.isEmpty, selectedGroup == nil { groupRaw = "" }
    }

    /// v0.64.0（第 4 条「系列格显示第几章」）：旧版把「某书第1-100章」合并成系列时默认名是「某书第」、
    /// 「某书 第1章」整个书名就是系列名。和旧版默认名一模一样的系列名改成新规则去掉章节号后的名字；
    /// 用户自己起过的名字（和默认名不一样）不动。只跑一次（书还没读出来时不算）
    private func fixLegacySeriesNames() {
        guard !seriesNameFixed, !books.isEmpty else { return }
        seriesNameFixed = true
        for series in shelfStore.series {
            for title in shelfStore.volumes(of: series.id, in: books).map(\.title)
            where SeriesDetector.legacyDefaultBase(title) == series.name {
                let parsed = SeriesDetector.parse(title)
                if parsed.volume != nil, !parsed.base.isEmpty, parsed.base != series.name {
                    shelfStore.renameSeries(series.id, to: parsed.base)
                }
                break
            }
        }
    }

    // MARK: 顶部

    @ToolbarContentBuilder
    private func toolbarContent(_ entries: [ShelfEntry]) -> some ToolbarContent {
        if selecting {
            ToolbarItem(placement: .topBarLeading) {
                let visible = visibleBookIDs(entries)
                Button(!visible.isEmpty && visible.isSubset(of: selectedIDs) ? "全不选" : "全选") {
                    if !visible.isEmpty && visible.isSubset(of: selectedIDs) { selectedIDs = [] } else { selectedIDs = visible }
                }
            }
            ToolbarItem(placement: .principal) {
                Text(selectedIDs.isEmpty ? "选择书籍" : "已选 \(selectedIDs.count) 本")
                    .font(.themed(.headline))
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("完成") { endSelecting() }.fontWeight(.semibold)
            }
        } else {
            titleItem
            // 导航栏中间不再显示居中的小标题（标题在左侧）
            ToolbarItem(placement: .principal) {
                Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
            }
            trailingButtons
        }
    }

    /// 「…」在前、「+」在后，各自一颗玻璃。
    /// v0.63.1（B5）：iOS 26 上不用导航栏自带的 44pt 玻璃底，改画直径 40 的玻璃圆、图标 18，点按区仍是 44×44（HeaderCircleIcon）
    @ToolbarContentBuilder
    private var trailingButtons: some ToolbarContent {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            // v0.64.0（B）：两颗圆放在同一个导航栏按钮里横排，圆和圆之间正好 12pt（四页共用 PageHeader 的尺寸）
            // v0.64.1：整组按量出来的位置挪到和筛选圆、底部搜索圆同一条右边线（HeaderTrailingGroup）
            ToolbarItem(placement: .topBarTrailing) {
                HeaderTrailingGroup {
                    moreMenu(glass: true)
                    addMenu(glass: true)
                }
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarTrailing) { moreMenu(glass: false) }
            ToolbarItem(placement: .topBarTrailing) { addMenu(glass: false) }
        }
        #else
        ToolbarItem(placement: .topBarTrailing) { moreMenu(glass: false) }
        ToolbarItem(placement: .topBarTrailing) { addMenu(glass: false) }
        #endif
    }

    /// v0.65.0：「+」「…」改用 App 自己的弹出卡片（PopoverMenu），不用 SwiftUI Menu——
    /// iOS 26 的 Menu 按下时会把按钮拎起来变成一块系统液态玻璃，不管界面效果选的是透明还是毛玻璃都一样，
    /// 选透明时点「…」就冒出一块玻璃。弹出卡片的底跟随界面效果，三种模式各自一致
    private func addMenu(glass: Bool) -> some View {
        PopoverMenu(items: [
            PopoverMenuItem(title: "从本地导入", icon: "folder", afterDismiss: true) { showAddBook = true },
            PopoverMenuItem(title: "电脑传书", icon: "desktopcomputer", afterDismiss: true) { showWiFiTransfer = true }
        ]) {
            HeaderCircleIcon(symbol: "plus", glass: glass)
        }
        .accessibilityLabel("添加书籍")
    }

    /// 左侧「书架」标题：和右侧按钮同一行、垂直居中；iOS 26 不给它套玻璃底
    @ToolbarContentBuilder
    private var titleItem: some ToolbarContent {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .topBarLeading) { shelfTitle }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarLeading) { shelfTitle }
        }
        #else
        ToolbarItem(placement: .topBarLeading) { shelfTitle }
        #endif
    }

    /// 长按「书架」：验证后显示私密书（已解锁时长按 = 重新隐藏）。解锁期间标题旁有一把打开的锁
    private var shelfTitle: some View {
        HStack(spacing: 6) {
            // v0.64.0（B）：四页同一个标题字号（PageHeader，28pt 粗体）
            Text("书架")
                .font(PageHeader.titleFont)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
            if privacy.enabled && privacy.unlocked {
                Image(systemName: "lock.open.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("私密书已显示")
            }
        }
        .foregroundStyle(.primary)
        .fixedSize()
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.5) {
            guard privacy.enabled else { return }
            togglePrivateShelf()
        }
        .accessibilityAddTraits(.isHeader)
    }

    private func moreMenu(glass: Bool) -> some View {
        Button {
            morePage = .main
            showMoreCard = true
        } label: {
            HeaderCircleIcon(symbol: "ellipsis", glass: glass)
        }
        .buttonStyle(.plain)
        .anchoredCard(isPresented: $showMoreCard) {
            ShelfMoreCard(viewMode: viewModeBinding,
                          page: $morePage,
                          sort: sort,
                          ascending: sortAscending,
                          privacyEnabled: privacy.enabled,
                          privacyUnlocked: privacy.unlocked,
                          action: moreAction)
        }
        .accessibilityLabel("更多")
    }

    private var viewMode: ShelfViewMode {
        ShelfViewMode(rawValue: viewModeRaw) ?? (gridMode ? .grid : .list)
    }

    private var viewModeBinding: Binding<ShelfViewMode> {
        Binding(get: { viewMode }, set: { mode in
            withAnimation(.easeInOut(duration: 0.22)) {
                viewModeRaw = mode.rawValue
                // 旧键一起写：降级回旧版本时网格 / 列表照旧
                gridMode = mode == .grid
            }
        })
    }

    /// 「…」卡片里的操作：会弹出新页面的，先收起卡片再弹（系统不让同时弹两个）
    private func moreAction(_ action: ShelfMoreAction) {
        let later: (@escaping () -> Void) -> Void = { work in
            showMoreCard = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { work() }
        }
        switch action {
        case .select:
            showMoreCard = false
            spineFocus = nil
            withAnimation { selecting = true }
        case .random:
            later { startRandomPick() }
        case .privateShelf:
            later { togglePrivateShelf() }
        case .trash:
            later { showTrash = true }
        case .groupsAndTags:
            later { showFilterPanel = true }
        case .sort(let item):
            if item == sort {
                sortReversed.toggle()
            } else {
                sortRaw = item.rawValue
                sortReversed = false
            }
            showMoreCard = false
        }
    }

    /// 书架主体：标题（导航栏）→ 搜索框 → 分类页签 → 书格（v0.63.0 去掉了继续阅读卡组，最近读的书就是「最近阅读」排序的第一本）
    private func shelf(_ entries: [ShelfEntry]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if showsShelfSearch {
                    shelfSearchField
                        .padding(.horizontal, 16)
                }
                if showsShelfGroups {
                    tabsRow
                }
                if entries.isEmpty {
                    // 提示在下面的 overlay 里居中显示
                    EmptyView()
                } else if viewMode == .spine {
                    spineView(entries)
                } else if viewMode == .grid {
                    gridView(entries)
                        .padding(.horizontal, 16)
                } else {
                    listView(entries)
                        .padding(.horizontal, 16)
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        // v0.64.0（A3）：空分类的提示放在内容区正中（以前紧贴页签下面、下半屏全空）
        .overlay {
            if entries.isEmpty { ShelfEmptyState(text: emptyText, icon: emptyIcon) }
        }
    }

    private var emptyIcon: String {
        if !activeSearch.isEmpty { return "magnifyingglass" }
        if showsShelfGroups && filter == .secret { return "lock" }
        return "books.vertical"
    }

    private var emptyText: String {
        if !activeSearch.isEmpty { return "没有找到相关的书" }
        if showsShelfGroups && filter == .secret { return "还没有私密书。长按一本书，选「设为私密」" }
        return "这个分类里还没有书"
    }

    private var shelfSearchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索书名、作者或标签", text: $searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .glassPanel(in: Capsule())
    }

    /// 分类页签行：文字页签横滑，右侧固定一个筛选按钮（分组、标签）
    private var tabsRow: some View {
        let counts = counts()
        let tint = ThemeTint.fill(appTheme)
        let tabs: [ShelfFilter] = showsSecretTab ? ShelfFilter.standard + [ShelfFilter.secret] : ShelfFilter.standard
        return HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) {
                    ForEach(tabs) { item in
                        let selected = item == filter
                        let count = counts[item] ?? 0
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) { filterRaw = item.rawValue }
                        } label: {
                            VStack(spacing: 3) {
                                HStack(alignment: .firstTextBaseline, spacing: 3) {
                                    // 先放一份加粗的占位，选中加粗时宽度不变、旁边的页签不跳
                                    ZStack {
                                        Text(item.name).font(.themed(.subheadline).weight(.semibold)).hidden()
                                        Text(item.name).font(.themed(.subheadline).weight(selected ? .semibold : .regular))
                                    }
                                    // v0.63.1（B4）：「全部」不显示计数（和书架上看到的一样多，重复），其余页签照旧
                                    if count > 0, item != .all {
                                        Text("\(count)")
                                            .font(.themed(.caption2).monospacedDigit())
                                            .opacity(selected ? 0.85 : 0.7)
                                    }
                                }
                                .foregroundStyle(selected ? tint : Color.secondary)
                                Circle()
                                    .fill(tint)
                                    .frame(width: 3, height: 3)
                                    .opacity(selected ? 1 : 0)
                            }
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            .contentMargins(.horizontal, 16, for: .scrollContent)
            // v0.64.0（A1）：筛选圆和导航栏的「…」「+」同直径（40）、同一条右边线（v0.64.1 起是顶栏的圆对齐到这里）
            filterButton(tint: tint)
                .padding(.trailing, PageHeader.inlineTrailing)
        }
    }

    private func filterButton(tint: Color) -> some View {
        let count = activePanelFilterCount
        return Button {
            showFilterPanel = true
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.system(size: PageHeader.iconSize - 1, weight: .semibold))
                .foregroundStyle(count > 0 ? ThemeTint.onFill(appTheme) : Color.primary)
                .frame(width: PageHeader.buttonSize, height: PageHeader.buttonSize)
                .background {
                    Circle().fill(tint).opacity(count > 0 ? 1 : 0)
                }
                .glassPanel(in: Circle())
                .overlay(alignment: .topTrailing) {
                    if count > 0 {
                        Text("\(count)")
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(ThemeTint.onFill(appTheme))
                            .padding(.horizontal, 4)
                            .frame(minWidth: 16, minHeight: 16)
                            .background(Capsule().fill(tint))
                            .overlay(Capsule().strokeBorder(Color(uiColor: .systemBackground), lineWidth: 1.5))
                            .offset(x: 5, y: -4)
                    }
                }
                .frame(width: PageHeader.hitSize, height: PageHeader.hitSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count > 0 ? "筛选，已选 \(count) 项" : "筛选")
    }

    private func gridView(_ entries: [ShelfEntry]) -> some View {
        LazyVGrid(columns: ShelfGridLayout.columns(appTheme), alignment: .leading, spacing: ShelfGridLayout.spacing) {
            ForEach(entries) { entry in
                shelfItem(entry) {
                    Group {
                        switch entry {
                        case .book(let book): BookGridCell(book: book)
                        case .series(let item): SeriesGridCell(item: item)
                        }
                    }
                    .frame(maxWidth: ShelfGridLayout.coverMaxWidth(appTheme))
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .topTrailing) { selectionMark(entry).padding(6) }
                    .overlay(alignment: .topLeading) { pinMark(entry).padding(4) }
                }
            }
        }
        .padding(.top, 2)
    }

    private func listView(_ entries: [ShelfEntry]) -> some View {
        LazyVStack(spacing: 12) {
            ForEach(entries) { entry in
                shelfItem(entry) {
                    Group {
                        switch entry {
                        case .book(let book): BookListCard(book: book)
                        case .series(let item): SeriesListCard(item: item)
                        }
                    }
                    .overlay(alignment: .trailing) { selectionMark(entry).padding(.trailing, 14) }
                    .overlay(alignment: .topLeading) { pinMark(entry).padding(6) }
                }
            }
        }
    }

    // MARK: 书脊（v0.68.0）

    private func spineView(_ entries: [ShelfEntry]) -> some View {
        let available = spineAreaWidth > 0 ? spineAreaWidth : UIScreen.main.bounds.width
        let scatter = spineScatter
        let poses = shelfStore.poses
        let rows = ShelfSpineLayout.rows(entries, width: available - 32) { entry in
            guard case .book(let book) = entry else { return .upright }
            return poses[book.id] ?? (scatter ? ShelfSpineLayout.autoPose(book) : .upright)
        }
        let focus = selecting ? nil : spineFocus
        let visibleIDs = entries.map(\.id)
        return LazyVStack(alignment: .leading, spacing: 26) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .bottom, spacing: ShelfSpineLayout.gap) {
                        ForEach(row) { slot in
                            Group {
                                switch slot {
                                case .single(let entry, let pose):
                                    spineEntry(entry, pose: pose, visible: visibleIDs)
                                case .pile(let books):
                                    // 一摞平躺的书：第一本在最下面
                                    VStack(alignment: .leading, spacing: ShelfSpineLayout.gap) {
                                        ForEach(Array(books.reversed())) { book in
                                            spineEntry(.book(book), pose: .flat, visible: visibleIDs)
                                        }
                                    }
                                }
                            }
                            .zIndex(slot.entries.contains { $0.id == spineDragID } ? 2
                                    : (slot.entries.contains { $0.id == focus } ? 1 : 0))
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, ShelfSpineLayout.inset)
                    .padding(.top, 16)
                    ShelfPlank()
                    if !selecting, let book = focusedBook(in: row) {
                        SpineCaption(book: book)
                            .padding(.top, 8)
                            .transition(.opacity)
                    }
                }
                // 点这一层的空白处（书之间、隔板、书名那行）：把抽出来的书放回去。
                // 手势挂在整层上，书自己的轻点优先；v0.68.3 挂在背景上，被隔板挡住了点不到
                .contentShape(Rectangle())
                .onTapGesture { putBackSpine() }
            }
            // 书架下面的空白也能点
            Color.clear
                .frame(height: 220)
                .contentShape(Rectangle())
                .onTapGesture { putBackSpine() }
        }
        .coordinateSpace(name: Self.spineSpace)
        .onPreferenceChange(SpineFramesKey.self) { frames in
            MainActor.assumeIsolated {
                if spineFrames != frames { spineFrames = frames }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { spineAreaWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, width in spineAreaWidth = width }
            }
        }
    }

    /// 书脊视图里的一本书 / 一个系列：轻点、长按（自定义排序下还能拖），并登记位置
    @ViewBuilder
    private func spineEntry(_ entry: ShelfEntry, pose: SpinePose, visible: [UUID]) -> some View {
        Group {
            if sort == .manual && !selecting {
                spineDragItem(entry, visible: visible) { spineCell(entry, pose: pose) }
            } else {
                shelfItem(entry) { spineCell(entry, pose: pose) }
            }
        }
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: SpineFramesKey.self,
                                       value: [entry.id: proxy.frame(in: .named(Self.spineSpace))])
            }
        }
    }

    @ViewBuilder
    private func spineCell(_ entry: ShelfEntry, pose: SpinePose) -> some View {
        Group {
            switch entry {
            case .book(let book): SpineBookView(book: book, out: spineFocus == book.id && !selecting, pose: pose)
            case .series(let item): SeriesSpineView(item: item)
            }
        }
        .overlay(alignment: .bottom) { selectionMark(entry).scaleEffect(0.8).padding(.bottom, 4) }
        .overlay(alignment: .top) { pinMark(entry).scaleEffect(0.85).offset(y: -10) }
    }

    private static let spineSpace = "spineShelf"

    private func putBackSpine() {
        guard spineFocus != nil else { return }
        withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { spineFocus = nil }
    }

    /// 拖动时的落点：手指下（或离手指最近）的那一格，落在它左半边插到它前面，右半边插到它后面
    private var dropSlot: (id: UUID, before: Bool)? {
        guard let location = spineDragLocation else { return nil }
        return dropSlot(at: location)
    }

    private func dropSlot(at location: CGPoint) -> (id: UUID, before: Bool)? {
        guard let dragging = spineDragID else { return nil }
        var best: (id: UUID, frame: CGRect, distance: CGFloat)?
        for (id, frame) in spineFrames where id != dragging {
            let band = frame.insetBy(dx: -ShelfSpineLayout.gap, dy: -24)
            let dx = location.x < band.minX ? band.minX - location.x : (location.x > band.maxX ? location.x - band.maxX : 0)
            let dy = location.y < band.minY ? band.minY - location.y : (location.y > band.maxY ? location.y - band.maxY : 0)
            let distance = dx + dy * 3
            if best == nil || distance < best!.distance { best = (id, frame, distance) }
        }
        guard let best, best.distance < 80 else { return nil }
        return (best.id, location.x < best.frame.midX)
    }

    /// 自定义排序下的一格：轻点同 shelfItem；长按不动松手弹菜单；长按后拖动换位置
    private func spineDragItem<Label: View>(_ entry: ShelfEntry, visible: [UUID], @ViewBuilder label: () -> Label) -> some View {
        let id = entry.id
        let dragging = spineDragID == id
        return label()
            .scaleEffect(dragging ? 1.06 : 1, anchor: .bottom)
            .shadow(color: .black.opacity(dragging ? 0.25 : 0), radius: dragging ? 8 : 0, y: dragging ? 6 : 0)
            .offset(dragging ? spineDragTranslation : .zero)
            .contentShape(Rectangle())
            .onTapGesture { tap(entry) }
            .gesture(
                LongPressGesture(minimumDuration: 0.4)
                    .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.spineSpace)))
                    .onChanged { value in
                        guard case .second(true, let drag) = value else { return }
                        if spineDragID != id {
                            press.longPressFired = id
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                spineFocus = nil
                                spineDragID = id
                            }
                            spineDragTranslation = .zero
                            spineDragLocation = nil
                            press.lastDropKey = nil
                        }
                        if let drag {
                            spineDragTranslation = drag.translation
                            spineDragLocation = drag.location
                            // 落点换了轻震一下（v0.68.5 去掉了拖动时的绿色竖线）
                            let key = dropSlot(at: drag.location).map { $0.id.uuidString + ($0.before ? "<" : ">") }
                            if key != press.lastDropKey {
                                if key != nil { UISelectionFeedbackGenerator().selectionChanged() }
                                press.lastDropKey = key
                            }
                        }
                    }
                    .onEnded { value in
                        let slot = dropSlot
                        var moved: CGFloat = 0
                        if case .second(true, let drag) = value, let drag {
                            moved = hypot(drag.translation.width, drag.translation.height)
                        }
                        let wasDragging = spineDragID == id
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
                            if wasDragging, moved >= 8, let slot {
                                moveSpine(id, to: slot.id, before: slot.before, visible: visible)
                            }
                            spineDragID = nil
                            spineDragTranslation = .zero
                            spineDragLocation = nil
                        }
                        if wasDragging, moved < 8 {
                            // 长按没动：和别的视图一样弹出菜单
                            popoverPage = nil
                            menuEntryID = id
                        }
                        // 松手时可能还会触发一次轻点，挡一下再放开
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            if press.longPressFired == id { press.longPressFired = nil }
                        }
                    }
            )
            .anchoredCard(isPresented: Binding(get: { menuEntryID == id },
                                               set: { if !$0, menuEntryID == id { menuEntryID = nil } })) {
                switch entry {
                case .book(let book): bookPopover(book)
                case .series(let item): seriesPopover(item)
                }
            }
    }

    /// 把 moving 挪到 target 前 / 后，写回自定义顺序。只重排这一页看得见的几格，别的页签里的书位置不动
    private func moveSpine(_ moving: UUID, to target: UUID, before: Bool, visible: [UUID]) {
        guard moving != target, visible.contains(moving) else { return }
        var moved = visible.filter { $0 != moving }
        guard let index = moved.firstIndex(of: target) else { return }
        moved.insert(moving, at: before ? index : index + 1)
        // 反向排序时屏幕上的顺序是倒过来的
        var shown = visible
        if !sortAscending {
            shown.reverse()
            moved.reverse()
        }
        let known = Set(shelfStore.manualOrder)
        // 还没进顺序的（新书）原来排在最前
        var global = shown.filter { !known.contains($0) } + shelfStore.manualOrder
        let shownSet = Set(shown)
        let slots = global.indices.filter { shownSet.contains(global[$0]) }
        guard slots.count == moved.count else { return }
        for (offset, slot) in slots.enumerated() { global[slot] = moved[offset] }
        shelfStore.setManualOrder(global)
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func focusedBook(in row: [ShelfSpineSlot]) -> Book? {
        guard let focus = spineFocus else { return nil }
        for entry in row.flatMap(\.entries) {
            if case .book(let book) = entry, book.id == focus { return book }
        }
        return nil
    }

    // MARK: 轻点、长按

    /// 一格：轻点打开（批量管理时轻点选中）；长按在下方弹出菜单（不放大、不遮住封面）。
    /// 不用 Menu / contextMenu 包住封面：它们会把封面放进系统的预览层，开书动画就找不到封面在屏幕上的位置。
    private func shelfItem<Label: View>(_ entry: ShelfEntry, @ViewBuilder label: () -> Label) -> some View {
        let id = entry.id
        return label()
            .contentShape(Rectangle())
            .onTapGesture { tap(entry) }
            .onLongPressGesture(minimumDuration: 0.4, perform: {
                guard !selecting else { return }
                press.longPressFired = id
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                popoverPage = nil
                menuEntryID = id
            }, onPressingChanged: { pressing in
                if pressing {
                    press.began = CACurrentMediaTime()
                    press.longPressFired = nil
                } else {
                    press.ended = CACurrentMediaTime()
                }
            })
            // v0.64.2：不用 SwiftUI 的 .popover（左上角有一个指向封面的箭头，用户截图 IMG_1373），
            // 改成和其他弹出卡片一样的无箭头圆角卡片（anchoredCard），放在封面下方，下面放不下放上方
            .anchoredCard(isPresented: Binding(get: { menuEntryID == id },
                                               set: { if !$0, menuEntryID == id { menuEntryID = nil } })) {
                switch entry {
                case .book(let book): bookPopover(book)
                case .series(let item): seriesPopover(item)
                }
            }
    }

    private func tap(_ entry: ShelfEntry) {
        // v0.61.2：长按只弹菜单，永远不开书。菜单开着时轻点只收起菜单；这次按下触发过长按、或按住超过 0.35 秒都不算轻点
        if menuEntryID != nil {
            menuEntryID = nil
            return
        }
        if press.longPressFired != nil { return }
        if press.began > 0 {
            let end = press.ended >= press.began ? press.ended : CACurrentMediaTime()
            if end - press.began > 0.35 { return }
        }
        switch entry {
        case .book(let book):
            guard selecting else {
                // 书脊视图：第一次点把书转出来（露出部分封面），再点一次才开书
                if viewMode == .spine, spineFocus != book.id {
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { spineFocus = book.id }
                    return
                }
                open(book)
                return
            }
            if selectedIDs.contains(book.id) { selectedIDs.remove(book.id) } else { selectedIDs.insert(book.id) }
        case .series(let item):
            guard selecting else {
                seriesPage = item.series.id
                return
            }
            // 批量选择时点系列格：选中 / 取消这一格里看得见的全部卷
            let ids = Set(item.matching.map(\.id))
            if ids.isSubset(of: selectedIDs) { selectedIDs.subtract(ids) } else { selectedIDs.formUnion(ids) }
        }
    }

    /// 长按菜单（弹出层）：先收起菜单再执行，避免弹出层还在时删书或跳转。
    /// v0.63.1：「阅读状态」「移到分组」「加入系列」不再用 SwiftUI 的 Menu 套在弹出层里——iOS 26 的 Menu 收起子菜单时，
    /// 把那一行留在一块玻璃泡里（录屏 19:32 里「加入系列」那一行收起后外面多一圈玻璃、整行带一层底色）。
    /// 现在点这三行在弹出层里换成二级页，左上角「返回」回到一级菜单，全程不经过系统菜单
    private func bookPopover(_ book: Book) -> some View {
        Group {
            switch popoverPage {
            case .status?:
                popoverSubpage("阅读状态") { statusRows(book) }
            case .group?:
                popoverSubpage("分组") { groupRows(book.id) }
            case .series?:
                popoverSubpage(shelfStore.seriesID(of: book.id) == nil ? "加入系列" : "系列") { seriesRows(book) }
            case .pose?:
                popoverSubpage("摆放") { poseRows(book) }
            case nil:
                bookPopoverMain(book)
            }
        }
        .frame(width: 240)
    }

    /// v0.64.1 整理：去掉和详情页重复的「换封面」（换封面、恢复原封面都在详情页右上角）；
    /// 「分组」「系列」「标签」三行挨在一起，右边直接写出这本书现在在哪个分组 / 系列、有哪些标签，不用点进去才知道
    private func bookPopoverMain(_ book: Book) -> some View {
        let pinned = shelfStore.pinned.contains(book.id)
        let inSeries = shelfStore.seriesID(of: book.id).flatMap { shelfStore.seriesInfo($0) }
        let groupName = shelfStore.group(of: book.id).flatMap { id in shelfStore.groups.first { $0.id == id }?.name }
        return VStack(spacing: 0) {
            popoverRow("书籍详情", icon: "info.circle", subtitle: "换封面等") { detailBook = book }
            Divider()
            popoverRow(pinned ? "取消置顶" : "置顶", icon: pinned ? "pin.slash" : "pin") { shelfStore.togglePin(book.id) }
            Divider()
            popoverPageRow("阅读状态", icon: book.effectiveStatus.icon, value: book.effectiveStatus.name, page: .status)
            Divider()
            popoverPageRow("分组", icon: "folder", value: groupName ?? "未分组", page: .group)
            Divider()
            popoverPageRow("系列", icon: "square.stack", value: inSeries?.name ?? "无", page: .series)
            Divider()
            popoverRow("标签", icon: "tag", subtitle: tagSummary(book.id)) { tagTargets = ShelfTagTargets(ids: [book.id]) }
            Divider()
            if viewMode == .spine {
                // 书脊视图里：竖立 / 斜靠 / 平躺（v0.68.5）
                popoverPageRow("摆放", icon: "books.vertical", value: shelfStore.poses[book.id]?.name ?? "跟随书架", page: .pose)
                Divider()
            }
            if privacy.enabled {
                let isPrivate = shelfStore.isPrivate(book.id)
                popoverRow(isPrivate ? "取消私密" : "设为私密", icon: isPrivate ? "lock.open" : "lock") {
                    setPrivate(!isPrivate, [book.id])
                }
                Divider()
            }
            popoverRow("删除", icon: "trash", role: .destructive) {
                // 弹出层收起后再弹确认（popoverRow 已经等了 0.3 秒，再多等一点，免得和弹出层的收起动画撞上）
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { pendingDeleteBook = book }
            }
        }
    }

    /// 一级菜单里通往二级页的一行（右边一个箭头）
    private func popoverPageRow(_ title: String, icon: String, value: String?, page: ShelfPopoverPage) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) { popoverPage = page }
        } label: {
            popoverLabel(title, icon: icon, trailing: "chevron.right", value: value)
                .foregroundStyle(Color.primary)
        }
        .buttonStyle(.plain)
    }

    /// 二级页：顶上一行「‹ 标题」点了回到一级菜单，下面是选项
    private func popoverSubpage<Rows: View>(_ title: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { popoverPage = nil }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold))
                    Text(title).font(.themed(.body).weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                }
                .foregroundStyle(Color.primary)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回，\(title)")
            Divider()
            rows()
        }
    }

    /// 二级页「摆放」：跟随书架（错落摆放开着时自动摆）或指定一种
    @ViewBuilder
    private func poseRows(_ book: Book) -> some View {
        let current = shelfStore.poses[book.id]
        popoverRow(spineScatter ? "跟随书架（错落摆放）" : "跟随书架（竖立）", icon: current == nil ? "checkmark" : "books.vertical") {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { shelfStore.setPose(nil, for: book.id) }
        }
        ForEach(SpinePose.allCases) { pose in
            Divider()
            popoverRow(pose.name, icon: current == pose ? "checkmark" : pose.icon) {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                    spineFocus = nil
                    shelfStore.setPose(pose, for: book.id)
                }
            }
        }
    }

    /// 二级页「阅读状态」：标为已读完、这本书还没评分时，菜单收起后弹评分卡
    @ViewBuilder
    private func statusRows(_ book: Book) -> some View {
        ForEach(BookStatus.manualCases) { status in
            popoverRow(status.name, icon: book.manualStatus == status ? "checkmark" : status.icon) {
                BookActions.setStatus(book, status)
                if status == .finished, book.stars == 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { ratingBook = book }
                }
            }
            Divider()
        }
        popoverRow(book.manualStatus == nil ? "自动（按进度：\(book.autoStatus.name)）" : "自动（按阅读进度）",
                   icon: book.manualStatus == nil ? "checkmark" : "wand.and.stars") {
            BookActions.setStatus(book, nil)
        }
    }

    /// 标签行右边的小字：没有标签写「无」，一两个写名字，多了写前两个和总数
    private func tagSummary(_ id: UUID) -> String {
        let names = shelfStore.tagList(of: id).map(\.name)
        switch names.count {
        case 0: return "无"
        case 1, 2: return names.joined(separator: "、")
        default: return names.prefix(2).joined(separator: "、") + " 等 \(names.count) 个"
        }
    }

    /// 二级页里的选项多了（分组、系列很多）在固定高度里滚动，弹出层不会长出屏幕（v0.64.1）
    @ViewBuilder
    private func popoverList<Rows: View>(count: Int, @ViewBuilder rows: () -> Rows) -> some View {
        if count > 6 {
            ScrollView { VStack(spacing: 0) { rows() } }
                .frame(height: 6 * 46)
        } else {
            rows()
        }
    }

    /// 二级页「分组」（一本书只在一个分组里；分组像文件夹，标签可以有很多个）
    @ViewBuilder
    private func groupRows(_ id: UUID) -> some View {
        let current = shelfStore.group(of: id)
        popoverList(count: shelfStore.groups.count + 1) {
            popoverRow("不分组", icon: current == nil ? "checkmark" : "tray") { shelfStore.setGroup(nil, for: [id]) }
            ForEach(shelfStore.groups) { group in
                Divider()
                popoverRow(group.name, icon: current == group.id ? "checkmark" : "folder") { shelfStore.setGroup(group.id, for: [id]) }
            }
        }
        Divider()
        popoverRow("新建分组…", icon: "folder.badge.plus") {
            groupTargets = [id]
            // 弹出层收起后再弹输入框
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { showNewGroup = true }
        }
    }

    /// 二级页「加入系列」/「系列」。v0.64.1：所在的系列打勾排在最前（点它打开系列页），其他系列写「移到」；
    /// 私密书架锁着时，只有私密书的系列不列出来（系列名也算书的信息）
    @ViewBuilder
    private func seriesRows(_ book: Book) -> some View {
        let current = shelfStore.seriesID(of: book.id)
        let others = otherSeries(for: book, excluding: current)
        if let current, let info = shelfStore.seriesInfo(current) {
            popoverRow(info.name, icon: "checkmark", subtitle: "打开系列") { seriesPage = current }
            Divider()
            popoverRow("移出系列", icon: "rectangle.stack.badge.minus") {
                withAnimation { shelfStore.removeFromSeries([book.id]) }
            }
            Divider()
        }
        popoverList(count: others.count) {
            ForEach(others) { series in
                popoverRow(current == nil ? series.name : "移到「\(series.name)」", icon: "square.stack") {
                    withAnimation { shelfStore.addToSeries(series.id, books: [book.id]) }
                }
                Divider()
            }
        }
        popoverRow("新建系列…", icon: "plus.square.on.square") {
            seriesTargets = [book.id]
            newSeriesName = SeriesDetector.defaultName(for: [book.title])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { showNewSeries = true }
        }
    }

    /// 可以加入 / 移到的其他系列：私密书架锁着（或这本书不是私密书）时，不列只含私密书的系列
    private func otherSeries(for book: Book, excluding current: UUID?) -> [ShelfStore.Series] {
        let candidates = shelfStore.series.filter { $0.id != current }
        guard privacy.enabled, !shelfStore.privateIDs.isEmpty else { return candidates }
        if privacy.unlocked && shelfStore.isPrivate(book.id) { return candidates }
        let hidden = shelfStore.privateIDs
        return candidates.filter { series in
            shelfStore.memberIDs(of: series.id).contains { !hidden.contains($0) }
        }
    }

    private func seriesPopover(_ item: ShelfSeriesItem) -> some View {
        let pinned = shelfStore.pinned.contains(item.series.id)
        let current = item.current
        return VStack(spacing: 0) {
            popoverRow("继续阅读", icon: "book", subtitle: current.title) { open(current, slot: "cell") }
            Divider()
            popoverRow("打开系列", icon: "square.stack") { seriesPage = item.series.id }
            Divider()
            popoverRow("重命名", icon: "pencil") {
                seriesNameDraft = item.series.name
                renamingSeries = item.series.id
            }
            Divider()
            popoverRow(pinned ? "取消置顶" : "置顶", icon: pinned ? "pin.slash" : "pin") { shelfStore.togglePin(item.series.id) }
            Divider()
            popoverRow("解散系列", icon: "rectangle.stack.badge.minus", role: .destructive) {
                withAnimation { shelfStore.dissolveSeries(item.series.id) }
            }
        }
        .frame(width: 240)
    }

    private func popoverRow(_ title: String, icon: String, subtitle: String? = nil, role: ButtonRole? = nil,
                            action: @escaping () -> Void) -> some View {
        Button(role: role) {
            menuEntryID = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { action() }
        } label: {
            popoverLabel(title, icon: icon, trailing: nil, value: subtitle)
                .foregroundStyle(role == .destructive ? Color.red : Color.primary)
        }
        .buttonStyle(.plain)
    }

    private func popoverLabel(_ title: String, icon: String, trailing: String?, value: String? = nil) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 16)).frame(width: 22)
            // 右边的小字（书名、标签名）再长也先保住这一行自己的名字
            Text(title).font(.themed(.body)).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 4)
            if let value {
                Text(value).font(.themed(.footnote)).foregroundStyle(.secondary).lineLimit(1)
            }
            if let trailing {
                Image(systemName: trailing).font(.themed(.caption).weight(.semibold)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    // MARK: 批量

    private func pruneSelection() {
        guard selecting, !selectedIDs.isEmpty else { return }
        selectedIDs = selectedIDs.intersection(visibleBookIDs(makeEntries()))
    }

    private func endSelecting() {
        withAnimation {
            selecting = false
            selectedIDs = []
        }
    }

    @ViewBuilder
    private func selectionMark(_ entry: ShelfEntry) -> some View {
        if selecting {
            let ids: [UUID] = {
                switch entry {
                case .book(let book): return [book.id]
                case .series(let item): return item.matching.map(\.id)
                }
            }()
            let chosen = ids.filter { selectedIDs.contains($0) }.count
            let all = !ids.isEmpty && chosen == ids.count
            let some = chosen > 0 && !all
            Image(systemName: all ? "checkmark.circle.fill" : (some ? "minus.circle.fill" : "circle"))
                .font(.system(size: 22, weight: .semibold))
                .symbolRenderingMode(.palette)
                .foregroundStyle(all || some ? Color.white : Color.secondary, all || some ? Color.accentColor : Color.clear)
                .background(Circle().fill(.ultraThinMaterial).padding(2))
        }
    }

    @ViewBuilder
    private func pinMark(_ entry: ShelfEntry) -> some View {
        if shelfStore.pinned.contains(entry.id) && !selecting {
            Image(systemName: "pin.fill")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(ThemeTint.onFill(appTheme))
                .padding(5)
                .background(Circle().fill(ThemeTint.fill(appTheme)))
        }
    }

    private func batchBar(_ entries: [ShelfEntry]) -> some View {
        let ids = Array(selectedIDs.intersection(visibleBookIDs(entries)))
        let targets = books.filter { ids.contains($0.id) }
        return HStack(spacing: 0) {
            Button {
                tagTargets = ShelfTagTargets(ids: ids)
            } label: {
                batchItem("标签", icon: "tag")
            }
            // v0.63.1：底栏的「状态」「分组」「更多」改用 App 自己的弹出卡片（PopoverMenu），
            // 不用 SwiftUI Menu：iOS 26 收起 Menu 时会把按钮留在一块玻璃泡里（和长按菜单「加入系列」那一行同一个问题）
            PopoverMenu(items: batchStatusItems(targets)) {
                batchItem("状态", icon: "book")
            }
            PopoverMenu(items: batchGroupItems(ids)) {
                batchItem("分组", icon: "folder")
            }
            PopoverMenu(items: batchMoreItems(ids, targets: targets)) {
                batchItem("更多", icon: "ellipsis.circle")
            }
            Button(role: .destructive) {
                confirmBatchDelete = true
            } label: {
                batchItem("删除", icon: "trash").foregroundStyle(.red)
            }
        }
        .buttonStyle(.plain)
        .disabled(ids.isEmpty)
        .padding(.vertical, 10)
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    /// 批量「状态」：改完结束批量选择（批量不弹评分卡）
    private func batchStatusItems(_ targets: [Book]) -> [PopoverMenuItem] {
        var items = BookStatus.manualCases.map { status in
            PopoverMenuItem(title: status.name, icon: status.icon, afterDismiss: true) {
                for book in targets { BookActions.setStatus(book, status) }
                endSelecting()
            }
        }
        items.append(PopoverMenuItem(title: "自动（按阅读进度）", icon: "wand.and.stars", afterDismiss: true) {
            for book in targets { BookActions.setStatus(book, nil) }
            endSelecting()
        })
        return items
    }

    /// 批量「分组」
    private func batchGroupItems(_ ids: [UUID]) -> [PopoverMenuItem] {
        var items = [PopoverMenuItem(title: "不分组", icon: "tray", afterDismiss: true) {
            shelfStore.setGroup(nil, for: ids)
            endSelecting()
        }]
        for group in shelfStore.groups {
            items.append(PopoverMenuItem(title: group.name, icon: "folder", afterDismiss: true) {
                shelfStore.setGroup(group.id, for: ids)
                endSelecting()
            })
        }
        items.append(PopoverMenuItem(title: "新建分组…", icon: "folder.badge.plus", afterDismiss: true) {
            groupTargets = ids
            showNewGroup = true
        })
        return items
    }

    /// 批量「更多」：合并为系列（选了两本以上才有）、移出系列、置顶、私密、重置进度
    private func batchMoreItems(_ ids: [UUID], targets: [Book]) -> [PopoverMenuItem] {
        var items: [PopoverMenuItem] = []
        if ids.count >= 2 {
            items.append(PopoverMenuItem(title: "合并为系列…", icon: "square.stack", afterDismiss: true) {
                seriesTargets = ids
                newSeriesName = SeriesDetector.defaultName(for: SeriesDetector.ordered(targets).map(\.title))
                showNewSeries = true
            })
        }
        if ids.contains(where: { shelfStore.seriesID(of: $0) != nil }) {
            items.append(PopoverMenuItem(title: "移出系列", icon: "rectangle.stack.badge.minus", afterDismiss: true) {
                shelfStore.removeFromSeries(ids)
                endSelecting()
            })
        }
        items.append(PopoverMenuItem(title: "置顶", icon: "pin", afterDismiss: true) {
            shelfStore.setPinned(true, for: ids)
            endSelecting()
        })
        items.append(PopoverMenuItem(title: "取消置顶", icon: "pin.slash", afterDismiss: true) {
            shelfStore.setPinned(false, for: ids)
            endSelecting()
        })
        if privacy.enabled {
            items.append(PopoverMenuItem(title: "设为私密", icon: "lock", afterDismiss: true) {
                setPrivate(true, ids)
                endSelecting()
            })
            if ids.contains(where: { shelfStore.isPrivate($0) }) {
                items.append(PopoverMenuItem(title: "取消私密", icon: "lock.open", afterDismiss: true) {
                    setPrivate(false, ids)
                    endSelecting()
                })
            }
        }
        items.append(PopoverMenuItem(title: "重置进度…", icon: "arrow.counterclockwise", destructive: true, afterDismiss: true) {
            confirmBatchReset = true
        })
        return items
    }

    private func batchItem(_ title: String, icon: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 18))
            Text(title).font(.themed(.caption))
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
    }

    // MARK: 打开、导入、删除

    private func presentImporter() {
        DocumentPicker.shared.present(types: Self.importTypes, allowsMultiple: true) { urls in
            importFiles(urls)
        }
    }

    private func open(_ book: Book, slot: String = "cell") {
        router.open(book, paperColor: settings.paperColor(for: colorScheme), slot: slot)
        // 书脊视图：开书后把抽出来的书放回原位（等翻开动画取完位置再放，合上时落回书架上的原位）
        if spineFocus != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { spineFocus = nil }
        }
    }

    // MARK: 私密书架、随便翻一本（v0.63.0）

    private func togglePrivateShelf() {
        guard privacy.enabled else { return }
        if privacy.unlocked {
            privacy.lock()
            return
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        privacy.unlock { ok, message in
            if ok {
                menuEntryID = nil
                if showsShelfGroups { withAnimation(.easeInOut(duration: 0.18)) { filterRaw = ShelfFilter.secret.rawValue } }
            } else if let message {
                showAlert(message, title: "没有解锁")
            }
        }
    }

    private func setPrivate(_ on: Bool, _ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        withAnimation { shelfStore.setPrivate(on, for: ids) }
        if on, privacy.hiding, !privateHintShown {
            privateHintShown = true
            showAlert("设为私密的书不再出现在书架、搜索、笔记和统计里。长按左上角「书架」（或「…」菜单里的「私密书架」）验证后，在「私密」页签里能找到它。",
                      title: "已设为私密")
        }
    }

    /// 私密书重新藏起来了：收起它们的菜单、评分卡，选择里去掉它们（详情页自己退出，见 DismissWhenPrivateHides）
    private func privateDidHide() {
        let ids = shelfStore.privateIDs
        if let id = menuEntryID, ids.contains(id) { menuEntryID = nil }
        if let book = ratingBook, ids.contains(book.id) { ratingBook = nil }
        pruneSelection()
    }

    /// 从未读、想读的书里抽一本（只抽看得见的书；抽书不改阅读状态）
    private func startRandomPick() {
        let candidates = privacy.visible(books).filter { $0.effectiveStatus == .unread || $0.effectiveStatus == .want }
        guard !candidates.isEmpty else {
            showAlert("书架上没有未读或想读的书。", title: "没有可抽的书")
            return
        }
        randomPick = RandomPickRequest(candidates: candidates)
    }

    private func deleteBooks(_ targets: [Book]) {
        var failed = 0
        for book in targets where !BookActions.delete(book, context: context) { failed += 1 }
        if failed > 0 { showAlert("有 \(failed) 本书没能放进回收站（存储空间不足？），书还在书架上。", title: "删除失败") }
    }

    private func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty, !isImporting else { return }
        isImporting = true
        Task { @MainActor in
            // 等文件选择器完全收起，再做导入与弹窗
            try? await Task.sleep(nanoseconds: 350_000_000)
            var failures: [String] = []
            var imported: [UUID] = []
            var duplicates: [PreparedBook] = []
            // 查重（v0.62.0）：书名相同、文件大小也相同的当作已在书架（同一批里重复选的也算）
            let existing = (try? context.fetch(FetchDescriptor<Book>())) ?? []
            var known = Set(existing.map { Self.duplicateKey(title: $0.title, size: $0.fileSize) })
            for url in urls {
                do {
                    let prepared = try await BookImporter.prepare(url)
                    let key = Self.duplicateKey(title: prepared.title, size: prepared.fileSize)
                    if known.contains(key) {
                        duplicates.append(prepared)
                    } else {
                        BookImporter.insert(prepared, into: context)
                        imported.append(prepared.id)
                        known.insert(key)
                    }
                } catch {
                    failures.append("\(url.lastPathComponent)：\(error.localizedDescription)")
                }
            }
            try? context.save()
            isImporting = false
            if !failures.isEmpty { enqueue(.message(title: "导入失败", text: failures.joined(separator: "\n"))) }
            if !duplicates.isEmpty {
                enqueue(.duplicates(duplicates, imported: imported))
            } else {
                afterImport(imported)
            }
        }
    }

    private static func duplicateKey(title: String, size: Int) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() + "|" + String(size)
    }

    /// 导入完成：补算字数，检查有没有能合并的系列（只提示，可以忽略）
    private func afterImport(_ imported: [UUID]) {
        guard !imported.isEmpty else { return }
        WordCountBackfill.run(context: context)
        // 私密书不参与系列提示（提示里会出现书名）
        let hidden = shelfStore.privateIDs
        let all = ((try? context.fetch(FetchDescriptor<Book>())) ?? books).filter { !hidden.contains($0.id) }
        for suggestion in SeriesDetector.suggestions(newIDs: Set(imported), books: all) {
            enqueue(.series(suggestion))
        }
    }

    private func showError(_ message: String) {
        showAlert(message, title: "导入失败")
    }

    private func showAlert(_ message: String, title: String) {
        enqueue(.message(title: title, text: message))
    }

    // MARK: 提示队列

    private func enqueue(_ prompt: ShelfPrompt) {
        promptQueue.append(prompt)
        showNextPrompt(after: 0.3)
    }

    private func finishPrompt() {
        activePrompt = nil
        showNextPrompt(after: 0.4)
    }

    private func showNextPrompt(after delay: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard activePrompt == nil, !promptQueue.isEmpty else { return }
            activePrompt = promptQueue.removeFirst()
        }
    }

    private var activePromptTitle: String {
        switch activePrompt {
        case .message(let title, _)?: return title
        case .duplicates(let items, _)?: return items.count == 1 ? "这本书已在书架上" : "\(items.count) 本书已在书架上"
        case .series?: return "合并成系列？"
        case nil: return ""
        }
    }

    private func promptMessage(_ prompt: ShelfPrompt) -> String {
        switch prompt {
        case .message(_, let text):
            return text
        case .duplicates(let items, _):
            let names = items.prefix(5).map { "《\($0.title)》" }.joined(separator: "、")
            return names + (items.count > 5 ? " 等" : "") + "\n书名和文件大小都和书架上的一样。"
        case .series(let suggestion):
            return "《\(suggestion.name)》等 \(suggestion.bookIDs.count) 本书看起来是同一系列，合并后在书架上叠成一格（可以随时解散，书不会删除）。"
        }
    }

    @ViewBuilder
    private func promptButtons(_ prompt: ShelfPrompt) -> some View {
        switch prompt {
        case .message:
            Button("好", role: .cancel) {}
        case .duplicates(let items, let imported):
            Button("跳过", role: .cancel) {
                // 已经解析出来的文件删掉，不留残留
                for item in items { BookStorage.delete(id: item.id) }
                afterImport(imported)
            }
            Button("仍然导入") {
                for item in items { BookImporter.insert(item, into: context) }
                try? context.save()
                afterImport(imported + items.map(\.id))
            }
        case .series(let suggestion):
            Button("忽略", role: .cancel) {}
            Button("合并") {
                withAnimation { _ = shelfStore.createSeries(named: suggestion.name, books: suggestion.bookIDs) }
            }
        }
    }
}

/// 书架上的几个弹出页（拆出来，书架主体的修饰符链短一些）
private struct ShelfSheets: ViewModifier {
    @Binding var showAddBook: Bool
    @Binding var showWiFiTransfer: Bool
    @Binding var showGroups: Bool
    @Binding var showTags: Bool
    @Binding var showTrash: Bool
    @Binding var showFilterPanel: Bool
    @Binding var tagTargets: ShelfTagTargets?
    @Binding var groupRaw: String
    @Binding var tagsRaw: String
    let secretTab: Bool
    let presentImporter: () -> Void
    let importFiles: ([URL]) -> Void
    let showError: (String) -> Void

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $showAddBook) {
                AddBookSheet(
                    onPickFiles: {
                        showAddBook = false
                        Task { @MainActor in
                            // 等「添加书籍」收起后再弹文件选择器
                            try? await Task.sleep(nanoseconds: 450_000_000)
                            presentImporter()
                        }
                    },
                    onPickFolder: {
                        showAddBook = false
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 450_000_000)
                            DocumentPicker.shared.presentFolder { folder in
                                Task { @MainActor in
                                    let urls = await Task.detached { FolderImport.collectBooks(in: folder) }.value
                                    if urls.isEmpty {
                                        showError("这个文件夹里没有找到支持的书籍文件。")
                                    } else {
                                        importFiles(urls)
                                    }
                                }
                            }
                        }
                    },
                    onImport: { urls in
                        showAddBook = false
                        importFiles(urls)
                    })
                    .presentationDetents([.medium, .large])
                    .glassSheetBackground()
            }
            .sheet(isPresented: $showWiFiTransfer) {
                NavigationStack {
                    WiFiTransferView()
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("完成") { showWiFiTransfer = false }.fontWeight(.semibold)
                            }
                        }
                }
                .glassSheetBackground()
            }
            .sheet(isPresented: $showGroups) {
                NavigationStack { ShelfGroupsList(closable: true) }
                    .presentationDetents([.medium, .large])
                    .glassSheetBackground()
            }
            .sheet(isPresented: $showTags) {
                NavigationStack { ShelfTagsList(closable: true) }
                    .presentationDetents([.medium, .large])
                    .glassSheetBackground()
            }
            .sheet(isPresented: $showTrash) {
                NavigationStack {
                    TrashView()
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("完成") { showTrash = false }.fontWeight(.semibold)
                            }
                        }
                }
                .glassSheetBackground()
            }
            .sheet(isPresented: $showFilterPanel) {
                ShelfFilterPanel(groupRaw: $groupRaw, tagsRaw: $tagsRaw, secretTab: secretTab)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .glassSheetBackground()
            }
            .sheet(item: $tagTargets) { targets in
                ShelfTagPicker(targets: targets.ids)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .glassSheetBackground()
            }
    }
}

/// 随便翻一本：抽书的范围（打开抽书卡时定下来）
struct RandomPickRequest: Identifiable {
    let id = UUID()
    let candidates: [Book]
}

/// 要打标签的书（弹出标签多选用）
struct ShelfTagTargets: Identifiable {
    let id = UUID()
    let ids: [UUID]
}

/// 书架空分类 / 搜不到时的提示（v0.64.0，A3）：图标 + 一行字，放在内容区正中
private struct ShelfEmptyState: View {
    let text: String
    let icon: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(.tertiary)
            Text(text)
                .font(.themed(.subheadline))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}

/// 长按菜单的二级页（v0.63.1）
enum ShelfPopoverPage {
    case status, group, series, pose
}

/// 书架上一次按压的时间（轻点和长按区分用）
final class ShelfPressTracker {
    var began: CFTimeInterval = 0
    var ended: CFTimeInterval = 0
    var longPressFired: UUID?
    /// 书脊拖动时上一次的落点（落点变了轻震一下）
    var lastDropKey: String?
}


/// 书脊视图里每一格的位置（拖动排序找落点用）
private struct SpineFramesKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}
