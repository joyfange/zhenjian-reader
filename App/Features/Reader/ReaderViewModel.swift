import SwiftUI
import UIKit
import QuartzCore
import CoreText
import SwiftData
import Combine

struct PagePosition: Equatable, Hashable {
    var chapter: Int
    var page: Int
}

struct ChapterLayout {
    let text: NSAttributedString
    let framesetter: CTFramesetter
    let pages: [NSRange]
    var backgroundImagePath: String? = nil
    /// EPUB 元素锚点在排版文本里的位置
    var anchors: [String: Int] = [:]
}

/// EPUB 书内目录的一项（可能指向某章中间的锚点、可能有层级）
struct NavEntry: Identifiable {
    let id: Int
    let title: String
    let level: Int
    let chapter: Int
    let fragment: String?
}

/// 画在页面上的高亮（章节排版文本里的范围）
struct PageHighlight {
    let range: NSRange
    let color: UIColor
    /// 有笔记（想法）：荧光笔下面加虚线，其他样式在末尾加一个小圆点
    let underline: Bool
    /// 划线样式（选区、朗读、搜索都是荧光笔式底色）
    var style: HighlightStyle = .marker
    /// 对应的划线（点想法标记时找回它）；选区、朗读、搜索为 nil
    var annotationID: UUID? = nil
    /// 画不画线：擦掉了线、只留想法的为 false（只画想法标记）
    var drawsLine = true
}

/// 正在选中的文字（新选中，或点中已有的高亮）
struct TextSelection: Equatable {
    let chapter: Int
    let range: NSRange
    let text: String
    var annotationID: UUID?
}

/// 全文搜索结果
struct SearchHit: Identifiable, Hashable {
    let id = UUID()
    let chapter: Int
    let chapterTitle: String
    /// 本章第几次出现（从 0 开始）
    let occurrence: Int
    let snippet: String
}

struct PageContent {
    let position: PagePosition
    let framesetter: CTFramesetter
    let range: NSRange
    var backgroundImagePath: String? = nil
    let chapterTitle: String
    let pageLabel: String
    let progress: Double
    var highlights: [PageHighlight] = []
    var isBookmarked = false
    var vertical = false
    /// 页眉页脚用的数据
    var tips = ReaderTipValues()
}

/// 把一章排成阅读页用的富文本：阅读页和标题样式的预览（真实章节）共用这一套，预览和阅读页一模一样
struct ChapterTextBuilder: @unchecked Sendable {
    let isEPUB: Bool
    let chapters: [Chapter]
    let rawChapters: [Chapter]
    let source: NSString
    let processor: TextProcessor
    let contentRoot: URL

    struct Output {
        var text: NSAttributedString
        var background: String?
        var anchors: [String: Int]
    }

    func make(index: Int, style: LayoutStyle, geometry: PageGeometry) -> Output {
        let chapter = chapters[index]
        var text: NSAttributedString
        var background: String?
        var anchors: [String: Int] = [:]
        if isEPUB {
            if let href = chapter.href {
                // 每次都重新转换：标题替换会改动转换结果里的块装饰（位置平移），不能复用上一次的结果
                let converted = HTMLAttributedConverter.convert(fileURL: contentRoot.appending(path: href), style: style,
                                                                maxImageSize: geometry.textFrame.size,
                                                                bleedWidth: geometry.size.width)
                var base: NSAttributedString = converted.text
                anchors = converted.anchors
                // 章节标题样式：把章首的 h1–h3 换成标题样式排出的标题（和 TXT 一样）；在替换净化之前做，位置才准
                // 章节里没有 h1–h3 时（标题样式开了「按目录补标题」）：第一段就是章名就换掉它，否则在章首补一个
                var headingRange = converted.titleRange
                if headingRange == nil, let titleStyle = style.chapterTitle, titleStyle.cleanup.insertMissing, !style.vertical,
                   ChapterTitleTypesetter.hasVisibleText(base) {
                    headingRange = ChapterTitleTypesetter.missingHeadingRange(in: base, chapterTitle: chapter.title)
                }
                if let range = headingRange,
                   let result = ChapterTitleTypesetter.replaceHeading(in: base, range: range, chapterTitle: chapter.title,
                                                                      layout: style, geometry: geometry, chapterIndex: index) {
                    base = result.text
                    let used = result.range
                    anchors = anchors.mapValues { $0 >= NSMaxRange(used) ? $0 + result.delta : min($0, used.location) }
                }
                if processor.isIdentity {
                    text = base
                } else {
                    let processed = NSMutableAttributedString(attributedString: base)
                    processor.content(processed)
                    text = processed
                }
                background = converted.backgroundImagePath
                // 正则高亮：EPUB 正文也生效
                if !style.highlightRules.isEmpty, text.length > 0 {
                    let marked = NSMutableAttributedString(attributedString: text)
                    ReaderHighlighter.apply(style.highlightRules, to: marked, range: NSRange(location: 0, length: marked.length),
                                            dark: style.palette.isDark, vertical: style.vertical)
                    text = marked
                }
                if style.vertical {
                    let vertical = NSMutableAttributedString(attributedString: text)
                    VerticalText.prepare(vertical, bodyStart: 0, indent: 4, advance: CGFloat(style.fontSize) + style.kern)
                    text = vertical
                }
                anchors = anchors.mapValues { min($0, text.length) }
            } else {
                text = ChapterTypesetter.make(title: chapter.title, raw: "无法读取本章内容", style: style)
            }
        } else {
            var raw = source.substring(with: NSRange(location: chapter.start, length: chapter.length))
            if !processor.isIdentity {
                raw = processor.content(ReaderViewModel.dropLeadingTitle(raw, title: rawChapters[index].title))
            }
            text = ChapterTypesetter.make(title: chapter.title, raw: raw, style: style, width: geometry.textFrame.width,
                                          chapterIndex: index, geometry: geometry)
        }
        return Output(text: text, background: background, anchors: anchors)
    }
}

@MainActor
final class ReaderViewModel: ObservableObject {
    let book: Book
    /// 显示用的章节（章节名已做替换净化与繁简转换）
    private(set) var chapters: [Chapter] {
        didSet { chapterTitles = chapters.map(\.title) }
    }
    /// 章节名列表（阅读设置弹窗用；只在章节变化时重算，拖滑杆时不用每次把几千章的名字再拼一遍）
    private(set) var chapterTitles: [String] = []
    /// 存储里的原始章节
    private var rawChapters: [Chapter]
    private let source: NSString
    /// 替换净化 + 繁简转换
    private var processor = TextProcessor.none

    @Published private(set) var position = PagePosition(chapter: 0, page: 0)
    @Published private(set) var isConfigured = false
    @Published private(set) var reloadToken = 0
    @Published var showMenu = false
    /// 书签加入 / 移除的提示（顶部按钮、下拉都走 toggleBookmark）
    struct BookmarkToast: Equatable {
        let id = UUID()
        let added: Bool
    }
    @Published var bookmarkToast: BookmarkToast?
    /// 其他一次性提示（复制成功、休息提醒等）：顶部一颗不挡手的胶囊
    struct ReaderToast: Equatable {
        let id = UUID()
        let text: String
        let icon: String
        var seconds: Double = 1.6
    }
    @Published var toast: ReaderToast?

    func showToast(_ text: String, icon: String = "checkmark.circle.fill", seconds: Double = 1.6) {
        toast = ReaderToast(text: text, icon: icon, seconds: seconds)
    }

    /// 选区在窗口里的位置（由翻页控制器算好）：选中条放在不挡住选区的一边
    @Published var selectionScreenRect: CGRect?

    /// 阅读页上浮着的 SwiftUI 面板（想法气泡、选中条、返回胶囊、朗读面板）在窗口里的位置：
    /// 翻页手势不接这些区域里的触摸，点面板上的按钮不会被当成点正文（翻页、收起面板）
    var overlayRects: [String: CGRect] = [:]

    func isOverOverlay(_ windowPoint: CGPoint) -> Bool {
        // 只看正在显示的面板：面板收起后残留的位置不会挡住翻页
        var active: [String] = []
        if notePeek != nil { active.append(OverlayKey.notePeek) }
        if selection != nil { active.append(OverlayKey.selection) }
        if jumpOrigin != nil { active.append(OverlayKey.jumpBack) }
        if showReadAloud { active.append(OverlayKey.readAloud) }
        if autoPaging && !showMenu && selection == nil { active.append(OverlayKey.autoPage) }
        if layoutPanel != nil { active.append(OverlayKey.layoutPanel) }
        return active.contains { overlayRects[$0]?.contains(windowPoint) == true }
    }

    enum OverlayKey {
        static let notePeek = "notePeek"
        static let selection = "selection"
        static let jumpBack = "jumpBack"
        static let readAloud = "readAloud"
        static let autoPage = "autoPage"
        static let layoutPanel = "layoutPanel"
    }

    /// 底部浮层（自动翻页条、返回胶囊、朗读跟随提示）离底部安全区的距离：放在页脚文字上方 12pt，永不压住页脚。
    /// 页脚关掉时离安全区 12pt
    var bottomChromeClearance: CGFloat {
        let g = geometry
        guard g.showFooter, g.size.height > 0 else { return 12 }
        let occupied = g.size.height - g.footerFrame.minY
        return min(max(occupied - g.insets.bottom, 0), 160) + 12
    }

    // MARK: 跳转后返回（目录、搜索、笔记、进度条跳走后，可以一键回到跳之前读到的地方）

    struct JumpOrigin: Equatable {
        let id = UUID()
        let chapter: Int
        let offset: Int
        let title: String
        let progress: Double
    }
    @Published private(set) var jumpOrigin: JumpOrigin?
    /// 跳转完成时的翻页计数：之后往下读了几页就不再提示返回
    private var jumpTurnMark = 0

    // MARK: 自动翻页

    /// 自动翻页进行中
    @Published private(set) var autoPaging = false
    /// 每页停留秒数
    @Published var autoPageSeconds: Double = {
        let stored = UserDefaults.standard.double(forKey: "reader.autoPageSeconds")
        return stored >= 3 ? stored : 15
    }() {
        didSet {
            UserDefaults.standard.set(autoPageSeconds, forKey: "reader.autoPageSeconds")
        }
    }
    func startAutoPage() {
        if speech.isActive, speech.vm === self { speech.stop() }
        autoPaging = true
        showMenu = false
    }

    func stopAutoPage() {
        if autoPaging { autoPaging = false }
    }

    /// 背景不压暗、正文还能翻页的弹窗（阅读设置、笔记颜色与划线）开着：点正文只收起弹窗，不呼出菜单、不选字
    var backgroundSheetOpen: Bool { showSettings || showNoteSettings || layoutPanel != nil }

    /// 排版浮窗（v0.61.0）：浮在真实页面上改正文、页面边距、页眉页脚；nil 为收起。值是打开时定位到的那一栏
    @Published var layoutPanel: ReaderLayoutSection?

    /// 收起背景可交互的弹窗和排版浮窗（点正文时）
    func closeBackgroundPanels() {
        if showSettings { showSettings = false }
        if showNoteSettings { showNoteSettings = false }
        if layoutPanel != nil { layoutPanel = nil }
    }

    /// 菜单、面板、选择打开时自动阅读暂停
    var autoPagePaused: Bool {
        showMenu || selection != nil || showTOC || showSettings || showSearch || showReadAloud || layoutPanel != nil
    }
    @Published var showTOC = false
    @Published var showSettings = false {
        // 每次打开都从半屏开始，并且和打开放在同一次更新里（v0.64.3）：以前在 onChange 里打开之后才改档位，
        // 上次停在小档 / 全屏时，弹窗先按旧档位弹出来、紧接着又跳到半屏，看起来卡一下
        didSet { if showSettings && !oldValue { settingsDetent = .medium } }
    }
    /// 阅读设置弹窗当前的档位（小档 / 半屏 / 全屏）
    @Published var settingsDetent: PresentationDetent = .medium
    /// 阅读设置打开哪一类（样式面板的入口）
    @Published var settingsFocus: ReaderSettingsSheet.Focus = .all
    /// 目录打开时停在哪一页：0 目录，1 书签，2 笔记
    @Published var tocTab = 0
    /// 书籍卡片「替换净化」：直接打开净化规则
    @Published var showReplaceRules = false
    @Published var showSearch = false
    /// 上次的全文搜索（关键词、结果、点开的那一条）：再打开搜索时接着看
    struct LastSearch {
        let query: String
        let results: [SearchHit]
        var openedID: UUID?
    }
    var lastSearch: LastSearch?
    @Published var showReadAloud = false
    var speech: ReadAloudController { .shared }
    /// 听书正在读的句子
    private var speechMark: (chapter: Int, range: NSRange)?
    /// 高亮、书签变化或选中变化时递增：只重画当前可见页
    @Published private(set) var decorationToken = 0
    @Published var selection: TextSelection? {
        didSet { if oldValue != selection { decorationToken += 1 } }
    }
    @Published private(set) var annotations: [Annotation] = []
    @Published var noteEditing: Annotation?
    /// 点想法标记弹出的想法气泡：哪条划线、标记在窗口里的位置
    struct NotePeek: Equatable {
        let id: UUID
        let anchor: CGRect
    }
    @Published var notePeek: NotePeek?
    /// 笔记颜色与划线设置
    @Published var showNoteSettings = false
    /// 选中文字后新建的净化规则（主流阅读软件）
    @Published var replaceDraft: ReplaceRule?
    /// 搜索跳转后标出的关键词
    private var searchMark: (chapter: Int, range: NSRange)?
    private var context: ModelContext?
    private var resolvedHighlights: [Int: [(Annotation, NSRange)]] = [:]

    private(set) var geometry = PageGeometry(size: .zero, insets: .zero, margin: 24)
    /// 这次打开阅读页的时间（页眉页脚「本次阅读时长」）
    let sessionStart = Date()
    /// 这次翻过的页数（估算「本章剩余时间」）
    private var pagesTurned = 0
    private var secondsPerPage: Double? {
        guard pagesTurned >= 5 else { return nil }
        return min(max(Date().timeIntervalSince(sessionStart) / Double(pagesTurned), 5), 300)
    }
    private(set) var style: LayoutStyle = .default
    private var cache: [Int: ChapterLayout] = [:]

    private let isEPUB: Bool
    private let contentRoot: URL

    /// 排一章用的材料（章节、原文、净化规则）：阅读页排版和标题预览共用
    var textBuilder: ChapterTextBuilder {
        ChapterTextBuilder(isEPUB: isEPUB, chapters: chapters, rawChapters: rawChapters, source: source,
                           processor: processor, contentRoot: contentRoot)
    }

    /// 标题样式预览用的真实章节（当前章，或从目录挑的一章）
    var titleChapterSource: TitleChapterSource? {
        guard isConfigured, chapters.indices.contains(position.chapter) else { return nil }
        return TitleChapterSource(builder: textBuilder, currentIndex: position.chapter, id: book.id.uuidString)
    }

    init(book: Book) {
        self.book = book
        // Markdown 与漫画在导入时已转成 XHTML 章节，和 EPUB 走同一套排版
        isEPUB = ["epub", "md", "cbz", "mobi"].contains(book.format)
        contentRoot = BookStorage.contentDirectory(for: book.id)
        let loaded = BookStorage.loadChapters(for: book.id)
        if isEPUB {
            source = ""
            let valid = loaded.filter { $0.href != nil }
            rawChapters = valid.isEmpty ? [Chapter(title: book.title, start: 0, length: 0, href: nil)] : valid
        } else {
            let ns = BookStorage.loadText(for: book.id) as NSString
            source = ns
            let valid = loaded.filter { $0.start >= 0 && $0.length >= 0 && NSMaxRange(NSRange(location: $0.start, length: $0.length)) <= ns.length }
            rawChapters = valid.isEmpty ? [Chapter(title: book.title, start: 0, length: ns.length)] : valid
        }
        chapters = rawChapters
        chapterTitles = rawChapters.map(\.title)
    }

    var isTXT: Bool { !isEPUB }
    /// 当前是竖排（列从右往左，翻页方向随之反过来）
    var isVertical: Bool { style.vertical }

    /// TXT 全文（目录规则预览用）
    var sourceText: String { source as String }

    private func rebuildDisplayChapters() {
        guard !processor.isIdentity else {
            chapters = rawChapters
            return
        }
        chapters = rawChapters.map { chapter in
            var copy = chapter
            copy.title = processor.title(chapter.title)
            return copy
        }
    }

    /// 换一种目录规则重新分章（仅 TXT）：保存新目录，跳到原来读到的那一章
    func replaceChapters(_ newChapters: [Chapter]) {
        guard !isEPUB, !newChapters.isEmpty else { return }
        if speech.vm === self { speech.stop() }
        // 估算当前页在全文里的位置
        let old = rawChapters[min(position.chapter, rawChapters.count - 1)]
        let layoutLength = max(layout(for: position.chapter).text.length, 1)
        let ratio = min(max(Double(offset(of: position)) / Double(layoutLength), 0), 1)
        let absolute = old.start + Int(Double(old.length) * ratio)
        try? BookStorage.saveChapters(newChapters, for: book.id)
        rawChapters = newChapters
        rebuildDisplayChapters()
        book.chapterCount = newChapters.count
        cache.removeAll()
        resolvedHighlights.removeAll()
        searchMark = nil
        selection = nil
        let target = newChapters.lastIndex(where: { $0.start <= absolute }) ?? 0
        let pages = layout(for: target).pages
        let local = Double(absolute - newChapters[target].start) / Double(max(newChapters[target].length, 1))
        let approx = Int(local * Double(layout(for: target).text.length))
        let page = pages.lastIndex(where: { $0.location <= approx }) ?? 0
        didShow(PagePosition(chapter: target, page: page))
        reloadToken += 1
    }

    /// 去掉正文开头和章节名相同的那一行（处理前先去掉，免得章节名改写后正文里又多出一行原标题）
    nonisolated static func dropLeadingTitle(_ raw: String, title: String) -> String {
        let trimSet = ChapterTypesetter.trimSet
        let cleanTitle = title.trimmingCharacters(in: trimSet)
        guard !cleanTitle.isEmpty else { return raw }
        guard let first = raw.firstIndex(where: { !$0.isWhitespace && $0 != "\u{3000}" }) else { return raw }
        let lineEnd = raw[first...].firstIndex(of: "\n") ?? raw.endIndex
        guard raw[first..<lineEnd].trimmingCharacters(in: trimSet) == cleanTitle else { return raw }
        return String(raw[lineEnd...])
    }

    var currentChapterTitle: String { chapters[position.chapter].title }

    /// 当前章开头几段正文（标题样式预览用真实内容）
    private var sampleCache: (chapter: Int, token: Int, text: String)?

    var currentChapterSample: String {
        guard isConfigured, chapters.indices.contains(position.chapter) else { return "" }
        // 阅读页每次刷新都会取它（阅读设置弹窗的参数）：同一章、同一次排版只算一次
        if let cached = sampleCache, cached.chapter == position.chapter, cached.token == reloadToken { return cached.text }
        let text = makeChapterSample()
        sampleCache = (position.chapter, reloadToken, text)
        return text
    }

    private func makeChapterSample() -> String {
        let title = chapters[position.chapter].title.trimmingCharacters(in: .whitespacesAndNewlines)
        let paragraphs = layout(for: position.chapter).text.string
            .components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}\u{FFFC}"))) }
            .filter { !$0.isEmpty && $0 != title && !title.contains($0) }
        return paragraphs.prefix(4).map { String($0.prefix(220)) }.joined(separator: "\n")
    }

    // MARK: 重排合并（v0.60.9）
    //
    // 拖字号、间距、页眉页脚边距这类滑杆时，排版参数每一格都在变；以前每变一次就整章重新分页（还要重画标题头图），
    // 主线程一直被占着，滑杆和页面都一顿一顿的。现在第一次立刻排，之后的变化合并起来，两次重排之间至少留 0.1 秒给界面，
    // 最后停下来的那一次一定会排上。

    private var pendingConfigure: (geometry: PageGeometry, style: LayoutStyle)?
    private var configureScheduled = false
    private var lastConfigureEnd: CFTimeInterval = 0
    private static let relayoutInterval: CFTimeInterval = 0.1

    func requestConfigure(geometry newGeometry: PageGeometry, style requestedStyle: LayoutStyle) {
        pendingConfigure = (newGeometry, requestedStyle)
        guard isConfigured else {
            flushConfigure()
            return
        }
        guard !configureScheduled else { return }
        let wait = Self.relayoutInterval - (CACurrentMediaTime() - lastConfigureEnd)
        if wait <= 0 {
            flushConfigure()
        } else {
            configureScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                guard let self else { return }
                self.configureScheduled = false
                self.flushConfigure()
            }
        }
    }

    private func flushConfigure() {
        guard let next = pendingConfigure else { return }
        pendingConfigure = nil
        configure(geometry: next.geometry, style: next.style)
        lastConfigureEnd = CACurrentMediaTime()
    }

    /// 连续重排时锚定的那一页（v0.61.0）：记下重排前这一页的文字范围，重排后显示和它重叠最多的那一页。
    /// v0.60.9 只记这一页的第一个字、重排后显示「包含这个字的那一页」：正文区变高（页眉页脚边距、上下边距调小）时，
    /// 这个字会被挤到上一页的最后一行，于是显示的是上一页——在章节第二页时就是带头图的章首页（录屏里的「跳回章首」）。
    /// 只要还停在上次重排后的那一页，就一直用最初那一页的范围，连续拖滑杆也不会一页页漂走
    private var relayoutAnchor: (range: NSRange, position: PagePosition)?
    /// 最近一次重排（不是跳转）对应的 reloadToken：滚动模式据此保留这一页里滚到的位置
    private(set) var relayoutReloadToken = -1
    /// 拖滑杆时用了「只重新分页、不重建正文」的快速重排：松手后要按新尺寸完整重排一次
    private var needsExactRelayout = false
    /// 最近一次请求的尺寸和排版（松手后的完整重排用）
    private var lastRequested: (geometry: PageGeometry, style: LayoutStyle)?
    private var dragObserver: AnyCancellable?

    /// 在新的分页里找和原来那一页重叠最多的页；一样多时取原来那页第一个字所在的页
    nonisolated static func bestPage(_ pages: [NSRange], for anchor: NSRange) -> Int {
        guard !pages.isEmpty else { return 0 }
        let first = pages.lastIndex(where: { $0.location <= anchor.location }) ?? 0
        guard anchor.length > 0, first + 1 < pages.count else { return first }
        func overlap(_ index: Int) -> Int {
            let page = pages[index]
            let start = max(page.location, anchor.location)
            let end = min(NSMaxRange(page), NSMaxRange(anchor))
            return max(end - start, 0)
        }
        return overlap(first + 1) > overlap(first) ? first + 1 : first
    }

    /// 尺寸或排版参数变化时重新分页，并保持当前阅读位置
    func configure(geometry newGeometry: PageGeometry, style requestedStyle: LayoutStyle, force: Bool = false) {
        guard newGeometry.size.width > 0, newGeometry.size.height > 0 else { return }
        let newStyle = requestedStyle
        lastRequested = (newGeometry, newStyle)
        if isConfigured && !force && !needsExactRelayout && newGeometry == geometry && newStyle == style { return }

        // 只是页眉页脚的位置、内容变了（左右边距、显示哪几项、分隔线……），正文区和排版都没变：不用重新分页，原地重画
        if isConfigured, !force, !needsExactRelayout, newStyle == style,
           newGeometry.textFrame == geometry.textFrame, newGeometry.size.width == geometry.size.width {
            geometry = newGeometry
            relayoutReloadToken = reloadToken + 1
            reloadToken += 1
            return
        }

        let anchorChapter: Int
        let anchorRange: NSRange
        if isConfigured {
            anchorChapter = position.chapter
            if let sticky = relayoutAnchor, sticky.position == position {
                anchorRange = sticky.range
            } else {
                anchorRange = pageRange(of: position)
            }
        } else {
            anchorChapter = min(max(book.chapterIndex, 0), chapters.count - 1)
            anchorRange = NSRange(location: max(book.chapterOffset, 0), length: 0)
        }

        // 拖滑杆时只是正文区变高变矮（宽度、排版参数都没变）：沿用这一章排好的正文，只按新高度重新分页，
        // 不重建正文、不重画章首头图；松手后再完整重排一次（见 finishDragRelayout）
        // 章首页（标题头图）和有插图的页按旧尺寸画出来的图可能放不下，这两种页照常完整重排
        var quick = isConfigured && !force && SliderDragState.shared.isDragging && newStyle == style
            && newGeometry.textFrame.width == geometry.textFrame.width && newGeometry.size.width == geometry.size.width
            && position.page > 0 && cache[anchorChapter] != nil
        if quick, let old = cache[anchorChapter] {
            let length = (old.text.string as NSString).length
            let start = min(max(anchorRange.location, 0), length)
            let span = NSRange(location: start, length: min(max(anchorRange.length, 1) * 2, length - start))
            if span.length > 0, (old.text.string as NSString).range(of: "\u{FFFC}", options: [], range: span).location != NSNotFound {
                quick = false
            }
        }

        // 繁简转换变了：上次搜索的结果文字和位置都对不上了
        if isConfigured, newStyle.conversion != style.conversion { lastSearch = nil }
        let wasConfigured = isConfigured
        geometry = newGeometry
        selection = nil
        searchMark = nil
        // 转屏、改字号后标记换了位置：收起想法气泡，免得指着旧位置
        notePeek = nil

        if quick, let old = cache[anchorChapter] {
            let pages = Paginator.paginate(old.framesetter, length: old.text.length, size: geometry.textFrame.size,
                                           vertical: style.vertical)
            cache.removeAll()
            resolvedHighlights.removeAll()
            cache[anchorChapter] = ChapterLayout(text: old.text, framesetter: old.framesetter, pages: pages,
                                                 backgroundImagePath: old.backgroundImagePath, anchors: old.anchors)
            needsExactRelayout = true
        } else {
            style = newStyle
            HighlightColors.setThemeAccent(TitleThemeColors(palette: newStyle.palette).accent)
            processor = ReplaceRuleStore.shared.processor(bookTitle: book.title, conversion: newStyle.conversion)
            rebuildDisplayChapters()
            cache.removeAll()
            resolvedHighlights.removeAll()
            needsExactRelayout = false
        }

        let pages = layout(for: anchorChapter).pages
        let pageIndex = Self.bestPage(pages, for: anchorRange)
        position = PagePosition(chapter: anchorChapter, page: pageIndex)
        relayoutAnchor = (anchorRange, position)
        if wasConfigured {
            // 进度记成现在这一页（下次打开、目录里的进度都对得上）；不算翻页
            book.chapterOffset = pageIndex < pages.count ? pages[pageIndex].location : 0
            book.progress = progress(of: position)
            relayoutReloadToken = reloadToken + 1
        }
        isConfigured = true
        reloadToken += 1
        if dragObserver == nil {
            dragObserver = SliderDragState.shared.$isDragging
                .removeDuplicates()
                .sink { [weak self] dragging in
                    guard !dragging else { return }
                    // 等松手时写回的最后一格先进合并队列（它会走完整重排），没有的话再补一次
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { self?.finishDragRelayout() }
                }
        }
    }

    /// 松手后：拖动中用过快速重排的话，按最后的尺寸完整重排一次（章首头图、插图大小都按新尺寸重画）
    func finishDragRelayout() {
        guard needsExactRelayout, let last = lastRequested else { return }
        if configureScheduled {
            // 合并中的那一次马上就排，它会走完整重排
            return
        }
        pendingConfigure = nil
        configure(geometry: last.geometry, style: last.style, force: true)
        lastConfigureEnd = CACurrentMediaTime()
    }

    private func pageRange(of p: PagePosition) -> NSRange {
        let pages = layout(for: p.chapter).pages
        return p.page < pages.count ? pages[p.page] : NSRange(location: 0, length: 0)
    }

    func layout(for index: Int) -> ChapterLayout {
        if let cached = cache[index] { return cached }
        let built = textBuilder.make(index: index, style: style, geometry: geometry)
        let text = built.text
        let background = built.background
        let anchors = built.anchors
        let framesetter = CTFramesetterCreateWithAttributedString(text as CFAttributedString)
        let pages = Paginator.paginate(framesetter, length: text.length, size: geometry.textFrame.size, vertical: style.vertical)
        let layout = ChapterLayout(text: text, framesetter: framesetter, pages: pages, backgroundImagePath: background,
                                   anchors: anchors)
        if cache.count > 6 {
            cache = cache.filter { abs($0.key - index) <= 2 }
            resolvedHighlights = resolvedHighlights.filter { abs($0.key - index) <= 2 }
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
        let pageEnd = NSMaxRange(range)
        let highlights = pageHighlights(chapter: p.chapter).filter {
            $0.range.location < pageEnd && NSMaxRange($0.range) > range.location
        }
        let bookmarked = annotations.contains {
            $0.isBookmark && $0.chapterIndex == p.chapter && $0.offset >= range.location && $0.offset < max(pageEnd, range.location + 1)
        }
        return PageContent(position: p, framesetter: decoratedFramesetter(for: p.chapter, layout: layout, page: range) ?? layout.framesetter,
                           range: range,
                           backgroundImagePath: p.page == 0 ? layout.backgroundImagePath : nil,
                           chapterTitle: chapters[p.chapter].title,
                           pageLabel: "\(p.page + 1)/\(layout.pages.count)",
                           progress: progress(of: p),
                           highlights: highlights,
                           isBookmarked: bookmarked,
                           vertical: style.vertical,
                           tips: ReaderTipValues(bookTitle: book.title, chapterTitle: chapters[p.chapter].title,
                                                 page: p.page + 1, pageCount: max(layout.pages.count, 1),
                                                 chapterNumber: p.chapter + 1, chapterCount: max(chapters.count, 1),
                                                 totalProgress: progress(of: p), sessionStart: sessionStart,
                                                 secondsPerPage: secondsPerPage, bodyFontName: style.customFontName))
    }

    /// 翻页完成后记录进度
    func didShow(_ p: PagePosition) {
        // v0.64.0 阅读速度：在阅读页上自己往后翻了一页（不是跳转、不是听书在翻）就记下刚读完那一页的字数
        if p != position, speech.isReaderVisible, !speech.isActive { noteCharsRead(from: position, to: p) }
        if p != position { pagesTurned += 1 }
        if p != position, notePeek != nil { notePeek = nil }
        if jumpOrigin != nil, pagesTurned - jumpTurnMark > 6 { jumpOrigin = nil }
        position = p
        book.chapterIndex = p.chapter
        book.chapterOffset = offset(of: p)
        let newProgress = progress(of: p)
        BookActions.noteProgress(book, from: book.progress, to: newProgress)
        book.progress = newProgress
        book.lastReadAt = Date()
        book.currentChapterTitle = chapters[p.chapter].title
        if speech.isReaderVisible { ReadingStatsStore.shared.noteReading(book.id) }
        if !isSpeechJumping { noteSpeechFollow(at: p) }
    }

    /// 从 old 翻到紧挨着的下一页 new（同一章下一页，或上一章最后一页翻到下一章第一页）时，把 old 那一页的字数记进今天
    private func noteCharsRead(from old: PagePosition, to new: PagePosition) {
        guard isConfigured, chapters.indices.contains(old.chapter), chapters.indices.contains(new.chapter) else { return }
        let pages = layout(for: old.chapter).pages
        guard pages.indices.contains(old.page) else { return }
        let next = (new.chapter == old.chapter && new.page == old.page + 1)
            || (new.chapter == old.chapter + 1 && new.page == 0 && old.page == pages.count - 1)
        guard next else { return }
        ReadingStatsStore.shared.noteChars(book.id, count: pages[old.page].length)
    }

    func jump(toChapter index: Int, remember: Bool = false) {
        guard chapters.indices.contains(index) else { return }
        let origin = remember ? currentJumpOrigin() : nil
        selection = nil
        didShow(PagePosition(chapter: index, page: 0))
        reloadToken += 1
        finishJump(from: origin)
    }

    /// 跳走之前读到的位置（按字符位置记，换字号重新分页也能回去）
    private func currentJumpOrigin() -> JumpOrigin? {
        guard isConfigured, chapters.indices.contains(position.chapter) else { return nil }
        let title = chapters[position.chapter].title.trimmingCharacters(in: .whitespacesAndNewlines)
        return JumpOrigin(chapter: position.chapter, offset: offset(of: position),
                          title: title.isEmpty ? "第 \(position.chapter + 1) 章" : title,
                          progress: progress(of: position))
    }

    private func finishJump(from newOrigin: JumpOrigin?) {
        guard let newOrigin else { return }
        // 连着跳好几次（拖进度条、翻目录）：返回的仍是最开始读到的地方
        let origin = jumpOrigin ?? newOrigin
        guard chapters.indices.contains(origin.chapter) else {
            jumpOrigin = nil
            return
        }
        let pages = layout(for: origin.chapter).pages
        let originPage = pages.lastIndex(where: { $0.location <= origin.offset }) ?? 0
        // 跳到的就是原来这一页：不用提示返回
        if origin.chapter == position.chapter && originPage == position.page {
            jumpOrigin = nil
            return
        }
        jumpOrigin = origin
        jumpTurnMark = pagesTurned
    }

    /// 点「返回」：回到跳转前的位置
    func returnFromJump() {
        guard let origin = jumpOrigin else { return }
        jumpOrigin = nil
        guard chapters.indices.contains(origin.chapter) else { return }
        jump(toChapter: origin.chapter, offset: origin.offset)
    }

    func dismissJumpOrigin() {
        jumpOrigin = nil
    }

    // MARK: - 全书插图

    private var cachedBookImages: [BookImageItem]?

    /// 全书插图：EPUB 按书里登记的图片顺序（和 Reeden 一致，含封面、只在样式里用到的图）；
    /// 其他格式只有封面。每张图记下用到它的章节，给「定位原文」用
    func bookImages() -> [BookImageItem] {
        if let cachedBookImages { return cachedBookImages }
        var result: [BookImageItem] = []
        var seen = Set<String>()
        if isEPUB {
            var chapterTexts: [(Int, String)] = []
            for (index, chapter) in chapters.enumerated() {
                guard let href = chapter.href,
                      let html = try? String(contentsOf: contentRoot.appending(path: href), encoding: .utf8) else { continue }
                chapterTexts.append((index, html.removingPercentEncoding ?? html))
            }
            for path in manifestImagePaths() where !seen.contains(path) {
                seen.insert(path)
                let name = (path as NSString).lastPathComponent
                let used = chapterTexts.filter { $0.1.contains(name) }.map(\.0)
                result.append(BookImageItem(path: path, chapters: used))
            }
        }
        if result.isEmpty, let cover = BookStorage.coverURL(relativePath: book.coverPath)?.standardizedFileURL.path,
           FileManager.default.fileExists(atPath: cover) {
            result.append(BookImageItem(path: cover, chapters: []))
        }
        cachedBookImages = result
        return result
    }

    /// OPF 清单里的图片（按登记顺序），绝对路径
    private func manifestImagePaths() -> [String] {
        guard let containerData = try? Data(contentsOf: contentRoot.appending(path: "META-INF/container.xml")),
              let container = XMLTree.parse(containerData),
              let rootfile = container.descendant(where: { $0.name == "rootfile" }),
              let opfPath = rootfile.attributes["full-path"],
              let opfData = try? Data(contentsOf: contentRoot.appending(path: opfPath.removingPercentEncoding ?? opfPath)),
              let package = XMLTree.parse(opfData) else { return [] }
        let opfURL = contentRoot.appending(path: opfPath.removingPercentEncoding ?? opfPath)
        var paths: [String] = []
        for item in package.descendants("item") {
            guard let href = item.attributes["href"],
                  (item.attributes["media-type"] ?? "").lowercased().hasPrefix("image/") else { continue }
            let decoded = href.removingPercentEncoding ?? href
            let path = URL(fileURLWithPath: decoded, relativeTo: opfURL.deletingLastPathComponent()).standardizedFileURL.path
            if FileManager.default.fileExists(atPath: path) { paths.append(path) }
        }
        return paths
    }

    /// 定位原文：跳到这张插图所在的页；找不到返回 false
    func locateImage(_ item: BookImageItem) -> Bool {
        let target = URL(fileURLWithPath: item.path).standardizedFileURL.path
        // 先找当前章，再按顺序找其他用到它的章节
        let current = position.chapter
        let candidates = item.chapters.contains(current) ? [current] + item.chapters.filter { $0 != current } : item.chapters
        for chapter in candidates where chapters.indices.contains(chapter) {
            let text = layout(for: chapter).text
            var found: Int?
            text.enumerateAttribute(.readerImagePath, in: NSRange(location: 0, length: text.length)) { value, range, stop in
                if let path = value as? String, URL(fileURLWithPath: path).standardizedFileURL.path == target {
                    found = range.location
                    stop.pointee = true
                }
            }
            if let found {
                jump(toChapter: chapter, offset: found, remember: true)
                return true
            }
        }
        return false
    }

    /// 跳到章节里某个位置所在的页
    func jump(toChapter index: Int, offset: Int, remember: Bool = false) {
        guard chapters.indices.contains(index) else { return }
        let origin = remember ? currentJumpOrigin() : nil
        selection = nil
        let pages = layout(for: index).pages
        let page = pages.lastIndex(where: { $0.location <= offset }) ?? 0
        didShow(PagePosition(chapter: index, page: page))
        reloadToken += 1
        finishJump(from: origin)
    }

    // MARK: - EPUB 书内目录（带锚点、层级）

    /// 书内目录：只有比章节列表更细（有锚点、层级或条目数不同）时才有内容，否则目录页仍显示章节
    private(set) lazy var navEntries: [NavEntry] = loadNavEntries()

    private func loadNavEntries() -> [NavEntry] {
        guard book.format == "epub", let package = try? EPUBParser.parse(root: contentRoot), !package.toc.isEmpty else { return [] }
        var chapterOfHref: [String: Int] = [:]
        for (index, chapter) in chapters.enumerated() {
            if let href = chapter.href, chapterOfHref[href] == nil { chapterOfHref[href] = index }
        }
        var result: [NavEntry] = []
        for entry in package.toc {
            guard let chapter = chapterOfHref[entry.href] else { continue }
            let title = processor.isIdentity ? entry.title : processor.title(entry.title)
            result.append(NavEntry(id: result.count, title: title, level: min(entry.level, 4), chapter: chapter, fragment: entry.fragment))
        }
        let finer = result.count != chapters.count || result.contains { $0.level > 0 || $0.fragment != nil }
        return finer ? result : []
    }

    func jump(to entry: NavEntry) {
        let offset = entry.fragment.flatMap { layout(for: entry.chapter).anchors[$0] } ?? 0
        jump(toChapter: entry.chapter, offset: offset, remember: true)
    }

    /// 当前读到的书内目录项：同一章里按锚点位置判断
    var currentNavID: Int? {
        let chapter = position.chapter
        let offset = self.offset(of: position)
        let anchors = cache[chapter]?.anchors ?? [:]
        var current: Int?
        for entry in navEntries {
            if entry.chapter < chapter {
                current = entry.id
            } else if entry.chapter == chapter {
                let start = entry.fragment.flatMap { anchors[$0] } ?? 0
                if start > offset { break }
                current = entry.id
            } else {
                break
            }
        }
        return current
    }

    // MARK: - 书签、高亮、笔记

    func attach(_ context: ModelContext) {
        guard self.context == nil else { return }
        self.context = context
        reloadAnnotations()
    }

    func reloadAnnotations() {
        guard let context else { return }
        let id = book.id
        let descriptor = FetchDescriptor<Annotation>(predicate: #Predicate<Annotation> { $0.bookID == id },
                                                     sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        annotations = (try? context.fetch(descriptor)) ?? []
        resolvedHighlights.removeAll()
        decorationToken += 1
    }

    private func save() {
        try? context?.save()
        reloadAnnotations()
    }

    /// 已保存的高亮在当前排版里的位置：先看原位置，对不上再按原文就近查找
    private func resolvedRanges(chapter: Int) -> [(Annotation, NSRange)] {
        if let cached = resolvedHighlights[chapter] { return cached }
        let text = layout(for: chapter).text.string as NSString
        var result: [(Annotation, NSRange)] = []
        for annotation in annotations where !annotation.isBookmark && annotation.chapterIndex == chapter {
            if let range = Self.locate(annotation.text, near: annotation.offset, in: text) {
                result.append((annotation, range))
            }
        }
        resolvedHighlights[chapter] = result
        return result
    }

    /// 找划线在当前排版文字里的位置。换了字号、行距、主题只会重新分页，原文不变，第一步就能对上；
    /// 改了繁简转换（等长替换）按「都转成简体再比」对上；改了净化规则等让原文稍有出入时，按开头、结尾各一小段就近找回
    static func locate(_ needle: String, near offset: Int, in text: NSString) -> NSRange? {
        let length = (needle as NSString).length
        guard length > 0, text.length >= length else { return locateByEnds(needle, near: offset, in: text) }
        if offset >= 0, offset + length <= text.length, text.substring(with: NSRange(location: offset, length: length)) == needle {
            return NSRange(location: offset, length: length)
        }
        let windowStart = max(0, offset - 3000)
        let windowEnd = min(text.length, offset + length + 3000)
        let window = NSRange(location: windowStart, length: windowEnd - windowStart)
        let nearby = text.range(of: needle, options: [], range: window)
        if nearby.location != NSNotFound { return nearby }
        // 繁简：转换前后长度相同，原位置上的文字转成简体后一致就算同一处
        let converter = ChineseConverter.shared
        let simplifiedNeedle = converter.convert(needle, mode: .toSimplified)
        if offset >= 0, offset + length <= text.length,
           converter.convert(text.substring(with: NSRange(location: offset, length: length)), mode: .toSimplified) == simplifiedNeedle {
            return NSRange(location: offset, length: length)
        }
        for mode in [ChineseConversion.toTraditional, .toTaiwan, .toSimplified] {
            let converted = converter.convert(needle, mode: mode)
            guard converted != needle, (converted as NSString).length == length else { continue }
            let found = text.range(of: converted, options: [], range: window)
            if found.location != NSNotFound { return found }
        }
        let anywhere = text.range(of: needle)
        if anywhere.location != NSNotFound { return anywhere }
        if let found = locateIgnoringPlaceholders(needle, near: offset, in: text) { return found }
        return locateByEnds(needle, near: offset, in: text)
    }

    /// 原文里有占位符（首字下沉旁边每行开头的占位、插图）而位置随排版变了：两边都去掉占位符再比
    private static func locateIgnoringPlaceholders(_ needle: String, near offset: Int, in text: NSString) -> NSRange? {
        let skip: Set<unichar> = [0xFFFC, 0x2029]
        let source = needle as NSString
        var pattern: [unichar] = []
        pattern.reserveCapacity(source.length)
        for index in 0..<source.length where !skip.contains(source.character(at: index)) { pattern.append(source.character(at: index)) }
        guard !pattern.isEmpty else { return nil }
        let windowStart = max(0, offset - 3000)
        let windowEnd = min(text.length, offset + source.length + 3000)
        guard windowEnd > windowStart else { return nil }
        // 去掉占位符后的文字，记下每个字在原文里的位置
        var chars: [unichar] = []
        var positions: [Int] = []
        chars.reserveCapacity(windowEnd - windowStart)
        positions.reserveCapacity(windowEnd - windowStart)
        for index in windowStart..<windowEnd {
            let char = text.character(at: index)
            if skip.contains(char) { continue }
            chars.append(char)
            positions.append(index)
        }
        guard chars.count >= pattern.count else { return nil }
        let first = pattern[0]
        var start = 0
        while start + pattern.count <= chars.count {
            if chars[start] == first {
                var matched = true
                for step in 1..<pattern.count where chars[start + step] != pattern[step] {
                    matched = false
                    break
                }
                if matched {
                    let begin = positions[start]
                    let end = positions[start + pattern.count - 1] + 1
                    return NSRange(location: begin, length: end - begin)
                }
            }
            start += 1
        }
        return nil
    }

    /// 原文有出入时：开头 8 个字和结尾 8 个字都在附近找到、且间距合理，就把这一段当作划线
    private static func locateByEnds(_ needle: String, near offset: Int, in text: NSString) -> NSRange? {
        let source = needle as NSString
        let piece = 8
        guard source.length >= piece * 2 + 2 else { return nil }
        let head = source.substring(to: piece)
        let tail = source.substring(from: source.length - piece)
        let windowStart = max(0, offset - 3000)
        let windowEnd = min(text.length, offset + source.length + 3000)
        guard windowEnd > windowStart else { return nil }
        let headRange = text.range(of: head, options: [], range: NSRange(location: windowStart, length: windowEnd - windowStart))
        guard headRange.location != NSNotFound else { return nil }
        let searchStart = headRange.location + piece
        let maxSpan = source.length * 3 / 2 + 20
        let searchEnd = min(text.length, headRange.location + maxSpan)
        guard searchEnd > searchStart else { return nil }
        let tailRange = text.range(of: tail, options: [], range: NSRange(location: searchStart, length: searchEnd - searchStart))
        guard tailRange.location != NSNotFound else { return nil }
        let span = NSMaxRange(tailRange) - headRange.location
        guard span >= source.length / 2 else { return nil }
        return NSRange(location: headRange.location, length: span)
    }

    private func pageHighlights(chapter: Int) -> [PageHighlight] {
        var result = resolvedRanges(chapter: chapter).map { annotation, range in
            PageHighlight(range: range,
                          color: HighlightColors.color(annotation.colorIndex)
                              .withAlphaComponent(annotation.style == .marker ? 0.35 : (annotation.style == .textColor ? 1 : 0.9)),
                          underline: annotation.hasNote, style: annotation.style, annotationID: annotation.id,
                          drawsLine: annotation.hasLine)
        }
        // 朗读底色框：正在读的段落底下铺一层高亮色
        if let mark = speechMark, mark.chapter == chapter, let box = speech.boxHighlightColor(dark: style.palette.isDark) {
            result.append(PageHighlight(range: mark.range, color: box, underline: false))
        }
        if let mark = searchMark, mark.chapter == chapter {
            result.append(PageHighlight(range: mark.range, color: UIColor.systemOrange.withAlphaComponent(0.45), underline: false))
        }
        if let selection, selection.chapter == chapter, selection.annotationID == nil {
            result.append(PageHighlight(range: selection.range, color: UIColor.systemBlue.withAlphaComponent(0.25), underline: false))
        }
        return result
    }

    /// 长按：选中所在的句子
    func beginSelection(chapter: Int, index: Int) {
        searchMark = nil
        let text = layout(for: chapter).text.string as NSString
        guard text.length > 0 else { return }
        let location = min(max(index, 0), text.length - 1)
        let range = Self.sentenceRange(at: location, in: text)
        guard range.length > 0 else { return }
        selection = TextSelection(chapter: chapter, range: range, text: text.substring(with: range), annotationID: nil)
    }

    /// 拖动选择 / 拖手柄：选区改成指定范围（不再限于一句）
    func updateSelection(chapter: Int, range: NSRange) {
        let text = layout(for: chapter).text.string as NSString
        guard range.location >= 0, range.length > 0, NSMaxRange(range) <= text.length else { return }
        searchMark = nil
        selection = TextSelection(chapter: chapter, range: range, text: text.substring(with: range), annotationID: nil)
    }

    /// 点中已有高亮时返回它（擦掉了线、只留想法的不算：正文上看不到它，点那里照常翻页；想法从末尾的标记打开）
    func annotation(at index: Int, chapter: Int) -> Annotation? {
        resolvedRanges(chapter: chapter).first { $0.0.hasLine && NSLocationInRange(index, $0.1) }?.0
    }

    func select(_ annotation: Annotation, chapter: Int) {
        guard let range = resolvedRanges(chapter: chapter).first(where: { $0.0.id == annotation.id })?.1 else { return }
        selection = TextSelection(chapter: chapter, range: range, text: annotation.text, annotationID: annotation.id)
    }

    func clearMarks() {
        let hadMark = searchMark != nil
        searchMark = nil
        if selection != nil {
            selection = nil
        } else if hadMark {
            decorationToken += 1
        }
    }

    static let sentenceEnds: Set<unichar> = Set("。！？!?…；;\n\u{2028}".utf16)
    static let skippable = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}\u{FFFC}"))

    static func sentenceRange(at index: Int, in text: NSString) -> NSRange {
        var start = index
        while start > 0 {
            let previous = text.character(at: start - 1)
            if sentenceEnds.contains(previous) { break }
            start -= 1
            if index - start > 300 { break }
        }
        var end = index
        while end < text.length {
            let character = text.character(at: end)
            end += 1
            if sentenceEnds.contains(character) {
                // 把紧跟的引号一起选上
                while end < text.length, "”」』\"'）)".utf16.contains(text.character(at: end)) { end += 1 }
                break
            }
            if end - index > 300 { break }
        }
        var range = NSRange(location: start, length: max(end - start, 0))
        // 去掉首尾空白与换行
        while range.length > 0, let scalar = UnicodeScalar(text.character(at: range.location)), skippable.contains(scalar) {
            range.location += 1
            range.length -= 1
        }
        while range.length > 0, let scalar = UnicodeScalar(text.character(at: NSMaxRange(range) - 1)), skippable.contains(scalar) {
            range.length -= 1
        }
        return range
    }

    /// 点颜色：新选区按这个颜色 + 选好的样式划线；已有划线改颜色。都会记住，下次默认用它
    func highlightSelection(color: Int, style: HighlightStyle? = nil) {
        guard let selection, let context else { return }
        HighlightStyle.lastColor = color
        if let style { HighlightStyle.last = style }
        if let id = selection.annotationID, let existing = annotations.first(where: { $0.id == id }) {
            existing.colorIndex = color
            if let style {
                existing.style = style
            } else if !existing.hasLine {
                // 只剩想法的：点颜色就用上次的笔把线画回来
                existing.style = HighlightStyle.last
            }
            existing.updatedAt = Date()
        } else {
            _ = context
            _ = placeHighlight(chapter: selection.chapter, range: selection.range, color: color, style: style ?? HighlightStyle.last)
        }
        self.selection = nil
        save()
    }

    /// 新划线放进书里：
    /// · 和同一支笔、同一颜色的划线重叠或首尾相接 → 合并成一条（最早那条留下，想法按原文顺序接在一起，图片一起带上）；
    /// · 和别的笔或颜色的划线重叠 → 新划线盖住的那部分从旧划线里去掉：旧划线被截短，或从中间拆成两段（想法留在前一段）；
    ///   整条都被盖住的旧划线并进新划线，它的想法接在后面，不会丢。
    /// 返回新划线（或合并后留下的那条）
    private func placeHighlight(chapter: Int, range: NSRange, color: Int, style: HighlightStyle) -> Annotation? {
        guard let context, chapters.indices.contains(chapter) else { return nil }
        let text = layout(for: chapter).text.string as NSString
        guard range.location >= 0, range.length > 0, NSMaxRange(range) <= text.length else { return nil }
        var existing = resolvedRanges(chapter: chapter)
        // 擦掉了线、只留想法的（v0.61.1）：在完全相同的位置重新划线 → 就是把线画回来（想法还在同一条上）；
        // 其余只留想法的不参与合并、拆分，原样留着
        if let revived = existing.first(where: { !$0.0.hasLine && $0.1 == range })?.0 {
            revived.colorIndex = color
            revived.style = style
            revived.updatedAt = Date()
        }
        existing = existing.filter { $0.0.hasLine }
        func touches(_ a: NSRange, _ b: NSRange) -> Bool { a.location <= NSMaxRange(b) && b.location <= NSMaxRange(a) }
        // 同一支笔同一颜色：连锁合并（合并后又挨上的也一起并进来）
        var merged = range
        var absorbed = Set<UUID>()
        var changed = true
        while changed {
            changed = false
            for (item, itemRange) in existing where !absorbed.contains(item.id) && item.style == style && item.colorIndex == color
                && touches(itemRange, merged) {
                merged = NSUnionRange(merged, itemRange)
                absorbed.insert(item.id)
                changed = true
            }
        }
        let same = existing.filter { absorbed.contains($0.0.id) }
        var notes: [String] = []
        func addNote(_ note: String) {
            let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !notes.contains(trimmed) { notes.append(trimmed) }
        }
        for (item, _) in same.sorted(by: { $0.1.location < $1.1.location }) { addNote(item.note) }
        let survivor: Annotation
        if let oldest = same.min(by: { $0.0.createdAt < $1.0.createdAt })?.0 {
            survivor = oldest
        } else {
            survivor = Annotation(bookID: book.id, kind: AnnotationKind.highlight, chapterIndex: chapter,
                                  offset: range.location, length: range.length, text: text.substring(with: range),
                                  chapterTitle: chapters[chapter].title, colorIndex: color)
            survivor.style = style
            context.insert(survivor)
        }
        for (item, _) in same where item.id != survivor.id {
            NoteAttachments.move(from: item.id, to: survivor.id)
            context.delete(item)
        }
        // 别的笔 / 颜色：去掉被盖住的部分
        func trimmed(_ piece: NSRange) -> NSRange {
            var r = piece
            while r.length > 0, let scalar = UnicodeScalar(text.character(at: r.location)), Self.skippable.contains(scalar) {
                r.location += 1
                r.length -= 1
            }
            while r.length > 0, let scalar = UnicodeScalar(text.character(at: NSMaxRange(r) - 1)), Self.skippable.contains(scalar) {
                r.length -= 1
            }
            return r
        }
        func place(_ annotation: Annotation, at piece: NSRange) {
            annotation.offset = piece.location
            annotation.length = piece.length
            annotation.text = text.substring(with: piece)
            annotation.updatedAt = Date()
        }
        for (item, itemRange) in existing where !absorbed.contains(item.id) && NSIntersectionRange(itemRange, merged).length > 0 {
            let left = trimmed(NSRange(location: itemRange.location, length: max(merged.location - itemRange.location, 0)))
            let right = trimmed(NSRange(location: NSMaxRange(merged), length: max(NSMaxRange(itemRange) - NSMaxRange(merged), 0)))
            switch (left.length > 0, right.length > 0) {
            case (false, false):
                addNote(item.note)
                NoteAttachments.move(from: item.id, to: survivor.id)
                context.delete(item)
            case (true, false):
                place(item, at: left)
            case (false, true):
                place(item, at: right)
            case (true, true):
                place(item, at: left)
                let tail = Annotation(bookID: book.id, kind: AnnotationKind.highlight, chapterIndex: chapter,
                                      offset: right.location, length: right.length, text: text.substring(with: right),
                                      chapterTitle: item.chapterTitle, colorIndex: item.colorIndex)
                tail.style = item.style
                tail.createdAt = item.createdAt
                context.insert(tail)
            }
        }
        place(survivor, at: merged)
        survivor.colorIndex = color
        survivor.style = style
        survivor.note = notes.joined(separator: "\n")
        if same.isEmpty && notes.isEmpty { survivor.updatedAt = nil }
        return survivor
    }

    /// 点样式：已有划线直接改（选区留着，可以接着改颜色）；新选区只记下来，点颜色时一起用
    func setSelectionStyle(_ style: HighlightStyle) {
        HighlightStyle.last = style
        guard let selection, let id = selection.annotationID,
              let existing = annotations.first(where: { $0.id == id }), !existing.hasLine || existing.style != style else { return }
        existing.style = style
        existing.updatedAt = Date()
        save()
    }

    /// 选中条上点一支笔（v0.60.9）：点了就划上，不用再点颜色。
    /// · 新选区：用上次的颜色、这支笔马上划线（和已有划线重叠时照常合并 / 拆开），选中条留着、改成选中这条新划线，
    ///   接着点颜色就改颜色、再点别的笔就换笔；
    /// · 已有划线：直接换笔，选中条留着。
    /// 以前新选区点笔只是「记下来」，要再点一次颜色才划上，点笔看起来没有任何反应
    func applySelectionStyle(_ style: HighlightStyle) {
        HighlightStyle.last = style
        guard let selection else { return }
        if let id = selection.annotationID, let existing = annotations.first(where: { $0.id == id }) {
            // 只剩想法的（线已擦掉）：点哪支笔都把线画回来
            guard !existing.hasLine || existing.style != style else { return }
            existing.style = style
            existing.updatedAt = Date()
            save()
            return
        }
        guard let placed = placeHighlight(chapter: selection.chapter, range: selection.range,
                                          color: HighlightStyle.lastColor, style: style) else { return }
        let chapter = selection.chapter
        save()
        // 合并后的划线可能比选区长：按它在排版里的真实范围选中
        if let range = resolvedRanges(chapter: chapter).first(where: { $0.0.id == placed.id })?.1 {
            self.selection = TextSelection(chapter: chapter, range: range, text: placed.text, annotationID: placed.id)
        } else {
            self.selection = nil
        }
    }

    /// 所有书的想法里用过的 #标签，用得多的在前（笔记编辑页点一下插入）
    var knownTags: [String] {
        guard let context else { return [] }
        let all = (try? context.fetch(FetchDescriptor<Annotation>())) ?? []
        var counts: [String: Int] = [:]
        for item in all where item.note.contains("#") || item.note.contains("＃") {
            for tag in item.tags { counts[tag, default: 0] += 1 }
        }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
    }

    /// 选中的是已有划线时，它现在的颜色和样式
    var selectionAnnotation: Annotation? {
        guard let id = selection?.annotationID else { return nil }
        return annotations.first { $0.id == id }
    }

    /// 写笔记：没有高亮先建一个（用上次的颜色和样式）
    func noteForSelection() {
        guard let selection, let context else { return }
        if let id = selection.annotationID, let existing = annotations.first(where: { $0.id == id }) {
            self.selection = nil
            noteEditing = existing
            return
        }
        _ = context
        guard let annotation = placeHighlight(chapter: selection.chapter, range: selection.range,
                                              color: HighlightStyle.lastColor, style: HighlightStyle.last) else { return }
        self.selection = nil
        save()
        noteEditing = annotation
    }

    /// 点了想法标记：弹出想法气泡
    func showNotePeek(id: UUID, anchor: CGRect) {
        selection = nil
        notePeek = NotePeek(id: id, anchor: anchor)
    }

    /// 气泡里点「编辑」
    func editNote(id: UUID) {
        notePeek = nil
        if let annotation = annotations.first(where: { $0.id == id }) { noteEditing = annotation }
    }

    /// 气泡里点「划线」：像点中划线一样打开选中条（可以换笔、换颜色、删除）
    func selectAnnotation(id: UUID) {
        notePeek = nil
        guard let annotation = annotations.first(where: { $0.id == id }) else { return }
        select(annotation, chapter: annotation.chapterIndex)
    }

    /// 改了笔记颜色、划线位置粗细后重画当前页
    func refreshDecorations() {
        inkCache.removeAll()
        decorationToken += 1
    }

    /// 当前这一页上的划线（目录 › 笔记「本页」用）
    func annotationIDsOnCurrentPage() -> Set<UUID> {
        guard isConfigured, chapters.indices.contains(position.chapter) else { return [] }
        let pages = layout(for: position.chapter).pages
        guard position.page < pages.count else { return [] }
        let page = pages[position.page]
        return Set(resolvedRanges(chapter: position.chapter).filter { NSIntersectionRange($0.1, page).length > 0 }.map { $0.0.id })
    }

    func saveNote(_ annotation: Annotation, text: String) {
        annotation.note = text.trimmingCharacters(in: .whitespacesAndNewlines)
        annotation.updatedAt = Date()
        save()
    }

    /// 笔记编辑页：想法、颜色、样式一起保存
    func update(_ annotation: Annotation, note: String, color: Int, style: HighlightStyle) {
        annotation.applyEdit(note: note, color: color, style: style)
        // 只剩想法的那种把想法也清空了（也没有图片）：这条什么都不剩，删掉
        if annotation.isEmptyNoteOnly && NoteAttachments.count(for: annotation.id) == 0 {
            delete(annotation)
            return
        }
        save()
    }

    /// 选中条「擦除」（v0.61.1）：只擦线。写过想法的留下想法（正文末尾的想法标记还在，想法从气泡里单独删）；
    /// 没写想法的整条删掉。以前擦除直接把整条连同想法和图片一起删了
    func deleteSelectionAnnotation() {
        guard let id = selection?.annotationID, let annotation = annotations.first(where: { $0.id == id }) else { return }
        selection = nil
        if annotation.eraseLine() {
            delete(annotation)
        } else {
            save()
            showToast("已擦除划线，想法还在", icon: "eraser")
        }
    }

    /// 想法气泡里「删除想法」（v0.61.1，确认后）：只删想法文字和图片，线留着；本来就只剩想法（线已擦掉）的整条删掉
    func deleteNote(id: UUID) {
        notePeek = nil
        guard let annotation = annotations.first(where: { $0.id == id }) else { return }
        if !annotation.hasLine {
            delete(annotation)
            return
        }
        annotation.note = ""
        NoteAttachments.removeAll(for: annotation.id)
        annotation.updatedAt = Date()
        save()
        showToast("已删除想法", icon: "trash")
    }

    func delete(_ annotation: Annotation) {
        NoteAttachments.removeAll(for: annotation.id)
        context?.delete(annotation)
        save()
    }

    /// 用选中的文字新建一条净化规则：按文字原样匹配、替换为空（删除），默认只用于这本书
    func replaceSelection() {
        guard let selection else { return }
        let pattern = selection.text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.selection = nil
        guard !pattern.isEmpty else { return }
        var rule = ReplaceRule()
        rule.pattern = pattern
        rule.isRegex = false
        rule.scope = book.title
        replaceDraft = rule
    }

    func copySelection() {
        guard let selection else { return }
        UIPasteboard.general.string = Annotation.clean(selection.text)
        self.selection = nil
        showToast("已复制")
    }

    // 书签：当前页的起点

    var currentPageBookmark: Annotation? {
        let pages = layout(for: position.chapter).pages
        guard position.page < pages.count else { return nil }
        let range = pages[position.page]
        let end = max(NSMaxRange(range), range.location + 1)
        return annotations.first {
            $0.isBookmark && $0.chapterIndex == position.chapter && $0.offset >= range.location && $0.offset < end
        }
    }

    func toggleBookmark() {
        guard let context else { return }
        if let existing = currentPageBookmark {
            delete(existing)
            bookmarkToast = BookmarkToast(added: false)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            return
        }
        let layout = layout(for: position.chapter)
        guard position.page < layout.pages.count else { return }
        let range = layout.pages[position.page]
        let text = layout.text.string as NSString
        let excerptRange = NSRange(location: range.location, length: min(range.length, 80))
        let excerpt = text.substring(with: excerptRange)
            .components(separatedBy: CharacterSet.newlines.union(CharacterSet(charactersIn: "\u{2028}\u{FFFC}")))
            .joined(separator: " ")
            .trimmingCharacters(in: Self.skippable)
        let bookmark = Annotation(bookID: book.id, kind: AnnotationKind.bookmark, chapterIndex: position.chapter,
                                  offset: range.location, length: 0, text: excerpt,
                                  chapterTitle: chapters[position.chapter].title)
        context.insert(bookmark)
        save()
        bookmarkToast = BookmarkToast(added: true)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func open(_ annotation: Annotation) {
        guard chapters.indices.contains(annotation.chapterIndex) else { return }
        var offset = annotation.offset
        if !annotation.isBookmark, let range = resolvedRanges(chapter: annotation.chapterIndex).first(where: { $0.0.id == annotation.id })?.1 {
            offset = range.location
        }
        jump(toChapter: annotation.chapterIndex, offset: offset, remember: true)
    }

    // MARK: - 听书

    /// 书的封面（听书胶囊、锁屏）
    lazy var coverImage: UIImage? = BookStorage.coverURL(relativePath: book.coverPath).flatMap { UIImage(contentsOfFile: $0.path) }

    /// 当前页在章节排版文本里的起点
    var currentPageStart: (chapter: Int, offset: Int) {
        let pages = layout(for: position.chapter).pages
        let offset = position.page < pages.count ? pages[position.page].location : 0
        return (position.chapter, offset)
    }

    func speechText(chapter: Int) -> NSString {
        guard chapters.indices.contains(chapter) else { return "" }
        return layout(for: chapter).text.string as NSString
    }

    /// 用户翻到了别的页在看：暂停跟读（不再把页面拉回朗读位置，高亮照样跟着朗读走），翻回朗读那页自动恢复
    @Published private(set) var speechFollowSuspended = false
    /// 朗读读到的位置（章节、章节文本里的偏移）
    private var speechSpot: (chapter: Int, offset: Int)?
    /// 跟读自己翻的页，不算用户翻页
    private var isSpeechJumping = false

    /// 开始读一段：标色；跟随时若这段不在当前页就翻过去
    func setSpeechMark(chapter: Int, range: NSRange, follow: Bool) {
        guard chapters.indices.contains(chapter) else { return }
        speechMark = (chapter, range)
        speechSpot = (chapter, range.location)
        inkCache.removeAll()
        if follow, !speechFollowSuspended, showPage(containing: range.location, chapter: chapter) { return }
        decorationToken += 1
    }

    /// 朗读进度走到下一页时翻页（用户翻走了就不拉回来）
    func followSpeech(chapter: Int, offset: Int) {
        guard chapters.indices.contains(chapter) else { return }
        speechSpot = (chapter, offset)
        guard !speechFollowSuspended else { return }
        _ = showPage(containing: offset, chapter: chapter)
    }

    /// 「回到朗读位置」：恢复跟读并翻回正在读的地方
    func resumeSpeechFollow() {
        speechFollowSuspended = false
        if let spot = speechSpot { _ = showPage(containing: spot.offset, chapter: spot.chapter) }
    }

    /// 页面变了（翻页、滚动、目录跳转）：朗读位置不在这一页就暂停跟读，在就恢复
    private func noteSpeechFollow(at page: PagePosition) {
        guard speech.isActive, speech.vm === self, let spot = speechSpot else {
            if speechFollowSuspended { speechFollowSuspended = false }
            return
        }
        var away = true
        if spot.chapter == page.chapter {
            let pages = layout(for: page.chapter).pages
            away = (pages.lastIndex(where: { $0.location <= spot.offset }) ?? 0) != page.page
        }
        if away != speechFollowSuspended { speechFollowSuspended = away }
    }

    /// 需要翻页时翻过去并返回 true
    private func showPage(containing offset: Int, chapter: Int) -> Bool {
        let pages = layout(for: chapter).pages
        let target = pages.lastIndex(where: { $0.location <= offset }) ?? 0
        guard chapter != position.chapter || target != position.page else { return false }
        if selection != nil { selection = nil }
        isSpeechJumping = true
        didShow(PagePosition(chapter: chapter, page: target))
        isSpeechJumping = false
        reloadToken += 1
        return true
    }

    /// 重新打开阅读页（沿用后台朗读的模型时）：收起菜单、面板与选择
    func prepareForDisplay() {
        if showMenu { showMenu = false }
        if showReadAloud { showReadAloud = false }
        if selection != nil { selection = nil }
    }

    func clearSpeechMark() {
        speechSpot = nil
        if speechFollowSuspended { speechFollowSuspended = false }
        guard speechMark != nil else { return }
        speechMark = nil
        inkCache.removeAll()
        decorationToken += 1
    }

    /// 高亮开关或颜色改了
    func speechStyleChanged() {
        inkCache.removeAll()
        decorationToken += 1
    }

    /// 换了字色的整章排版：「字色」划线把那段字换成划线颜色，听书正在读的句子换成朗读字色（压在字色上面）。
    /// 只改颜色不改字形，分页和原来完全一样；按章缓存，划线或朗读位置变了才重做
    private struct InkCache {
        let text: NSAttributedString
        let signature: String
        let framesetter: CTFramesetter
    }

    private var inkCache: [Int: InkCache] = [:]

    private func decoratedFramesetter(for chapter: Int, layout: ChapterLayout, page: NSRange) -> CTFramesetter? {
        var marks: [(range: NSRange, color: UIColor)] = []
        for (annotation, range) in resolvedRanges(chapter: chapter)
            where annotation.hasLine && annotation.style == .textColor && range.length > 0 && NSMaxRange(range) <= layout.text.length {
            marks.append((range, HighlightColors.color(annotation.colorIndex).withAlphaComponent(1)))
        }
        if let mark = speechMark, mark.chapter == chapter,
           mark.range.location < NSMaxRange(page), NSMaxRange(mark.range) > page.location,
           NSMaxRange(mark.range) <= layout.text.length,
           let color = speech.textHighlightColor(dark: style.palette.isDark) {
            marks.append((mark.range, color))
        }
        // 这一页上没有换色的字：用原来的排版
        guard marks.contains(where: { $0.range.location < NSMaxRange(page) && NSMaxRange($0.range) > page.location }) else { return nil }
        let signature = marks.map { mark -> String in
            let rgba = RGBAColor(mark.color)
            return "\(mark.range.location),\(mark.range.length),\(rgba.hexString),\(rgba.alpha)"
        }.joined(separator: ";")
        if let cached = inkCache[chapter], cached.text === layout.text, cached.signature == signature {
            return cached.framesetter
        }
        let copy = NSMutableAttributedString(attributedString: layout.text)
        for mark in marks {
            copy.addAttribute(.foregroundColor, value: mark.color, range: mark.range)
            copy.addAttribute(NSAttributedString.Key(kCTForegroundColorAttributeName as String), value: mark.color.cgColor, range: mark.range)
        }
        let framesetter = CTFramesetterCreateWithAttributedString(copy as CFAttributedString)
        if inkCache.count > 4 { inkCache = inkCache.filter { abs($0.key - chapter) <= 1 } }
        inkCache[chapter] = InkCache(text: layout.text, signature: signature, framesetter: framesetter)
        return framesetter
    }

    // MARK: - 全文搜索

    /// 每章的纯文本（搜索用）：TXT 直接截取，EPUB 去掉标签
    nonisolated static func plainText(of chapter: Chapter, source: NSString, root: URL, isEPUB: Bool) -> String {
        if !isEPUB {
            let range = NSRange(location: chapter.start, length: chapter.length)
            guard NSMaxRange(range) <= source.length else { return "" }
            return source.substring(with: range)
        }
        guard let href = chapter.href, let data = try? Data(contentsOf: root.appending(path: href)) else { return "" }
        var html = String(decoding: data, as: UTF8.self)
        if let bodyStart = html.range(of: "<body", options: .caseInsensitive) { html = String(html[bodyStart.lowerBound...]) }
        html = html.replacingOccurrences(of: "<(script|style)[\\s\\S]*?</\\1>", with: "", options: [.regularExpression, .caseInsensitive])
        html = html.replacingOccurrences(of: "<br\\s*/?>|</p>|</div>|</h[1-6]>", with: "\n", options: [.regularExpression, .caseInsensitive])
        html = html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities = ["&nbsp;": " ", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&amp;": "&"]
        for (entity, value) in entities { html = html.replacingOccurrences(of: entity, with: value) }
        return html
    }

    /// 在全书里查找，最多返回 limit 条
    func search(_ query: String, limit: Int = 500) async -> [SearchHit] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        let chapters = self.chapters
        let source = self.source
        let root = contentRoot
        let isEPUB = self.isEPUB
        let processor = self.processor
        return await Task.detached(priority: .userInitiated) {
            var hits: [SearchHit] = []
            for (index, chapter) in chapters.enumerated() {
                if Task.isCancelled || hits.count >= limit { break }
                let plain = Self.plainText(of: chapter, source: source, root: root, isEPUB: isEPUB)
                let text = (processor.isIdentity ? plain : processor.content(plain)) as NSString
                var searchRange = NSRange(location: 0, length: text.length)
                var occurrence = 0
                while hits.count < limit {
                    let found = text.range(of: needle, options: [.caseInsensitive], range: searchRange)
                    if found.location == NSNotFound { break }
                    let start = max(0, found.location - 18)
                    let end = min(text.length, NSMaxRange(found) + 30)
                    let snippet = text.substring(with: NSRange(location: start, length: end - start))
                        .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
                    hits.append(SearchHit(chapter: index, chapterTitle: chapter.title, occurrence: occurrence,
                                          snippet: (start > 0 ? "…" : "") + snippet))
                    occurrence += 1
                    searchRange = NSRange(location: NSMaxRange(found), length: text.length - NSMaxRange(found))
                }
            }
            return hits
        }.value
    }

    /// 打开搜索结果：跳到第 occurrence 次出现所在页并标出关键词
    func open(_ hit: SearchHit, query: String) {
        guard chapters.indices.contains(hit.chapter) else { return }
        let text = layout(for: hit.chapter).text.string as NSString
        var searchRange = NSRange(location: 0, length: text.length)
        var found = NSRange(location: NSNotFound, length: 0)
        var count = 0
        while true {
            let next = text.range(of: query, options: [.caseInsensitive], range: searchRange)
            if next.location == NSNotFound { break }
            found = next
            if count == hit.occurrence { break }
            count += 1
            searchRange = NSRange(location: NSMaxRange(next), length: text.length - NSMaxRange(next))
        }
        selection = nil
        if found.location != NSNotFound {
            searchMark = (hit.chapter, found)
            jump(toChapter: hit.chapter, offset: found.location, remember: true)
        } else {
            searchMark = nil
            jump(toChapter: hit.chapter, remember: true)
        }
    }
}
