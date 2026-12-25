import SwiftUI
import SwiftData
import PhotosUI

/// 书籍详情：模糊封面做背景，书名作者、格式大小、阅读进度与时长、目录、笔记，常用操作。
/// v0.64.0 改版（规格第 3 条）：封面左对齐（宽 110）、右边书名 / 作者 / 状态 / 进度环横排；进度·时长·章数三格无底色；
/// 详情信息两列紧凑网格、不再放在卡片里；评分缩小；目录只预览前 3 章；继续阅读在底部常驻的继续阅读条里
struct BookDetailView: View {
    let book: Book
    /// 只在点按时读（开书取纸色等），不订阅变化（见 ReaderSettings.shared）
    private var settings: ReaderSettings { .shared }
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var stats = ReadingStatsStore.shared
    @Query private var annotations: [Annotation]

    @State private var chapters: [Chapter] = []
    @State private var size = 0
    @State private var showAllChapters = false
    @State private var editing = false
    @State private var editTitle = ""
    @State private var editAuthor = ""
    @State private var showCoverPicker = false
    @State private var confirmDelete = false
    @State private var exported: ExportedFile?
    @State private var exporting = false
    @ObservedObject private var shelfStore = ShelfStore.shared
    @Query private var allBooks: [Book]
    @State private var tagTargets: ShelfTagTargets?
    @State private var confirmReset = false
    /// 在这里标为已读完、还没评分时弹评分卡（v0.63.0）
    @State private var askRating = false

    init(book: Book) {
        self.book = book
        let id = book.id
        _annotations = Query(filter: #Predicate<Annotation> { $0.bookID == id },
                             sort: [SortDescriptor(\Annotation.createdAt, order: .reverse)])
    }

    private var coverImage: UIImage? {
        BookStorage.coverURL(relativePath: book.coverPath).flatMap { ReaderImageCache.image(at: $0.path) }
    }

    private var formatName: String {
        switch book.format {
        case "txt": return "TXT"
        case "epub": return "EPUB"
        case "pdf": return "PDF"
        case "md": return "Markdown"
        case "cbz": return "漫画 CBZ"
        case "mobi": return "MOBI / AZW3"
        default: return book.format.uppercased()
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                dataStrip
                infoGrid
                BookRatingCard(book: book)
                if !chapters.isEmpty { chapterCard }
                if !annotations.isEmpty { notesCard }
                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Label("删除这本书", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.red)
                .glassPanel(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        // 底部常驻的继续阅读条（v0.64.0）：内容自动让出底部，最后的删除按钮不会被挡住
        .safeAreaInset(edge: .bottom, spacing: 0) { continueBar }
        .background(alignment: .top) { backdrop }
        .themePage(.shelf)
        .modifier(DismissWhenPrivateHides(bookID: book.id))
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        editTitle = book.title
                        editAuthor = book.author
                        editing = true
                    } label: { Label("编辑书名和作者", systemImage: "pencil") }
                    // v0.64.1：以前这里直接把 PhotosPicker 放在菜单里——菜单一收起，选图器跟着被移走，
                    // 相册打不开或者选了图也收不到（「详情里的更换照片不好使」）。现在菜单里只是一个按钮，
                    // 选图器挂在页面上（.photosPicker），菜单收起后再弹
                    Button {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { showCoverPicker = true }
                    } label: { Label("更换封面", systemImage: "photo") }
                    if book.coverPath?.contains(".cover-") == true {
                        Button {
                            restoreCover()
                        } label: { Label("恢复原封面", systemImage: "arrow.uturn.backward") }
                    }
                    if !["pdf", "cbz"].contains(book.format) {
                        Button {
                            exportText()
                        } label: { Label(exporting ? "正在导出…" : "导出为 TXT", systemImage: "square.and.arrow.up") }
                        .disabled(exporting)
                    }
                    Menu {
                        ForEach(BookStatus.manualCases) { status in
                            Button {
                                BookActions.setStatus(book, status)
                                if status == .finished, book.stars == 0 {
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { askRating = true }
                                }
                            } label: {
                                if book.manualStatus == status {
                                    Label(status.name, systemImage: "checkmark")
                                } else {
                                    Label(status.name, systemImage: status.icon)
                                }
                            }
                        }
                        Divider()
                        Button {
                            BookActions.setStatus(book, nil)
                        } label: {
                            if book.manualStatus == nil {
                                Label("自动（按进度：\(book.autoStatus.name)）", systemImage: "checkmark")
                            } else {
                                Label("自动（按阅读进度）", systemImage: "wand.and.stars")
                            }
                        }
                    } label: {
                        Label("阅读状态：\(book.effectiveStatus.name)", systemImage: book.effectiveStatus.icon)
                    }
                    Button {
                        tagTargets = ShelfTagTargets(ids: [book.id])
                    } label: { Label("标签…", systemImage: "tag") }
                    if book.lastReadAt != nil || book.progress > 0 {
                        Button(role: .destructive) {
                            confirmReset = true
                        } label: { Label("重置进度…", systemImage: "arrow.counterclockwise") }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $askRating) {
            BookRatingSheet(book: book, afterFinishing: true)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .glassSheetBackground()
        }
        .sheet(item: $exported) { file in
            ActivitySheet(items: [file.url]).presentationDetents([.medium, .large])
        }
        .alert("编辑书籍信息", isPresented: $editing) {
            TextField("书名", text: $editTitle)
            TextField("作者", text: $editAuthor)
            Button("取消", role: .cancel) {}
            Button("保存") {
                let title = editTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty { book.title = title }
                book.author = editAuthor.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        .confirmationDialog("删除《\(book.title)》？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("移到回收站", role: .destructive) {
                dismiss()
                let target = book
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { BookActions.delete(target, context: context) }
            }
        } message: {
            Text("书会先放进回收站，书籍文件、书签和笔记保留 30 天，可以在「我的 › 回收站」恢复。")
        }
        .confirmationDialog("重置《\(book.title)》的进度？", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("重置进度", role: .destructive) { BookActions.resetProgress(book) }
        } message: {
            Text("回到第一页、变成未读，阅读状态回到自动。书签、笔记和阅读时长都保留。")
        }
        .sheet(item: $tagTargets) { targets in
            ShelfTagPicker(targets: targets.ids)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .glassSheetBackground()
        }
        .modifier(DetailCoverPicker(book: book, isPresented: $showCoverPicker))
        .task {
            let id = book.id
            let loaded = await Task.detached { (BookStorage.loadChapters(for: id), BookStorage.size(of: id)) }.value
            chapters = loaded.0
            size = loaded.1
        }
    }

    // MARK: 封面

    private var coverKey: String { "cover.original.\(book.id.uuidString)" }
    private var originalCoverKey: String? { UserDefaults.standard.string(forKey: coverKey) }

    private func restoreCover() {
        let original = originalCoverKey ?? ""
        BookStorage.removeCustomCovers(for: book.id)
        book.coverPath = original.isEmpty ? nil : original
        UserDefaults.standard.removeObject(forKey: coverKey)
    }

    /// 顶部的模糊封面背景。v0.61.2 修「详情页下面多了一层、把屏幕分成两截」：以前背景 420pt 高，底部用渐变盖成
    /// systemBackground（纯白 / 纯黑），可页面底色是外观主题的画布（米色、渐变），于是 420pt 处纯白和主题底色硬生生接在一起，
    /// 看起来像上下两层。现在背景本身用透明度渐变淡出（mask），底下露出的就是页面本来的底色，没有接缝
    private var backdrop: some View {
        Group {
            if let image = coverImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 460)
                    .frame(maxWidth: .infinity)
                    .clipped()
                    // opaque：模糊时边缘不往透明里晕，左右两边不会发白
                    .blur(radius: 40, opaque: true)
                    .opacity(0.55)
            } else {
                // 没有封面图：用生成封面的那组颜色（以前是大面积主题橙）
                LinearGradient(colors: BookCoverView.palettes[BookCoverView.seed(book.title) % BookCoverView.palettes.count],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .opacity(0.3)
            }
        }
        .frame(height: 460)
        .frame(maxWidth: .infinity)
        .mask {
            LinearGradient(stops: [.init(color: .black, location: 0),
                                   .init(color: .black, location: 0.35),
                                   .init(color: .black.opacity(0.4), location: 0.7),
                                   .init(color: .clear, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .allowsHitTesting(false)
        .ignoresSafeArea(edges: .top)
    }

    /// 顶部：封面左对齐（宽 110），右边书名、作者、状态标签，底部对齐封面底边的进度环
    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
                .frame(width: 110, height: 153)
                .bookTransitionSource(book.id, slot: "detail")
                .shadow(color: .black.opacity(0.2), radius: 10, y: 6)
            VStack(alignment: .leading, spacing: 6) {
                Text(book.title)
                    .font(.themed(.title3).weight(.bold))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if !book.author.isEmpty {
                    Text(book.author)
                        .font(.themed(.subheadline))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                statusTag
                Spacer(minLength: 4)
                progressRing
            }
            .frame(maxWidth: .infinity, minHeight: 153, alignment: .topLeading)
        }
        .padding(.top, 8)
    }

    private var statusTag: some View {
        HStack(spacing: 4) {
            Image(systemName: book.effectiveStatus.icon).font(.system(size: 11, weight: .semibold))
            Text(book.manualStatus == nil ? "\(book.effectiveStatus.name) · 自动" : book.effectiveStatus.name)
                .font(.themed(.caption).weight(.medium))
                .lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Color.primary.opacity(0.07), in: Capsule())
        .padding(.top, 2)
    }

    private var progressRing: some View {
        let value = min(max(book.progress, 0), 1)
        return HStack(spacing: 8) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.1), lineWidth: 4)
                Circle()
                    .trim(from: 0, to: value)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 30, height: 30)
            Text("已读 " + ContinueReadingText.percent(value))
                .font(.themed(.subheadline).weight(.semibold).monospacedDigit())
        }
        .accessibilityElement(children: .combine)
    }

    /// 底部继续阅读条：左边读到哪里、进度（和预计还要多久），右边开始 / 继续阅读
    private var continueBar: some View {
        let remaining = ReadingPace.remaining(for: book, charsPerMinute: ReadingPace.charsPerMinute(books: allBooks, stats: stats))
        return ContinueReadingBar(
            title: ContinueReadingText.position(of: book),
            detail: "已读 " + ContinueReadingText.percent(book.progress) + (remaining.map { " · " + $0 } ?? ""),
            buttonTitle: book.lastReadAt == nil ? "开始阅读" : "继续阅读",
            action: { AppRouter.shared.open(book, paperColor: settings.paperColor(for: colorScheme), slot: "detail") })
    }

    /// 进度 / 累计时长 / 章数：无底色横排，细分隔线，数字 20pt 粗体
    private var dataStrip: some View {
        HStack(spacing: 0) {
            stat(value: ContinueReadingText.percent(book.progress), label: "进度")
            stripDivider
            stat(value: ReadingStatsStore.format(stats.seconds(for: book.id)), label: "累计时长")
            stripDivider
            stat(value: "\(max(book.chapterCount, chapters.count))", label: book.format == "pdf" ? "页" : "章")
        }
    }

    private var stripDivider: some View {
        Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 0.5, height: 30)
    }

    private func stat(value: String, label: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 20, weight: .bold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label).font(.themed(.caption)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    /// 详情信息：两列紧凑网格，不放在卡片里（以前的整宽信息卡在米色底上像一块黄卡）
    private var infoGrid: some View {
        let columns = [GridItem(.flexible(), spacing: 16, alignment: .topLeading),
                       GridItem(.flexible(), spacing: 16, alignment: .topLeading)]
        return VStack(alignment: .leading, spacing: 14) {
            Divider()
            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                ForEach(infoItems, id: \.title) { item in
                    infoCell(item.title, item.value)
                }
            }
        }
    }

    private var infoItems: [(title: String, value: String)] {
        var items: [(title: String, value: String)] = []
        if let words = BookWordCounter.label(book.wordCount) { items.append(("字数", words)) }
        items.append(("格式", formatName))
        items.append(("大小", ByteCountFormatter.string(fromByteCount: Int64(max(size, book.fileSize)), countStyle: .file)))
        if let remaining = ReadingPace.remaining(for: book, charsPerMinute: ReadingPace.charsPerMinute(books: allBooks, stats: stats)) {
            items.append(("预计", remaining))
        }
        if !book.currentChapterTitle.isEmpty { items.append(("读到", book.currentChapterTitle)) }
        if let last = book.lastReadAt { items.append(("上次阅读", last.formatted(date: .abbreviated, time: .shortened))) }
        if let seriesID = shelfStore.seriesID(of: book.id), let series = shelfStore.seriesInfo(seriesID) {
            items.append(("系列", series.name))
        }
        let tags = shelfStore.tagList(of: book.id)
        if !tags.isEmpty { items.append(("标签", tags.map(\.name).joined(separator: "、"))) }
        items.append(("导入时间", book.addedAt.formatted(date: .abbreviated, time: .omitted)))
        return items
    }

    private func infoCell(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.themed(.caption)).foregroundStyle(.secondary)
            Text(value)
                .font(.themed(.subheadline))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var chapterCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("目录").font(.themed(.headline))
                Spacer()
                if chapters.count > 3 {
                    Button(showAllChapters ? "收起" : "全部 \(chapters.count) \(book.format == "pdf" ? "页" : "章")") {
                        withAnimation(.easeInOut(duration: 0.2)) { showAllChapters.toggle() }
                    }
                    .font(.themed(.subheadline))
                }
            }
            // v0.64.0：只预览前 3 章，点「全部」展开
            let shown = showAllChapters ? chapters : Array(chapters.prefix(3))
            ForEach(Array(shown.enumerated()), id: \.offset) { index, chapter in
                HStack {
                    Text(chapter.title)
                        .font(.themed(.subheadline))
                        .foregroundStyle(index == book.chapterIndex ? Color.accentColor : Color.primary)
                        .lineLimit(1)
                    Spacer()
                }
                if index < shown.count - 1 { Divider() }
            }
        }
        .padding(16)
        .glassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var notesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("书签与笔记 \(annotations.count)").font(.themed(.headline))
                Spacer()
                Text("划线 \(annotations.filter { !$0.isBookmark }.count) · 想法 \(annotations.filter(\.hasNote).count) · 书签 \(annotations.filter(\.isBookmark).count)")
                    .font(.themed(.caption)).foregroundStyle(.secondary)
            }
            ForEach(annotations.prefix(5)) { annotation in
                Button {
                    AppRouter.shared.open(book, paperColor: settings.paperColor(for: colorScheme), jump: .annotation(annotation.id), slot: "detail")
                } label: {
                    AnnotationRow(annotation: annotation)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .glassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// 一条书签或笔记（和「笔记」页同一个样子：颜色条、笔的样式、想法、#标签）
struct AnnotationRow: View {
    let annotation: Annotation

    var body: some View {
        NoteItemRow(annotation: annotation, lineLimit: 3)
    }
}

extension BookDetailView {
    /// 整本导出为 TXT（替换净化、繁简转换按当前设置），用系统分享面板存到文件或发给别的 App
    fileprivate func exportText() {
        exporting = true
        Task { @MainActor in
            let url = await BookTextExporter.export(bookID: book.id, title: book.title, conversion: settings.chineseConversion)
            exporting = false
            if let url { exported = ExportedFile(url: url) }
        }
    }
}

/// 详情页「更换封面」的选图器（v0.64.1）：挂在页面上，不放在菜单里；读不出图片时提示
private struct DetailCoverPicker: ViewModifier {
    let book: Book
    @Binding var isPresented: Bool
    @State private var item: PhotosPickerItem?
    @State private var failed = false

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $isPresented, selection: $item, matching: .images)
            .onChange(of: item) { _, picked in
                guard let picked else { return }
                Task { @MainActor in
                    let data = try? await picked.loadTransferable(type: Data.self)
                    let saved = data.map { BookActions.setCustomCover(book, data: $0) } ?? false
                    if !saved { failed = true }
                    item = nil
                }
            }
            .alert("换封面失败", isPresented: $failed) {
                Button("好", role: .cancel) {}
            } message: {
                Text("这张图片读不出来，换一张试试。")
            }
    }
}
