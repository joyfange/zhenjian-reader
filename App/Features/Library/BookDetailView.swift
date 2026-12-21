import SwiftUI
import SwiftData
import PhotosUI

/// 书籍详情：模糊封面做背景，书名作者、格式大小、阅读进度与时长、目录、笔记，常用操作
struct BookDetailView: View {
    let book: Book
    @EnvironmentObject private var settings: ReaderSettings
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
                    Button {
                        BookActions.setFinished(book, !ShelfFilter.finished.contains(book))
                    } label: {
                        ShelfFilter.finished.contains(book)
                            ? Label("标为在读", systemImage: "book")
                            : Label("标为已读完", systemImage: "checkmark.circle")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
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
            Button("删除", role: .destructive) {
                dismiss()
                let target = book
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { BookActions.delete(target, context: context) }
            }
        } message: {
            Text("书籍文件、书签和笔记都会删除。")
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task { @MainActor in
                if let data = try? await item.loadTransferable(type: Data.self),
                   let name = BookStorage.saveCustomCover(data, for: book.id) {
                    if originalCoverKey == nil { UserDefaults.standard.set(book.coverPath ?? "", forKey: coverKey) }
                    book.coverPath = name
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

    private var backdrop: some View {
        ZStack {
            if let image = coverImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 420)
                    .clipped()
                    .blur(radius: 40)
                    .opacity(0.55)
            } else {
                LinearGradient(colors: [Color.accentColor.opacity(0.25), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 420)
            }
            LinearGradient(colors: [.clear, Color(uiColor: .systemBackground)], startPoint: .center, endPoint: .bottom)
        }
        .frame(height: 420)
        .ignoresSafeArea(edges: .top)
    }

    private var header: some View {
        VStack(spacing: 12) {
            BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
                .frame(width: 132, height: 184)
                .bookTransitionSource(book.id)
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
                AppRouter.shared.open(book, paperColor: settings.paperColor(for: colorScheme))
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
            Text("书签与笔记 \(annotations.count)").font(.themed(.headline))
            ForEach(annotations.prefix(5)) { annotation in
                Button {
                    AppRouter.shared.open(book, paperColor: settings.paperColor(for: colorScheme), jump: .annotation(annotation.id))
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

/// 一条书签或笔记
struct AnnotationRow: View {
    let annotation: Annotation

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if annotation.isBookmark {
                Image(systemName: "bookmark.fill").foregroundStyle(.orange).font(.themed(.footnote)).padding(.top, 2)
            } else {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color(uiColor: HighlightColors.color(annotation.colorIndex)))
                    .frame(width: 4)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(annotation.text).font(.themed(.subheadline)).lineLimit(3)
                if !annotation.note.isEmpty {
                    Text(annotation.note).font(.themed(.footnote)).foregroundStyle(.secondary).lineLimit(3)
                }
                Text("\(annotation.chapterTitle) · \(annotation.createdAt.formatted(date: .abbreviated, time: .omitted))")
                    .font(.themed(.caption2))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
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
