import UIKit
import CoreText

/// 图片占位：CoreText 用 run delegate 预留尺寸，绘制时按路径画图
extension NSAttributedString.Key {
    static let readerImagePath = NSAttributedString.Key("ZJReaderImagePath")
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

/// 把 EPUB 的 XHTML 转成适合 CoreText 分页的富文本
final class HTMLAttributedConverter: NSObject, XMLParserDelegate {
    private let style: LayoutStyle
    private let fileURL: URL
    private let maxImageSize: CGSize

    private let output = NSMutableAttributedString()
    private var stack: [(name: String, align: NSTextAlignment?)] = []
    private var skipDepth = 0
    private var boldDepth = 0
    private var italicDepth = 0
    private var smallDepth = 0
    private var headingLevel = 0
    private var listDepth = 0
    private var quoteDepth = 0
    private var preDepth = 0
    private var bodySeen = false
    private var atParagraphStart = true
    private var pendingSpace = false

    private static let blockElements: Set<String> = [
        "p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "li", "blockquote", "section", "article",
        "header", "footer", "aside", "figure", "figcaption", "tr", "dt", "dd", "pre", "ul", "ol", "table", "hr", "nav",
    ]
    private static let skipElements: Set<String> = ["head", "style", "script", "title", "rt", "rp", "noscript"]

    init(style: LayoutStyle, fileURL: URL, maxImageSize: CGSize) {
        self.style = style
        self.fileURL = fileURL
        self.maxImageSize = maxImageSize
    }

    static func convert(fileURL: URL, style: LayoutStyle, maxImageSize: CGSize) -> NSAttributedString {
        guard let data = try? Data(contentsOf: fileURL) else { return NSAttributedString() }
        let converter = HTMLAttributedConverter(style: style, fileURL: fileURL, maxImageSize: maxImageSize)
        let parser = XMLParser(data: HTMLEntities.xmlSafe(data))
        parser.delegate = converter
        parser.shouldResolveExternalEntities = false
        let ok = parser.parse()
        if !ok && converter.output.length == 0 {
            return converter.plainTextFallback(data)
        }
        return converter.finish()
    }

    // MARK: - XMLParserDelegate

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = XMLTree.localName(elementName).lowercased()
        var attrs: [String: String] = [:]
        for (key, value) in attributeDict { attrs[XMLTree.localName(key).lowercased()] = value }

        if name == "body" { bodySeen = true }
        if Self.skipElements.contains(name) { skipDepth += 1 }
        stack.append((name, alignment(from: attrs)))
        guard skipDepth == 0 else { return }

        switch name {
        case "b", "strong": boldDepth += 1
        case "i", "em", "cite": italicDepth += 1
        case "small", "sup", "sub": smallDepth += 1
        case "h1", "h2", "h3", "h4", "h5", "h6": headingLevel = Int(name.dropFirst()) ?? 3
        case "ul", "ol": listDepth += 1
        case "blockquote": quoteDepth += 1
        case "pre": preDepth += 1
        default: break
        }

        if Self.blockElements.contains(name) { breakParagraph() }
        switch name {
        case "br":
            appendRaw("\u{2028}")
            atParagraphStart = true
        case "li":
            appendText("• ")
        case "img", "image":
            if let src = attrs["src"] ?? attrs["href"] { appendImage(src) }
        case "td", "th":
            if !atParagraphStart { pendingSpace = true }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = XMLTree.localName(elementName).lowercased()
        if skipDepth == 0 {
            if Self.blockElements.contains(name) { breakParagraph() }
            switch name {
            case "b", "strong": boldDepth = max(0, boldDepth - 1)
            case "i", "em", "cite": italicDepth = max(0, italicDepth - 1)
            case "small", "sup", "sub": smallDepth = max(0, smallDepth - 1)
            case "h1", "h2", "h3", "h4", "h5", "h6": headingLevel = 0
            case "ul", "ol": listDepth = max(0, listDepth - 1)
            case "blockquote": quoteDepth = max(0, quoteDepth - 1)
            case "pre": preDepth = max(0, preDepth - 1)
            default: break
            }
        }
        if Self.skipElements.contains(name) { skipDepth = max(0, skipDepth - 1) }
        if !stack.isEmpty { stack.removeLast() }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard skipDepth == 0, bodySeen else { return }
        if preDepth > 0 {
            appendText(string.replacingOccurrences(of: "\n", with: "\u{2028}"))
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
        if atParagraphStart && usesIndent {
            // 原文自带的全角缩进去掉，统一由段落样式缩进
            while collapsed.hasPrefix("\u{3000}") || collapsed.hasPrefix("\u{00A0}") { collapsed.removeFirst() }
        }
        guard !collapsed.isEmpty else { return }
        if pendingSpace && !atParagraphStart { appendText(" ") }
        pendingSpace = trailingSpace
        appendText(collapsed)
    }

    // MARK: - Building

    private var currentAlignment: NSTextAlignment? {
        for entry in stack.reversed() { if let align = entry.align { return align } }
        return nil
    }

    private var usesIndent: Bool {
        headingLevel == 0 && listDepth == 0 && preDepth == 0 && (currentAlignment ?? .natural) != .center && (currentAlignment ?? .natural) != .right
    }

    private func alignment(from attrs: [String: String]) -> NSTextAlignment? {
        let styleText = (attrs["style"] ?? "").lowercased().replacingOccurrences(of: " ", with: "")
        let classText = (attrs["class"] ?? "").lowercased()
        if styleText.contains("text-align:center") || attrs["align"]?.lowercased() == "center" || classText.contains("center") {
            return .center
        }
        if styleText.contains("text-align:right") || attrs["align"]?.lowercased() == "right" || classText.contains("right") {
            return .right
        }
        if styleText.contains("text-align:left") { return .left }
        return nil
    }

    private func breakParagraph() {
        pendingSpace = false
        if output.length > 0 && !atParagraphStart {
            appendRaw("\n")
        }
        atParagraphStart = true
    }

    private func attributes() -> [NSAttributedString.Key: Any] {
        let headingScale: [Double] = [1.0, 1.5, 1.35, 1.2, 1.1, 1.05, 1.0]
        var size = style.fontSize
        if headingLevel > 0 { size *= headingScale[min(headingLevel, 6)] }
        if smallDepth > 0 { size *= 0.8 }
        let weight: UIFont.Weight = (boldDepth > 0 || headingLevel > 0) ? .semibold : .regular
        var font = style.font(size: size, weight: weight)
        if italicDepth > 0, let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitItalic)) {
            font = UIFont(descriptor: descriptor, size: CGFloat(size))
        }

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = CGFloat(style.lineSpacing)
        paragraph.lineBreakMode = .byWordWrapping
        if headingLevel > 0 {
            paragraph.paragraphSpacing = CGFloat(style.fontSize * 1.0)
            paragraph.paragraphSpacingBefore = CGFloat(style.fontSize * 0.6)
            paragraph.alignment = currentAlignment ?? .natural
        } else {
            paragraph.paragraphSpacing = CGFloat(style.paragraphSpacing)
            paragraph.alignment = currentAlignment ?? .justified
        }
        let indent = CGFloat(quoteDepth) * CGFloat(style.fontSize * 1.5) + CGFloat(max(listDepth - 1, 0)) * CGFloat(style.fontSize)
        if indent > 0 {
            paragraph.headIndent = indent
            paragraph.firstLineHeadIndent += indent
        }
        let color = quoteDepth > 0 ? style.theme.text.withAlphaComponent(0.8) : style.theme.text
        return ChapterTypesetter.attributes(font: font, paragraph: paragraph, color: color)
    }

    private func appendText(_ text: String) {
        guard !text.isEmpty else { return }
        let value = (atParagraphStart && usesIndent) ? "\u{3000}\u{3000}" + text : text
        output.append(NSAttributedString(string: value, attributes: attributes()))
        atParagraphStart = false
    }

    private func appendRaw(_ text: String) {
        output.append(NSAttributedString(string: text, attributes: attributes()))
    }

    private func appendImage(_ src: String) {
        let relative = EPUBParser.stripFragment(EPUBParser.decodePath(src))
        guard !relative.isEmpty, !relative.hasPrefix("http") else { return }
        let url = fileURL.deletingLastPathComponent().appending(path: relative).standardizedFileURL
        guard let image = ReaderImageCache.image(at: url.path) else { return }

        var width = image.size.width
        var height = image.size.height
        guard width > 0, height > 0 else { return }
        let maxWidth = maxImageSize.width
        let maxHeight = max(maxImageSize.height * 0.92 - CGFloat(style.lineSpacing) - CGFloat(style.paragraphSpacing), 40)
        if width > maxWidth * 0.5 || width > maxWidth {
            let scale = maxWidth / width
            width *= scale
            height *= scale
        }
        if height > maxHeight {
            let scale = maxHeight / height
            width *= scale
            height *= scale
        }
        width = floor(width)
        height = floor(height)

        let inline = atParagraphStart == false && height < CGFloat(style.fontSize * 2)
        if !inline { breakParagraph() }

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.paragraphSpacing = CGFloat(style.paragraphSpacing)
        var attrs: [NSAttributedString.Key: Any] = [
            .readerImagePath: url.path,
            .paragraphStyle: paragraph,
            .font: style.font(size: style.fontSize, weight: .regular),
        ]
        if let delegate = ImageRun.delegate(width: width, height: height) {
            attrs[NSAttributedString.Key(kCTRunDelegateAttributeName as String)] = delegate
        }
        output.append(NSAttributedString(string: "\u{FFFC}", attributes: attrs))
        atParagraphStart = false
        if !inline { breakParagraph() }
    }

    private func finish() -> NSAttributedString {
        // 去掉末尾换行
        while output.length > 0 {
            let last = (output.string as NSString).substring(from: output.length - 1)
            if last == "\n" || last == "\u{2028}" {
                output.deleteCharacters(in: NSRange(location: output.length - 1, length: 1))
            } else {
                break
            }
        }
        return output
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
