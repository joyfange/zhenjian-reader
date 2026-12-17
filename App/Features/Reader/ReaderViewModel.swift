import SwiftUI
import UIKit

struct PagePosition: Equatable, Hashable {
    var chapter: Int
    var page: Int
}

struct ChapterLayout {
    let text: NSAttributedString
    let pages: [NSRange]
}

struct PageContent {
    let position: PagePosition
    let text: NSAttributedString
    let range: NSRange
    let chapterTitle: String
    let pageLabel: String
    let progress: Double
}

@MainActor
final class ReaderViewModel: ObservableObject {
    let book: Book
    let chapters: [Chapter]
    private let source: NSString

    @Published private(set) var position = PagePosition(chapter: 0, page: 0)
    @Published private(set) var isConfigured = false
    @Published private(set) var reloadToken = 0
    @Published var showMenu = false
    @Published var showTOC = false
    @Published var showSettings = false

    private(set) var geometry = PageGeometry(size: .zero, insets: .zero, margin: 24)
    private(set) var style: LayoutStyle = .default
    private var cache: [Int: ChapterLayout] = [:]

    init(book: Book) {
        self.book = book
        let text = BookStorage.loadText(for: book.id)
        let ns = text as NSString
        source = ns
        let loaded = BookStorage.loadChapters(for: book.id).filter { NSMaxRange(NSRange(location: $0.start, length: $0.length)) <= ns.length }
        chapters = loaded.isEmpty ? [Chapter(title: book.title, start: 0, length: ns.length)] : loaded
    }

    var currentChapterTitle: String { chapters[position.chapter].title }

    /// 尺寸或排版参数变化时重新分页，并保持当前阅读位置
    func configure(geometry newGeometry: PageGeometry, style newStyle: LayoutStyle) {
        guard newGeometry.size.width > 0, newGeometry.size.height > 0 else { return }
        if isConfigured && newGeometry == geometry && newStyle == style { return }

        let anchorChapter: Int
        let anchorOffset: Int
        if isConfigured {
            anchorChapter = position.chapter
            anchorOffset = offset(of: position)
        } else {
            anchorChapter = min(max(book.chapterIndex, 0), chapters.count - 1)
            anchorOffset = book.chapterOffset
        }

        geometry = newGeometry
        style = newStyle
        cache.removeAll()

        let pages = layout(for: anchorChapter).pages
        let pageIndex = pages.lastIndex(where: { $0.location <= anchorOffset }) ?? 0
        position = PagePosition(chapter: anchorChapter, page: pageIndex)
        isConfigured = true
        reloadToken += 1
    }

    func layout(for index: Int) -> ChapterLayout {
        if let cached = cache[index] { return cached }
        let chapter = chapters[index]
        let raw = source.substring(with: NSRange(location: chapter.start, length: chapter.length))
        let text = ChapterTypesetter.make(title: chapter.title, raw: raw, style: style)
        let layout = ChapterLayout(text: text, pages: Paginator.paginate(text, size: geometry.textFrame.size))
        if cache.count > 6 {
            cache = cache.filter { abs($0.key - index) <= 2 }
        }
        cache[index] = layout
        return layout
    }

    private func offset(of p: PagePosition) -> Int {
        let pages = layout(for: p.chapter).pages
        return p.page < pages.count ? pages[p.page].location : 0
    }

    func position(after p: PagePosition) -> PagePosition? {
        let pages = layout(for: p.chapter).pages
        if p.page + 1 < pages.count { return PagePosition(chapter: p.chapter, page: p.page + 1) }
        if p.chapter + 1 < chapters.count { return PagePosition(chapter: p.chapter + 1, page: 0) }
        return nil
    }

    func position(before p: PagePosition) -> PagePosition? {
        if p.page > 0 { return PagePosition(chapter: p.chapter, page: p.page - 1) }
        if p.chapter > 0 {
            let pages = layout(for: p.chapter - 1).pages
            return PagePosition(chapter: p.chapter - 1, page: max(pages.count - 1, 0))
        }
        return nil
    }

    func progress(of p: PagePosition) -> Double {
        let count = max(layout(for: p.chapter).pages.count, 1)
        return (Double(p.chapter) + Double(p.page + 1) / Double(count)) / Double(max(chapters.count, 1))
    }

    func content(for p: PagePosition) -> PageContent {
        let layout = layout(for: p.chapter)
        let range = p.page < layout.pages.count ? layout.pages[p.page] : NSRange(location: 0, length: 0)
        return PageContent(position: p, text: layout.text, range: range,
                           chapterTitle: chapters[p.chapter].title,
                           pageLabel: "\(p.page + 1)/\(layout.pages.count)",
                           progress: progress(of: p))
    }

    /// 翻页完成后记录进度
    func didShow(_ p: PagePosition) {
        position = p
        book.chapterIndex = p.chapter
        book.chapterOffset = offset(of: p)
        book.progress = progress(of: p)
        book.lastReadAt = Date()
        book.currentChapterTitle = chapters[p.chapter].title
    }

    func jump(toChapter index: Int) {
        guard chapters.indices.contains(index) else { return }
        didShow(PagePosition(chapter: index, page: 0))
        reloadToken += 1
    }
}
