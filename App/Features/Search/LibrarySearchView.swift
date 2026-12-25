import SwiftUI
import SwiftData

/// 搜索：书名作者即时筛选；「搜索正文」在全书架里找，结果带上下文，点了直达那一页
struct LibrarySearchView: View {
    /// 只在点按时读（开书取纸色等），不订阅变化（见 ReaderSettings.shared）
    private var settings: ReaderSettings { .shared }
    @Environment(\.colorScheme) private var colorScheme
    @Query private var allBooks: [Book]
    @ObservedObject private var privacy = PrivateShelf.shared
    /// 私密书架锁着时，私密书不参与书名和正文搜索（v0.63.0）
    private var books: [Book] { privacy.visible(allBooks) }
    @AppStorage("search.recent") private var recentRaw = ""

    @State private var query = ""
    @State private var results: [BookResult] = []
    @State private var searchedQuery = ""
    @State private var searching = false
    @State private var task: Task<Void, Never>?

    struct BookResult: Identifiable {
        let id: UUID
        let title: String
        let hits: [SearchHit]
    }

    /// 搜完以后私密书又藏起来了：它的结果也不再显示
    private var shownResults: [BookResult] { results.filter { !privacy.isHidden($0.id) } }

    private var recent: [String] { recentRaw.split(separator: "\n").map(String.init) }

    private var matchedBooks: [Book] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return [] }
        return books.filter { $0.title.localizedCaseInsensitiveContains(text) || $0.author.localizedCaseInsensitiveContains(text) }
            .sorted { ($0.lastReadAt ?? $0.addedAt) > ($1.lastReadAt ?? $1.addedAt) }
    }

    var body: some View {
        NavigationStack { ThemePageContainer(scope: .search) {
            List { Group {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    recentSection
                } else {
                    if !matchedBooks.isEmpty {
                        Section("书籍") {
                            ForEach(matchedBooks) { book in
                                NavigationLink {
                                    BookDetailView(book: book).hidesRootTabBar()
                                } label: {
                                    HStack(spacing: 12) {
                                        BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
                                            .frame(width: 34, height: 47)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(book.title).lineLimit(1)
                                            Text(book.author.isEmpty ? book.progressLabel : "\(book.author) · \(book.progressLabel)")
                                                .font(.themed(.caption))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    Section {
                        Button {
                            runFullText()
                        } label: {
                            HStack {
                                Label("在所有书的正文里搜索「\(query.trimmingCharacters(in: .whitespaces))」", systemImage: "text.magnifyingglass")
                                Spacer()
                                if searching { ProgressView() }
                            }
                        }
                        .disabled(searching)
                    }
                    if !searching && searchedQuery == query.trimmingCharacters(in: .whitespaces) && results.isEmpty {
                        Text("正文里没有找到").foregroundStyle(.secondary)
                    }
                    ForEach(shownResults) { result in
                        Section {
                            ForEach(result.hits) { hit in
                                Button {
                                    open(result.id, hit: hit)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(hit.chapterTitle).font(.themed(.caption)).foregroundStyle(.secondary).lineLimit(1)
                                        highlighted(hit.snippet, keyword: searchedQuery)
                                            .font(.themed(.subheadline))
                                            .lineLimit(3)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        } header: {
                            Text("《\(result.title)》 \(result.hits.count) 处").textCase(nil)
                        }
                    }
                }
            }.glassListRow() }
            .scrollContentBackground(.hidden)
            .navigationTitle("搜索")
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "书名、作者或正文")
            .onSubmit(of: .search) { runFullText() }
            .onChange(of: query) { _, _ in
                if query.trimmingCharacters(in: .whitespaces) != searchedQuery {
                    task?.cancel()
                    searching = false
                    results = []
                }
            }
        } }
    }

    @ViewBuilder
    private var recentSection: some View {
        if recent.isEmpty {
            Section {
                Text("可以搜书名、作者，也可以在所有书的正文里找一句话。")
                    .font(.themed(.subheadline))
                    .foregroundStyle(.secondary)
            }
        } else {
            Section {
                ForEach(recent, id: \.self) { item in
                    Button {
                        query = item
                        runFullText()
                    } label: {
                        Label(item, systemImage: "clock.arrow.circlepath")
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                HStack {
                    Text("最近搜索")
                    Spacer()
                    Button("清除") { recentRaw = "" }.font(.themed(.caption))
                }
            }
        }
    }

    private func highlighted(_ text: String, keyword: String) -> Text {
        guard !keyword.isEmpty else { return Text(text) }
        var attributed = AttributedString(text)
        var searchStart = attributed.startIndex
        while let range = attributed[searchStart...].range(of: keyword, options: .caseInsensitive) {
            attributed[range].foregroundColor = .accentColor
            attributed[range].font = .subheadline.weight(.semibold)
            searchStart = range.upperBound
        }
        return Text(attributed)
    }

    private func remember(_ text: String) {
        var items = recent.filter { $0 != text }
        items.insert(text, at: 0)
        recentRaw = items.prefix(10).joined(separator: "\n")
    }

    private func open(_ bookID: UUID, hit: SearchHit) {
        guard let book = books.first(where: { $0.id == bookID }) else { return }
        AppRouter.shared.open(book, paperColor: settings.paperColor(for: colorScheme),
                              jump: .search(hit, query: searchedQuery), fromCover: false)
    }

    private struct Target: Sendable {
        let id: UUID
        let title: String
        let isEPUB: Bool
        let processor: TextProcessor
    }

    private func runFullText() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        remember(text)
        task?.cancel()
        searching = true
        searchedQuery = text
        results = []
        let store = ReplaceRuleStore.shared
        let targets = books
            .filter { $0.format != "pdf" }
            .sorted { ($0.lastReadAt ?? $0.addedAt) > ($1.lastReadAt ?? $1.addedAt) }
            .map { book in
                Target(id: book.id, title: book.title, isEPUB: ["epub", "md", "cbz", "mobi"].contains(book.format),
                       processor: store.processor(bookTitle: book.title, conversion: settings.chineseConversion))
            }
        task = Task {
            for target in targets {
                if Task.isCancelled { return }
                let hits = await Task.detached(priority: .userInitiated) {
                    Self.search(text, in: target)
                }.value
                if Task.isCancelled { return }
                if !hits.isEmpty { results.append(BookResult(id: target.id, title: target.title, hits: hits)) }
            }
            searching = false
        }
    }

    /// 在一本书里找，最多 30 处
    nonisolated private static func search(_ needle: String, in target: Target) -> [SearchHit] {
        let chapters = BookStorage.loadChapters(for: target.id)
        let source = target.isEPUB ? ("" as NSString) : (BookStorage.loadText(for: target.id) as NSString)
        let root = BookStorage.contentDirectory(for: target.id)
        var hits: [SearchHit] = []
        for (index, chapter) in chapters.enumerated() {
            if hits.count >= 30 { break }
            let plain = ReaderViewModel.plainText(of: chapter, source: source, root: root, isEPUB: target.isEPUB)
            let text = (target.processor.isIdentity ? plain : target.processor.content(plain)) as NSString
            var range = NSRange(location: 0, length: text.length)
            var occurrence = 0
            while hits.count < 30 {
                let found = text.range(of: needle, options: [.caseInsensitive], range: range)
                if found.location == NSNotFound { break }
                let start = max(0, found.location - 18)
                let end = min(text.length, NSMaxRange(found) + 30)
                let snippet = text.substring(with: NSRange(location: start, length: end - start))
                    .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
                let title = target.processor.isIdentity ? chapter.title : target.processor.title(chapter.title)
                hits.append(SearchHit(chapter: index, chapterTitle: title, occurrence: occurrence,
                                      snippet: (start > 0 ? "…" : "") + snippet))
                occurrence += 1
                range = NSRange(location: NSMaxRange(found), length: text.length - NSMaxRange(found))
            }
        }
        return hits
    }
}
