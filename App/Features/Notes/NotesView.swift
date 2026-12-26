import SwiftUI
import SwiftData

/// 笔记：所有书的划线、想法、书签，按书分组；可搜索、筛选（类型 / 颜色 / 笔 / #标签）、排序，
/// 点一条回到原文，长按编辑、复制带出处、做书摘卡片；顶部「回顾」每天换一条以前划过的句子；可导出 Markdown / 纯文本
struct NotesView: View {
    /// 只在点按时读（开书取纸色等），不订阅变化（见 ReaderSettings.shared）
    private var settings: ReaderSettings { .shared }
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    @Query(sort: [SortDescriptor(\Annotation.createdAt, order: .reverse)]) private var annotations: [Annotation]
    @Query private var allBooks: [Book]
    @ObservedObject private var privacy = PrivateShelf.shared
    /// 私密书架锁着时，私密书的笔记不显示（v0.63.0）
    private var books: [Book] { privacy.visible(allBooks) }

    private enum Kind: String, CaseIterable, Identifiable {
        case all = "全部", highlights = "划线", thoughts = "想法", bookmarks = "书签", favorites = "收藏"
        var id: String { rawValue }
    }

    @State private var kind: Kind = .all
    @State private var filter = NoteFilter()
    @AppStorage(NoteSort.key) private var sortRaw = NoteSort.position.rawValue
    @State private var bookFilter: UUID?
    @State private var keyword = ""
    @State private var isSelecting = false
    @State private var selection = Set<UUID>()
    @State private var confirmDelete = false
    /// 左滑 / 长按菜单里点了删除的那一条（先确认，v0.61.1）
    @State private var pendingDeleteNote: Annotation?
    @State private var exportFile: ExportedFile?
    /// 分享给 flomo 之类只收文字的 App（v0.64.0）
    @State private var sharedText: SharedNotesText?
    @State private var editing: Annotation?
    @State private var excerpt: ExcerptCardRequest?
    @State private var toast: String?
    @State private var showStyleSettings = false
    /// 「回顾」换一条时加一
    @AppStorage("reader.notes.reviewShift") private var reviewShift = 0
    @AppStorage("reader.notes.reviewHidden") private var reviewHidden = false

    private var bookMap: [UUID: Book] {
        Dictionary(books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// 书还在书架上的笔记
    private var live: [Annotation] {
        let map = bookMap
        return annotations.filter { map[$0.bookID] != nil }
    }

    private var shown: [Annotation] {
        live.filter { annotation in
            if let bookFilter, annotation.bookID != bookFilter { return false }
            switch kind {
            case .all: break
            case .highlights: if annotation.isBookmark { return false }
            case .thoughts: if !annotation.hasNote { return false }
            case .bookmarks: if !annotation.isBookmark { return false }
            case .favorites: if annotation.favoritedAt == nil { return false }
            }
            guard filter.matches(annotation) else { return false }
            guard !keyword.isEmpty else { return true }
            return annotation.displayText.localizedCaseInsensitiveContains(keyword)
                || annotation.note.localizedCaseInsensitiveContains(keyword)
                || annotation.chapterTitle.localizedCaseInsensitiveContains(keyword)
                || (bookMap[annotation.bookID]?.title.localizedCaseInsensitiveContains(keyword) ?? false)
        }
    }

    /// 按书分组；书的顺序按最近一条笔记的时间，书内按选的排序（v0.64.0：收藏的排在这本书最前面，收藏之间按收藏时间从新到旧）
    private var groups: [(book: Book, items: [Annotation])] {
        var order: [UUID] = []
        var grouped: [UUID: [Annotation]] = [:]
        for annotation in shown {
            if grouped[annotation.bookID] == nil { order.append(annotation.bookID) }
            grouped[annotation.bookID, default: []].append(annotation)
        }
        let sort = NoteSort(rawValue: sortRaw) ?? .position
        return order.compactMap { id in bookMap[id].map { ($0, Self.favoritesFirst(sort.sorted(grouped[id] ?? []))) } }
    }

    private static func favoritesFirst(_ items: [Annotation]) -> [Annotation] {
        let favorites = items.filter { $0.favoritedAt != nil }
        guard !favorites.isEmpty else { return items }
        let pinned = favorites.sorted { ($0.favoritedAt ?? .distantPast) > ($1.favoritedAt ?? .distantPast) }
        return pinned + items.filter { $0.favoritedAt == nil }
    }

    /// 回顾：每天固定一条（点「换一条」往后挪）
    private var reviewItem: Annotation? {
        let pool = live.filter { !$0.isBookmark && $0.text.count >= 6 }.sorted { $0.id.uuidString < $1.id.uuidString }
        guard !pool.isEmpty else { return nil }
        let day = Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0
        // 打散：同一天换着看，不同天也不按顺序
        let index = abs((day &* 7919) &+ reviewShift) % pool.count
        return pool[index]
    }

    var body: some View {
        NavigationStack { ThemePageContainer(scope: .notes) {
            Group {
                if annotations.isEmpty {
                    // v0.68.0：空页面换成插画（三张笔记卡片），去掉大段说明文字
                    NotesEmptyState()
                } else {
                    list
                }
            }
            // v0.64.0（B）：标题在导航栏左侧，和书架 / 统计 / 我的同一套位置和字号
            .rootPageTitle("笔记")
            .sheet(isPresented: $showStyleSettings) {
                NoteStyleSettingsView(layout: settings.layoutStyle(systemDark: colorScheme == .dark))
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .toolbar { notesToolbar }
            .safeAreaInset(edge: .bottom) {
                if isSelecting {
                    BatchSelectionBar(selection: $selection, all: shown.map(\.id), unit: "条", hint: "点笔记或书签选择", actions: [
                        BatchAction(title: "复制", icon: "doc.on.doc") {
                            UIPasteboard.general.string = citations(only: selection)
                            show("已复制（带出处）")
                        },
                        BatchAction(title: "导出", icon: "square.and.arrow.up") {
                            export(.markdown, only: selection)
                        },
                        BatchAction(title: "删除", icon: "trash", destructive: true) { confirmDelete = true }
                    ])
                }
            }
            .overlay(alignment: .top) {
                if let toast {
                    Text(toast)
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .glassPanel(in: Capsule())
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .confirmationDialog("删除选中的 \(selection.intersection(Set(shown.map(\.id))).count) 条？", isPresented: $confirmDelete,
                                titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    // v0.64.0：只删现在看得见的选中项（和标题里的数一致）。以前选了之后换分类、搜索，
                    // 或者私密书重新藏起来，看不见的已选笔记也会被一起删掉
                    let ids = selection.intersection(Set(shown.map(\.id)))
                    for annotation in annotations where ids.contains(annotation.id) {
                        NoteAttachments.removeAll(for: annotation.id)
                        context.delete(annotation)
                    }
                    try? context.save()
                    selection.removeAll()
                    if annotations.isEmpty { isSelecting = false }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("删除后无法恢复。")
            }
            .sheet(item: $exportFile) { file in
                ActivitySheet(items: [file.url]).presentationDetents([.medium, .large])
            }
            .sheet(item: $sharedText) { shared in
                ActivitySheet(items: [shared.text]).presentationDetents([.medium, .large])
            }
            .confirmationDialog((pendingDeleteNote?.isBookmark == true ? "删除这个书签？" : "删除这条笔记？") as String,
                                isPresented: Binding(get: { pendingDeleteNote != nil }, set: { if !$0 { pendingDeleteNote = nil } }),
                                titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    if let target = pendingDeleteNote {
                        NoteAttachments.removeAll(for: target.id)
                        context.delete(target)
                        try? context.save()
                    }
                    pendingDeleteNote = nil
                }
                Button("取消", role: .cancel) { pendingDeleteNote = nil }
            } message: {
                Text("划线、想法和图片会一起删除，无法恢复。")
            }
            .sheet(item: $editing) { item in
                NoteEditor(annotation: item, knownTags: noteTagList(live)) { note, color, style in
                    item.applyEdit(note: note, color: color, style: style)
                    // 只剩想法的那种把想法也清空了：这条什么都不剩，删掉
                    if item.isEmptyNoteOnly && NoteAttachments.count(for: item.id) == 0 {
                        context.delete(item)
                    }
                    try? context.save()
                }
            }
            .sheet(item: $excerpt) { item in ExcerptCardSheet(request: item) }
        } }
    }

    /// 右上角（v0.64.0，B）：平时是「选择」「…」两颗 40pt 玻璃圆（和书架同一套 PageHeader 尺寸）；多选时是「完成」
    @ToolbarContentBuilder
    private var notesToolbar: some ToolbarContent {
        if !annotations.isEmpty {
            if isSelecting {
                ToolbarItem(placement: .topBarTrailing) {
                    SelectModeButton(isSelecting: $isSelecting) { selection.removeAll() }
                }
            } else {
                #if compiler(>=6.2)
                if #available(iOS 26.0, *) {
                    ToolbarItem(placement: .topBarTrailing) { headerButtons(glass: true) }
                        .sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .topBarTrailing) { headerButtons(glass: false) }
                }
                #else
                ToolbarItem(placement: .topBarTrailing) { headerButtons(glass: false) }
                #endif
            }
        }
    }

    @ViewBuilder
    private func headerButtons(glass: Bool) -> some View {
        if glass {
            // v0.64.1：和书架、统计同一条右边线（HeaderTrailingGroup 按实际位置对齐）
            HeaderTrailingGroup { headerButtonRow(glass: true) }
        } else {
            HStack(spacing: 18) { headerButtonRow(glass: false) }
        }
    }

    @ViewBuilder
    private func headerButtonRow(glass: Bool) -> some View {
        Button {
            withAnimation(.snappy) {
                isSelecting = true
                selection.removeAll()
            }
        } label: {
            HeaderCircleIcon(symbol: "checkmark.circle", glass: glass)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("选择")
        PopoverMenu(items: exportItems) {
            HeaderCircleIcon(symbol: "ellipsis", glass: glass)
        }
        .accessibilityLabel("导出与更多")
    }

    private var list: some View {
        List {
            Section {
                summary
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 2, leading: 4, bottom: 2, trailing: 4))
                if !reviewHidden, keyword.isEmpty, !isSelecting, let item = reviewItem, let book = bookMap[item.bookID] {
                    reviewCard(item, book: book)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 6, trailing: 0))
                }
                GlassSegmented(options: Kind.allCases.map { (value: $0, title: $0.rawValue) }, selection: $kind)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                HStack(spacing: 6) {
                    if let bookFilter, let book = bookMap[bookFilter] {
                        Button { self.bookFilter = nil } label: {
                            HStack(spacing: 4) {
                                Text("《\(book.title)》").font(.caption).lineLimit(1)
                                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 9).padding(.vertical, 6)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("不再只看这本书")
                    }
                    NoteFilterBar(filter: $filter, sortRaw: $sortRaw, tags: noteTagList(live),
                                  count: filter.isActive || bookFilter != nil || kind != .all || !keyword.isEmpty ? shown.count : nil)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 2, leading: 4, bottom: 2, trailing: 4))
            }
            if groups.isEmpty {
                Text(keyword.isEmpty ? "没有符合条件的笔记" : "没有找到「\(keyword)」相关的笔记")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
            ForEach(groups, id: \.book.id) { group in
                Section {
                    ForEach(group.items) { annotation in row(annotation, book: group.book) }
                } header: {
                    bookHeader(group.book, count: group.items.count)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .searchable(text: $keyword, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "搜索原文、想法、#标签、书名")
        .animation(.easeOut(duration: 0.2), value: toast)
    }

    // MARK: 顶部

    private var summary: some View {
        let items = live
        let bookCount = Set(items.map(\.bookID)).count
        let highlights = items.filter { !$0.isBookmark }.count
        let thoughts = items.filter(\.hasNote).count
        let bookmarks = items.filter(\.isBookmark).count
        return HStack(spacing: 0) {
            stat("\(bookCount)", "本书")
            stat("\(highlights)", "划线")
            stat("\(thoughts)", "想法")
            stat("\(bookmarks)", "书签")
        }
        .padding(.vertical, 4)
    }

    private func stat(_ value: String, _ title: String) -> some View {
        VStack(spacing: 1) {
            Text(value).font(.system(.title3, design: .rounded).weight(.semibold).monospacedDigit())
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func reviewCard(_ item: Annotation, book: Book) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").font(.caption).foregroundStyle(.tint)
                Text("今日回顾").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { reviewShift &+= 1 }
                } label: {
                    Label("换一条", systemImage: "shuffle").font(.caption)
                }
                .buttonStyle(.borderless)
                PopoverMenu(items: [PopoverMenuItem(title: "隐藏回顾", icon: "eye.slash") { reviewHidden = true }]) {
                    Image(systemName: "ellipsis").font(.caption).foregroundStyle(.secondary).frame(width: 24, height: 20)
                }
            }
            Button {
                open(item, book: book)
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.displayText)
                        .font(.system(.body, design: .serif))
                        .lineSpacing(4)
                        .lineLimit(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if item.hasNote {
                        Text(item.note).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                    }
                    HStack(spacing: 8) {
                        BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
                            .frame(width: 18, height: 26)
                        Text("《\(book.title)》" + (item.chapterTitle.isEmpty ? "" : " · \(item.chapterTitle)"))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu { menu(item, book: book) }
        }
        .padding(14)
        .glassPanel(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func bookHeader(_ book: Book, count: Int) -> some View {
        Button {
            bookFilter = bookFilter == book.id ? nil : book.id
        } label: {
            HStack(spacing: 10) {
                BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
                    .frame(width: 26, height: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(book.title).font(.themed(.subheadline).weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                    Text("\(count) 条" + (bookFilter == book.id ? "" : " · 点这里只看这本")).font(.themed(.caption2)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isSelecting)
        .textCase(nil)
        .padding(.vertical, 4)
    }

    // MARK: 一条

    private func row(_ annotation: Annotation, book: Book) -> some View {
        SelectableRow(id: annotation.id, isSelecting: isSelecting, selection: $selection) {
            Button {
                open(annotation, book: book)
            } label: {
                NoteItemRow(annotation: annotation)
            }
            .buttonStyle(.plain)
        }
        .swipeActions(edge: .leading) {
            Button { toggleFavorite(annotation) } label: {
                Label(annotation.favoritedAt == nil ? "收藏" : "取消收藏",
                      systemImage: annotation.favoritedAt == nil ? "star" : "star.slash")
            }
            .tint(.orange)
        }
        .swipeActions {
            Button(role: .destructive) {
                pendingDeleteNote = annotation
            } label: {
                Label("删除", systemImage: "trash")
            }
            Button { editing = annotation } label: { Label("想法", systemImage: "square.and.pencil") }
                .tint(Color.accentColor)
        }
        .contextMenu { menu(annotation, book: book) }
        .glassListRow()
    }

    @ViewBuilder
    private func menu(_ annotation: Annotation, book: Book) -> some View {
        Button { open(annotation, book: book) } label: { Label("回到原文", systemImage: "book") }
        Button { toggleFavorite(annotation) } label: {
            Label(annotation.favoritedAt == nil ? "收藏（置顶）" : "取消收藏",
                  systemImage: annotation.favoritedAt == nil ? "star" : "star.slash")
        }
        Button { editing = annotation } label: {
            Label(annotation.isBookmark ? "书签备注" : (annotation.hasNote ? "编辑想法、颜色和样式" : "写想法、改颜色和样式"),
                  systemImage: "square.and.pencil")
        }
        Button {
            UIPasteboard.general.string = annotation.displayText
            show("已复制原文")
        } label: { Label("复制原文", systemImage: "doc.on.doc") }
        Button {
            UIPasteboard.general.string = annotation.citation(bookTitle: book.title, author: book.author)
            show("已复制（带出处）")
        } label: { Label("复制（带出处）", systemImage: "quote.opening") }
        if !annotation.isBookmark {
            Button {
                excerpt = ExcerptCardRequest(text: String(annotation.displayText.prefix(600)), bookTitle: book.title, author: book.author,
                                             chapter: annotation.chapterTitle, note: annotation.note, coverPath: book.coverPath)
            } label: { Label("书摘卡片", systemImage: "photo.artframe") }
        }
        Divider()
        Button(role: .destructive) {
            pendingDeleteNote = annotation
        } label: { Label("删除", systemImage: "trash") }
    }

    /// 收藏 / 取消收藏（v0.64.0）：收藏的笔记在这本书里置顶，「收藏」分类里能一次看到全部
    private func toggleFavorite(_ annotation: Annotation) {
        withAnimation(.easeOut(duration: 0.2)) {
            annotation.favoritedAt = annotation.favoritedAt == nil ? Date() : nil
        }
        try? context.save()
        show(annotation.favoritedAt == nil ? "已取消收藏" : "已收藏，排在这本书最前面")
    }

    private func open(_ annotation: Annotation, book: Book) {
        AppRouter.shared.open(book, paperColor: settings.paperColor(for: colorScheme),
                              jump: .annotation(annotation.id), fromCover: false)
    }

    private func show(_ text: String) {
        toast = text
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            if toast == text { toast = nil }
        }
    }

    // MARK: 导出

    private var exportItems: [PopoverMenuItem] {
        var items = NotesExporter.Format.allCases.map { format in
            PopoverMenuItem(title: "导出\(bookFilter == nil ? "" : "这本书的")笔记（\(format.rawValue)）", subtitle: "按现在的筛选，存成文件或发给其他 App",
                            icon: "square.and.arrow.up", afterDismiss: true) { export(format) }
        }
        // v0.64.0：导出目标预设（不联网，都走文件或系统分享面板）
        items.append(PopoverMenuItem(title: "导出到 Obsidian", subtitle: "带属性（front matter）的 Markdown 文件，存进库里就能用",
                                     icon: "doc.text", afterDismiss: true) { exportObsidian() })
        items.append(PopoverMenuItem(title: "分享到 flomo", subtitle: "每条一段、带 #枕简 标签，在分享面板里选 flomo",
                                     icon: "square.and.arrow.up.on.square", afterDismiss: true) {
            sharedText = SharedNotesText(text: NotesExporter.flomo(exportGroups()))
        })
        items.append(PopoverMenuItem(title: "复制为 Markdown", icon: "doc.on.doc") {
            UIPasteboard.general.string = NotesExporter.export(exportGroups(), format: .markdown)
            show("已复制")
        })
        if reviewHidden {
            items.append(PopoverMenuItem(title: "显示今日回顾", icon: "sparkles") { reviewHidden = false })
        }
        items.append(PopoverMenuItem(title: "笔记颜色与划线", subtitle: "改颜色、改名字，线离字多远、多粗", icon: "paintpalette",
                                     afterDismiss: true) { showStyleSettings = true })
        return items
    }

    private func exportGroups(only ids: Set<UUID>? = nil) -> [(title: String, author: String, items: [Annotation])] {
        groups.map { group in
            (title: group.book.title, author: group.book.author,
             items: ids.map { set in group.items.filter { set.contains($0.id) } } ?? group.items)
        }
    }

    private func export(_ format: NotesExporter.Format, only ids: Set<UUID>? = nil) {
        let text = NotesExporter.export(exportGroups(only: ids), format: format)
        let name: String
        if let bookFilter, let book = bookMap[bookFilter] { name = "《\(book.title)》笔记" } else { name = "枕简笔记" }
        if let url = NotesExporter.file(text, name: name, format: format) { exportFile = ExportedFile(url: url) }
    }

    private func exportObsidian() {
        let single = bookFilter.flatMap { bookMap[$0] }
        let text = NotesExporter.obsidian(exportGroups(), title: single.map { "《\($0.title)》笔记" } ?? "枕简笔记")
        let name = single.map { "\($0.title) 笔记" } ?? "枕简笔记"
        if let url = NotesExporter.file(text, name: name, format: .markdown) { exportFile = ExportedFile(url: url) }
    }

    private func citations(only ids: Set<UUID>) -> String {
        groups.flatMap { group in
            group.items.filter { ids.contains($0.id) }.map { $0.citation(bookTitle: group.book.title, author: group.book.author) }
        }
        .joined(separator: "\n\n")
    }
}

/// 交给系统分享面板的一段文字（v0.64.0，分享到 flomo）
struct SharedNotesText: Identifiable {
    let id = UUID()
    let text: String
}


// MARK: - 空页面（v0.68.0）

/// 还没有笔记时：三张错开的笔记卡片（划线 / 想法 / 书签）+ 一行标题，不放说明文字
private struct NotesEmptyState: View {
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 26) {
            ZStack {
                // 背后一圈柔光
                Circle()
                    .fill(.tint)
                    .opacity(0.10)
                    .frame(width: 230, height: 230)
                    .blur(radius: 30)
                NotesEmptyCard(kind: .bookmark)
                    .rotationEffect(.degrees(appeared ? 9 : 0))
                    .offset(x: appeared ? 54 : 0, y: appeared ? -18 : 0)
                NotesEmptyCard(kind: .thought)
                    .rotationEffect(.degrees(appeared ? -10 : 0))
                    .offset(x: appeared ? -54 : 0, y: appeared ? -6 : 0)
                NotesEmptyCard(kind: .highlight)
                    .offset(y: appeared ? 22 : 0)
            }
            .frame(height: 230)
            Text("还没有笔记")
                .font(.themed(.title3).weight(.semibold))
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 60)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("还没有笔记")
        .onAppear {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.72).delay(0.05)) { appeared = true }
        }
    }
}

private struct NotesEmptyCard: View {
    enum Kind { case highlight, thought, bookmark }
    let kind: Kind

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        VStack(alignment: .leading, spacing: 9) {
            switch kind {
            case .highlight:
                line(0.9)
                // 荧光笔划过的一行
                Capsule().fill(.tint).opacity(0.38).frame(height: 9)
                line(0.75)
                line(0.55)
            case .thought:
                Image(systemName: "text.bubble.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.tint)
                line(0.85)
                // 波浪线
                NotesEmptyWave().stroke(.tint, style: StrokeStyle(lineWidth: 2, lineCap: .round)).frame(height: 6)
                line(0.6)
            case .bookmark:
                line(0.8)
                line(0.95)
                line(0.5)
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .frame(width: 128, height: 150, alignment: .topLeading)
        .overlay(alignment: .topTrailing) {
            if kind == .bookmark {
                Image(systemName: "bookmark.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(.tint)
                    .offset(x: -14, y: -3)
            }
        }
        .glassPanel(in: shape)
        .shadow(color: .black.opacity(0.08), radius: 14, y: 6)
    }

    private func line(_ fraction: CGFloat) -> some View {
        GeometryReader { proxy in
            Capsule().fill(Color.primary.opacity(0.12)).frame(width: proxy.size.width * fraction, height: 6)
        }
        .frame(height: 6)
    }
}

private struct NotesEmptyWave: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let step: CGFloat = 8
        var x = rect.minX
        path.move(to: CGPoint(x: x, y: rect.midY))
        var up = true
        while x < rect.maxX * 0.8 {
            let next = min(x + step, rect.maxX)
            path.addQuadCurve(to: CGPoint(x: next, y: rect.midY),
                              control: CGPoint(x: (x + next) / 2, y: up ? rect.minY - 2 : rect.maxY + 2))
            up.toggle()
            x = next
        }
        return path
    }
}
