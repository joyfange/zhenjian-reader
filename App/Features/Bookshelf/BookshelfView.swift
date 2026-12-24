import SwiftUI
import UIKit
import SwiftData
import UniformTypeIdentifiers

/// 书架分类
enum ShelfFilter: String, CaseIterable, Identifiable {
    case reading, unread, finished, all

    var id: String { rawValue }
    var name: String {
        switch self {
        case .reading: return "正在读"
        case .unread: return "未读"
        case .finished: return "已读完"
        case .all: return "全部"
        }
    }

    func contains(_ book: Book) -> Bool {
        switch self {
        case .reading: return book.lastReadAt != nil && book.progress < 0.995
        case .unread: return book.lastReadAt == nil
        case .finished: return book.lastReadAt != nil && book.progress >= 0.995
        case .all: return true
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
    @AppStorage("shelf.filter") private var filterRaw = ShelfFilter.all.rawValue
    @ObservedObject private var router = AppRouter.shared
    @State private var detailBook: Book?
    @State private var errorMessage: String?
    @State private var searchText = ""
    @State private var isImporting = false
    @ObservedObject private var shelfStore = ShelfStore.shared
    @AppStorage("shelf.sort") private var sortRaw = ShelfSort.recent.rawValue
    @State private var selecting = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var showGroups = false
    @State private var groupTargets: [UUID] = []
    @State private var showNewGroup = false
    @State private var newGroupName = ""
    @State private var confirmBatchDelete = false
    /// 长按菜单里点了删除的那本书（先确认，v0.61.1：以前点了直接删掉书籍文件和笔记）
    @State private var pendingDeleteBook: Book?
    /// 长按弹出菜单的那本书
    @State private var menuBookID: UUID?
    /// 书的按下时间与长按是否已触发（引用类型：记录按压不引起书架重画）
    @State private var press = ShelfPressTracker()
    @State private var showAddBook = false
    @State private var showWiFiTransfer = false

    private var filter: ShelfFilter { ShelfFilter(rawValue: filterRaw) ?? .all }
    private var sort: ShelfSort { ShelfSort(rawValue: sortRaw) ?? .recent }

    /// 选中的分组（filterRaw 为 "group:<id>"）
    private var selectedGroup: UUID? {
        guard filterRaw.hasPrefix("group:") else { return nil }
        let id = UUID(uuidString: String(filterRaw.dropFirst(6)))
        return shelfStore.groups.contains(where: { $0.id == id }) ? id : nil
    }

    private var sortedBooks: [Book] {
        let pinned = shelfStore.pinned
        return books.sorted { a, b in
            let pa = pinned.contains(a.id), pb = pinned.contains(b.id)
            if pa != pb { return pa }
            switch sort {
            case .recent: return (a.lastReadAt ?? a.addedAt) > (b.lastReadAt ?? b.addedAt)
            case .added: return a.addedAt > b.addedAt
            case .title: return a.title.localizedStandardCompare(b.title) == .orderedAscending
            case .progress: return a.progress > b.progress
            }
        }
    }

    /// 正在生效的搜索词：外观主题把书架搜索框关掉后，之前输入的词不再悄悄筛掉书（v0.61.2）
    private var activeSearch: String {
        showsShelfSearch ? searchText.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    private var shownBooks: [Book] {
        let filtered: [Book]
        if !showsShelfGroups {
            // 外观主题把分组胶囊关掉时，之前选的「未读」「已读完」或某个分组还存着：以前书架照样按它筛，
            // 又没有胶囊可以改回来，看起来像书不见了。胶囊不显示时一律显示全部（v0.61.2）
            filtered = sortedBooks
        } else if let group = selectedGroup {
            filtered = sortedBooks.filter { shelfStore.group(of: $0.id) == group }
        } else {
            filtered = sortedBooks.filter { filter.contains($0) }
        }
        let query = activeSearch
        guard !query.isEmpty else { return filtered }
        return filtered.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.author.localizedCaseInsensitiveContains(query)
        }
    }

    private var recentBook: Book? {
        books.filter { $0.lastReadAt != nil }.max { ($0.lastReadAt ?? .distantPast) < ($1.lastReadAt ?? .distantPast) }
    }

    static var importTypes: [UTType] {
        var types: [UTType] = [.plainText, .text, .epub, .pdf, .zip]
        for ext in ["txt", "epub", "md", "markdown", "cbz", "mobi", "azw3", "azw", "prc"] {
            if let type = UTType(filenameExtension: ext), !types.contains(type) { types.append(type) }
        }
        return types
    }

    var body: some View {
        NavigationStack { ThemePageContainer(scope: .shelf) {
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
                    shelf
                }
            }
            .navigationTitle("书架")
            .navigationDestination(item: $detailBook) { book in
                BookDetailView(book: book).hidesRootTabBar()
            }
            .overlay {
                if isImporting {
                    ProgressView("正在导入…")
                        .padding(.horizontal, 28)
                        .padding(.vertical, 20)
                        .glassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                }
            }
            .toolbar {
                if selecting {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(selectedIDs.count == shownBooks.count && !shownBooks.isEmpty ? "全不选" : "全选") {
                            if selectedIDs.count == shownBooks.count { selectedIDs = [] } else { selectedIDs = Set(shownBooks.map(\.id)) }
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("完成") { endSelecting() }.fontWeight(.semibold)
                    }
                } else {
                    // 和 主流阅读软件 一样：「…」在前、「+」在后，各自一颗玻璃（iOS 26 用 ToolbarSpacer 拆开自动合并）
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button {
                                withAnimation { selecting = true }
                            } label: { Label("选择", systemImage: "checkmark.circle") }
                            Button { showGroups = true } label: { Label("管理分组", systemImage: "folder") }
                            Divider()
                            Picker("布局", selection: Binding(get: { gridMode }, set: { value in
                                withAnimation(.easeInOut(duration: 0.2)) { gridMode = value }
                            })) {
                                Label("列表", systemImage: "list.bullet").tag(false)
                                Label("网格", systemImage: "square.grid.2x2").tag(true)
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                            Divider()
                            Picker("排序", selection: $sortRaw) {
                                ForEach(ShelfSort.allCases) { Text($0.name).tag($0.rawValue) }
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .accessibilityLabel("更多")
                    }
                    #if compiler(>=6.2)
                    if #available(iOS 26.0, *) {
                        ToolbarSpacer(.fixed, placement: .topBarTrailing)
                    }
                    #endif
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button {
                                showAddBook = true
                            } label: { Label("从本地导入", systemImage: "folder") }
                            Button {
                                showWiFiTransfer = true
                            } label: { Label("电脑传书", systemImage: "desktopcomputer") }
                        } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel("添加书籍")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if selecting { batchBar }
            }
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
                ShelfGroupsView()
                    .presentationDetents([.medium, .large])
                    .glassSheetBackground()
            }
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
            .confirmationDialog("删除选中的 \(selectedIDs.count) 本书？", isPresented: $confirmBatchDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    for book in books where selectedIDs.contains(book.id) { delete(book) }
                    endSelecting()
                }
            } message: {
                Text("书籍文件、书签和笔记都会删除。")
            }
            .confirmationDialog("删除《\(pendingDeleteBook?.title ?? "")》？",
                                isPresented: Binding(get: { pendingDeleteBook != nil }, set: { if !$0 { pendingDeleteBook = nil } }),
                                titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    if let book = pendingDeleteBook { delete(book) }
                    pendingDeleteBook = nil
                }
                Button("取消", role: .cancel) { pendingDeleteBook = nil }
            } message: {
                Text("书籍文件、书签和笔记都会删除，无法恢复。")
            }
        } }
        .onOpenURL { url in importFiles([url]) }
        // 批量选择时换了分类或搜索：看不见的书从选择里去掉，免得「删除」把屏幕上看不到的书也一起删了（v0.61.2）
        .onChange(of: filterRaw) { _, _ in pruneSelection() }
        .onChange(of: searchText) { _, _ in pruneSelection() }
        .alert("导入失败", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var shelf: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if showsShelfSearch {
                    shelfSearchField
                }
                if activeSearch.isEmpty, let recent = recentBook {
                    ContinueReadingCard(book: recent) { open(recent, slot: "continue") }
                }
                if showsShelfGroups {
                    filterBar
                }
                if shownBooks.isEmpty {
                    Text(activeSearch.isEmpty ? "这个分类里还没有书" : "没有找到相关的书")
                        .font(.themed(.subheadline))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                } else if gridMode {
                    gridView
                } else {
                    listView
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
    }

    /// 外观主题 › 书架 › 顶部样式（经典主题保持原样：只有分组）
    private var showsShelfGroups: Bool { appTheme.isStandard || appTheme.customization.shelfTopStyle.showsGroups }
    private var showsShelfSearch: Bool { !appTheme.isStandard && appTheme.customization.shelfTopStyle.showsSearch }

    private var shelfSearchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索书名或作者", text: $searchText)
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

    /// 筛选胶囊：每个胶囊是独立的一块玻璃。
    /// 不放进 GlassEffectContainer、也不用 .interactive() 玻璃：iOS 26 的液态玻璃在容器里会把挨得近的胶囊融成一团，
    /// 按下时交互玻璃还会放大、和旁边的胶囊粘在一起。按下反馈改成轻微缩小 + 变淡，选中态只换填充色。
    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ShelfFilter.allCases) { item in
                    chip(item.name, count: books.filter { item.contains($0) }.count,
                         selected: selectedGroup == nil && item == filter) { filterRaw = item.rawValue }
                }
                ForEach(shelfStore.groups) { group in
                    chip(group.name, count: books.filter { shelfStore.group(of: $0.id) == group.id }.count,
                         selected: selectedGroup == group.id, icon: "folder") { filterRaw = "group:" + group.id.uuidString }
                }
                Button {
                    groupTargets = []
                    showNewGroup = true
                } label: {
                    Image(systemName: "folder.badge.plus")
                        .font(.themed(.subheadline))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .contentShape(Capsule())
                        .glassPanel(in: Capsule())
                }
                .buttonStyle(ShelfChipPressStyle())
            }
            .padding(.vertical, 2)
            .padding(.horizontal, 1)
        }
    }

    /// 经典主题按屏幕自适应；外观主题 › 书架 设置了固定列数
    private var gridColumns: [GridItem] {
        if appTheme.isStandard {
            return [GridItem(.adaptive(minimum: 96, maximum: 140), spacing: 16, alignment: .top)]
        }
        let count = min(max(appTheme.customization.shelfColumns, 2), 6)
        return Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: count)
    }

    private var gridView: some View {
        LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 20) {
            ForEach(shownBooks) { book in
                shelfItem(book) {
                    BookGridCell(book: book)
                        .frame(maxWidth: appTheme.isStandard ? nil : CGFloat(appTheme.customization.coverWidth))
                        .frame(maxWidth: .infinity)
                        .overlay(alignment: .topTrailing) { selectionMark(book).padding(6) }
                        .overlay(alignment: .topLeading) { pinMark(book).padding(4) }
                }
            }
        }
        .padding(.top, 4)
    }

    private var listView: some View {
        LazyVStack(spacing: 12) {
            ForEach(shownBooks) { book in
                shelfItem(book) {
                    BookListCard(book: book)
                        .overlay(alignment: .trailing) { selectionMark(book).padding(.trailing, 14) }
                        .overlay(alignment: .topLeading) { pinMark(book).padding(6) }
                }
            }
        }
    }

    private func deleteButton(_ book: Book) -> some View {
        Button(role: .destructive) {
            // 系统长按菜单收起后再弹确认
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { pendingDeleteBook = book }
        } label: {
            Label("删除", systemImage: "trash")
        }
    }

    private func presentImporter() {
        DocumentPicker.shared.present(types: Self.importTypes, allowsMultiple: true) { urls in
            importFiles(urls)
        }
    }

    private func open(_ book: Book, slot: String = "cell") {
        router.open(book, paperColor: settings.paperColor(for: colorScheme), slot: slot)
    }


    private func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty, !isImporting else { return }
        isImporting = true
        Task { @MainActor in
            // 等文件选择器完全收起，再做导入与弹窗
            try? await Task.sleep(nanoseconds: 350_000_000)
            var failures: [String] = []
            for url in urls {
                do {
                    let prepared = try await BookImporter.prepare(url)
                    BookImporter.insert(prepared, into: context)
                } catch {
                    failures.append("\(url.lastPathComponent)：\(error.localizedDescription)")
                }
            }
            try? context.save()
            isImporting = false
            if !failures.isEmpty { showError(failures.joined(separator: "\n")) }
        }
    }

    private func showError(_ message: String) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            errorMessage = message
        }
    }

    private func chip(_ title: String, count: Int, selected: Bool, icon: String? = nil, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { action() }
        } label: {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.themed(.caption)) }
                Text(title).font(.themed(.subheadline).weight(selected ? .semibold : .regular)).lineLimit(1)
                Text("\(count)").font(.themed(.caption).monospacedDigit()).opacity(0.6)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .foregroundStyle(selected ? ThemeTint.onFill(appTheme) : Color.primary)
            .background {
                // 外观主题下选中项用主题强调色（经典主题保持原样）；只在胶囊内部淡入淡出，不跨胶囊移动
                Capsule()
                    .fill(ThemeTint.fill(appTheme))
                    .opacity(selected ? 1 : 0)
            }
            .contentShape(Capsule())
            // 玻璃画在胶囊自己后面（非交互），每个胶囊各自一块，不会和邻居融合
            .glassPanel(in: Capsule())
        }
        .buttonStyle(ShelfChipPressStyle())
    }

    /// 一本书：轻点打开（批量管理时轻点选中）；长按在书的下方弹出菜单（不放大书、不遮住书）。
    /// 不用 Menu / contextMenu 包住封面：它们会把封面放进系统的预览层，开书动画就找不到封面在屏幕上的位置。
    private func shelfItem<Label: View>(_ book: Book, @ViewBuilder label: () -> Label) -> some View {
        label()
            .contentShape(Rectangle())
            .onTapGesture { tap(book) }
            .onLongPressGesture(minimumDuration: 0.4, perform: {
                guard !selecting else { return }
                press.longPressFired = book.id
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                menuBookID = book.id
            }, onPressingChanged: { pressing in
                if pressing {
                    press.began = CACurrentMediaTime()
                    press.longPressFired = nil
                } else {
                    press.ended = CACurrentMediaTime()
                }
            })
            .popover(isPresented: Binding(get: { menuBookID == book.id },
                                          set: { if !$0, menuBookID == book.id { menuBookID = nil } }),
                     attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
                bookPopover(book)
                    .presentationCompactAdaptation(.popover)
            }
    }

    /// 长按菜单（弹出层）：先收起菜单再执行，避免弹出层还在时删书或跳转
    private func bookPopover(_ book: Book) -> some View {
        let finished = ShelfFilter.finished.contains(book)
        let pinned = shelfStore.pinned.contains(book.id)
        return VStack(spacing: 0) {
            popoverRow("书籍详情", icon: "info.circle") { detailBook = book }
            Divider()
            popoverRow(pinned ? "取消置顶" : "置顶", icon: pinned ? "pin.slash" : "pin") { shelfStore.togglePin(book.id) }
            Divider()
            Menu {
                groupMenu(for: [book.id])
            } label: {
                popoverLabel("移到分组", icon: "folder", trailing: "chevron.right")
            }
            .buttonStyle(.plain)
            Divider()
            popoverRow(finished ? "标为在读" : "标为已读完", icon: finished ? "book" : "checkmark.circle") {
                BookActions.setFinished(book, !finished)
            }
            Divider()
            popoverRow("删除", icon: "trash", role: .destructive) {
                // 弹出层收起后再弹确认（popoverRow 已经等了 0.3 秒，再多等一点，免得和弹出层的收起动画撞上）
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { pendingDeleteBook = book }
            }
        }
        .frame(width: 230)
    }

    private func popoverRow(_ title: String, icon: String, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role) {
            menuBookID = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { action() }
        } label: {
            popoverLabel(title, icon: icon, trailing: nil)
                .foregroundStyle(role == .destructive ? Color.red : Color.primary)
        }
        .buttonStyle(.plain)
    }

    private func popoverLabel(_ title: String, icon: String, trailing: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 16)).frame(width: 22)
            Text(title).font(.themed(.body))
            Spacer(minLength: 0)
            if let trailing {
                Image(systemName: trailing).font(.themed(.caption).weight(.semibold)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func tap(_ book: Book) {
        // v0.61.2：长按只弹菜单，永远不开书。以前按住一会儿（长按弹出层出现、收起，或按的时间介于轻点和长按之间）
        // 松手时轻点手势也会触发，直接开书。现在：菜单开着时轻点只收起菜单；这次按下触发过长按、或按住超过 0.35 秒都不算轻点
        if menuBookID != nil {
            menuBookID = nil
            return
        }
        if press.longPressFired != nil { return }
        if press.began > 0 {
            let end = press.ended >= press.began ? press.ended : CACurrentMediaTime()
            if end - press.began > 0.35 { return }
        }
        guard selecting else {
            open(book)
            return
        }
        if selectedIDs.contains(book.id) { selectedIDs.remove(book.id) } else { selectedIDs.insert(book.id) }
    }

    private func pruneSelection() {
        guard selecting, !selectedIDs.isEmpty else { return }
        let visible = Set(shownBooks.map(\.id))
        selectedIDs = selectedIDs.intersection(visible)
    }

    private func endSelecting() {
        withAnimation {
            selecting = false
            selectedIDs = []
        }
    }

    @ViewBuilder
    private func selectionMark(_ book: Book) -> some View {
        if selecting {
            let on = selectedIDs.contains(book.id)
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 22, weight: .semibold))
                .symbolRenderingMode(.palette)
                .foregroundStyle(on ? Color.white : Color.secondary, on ? Color.accentColor : Color.clear)
                .background(Circle().fill(.ultraThinMaterial).padding(2))
        }
    }

    @ViewBuilder
    private func pinMark(_ book: Book) -> some View {
        if shelfStore.pinned.contains(book.id) && !selecting {
            Image(systemName: "pin.fill")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(ThemeTint.onFill(appTheme))
                .padding(5)
                .background(Circle().fill(ThemeTint.fill(appTheme)))
        }
    }

    @ViewBuilder
    private func groupMenu(for ids: [UUID]) -> some View {
        Button { shelfStore.setGroup(nil, for: ids); menuBookID = nil; if selecting { endSelecting() } } label: { Label("不分组", systemImage: "tray") }
        ForEach(shelfStore.groups) { group in
            Button { shelfStore.setGroup(group.id, for: ids); menuBookID = nil; if selecting { endSelecting() } } label: { Label(group.name, systemImage: "folder") }
        }
        Button {
            groupTargets = ids
            if menuBookID != nil {
                // 先收起长按菜单，再弹出新建分组
                menuBookID = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { showNewGroup = true }
            } else {
                showNewGroup = true
            }
        } label: { Label("新建分组…", systemImage: "folder.badge.plus") }
    }

    private var batchBar: some View {
        let ids = Array(selectedIDs)
        return HStack(spacing: 0) {
            Menu {
                groupMenu(for: ids)
            } label: {
                batchItem("移到分组", icon: "folder")
            }
            Button {
                for book in books where selectedIDs.contains(book.id) { BookActions.setFinished(book, true) }
                endSelecting()
            } label: {
                batchItem("标为读完", icon: "checkmark.circle")
            }
            Button {
                for id in ids where !shelfStore.pinned.contains(id) { shelfStore.togglePin(id) }
                endSelecting()
            } label: {
                batchItem("置顶", icon: "pin")
            }
            Button(role: .destructive) {
                confirmBatchDelete = true
            } label: {
                batchItem("删除", icon: "trash").foregroundStyle(.red)
            }
        }
        .buttonStyle(.plain)
        .disabled(selectedIDs.isEmpty)
        .padding(.vertical, 10)
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    private func batchItem(_ title: String, icon: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 18))
            Text(title).font(.themed(.caption))
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func bookMenu(_ book: Book) -> some View {
        Button { detailBook = book } label: { Label("书籍详情", systemImage: "info.circle") }
        Button { shelfStore.togglePin(book.id) } label: {
            shelfStore.pinned.contains(book.id) ? Label("取消置顶", systemImage: "pin.slash") : Label("置顶", systemImage: "pin")
        }
        Menu {
            groupMenu(for: [book.id])
        } label: {
            Label("移到分组", systemImage: "folder")
        }
        Button { BookActions.setFinished(book, !ShelfFilter.finished.contains(book)) } label: {
            ShelfFilter.finished.contains(book)
                ? Label("标为在读", systemImage: "book")
                : Label("标为已读完", systemImage: "checkmark.circle")
        }
        deleteButton(book)
    }

    private func delete(_ book: Book) {
        BookActions.delete(book, context: context)
    }
}

struct BookGridCell: View {
    let book: Book

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
                .aspectRatio(0.72, contentMode: .fit)
                .bookTransitionSource(book.id)
                .frame(maxWidth: .infinity)
            Text(book.title)
                .font(.themed(.subheadline))
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(book.progressLabel)
                .font(.themed(.caption2))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// 列表卡片（参照 主流阅读软件）：封面、书名与格式标签、作者与未读章数、读到哪里、最新章节
struct BookListCard: View {
    let book: Book

    private var unreadCount: Int {
        let read = book.lastReadAt == nil ? 0 : book.chapterIndex + 1
        return max(book.chapterCount - read, 0)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
                .frame(width: 66, height: 92)
                .bookTransitionSource(book.id)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(book.title)
                        .font(.themed(.headline))
                        .lineLimit(1)
                    FormatTag(format: book.format)
                }
                Text("\(book.author.isEmpty ? "作者未知" : book.author) · \(unreadCount) 章未读")
                    .font(.themed(.subheadline))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(book.lastReadAt == nil || book.currentChapterTitle.isEmpty ? "尚未开始阅读" : "读至 \(book.currentChapterTitle)")
                    .font(.themed(.subheadline))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let last = ShelfInfoCache.lastChapterTitle(for: book) {
                    Text(last)
                        .font(.themed(.subheadline))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .glassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// 书架顶部的「继续阅读」卡片：小封面 + 书名 / 章节 / 细进度条 + 圆形继续按钮
struct ContinueReadingCard: View {
    let book: Book
    let action: () -> Void
    @Environment(\.appTheme) private var appTheme

    private var progress: Double { min(max(book.progress, 0), 1) }
    private var tint: Color { ThemeTint.fill(appTheme) }

    var body: some View {
        HStack(spacing: 12) {
            BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
                .frame(width: 40, height: 56)
                // 点继续阅读卡片时从这张小封面翻开（以前从下面书架格子里的封面翻开，格子不在屏幕上时直接进书）
                .bookTransitionSource(book.id, slot: "continue")
            VStack(alignment: .leading, spacing: 4) {
                Text(book.title).font(.themed(.subheadline).weight(.semibold)).lineLimit(1)
                Text(book.currentChapterTitle.isEmpty ? "第 \(book.chapterIndex + 1) 章" : book.currentChapterTitle)
                    .font(.themed(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.1))
                            Capsule().fill(tint).frame(width: max(proxy.size.width * progress, progress > 0 ? 3 : 0))
                        }
                    }
                    .frame(height: 3)
                    Text(String(format: "%.0f%%", progress * 100))
                        .font(.themed(.caption2).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: action) {
                Image(systemName: "play.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(appTheme.isStandard ? Color(uiColor: .systemBackground) : .white)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(tint))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("继续阅读")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture(perform: action)
        .glassPanel(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
    }
}

private struct FormatTag: View {
    let format: String
    @Environment(\.appTheme) private var appTheme

    private var label: (String, Color) {
        switch format {
        case "epub": return ("EPUB", .blue)
        case "pdf": return ("PDF", .red)
        case "md": return ("MD", .purple)
        case "cbz": return ("漫画", .orange)
        case "mobi": return ("MOBI", .teal)
        default: return ("TXT", .green)
        }
    }

    /// 外观主题 › 书架 › 标签文字颜色：彩色 / 文字色 / 自定义
    private var color: Color {
        guard !appTheme.isStandard else { return label.1 }
        switch appTheme.customization.shelfTagColor {
        case .colorful: return label.1
        case .text: return .primary
        case .custom: return AppThemeColor.color(appTheme.customization.shelfTagCustomColor)
        }
    }

    var body: some View {
        if appTheme.isStandard || appTheme.customization.shelfShowTags {
            Text(label.0)
                .font(.themed(.caption2).weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .foregroundStyle(color)
                .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
    }
}

/// 列表里显示的最新章节名（读目录文件一次后缓存）
@MainActor
enum ShelfInfoCache {
    private static var lastChapter: [UUID: String] = [:]

    static func lastChapterTitle(for book: Book) -> String? {
        if let cached = lastChapter[book.id] { return cached.isEmpty ? nil : cached }
        let title = BookStorage.loadChapters(for: book.id).last?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        lastChapter[book.id] = title
        return title.isEmpty ? nil : title
    }

    static func forget(_ id: UUID) {
        lastChapter.removeValue(forKey: id)
    }
}

/// 书籍封面：有图用图，没有时按书名生成渐变封面
struct BookCoverView: View {
    let title: String
    let author: String
    var coverPath: String? = nil

    static let palettes: [[Color]] = [
        [Color(red: 0.36, green: 0.27, blue: 0.55), Color(red: 0.58, green: 0.42, blue: 0.70)],
        [Color(red: 0.13, green: 0.36, blue: 0.42), Color(red: 0.24, green: 0.58, blue: 0.58)],
        [Color(red: 0.55, green: 0.22, blue: 0.20), Color(red: 0.80, green: 0.42, blue: 0.32)],
        [Color(red: 0.18, green: 0.30, blue: 0.52), Color(red: 0.36, green: 0.52, blue: 0.76)],
        [Color(red: 0.30, green: 0.40, blue: 0.22), Color(red: 0.52, green: 0.62, blue: 0.36)],
        [Color(red: 0.42, green: 0.32, blue: 0.22), Color(red: 0.68, green: 0.54, blue: 0.38)],
    ]

    @Environment(\.appTheme) private var appTheme
    @Environment(\.colorScheme) private var colorScheme

    private var coverImage: UIImage? {
        // 外观主题 › 默认封面：没有封面的书（或开启强制使用时所有书）用默认封面
        let custom = appTheme.customization
        let fallback = appTheme.isStandard ? nil : ThemeAssetStore.shared.image(for: custom.defaultCover(dark: colorScheme == .dark))
        if let fallback, custom.forceDefaultCover { return fallback }
        guard let url = BookStorage.coverURL(relativePath: coverPath), let image = ReaderImageCache.image(at: url.path) else {
            return fallback
        }
        return image
    }

    private var cornerRadius: CGFloat {
        appTheme.isStandard ? 6 : CGFloat(appTheme.customization.coverCornerRadius)
    }

    var body: some View {
        Group {
            if let image = coverImage {
                Color.clear
                    .overlay(Image(uiImage: image).resizable().scaledToFill())
                    .clipped()
            } else {
                generated
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 4, x: 0, y: 3)
    }

    private var generated: some View {
        let seed = title.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        let colors = Self.palettes[seed % Self.palettes.count]
        return ZStack(alignment: .topLeading) {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            Rectangle()
                .fill(Color.white.opacity(0.18))
                .frame(width: 5)
                .frame(maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 15, weight: .bold, design: .serif))
                    .foregroundStyle(.white)
                    .lineLimit(4)
                    .minimumScaleFactor(0.6)
                Spacer(minLength: 0)
                if !author.isEmpty {
                    Text(author)
                        .font(.themed(.caption2))
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1)
                }
            }
            .padding(EdgeInsets(top: 12, leading: 13, bottom: 10, trailing: 8))
        }
    }
}

/// 管理书架分组：新建、重命名、排序、删除（删除分组不删书）
struct ShelfGroupsView: View {
    @ObservedObject private var store = ShelfStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: ShelfStore.Group?
    @State private var name = ""
    @State private var adding = false
    @State private var isSelecting = false
    @State private var selection = Set<UUID>()
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            List { Group {
                if store.groups.isEmpty {
                    Text("还没有分组。分组可以把书按类别放在一起，书架顶部会出现对应的标签。")
                        .font(.themed(.subheadline))
                        .foregroundStyle(.secondary)
                }
                ForEach(store.groups) { group in
                    SelectableRow(id: group.id, isSelecting: isSelecting, selection: $selection) {
                        Button {
                            name = group.name
                            renaming = group
                        } label: {
                            HStack {
                                Label(group.name, systemImage: "folder")
                                Spacer()
                                Text("\(store.membership.values.filter { $0 == group.id }.count) 本").foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .onDelete { offsets in
                    // 先取出要删的分组 id 再逐个删：边删边按下标取会删错（甚至越界）
                    let ids = offsets.filter { store.groups.indices.contains($0) }.map { store.groups[$0].id }
                    for id in ids { store.deleteGroup(id) }
                }
                .onMove { store.moveGroups(from: $0, to: $1) }
            }.glassListRow() }
            .scrollContentBackground(.hidden)
            .environment(\.editMode, .constant(isSelecting ? .active : .inactive))
            .navigationTitle("管理分组")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    SelectModeButton(isSelecting: $isSelecting, disabled: store.groups.isEmpty) { selection.removeAll() }
                }
                if !isSelecting {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            name = ""
                            adding = true
                        } label: { Image(systemName: "plus") }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if isSelecting {
                    BatchSelectionBar(selection: $selection, all: store.groups.map(\.id), unit: "个", hint: "点分组选择，拖动右侧把手排序", actions: [
                        BatchAction(title: "删除", icon: "trash", destructive: true) { confirmDelete = true }
                    ])
                }
            }
            .confirmationDialog("删除选中的 \(selection.count) 个分组？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    for id in selection { store.deleteGroup(id) }
                    selection.removeAll()
                    if store.groups.isEmpty { isSelecting = false }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只删除分组，书会回到「全部」里，不会被删除。")
            }
            .alert("重命名分组", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("分组名称", text: $name)
                Button("取消", role: .cancel) {}
                Button("保存") { if let group = renaming { store.rename(group.id, to: name) } }
            }
            .alert("新建分组", isPresented: $adding) {
                TextField("分组名称", text: $name)
                Button("取消", role: .cancel) {}
                Button("创建") { store.addGroup(name) }
            }
        }
    }
}

/// 书架筛选胶囊的按下效果：缩小一点、变淡一点（不放大，不会碰到旁边的胶囊）
private struct ShelfChipPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// 书架上一次按压的时间（轻点和长按区分用）
final class ShelfPressTracker {
    var began: CFTimeInterval = 0
    var ended: CFTimeInterval = 0
    var longPressFired: UUID?
}
