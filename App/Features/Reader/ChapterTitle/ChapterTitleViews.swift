import SwiftUI
import UIKit
import CoreText
import UniformTypeIdentifiers

// MARK: - 实时预览：用阅读页同一套排版（ChapterTypesetter + CoreTextPageView）画出一页的开头

struct TitlePagePreview: UIViewRepresentable {
    let style: ChapterTitleStyle?
    let layout: LayoutStyle
    let title: String
    let body: String
    var margin: CGFloat = 24
    /// 模拟阅读页的页眉（章节名等）：和阅读页一样看出头图顶到屏幕顶边时页眉隐藏还是压在图上；nil = 不画页眉
    var tips: ReaderTipConfig? = nil
    /// 阅读页真实的页面几何（屏幕大小、安全区、边距、页眉页脚）：给了就按真实页面排版再缩小显示，
    /// 头图高度（「最高占页面」按整页算）、顶边延伸、页眉位置都和阅读页一模一样；nil = 按预览框大小排（旧做法）
    var reader: PageGeometry? = nil
    /// 真实章节：给了就用阅读页同一套排版排这一章的开头（EPUB 书自带的 CSS 间距、TXT 原文都和阅读页一样），不用 body
    var chapter: TitleChapterPick? = nil

    func makeUIView(context: Context) -> TitlePreviewCanvas { TitlePreviewCanvas() }

    func updateUIView(_ view: TitlePreviewCanvas, context: Context) {
        view.update(style: style, layout: layout, title: title, body: body, margin: margin, tips: tips, reader: reader, chapter: chapter)
    }
}

/// 标题预览用的真实章节来源（阅读页传进来）：章节材料 + 当前章
struct TitleChapterSource: @unchecked Sendable {
    let builder: ChapterTextBuilder
    let currentIndex: Int
    /// 哪本书（预览判断要不要重排）
    let id: String

    /// 按章名找章（目录里挑的章）
    func index(ofTitle title: String) -> Int? {
        let wanted = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return builder.chapters.firstIndex { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) == wanted }
    }

    func pick(_ index: Int?) -> TitleChapterPick? {
        guard let index, builder.chapters.indices.contains(index) else { return nil }
        return TitleChapterPick(source: self, index: index)
    }
}

/// 预览要排的那一章
struct TitleChapterPick: Equatable, @unchecked Sendable {
    let source: TitleChapterSource
    let index: Int

    static func == (lhs: TitleChapterPick, rhs: TitleChapterPick) -> Bool {
        lhs.source.id == rhs.source.id && lhs.index == rhs.index
    }

    /// 阅读页同一套排版排这一章，只留开头（预览只看第一页，长章节不必整章分页）
    func text(style: LayoutStyle, geometry: PageGeometry) -> NSAttributedString {
        let full = source.builder.make(index: index, style: style, geometry: geometry).text
        let limit = 5000
        guard full.length > limit else { return full }
        // 截在段落末尾，免得半个字符或半段
        let string = full.string as NSString
        let paragraph = string.paragraphRange(for: NSRange(location: limit, length: 0))
        let end = min(max(NSMaxRange(paragraph), limit), full.length)
        return full.attributedSubstring(from: NSRange(location: 0, length: end))
    }
}

/// 阅读页的页面几何（按当前窗口和阅读设置，和阅读页 ReaderView 的算法一样）：预览、编辑页算头图大小用
enum TitlePreviewGeometry {
    @MainActor
    static func reader(settings: ReaderSettings) -> PageGeometry {
        let window = BookOpener.keyWindow()
        let size = window?.bounds.size ?? CGSize(width: 390, height: 844)
        let insets = window?.safeAreaInsets ?? UIEdgeInsets(top: 47, left: 0, bottom: 34, right: 0)
        return PageGeometry(size: size, insets: insets, margin: CGFloat(settings.margin),
                            verticalMargin: CGFloat(settings.verticalMargin), showHeader: settings.showHeader,
                            showFooter: settings.showFooter, tips: settings.tipConfig)
    }
}

/// 最新一次排版的编号：后台排好时如果已经有更新的请求，就丢掉旧结果（拖滑块时只画最后一次）
final class TitlePreviewRenderGate: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value }
    func isLatest(_ token: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return value == token }
}

/// 后台画好的结果交回主线程用（CoreText / UIKit 对象本身没有标 Sendable）
final class TitleRenderBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

final class TitlePreviewCanvas: UIView {
    /// 按页面大小排好的内容（真实页面时整体缩小到预览框的宽度，顶边对齐）
    private let contentView = UIView()
    private let backgroundView = UIImageView()
    private let pageView = CoreTextPageView(frame: .zero)
    private let headerBar = ReaderTipBarView(frame: .zero)
    private var bleedViews: [UIView] = []
    private var style: ChapterTitleStyle?
    private var layoutStyle = LayoutStyle.default
    private var title = ""
    private var bodyText = ""
    private var margin: CGFloat = 24
    private var tips: ReaderTipConfig?
    private var reader: PageGeometry?
    private var chapter: TitleChapterPick?
    private var rendered: (ChapterTitleStyle?, LayoutStyle, String, String, CGFloat, CGSize, ReaderTipConfig?, PageGeometry?, TitleChapterPick?)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        addSubview(contentView)
        backgroundView.contentMode = .scaleAspectFill
        backgroundView.clipsToBounds = true
        contentView.addSubview(backgroundView)
        contentView.addSubview(pageView)
        headerBar.isHidden = true
        contentView.addSubview(headerBar)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(style: ChapterTitleStyle?, layout: LayoutStyle, title: String, body: String, margin: CGFloat,
                tips: ReaderTipConfig? = nil, reader: PageGeometry? = nil, chapter: TitleChapterPick? = nil) {
        self.chapter = chapter
        self.style = style
        layoutStyle = layout
        self.title = title
        bodyText = body
        self.margin = margin
        self.tips = tips
        self.reader = reader
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 40, bounds.height > 40 else { return }
        if let rendered, rendered.0 == style, rendered.1 == layoutStyle, rendered.2 == title, rendered.3 == bodyText,
           rendered.4 == margin, rendered.5 == bounds.size, rendered.6 == tips, rendered.7 == reader, rendered.8 == chapter { return }
        rendered = (style, layoutStyle, title, bodyText, margin, bounds.size, tips, reader, chapter)
        render()
    }

    private let gate = TitlePreviewRenderGate()
    private var renderTask: Task<Void, Never>?

    /// 这次排版用的页面：真实页面（宽度太大时最多缩到 0.6 倍，iPad 横屏也看得清）或预览框本身
    private func pageGeometry() -> (PageGeometry, CGFloat) {
        if var page = reader, page.size.width > 40, page.size.height > 40 {
            let width = min(page.size.width, bounds.width / 0.6)
            if width < page.size.width {
                page.insets.left = 0
                page.insets.right = 0
                page.size.width = width
            }
            return (page, bounds.width / width)
        }
        var page = PageGeometry(size: bounds.size, insets: .zero, margin: margin, verticalMargin: 8,
                                showHeader: tips != nil, showFooter: false)
        if let tips { page.tips = tips }
        return (page, 1)
    }

    private func render() {
        var layout = layoutStyle
        layout.chapterTitle = style
        layout.vertical = false
        backgroundColor = layout.palette.backgroundColor
        let (geometry, scale) = pageGeometry()
        // 先还原再设大小：带缩放的视图直接改 frame 会算错
        contentView.transform = .identity
        contentView.frame = CGRect(origin: .zero, size: geometry.size)
        contentView.transform = CGAffineTransform(scaleX: scale, y: scale)
        contentView.center = CGPoint(x: geometry.size.width * scale / 2, y: geometry.size.height * scale / 2)
        backgroundView.frame = contentView.bounds
        if let path = layout.palette.backgroundImagePath, let image = ReaderImageCache.image(at: path) {
            backgroundView.image = image
            backgroundView.isHidden = false
        } else {
            backgroundView.image = nil
            backgroundView.isHidden = true
        }
        let frame = geometry.textFrame
        let title = self.title
        let renderLayout = layout
        let body = bodyText
        let chapter = self.chapter
        let gate = self.gate
        let token = gate.next()
        // 排版和画标题图放到后台：滑块拖动、页面滚动时主线程不卡；旧的结果在新结果出来前继续显示
        renderTask?.cancel()
        renderTask = Task { [weak self] in
            let made = await Task.detached(priority: .userInitiated) { () -> TitleRenderBox<(CTFramesetter, NSRange)>? in
                guard gate.isLatest(token) else { return nil }
                let text: NSAttributedString
                if let chapter {
                    // 真实章节：和阅读页同一套排版（EPUB 走书自带 CSS 的转换和标题替换，TXT 走原文）
                    text = chapter.text(style: renderLayout, geometry: geometry)
                } else {
                    text = ChapterTypesetter.make(title: title, raw: body, style: renderLayout, width: frame.width, chapterIndex: 11,
                                                  geometry: geometry)
                }
                let framesetter = CTFramesetterCreateWithAttributedString(text as CFAttributedString)
                let pages = Paginator.paginate(framesetter, length: text.length, size: frame.size)
                return TitleRenderBox((framesetter, pages.first ?? NSRange(location: 0, length: 0)))
            }.value
            guard let self, let made, !Task.isCancelled, gate.isLatest(token) else { return }
            self.apply(framesetter: made.value.0, range: made.value.1, geometry: geometry, title: title, palette: renderLayout.palette)
        }
    }

    private func apply(framesetter: CTFramesetter, range: NSRange, geometry: PageGeometry, title: String, palette: ReaderPalette) {
        let frame = geometry.textFrame
        let pageWidth = geometry.size.width
        pageView.frame = frame
        pageView.framesetter = framesetter
        pageView.range = range
        pageView.highlights = []
        pageView.vertical = false
        pageView.setNeedsDisplay()
        bleedViews.forEach { $0.removeFromSuperview() }
        bleedViews = []
        // 和阅读页（PageContentViewController）同样的规则摆放铺满的图、决定页眉
        var hidesHeader = false
        var overlayHeader = false
        for item in pageView.bleedImages() {
            guard let image = ReaderImageCache.image(at: item.path) else { continue }
            let bottom = frame.minY + item.rect.maxY
            let view: UIView
            if item.isTitleHeader {
                let toTop = item.headerTopMode != nil && item.isAtTop
                view = BleedImageLayout.titleHeaderView(image: image, width: pageWidth,
                                                        visibleTop: toTop ? 0 : frame.minY + item.rect.minY, bottom: bottom)
                if toTop { if item.headerTopMode == 1 { overlayHeader = true } else { hidesHeader = true } }
            } else {
                let top = item.isAtTop ? 0 : frame.minY + item.rect.minY
                view = BleedImageLayout.illustrationView(image: image, frame: CGRect(x: 0, y: top, width: pageWidth,
                                                                                     height: max(bottom - top, 1)))
                if item.isAtTop { hidesHeader = true }
            }
            contentView.insertSubview(view, belowSubview: pageView)
            bleedViews.append(view)
        }
        if let tips, geometry.showHeader, !hidesHeader {
            if overlayHeader {
                let scrim = BleedImageLayout.headerScrim(color: palette.backgroundColor, width: pageWidth,
                                                         height: geometry.headerFrame.maxY + 14)
                contentView.insertSubview(scrim, belowSubview: pageView)
                bleedViews.append(scrim)
            }
            var values = ReaderTipValues.sample
            values.chapterTitle = title
            values.page = 1
            values.pageCount = 12
            headerBar.frame = geometry.headerFrame
            headerBar.configure(position: .header, bar: tips.bars(chapterStart: true).header, config: tips, values: values,
                                textColor: palette.textColor)
            contentView.bringSubviewToFront(headerBar)
        } else {
            headerBar.isHidden = true
        }
    }
}

// MARK: - 样式缩略图

enum TitleThumbnailCache {
    static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 80
        return cache
    }()
}

struct TitleThumbnail: View {
    let style: ChapterTitleStyle
    let layout: LayoutStyle
    var title = "第十二章 灯塔来信"
    @State private var image: UIImage?

    /// 缓存键：样式、配色、字号、标题。
    /// v0.60.0 用 JSON 的 Data.hashValue 当键，而 Data 只按前 80 个字节算哈希，改了后面的参数缩略图不更新；现在按整个样式算
    private var key: String {
        var hasher = Hasher()
        hasher.combine(style)
        hasher.combine(layout.palette)
        hasher.combine(layout.fontDesign)
        hasher.combine(layout.customFontName)
        hasher.combine(layout.conversion)
        hasher.combine(title)
        return String(hasher.finalize())
    }

    var body: some View {
        let key = self.key
        ZStack {
            Color(uiColor: layout.palette.backgroundColor)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            } else {
                ProgressView()
            }
        }
        .task(id: key) {
            if let cached = TitleThumbnailCache.cache.object(forKey: key as NSString) {
                image = cached
                return
            }
            // 在后台画：滚动样式库时主线程不再被一张张缩略图卡住
            var copy = layout
            copy.fontSize = 17
            let thumbLayout = copy
            let thumbStyle = style
            let thumbTitle = title
            let made = await Task.detached(priority: .userInitiated) { () -> TitleRenderBox<UIImage?> in
                TitleRenderBox(ChapterTitleRenderer.previewImage(style: thumbStyle, title: thumbTitle, layout: thumbLayout, width: 300))
            }.value.value
            guard !Task.isCancelled else { return }
            if let made { TitleThumbnailCache.cache.setObject(made, forKey: key as NSString) }
            image = made
        }
    }
}

// MARK: - 标题样式首页：预览、当前选择、样式库

/// 打开编辑器的请求
struct TitleEditRequest: Identifiable, Hashable {
    let id = UUID()
    var style: ChapterTitleStyle
    var isNew: Bool
}

struct ChapterTitleHomePage: View {
    @ObservedObject var settings: ReaderSettings
    let systemDark: Bool
    var sampleTitle: String? = nil
    var sampleBody: String? = nil
    /// 从阅读页进来时是当前书
    var bookID: String? = nil
    var isRichBook = true
    /// 当前书的章节名（预览里可以换成本书的任意一章）
    var bookChapters: [String] = []
    /// 真实章节排版（阅读页传进来）
    var chapterSource: TitleChapterSource? = nil

    @ObservedObject private var library = ChapterTitleLibrary.shared
    /// 「所有书都用它」确认
    @State private var applyingAll: ChapterTitleStyle?
    @State private var applyToBook = false
    @State private var editing: TitleEditRequest?
    @State private var renaming: ChapterTitleStyle?
    @State private var renameText = ""
    @State private var grouping: ChapterTitleStyle?
    @State private var showsImportCode = false
    @State private var importingFile = false
    @State private var showsManage = false
    @State private var message: String?
    @State private var deleting: ChapterTitleStyle?
    /// 搜索样式（名称、分组、说明）
    @State private var query = ""

    private var layout: LayoutStyle { settings.layoutStyle(systemDark: systemDark) }
    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    /// 现在这本书（或全局）实际用的样式
    private var current: ChapterTitleStyle? {
        if let bookID { return library.effectiveStyle(bookID: bookID, format: isRichBook ? "epub" : "txt") }
        return library.globalStyle
    }

    private var currentID: String? {
        if applyToBook, let bookID { return library.data.bookStyles[bookID] }
        return library.data.globalID
    }

    private var previewTitle: String {
        let title = sampleTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? "第十二章 灯塔来信" : title
    }

    private var previewBody: String {
        let body = sampleBody?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return body.isEmpty ? TitleSamples.body : body
    }

    var body: some View {
        // 预览钉在顶部不滚走，样式库紧跟在下面：点一个样式马上在预览里看到（v0.60.8）；
        // 本书 / 全局的详细设置挪到样式库后面，当前是「只改本书」还是「改全局」显示在预览下面
        MinePage(title: "标题样式", pinned: {
            PinnedPreviewDock(storageKey: "titleHome.previewCollapsed") { previewCard }
        }) {
            searchField
            if !matches(library.favoriteStyles).isEmpty { favoritesSection }
            if !matches(library.styles).isEmpty { myStylesSection }
            if !matches(library.presets).isEmpty { presetsSection }
            if !query.isEmpty, matches(library.styles).isEmpty, matches(library.presets).isEmpty {
                Text("没有找到「\(query)」相关的标题样式").font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
            }
            if bookID != nil { bookSection }
            globalSection
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { editing = TitleEditRequest(style: blankStyle(), isNew: true) } label: {
                        Label("新建空白样式", systemImage: "plus")
                    }
                    if let current {
                        Button { editing = TitleEditRequest(style: copyOf(current), isNew: true) } label: {
                            Label("从当前样式新建", systemImage: "plus.square.on.square")
                        }
                    }
                    Divider()
                    Button { showsImportCode = true } label: { Label("粘贴分享码导入", systemImage: "doc.on.clipboard") }
                    Button { importingFile = true } label: { Label("从文件导入", systemImage: "square.and.arrow.down") }
                    Divider()
                    Button { showsManage = true } label: { Label("管理样式与分组", systemImage: "list.bullet.indent") }
                } label: { Image(systemName: "plus") }
            }
        }
        .navigationDestination(item: $editing) { request in
            ChapterTitleEditorPage(original: request.style, isNew: request.isNew, settings: settings, systemDark: systemDark,
                                   sampleTitle: sampleTitle, sampleBody: sampleBody,
                                   applyBookID: applyToBook ? bookID : nil, bookChapters: bookChapters,
                                   chapterSource: chapterSource)
        }
        .navigationDestination(isPresented: $showsManage) { ChapterTitleManagePage() }
        .sheet(isPresented: $showsImportCode) {
            TitleImportCodeSheet { count in message = count > 0 ? "已导入 \(count) 个标题样式" : "没有识别到标题样式" }
        }
        .fileImporter(isPresented: $importingFile, allowedContentTypes: [.data, .json, .plainText]) { result in
            guard case .success(let url) = result else { return }
            let count = library.importFile(url).count
            message = count > 0 ? "已导入 \(count) 个标题样式" : "这个文件里没有标题样式"
        }
        .alert("重命名", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("样式名称", text: $renameText)
            Button("确定") { if let renaming { library.rename(renaming.id, to: renameText) } }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("移动到分组", isPresented: Binding(get: { grouping != nil }, set: { if !$0 { grouping = nil } }),
                            titleVisibility: .visible) {
            Button("不分组") { if let grouping { library.setGroup([grouping.id], group: "") } }
            ForEach(library.groups, id: \.self) { group in
                Button(group) { if let grouping { library.setGroup([grouping.id], group: group) } }
            }
        }
        .confirmationDialog(applyAllTitle, isPresented: Binding(get: { applyingAll != nil }, set: { if !$0 { applyingAll = nil } }),
                            titleVisibility: .visible) {
            Button("所有书都用「\(applyingAll?.name ?? "")」") {
                if let applyingAll {
                    library.applyToAllBooks(applyingAll.id)
                    applyToBook = false
                    let name = applyingAll.name
                    // 等确认框收起再弹提示
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { message = "所有书都改用「\(name)」了" }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(applyAllMessage)
        }
        .confirmationDialog("删除这个标题样式？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) { if let deleting { library.delete([deleting.id]) } }
        }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(message ?? "") }
        .onAppear {
            if let bookID, library.data.bookStyles[bookID] != nil { applyToBook = true }
        }
    }

    // MARK: 预览

    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            TitlePagePreview(style: current, layout: layout, title: previewTitle, body: previewBody,
                             margin: CGFloat(settings.margin), tips: settings.showHeader ? settings.tipConfig : nil,
                             reader: TitlePreviewGeometry.reader(settings: settings),
                             chapter: chapterSource?.pick(chapterSource?.currentIndex))
                .frame(height: 170)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.08)))
            HStack(spacing: 8) {
                Text(current.map { "正在使用：\($0.name)" } ?? "未使用标题样式（按阅读设置里的简单标题显示）")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if bookID != nil {
                    // 点样式改的是哪一套：轻点切换（和下面「本书」里的选项是同一个）
                    Button {
                        applyToBook.toggle()
                    } label: {
                        Text(applyToBook ? "只改本书" : "改全局")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                            .foregroundStyle(.tint)
                            .expandedHitArea(vertical: 10)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(applyToBook ? "现在点样式只改本书，轻点改成改全局" : "现在点样式改全局，轻点改成只改本书")
                }
                if let current {
                    Button("编辑") { editing = TitleEditRequest(style: current.isPreset ? copyOf(current) : current, isNew: current.isPreset) }
                        .font(.footnote.weight(.semibold))
                }
            }
            .padding(.horizontal, 6)
        }
    }

    // MARK: 本书 / 全局

    private var bookSection: some View {
        SettingsCard(title: "本书") {
            GlassSegmented(options: [(value: false, title: "应用到全局"), (value: true, title: "仅本书")], selection: $applyToBook)
            if let bookID {
                HStack {
                    Text("本书")
                    Spacer()
                    Text(bookStatus(bookID)).foregroundStyle(.secondary)
                }
                if library.data.bookStyles[bookID] != nil {
                    Button("本书跟随全局设置") {
                        library.selectForBook(bookID, nil)
                        applyToBook = false
                    }
                }
                Text(applyToBook ? "现在点选样式只改本书" : "现在点选样式改全局（所有没有单独设置的书）")
                    .font(.caption).foregroundStyle(.secondary).cardFootnote()
            }
        }
    }

    private func bookStatus(_ bookID: String) -> String {
        guard let id = library.data.bookStyles[bookID] else { return "跟随全局" }
        return id.isEmpty ? "不使用" : (library.style(id)?.name ?? "不使用")
    }

    private var globalSection: some View {
        SettingsCard(title: "全局") {
            Button {
                apply(nil)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("不使用标题样式")
                        Text("按阅读设置里的字号、加粗、居中显示章名").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    RadioMark(selected: (applyToBook ? currentID == "" : currentID == nil))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 8) {
                Text("全局样式用于")
                GlassSegmented(options: [(value: 0, title: "全部书"), (value: 1, title: "EPUB 等精排"), (value: 2, title: "TXT 等纯文本")],
                               selection: Binding(get: { library.data.scope }, set: { library.setScope($0) }))
            }
            Text("精排书保留书里自带的标题时，选「TXT 等纯文本」。单独设置过的书不受影响。")
                .font(.caption).foregroundStyle(.secondary).cardFootnote()
        }
    }

    // MARK: 搜索

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索标题样式（名称、分组、说明）", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 42)
        .glassPanel(in: Capsule())
    }

    private func matches(_ styles: [ChapterTitleStyle]) -> [ChapterTitleStyle] {
        let words = query.lowercased().split(whereSeparator: { $0 == " " || $0 == "\u{3000}" }).map(String.init)
        guard !words.isEmpty else { return styles }
        return styles.filter { style in
            let haystack = (style.name + " " + style.group + " " + style.summary).lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    // MARK: 样式库

    private var groupNames: [String] {
        var names = [""]
        names += library.groups
        for style in library.styles where !style.group.isEmpty && !names.contains(style.group) { names.append(style.group) }
        return names
    }

    private var applyAllTitle: String { "所有书都用「\(applyingAll?.name ?? "")」？" }

    private var applyAllMessage: String {
        var parts = ["设为全局样式"]
        if library.data.scope != 0 { parts.append("生效范围改成「全部书」") }
        let custom = library.data.bookStyles.count
        if custom > 0 { parts.append("清掉 \(custom) 本书各自的单独设置") }
        return parts.joined(separator: "，") + "。之后每本书都按它显示，可以再给某本书单独设置。"
    }

    private var favoritesSection: some View {
        let layout = self.layout
        return VStack(alignment: .leading, spacing: 10) {
            Label("收藏", systemImage: "star.fill")
                .font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 6)
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(matches(library.favoriteStyles)) { style in card(style, mine: !style.isPreset, layout: layout) }
            }
        }
    }

    private var myStylesSection: some View {
        let layout = self.layout
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(groupNames, id: \.self) { group in
                let items = matches(library.styles).filter { $0.group == group }
                if !items.isEmpty {
                    Text(group.isEmpty ? "我的样式" : group)
                        .font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 6)
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(items) { style in card(style, mine: true, layout: layout) }
                    }
                }
            }
        }
    }

    private var presetsSection: some View {
        let layout = self.layout
        return VStack(alignment: .leading, spacing: 10) {
            Text("内置样式").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 6)
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(matches(library.presets)) { style in card(style, mine: false, layout: layout) }
            }
            Text("长按样式可以复制、编辑、分享。内置样式编辑时会自动存成「我的样式」。")
                .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 6)
        }
    }

    private func card(_ style: ChapterTitleStyle, mine: Bool, layout: LayoutStyle) -> some View {
        let selected = currentID == style.id
        return Button {
            apply(style.id)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                TitleThumbnail(style: style, layout: layout)
                    .frame(height: 104)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                HStack(spacing: 4) {
                    Text(style.name).font(.subheadline.weight(.medium)).lineLimit(1)
                    Spacer(minLength: 2)
                    if library.isFavorite(style.id) {
                        Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow).accessibilityLabel("已收藏")
                    }
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint) }
                }
                if !style.summary.isEmpty {
                    Text(style.summary).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .glassPanel(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(selected ? Color.accentColor : Color.clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style.name + (selected ? "，正在使用" : ""))
        .accessibilityHint(style.summary)
        .contextMenu {
            Button { apply(style.id) } label: { Label(applyToBook ? "仅本书使用" : "设为全局样式", systemImage: "checkmark") }
            Button { applyingAll = style } label: { Label("所有书都用它…", systemImage: "books.vertical") }
            Button { library.toggleFavorite(style.id) } label: {
                Label(library.isFavorite(style.id) ? "取消收藏" : "收藏", systemImage: library.isFavorite(style.id) ? "star.slash" : "star")
            }
            if mine {
                Button { editing = TitleEditRequest(style: style, isNew: false) } label: { Label("编辑", systemImage: "slider.horizontal.3") }
                Button { library.duplicate(style.id) } label: { Label("复制一份", systemImage: "plus.square.on.square") }
                Button {
                    renameText = style.name
                    renaming = style
                } label: { Label("重命名", systemImage: "pencil") }
                Button { grouping = style } label: { Label("移动到分组", systemImage: "folder") }
            } else {
                Button { editing = TitleEditRequest(style: copyOf(style), isNew: true) } label: {
                    Label("以此新建并编辑", systemImage: "slider.horizontal.3")
                }
                Button { library.duplicate(style.id) } label: { Label("复制为我的样式", systemImage: "plus.square.on.square") }
            }
            Button {
                if let code = library.shareCode([style.id]) {
                    UIPasteboard.general.string = code
                    message = "分享码已复制。对方在「标题样式 › ＋ › 粘贴分享码导入」即可使用"
                }
            } label: { Label("复制分享码", systemImage: "doc.on.doc") }
            Button {
                if let url = library.exportFile([style.id]) { ShareSheet.present(url) }
            } label: { Label("导出文件", systemImage: "square.and.arrow.up") }
            if mine {
                Divider()
                Button(role: .destructive) { deleting = style } label: { Label("删除", systemImage: "trash") }
            }
        }
    }

    private func apply(_ id: String?) {
        if applyToBook, let bookID {
            library.selectForBook(bookID, id ?? "")
        } else {
            library.selectGlobal(id)
        }
    }

    private func copyOf(_ style: ChapterTitleStyle) -> ChapterTitleStyle {
        var copy = style
        copy.id = UUID().uuidString
        copy.name = library.uniqueName(style.isPreset ? style.name : style.name + " 副本")
        return copy
    }

    private func blankStyle() -> ChapterTitleStyle {
        var style = ChapterTitleStyle()
        style.name = library.uniqueName("我的标题样式")
        return style
    }
}

// MARK: - 示例文字

enum TitleSamples {
    static let body = """
    　　海风从码头那头吹过来，带着一点铁锈和盐的味道。她把信封按在膝上，第三次读那一行字：「灯还亮着，等你回来。」
    　　灯塔在岬角最远的地方，白天看不出什么，一到黄昏便一圈一圈地扫过海面，像一个不肯睡去的人，执意要把夜色擦亮。
    　　她想起小时候，父亲总说，灯塔不是给岸上的人看的，是给还在海上的人看的。
    """

    static let titles: [(String, String)] = [
        ("第十二章 灯塔来信", "普通章节"),
        ("第一卷 风起青萍", "卷首（只有卷名）"),
        ("第一卷 风起 第三章 夜航", "卷名 + 章名"),
        ("楔子 旧梦", "特殊章节"),
        ("Chapter 7 The Lighthouse", "英文"),
        ("第105章 长风破浪会有时——直挂云帆济沧海【求月票】", "长标题 + 杂字"),
        ("灯塔来信", "没有序号"),
    ]
}

// MARK: - 粘贴分享码导入

struct TitleImportCodeSheet: View {
    let onDone: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("粘贴别人分享的标题样式分享码（以 ZJTITLE: 开头），也可以粘贴导出的 JSON。")
                    .font(.footnote).foregroundStyle(.secondary)
                TextEditor(text: $text)
                    .font(.system(.footnote, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                Button {
                    text = UIPasteboard.general.string ?? ""
                } label: { Label("从剪贴板粘贴", systemImage: "doc.on.clipboard") }
            }
            .padding(16)
            .navigationTitle("导入分享码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入") {
                        let count = ChapterTitleLibrary.shared.importCode(text).count
                        dismiss()
                        onDone(count)
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - 管理：排序、删除、分组

struct ChapterTitleManagePage: View {
    @ObservedObject private var library = ChapterTitleLibrary.shared
    @State private var newGroup = ""
    @State private var addingGroup = false
    @State private var renamingGroup: String?
    @State private var groupText = ""
    /// 左滑删除的样式（先确认，v0.61.1）
    @State private var pendingDelete: Set<String> = []

    private func groupItems(_ style: ChapterTitleStyle) -> [PopoverMenuItem] {
        let library = self.library
        let id = style.id
        var items = [PopoverMenuItem(title: "不分组", checked: style.group.isEmpty) { library.setGroup([id], group: "") }]
        for group in library.groups {
            items.append(PopoverMenuItem(title: group, checked: style.group == group) { library.setGroup([id], group: group) })
        }
        return items
    }

    var body: some View {
        List {
            Section {
                if library.styles.isEmpty {
                    Text("还没有自己的样式。长按内置样式选「复制为我的样式」，或点 ＋ 新建。").foregroundStyle(.secondary)
                }
                ForEach(library.styles) { style in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(style.name)
                            if !style.group.isEmpty { Text(style.group).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        // App 自己的弹出卡片（iOS 26 的 Menu 在列表里滚动时会错位）
                        PopoverMenu(items: groupItems(style)) {
                            Image(systemName: "folder").foregroundStyle(.tint).frame(width: 34, height: 34).contentShape(Rectangle())
                        }
                        .accessibilityLabel("移动到分组")
                    }
                }
                .onMove { library.move(from: $0, to: $1) }
                .onDelete { offsets in
                    pendingDelete = Set(offsets.filter { library.styles.indices.contains($0) }.map { library.styles[$0].id })
                }
            } header: { Text("我的样式（拖动排序，左滑删除）") }
            Section {
                ForEach(library.groups, id: \.self) { group in
                    Button {
                        groupText = group
                        renamingGroup = group
                    } label: {
                        HStack {
                            Text(group).foregroundStyle(.primary)
                            Spacer()
                            Text("\(library.styles.filter { $0.group == group }.count) 个").foregroundStyle(.secondary)
                        }
                    }
                }
                .onMove { library.moveGroups(from: $0, to: $1) }
                .onDelete { offsets in offsets.map { library.groups[$0] }.forEach { library.deleteGroup($0) } }
                Button { addingGroup = true } label: { Label("新建分组", systemImage: "folder.badge.plus") }
            } header: { Text("分组（点按重命名）") }
        }
        .scrollContentBackground(.hidden)
        .themePage(.settings)
        .navigationTitle("管理标题样式")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
        .confirmationDialog((pendingDelete.count > 1 ? "删除这 \(pendingDelete.count) 个样式？" : "删除这个样式？") as String,
                            isPresented: Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                library.delete(pendingDelete)
                pendingDelete = []
            }
            Button("取消", role: .cancel) { pendingDelete = [] }
        } message: {
            Text("删除后无法恢复。")
        }
        .alert("新建分组", isPresented: $addingGroup) {
            TextField("分组名称", text: $newGroup)
            Button("确定") {
                library.addGroup(newGroup)
                newGroup = ""
            }
            Button("取消", role: .cancel) { newGroup = "" }
        }
        .alert("重命名分组", isPresented: Binding(get: { renamingGroup != nil }, set: { if !$0 { renamingGroup = nil } })) {
            TextField("分组名称", text: $groupText)
            Button("确定") { if let renamingGroup { library.renameGroup(renamingGroup, to: groupText) } }
            Button("取消", role: .cancel) {}
        }
    }
}
