import UIKit
import CoreText

/// 图片、分隔线占位：CoreText 用 run delegate 预留尺寸，绘制时按属性画出来
extension NSAttributedString.Key {
    static let readerImagePath = NSAttributedString.Key("ZJReaderImagePath")
    static let readerRuleColor = NSAttributedString.Key("ZJReaderRuleColor")
    /// 标题装饰（线条、色块、图片）：按这个尺寸画在占位字符的位置上，居中（占位不用 run delegate）
    static let readerImageFitSize = NSAttributedString.Key("ZJReaderImageFitSize")
    /// 独占一行的标题装饰：0 左 · 1 中 · 2 右（按页面宽度定横向位置）
    static let readerImageAlign = NSAttributedString.Key("ZJReaderImageAlign")
    /// 章节头图「贴顶出血」：正文里只留占位，由页面把图铺满屏幕顶部和两边
    static let readerImageBleed = NSAttributedString.Key("ZJReaderImageBleed")
    /// 分隔线样式：1 点线、2 虚线
    static let readerRuleDash = NSAttributedString.Key("ZJReaderRuleDash")
    /// 所在块（由外到内）的背景与边框：NSArray<BlockDecoration>
    static let readerBlockDecorations = NSAttributedString.Key("ZJReaderBlockDecorations")
    /// 行内元素的背景色块
    static let readerInlineBox = NSAttributedString.Key("ZJReaderInlineBox")
    /// 文字阴影（NSShadow）：CoreText 不画，页面自己画
    static let readerTextShadow = NSAttributedString.Key("ZJReaderTextShadow")
    /// 删除线颜色（UIColor）：CoreText 不画，页面自己画
    static let readerStrike = NSAttributedString.Key("ZJReaderStrike")
    /// 头图占位：图片顶边对齐占位行顶边，多出来的高度压到下面的标题上（压图）
    static let readerImageAnchorTop = NSAttributedString.Key("ZJReaderImageAnchorTop")
}

/// 边框的一条边
struct BorderEdge {
    var width: CGFloat = 0
    var style: String = "none"
    var color: UIColor?

    var isVisible: Bool { width > 0.01 && style != "none" && style != "hidden" }
}

/// 块级元素的背景与边框，绘制时按本页里属于它的行算出矩形
final class BlockDecoration: NSObject {
    let background: UIColor?
    /// 背景图（标题样式用）：文件路径与适配方式（0 自定义 / 2 居中裁切 · 1 拉伸 · 3 完整显示 · 4 九宫格拉伸）
    var backgroundImage: String?
    var imageFit = 0
    /// 9-Slice 拉伸参数（basis 比例 上 右 下 左 方向，见 NineSlice.engineSpec）
    var slice: [CGFloat]?
    /// 多层背景（标题样式）：从上到下，最后一层在最底下
    var layers: [BackgroundLayer] = []
    /// 盒子阴影（标题样式）
    var boxShadow: NSShadow?
    /// 左右内边距（多层背景定位用）
    var paddingLeft: CGFloat = 0
    var paddingRight: CGFloat = 0
    /// 行高换成的上下内边距（内容框仍算整行高度）
    var leading: CGFloat = 0
    /// 上、右、下、左
    let edges: [BorderEdge]
    let radius: CGFloat
    /// 盒子左右边缘离正文区两侧的距离
    let left: CGFloat
    let right: CGFloat
    let paddingTop: CGFloat
    let paddingBottom: CGFloat
    /// 上下内边距加边框：排版时用占位行预留这段高度
    var insetTop: CGFloat { paddingTop + (edges[0].isVisible ? edges[0].width : 0) }
    var insetBottom: CGFloat { paddingBottom + (edges[2].isVisible ? edges[2].width : 0) }
    /// 在整章富文本里的范围（转换结束时确定）
    var start = 0
    var end = Int.max

    init(background: UIColor?, edges: [BorderEdge], radius: CGFloat, left: CGFloat, right: CGFloat,
         paddingTop: CGFloat, paddingBottom: CGFloat) {
        self.background = background
        self.edges = edges
        self.radius = radius
        self.left = left
        self.right = right
        self.paddingTop = paddingTop
        self.paddingBottom = paddingBottom
    }
}

/// 一层背景：纯色或图片，带定位框、裁剪框、位置和尺寸（长度已换算成点；百分比另记）
struct BackgroundLayer {
    enum Box: Int { case border, padding, content }
    enum Size { case auto, cover, contain, value(CSSLength, CSSLength?) }
    var color: UIColor?
    var imagePath: String?
    var origin = Box.padding
    var clip = Box.border
    var x = CSSLength.points(0)
    var y = CSSLength.points(0)
    var size = Size.auto
}

/// 长度：点或百分比
enum CSSLength {
    case points(CGFloat)
    case percent(CGFloat)
    case auto

    func resolve(_ reference: CGFloat, free: CGFloat? = nil) -> CGFloat {
        switch self {
        case .points(let value): return value
        case .percent(let value): return (free ?? reference) * value / 100
        case .auto: return reference
        }
    }
}

/// 行内元素背景（如章节序号的色块）
final class InlineBox: NSObject {
    let color: UIColor
    let radius: CGFloat
    let paddingX: CGFloat
    let paddingY: CGFloat

    init(color: UIColor, radius: CGFloat, paddingX: CGFloat, paddingY: CGFloat) {
        self.color = color
        self.radius = radius
        self.paddingX = paddingX
        self.paddingY = paddingY
    }
}

final class ImageRunMetrics {
    let width: CGFloat
    let height: CGFloat
    init(width: CGFloat, height: CGFloat) {
        self.width = width
        self.height = height
    }
}

enum ImageRun {
    static func delegate(width: CGFloat, height: CGFloat) -> CTRunDelegate? {
        var callbacks = CTRunDelegateCallbacks(
            version: CFIndex(kCTRunDelegateVersion1),
            dealloc: { ref in Unmanaged<ImageRunMetrics>.fromOpaque(ref).release() },
            getAscent: { ref in Unmanaged<ImageRunMetrics>.fromOpaque(ref).takeUnretainedValue().height },
            getDescent: { _ in 0 },
            getWidth: { ref in Unmanaged<ImageRunMetrics>.fromOpaque(ref).takeUnretainedValue().width })
        let metrics = Unmanaged.passRetained(ImageRunMetrics(width: width, height: height)).toOpaque()
        return CTRunDelegateCreate(&callbacks, metrics)
    }
}

/// 图片缓存（按文件路径）
enum ReaderImageCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 40
        return cache
    }()

    static func image(at path: String) -> UIImage? {
        if let cached = cache.object(forKey: path as NSString) { return cached }
        guard let image = UIImage(contentsOfFile: path) else { return nil }
        cache.setObject(image, forKey: path as NSString)
        return image
    }
    static func removeAll() {
        cache.removeAllObjects()
    }
}

/// 一章 EPUB 转换结果
struct EPUBChapterContent {
    let text: NSAttributedString
    /// body 的背景图（整页铺满显示在本章第一页）
    let backgroundImagePath: String?
    /// 元素 id（及 <a name>）在正文里的位置：目录里带锚点的条目跳到这里
    var anchors: [String: Int] = [:]
    /// 章首标题（正文之前的 h1–h3）在正文里的范围：开了组合标题样式时用标题样式替换它
    var titleRange: NSRange? = nil
}

/// 元素的计算样式（可继承部分 + 本元素部分）
private struct ComputedStyle {
    // 可继承
    var fontSize: CGFloat
    var bold = false
    var italic = false
    var color: UIColor?
    var fontName: String?
    var align: NSTextAlignment?
    var indentEm: CGFloat?
    var underline = false
    /// 行内色块（子元素继承，画在文字后面）
    var inlineBox: InlineBox?
    /// 所在块或行内元素自带背景：书里的文字颜色原样保留
    var onOwnBackground = false
    /// 字距、行高（倍数）、字重（100–900）、加粗等级（描边加粗 1–9）
    var letterSpacing: CGFloat?
    var lineHeight: CGFloat?
    var weightValue: Int?
    var fakeBold: CGFloat = 0
    /// 下划线样式（single / double / dashed / dotted / wavy）、删除线、装饰线颜色
    var underlineStyle = "single"
    var strike = false
    var decorationColor: UIColor?
    /// 文字阴影、描边
    var shadow: NSShadow?
    var strokeWidth: CGFloat = 0
    var strokeColor: UIColor?
    /// 行高已经换算成盒子上下内边距（标题样式的卡片）：文字行不再单独设行高
    var lineHeightAbsorbed = false
    // 不继承
    var display: String?
    var marginTop: CGFloat?
    var marginBottom: CGFloat?
    var marginLeft: CGFloat = 0
    var marginRight: CGFloat = 0
    var paddingTop: CGFloat = 0
    var paddingBottom: CGFloat = 0
    var paddingLeft: CGFloat = 0
    var paddingRight: CGFloat = 0
    var backgroundColor: UIColor?
    var edges: [BorderEdge] = [BorderEdge(), BorderEdge(), BorderEdge(), BorderEdge()]
    var borderRadius: CGFloat = 0
    var widthPercent: CGFloat?
    var backgroundImage: String?
    /// 块的背景图（只在标题样式里用）与适配方式
    var blockImage: String?
    var blockImageFit = 0
    var blockSlice: [CGFloat]?
    var layers: [BackgroundLayer] = []
    var boxShadow: NSShadow?
    var absorbedLeading: CGFloat = 0

    var hasBox: Bool { backgroundColor != nil || blockImage != nil || !layers.isEmpty || edges.contains { $0.isVisible } }

    func inherited() -> ComputedStyle {
        var child = self
        child.display = nil
        child.marginTop = nil
        child.marginBottom = nil
        child.marginLeft = 0
        child.marginRight = 0
        child.paddingTop = 0
        child.paddingBottom = 0
        child.paddingLeft = 0
        child.paddingRight = 0
        child.backgroundColor = nil
        child.edges = [BorderEdge(), BorderEdge(), BorderEdge(), BorderEdge()]
        child.borderRadius = 0
        child.widthPercent = nil
        child.backgroundImage = nil
        child.blockImage = nil
        child.blockSlice = nil
        child.layers = []
        child.boxShadow = nil
        child.absorbedLeading = 0
        return child
    }
}

/// 把 EPUB 的 XHTML（含书内 CSS）转成适合 CoreText 分页的富文本
final class HTMLAttributedConverter: NSObject, XMLParserDelegate {
    private let style: LayoutStyle
    private let fileURL: URL
    private let maxImageSize: CGSize
    private let sheet: CSSStyleSheet
    private var baseSize: CGFloat { CGFloat(style.fontSize) }

    private let output = NSMutableAttributedString()

    private struct Frame {
        let element: CSSElement
        let style: ComputedStyle
        let isBlock: Bool
        let hidden: Bool
        var decoration: BlockDecoration?
        /// 计入左右缩进的块（body 不算）
        var isBox: Bool { isBlock && element.tag != "body" && element.tag != "html" }
    }
    private var frames: [Frame] = []
    private var path: [CSSElement] = []
    private var hiddenDepth = 0
    private var bodySeen = false
    private var bodyBackground: String?

    private var atParagraphStart = true
    private var pendingSpace = false
    private var pendingLineBreak = false
    private var listCounters: [Int] = []
    private var anchors: [String: Int] = [:]
    private var imageCount = 0
    private var lastImage: (path: String, range: NSRange)?
    /// 当前段落在 output 里的起点（<br> 拆段时用）
    private var paragraphStart = 0
    /// 上一段由 <br> 断开：本段紧接上一行，不缩进、不加段前距
    private var continuesLine = false
    /// 刚插入盒子顶部占位：下一段不再加段前距（已算在占位里）
    private var suppressSpacingBefore = false
    /// 章首标题的范围；正文出现后不再记录
    private var headingRange: NSRange?
    private var bodyTextStarted = false
    private var decorations: [BlockDecoration] = []

    private static let blockTags: Set<String> = [
        "p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "li", "blockquote", "section", "article", "body",
        "header", "footer", "aside", "figure", "figcaption", "tr", "dt", "dd", "pre", "ul", "ol", "table",
        "hr", "nav", "main", "address", "center", "dl",
    ]
    private static let hiddenTags: Set<String> = ["head", "style", "script", "title", "rt", "rp", "noscript", "link", "meta"]

    /// 整页宽度：占满正文宽度的插图改为铺满屏幕左右；0 = 不铺满
    private var bleedWidth: CGFloat = 0
    /// 标题样式：颜色原样使用（不随主题调整）、可用任意已安装字体、块可以有背景图
    private var titleMode = false

    private init(style: LayoutStyle, fileURL: URL, maxImageSize: CGSize, sheet: CSSStyleSheet) {
        self.style = style
        self.fileURL = fileURL
        self.maxImageSize = maxImageSize
        self.sheet = sheet
    }

    // MARK: - 入口

    static func convert(fileURL: URL, style: LayoutStyle, maxImageSize: CGSize, bleedWidth: CGFloat = 0,
                        titleMode: Bool = false) -> EPUBChapterContent {
        guard let data = try? Data(contentsOf: fileURL) else {
            return EPUBChapterContent(text: NSAttributedString(), backgroundImagePath: nil)
        }
        let safeData = HTMLEntities.xmlSafe(data)
        let sheet = stylesheet(for: safeData, fileURL: fileURL)
        let converter = HTMLAttributedConverter(style: style, fileURL: fileURL, maxImageSize: maxImageSize, sheet: sheet)
        converter.bleedWidth = style.vertical ? 0 : bleedWidth
        converter.titleMode = titleMode
        let parser = XMLParser(data: safeData)
        parser.delegate = converter
        parser.shouldResolveExternalEntities = false
        let ok = parser.parse()
        if !ok && converter.output.length == 0 {
            return EPUBChapterContent(text: converter.plainTextFallback(data), backgroundImagePath: nil)
        }
        return converter.finish()
    }

    /// 读取 head 里的 link 与 style，同一组样式在整本书里只解析一次
    private static func stylesheet(for data: Data, fileURL: URL) -> CSSStyleSheet {
        let html = String(decoding: data.prefix(64_000), as: UTF8.self)
        let headEnd = html.range(of: "</head>", options: .caseInsensitive)?.lowerBound ?? html.endIndex
        let head = String(html[..<headEnd])
        let dir = fileURL.deletingLastPathComponent()

        var links: [URL] = []
        if let linkRegex = try? NSRegularExpression(pattern: "<link\\b[^>]*>", options: .caseInsensitive),
           let hrefRegex = try? NSRegularExpression(pattern: "href\\s*=\\s*[\"']([^\"']+)[\"']", options: .caseInsensitive) {
            let ns = head as NSString
            for match in linkRegex.matches(in: head, range: NSRange(location: 0, length: ns.length)) {
                let tag = ns.substring(with: match.range)
                let lower = tag.lowercased()
                guard lower.contains("stylesheet") || lower.contains("text/css") || lower.contains(".css") else { continue }
                let tagNS = tag as NSString
                if let href = hrefRegex.firstMatch(in: tag, range: NSRange(location: 0, length: tagNS.length)) {
                    let target = CSSStyleSheet.cleanPath(tagNS.substring(with: href.range(at: 1)))
                    guard !target.contains("://") else { continue }
                    links.append(dir.appending(path: target).standardizedFileURL)
                }
            }
        }
        var inline = ""
        if let styleRegex = try? NSRegularExpression(pattern: "<style\\b[^>]*>([\\s\\S]*?)</style>", options: .caseInsensitive) {
            let ns = head as NSString
            for match in styleRegex.matches(in: head, range: NSRange(location: 0, length: ns.length)) {
                inline += ns.substring(with: match.range(at: 1)) + "\n"
            }
        }
        let key = links.map(\.path).joined(separator: "|") + "#" + String(inline.hashValue)
        return CSSStyleSheet.cached(key: key) {
            let sheet = CSSStyleSheet()
            for link in links { sheet.addFile(link) }
            if !inline.isEmpty { sheet.add(css: inline, base: dir) }
            return sheet
        }
    }

    // MARK: - XMLParserDelegate

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let tag = XMLTree.localName(elementName).lowercased()
        var attrs: [String: String] = [:]
        for (key, value) in attributeDict { attrs[XMLTree.localName(key).lowercased()] = value }

        let classes = (attrs["class"] ?? "").split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).map(String.init)
        let element = CSSElement(tag: tag, classes: classes, id: attrs["id"])
        path.append(element)
        for key in ["id", "name"] {
            if let anchor = attrs[key], !anchor.isEmpty, anchors[anchor] == nil { anchors[anchor] = output.length }
        }

        let parentStyle = frames.last?.style ?? ComputedStyle(fontSize: baseSize)
        let computed = compute(tag: tag, attrs: attrs, parent: parentStyle)
        let isBlock = Self.blockTags.contains(tag) || computed.display == "block" || computed.display == "list-item"
        let hidden = Self.hiddenTags.contains(tag) || computed.display == "none"
        var frame = Frame(element: element, style: computed, isBlock: isBlock && computed.display != "inline", hidden: hidden)
        if frame.isBox, tag != "hr", !hidden, computed.hasBox {
            let outer = frames.filter(\.isBox)
            let left = outer.reduce(CGFloat(0)) { $0 + $1.style.marginLeft + $1.style.edges[3].width + $1.style.paddingLeft }
                + computed.marginLeft
            let right = outer.reduce(CGFloat(0)) { $0 + $1.style.marginRight + $1.style.edges[1].width + $1.style.paddingRight }
                + computed.marginRight
            // 边框颜色随主题调整（夜间调亮），没写颜色时用文字色
            let edges = computed.edges.map { edge -> BorderEdge in
                var adjusted = edge
                adjusted.color = displayColor(edge.color ?? computed.color, onOwnBackground: computed.onOwnBackground && computed.backgroundColor == nil)
                return adjusted
            }
            frame.decoration = BlockDecoration(
                background: computed.backgroundColor, edges: edges, radius: computed.borderRadius,
                left: left, right: right, paddingTop: computed.paddingTop, paddingBottom: computed.paddingBottom)
            frame.decoration?.backgroundImage = computed.blockImage
            frame.decoration?.imageFit = computed.blockImageFit
            frame.decoration?.slice = computed.blockSlice
            frame.decoration?.layers = computed.layers
            frame.decoration?.boxShadow = computed.boxShadow
            frame.decoration?.paddingLeft = computed.paddingLeft
            frame.decoration?.paddingRight = computed.paddingRight
            frame.decoration?.leading = computed.absorbedLeading
        }
        frames.append(frame)
        if hidden { hiddenDepth += 1 }

        if tag == "body" {
            bodySeen = true
            if let image = computed.backgroundImage, FileManager.default.fileExists(atPath: image) {
                bodyBackground = image
            }
        }
        guard hiddenDepth == 0, bodySeen else { return }

        if frames.last?.isBlock == true { breakParagraph() }
        if let decoration = frames.last?.decoration {
            decoration.start = output.length
            decorations.append(decoration)
            // 盒子的上内边距与上边框占一行的高度，保证在页首也不会被裁掉
            if decoration.insetTop > 0.5 {
                appendSpacer(height: decoration.insetTop, spacingBefore: frames.last?.style.marginTop ?? 0,
                             spacingAfter: 0, stack: frames.compactMap(\.decoration))
                suppressSpacingBefore = true
            }
        }
        switch tag {
        case "br":
            if !atParagraphStart { pendingLineBreak = true }
        case "ol":
            listCounters.append(0)
        case "ul":
            listCounters.append(-1)
        case "li":
            if var counter = listCounters.last, counter >= 0 {
                counter += 1
                listCounters[listCounters.count - 1] = counter
                appendText("\(counter). ", style: computed)
            } else {
                appendText("• ", style: computed)
            }
        case "img", "image":
            if let src = attrs["src"] ?? attrs["href"] {
                let insideSVG = path.dropLast().contains { $0.tag == "svg" }
                appendImage(src, style: computed, fitPage: insideSVG)
            }
        case "hr":
            appendRule(style: computed)
        case "td", "th":
            if !atParagraphStart { pendingSpace = true }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard let frame = frames.popLast() else { return }
        if !path.isEmpty { path.removeLast() }
        if frame.hidden {
            hiddenDepth = max(0, hiddenDepth - 1)
            return
        }
        guard hiddenDepth == 0, bodySeen else { return }
        if frame.isBlock { breakParagraph() }
        if let decoration = frame.decoration, decoration.insetBottom > 0.5 {
            // 下内边距与下边框：把上一段的段后距移到占位行后面
            let after = zeroSpacingOfLastParagraph()
            appendSpacer(height: decoration.insetBottom, spacingBefore: 0, spacingAfter: after,
                         stack: frames.compactMap(\.decoration) + [decoration])
        }
        frame.decoration?.end = output.length
        if (frame.element.tag == "ol" || frame.element.tag == "ul"), !listCounters.isEmpty { listCounters.removeLast() }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard hiddenDepth == 0, bodySeen, let current = frames.last?.style else { return }
        if frames.contains(where: { $0.element.tag == "pre" }) {
            appendText(string.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\u{2028}"), style: current)
            return
        }
        var collapsed = ""
        var lastWasSpace = false
        for scalar in string.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) && scalar != "\u{3000}" && scalar != "\u{00A0}" {
                if !lastWasSpace { collapsed.append(" ") }
                lastWasSpace = true
            } else {
                collapsed.unicodeScalars.append(scalar)
                lastWasSpace = false
            }
        }
        guard !collapsed.isEmpty else { return }
        if collapsed == " " {
            if !atParagraphStart { pendingSpace = true }
            return
        }
        if collapsed.hasPrefix(" ") {
            if !atParagraphStart { pendingSpace = true }
            collapsed.removeFirst()
        }
        var trailingSpace = false
        if collapsed.hasSuffix(" ") {
            trailingSpace = true
            collapsed.removeLast()
        }
        if atParagraphStart && indentCount(for: current) > 0 {
            // 原文自带的全角缩进去掉，统一按样式缩进
            while collapsed.hasPrefix("\u{3000}") || collapsed.hasPrefix("\u{00A0}") { collapsed.removeFirst() }
        }
        guard !collapsed.isEmpty else { return }
        if pendingSpace && !atParagraphStart && !pendingLineBreak { appendText(" ", style: current) }
        appendText(collapsed, style: current)
        pendingSpace = trailingSpace
    }

    // MARK: - 计算样式

    private func compute(tag: String, attrs: [String: String], parent: ComputedStyle) -> ComputedStyle {
        var result = parent.inherited()
        var declarations = userAgentDeclarations(tag)
        var authored = sheet.declarations(for: path)
        if let align = attrs["align"] { authored["text-align"] = align }
        if let inline = attrs["style"] {
            var inlineDeclarations = CSSStyleSheet.parseDeclarations(inline)
            CSSStyleSheet.resolveURLs(in: &inlineDeclarations, base: fileURL.deletingLastPathComponent())
            for (key, value) in inlineDeclarations { authored[key] = value }
        }
        if style.publisherStyles {
            for (key, value) in authored { declarations[key] = value }
        } else {
            // 关闭「使用书内样式」：只保留隐藏、图片宽度与整页背景，其余按阅读设置
            for key in ["display", "width", "background-image"] {
                if let value = authored[key] { declarations[key] = value }
            }
        }

        if let value = declarations["font-size"], let size = fontSize(value, parent: parent.fontSize) {
            result.fontSize = titleMode ? min(max(size, 6), baseSize * 6) : min(max(size, baseSize * 0.5), baseSize * 3)
        }
        if let value = declarations["font-weight"]?.lowercased() {
            if value == "bold" || value == "bolder" { result.bold = true; result.weightValue = nil }
            else if value == "normal" || value == "lighter" { result.bold = false; result.weightValue = nil }
            else if let number = Int(value) {
                result.bold = number >= 600
                if titleMode { result.weightValue = min(max(number, 100), 900) }
            }
        }
        if titleMode {
            parseTitleExtras(declarations, into: &result)
        }
        if let value = declarations["font-style"]?.lowercased() {
            result.italic = value == "italic" || value == "oblique"
        }
        if let value = declarations["font-family"] {
            // 只使用书里内嵌的字体；系统字体名一律跟随阅读设置（标题样式可用已安装的字体）
            if let name = sheet.fontName(forFamilyList: value) {
                result.fontName = name
            } else if titleMode {
                for family in value.split(separator: ",") {
                    let name = family.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                    if !name.isEmpty, UIFont(name: name, size: 12) != nil { result.fontName = name; break }
                }
            }
        }
        if let value = declarations["color"], let color = Self.parseColor(value) {
            result.color = color
        }
        if (parent.backgroundColor != nil && frames.last?.isBox == true) || parent.inlineBox != nil { result.onOwnBackground = true }
        if let value = declarations["text-align"]?.lowercased() {
            switch value {
            case "center": result.align = .center
            case "right", "end": result.align = .right
            case "left", "start": result.align = .left
            case "justify": result.align = .justified
            default: break
            }
        }
        if let value = declarations["text-indent"], let indent = length(value, fontSize: result.fontSize, reference: nil) {
            result.indentEm = indent / max(result.fontSize, 1)
        }
        if let value = declarations["text-decoration"]?.lowercased() {
            result.underline = value.contains("underline")
            if titleMode {
                result.strike = value.contains("line-through")
                for keyword in ["double", "dashed", "dotted", "wavy"] where value.contains(keyword) { result.underlineStyle = keyword }
                if let color = value.split(separator: " ").lazy.compactMap({ Self.parseColor(String($0)) }).first {
                    result.decorationColor = color
                }
            }
        }
        if let value = declarations["display"]?.lowercased() {
            result.display = value
        }
        if let value = declarations["margin-top"] {
            let top = length(value, fontSize: result.fontSize, reference: nil) ?? 0
            let padding = declarations["padding-top"].flatMap { length($0, fontSize: result.fontSize, reference: nil) } ?? 0
            result.marginTop = max(0, top + padding)
        }
        if let value = declarations["margin-bottom"] {
            let bottom = length(value, fontSize: result.fontSize, reference: nil) ?? 0
            let padding = declarations["padding-bottom"].flatMap { length($0, fontSize: result.fontSize, reference: nil) } ?? 0
            result.marginBottom = max(0, bottom + padding)
        }
        // 很小的左右边距（常见 1%～2%）忽略，只保留明确的缩进
        let width = maxImageSize.width
        if let value = declarations["margin-left"], let left = length(value, fontSize: result.fontSize, reference: width),
           left >= (titleMode ? 0.5 : baseSize * 0.5) {
            result.marginLeft = min(left, width * (titleMode ? 0.49 : 0.3))
        }
        if let value = declarations["margin-right"], let right = length(value, fontSize: result.fontSize, reference: width),
           right >= (titleMode ? 0.5 : baseSize * 0.5) {
            result.marginRight = min(right, width * (titleMode ? 0.49 : 0.3))
        }
        if let value = declarations["background-color"], let color = Self.parseColor(value), color.cgColor.alpha > 0.01 {
            result.backgroundColor = color
        }
        for (index, side) in ["top", "right", "bottom", "left"].enumerated() {
            let style = declarations["border-\(side)-style"]?.lowercased() ?? "none"
            guard style != "none", style != "hidden" else { continue }
            let widthValue = declarations["border-\(side)-width"]?.lowercased() ?? "medium"
            let keywords: [String: CGFloat] = ["thin": 1, "medium": 3, "thick": 5]
            let borderWidth = keywords[widthValue] ?? length(widthValue, fontSize: result.fontSize, reference: nil) ?? 0
            let color = declarations["border-\(side)-color"].flatMap { Self.parseColor($0) }
            result.edges[index] = BorderEdge(width: min(max(borderWidth, 0), baseSize), style: style, color: color)
        }
        if titleMode, tag != "body", let value = declarations["-zj-bg-images"] {
            result.layers = backgroundLayers(value, declarations: declarations, fontSize: result.fontSize)
        }
        if titleMode, tag != "body", let value = declarations["box-shadow"], value.lowercased() != "none" {
            var numbers: [CGFloat] = []
            var color: UIColor?
            for token in Self.cssTokens(value.split(separator: ",").first.map(String.init) ?? value) {
                if let c = Self.parseColor(token) { color = c }
                else if let n = length(token, fontSize: result.fontSize, reference: nil) { numbers.append(n) }
            }
            let shadow = NSShadow()
            shadow.shadowOffset = CGSize(width: numbers.first ?? 0, height: numbers.count > 1 ? numbers[1] : 0)
            shadow.shadowBlurRadius = numbers.count > 2 ? numbers[2] : 0
            shadow.shadowColor = color ?? UIColor.black.withAlphaComponent(0.3)
            result.boxShadow = shadow
        }
        if titleMode, tag != "body", declarations["-zj-bg-images"] == nil, let value = declarations["background-image"], value.hasPrefix("/"),
           FileManager.default.fileExists(atPath: value) {
            result.blockImage = value
            switch declarations["background-size"]?.lowercased() ?? "" {
            case "100% 100%": result.blockImageFit = 1
            case "contain": result.blockImageFit = 3
            default: result.blockImageFit = 2
            }
            if declarations["border-image"] != nil { result.blockImageFit = 4 }
            if let spec = declarations["-zj-slice"] {
                let numbers = spec.split(separator: " ").compactMap { Double($0) }.map { CGFloat($0) }
                if numbers.count >= 6 {
                    result.blockSlice = numbers
                    result.blockImageFit = 4
                }
            }
        }
        let resolvedSize = result.fontSize
        if result.hasBox {
            // 有边框或背景的块：内边距由占位行负责，段前段后距只算外边距
            if let value = declarations["margin-top"] {
                result.marginTop = max(0, length(value, fontSize: resolvedSize, reference: nil) ?? 0)
            }
            if let value = declarations["margin-bottom"] {
                result.marginBottom = max(0, length(value, fontSize: resolvedSize, reference: nil) ?? 0)
            }
            let paddingCap = titleMode ? width * 0.45 : width * 0.2
            func padding(_ key: String) -> CGFloat {
                declarations[key].flatMap { length($0, fontSize: resolvedSize, reference: width) }.map { min(max($0, 0), paddingCap) } ?? 0
            }
            result.paddingLeft = padding("padding-left")
            result.paddingRight = padding("padding-right")
            result.paddingTop = padding("padding-top")
            result.paddingBottom = padding("padding-bottom")
            if let value = declarations["border-radius"], let radius = length(value, fontSize: result.fontSize, reference: nil) {
                result.borderRadius = min(max(radius, 0), titleMode ? baseSize * 4 : baseSize)
            }
            // 标题卡片：盒子上的行高换成上下内边距（文字在行里上下居中，和网页一样）
            if titleMode, let value = declarations["line-height"]?.lowercased(), value != "normal" {
                let lineHeight: CGFloat?
                if let number = Double(value) { lineHeight = CGFloat(number) * resolvedSize }
                else { lineHeight = length(value, fontSize: resolvedSize, reference: nil) }
                if let lineHeight {
                    let natural = style.font(size: Double(resolvedSize), weight: .regular).lineHeight
                    let extra = max(0, (lineHeight - natural) / 2)
                    result.paddingTop += extra
                    result.paddingBottom += extra
                    result.absorbedLeading = extra
                    result.lineHeightAbsorbed = true
                    result.lineHeight = nil
                }
            }
        } else if !Self.blockTags.contains(tag) {
            // 行内元素没有背景时，左右内边距也不影响排版
        } else {
            // 普通块的左右内边距按缩进处理（≥ 半个字才算）
            let left = declarations["padding-left"].flatMap { length($0, fontSize: result.fontSize, reference: width) } ?? 0
            let right = declarations["padding-right"].flatMap { length($0, fontSize: result.fontSize, reference: width) } ?? 0
            if left >= (titleMode ? 0.5 : baseSize * 0.5) { result.paddingLeft = min(left, width * 0.2) }
            if right >= (titleMode ? 0.5 : baseSize * 0.5) { result.paddingRight = min(right, width * 0.2) }
        }
        if tag != "body", !Self.blockTags.contains(tag), let background = result.backgroundColor {
            // 行内色块：上下内边距不超过半个字
            let px = declarations["padding-left"].flatMap { length($0, fontSize: result.fontSize, reference: nil) } ?? result.fontSize * 0.2
            let py = declarations["padding-top"].flatMap { length($0, fontSize: result.fontSize, reference: nil) } ?? 0
            let radius = declarations["border-radius"].flatMap { length($0, fontSize: result.fontSize, reference: nil) } ?? 2
            result.inlineBox = InlineBox(color: background, radius: min(radius, result.fontSize * 0.5),
                                         paddingX: min(max(px, 0), result.fontSize), paddingY: min(max(py, 0), result.fontSize * 0.5))
        }
        if let value = declarations["width"]?.trimmingCharacters(in: .whitespaces), value.hasSuffix("%"),
           let number = Double(value.dropLast()) {
            result.widthPercent = min(max(CGFloat(number) / 100, 0.05), 1)
        }
        if let value = declarations["background-image"], value.hasPrefix("/") {
            result.backgroundImage = value
        }
        if tag != "body", result.backgroundColor != nil || result.inlineBox != nil { result.onOwnBackground = true }
        return result
    }

    static func uiWeight(_ value: Int) -> UIFont.Weight {
        switch value {
        case ..<150: return .ultraLight
        case ..<250: return .thin
        case ..<350: return .light
        case ..<450: return .regular
        case ..<550: return .medium
        case ..<650: return .semibold
        case ..<750: return .bold
        case ..<850: return .heavy
        default: return .black
        }
    }

    /// 标题样式额外支持的属性：字距、行高、阴影、描边、加粗等级、装饰线样式与颜色
    private func parseTitleExtras(_ declarations: [String: String], into result: inout ComputedStyle) {
        if let value = declarations["letter-spacing"]?.lowercased() {
            result.letterSpacing = value == "normal" ? 0 : length(value, fontSize: result.fontSize, reference: nil)
        }
        if let value = declarations["line-height"]?.lowercased() {
            if value == "normal" { result.lineHeight = nil }
            else if let number = Double(value) { result.lineHeight = CGFloat(number) }
            else { result.lineHeight = length(value, fontSize: result.fontSize, reference: nil) }
        }
        if let value = declarations["text-decoration-line"]?.lowercased() {
            result.underline = value.contains("underline")
            result.strike = value.contains("line-through")
        }
        if let value = declarations["text-decoration-style"]?.lowercased() { result.underlineStyle = value }
        if let value = declarations["text-decoration-color"], let color = Self.parseColor(value) { result.decorationColor = color }
        if let value = declarations["text-shadow"]?.trimmingCharacters(in: .whitespaces), value.lowercased() != "none" {
            let first = value.split(separator: ",", maxSplits: 1).first.map(String.init) ?? value
            var numbers: [CGFloat] = []
            var color: UIColor?
            for token in Self.cssTokens(first) {
                if let c = Self.parseColor(token) { color = c }
                else if let n = length(token, fontSize: result.fontSize, reference: nil) { numbers.append(n) }
            }
            let shadow = NSShadow()
            shadow.shadowOffset = CGSize(width: numbers.first ?? 0, height: numbers.count > 1 ? numbers[1] : 0)
            shadow.shadowBlurRadius = numbers.count > 2 ? numbers[2] : 0
            shadow.shadowColor = color ?? UIColor.black.withAlphaComponent(0.3)
            result.shadow = shadow
        } else if declarations["text-shadow"] != nil {
            result.shadow = nil
        }
        if let value = declarations["-webkit-text-stroke"] {
            for token in Self.cssTokens(value) {
                if let c = Self.parseColor(token) { result.strokeColor = c }
                else if let n = length(token, fontSize: result.fontSize, reference: nil) { result.strokeWidth = n }
            }
        }
        if let value = declarations["-webkit-text-stroke-width"], let n = length(value, fontSize: result.fontSize, reference: nil) {
            result.strokeWidth = n
        }
        if let value = declarations["-webkit-text-stroke-color"], let c = Self.parseColor(value) { result.strokeColor = c }
        if let value = declarations["-zj-font-bold"] ?? declarations["font-bold"], let n = Double(value.trimmingCharacters(in: .whitespaces)) {
            result.fakeBold = CGFloat(min(max(n, 0), 9))
        }
    }

    /// 按逗号拆（括号里的逗号不拆）
    private static func commaList(_ value: String) -> [String] {
        var items: [String] = []
        var current = ""
        var depth = 0
        for character in value {
            if character == "(" { depth += 1 }
            if character == ")" { depth -= 1 }
            if character == "," && depth == 0 {
                items.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(character)
            }
        }
        let last = current.trimmingCharacters(in: .whitespaces)
        if !last.isEmpty { items.append(last) }
        return items
    }

    /// 标题样式的多层背景：-zj-bg-images 由渲染器生成（c:颜色 / i:路径，用 | 分隔），其余按 CSS 的逗号列表
    private func backgroundLayers(_ raw: String, declarations: [String: String], fontSize: CGFloat) -> [BackgroundLayer] {
        let images = raw.split(separator: "|").map { String($0) }
        func list(_ key: String) -> [String] { declarations[key].map(Self.commaList) ?? [] }
        let origins = list("background-origin"), clips = list("background-clip")
        let positions = list("background-position"), sizes = list("background-size")
        func box(_ text: String?, _ fallback: BackgroundLayer.Box) -> BackgroundLayer.Box {
            switch text?.lowercased() {
            case "border-box": return .border
            case "padding-box": return .padding
            case "content-box": return .content
            default: return fallback
            }
        }
        func len(_ token: String) -> CSSLength {
            let lower = token.lowercased()
            switch lower {
            case "left", "top": return .percent(0)
            case "center": return .percent(50)
            case "right", "bottom": return .percent(100)
            case "auto": return .auto
            default: break
            }
            if lower.hasSuffix("%"), let number = Double(lower.dropLast()) { return .percent(CGFloat(number)) }
            return .points(length(token, fontSize: fontSize, reference: nil) ?? 0)
        }
        var layers: [BackgroundLayer] = []
        for (index, item) in images.enumerated() {
            var layer = BackgroundLayer()
            if item.hasPrefix("c:") {
                layer.color = Self.parseColor(String(item.dropFirst(2)))
            } else if item.hasPrefix("i:") {
                let path = String(item.dropFirst(2))
                guard FileManager.default.fileExists(atPath: path) else { continue }
                layer.imagePath = path
            } else {
                continue
            }
            layer.origin = box(origins.isEmpty ? nil : origins[index % origins.count], .padding)
            layer.clip = box(clips.isEmpty ? nil : clips[index % clips.count], .border)
            if !positions.isEmpty {
                let tokens = Self.cssTokens(positions[index % positions.count])
                if let first = tokens.first { layer.x = len(first) }
                layer.y = tokens.count > 1 ? len(tokens[1]) : (tokens.first.map { ["top", "bottom"].contains($0) } == true ? .percent(50) : .percent(50))
                if tokens.count == 1, ["top", "bottom"].contains(tokens[0].lowercased()) { layer.x = .percent(50); layer.y = len(tokens[0]) }
                if tokens.count == 1, !["top", "bottom", "left", "right", "center"].contains(tokens[0].lowercased()) { layer.y = .percent(50) }
            }
            if !sizes.isEmpty {
                let text = sizes[index % sizes.count].lowercased()
                if text == "cover" { layer.size = .cover }
                else if text == "contain" { layer.size = .contain }
                else if text == "auto" || text == "auto auto" { layer.size = .auto }
                else {
                    let tokens = Self.cssTokens(text)
                    layer.size = .value(len(tokens.first ?? "auto"), tokens.count > 1 ? len(tokens[1]) : nil)
                }
            }
            layers.append(layer)
        }
        return layers
    }

    /// 按空格拆 CSS 值（括号里的空格不拆，rgba(…) 保持完整）
    private static func cssTokens(_ value: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var depth = 0
        for character in value {
            if character == "(" { depth += 1 }
            if character == ")" { depth -= 1 }
            if character == " " && depth == 0 {
                if !current.isEmpty { tokens.append(current); current = "" }
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    /// 浏览器默认样式（书里的 CSS 可以覆盖）
    private func userAgentDeclarations(_ tag: String) -> [String: String] {
        switch tag {
        case "h1": return ["font-size": "1.5em", "font-weight": "bold"]
        case "h2": return ["font-size": "1.35em", "font-weight": "bold"]
        case "h3": return ["font-size": "1.2em", "font-weight": "bold"]
        case "h4", "h5", "h6": return ["font-weight": "bold"]
        case "b", "strong", "th": return ["font-weight": "bold"]
        case "i", "em", "cite", "var", "dfn": return ["font-style": "italic"]
        case "small", "sup", "sub": return ["font-size": "smaller"]
        case "u", "ins": return ["text-decoration": "underline"]
        case "center": return ["text-align": "center"]
        case "blockquote": return ["margin-left": "2em"]
        default: return [:]
        }
    }

    private func fontSize(_ value: String, parent: CGFloat) -> CGFloat? {
        let lower = value.lowercased().trimmingCharacters(in: .whitespaces)
        let keywords: [String: CGFloat] = [
            "xx-small": 0.6, "x-small": 0.75, "small": 0.89, "medium": 1, "large": 1.2, "x-large": 1.5, "xx-large": 2,
        ]
        if let scale = keywords[lower] { return baseSize * scale }
        if lower == "smaller" { return parent * 0.83 }
        if lower == "larger" { return parent * 1.2 }
        return length(lower, fontSize: parent, reference: parent)
    }

    /// 长度换算成点：em 相对字号，% 相对参照值，px / pt 按 16px 为正文字号缩放
    private func length(_ value: String, fontSize: CGFloat, reference: CGFloat?) -> CGFloat? {
        let lower = value.lowercased().trimmingCharacters(in: .whitespaces)
        if lower == "0" { return 0 }
        let units: [(String, CGFloat?)] = [
            ("rem", baseSize), ("em", fontSize), ("px", baseSize / 16), ("pt", baseSize / 12),
            ("cm", baseSize * 37.8 / 16), ("mm", baseSize * 3.78 / 16), ("in", baseSize * 96 / 16),
            ("%", reference.map { $0 / 100 }),
        ]
        for (unit, factor) in units where lower.hasSuffix(unit) {
            guard let factor, let number = Double(lower.dropLast(unit.count).trimmingCharacters(in: .whitespaces)) else { return nil }
            return CGFloat(number) * factor
        }
        if let number = Double(lower) { return CGFloat(number) * baseSize / 16 }
        return nil
    }

    static func parseColor(_ raw: String) -> UIColor? {
        let value = raw.lowercased().trimmingCharacters(in: .whitespaces)
        let named: [String: UInt32] = [
            "black": 0x000000, "white": 0xFFFFFF, "red": 0xFF0000, "green": 0x008000, "blue": 0x0000FF,
            "gray": 0x808080, "grey": 0x808080, "silver": 0xC0C0C0, "maroon": 0x800000, "purple": 0x800080,
            "navy": 0x000080, "teal": 0x008080, "olive": 0x808000, "orange": 0xFFA500, "brown": 0xA52A2A,
            "darkred": 0x8B0000, "darkblue": 0x00008B, "darkgreen": 0x006400, "pink": 0xFFC0CB,
        ]
        func color(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        if value == "transparent" { return UIColor(red: 0, green: 0, blue: 0, alpha: 0) }
        if let hex = named[value] { return color(hex) }
        if value.hasPrefix("#") {
            var digits = String(value.dropFirst())
            if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
            if digits.count == 8, let hex = UInt32(digits, radix: 16) {
                // #RRGGBBAA
                return color(hex >> 8).withAlphaComponent(CGFloat(hex & 0xFF) / 255)
            }
            guard digits.count == 6, let hex = UInt32(digits, radix: 16) else { return nil }
            return color(hex)
        }
        if value.hasPrefix("rgb") {
            guard let open = value.firstIndex(of: "("), let close = value.lastIndex(of: ")"), open < close else { return nil }
            let parts = value[value.index(after: open)..<close].split(separator: ",").map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard parts.count >= 3 else { return nil }
            func channel(_ text: String) -> CGFloat? {
                if text.hasSuffix("%"), let number = Double(text.dropLast()) { return CGFloat(number) / 100 }
                if let number = Double(text) { return CGFloat(number) / 255 }
                return nil
            }
            guard let r = channel(parts[0]), let g = channel(parts[1]), let b = channel(parts[2]) else { return nil }
            var alpha: CGFloat = 1
            if parts.count >= 4 {
                if parts[3].hasSuffix("%"), let number = Double(parts[3].dropLast()) {
                    alpha = CGFloat(number) / 100
                } else if let number = Double(parts[3]) {
                    alpha = CGFloat(number)
                }
            }
            return UIColor(red: r, green: g, blue: b, alpha: min(max(alpha, 0), 1))
        }
        return nil
    }

    /// 书里的颜色适配阅读主题：黑白灰跟随主题文字色，彩色保留（夜间调亮）
    private func displayColor(_ color: UIColor?, onOwnBackground: Bool = false) -> UIColor {
        let text = style.palette.textColor
        guard let color else { return text }
        if onOwnBackground || titleMode { return color }
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        guard color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) else { return text }
        if saturation < 0.18 {
            if brightness < 0.3 || brightness > 0.85 { return text }
            return text.withAlphaComponent(0.72)
        }
        if style.palette.isDark {
            return UIColor(hue: hue, saturation: saturation * 0.75, brightness: max(brightness, 0.8), alpha: 1)
        }
        return color
    }

    // MARK: - 输出

    private func indentCount(for computed: ComputedStyle) -> Int {
        guard let block = currentBlock else { return 0 }
        let tag = block.element.tag
        if tag.count == 2, tag.hasPrefix("h") { return 0 }
        if tag == "li" || tag == "pre" || tag == "td" || tag == "th" { return 0 }
        if let align = computed.align, align == .center || align == .right { return 0 }
        if let indent = computed.indentEm { return min(max(Int(indent.rounded()), 0), 4) }
        return (tag == "p" || tag == "div") ? max(0, min(style.indent, 4)) : 0
    }

    private var currentBlock: Frame? {
        frames.last(where: { $0.isBlock && $0.element.tag != "body" })
    }

    private func font(for computed: ComputedStyle) -> UIFont {
        if let name = computed.fontName, let custom = UIFont(name: name, size: computed.fontSize) {
            return custom
        }
        var font = style.font(size: Double(computed.fontSize),
                              weight: computed.weightValue.map(Self.uiWeight) ?? (computed.bold ? .semibold : style.bodyWeight))
        if computed.italic,
           let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitItalic)) {
            font = UIFont(descriptor: descriptor, size: computed.fontSize)
        }
        return font
    }

    private func paragraphStyle(for computed: ComputedStyle) -> NSParagraphStyle {
        let block = currentBlock
        let blockStyle = block?.style ?? computed
        let isHeading = block.map { $0.element.tag.count == 2 && $0.element.tag.hasPrefix("h") && $0.element.tag != "hr" } ?? false
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = CGFloat(style.lineSpacing) * (blockStyle.fontSize / baseSize)
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.alignment = blockStyle.align ?? (isHeading ? .center : (style.justified ? .justified : .natural))
        let cap = baseSize * 3
        let defaultBefore: CGFloat = isHeading ? baseSize * 0.6 : 0
        let defaultAfter: CGFloat = isHeading ? baseSize * 1.0 : CGFloat(style.paragraphSpacing)
        paragraph.paragraphSpacingBefore = min(blockStyle.marginTop ?? defaultBefore, cap)
        paragraph.paragraphSpacing = min(max(blockStyle.marginBottom ?? defaultAfter, CGFloat(style.paragraphSpacing) * 0.5), cap)
        let boxes = frames.filter(\.isBox)
        let indent = boxes.reduce(CGFloat(0)) { $0 + $1.style.marginLeft + $1.style.edges[3].width + $1.style.paddingLeft }
        let tail = boxes.reduce(CGFloat(0)) { $0 + $1.style.marginRight + $1.style.edges[1].width + $1.style.paddingRight }
        if indent > 0 {
            paragraph.headIndent = indent
            paragraph.firstLineHeadIndent = indent
        }
        if tail > 0 {
            paragraph.tailIndent = -tail
        }
        if continuesLine || suppressSpacingBefore {
            paragraph.paragraphSpacingBefore = 0
        }
        if frames.contains(where: { $0.element.tag == "pre" }), paragraph.alignment == .justified {
            paragraph.alignment = .natural
        }
        return paragraph
    }

    private func attributes(for computed: ComputedStyle) -> [NSAttributedString.Key: Any] {
        var attrs = ChapterTypesetter.attributes(font: font(for: computed), paragraph: paragraphStyle(for: computed),
                                                 color: displayColor(computed.color, onOwnBackground: computed.onOwnBackground))
        let stack = frames.compactMap(\.decoration)
        if !stack.isEmpty {
            attrs[.readerBlockDecorations] = stack as NSArray
        }
        if let box = computed.inlineBox {
            attrs[.readerInlineBox] = box
        }
        if computed.underline {
            var value = NSUnderlineStyle.single.rawValue
            switch computed.underlineStyle {
            case "double": value = NSUnderlineStyle.double.rawValue
            case "dashed": value = NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDash.rawValue
            case "dotted", "wavy": value = NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue
            default: break
            }
            attrs[.underlineStyle] = value
            if let color = computed.decorationColor {
                attrs[NSAttributedString.Key(kCTUnderlineColorAttributeName as String)] = color.cgColor
            }
        }
        if style.letterSpacing > 0 {
            attrs[.kern] = style.kern
        }
        if titleMode {
            let ink = displayColor(computed.color, onOwnBackground: computed.onOwnBackground)
            if let spacing = computed.letterSpacing { attrs[.kern] = spacing }
            if computed.strike { attrs[.readerStrike] = computed.decorationColor ?? ink }
            if let shadow = computed.shadow { attrs[.readerTextShadow] = shadow }
            if computed.strokeWidth > 0 {
                // 描边：负数表示描边的同时保留填充
                attrs[.strokeWidth] = -computed.strokeWidth / max(computed.fontSize, 1) * 100
                attrs[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = (computed.strokeColor ?? ink).cgColor
            } else if computed.fakeBold > 0 {
                attrs[.strokeWidth] = -computed.fakeBold * 0.6
                attrs[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = ink.cgColor
            }
            if !computed.lineHeightAbsorbed, let lineHeight = computed.lineHeight, let paragraph = (attrs[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy()
                as? NSMutableParagraphStyle {
                let height = lineHeight < 6 ? lineHeight * computed.fontSize : lineHeight
                paragraph.minimumLineHeight = height
                paragraph.maximumLineHeight = height
                paragraph.lineSpacing = 0
                attrs[.paragraphStyle] = paragraph
            }
        }
        return attrs
    }

    private func appendText(_ text: String, style computed: ComputedStyle) {
        guard !text.isEmpty else { return }
        var value = text
        if pendingLineBreak && !atParagraphStart {
            // <br>：结束当前段（段后距清零），下一行另起一段但不缩进、不加段前距。
            // 这样每一行都是段落末行，两端对齐不会把短行的字拉开
            endLineForBreak()
        } else if atParagraphStart && !continuesLine {
            let count = indentCount(for: computed)
            if count > 0 { value = String(repeating: "\u{3000}", count: count) + value }
        }
        pendingLineBreak = false
        if atParagraphStart { paragraphStart = output.length }
        let appended = NSRange(location: output.length, length: (value as NSString).length)
        output.append(NSAttributedString(string: value, attributes: attributes(for: computed)))
        if !bodyTextStarted {
            let inHeading = frames.contains { ["h1", "h2", "h3"].contains($0.element.tag) }
            if inHeading {
                headingRange = headingRange.map { NSUnionRange($0, appended) } ?? appended
            } else if !value.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}"))).isEmpty {
                bodyTextStarted = true
            }
        }
        atParagraphStart = false
        continuesLine = false
        suppressSpacingBefore = false
    }

    /// 把 <br> 前面的内容收成一段：段后距清零，并插入段落结束符
    private func endLineForBreak() {
        let range = NSRange(location: paragraphStart, length: output.length - paragraphStart)
        if range.length > 0 {
            var replacements: [(NSRange, NSParagraphStyle)] = []
            output.enumerateAttribute(.paragraphStyle, in: range) { value, subrange, _ in
                if let style = value as? NSParagraphStyle { replacements.append((subrange, style)) }
            }
            for (subrange, style) in replacements {
                guard let copy = style.mutableCopy() as? NSMutableParagraphStyle else { continue }
                copy.paragraphSpacing = 0
                output.addAttribute(.paragraphStyle, value: copy, range: subrange)
            }
        }
        var attrs = output.attributes(at: output.length - 1, effectiveRange: nil)
        attrs.removeValue(forKey: .readerImagePath)
        attrs.removeValue(forKey: .readerRuleColor)
        attrs.removeValue(forKey: .readerRuleDash)
        attrs.removeValue(forKey: .readerInlineBox)
        attrs.removeValue(forKey: NSAttributedString.Key(kCTRunDelegateAttributeName as String))
        output.append(NSAttributedString(string: "\n", attributes: attrs))
        paragraphStart = output.length
        continuesLine = true
        atParagraphStart = true
    }

    /// 盒子上下的占位行：只有高度，带上所在盒子的装饰，使背景与边框在排版里有位置
    private func appendSpacer(height: CGFloat, spacingBefore: CGFloat, spacingAfter: CGFloat, stack: [BlockDecoration]) {
        breakParagraph()
        let lineHeight = min(max(height, 1), baseSize * 3)
        let paragraph = NSMutableParagraphStyle()
        paragraph.paragraphSpacingBefore = min(max(spacingBefore, 0), baseSize * 3)
        paragraph.paragraphSpacing = min(max(spacingAfter, 0), baseSize * 3)
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        paragraph.lineSpacing = 0
        var attrs: [NSAttributedString.Key: Any] = [
            .paragraphStyle: paragraph,
            .font: UIFont.systemFont(ofSize: 1),
        ]
        if !stack.isEmpty { attrs[.readerBlockDecorations] = stack as NSArray }
        var spacerAttrs = attrs
        if let delegate = ImageRun.delegate(width: 1, height: lineHeight) {
            spacerAttrs[NSAttributedString.Key(kCTRunDelegateAttributeName as String)] = delegate
        }
        output.append(NSAttributedString(string: "\u{FFFC}", attributes: spacerAttrs))
        output.append(NSAttributedString(string: "\n", attributes: attrs))
        atParagraphStart = true
        paragraphStart = output.length
    }

    /// 把最后一段的段后距清零，返回原来的值
    private func zeroSpacingOfLastParagraph() -> CGFloat {
        guard output.length > 0 else { return 0 }
        let text = output.string as NSString
        var end = output.length
        if text.character(at: end - 1) == 0x0A { end -= 1 }
        guard end > 0 else { return 0 }
        let previousBreak = text.rangeOfCharacter(from: CharacterSet(charactersIn: "\n"), options: .backwards,
                                                  range: NSRange(location: 0, length: end))
        let start = previousBreak.location == NSNotFound ? 0 : NSMaxRange(previousBreak)
        let range = NSRange(location: start, length: output.length - start)
        guard range.length > 0 else { return 0 }
        var spacing: CGFloat = 0
        var replacements: [(NSRange, NSParagraphStyle)] = []
        output.enumerateAttribute(.paragraphStyle, in: range) { value, subrange, _ in
            if let style = value as? NSParagraphStyle {
                spacing = max(spacing, style.paragraphSpacing)
                replacements.append((subrange, style))
            }
        }
        for (subrange, style) in replacements {
            guard let copy = style.mutableCopy() as? NSMutableParagraphStyle else { continue }
            copy.paragraphSpacing = 0
            output.addAttribute(.paragraphStyle, value: copy, range: subrange)
        }
        return spacing
    }

    private func breakParagraph() {
        pendingSpace = false
        pendingLineBreak = false
        continuesLine = false
        if output.length > 0 && !atParagraphStart {
            // 段落结束符沿用本段最后一个字的样式（去掉图片占位），保证整段段落样式一致
            var attrs = output.attributes(at: output.length - 1, effectiveRange: nil)
            attrs.removeValue(forKey: .readerImagePath)
            attrs.removeValue(forKey: .readerRuleColor)
            attrs.removeValue(forKey: .readerRuleDash)
            attrs.removeValue(forKey: .readerInlineBox)
            attrs.removeValue(forKey: NSAttributedString.Key(kCTRunDelegateAttributeName as String))
            output.append(NSAttributedString(string: "\n", attributes: attrs))
        }
        atParagraphStart = true
        paragraphStart = output.length
    }

    private func appendImage(_ src: String, style computed: ComputedStyle, fitPage: Bool) {
        let relative = CSSStyleSheet.cleanPath(src)
        guard !relative.isEmpty, !relative.contains("://") else { return }
        let url = fileURL.deletingLastPathComponent().appending(path: relative).standardizedFileURL
        guard let image = ReaderImageCache.image(at: url.path), image.size.width > 0, image.size.height > 0 else { return }
        let size = imageSize(image.size, style: computed, fitPage: fitPage)

        let inline = !atParagraphStart && size.height < baseSize * 2
        // 占满正文宽度的插图：铺满屏幕左右，高度按整页宽度等比放大（放不下一页就照旧）
        var bleedHeight: CGFloat?
        if !inline, bleedWidth > size.width, size.width >= max(maxImageSize.width - 2, 20) - 1 {
            let height = floor(size.height * bleedWidth / size.width)
            if height <= maxImageSize.height * 0.94 { bleedHeight = height }
        }
        if !inline { breakParagraph() }
        let start = output.length
        output.append(imageString(path: url.path, size: size, inline: inline, computed: computed, bleedHeight: bleedHeight))
        imageCount += 1
        lastImage = (url.path, NSRange(location: start, length: 1))
        atParagraphStart = false
        suppressSpacingBefore = false
        if !inline { breakParagraph() }
    }

    private func imageSize(_ natural: CGSize, style computed: ComputedStyle, fitPage: Bool) -> CGSize {
        let maxWidth = max(maxImageSize.width - 2, 20)
        let maxHeight = max(maxImageSize.height * 0.94 - CGFloat(style.lineSpacing) - CGFloat(style.paragraphSpacing), 40)
        var width = natural.width
        var height = natural.height
        let containerPercent = frames.dropLast().reversed().first(where: { $0.isBlock && $0.style.widthPercent != nil })?.style.widthPercent
        if fitPage {
            width = maxWidth
            height = natural.height * width / natural.width
        } else if computed.widthPercent != nil || containerPercent != nil {
            width = maxWidth * (computed.widthPercent ?? 1) * (containerPercent ?? 1)
            height = natural.height * width / natural.width
        } else if width > maxWidth * 0.5 {
            width = maxWidth
            height = natural.height * width / natural.width
        }
        if width > maxWidth {
            height *= maxWidth / width
            width = maxWidth
        }
        if height > maxHeight {
            width *= maxHeight / height
            height = maxHeight
        }
        return CGSize(width: max(floor(width), 1), height: max(floor(height), 1))
    }

    private func imageString(path: String, size: CGSize, inline: Bool, computed: ComputedStyle,
                             bleedHeight: CGFloat? = nil) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = inline ? (currentBlock?.style.align ?? .justified) : .center
        paragraph.paragraphSpacing = CGFloat(style.paragraphSpacing)
        var attrs: [NSAttributedString.Key: Any] = [
            .readerImagePath: path,
            .paragraphStyle: paragraph,
            .font: font(for: computed),
        ]
        if bleedHeight != nil { attrs[.readerImageBleed] = NSNumber(value: true) }
        // 竖排：沿列方向占图片的高，列宽方向占图片的宽
        let delegate = style.vertical ? ImageRun.delegate(width: size.height, height: size.width)
                                      : ImageRun.delegate(width: size.width, height: bleedHeight ?? size.height)
        if let delegate {
            attrs[NSAttributedString.Key(kCTRunDelegateAttributeName as String)] = delegate
        }
        return NSAttributedString(string: "\u{FFFC}", attributes: attrs)
    }

    private func appendRule(style computed: ComputedStyle) {
        breakParagraph()
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.paragraphSpacingBefore = min(computed.marginTop ?? baseSize * 0.5, baseSize * 3)
        paragraph.paragraphSpacing = min(computed.marginBottom ?? baseSize * 0.5, baseSize * 3)
        let boxes = frames.dropLast().filter(\.isBox)
        let indent = boxes.reduce(CGFloat(0)) { $0 + $1.style.marginLeft + $1.style.edges[3].width + $1.style.paddingLeft }
        let tail = boxes.reduce(CGFloat(0)) { $0 + $1.style.marginRight + $1.style.edges[1].width + $1.style.paddingRight }
        if indent > 0 {
            paragraph.headIndent = indent
            paragraph.firstLineHeadIndent = indent
        }
        if tail > 0 { paragraph.tailIndent = -tail }
        let top = computed.edges[0]
        let color: UIColor
        var dash = 0
        if top.isVisible {
            color = displayColor(top.color ?? computed.color, onOwnBackground: computed.onOwnBackground)
            dash = top.style == "dotted" ? 1 : (top.style == "dashed" ? 2 : 0)
        } else if let background = computed.backgroundColor {
            color = displayColor(background, onOwnBackground: computed.onOwnBackground)
        } else {
            color = displayColor(nil).withAlphaComponent(0.35)
        }
        var attrs: [NSAttributedString.Key: Any] = [
            .readerRuleColor: color,
            .paragraphStyle: paragraph,
            .font: font(for: computed),
        ]
        if dash > 0 { attrs[.readerRuleDash] = dash }
        let stack = frames.compactMap(\.decoration)
        if !stack.isEmpty { attrs[.readerBlockDecorations] = stack as NSArray }
        let ruleLength = style.vertical ? max(maxImageSize.height - 2 - indent - tail, 20) : max(maxImageSize.width - 2 - indent - tail, 20)
        if let delegate = ImageRun.delegate(width: ruleLength, height: 9) {
            attrs[NSAttributedString.Key(kCTRunDelegateAttributeName as String)] = delegate
        }
        output.append(NSAttributedString(string: "\u{FFFC}", attributes: attrs))
        atParagraphStart = false
        suppressSpacingBefore = false
        breakParagraph()
    }

    private func finish() -> EPUBChapterContent {
        defer {
            for decoration in decorations {
                decoration.start = min(decoration.start, output.length)
                decoration.end = min(max(decoration.end, decoration.start), output.length)
            }
        }
        while output.length > 0 {
            let last = (output.string as NSString).substring(from: output.length - 1)
            if last == "\n" || last == "\u{2028}" || last == " " {
                output.deleteCharacters(in: NSRange(location: output.length - 1, length: 1))
            } else {
                break
            }
        }
        // 整章只有一张图（封面、插画页）：放大到整页
        if imageCount == 1, let lastImage, NSMaxRange(lastImage.range) <= output.length,
           output.string.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}"))) == "\u{FFFC}",
           let image = ReaderImageCache.image(at: lastImage.path) {
            let base = ComputedStyle(fontSize: baseSize)
            let size = imageSize(image.size, style: base, fitPage: true)
            let replacement = imageString(path: lastImage.path, size: size, inline: false, computed: base)
            return EPUBChapterContent(text: replacement, backgroundImagePath: bodyBackground)
        }
        let length = output.length
        var title: NSRange?
        if let headingRange, NSMaxRange(headingRange) <= length {
            // 连同标题后面的换行一起替换
            var end = NSMaxRange(headingRange)
            let string = output.string as NSString
            while end < length, [0x0A, 0x2028].contains(string.character(at: end)) { end += 1 }
            title = NSRange(location: headingRange.location, length: end - headingRange.location)
        }
        return EPUBChapterContent(text: output, backgroundImagePath: bodyBackground,
                                  anchors: anchors.mapValues { min($0, length) }, titleRange: title)
    }

    private func plainTextFallback(_ data: Data) -> NSAttributedString {
        let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: TextEncodingDetector.gb18030) ?? ""
        var text = html.replacingOccurrences(of: "<(head|style|script)[^>]*>[\\s\\S]*?</\\1>", with: "", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<(br|/p|/div|/h[1-6]|/li)[^>]*>", with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
        return ChapterTypesetter.make(title: "", raw: text, style: style)
    }
}
