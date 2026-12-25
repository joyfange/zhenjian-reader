import SwiftUI
import SwiftData
import PhotosUI

/// 书籍详情：模糊封面做背景，书名作者、格式大小、阅读进度与时长、目录、笔记，常用操作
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
    @State private var photoItem: PhotosPickerItem?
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
            VStack(spacing: 18) {
                header
                actionRow
                infoCard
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
            .padding(.horizontal, 16)
            .padding(.bottom, 90)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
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
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("更换封面", systemImage: "photo")
                    }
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
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task { @MainActor in
                if let data = try? await item.loadTransferable(type: Data.self) {
                    BookActions.setCustomCover(book, data: data)
                }
                photoItem = nil
            }
        }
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
                Color.accentColor.opacity(0.22)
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

    private var header: some View {
        VStack(spacing: 12) {
            BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
                .frame(width: 132, height: 184)
                .bookTransitionSource(book.id, slot: "detail")
                .shadow(color: .black.opacity(0.25), radius: 14, y: 8)
                .padding(.top, 8)
            Text(book.title)
                .font(.themed(.title2).weight(.bold))
                .multilineTextAlignment(.center)
            if !book.author.isEmpty {
                Text(book.author).font(.themed(.subheadline)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var actionRow: some View {
        HStack(spacing: 12) {
            Button {
                AppRouter.shared.open(book, paperColor: settings.paperColor(for: colorScheme), slot: "detail")
            } label: {
                Label(book.lastReadAt == nil ? "开始阅读" : "继续阅读", systemImage: "book.fill")
                    .font(.themed(.headline))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
            }
            .glassProminentButtonStyle()
        }
    }

    private var infoCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                stat(value: String(format: "%.0f%%", min(max(book.progress, 0), 1) * 100), label: "进度")
                Divider().frame(height: 30)
                stat(value: ReadingStatsStore.format(stats.seconds(for: book.id)), label: "累计时长")
                Divider().frame(height: 30)
                stat(value: "\(max(book.chapterCount, chapters.count))", label: book.format == "pdf" ? "页" : "章")
            }
            .padding(.vertical, 14)
            Divider()
            VStack(spacing: 10) {
                infoRow("状态", book.manualStatus == nil ? "\(book.effectiveStatus.name)（自动）" : book.effectiveStatus.name)
                if let words = BookWordCounter.label(book.wordCount) { infoRow("字数", words) }
                if let remaining = ReadingPace.remaining(for: book, charsPerMinute: ReadingPace.charsPerMinute(books: allBooks, stats: stats)) {
                    infoRow("预计", remaining)
                }
                let tags = shelfStore.tagList(of: book.id)
                if !tags.isEmpty { infoRow("标签", tags.map(\.name).joined(separator: "、")) }
                if let seriesID = shelfStore.seriesID(of: book.id), let series = shelfStore.seriesInfo(seriesID) {
                    infoRow("系列", series.name)
                }
                infoRow("格式", formatName)
                infoRow("大小", ByteCountFormatter.string(fromByteCount: Int64(max(size, book.fileSize)), countStyle: .file))
                if !book.currentChapterTitle.isEmpty { infoRow("读到", book.currentChapterTitle) }
                if let last = book.lastReadAt { infoRow("上次阅读", last.formatted(date: .abbreviated, time: .shortened)) }
                infoRow("导入时间", book.addedAt.formatted(date: .abbreviated, time: .omitted))
            }
            .padding(16)
        }
        .glassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func stat(value: String, label: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.themed(.headline).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.themed(.caption)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 16)
            Text(value).multilineTextAlignment(.trailing).lineLimit(2)
        }
        .font(.themed(.subheadline))
    }

    private var chapterCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("目录").font(.themed(.headline))
                Spacer()
                if chapters.count > 8 {
                    Button(showAllChapters ? "收起" : "全部 \(chapters.count) 章") {
                        withAnimation(.easeInOut(duration: 0.2)) { showAllChapters.toggle() }
                    }
                    .font(.themed(.subheadline))
                }
            }
            let shown = showAllChapters ? chapters : Array(chapters.prefix(8))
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
