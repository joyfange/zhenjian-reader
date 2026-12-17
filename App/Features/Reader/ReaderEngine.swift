import UIKit
import CoreText

/// 页面几何：整屏尺寸、安全区与页边距，算出正文绘制区域
struct PageGeometry: Equatable {
    var size: CGSize
    var insets: UIEdgeInsets
    var margin: CGFloat

    static let headerHeight: CGFloat = 34
    static let footerHeight: CGFloat = 30

    var textFrame: CGRect {
        let top = max(insets.top, 20) + PageGeometry.headerHeight
        let bottom = max(insets.bottom, 10) + PageGeometry.footerHeight
        let left = insets.left + margin
        let right = insets.right + margin
        return CGRect(x: left, y: top,
                      width: max(size.width - left - right, 10),
                      height: max(size.height - top - bottom, 10))
    }
}

/// 把章节原文排成富文本：标题 + 首行缩进两格的段落
enum ChapterTypesetter {
    static let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}\u{00A0}"))

    static func make(title: String, raw: String, style: LayoutStyle) -> NSAttributedString {
        var lines = raw.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: trimSet) }
            .filter { !$0.isEmpty }
        let cleanTitle = title.trimmingCharacters(in: trimSet)
        if let first = lines.first, first == cleanTitle { lines.removeFirst() }

        let result = NSMutableAttributedString()

        let titleParagraph = NSMutableParagraphStyle()
        titleParagraph.lineSpacing = CGFloat(style.lineSpacing * 0.6)
        titleParagraph.paragraphSpacing = CGFloat(style.fontSize * 1.4)
        titleParagraph.lineBreakMode = .byWordWrapping
        let titleFont = style.font(size: style.fontSize * 1.3, weight: .semibold)
        result.append(NSAttributedString(string: cleanTitle + "\n",
                                         attributes: attributes(font: titleFont, paragraph: titleParagraph, color: style.theme.text)))

        let bodyParagraph = NSMutableParagraphStyle()
        bodyParagraph.lineSpacing = CGFloat(style.lineSpacing)
        bodyParagraph.paragraphSpacing = CGFloat(style.paragraphSpacing)
        bodyParagraph.alignment = .justified
        bodyParagraph.lineBreakMode = .byWordWrapping
        let bodyFont = style.font(size: style.fontSize, weight: .regular)
        let body = lines.map { "\u{3000}\u{3000}" + $0 }.joined(separator: "\n")
        result.append(NSAttributedString(string: body,
                                         attributes: attributes(font: bodyFont, paragraph: bodyParagraph, color: style.theme.text)))
        return result
    }

    static func attributes(font: UIFont, paragraph: NSParagraphStyle, color: UIColor) -> [NSAttributedString.Key: Any] {
        [
            .font: font,
            .paragraphStyle: paragraph,
            .foregroundColor: color,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor,
        ]
    }
}

/// CoreText 分页：逐帧排版，取每帧可见范围作为一页
enum Paginator {
    static func paginate(_ text: NSAttributedString, size: CGSize) -> [NSRange] {
        guard text.length > 0, size.width > 10, size.height > 10 else {
            return [NSRange(location: 0, length: text.length)]
        }
        let framesetter = CTFramesetterCreateWithAttributedString(text as CFAttributedString)
        let path = CGPath(rect: CGRect(origin: .zero, size: size), transform: nil)
        var pages: [NSRange] = []
        var location = 0
        while location < text.length {
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: location, length: 0), path, nil)
            let visible = CTFrameGetVisibleStringRange(frame)
            guard visible.length > 0 else { break }
            pages.append(NSRange(location: location, length: visible.length))
            location += visible.length
        }
        if pages.isEmpty { pages = [NSRange(location: 0, length: text.length)] }
        return pages
    }
}

/// 用 CoreText 绘制一页正文
final class CoreTextPageView: UIView {
    var text: NSAttributedString?
    var range = NSRange(location: 0, length: 0)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ rect: CGRect) {
        guard let text, range.length > 0, NSMaxRange(range) <= text.length,
              let context = UIGraphicsGetCurrentContext() else { return }
        let page = text.attributedSubstring(from: range)
        context.textMatrix = .identity
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        let framesetter = CTFramesetterCreateWithAttributedString(page as CFAttributedString)
        let path = CGPath(rect: bounds, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        CTFrameDraw(frame, context)
    }
}
