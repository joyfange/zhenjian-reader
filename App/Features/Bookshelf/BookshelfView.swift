import SwiftUI
import UIKit
import SwiftData
import UniformTypeIdentifiers

struct BookshelfView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var settings: ReaderSettings
    @Query private var books: [Book]
    @AppStorage("shelf.gridMode") private var gridMode = true
    @State private var importing = false
    @State private var openBook: Book?
    @State private var errorMessage: String?
    @State private var searchText = ""

    private var shownBooks: [Book] {
        let sorted = books.sorted { ($0.lastReadAt ?? $0.addedAt) > ($1.lastReadAt ?? $1.addedAt) }
        guard !searchText.isEmpty else { return sorted }
        return sorted.filter {
            $0.title.localizedCaseInsensitiveContains(searchText) || $0.author.localizedCaseInsensitiveContains(searchText)
        }
    }

    static var importTypes: [UTType] {
        var types: [UTType] = [.plainText, .text, .epub]
        if let txt = UTType(filenameExtension: "txt") { types.append(txt) }
        return types
    }

    var body: some View {
        NavigationStack {
            Group {
                if books.isEmpty {
                    ContentUnavailableView {
                        Label("书架空空", systemImage: "books.vertical")
                    } description: {
                        Text("从「文件」导入 TXT 或 EPUB，开始阅读")
                    } actions: {
                        Button("导入书籍") { importing = true }
                            .glassProminentButtonStyle()
                    }
                } else if gridMode {
                    gridView
                } else {
                    listView
                }
            }
            .navigationTitle("书架")
            .navigationDestination(item: $openBook) { book in
                ReaderView(book: book, settings: settings)
            }
            .searchable(text: $searchText, prompt: "搜索书架")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        gridMode.toggle()
                    } label: {
                        Image(systemName: gridMode ? "list.bullet" : "square.grid.2x2")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        importing = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.importTypes, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): importFiles(urls)
            case .failure(let error): errorMessage = error.localizedDescription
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

    private var gridView: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96, maximum: 140), spacing: 18)], spacing: 22) {
                ForEach(shownBooks) { book in
                    Button {
                        openBook = book
                    } label: {
                        BookGridCell(book: book)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) {
                            delete(book)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
            .padding(20)
        }
    }

    private var listView: some View {
        List {
            ForEach(shownBooks) { book in
                Button {
                    openBook = book
                } label: {
                    BookListRow(book: book)
                }
                .buttonStyle(.plain)
            }
            .onDelete { offsets in
                let targets = offsets.map { shownBooks[$0] }
                for book in targets { delete(book) }
            }
        }
        .listStyle(.plain)
    }

    private func importFiles(_ urls: [URL]) {
        var failures: [String] = []
        for url in urls {
            do {
                try BookImporter.importFile(at: url, into: context)
            } catch {
                failures.append("\(url.lastPathComponent)：\(error.localizedDescription)")
            }
        }
        try? context.save()
        if !failures.isEmpty { errorMessage = failures.joined(separator: "\n") }
    }

    private func delete(_ book: Book) {
        BookStorage.delete(id: book.id)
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
            Text(book.title)
                .font(.subheadline)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(book.progressLabel)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

struct BookListRow: View {
    let book: Book

    var body: some View {
        HStack(spacing: 14) {
            BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
                .frame(width: 50, height: 70)
            VStack(alignment: .leading, spacing: 4) {
                Text(book.title).font(.headline).lineLimit(1)
                if !book.author.isEmpty {
                    Text(book.author).font(.caption).foregroundStyle(.secondary)
                }
                Text(book.currentChapterTitle.isEmpty ? "共 \(book.chapterCount) 章" : book.currentChapterTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Text(book.progressLabel)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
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
