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
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var settings: ReaderSettings
    @Query private var books: [Book]
    @AppStorage("shelf.gridMode") private var gridMode = false
    @AppStorage("shelf.filter") private var filterRaw = ShelfFilter.all.rawValue
    @State private var openBook: Book?
    @State private var errorMessage: String?
    @State private var searchText = ""
    @State private var isImporting = false
    @ObservedObject private var speech = ReadAloudController.shared

    private var filter: ShelfFilter { ShelfFilter(rawValue: filterRaw) ?? .all }

    private var sortedBooks: [Book] {
        books.sorted { ($0.lastReadAt ?? $0.addedAt) > ($1.lastReadAt ?? $1.addedAt) }
    }

    private var shownBooks: [Book] {
        let filtered = sortedBooks.filter { filter.contains($0) }
        guard !searchText.isEmpty else { return filtered }
        return filtered.filter {
            $0.title.localizedCaseInsensitiveContains(searchText) || $0.author.localizedCaseInsensitiveContains(searchText)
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
        NavigationStack {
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
            .overlay(alignment: .bottom) {
                if speech.isActive, openBook == nil {
                    ReadAloudMiniBar(speech: speech) { openSpeakingBook() }
                        .padding(.bottom, Self.miniBarBottom)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.22), value: speech.isActive)
            .overlay {
                if isImporting {
                    ProgressView("正在导入…")
                        .padding(.horizontal, 28)
                        .padding(.vertical, 20)
                        .glassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                }
            }
            .searchable(text: $searchText, prompt: "搜索书名或作者")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { gridMode.toggle() }
                    } label: {
                        Image(systemName: gridMode ? "list.bullet" : "square.grid.2x2")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        presentImporter()
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
        }
        .fullScreenCover(item: $openBook) { book in
            if book.format == "pdf" {
                PDFReaderView(book: book, settings: settings) { closeReader() }
            } else {
                ReaderView(book: book, settings: settings) { closeReader() }
            }
        }
        .onOpenURL { url in importFiles([url]) }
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
                if searchText.isEmpty, let recent = recentBook {
                    ContinueReadingCard(book: recent) { open(recent) }
                }
                filterBar
                if shownBooks.isEmpty {
                    Text(searchText.isEmpty ? "这个分类里还没有书" : "没有找到相关的书")
                        .font(.subheadline)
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

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(ShelfFilter.allCases) { item in
                        let count = books.filter { item.contains($0) }.count
                        let selected = item == filter
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { filterRaw = item.rawValue }
                        } label: {
                            HStack(spacing: 5) {
                                Text(item.name).font(.subheadline.weight(selected ? .semibold : .regular))
                                Text("\(count)").font(.caption.monospacedDigit()).opacity(0.6)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .foregroundStyle(selected ? Color(uiColor: .systemBackground) : Color.primary)
                            .background {
                                if selected { Capsule().fill(Color.primary) }
                            }
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .glassPanel(in: Capsule(), interactive: true)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var gridView: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96, maximum: 140), spacing: 16, alignment: .top)],
                  alignment: .leading, spacing: 20) {
            ForEach(shownBooks) { book in
                Button {
                    open(book)
                } label: {
                    BookGridCell(book: book)
                }
                .buttonStyle(.plain)
                .contextMenu { deleteButton(book) }
            }
        }
        .padding(.top, 4)
    }

    private var listView: some View {
        LazyVStack(spacing: 12) {
            ForEach(shownBooks) { book in
                Button {
                    open(book)
                } label: {
                    BookListCard(book: book)
                }
                .buttonStyle(.plain)
                .contextMenu { deleteButton(book) }
            }
        }
    }

    private func deleteButton(_ book: Book) -> some View {
        Button(role: .destructive) {
            delete(book)
        } label: {
            Label("删除", systemImage: "trash")
        }
    }

    private func presentImporter() {
        DocumentPicker.shared.present(types: Self.importTypes, allowsMultiple: true) { urls in
            importFiles(urls)
        }
    }

    private func open(_ book: Book) {
        guard openBook == nil else { return }
        let cover = BookStorage.coverURL(relativePath: book.coverPath).flatMap { ReaderImageCache.image(at: $0.path) }
        let paper = settings.effectivePalette(systemDark: colorScheme == .dark).backgroundColor
        BookOpener.open(bookID: book.id, coverImage: cover, paperColor: paper) {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { openBook = book }
        }
    }

    /// iOS 26 的搜索框在底部，迷你播放条放在它上面
    private static var miniBarBottom: CGFloat {
        if #available(iOS 26, *) { return 64 }
        return 10
    }

    private func openSpeakingBook() {
        guard let id = speech.bookID, let book = books.first(where: { $0.id == id }) else {
            speech.stop()
            return
        }
        open(book)
    }

    private func closeReader() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { openBook = nil }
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

    private func delete(_ book: Book) {
        if speech.bookID == book.id { speech.stop() }
        BookTransitionCenter.shared.forget(book.id)
        ShelfInfoCache.forget(book.id)
        BookStorage.delete(id: book.id)
        let id = book.id
        if let notes = try? context.fetch(FetchDescriptor<Annotation>(predicate: #Predicate<Annotation> { $0.bookID == id })) {
            for note in notes { context.delete(note) }
        }
        context.delete(book)
        try? context.save()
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
                .font(.subheadline)
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(book.progressLabel)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// 列表卡片（参照 legado）：封面、书名与格式标签、作者与未读章数、读到哪里、最新章节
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
                        .font(.headline)
                        .lineLimit(1)
                    FormatTag(format: book.format)
                }
                Text("\(book.author.isEmpty ? "作者未知" : book.author) · \(unreadCount) 章未读")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(book.lastReadAt == nil || book.currentChapterTitle.isEmpty ? "尚未开始阅读" : "读至 \(book.currentChapterTitle)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let last = ShelfInfoCache.lastChapterTitle(for: book) {
                    Text(last)
                        .font(.subheadline)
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

/// 书架顶部的「继续阅读」卡片
struct ContinueReadingCard: View {
    let book: Book
    let action: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
                .frame(width: 52, height: 72)
            VStack(alignment: .leading, spacing: 6) {
                Text(book.title).font(.headline).lineLimit(1)
                Text(book.currentChapterTitle.isEmpty ? "第 \(book.chapterIndex + 1) 章" : book.currentChapterTitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    ProgressView(value: min(max(book.progress, 0), 1))
                        .tint(.primary)
                    Text(String(format: "%.0f%%", book.progress * 100))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: action) {
                HStack(spacing: 4) {
                    Text("继续")
                    Image(systemName: "arrow.right")
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 4)
            }
            .glassProminentButtonStyle()
        }
        .padding(14)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture(perform: action)
        .glassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: true)
    }
}

private struct FormatTag: View {
    let format: String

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

    var body: some View {
        Text(label.0)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(label.1)
            .background(label.1.opacity(0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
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

    private var coverImage: UIImage? {
        guard let url = BookStorage.coverURL(relativePath: coverPath) else { return nil }
        return ReaderImageCache.image(at: url.path)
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
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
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
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1)
                }
            }
            .padding(EdgeInsets(top: 12, leading: 13, bottom: 10, trailing: 8))
        }
    }
}
