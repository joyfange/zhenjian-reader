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
        if !cleanTitle.isEmpty, let first = lines.first, first == cleanTitle { lines.removeFirst() }

        let result = NSMutableAttributedString()

        if !cleanTitle.isEmpty {
            let titleParagraph = NSMutableParagraphStyle()
            titleParagraph.lineSpacing = CGFloat(style.lineSpacing * 0.6)
            titleParagraph.paragraphSpacing = CGFloat(style.fontSize * 1.4)
            titleParagraph.lineBreakMode = .byWordWrapping
            let titleFont = style.font(size: style.fontSize * 1.3, weight: .semibold)
            result.append(NSAttributedString(string: cleanTitle + "\n",
                                             attributes: attributes(font: titleFont, paragraph: titleParagraph, color: style.theme.text)))
        }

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
    static func paginate(_ framesetter: CTFramesetter, length: Int, size: CGSize) -> [NSRange] {
        guard length > 0, size.width > 10, size.height > 10 else {
            return [NSRange(location: 0, length: length)]
        }
        let path = CGPath(rect: CGRect(origin: .zero, size: size), transform: nil)
        var pages: [NSRange] = []
        var location = 0
        while location < length {
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: location, length: 0), path, nil)
            var visible = CTFrameGetVisibleStringRange(frame).length
            // 单个元素比整页还大时强制前进，避免死循环或丢内容
            if visible <= 0 { visible = 1 }
            visible = min(visible, length - location)
            pages.append(NSRange(location: location, length: visible))
            location += visible
        }
        return pages
    }
}

/// 用 CoreText 绘制一页：与分页使用同一个 framesetter，保证排版一致；随后绘制图片
final class CoreTextPageView: UIView {
    var framesetter: CTFramesetter?
    var range = NSRange(location: 0, length: 0)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ rect: CGRect) {
        guard let framesetter, range.length > 0, let context = UIGraphicsGetCurrentContext() else { return }
        context.textMatrix = .identity
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        let path = CGPath(rect: bounds, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: range.location, length: range.length), path, nil)
        CTFrameDraw(frame, context)
        drawImages(in: frame, context: context)
    }

    private func drawImages(in frame: CTFrame, context: CGContext) {
        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        let imageKey = NSAttributedString.Key.readerImagePath.rawValue
        let ruleKey = NSAttributedString.Key.readerRuleColor.rawValue
        for (index, line) in lines.enumerated() {
            guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { continue }
            for run in runs {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                let path = attributes[imageKey] as? String
                let ruleColor = attributes[ruleKey] as? UIColor
                guard path != nil || ruleColor != nil else { continue }
                var ascent: CGFloat = 0
                var descent: CGFloat = 0
                let width = CGFloat(CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), &ascent, &descent, nil))
                let x = origins[index].x + CTLineGetOffsetForStringIndex(line, CTRunGetStringRange(run).location, nil)
                let rect = CGRect(x: x, y: origins[index].y - descent, width: width, height: ascent + descent)
                if let path, let image = ReaderImageCache.image(at: path)?.cgImage {
                    context.draw(image, in: rect)
                } else if let ruleColor {
                    context.setFillColor(ruleColor.cgColor)
                    context.fill(CGRect(x: rect.minX, y: rect.midY - 0.5, width: rect.width, height: 1))
                }
            }
        }
    }
}
