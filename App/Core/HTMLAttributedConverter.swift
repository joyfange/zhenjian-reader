import UIKit
import CoreText

/// 图片、分隔线占位：CoreText 用 run delegate 预留尺寸，绘制时按属性画出来
extension NSAttributedString.Key {
    static let readerImagePath = NSAttributedString.Key("ZJReaderImagePath")
    static let readerRuleColor = NSAttributedString.Key("ZJReaderRuleColor")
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
}

/// 一章 EPUB 转换结果
struct EPUBChapterContent {
    let text: NSAttributedString
    /// body 的背景图（整页铺满显示在本章第一页）
    let backgroundImagePath: String?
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
    // 不继承
    var display: String?
    var marginTop: CGFloat?
    var marginBottom: CGFloat?
    var marginLeft: CGFloat = 0
    var widthPercent: CGFloat?
    var backgroundImage: String?

    func inherited() -> ComputedStyle {
        var child = self
        child.display = nil
        child.marginTop = nil
        child.marginBottom = nil
        child.marginLeft = 0
        child.widthPercent = nil
        child.backgroundImage = nil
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
    private var imageCount = 0
    private var lastImage: (path: String, range: NSRange)?

    private static let blockTags: Set<String> = [
        "p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "li", "blockquote", "section", "article", "body",
        "header", "footer", "aside", "figure", "figcaption", "tr", "dt", "dd", "pre", "ul", "ol", "table",
        "hr", "nav", "main", "address", "center", "dl",
    ]
    private static let hiddenTags: Set<String> = ["head", "style", "script", "title", "rt", "rp", "noscript", "link", "meta"]

    private init(style: LayoutStyle, fileURL: URL, maxImageSize: CGSize, sheet: CSSStyleSheet) {
        self.style = style
        self.fileURL = fileURL
        self.maxImageSize = maxImageSize
        self.sheet = sheet
    }

    // MARK: - 入口

    static func convert(fileURL: URL, style: LayoutStyle, maxImageSize: CGSize) -> EPUBChapterContent {
        guard let data = try? Data(contentsOf: fileURL) else {
            return EPUBChapterContent(text: NSAttributedString(), backgroundImagePath: nil)
        }
        let safeData = HTMLEntities.xmlSafe(data)
        let sheet = stylesheet(for: safeData, fileURL: fileURL)
        let converter = HTMLAttributedConverter(style: style, fileURL: fileURL, maxImageSize: maxImageSize, sheet: sheet)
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

        let parentStyle = frames.last?.style ?? ComputedStyle(fontSize: baseSize)
        let computed = compute(tag: tag, attrs: attrs, parent: parentStyle)
        let isBlock = Self.blockTags.contains(tag) || computed.display == "block" || computed.display == "list-item"
        let hidden = Self.hiddenTags.contains(tag) || computed.display == "none"
        frames.append(Frame(element: element, style: computed, isBlock: isBlock && computed.display != "inline", hidden: hidden))
        if hidden { hiddenDepth += 1 }

        if tag == "body" {
            bodySeen = true
            if let image = computed.backgroundImage, FileManager.default.fileExists(atPath: image) {
                bodyBackground = image
            }
        }
        guard hiddenDepth == 0, bodySeen else { return }

        if frames.last?.isBlock == true { breakParagraph() }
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
            result.fontSize = min(max(size, baseSize * 0.5), baseSize * 3)
        }
        if let value = declarations["font-weight"]?.lowercased() {
            if value == "bold" || value == "bolder" { result.bold = true }
            else if value == "normal" || value == "lighter" { result.bold = false }
            else if let number = Int(value) { result.bold = number >= 600 }
        }
        if let value = declarations["font-style"]?.lowercased() {
            result.italic = value == "italic" || value == "oblique"
        }
        if let value = declarations["font-family"] {
            // 只使用书里内嵌的字体；系统字体名一律跟随阅读设置
            if let name = sheet.fontName(forFamilyList: value) { result.fontName = name }
        }
        if let value = declarations["color"], let color = Self.parseColor(value) {
            result.color = color
        }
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
        // 百分比左边距（常见 1%～5%）不左右对称，忽略；只保留明确的缩进
        if let value = declarations["margin-left"], let left = length(value, fontSize: result.fontSize, reference: nil),
           left >= baseSize * 0.5 {
            result.marginLeft = min(left, maxImageSize.width * 0.3)
        }
        if let value = declarations["width"]?.trimmingCharacters(in: .whitespaces), value.hasSuffix("%"),
           let number = Double(value.dropLast()) {
            result.widthPercent = min(max(CGFloat(number) / 100, 0.05), 1)
        }
        if let value = declarations["background-image"], value.hasPrefix("/") {
            result.backgroundImage = value
        }
        return result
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
        if let hex = named[value] { return color(hex) }
        if value.hasPrefix("#") {
            var digits = String(value.dropFirst())
            if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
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
            return UIColor(red: r, green: g, blue: b, alpha: 1)
        }
        return nil
    }

    /// 书里的颜色适配阅读主题：黑白灰跟随主题文字色，彩色保留（夜间调亮）
    private func displayColor(_ color: UIColor?) -> UIColor {
        let text = style.palette.textColor
        guard let color else { return text }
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
        var font = style.font(size: Double(computed.fontSize), weight: computed.bold ? .semibold : style.bodyWeight)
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
        let indent = frames.reduce(CGFloat(0)) { $0 + $1.style.marginLeft }
        if indent > 0 {
            paragraph.headIndent = indent
            paragraph.firstLineHeadIndent = indent
        }
        return paragraph
    }

    private func attributes(for computed: ComputedStyle) -> [NSAttributedString.Key: Any] {
        var attrs = ChapterTypesetter.attributes(font: font(for: computed), paragraph: paragraphStyle(for: computed),
                                                 color: displayColor(computed.color))
        if computed.underline {
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        if style.letterSpacing > 0 {
            attrs[.kern] = style.kern
        }
        return attrs
    }

    private func appendText(_ text: String, style computed: ComputedStyle) {
        guard !text.isEmpty else { return }
        var value = text
        if pendingLineBreak && !atParagraphStart {
            value = "\u{2028}" + value
        } else if atParagraphStart {
            let count = indentCount(for: computed)
            if count > 0 { value = String(repeating: "\u{3000}", count: count) + value }
        }
        pendingLineBreak = false
        output.append(NSAttributedString(string: value, attributes: attributes(for: computed)))
        atParagraphStart = false
    }

    private func breakParagraph() {
        pendingSpace = false
        pendingLineBreak = false
        if output.length > 0 && !atParagraphStart {
            // 段落结束符沿用本段最后一个字的样式（去掉图片占位），保证整段段落样式一致
            var attrs = output.attributes(at: output.length - 1, effectiveRange: nil)
            attrs.removeValue(forKey: .readerImagePath)
            attrs.removeValue(forKey: .readerRuleColor)
            attrs.removeValue(forKey: NSAttributedString.Key(kCTRunDelegateAttributeName as String))
            output.append(NSAttributedString(string: "\n", attributes: attrs))
        }
        atParagraphStart = true
    }

    private func appendImage(_ src: String, style computed: ComputedStyle, fitPage: Bool) {
        let relative = CSSStyleSheet.cleanPath(src)
        guard !relative.isEmpty, !relative.contains("://") else { return }
        let url = fileURL.deletingLastPathComponent().appending(path: relative).standardizedFileURL
        guard let image = ReaderImageCache.image(at: url.path), image.size.width > 0, image.size.height > 0 else { return }
        let size = imageSize(image.size, style: computed, fitPage: fitPage)

        let inline = !atParagraphStart && size.height < baseSize * 2
        if !inline { breakParagraph() }
        let start = output.length
        output.append(imageString(path: url.path, size: size, inline: inline, computed: computed))
        imageCount += 1
        lastImage = (url.path, NSRange(location: start, length: 1))
        atParagraphStart = false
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

    private func imageString(path: String, size: CGSize, inline: Bool, computed: ComputedStyle) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = inline ? (currentBlock?.style.align ?? .justified) : .center
        paragraph.paragraphSpacing = CGFloat(style.paragraphSpacing)
        var attrs: [NSAttributedString.Key: Any] = [
            .readerImagePath: path,
            .paragraphStyle: paragraph,
            .font: font(for: computed),
        ]
        if let delegate = ImageRun.delegate(width: size.width, height: size.height) {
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
        var attrs: [NSAttributedString.Key: Any] = [
            .readerRuleColor: displayColor(nil).withAlphaComponent(0.35),
            .paragraphStyle: paragraph,
            .font: font(for: computed),
        ]
        if let delegate = ImageRun.delegate(width: max(maxImageSize.width - 2, 20), height: 9) {
            attrs[NSAttributedString.Key(kCTRunDelegateAttributeName as String)] = delegate
        }
        output.append(NSAttributedString(string: "\u{FFFC}", attributes: attrs))
        atParagraphStart = false
        breakParagraph()
    }

    private func finish() -> EPUBChapterContent {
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
        return EPUBChapterContent(text: output, backgroundImagePath: bodyBackground)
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
