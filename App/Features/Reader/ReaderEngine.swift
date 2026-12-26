import UIKit
import CoreText

/// 页面几何：整屏尺寸、安全区与页边距，算出正文绘制区域
struct PageGeometry: Equatable {
    var size: CGSize
    var insets: UIEdgeInsets
    var margin: CGFloat
    var verticalMargin: CGFloat = 8
    var showHeader: Bool = true
    var showFooter: Bool = true
    /// 页眉页脚的内容与样式
    var tips = ReaderTipConfig.standard

    /// 页眉 / 页脚占的高度：文字一行 + 上下留白（默认 26 / 24），再加上四边边距
    private var headerBand: CGFloat { tips.lineHeight + 10 }
    private var footerBand: CGFloat { tips.lineHeight + 8 }
    private var headerTop: CGFloat { ReaderTipConfig.clamp(tips.headerTop, ReaderTipConfig.outerRange) }
    private var headerBottom: CGFloat { ReaderTipConfig.clamp(tips.headerBottom, ReaderTipConfig.innerRange) }
    private var footerTop: CGFloat { ReaderTipConfig.clamp(tips.footerTop, ReaderTipConfig.innerRange) }
    private var footerBottom: CGFloat { ReaderTipConfig.clamp(tips.footerBottom, ReaderTipConfig.outerRange) }

    var textFrame: CGRect {
        // 负的上 / 下边距让页眉页脚往屏幕边靠，但不出屏幕（至少留 4pt）
        let topBase = max(insets.top, 20) + verticalMargin
        let bottomBase = max(insets.bottom, 12) + verticalMargin
        let top = showHeader ? max(topBase + headerTop, 4) + headerBand + headerBottom : topBase
        let bottom = showFooter ? max(bottomBase + footerBottom, 4) + footerBand + footerTop : bottomBase
        let left = insets.left + margin
        let right = insets.right + margin
        return CGRect(x: left, y: top,
                      width: max(size.width - left - right, 10),
                      height: max(size.height - top - bottom, 10))
    }

    /// 页眉文字所在的区域（正文上方）
    var headerFrame: CGRect {
        let text = textFrame
        let left = ReaderTipConfig.clamp(tips.headerLeft, ReaderTipConfig.sideRange)
        let right = ReaderTipConfig.clamp(tips.headerRight, ReaderTipConfig.sideRange)
        let x = max(text.minX + left, 0)
        let maxX = min(text.maxX - right, size.width)
        return CGRect(x: x, y: text.minY - headerBottom - headerBand + 2,
                      width: max(maxX - x, 10), height: tips.lineHeight)
    }

    /// 页脚文字所在的区域（正文下方）
    var footerFrame: CGRect {
        let text = textFrame
        let left = ReaderTipConfig.clamp(tips.footerLeft, ReaderTipConfig.sideRange)
        let right = ReaderTipConfig.clamp(tips.footerRight, ReaderTipConfig.sideRange)
        let x = max(text.minX + left, 0)
        let maxX = min(text.maxX - right, size.width)
        return CGRect(x: x, y: text.maxY + footerTop + 8,
                      width: max(maxX - x, 10), height: tips.lineHeight)
    }
}

/// 把章节原文排成富文本：标题 + 按设置缩进的段落
enum ChapterTypesetter {
    static let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}\u{00A0}"))

    static func make(title: String, raw: String, style: LayoutStyle, width: CGFloat = 0, chapterIndex: Int = 0,
                     geometry: PageGeometry? = nil) -> NSAttributedString {
        // 段落按所有换行符切分：除了 \n，还有 \r、\r\n、U+2028（行分隔符）、U+2029、U+0085。
        // 以前只认 \n，混进来的 U+2028 会让几段连成一段：段首不缩进、没有段距，
        // 而且 U+2028 前的那一行在两端对齐时被拉开（字与字之间空得很大）
        var lines = (raw as NSString).components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: trimSet) }
            .filter { !$0.isEmpty }
        let cleanTitle = title.trimmingCharacters(in: trimSet)
        if !cleanTitle.isEmpty, let first = lines.first, first == cleanTitle { lines.removeFirst() }

        let result = NSMutableAttributedString()
        let textColor = style.palette.textColor

        let titleEnv = style.chapterTitle.map { _ in
            TitleEnvironment(layout: style, width: width, geometry: geometry, chapterIndex: chapterIndex)
        }
        if !cleanTitle.isEmpty, let titleStyle = style.chapterTitle, let titleEnv, !style.vertical {
            // 章节标题样式：排成卡片图（文字、装饰、头图），正文首行题记可并入副标题
            var subtitle: String?
            if titleStyle.cleanup.subtitle == .firstLine || titleStyle.cleanup.subtitle == .both,
               let first = lines.first, ChapterTitleTypesetter.subtitleCandidate(first) {
                subtitle = first
                lines.removeFirst()
            }
            result.append(ChapterTitleTypesetter.block(title: cleanTitle, subtitle: subtitle, style: titleStyle, layout: style,
                                                       env: titleEnv, includeHeader: true))
            if !lines.isEmpty { result.append(ChapterTitleTypesetter.lineBreak()) }
        } else if !cleanTitle.isEmpty, let titleStyle = style.chapterTitle, let titleEnv {
            // 竖排：竖着的题签卡片（画不出来时只按章名的字体、字号、颜色排一行）
            let made = ChapterTitleTypesetter.verticalBlock(title: cleanTitle, style: titleStyle, layout: style, env: titleEnv)
                ?? ChapterTitleTypesetter.simple(title: cleanTitle, style: titleStyle, layout: style, env: titleEnv)
            let simple = NSMutableAttributedString(attributedString: made)
            if !lines.isEmpty, simple.length > 0 {
                simple.append(NSAttributedString(string: "\n", attributes: simple.attributes(at: max(simple.length - 1, 0), effectiveRange: nil)))
            }
            result.append(simple)
        } else if !cleanTitle.isEmpty {
            let titleParagraph = NSMutableParagraphStyle()
            titleParagraph.lineSpacing = CGFloat(style.lineSpacing * 0.6)
            titleParagraph.paragraphSpacing = CGFloat(style.fontSize * 1.4)
            titleParagraph.alignment = style.titleCentered ? .center : .natural
            titleParagraph.lineBreakMode = .byWordWrapping
            let titleFont = style.font(size: style.fontSize + style.titleSizeDelta, weight: style.titleBold ? .bold : style.bodyWeight)
            var attrs = attributes(font: titleFont, paragraph: titleParagraph, color: textColor)
            attrs[.kern] = style.kern
            result.append(NSAttributedString(string: cleanTitle + (lines.isEmpty ? "" : "\n"), attributes: attrs))
        }

        guard !lines.isEmpty else { return result }
        let bodyParagraph = NSMutableParagraphStyle()
        bodyParagraph.lineSpacing = CGFloat(style.lineSpacing)
        bodyParagraph.paragraphSpacing = CGFloat(style.paragraphSpacing)
        bodyParagraph.alignment = style.justified ? .justified : .natural
        bodyParagraph.lineBreakMode = .byWordWrapping
        let bodyFont = style.font(size: style.fontSize, weight: style.bodyWeight)
        let prefix = String(repeating: "\u{3000}", count: max(0, min(style.indent, 4)))
        let body = lines.map { prefix + $0 }.joined(separator: "\n")
        var attrs = attributes(font: bodyFont, paragraph: bodyParagraph, color: textColor)
        attrs[.kern] = style.kern
        let bodyStart = result.length
        result.append(NSAttributedString(string: body, attributes: attrs))
        if !style.highlightRules.isEmpty {
            ReaderHighlighter.apply(style.highlightRules, to: result,
                                    range: NSRange(location: bodyStart, length: result.length - bodyStart),
                                    dark: style.palette.isDark, vertical: style.vertical)
        }
        if style.vertical {
            VerticalText.prepare(result, bodyStart: bodyStart, indent: prefix.utf16.count,
                                 advance: CGFloat(style.fontSize) + style.kern)
        } else if let titleStyle = style.chapterTitle, titleStyle.dropCap.enabled, !cleanTitle.isEmpty, let titleEnv {
            // 首字下沉
            TitleDropCapper.apply(to: result, from: bodyStart, width: titleEnv.width, style: titleStyle, env: titleEnv)
        }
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

/// 页面上一张铺满屏幕宽的图
struct BleedImageItem {
    var path: String
    /// 占位在页面视图（正文区）坐标里的范围
    var rect: CGRect
    /// 章首头图（标题样式画的图，画布已按屏幕宽排好，按宽度铺满、底边对齐即可，不能再裁切）
    var isTitleHeader = false
    /// 头图顶到屏幕顶边：页眉处理方式（0 隐藏 · 1 压在图上）；nil = 不顶边
    var headerTopMode: Int?

    /// 在这一页的最上面（上面没有别的内容）
    var isAtTop: Bool { rect.minY < 2 }
}

/// 铺满屏幕宽的图怎么放
enum BleedImageLayout {
    /// 标题头图：按宽度等比缩放、底边对齐 bottom，visibleTop 以上裁掉（顶到屏幕顶边时 visibleTop = 0 正好露出整张画布）
    static func titleHeaderView(image: UIImage, width: CGFloat, visibleTop: CGFloat, bottom: CGFloat) -> UIView {
        let container = UIView(frame: CGRect(x: 0, y: visibleTop, width: width, height: max(bottom - visibleTop, 1)))
        container.clipsToBounds = true
        container.isUserInteractionEnabled = false
        let fullHeight = image.size.width > 0 ? width * image.size.height / image.size.width : container.bounds.height
        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleToFill
        imageView.frame = CGRect(x: 0, y: container.bounds.height - fullHeight, width: width, height: fullHeight)
        container.addSubview(imageView)
        return container
    }

    /// 书内插图：按比例填满，在页首时往上铺到 top
    static func illustrationView(image: UIImage, frame: CGRect) -> UIView {
        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.isUserInteractionEnabled = false
        imageView.frame = frame
        return imageView
    }

    /// 页眉压在顶边头图上时垫一层纸色渐变，保证页眉文字看得清（日夜间都用当前纸色）
    static func headerScrim(color: UIColor, width: CGFloat, height: CGFloat) -> UIView {
        let view = ScrimView(frame: CGRect(x: 0, y: 0, width: width, height: max(height, 1)))
        view.isUserInteractionEnabled = false
        view.gradient.colors = [color.withAlphaComponent(0.86).cgColor, color.withAlphaComponent(0.6).cgColor,
                                color.withAlphaComponent(0).cgColor]
        view.gradient.locations = [0, 0.6, 1]
        return view
    }

    private final class ScrimView: UIView {
        override class var layerClass: AnyClass { CAGradientLayer.self }
        var gradient: CAGradientLayer { layer as! CAGradientLayer }
    }
}

/// CoreText 分页：逐帧排版，取每帧可见范围作为一页
enum Paginator {
    static func paginate(_ framesetter: CTFramesetter, length: Int, size: CGSize, vertical: Bool = false) -> [NSRange] {
        guard length > 0, size.width > 10, size.height > 10 else {
            return [NSRange(location: 0, length: length)]
        }
        let path = CGPath(rect: CGRect(origin: .zero, size: size), transform: nil)
        var pages: [NSRange] = []
        var location = 0
        while location < length {
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: location, length: 0), path,
                                                 vertical ? VerticalText.frameAttributes : nil)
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
    var highlights: [PageHighlight] = []
    /// 竖排：列从右往左排
    var vertical = false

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
        let frame = makeFrame(framesetter)
        // 擦掉了线、只留想法的不画线（v0.61.1），只在下面画想法标记
        let below = highlights.filter { $0.drawsLine && $0.style != .strike }
        let above = highlights.filter { $0.drawsLine && $0.style == .strike }
        if vertical {
            // 竖排也画行内色块（v0.67.0：正则高亮的背景色块、EPUB 的行内底色）
            PageDecorationPainter.drawVerticalInlineBoxes(in: frame, bounds: bounds, context: context)
            PageDecorationPainter.drawVerticalHighlights(below, in: frame, bounds: bounds, context: context)
            CTFrameDraw(frame, context)
            // 删除线压在字上面
            PageDecorationPainter.drawVerticalHighlights(above, in: frame, bounds: bounds, context: context)
            drawImages(in: frame, context: context)
            PageDecorationPainter.drawBadges(PageDecorationPainter.noteBadges(highlights, in: frame, bounds: bounds, vertical: true),
                                             context: context)
            return
        }
        drawImages(in: frame, context: context, anchoredOnly: true)
        PageDecorationPainter.drawBackgrounds(in: frame, pageRange: range, bounds: bounds, context: context)
        PageDecorationPainter.drawHighlights(below, in: frame, bounds: bounds, context: context)
        drawTextEffects(in: frame, context: context, beforeText: true)
        CTFrameDraw(frame, context)
        drawTextEffects(in: frame, context: context, beforeText: false)
        // 删除线压在字上面（荧光笔、直线、波浪线、虚线在字下面）
        PageDecorationPainter.drawHighlights(above, in: frame, bounds: bounds, context: context)
        drawImages(in: frame, context: context)
        // 想法标记画在最上面
        PageDecorationPainter.drawBadges(PageDecorationPainter.noteBadges(highlights, in: frame, bounds: bounds, vertical: false),
                                         context: context)
    }

    /// 点在哪条想法的标记上（视图坐标）：返回那条划线的 id（标记周围多留 12pt 好点中）
    func noteBadge(at point: CGPoint) -> UUID? {
        guard let framesetter, range.length > 0, highlights.contains(where: \.underline) else { return nil }
        let frame = makeFrame(framesetter)
        let flipped = CGPoint(x: point.x, y: bounds.height - point.y)
        let badges = PageDecorationPainter.noteBadges(highlights, in: frame, bounds: bounds, vertical: vertical)
        var best: (id: UUID, distance: CGFloat)?
        for badge in badges {
            guard let id = badge.id else { continue }
            let distance = hypot(badge.center.x - flipped.x, badge.center.y - flipped.y)
            guard distance <= badge.radius + 12 else { continue }
            if best == nil || distance < best!.distance { best = (id, distance) }
        }
        return best?.id
    }

    /// 某条想法标记在视图坐标里的位置（弹出想法气泡时指向它）
    func noteBadgeRect(for id: UUID) -> CGRect? {
        guard let framesetter, range.length > 0 else { return nil }
        let frame = makeFrame(framesetter)
        guard let badge = PageDecorationPainter.noteBadges(highlights, in: frame, bounds: bounds, vertical: vertical)
            .first(where: { $0.id == id }) else { return nil }
        let r = badge.radius
        return CGRect(x: badge.center.x - r, y: bounds.height - badge.center.y - r, width: r * 2, height: r * 2)
    }

    /// 标题样式的文字阴影（文字下面先带阴影画一遍）和删除线（文字之后画）
    private func drawTextEffects(in frame: CTFrame, context: CGContext, beforeText: Bool) {
        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return }
        let key = beforeText ? NSAttributedString.Key.readerTextShadow.rawValue : NSAttributedString.Key.readerStrike.rawValue
        var origins: [CGPoint]?
        for (index, line) in lines.enumerated() {
            guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { continue }
            for run in runs {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                guard let value = attributes[key] else { continue }
                if origins == nil {
                    var all = [CGPoint](repeating: .zero, count: lines.count)
                    CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &all)
                    origins = all
                }
                guard let origin = origins?[index] else { continue }
                context.saveGState()
                if beforeText, let shadow = value as? NSShadow {
                    let color = (shadow.shadowColor as? UIColor)?.cgColor
                    // CoreText 坐标 y 向上：阴影的 y 方向取反
                    context.setShadow(offset: CGSize(width: shadow.shadowOffset.width, height: -shadow.shadowOffset.height),
                                      blur: shadow.shadowBlurRadius, color: color)
                    context.textPosition = origin
                    CTRunDraw(run, context, CFRange(location: 0, length: 0))
                } else if let color = value as? UIColor {
                    let rect = runRect(run, line: line, origin: origin)
                    let font = attributes[NSAttributedString.Key.font.rawValue] as? UIFont
                    let y = origin.y + (font?.xHeight ?? rect.height * 0.3) / 2
                    context.setFillColor(color.cgColor)
                    context.fill(CGRect(x: rect.minX, y: y - 0.5, width: rect.width, height: max((font?.pointSize ?? 16) / 16, 1)))
                }
                context.restoreGState()
            }
        }
    }

    /// 一个字形段在 CoreText 坐标里的矩形：横排沿行向右；竖排沿列向下，列宽为 descent（左）+ ascent（右）
    private func runRect(_ run: CTRun, line: CTLine, origin: CGPoint) -> CGRect {
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = CGFloat(CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), &ascent, &descent, nil))
        let offset = CTLineGetOffsetForStringIndex(line, CTRunGetStringRange(run).location, nil)
        if vertical {
            return CGRect(x: origin.x - descent, y: origin.y - offset - width, width: ascent + descent, height: width)
        }
        return CGRect(x: origin.x + offset, y: origin.y - descent, width: width, height: ascent + descent)
    }

    private func makeFrame(_ framesetter: CTFramesetter) -> CTFrame {
        let path = CGPath(rect: bounds, transform: nil)
        return CTFramesetterCreateFrame(framesetter, CFRange(location: range.location, length: range.length), path,
                                        vertical ? VerticalText.frameAttributes : nil)
    }

    /// 这一页上铺满屏幕宽的图（出血头图、占满正文宽度的书内插图）的占位：图片路径和占位在视图坐标里的范围（横排）
    func bleedImages() -> [BleedImageItem] {
        guard !vertical, let framesetter, range.length > 0 else { return [] }
        let frame = makeFrame(framesetter)
        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return [] }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        var result: [BleedImageItem] = []
        for (index, line) in lines.enumerated() {
            guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { continue }
            for run in runs {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                guard attributes[NSAttributedString.Key.readerImageBleed.rawValue] != nil,
                      let path = attributes[NSAttributedString.Key.readerImagePath.rawValue] as? String else { continue }
                let rect = runRect(run, line: line, origin: origins[index])
                let height = (attributes[NSAttributedString.Key.readerImageFitSize.rawValue] as? NSValue)?.cgSizeValue.height
                    ?? rect.height
                let isTitle = attributes[NSAttributedString.Key.readerTitleCard.rawValue] != nil
                let top = (attributes[NSAttributedString.Key.readerTitleHeaderTop.rawValue] as? NSNumber)?.intValue
                if attributes[NSAttributedString.Key.readerImageAnchorTop.rawValue] != nil {
                    // 压图：顶边对齐占位顶边
                    result.append(BleedImageItem(path: path, rect: CGRect(x: 0, y: bounds.height - rect.maxY, width: bounds.width, height: height),
                                                 isTitleHeader: isTitle, headerTopMode: top))
                    continue
                }
                let maxY = bounds.height - (rect.midY - height / 2)
                result.append(BleedImageItem(path: path, rect: CGRect(x: 0, y: maxY - height, width: bounds.width, height: height),
                                             isTitleHeader: isTitle, headerTopMode: top))
            }
        }
        return result
    }

    /// 某个字的光标位置（视图坐标，宽度为 0）：trailing 为字的右边。只支持横排
    func caretRect(at index: Int, trailing: Bool) -> CGRect? {
        guard !vertical, let framesetter, NSLocationInRange(index, range) else { return nil }
        let frame = makeFrame(framesetter)
        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return nil }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        for (lineIndex, line) in lines.enumerated() {
            let lineRange = CTLineGetStringRange(line)
            guard index >= lineRange.location, index < lineRange.location + lineRange.length else { continue }
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            let x = origins[lineIndex].x + CTLineGetOffsetForStringIndex(line, trailing ? index + 1 : index, nil)
            let top = bounds.height - (origins[lineIndex].y + ascent)
            return CGRect(x: x, y: top, width: 0, height: ascent + descent)
        }
        return nil
    }

    func stringIndex(at point: CGPoint) -> Int? {
        guard let framesetter, range.length > 0 else { return nil }
        let frame = makeFrame(framesetter)
        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return nil }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        if vertical { return VerticalText.stringIndex(at: point, lines: lines, origins: origins, height: bounds.height) }
        let y = bounds.height - point.y
        var best: (index: Int, distance: CGFloat)?
        for (index, line) in lines.enumerated() {
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            let top = origins[index].y + ascent
            let bottom = origins[index].y - descent
            let distance: CGFloat = y > top ? y - top : (y < bottom ? bottom - y : 0)
            if best == nil || distance < best!.distance { best = (index, distance) }
        }
        guard let best, best.distance < 40 else { return nil }
        let line = lines[best.index]
        let lineRange = CTLineGetStringRange(line)
        var index = CTLineGetStringIndexForPosition(line, CGPoint(x: point.x - origins[best.index].x, y: 0))
        if index == kCFNotFound { return nil }
        index = min(max(index, lineRange.location), max(lineRange.location + lineRange.length - 1, lineRange.location))
        return index
    }

    /// 视图坐标里一点落在哪张插图上（返回图片文件路径）
    func imagePath(at point: CGPoint) -> String? {
        guard let framesetter, range.length > 0 else { return nil }
        let frame = makeFrame(framesetter)
        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return nil }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        let flipped = CGPoint(x: point.x, y: bounds.height - point.y)
        let imageKey = NSAttributedString.Key.readerImagePath.rawValue
        for (index, line) in lines.enumerated() {
            guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { continue }
            for run in runs {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                guard let imagePath = attributes[imageKey] as? String,
                      attributes[NSAttributedString.Key.readerTitleCard.rawValue] == nil else { continue }
                let rect = runRect(run, line: line, origin: origins[index])
                // 小图标、装饰花纹不放大
                guard rect.width >= 40, rect.height >= 40 else { continue }
                if rect.insetBy(dx: -6, dy: -6).contains(flipped) { return imagePath }
            }
        }
        return nil
    }

    /// 插图在视图坐标里的位置（打开大图时从这里放大）
    func imageRect(for imagePath: String) -> CGRect? {
        guard let framesetter, range.length > 0 else { return nil }
        let frame = makeFrame(framesetter)
        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return nil }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        let imageKey = NSAttributedString.Key.readerImagePath.rawValue
        for (index, line) in lines.enumerated() {
            guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { continue }
            for run in runs {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                guard attributes[imageKey] as? String == imagePath else { continue }
                let rect = runRect(run, line: line, origin: origins[index])
                return CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
            }
        }
        return nil
    }

    /// anchoredOnly：只画顶边对齐（压图）的头图——它们要先画，垫在标题卡片下面；其余图片在文字之后画
    private func drawImages(in frame: CTFrame, context: CGContext, anchoredOnly: Bool = false) {
        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        let imageKey = NSAttributedString.Key.readerImagePath.rawValue
        let ruleKey = NSAttributedString.Key.readerRuleColor.rawValue
        let dashKey = NSAttributedString.Key.readerRuleDash.rawValue
        for (index, line) in lines.enumerated() {
            guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { continue }
            for run in runs {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                let path = attributes[imageKey] as? String
                let ruleColor = attributes[ruleKey] as? UIColor
                guard path != nil || ruleColor != nil else { continue }
                // 贴顶出血的头图由页面铺满屏幕绘制，这里只留占位
                if attributes[NSAttributedString.Key.readerImageBleed.rawValue] != nil { continue }
                let anchored = attributes[NSAttributedString.Key.readerImageAnchorTop.rawValue] != nil
                if anchored != anchoredOnly { continue }
                let rect = runRect(run, line: line, origin: origins[index])
                if let path, let image = ReaderImageCache.image(at: path)?.cgImage {
                    if let fit = (attributes[NSAttributedString.Key.readerImageFitSize.rawValue] as? NSValue)?.cgSizeValue {
                        // 标题装饰：占位是普通字符，按记下的尺寸画在占位中间
                        var x = rect.midX - fit.width / 2
                        if let align = (attributes[NSAttributedString.Key.readerImageAlign.rawValue] as? NSNumber)?.intValue {
                            x = align == 0 ? 0 : (align == 2 ? bounds.width - fit.width : (bounds.width - fit.width) / 2)
                        } else {
                            // 行内（竖线引用）：占位从 rect.minX 开始
                            x = rect.minX
                        }
                        // 压图：图片顶边对齐占位顶边，多出来的部分压到下面
                        let y = anchored ? rect.maxY - fit.height : rect.midY - fit.height / 2
                        let target = CGRect(x: x, y: y, width: fit.width, height: fit.height)
                        context.draw(image, in: target.integral.width > 0 ? target : rect)
                    } else {
                        context.draw(image, in: rect)
                    }
                } else if let ruleColor {
                    let dash = (attributes[dashKey] as? NSNumber)?.intValue ?? 0
                    context.saveGState()
                    // 竖排时分割线也竖着画
                    let start = vertical ? CGPoint(x: rect.midX, y: rect.maxY) : CGPoint(x: rect.minX, y: rect.midY)
                    let end = vertical ? CGPoint(x: rect.midX, y: rect.minY) : CGPoint(x: rect.maxX, y: rect.midY)
                    if dash == 0 {
                        context.setFillColor(ruleColor.cgColor)
                        context.fill(vertical ? CGRect(x: rect.midX - 0.5, y: rect.minY, width: 1, height: rect.height)
                                              : CGRect(x: rect.minX, y: rect.midY - 0.5, width: rect.width, height: 1))
                    } else {
                        context.setStrokeColor(ruleColor.cgColor)
                        context.setLineWidth(1)
                        context.setLineDash(phase: 0, lengths: dash == 1 ? [1.5, 2.5] : [5, 3])
                        context.move(to: start)
                        context.addLine(to: end)
                        context.strokePath()
                    }
                    context.restoreGState()
                }
            }
        }
    }
}

/// 在文字之前画书内样式里的块背景、边框与行内色块（CoreText 坐标系，y 向上）
enum PageDecorationPainter {
    private struct BoxExtent {
        let decoration: BlockDecoration
        var top: CGFloat
        var bottom: CGFloat
    }

    static func drawBackgrounds(in frame: CTFrame, pageRange: NSRange, bounds: CGRect, context: CGContext) {
        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        let decorationKey = NSAttributedString.Key.readerBlockDecorations.rawValue
        let inlineKey = NSAttributedString.Key.readerInlineBox.rawValue

        var boxes: [ObjectIdentifier: BoxExtent] = [:]
        var order: [ObjectIdentifier] = []
        var parents: [ObjectIdentifier: ObjectIdentifier] = [:]
        var inlineRects: [(InlineBox, CGRect)] = []

        for (index, line) in lines.enumerated() {
            var lineAscent: CGFloat = 0
            var lineDescent: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &lineAscent, &lineDescent, nil)
            let origin = origins[index]
            let lineTop = origin.y + lineAscent
            let lineBottom = origin.y - lineDescent
            guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { continue }
            for run in runs {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                if let stack = attributes[decorationKey] as? NSArray {
                    var parent: ObjectIdentifier?
                    for case let decoration as BlockDecoration in stack {
                        let id = ObjectIdentifier(decoration)
                        if let parent { parents[id] = parent }
                        parent = id
                        if var extent = boxes[id] {
                            extent.top = max(extent.top, lineTop)
                            extent.bottom = min(extent.bottom, lineBottom)
                            boxes[id] = extent
                        } else {
                            boxes[id] = BoxExtent(decoration: decoration, top: lineTop, bottom: lineBottom)
                            order.append(id)
                        }
                    }
                }
                if let box = attributes[inlineKey] as? InlineBox {
                    let runRange = CTRunGetStringRange(run)
                    var ascent: CGFloat = 0
                    var descent: CGFloat = 0
                    let width = CGFloat(CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), &ascent, &descent, nil))
                    guard width > 0 else { continue }
                    let x = origin.x + CTLineGetOffsetForStringIndex(line, runRange.location, nil)
                    let rect = CGRect(x: x - box.paddingX, y: origin.y - descent - box.paddingY,
                                      width: width + box.paddingX * 2, height: ascent + descent + box.paddingY * 2)
                    inlineRects.append((box, rect))
                }
            }
        }

        // 由内向外算盒子：外层盒子包住内层盒子（含内层的内边距与边框）
        let pageEnd = NSMaxRange(pageRange)
        var rects: [ObjectIdentifier: (rect: CGRect, openTop: Bool, openBottom: Bool)] = [:]
        for id in order.reversed() {
            guard let extent = boxes[id] else { continue }
            let decoration = extent.decoration
            // 跨页的块：在页首 / 页尾敞开，不画那一侧的边
            let openTop = decoration.start < pageRange.location
            let openBottom = decoration.end > pageEnd
            // 上下内边距与边框已由占位行排进版面，盒子就是这些行的范围
            let top = openTop ? bounds.maxY : min(extent.top, bounds.maxY)
            let bottom = openBottom ? bounds.minY : max(extent.bottom, bounds.minY)
            let left = min(max(decoration.left, 0), bounds.width - 4)
            let right = max(min(bounds.width - decoration.right, bounds.width), left + 4)
            guard top > bottom else { continue }
            rects[id] = (CGRect(x: left, y: bottom, width: right - left, height: top - bottom), openTop, openBottom)
            if let parent = parents[id], var outer = boxes[parent] {
                outer.top = max(outer.top, top)
                outer.bottom = min(outer.bottom, bottom)
                boxes[parent] = outer
            }
        }
        for id in order {
            guard let item = rects[id], let decoration = boxes[id]?.decoration else { continue }
            draw(decoration, in: item.rect, openTop: item.openTop, openBottom: item.openBottom, context: context)
        }

        for (box, raw) in inlineRects {
            // 色块不超出正文区，避免在页首被裁成半截
            var rect = raw
            if rect.maxY > bounds.maxY { rect.origin.y = bounds.maxY - rect.height }
            if rect.minY < bounds.minY { rect.origin.y = bounds.minY }
            context.setFillColor(box.color.cgColor)
            context.addPath(UIBezierPath(roundedRect: rect, cornerRadius: box.radius).cgPath)
            context.fillPath()
        }
    }

    // MARK: 划线（荧光笔、直线、波浪线、虚线、删除线、字色）与想法标记

    /// 一种字体里汉字字形的上下边（相对基线，向上为正）。线画在字形下面，按字号的比例留空
    struct InkMetrics {
        var em: CGFloat
        var top: CGFloat
        var bottom: CGFloat
    }

    private static let inkLock = NSLock()
    private static var inkCache: [String: InkMetrics] = [:]

    static func ink(of font: UIFont) -> InkMetrics {
        let size = font.pointSize
        let key = "\(font.fontName)|\(size)"
        inkLock.lock()
        if let cached = inkCache[key] {
            inkLock.unlock()
            return cached
        }
        inkLock.unlock()
        let ctFont = font as CTFont
        // 没有汉字字形的字体（纯西文）：按字体的上下伸部估计（含 g、p 的降部）
        var metrics = InkMetrics(em: size, top: max(font.capHeight, font.ascender * 0.8), bottom: -abs(font.descender) * 0.8)
        var characters: [UniChar] = [0x56FD] // 「国」：方块字的字身
        var glyphs: [CGGlyph] = [0]
        if CTFontGetGlyphsForCharacters(ctFont, &characters, &glyphs, 1), glyphs[0] != 0 {
            let box = CTFontGetBoundingRectsForGlyphs(ctFont, .horizontal, &glyphs, nil, 1)
            if box.height > size * 0.3, box.height < size * 2 {
                metrics.top = box.maxY
                metrics.bottom = box.minY
            }
        }
        inkLock.lock()
        if inkCache.count > 300 { inkCache.removeAll() }
        inkCache[key] = metrics
        inkLock.unlock()
        return metrics
    }

    /// 一行（或行里某一段）文字的字形上下边：取这段里最大的字号、最高的顶、最低的底。插图、占位不算
    static func lineInk(_ line: CTLine, range: NSRange?) -> InkMetrics? {
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { return nil }
        var result: InkMetrics?
        for run in runs {
            let cf = CTRunGetStringRange(run)
            if let range, NSIntersectionRange(range, NSRange(location: cf.location, length: cf.length)).length == 0 { continue }
            let attributes = CTRunGetAttributes(run) as NSDictionary
            if attributes[kCTRunDelegateAttributeName as String] != nil { continue }
            guard let font = attributes[NSAttributedString.Key.font.rawValue] as? UIFont, font.pointSize >= 2 else { continue }
            let metrics = PageDecorationPainter.ink(of: font)
            if var current = result {
                current.em = max(current.em, metrics.em)
                current.top = max(current.top, metrics.top)
                current.bottom = min(current.bottom, metrics.bottom)
                result = current
            } else {
                result = metrics
            }
        }
        return result
    }

    /// 线的粗细：随字号变（字号的 6.5%，1～2.6pt），再乘设置里的粗细
    static func lineWidth(em: CGFloat, weighted: Bool = true) -> CGFloat {
        min(max(em * 0.065, 1.0), 2.6) * (weighted ? CGFloat(HighlightLineSettings.weight) : 1)
    }

    /// 波浪线的振幅
    static func waveAmplitude(em: CGFloat) -> CGFloat { max(em * 0.075, 1.1) }

    /// 横排：线（或想法标记）的 y（CoreText 坐标，y 向上）。
    /// 在这段字的字形底下面空出「字号 × 间距」，并且不碰到自己的字、不碰到下一行的字（行距再紧也一样），不出页面
    static func underlineY(line index: Int, lines: [CTLine], origins: [CGPoint], range: NSRange, half: CGFloat,
                           bounds: CGRect) -> (y: CGFloat, em: CGFloat) {
        let line = lines[index]
        let origin = origins[index]
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        _ = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        let own = lineInk(line, range: range) ?? InkMetrics(em: max(ascent + descent, 6) / 1.3, top: ascent * 0.85, bottom: -descent * 0.6)
        let em = max(own.em, 6)
        let glyphBottom = origin.y + own.bottom
        var y = glyphBottom - CGFloat(HighlightLineSettings.gap) * em - half
        // 至少离自己的字形底一点点
        let highest = glyphBottom - half - max(0.8, em * 0.03)
        // 下一行字形顶上面留一点
        var lowest = bounds.minY + half + 0.5
        if index + 1 < lines.count {
            var nextAscent: CGFloat = 0
            var nextDescent: CGFloat = 0
            _ = CTLineGetTypographicBounds(lines[index + 1], &nextAscent, &nextDescent, nil)
            let next = lineInk(lines[index + 1], range: nil) ?? InkMetrics(em: em, top: nextAscent, bottom: -nextDescent)
            lowest = max(lowest, origins[index + 1].y + next.top + half + max(1, em * 0.06))
        }
        if y < lowest { y = lowest }
        // 两头都顾不上（行距小到几乎为 0）时：贴着自己的字形底
        if y > highest { y = highest }
        return (y, em)
    }

    /// 竖排：线（或想法标记）的 x。竖排的字转了 90°，字身的「上」在右边：线画在这一列的右侧（列的右边界 = 基线 + ascent，
    /// 和荧光笔底色的右边一致），再空出「字号 × 间距」的一半；不碰到右边那一列（上一行）的字，不出页面
    static func sideLineX(line index: Int, lines: [CTLine], origins: [CGPoint], range: NSRange, half: CGFloat,
                          bounds: CGRect) -> (x: CGFloat, em: CGFloat) {
        let line = lines[index]
        let origin = origins[index]
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        _ = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        let own = lineInk(line, range: range) ?? InkMetrics(em: max(ascent + descent, 6) / 1.3, top: ascent * 0.85, bottom: -descent * 0.6)
        let em = max(own.em, 6)
        let columnRight = origin.x + max(ascent, own.top)
        var x = columnRight + CGFloat(HighlightLineSettings.gap) * em * 0.5 + half
        // 至少离字形一点点
        let nearest = origin.x + own.top + half + max(0.8, em * 0.03)
        var farthest = bounds.maxX - half - 0.5
        if index > 0 {
            var prevAscent: CGFloat = 0
            var prevDescent: CGFloat = 0
            _ = CTLineGetTypographicBounds(lines[index - 1], &prevAscent, &prevDescent, nil)
            // 右边那一列的左边界（按排版高度算，不管字形怎么摆都不会碰到字）
            farthest = min(farthest, origins[index - 1].x - prevDescent - half - max(1, em * 0.06))
        }
        if x > farthest { x = farthest }
        if x < nearest { x = nearest }
        return (x, em)
    }

    /// 想法标记（一个带「…」的小圆）的位置：划线结尾那个字的后面，压在线上
    struct NoteBadge {
        let id: UUID?
        let center: CGPoint
        let radius: CGFloat
        let color: UIColor
    }

    static func badgeRadius(em: CGFloat) -> CGFloat { min(max(em * 0.28, 5.5), 9) }

    static func noteBadges(_ highlights: [PageHighlight], in frame: CTFrame, bounds: CGRect, vertical: Bool) -> [NoteBadge] {
        let noted = highlights.filter(\.underline)
        guard !noted.isEmpty, let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return [] }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        var result: [NoteBadge] = []
        for (index, line) in lines.enumerated() {
            let cfRange = CTLineGetStringRange(line)
            let lineRange = NSRange(location: cfRange.location, length: cfRange.length)
            for highlight in noted {
                let overlap = NSIntersectionRange(lineRange, highlight.range)
                guard overlap.length > 0, NSMaxRange(overlap) == NSMaxRange(highlight.range) else { continue }
                let color = highlight.color.withAlphaComponent(1)
                if vertical {
                    guard let rect = VerticalText.rect(of: overlap, line: line, origin: origins[index]) else { continue }
                    let place = sideLineX(line: index, lines: lines, origins: origins, range: overlap, half: 0, bounds: bounds)
                    let radius = badgeRadius(em: place.em)
                    let x = min(max(place.x, bounds.minX + radius), bounds.maxX - radius)
                    let y = min(max(rect.minY, bounds.minY + radius), bounds.maxY - radius)
                    result.append(NoteBadge(id: highlight.annotationID, center: CGPoint(x: x, y: y), radius: radius, color: color))
                } else {
                    let endX = CTLineGetOffsetForStringIndex(line, NSMaxRange(overlap), nil)
                    let place = underlineY(line: index, lines: lines, origins: origins, range: overlap, half: 0, bounds: bounds)
                    let radius = badgeRadius(em: place.em)
                    let x = min(max(origins[index].x + endX, bounds.minX + radius), bounds.maxX - radius)
                    let y = min(max(place.y, bounds.minY + radius), bounds.maxY - radius)
                    result.append(NoteBadge(id: highlight.annotationID, center: CGPoint(x: x, y: y), radius: radius, color: color))
                }
            }
        }
        return result
    }

    /// 画想法标记：实心小圆 + 三个白点
    static func drawBadges(_ badges: [NoteBadge], context: CGContext) {
        guard !badges.isEmpty else { return }
        context.saveGState()
        for badge in badges {
            let r = badge.radius
            let c = badge.center
            context.setFillColor(badge.color.cgColor)
            context.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            context.setFillColor(UIColor.white.withAlphaComponent(0.95).cgColor)
            let dot = max(r * 0.17, 0.9)
            for step in -1...1 {
                let x = c.x + CGFloat(step) * r * 0.5
                context.fillEllipse(in: CGRect(x: x - dot, y: c.y - dot, width: dot * 2, height: dot * 2))
            }
        }
        context.restoreGState()
    }

    /// 竖排的行内色块：同一列里同一个色块的连续几段合成一块再画（不会在中间出现圆角缝）
    static func drawVerticalInlineBoxes(in frame: CTFrame, bounds: CGRect, context: CGContext) {
        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        let inlineKey = NSAttributedString.Key.readerInlineBox.rawValue
        context.saveGState()
        defer { context.restoreGState() }
        for (index, line) in lines.enumerated() {
            guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { continue }
            var pieces: [(box: InlineBox, range: NSRange)] = []
            for run in runs {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                guard let box = attributes[inlineKey] as? InlineBox else { continue }
                let cf = CTRunGetStringRange(run)
                let range = NSRange(location: cf.location, length: cf.length)
                guard range.length > 0 else { continue }
                if let last = pieces.last, last.box === box, NSMaxRange(last.range) == range.location {
                    pieces[pieces.count - 1].range.length += range.length
                } else {
                    pieces.append((box, range))
                }
            }
            for piece in pieces {
                guard var rect = VerticalText.rect(of: piece.range, line: line, origin: origins[index]) else { continue }
                rect = rect.insetBy(dx: 0, dy: -piece.box.paddingY)
                // 不超出正文区
                rect = rect.intersection(bounds)
                guard !rect.isNull, rect.width > 0, rect.height > 0 else { continue }
                context.setFillColor(piece.box.color.cgColor)
                context.addPath(UIBezierPath(roundedRect: rect, cornerRadius: min(piece.box.radius, rect.width / 2)).cgPath)
                context.fillPath()
            }
        }
    }

    /// 竖排高亮：每列里被选中的部分画一块底色，或在字的右侧画线、正中画删除线
    static func drawVerticalHighlights(_ highlights: [PageHighlight], in frame: CTFrame, bounds: CGRect, context: CGContext) {
        guard !highlights.isEmpty, let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        context.saveGState()
        defer { context.restoreGState() }
        for (index, line) in lines.enumerated() {
            let cfRange = CTLineGetStringRange(line)
            let lineRange = NSRange(location: cfRange.location, length: cfRange.length)
            for highlight in highlights {
                let overlap = NSIntersectionRange(lineRange, highlight.range)
                guard overlap.length > 0,
                      let rect = VerticalText.rect(of: overlap, line: line, origin: origins[index]) else { continue }
                switch highlight.style {
                case .marker:
                    context.setFillColor(highlight.color.cgColor)
                    context.addPath(UIBezierPath(roundedRect: rect, cornerRadius: 2).cgPath)
                    context.fillPath()
                case .textColor:
                    // 字色由排版文字本身换色，这里不画
                    break
                case .underline, .wavy, .dashed:
                    let em = lineInk(line, range: overlap)?.em ?? rect.width / 1.3
                    let width = lineWidth(em: em)
                    let amplitude = highlight.style == .wavy ? waveAmplitude(em: em) : 0
                    let place = sideLineX(line: index, lines: lines, origins: origins, range: overlap, half: width / 2 + amplitude,
                                          bounds: bounds)
                    strokeLine(from: CGPoint(x: place.x, y: rect.maxY), to: CGPoint(x: place.x, y: rect.minY),
                               style: highlight.style, em: place.em, color: highlight.color, context: context, width: width)
                case .strike:
                    let glyphInk = lineInk(line, range: overlap)
                    let em = glyphInk?.em ?? rect.width / 1.3
                    let x = glyphInk.map { origins[index].x + ($0.top + $0.bottom) / 2 } ?? rect.midX
                    strokeLine(from: CGPoint(x: x, y: rect.maxY), to: CGPoint(x: x, y: rect.minY),
                               style: .strike, em: em, color: highlight.color, context: context, width: lineWidth(em: em, weighted: false))
                }
            }
        }
    }

    /// 直线 / 波浪线 / 虚线 / 删除线：直线两端圆头；波浪线按字号定振幅和周期；虚线按字号定线段长短
    static func strokeLine(from start: CGPoint, to end: CGPoint, style: HighlightStyle, em: CGFloat, color: UIColor,
                           context: CGContext, width: CGFloat) {
        let dx = end.x - start.x, dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0.5 else { return }
        context.saveGState()
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(width)
        context.setLineJoin(.round)
        let path = CGMutablePath()
        switch style {
        case .wavy:
            context.setLineCap(.round)
            context.setLineDash(phase: 0, lengths: [])
            // 单位方向和法线
            let ux = dx / length, uy = dy / length
            let nx = -uy, ny = ux
            let amplitude = waveAmplitude(em: em)
            let period = max(em * 0.4, 5)
            let steps = max(Int(length / 1.2), 2)
            for step in 0...steps {
                let t = length * CGFloat(step) / CGFloat(steps)
                let offset = amplitude * sin(t / period * 2 * .pi)
                let point = CGPoint(x: start.x + ux * t + nx * offset, y: start.y + uy * t + ny * offset)
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
        case .dashed:
            context.setLineCap(.butt)
            context.setLineDash(phase: 0, lengths: [max(em * 0.3, 3), max(em * 0.16, 2)])
            path.move(to: start)
            path.addLine(to: end)
        default:
            context.setLineCap(.round)
            context.setLineDash(phase: 0, lengths: [])
            path.move(to: start)
            path.addLine(to: end)
        }
        context.addPath(path)
        context.strokePath()
        context.restoreGState()
    }

    /// 横排高亮：荧光笔画底色；直线 / 波浪线 / 虚线画在字形下面（不压字、不碰下一行）；删除线压在字身正中
    static func drawHighlights(_ highlights: [PageHighlight], in frame: CTFrame, bounds: CGRect, context: CGContext) {
        guard !highlights.isEmpty, let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        context.saveGState()
        defer { context.restoreGState() }
        for (index, line) in lines.enumerated() {
            let cfRange = CTLineGetStringRange(line)
            let lineRange = NSRange(location: cfRange.location, length: cfRange.length)
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            let origin = origins[index]
            for highlight in highlights {
                let overlap = NSIntersectionRange(lineRange, highlight.range)
                guard overlap.length > 0 else { continue }
                let startX = CTLineGetOffsetForStringIndex(line, overlap.location, nil)
                let endX = CTLineGetOffsetForStringIndex(line, NSMaxRange(overlap), nil)
                guard endX > startX else { continue }
                let rect = CGRect(x: origin.x + startX, y: origin.y - descent - 1, width: endX - startX, height: ascent + descent + 2)
                switch highlight.style {
                case .marker:
                    context.setFillColor(highlight.color.cgColor)
                    context.addPath(UIBezierPath(roundedRect: rect, cornerRadius: 2).cgPath)
                    context.fillPath()
                case .textColor:
                    // 字色由排版文字本身换色，这里不画
                    break
                case .underline, .wavy, .dashed:
                    let em = lineInk(line, range: overlap)?.em ?? (ascent + descent) / 1.3
                    let width = lineWidth(em: em)
                    let amplitude = highlight.style == .wavy ? waveAmplitude(em: em) : 0
                    let place = underlineY(line: index, lines: lines, origins: origins, range: overlap, half: width / 2 + amplitude,
                                           bounds: bounds)
                    strokeLine(from: CGPoint(x: rect.minX, y: place.y), to: CGPoint(x: rect.maxX, y: place.y),
                               style: highlight.style, em: place.em, color: highlight.color, context: context, width: width)
                case .strike:
                    // 方块字字身的正中
                    let glyphInk = lineInk(line, range: overlap)
                    let em = glyphInk?.em ?? (ascent + descent) / 1.3
                    let y = glyphInk.map { origin.y + ($0.top + $0.bottom) / 2 } ?? origin.y + (ascent - descent) / 2
                    strokeLine(from: CGPoint(x: rect.minX, y: y), to: CGPoint(x: rect.maxX, y: y),
                               style: .strike, em: em, color: highlight.color, context: context, width: lineWidth(em: em, weighted: false))
                }
            }
        }
    }

    /// 多层背景：按 CSS 的定位框、裁剪框、位置、尺寸画（最后一层在最底下）。CoreText 坐标 y 向上
    private static func drawLayers(_ decoration: BlockDecoration, in rect: CGRect, rounded: Bool, context: CGContext) {
        let e = decoration.edges
        func w(_ edge: BorderEdge) -> CGFloat { edge.isVisible ? edge.width : 0 }
        let padding = CGRect(x: rect.minX + w(e[3]), y: rect.minY + w(e[2]),
                             width: max(rect.width - w(e[1]) - w(e[3]), 0), height: max(rect.height - w(e[0]) - w(e[2]), 0))
        let padTop = max(decoration.paddingTop - decoration.leading, 0)
        let padBottom = max(decoration.paddingBottom - decoration.leading, 0)
        let content = CGRect(x: padding.minX + decoration.paddingLeft, y: padding.minY + padBottom,
                             width: max(padding.width - decoration.paddingLeft - decoration.paddingRight, 0),
                             height: max(padding.height - padTop - padBottom, 0))
        func box(_ kind: BackgroundLayer.Box) -> CGRect {
            switch kind {
            case .border: return rect
            case .padding: return padding
            case .content: return content
            }
        }
        for layer in decoration.layers.reversed() {
            let origin = box(layer.origin)
            let clip = box(layer.clip)
            context.saveGState()
            let radius = rounded ? max(decoration.radius - (layer.clip == .border ? 0 : w(e[0])), 0) : 0
            context.addPath(radius > 0 && layer.clip != .content ? UIBezierPath(roundedRect: clip, cornerRadius: radius).cgPath
                                                                 : CGPath(rect: clip, transform: nil))
            context.clip()
            if let color = layer.color {
                // 纯色层：尺寸默认铺满定位框
                var size = origin.size
                if case .value(let width, let height) = layer.size {
                    size = CGSize(width: width.resolve(origin.width), height: (height ?? .auto).resolve(origin.height))
                }
                let x = origin.minX + layer.x.resolve(origin.width, free: origin.width - size.width)
                let top = origin.maxY - layer.y.resolve(origin.height, free: origin.height - size.height)
                context.setFillColor(color.cgColor)
                context.fill(CGRect(x: x, y: top - size.height, width: size.width, height: size.height))
            } else if let path = layer.imagePath, let image = ReaderImageCache.image(at: path), let cg = image.cgImage {
                let natural = image.size
                var size = natural
                switch layer.size {
                case .cover:
                    let scale = max(origin.width / max(natural.width, 1), origin.height / max(natural.height, 1))
                    size = CGSize(width: natural.width * scale, height: natural.height * scale)
                case .contain:
                    let scale = min(origin.width / max(natural.width, 1), origin.height / max(natural.height, 1))
                    size = CGSize(width: natural.width * scale, height: natural.height * scale)
                case .value(let width, let height):
                    let wv: CGFloat? = { if case .auto = width { return nil }; return width.resolve(origin.width) }()
                    let hv: CGFloat? = { guard let height else { return nil }; if case .auto = height { return nil }; return height.resolve(origin.height) }()
                    switch (wv, hv) {
                    case let (a?, b?): size = CGSize(width: a, height: b)
                    case let (a?, nil): size = CGSize(width: a, height: a * natural.height / max(natural.width, 1))
                    case let (nil, b?): size = CGSize(width: b * natural.width / max(natural.height, 1), height: b)
                    default: break
                    }
                case .auto:
                    break
                }
                let x = origin.minX + layer.x.resolve(origin.width, free: origin.width - size.width)
                let top = origin.maxY - layer.y.resolve(origin.height, free: origin.height - size.height)
                context.draw(cg, in: CGRect(x: x, y: top - size.height, width: size.width, height: size.height))
            }
            context.restoreGState()
        }
    }

    private static func draw(_ decoration: BlockDecoration, in rect: CGRect, openTop: Bool, openBottom: Bool, context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        let rounded = decoration.radius > 0 && !openTop && !openBottom
        let outline = rounded ? UIBezierPath(roundedRect: rect, cornerRadius: decoration.radius).cgPath : CGPath(rect: rect, transform: nil)
        // 盒子阴影：用背景色（没有就用第一层纯色）填一遍带阴影的形状
        if let shadow = decoration.boxShadow,
           let fill = decoration.background ?? decoration.layers.first(where: { $0.color != nil })?.color {
            context.saveGState()
            context.setShadow(offset: CGSize(width: shadow.shadowOffset.width, height: -shadow.shadowOffset.height),
                              blur: shadow.shadowBlurRadius, color: (shadow.shadowColor as? UIColor)?.cgColor)
            context.setFillColor(fill.cgColor)
            context.addPath(outline)
            context.fillPath()
            context.restoreGState()
        }
        if let background = decoration.background {
            context.setFillColor(background.cgColor)
            if rounded {
                context.addPath(UIBezierPath(roundedRect: rect, cornerRadius: decoration.radius).cgPath)
                context.fillPath()
            } else {
                context.fill(rect)
            }
        }
        if let path = decoration.backgroundImage, let image = ReaderImageCache.image(at: path)?.cgImage {
            context.saveGState()
            context.addPath(rounded ? UIBezierPath(roundedRect: rect, cornerRadius: decoration.radius).cgPath
                                    : CGPath(rect: rect, transform: nil))
            context.clip()
            let size = CGSize(width: image.width, height: image.height)
            var target = rect
            switch decoration.imageFit {
            case 1:
                break
            case 3:
                let scale = min(rect.width / max(size.width, 1), rect.height / max(size.height, 1))
                target = CGRect(x: rect.midX - size.width * scale / 2, y: rect.midY - size.height * scale / 2,
                                width: size.width * scale, height: size.height * scale)
            default:
                let scale = max(rect.width / max(size.width, 1), rect.height / max(size.height, 1))
                target = CGRect(x: rect.midX - size.width * scale / 2, y: rect.midY - size.height * scale / 2,
                                width: size.width * scale, height: size.height * scale)
            }
            context.draw(image, in: target)
            context.restoreGState()
        }
        if !decoration.layers.isEmpty {
            drawLayers(decoration, in: rect, rounded: rounded, context: context)
        }
        // 四边一样的边框 + 圆角：画成圆角框
        let first = decoration.edges[0]
        if rounded, first.isVisible, first.style == "solid" || first.style == "dashed" || first.style == "dotted",
           decoration.edges.allSatisfy({ $0.isVisible && abs($0.width - first.width) < 0.01 && $0.style == first.style }) {
            context.setStrokeColor((first.color ?? UIColor.gray).cgColor)
            context.setLineWidth(first.width)
            if first.style == "dashed" { context.setLineDash(phase: 0, lengths: [first.width * 3, first.width * 2]) }
            if first.style == "dotted" { context.setLineDash(phase: 0, lengths: [first.width, first.width * 1.5]) }
            let inset = rect.insetBy(dx: first.width / 2, dy: first.width / 2)
            context.addPath(UIBezierPath(roundedRect: inset, cornerRadius: max(decoration.radius - first.width / 2, 0)).cgPath)
            context.strokePath()
            return
        }
        // 上、右、下、左；CoreText 坐标里「上」是 maxY
        let sides: [(BorderEdge, CGPoint, CGPoint, Bool)] = [
            (decoration.edges[0], CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY), !openTop),
            (decoration.edges[1], CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.minY), true),
            (decoration.edges[2], CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), !openBottom),
            (decoration.edges[3], CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.minY), true),
        ]
        for (index, side) in sides.enumerated() {
            let (edge, start, end, enabled) = side
            guard enabled, edge.isVisible else { continue }
            let color = edge.color ?? UIColor.gray
            context.setStrokeColor(color.cgColor)
            // 边线画在盒子内侧
            let inset = edge.width / 2
            let dx: CGFloat = index == 1 ? -inset : (index == 3 ? inset : 0)
            let dy: CGFloat = index == 0 ? -inset : (index == 2 ? inset : 0)
            if edge.style == "double" && edge.width >= 3 {
                let thin = max(edge.width / 3, 1)
                context.setLineDash(phase: 0, lengths: [])
                context.setLineWidth(thin)
                let outer = thin / 2
                let innerOffset = edge.width - thin / 2
                let nx: CGFloat = index == 1 ? -1 : (index == 3 ? 1 : 0)
                let ny: CGFloat = index == 0 ? -1 : (index == 2 ? 1 : 0)
                for offset in [outer, innerOffset] {
                    context.move(to: CGPoint(x: start.x + nx * offset, y: start.y + ny * offset))
                    context.addLine(to: CGPoint(x: end.x + nx * offset, y: end.y + ny * offset))
                }
                context.strokePath()
                continue
            }
            context.setLineWidth(edge.width)
            switch edge.style {
            case "dotted":
                context.setLineCap(.round)
                context.setLineDash(phase: 0, lengths: [0.01, max(edge.width * 2.5, 2.5)])
            case "dashed":
                context.setLineCap(.butt)
                context.setLineDash(phase: 0, lengths: [max(edge.width * 3, 4), max(edge.width * 2, 3)])
            default:
                context.setLineCap(.butt)
                context.setLineDash(phase: 0, lengths: [])
            }
            context.move(to: CGPoint(x: start.x + dx, y: start.y + dy))
            context.addLine(to: CGPoint(x: end.x + dx, y: end.y + dy))
            context.strokePath()
        }
    }
}


// MARK: - 竖排

/// 竖排排版：CoreText 竖排帧（列从右往左），汉字与标点用竖排字形，英文数字随列侧躺。
/// 坐标约定（CoreText，y 向上）：一列的基线在 origin.x，列宽向右为 ascent、向左为 descent；
/// 列从 origin.y 开始向下排，行内偏移 CTLineGetOffsetForStringIndex 沿列向下增长。
enum VerticalText {
    static let frameAttributes: CFDictionary = [
        kCTFrameProgressionAttributeName as String: NSNumber(value: CTFrameProgression.rightToLeft.rawValue)
    ] as CFDictionary

    private static let verticalFormsKey = NSAttributedString.Key(kCTVerticalFormsAttributeName as String)
    private static let delegateKey = NSAttributedString.Key(kCTRunDelegateAttributeName as String)

    /// 给整章加竖排字形；段首缩进的全角空格换成等宽的占位（字符不变，偏移不变），避免列首空白被吞掉
    static func prepare(_ text: NSMutableAttributedString, bodyStart: Int, indent: Int, advance: CGFloat) {
        let full = NSRange(location: 0, length: text.length)
        guard full.length > 0 else { return }
        text.addAttribute(verticalFormsKey, value: true, range: full)
        // 插图、分割线、空行占位不用竖排字形
        text.enumerateAttribute(delegateKey, in: full) { value, range, _ in
            if value != nil { text.removeAttribute(verticalFormsKey, range: range) }
        }
        guard indent > 0, advance > 0 else { return }
        let string = text.string as NSString
        var location = bodyStart
        while location < string.length {
            let paragraph = string.paragraphRange(for: NSRange(location: location, length: 0))
            var index = paragraph.location
            let end = min(paragraph.location + indent, NSMaxRange(paragraph))
            while index < end, string.character(at: index) == 0x3000 {
                if text.attribute(delegateKey, at: index, effectiveRange: nil) == nil, let delegate = SpacerRun.delegate(advance: advance) {
                    let one = NSRange(location: index, length: 1)
                    text.removeAttribute(verticalFormsKey, range: one)
                    text.addAttribute(delegateKey, value: delegate, range: one)
                    // 占位里的全角空格不画出来：竖排时 CoreText 会把它画成一排竖线（段首的黑色竖条）
                    text.addAttribute(.foregroundColor, value: UIColor.clear, range: one)
                    text.addAttribute(NSAttributedString.Key(kCTForegroundColorAttributeName as String),
                                      value: UIColor.clear.cgColor, range: one)
                    text.removeAttribute(.underlineStyle, range: one)
                }
                index += 1
            }
            let next = NSMaxRange(paragraph)
            if next <= location { break }
            location = next
        }
    }

    /// 一列里某段文字的矩形（CoreText 坐标）
    static func rect(of range: NSRange, line: CTLine, origin: CGPoint) -> CGRect? {
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        _ = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        let start = CTLineGetOffsetForStringIndex(line, range.location, nil)
        let end = CTLineGetOffsetForStringIndex(line, NSMaxRange(range), nil)
        guard end > start else { return nil }
        return CGRect(x: origin.x - descent - 1, y: origin.y - end, width: ascent + descent + 2, height: end - start)
    }

    /// 视图坐标里一点落在哪个字上
    static func stringIndex(at point: CGPoint, lines: [CTLine], origins: [CGPoint], height: CGFloat) -> Int? {
        let x = point.x
        let y = height - point.y
        var best: (index: Int, distance: CGFloat)?
        for (index, line) in lines.enumerated() {
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            let right = origins[index].x + ascent
            let left = origins[index].x - descent
            let distance: CGFloat = x > right ? x - right : (x < left ? left - x : 0)
            if best == nil || distance < best!.distance { best = (index, distance) }
        }
        guard let best, best.distance < 40 else { return nil }
        let line = lines[best.index]
        let lineRange = CTLineGetStringRange(line)
        let along = max(0, origins[best.index].y - y)
        var index = CTLineGetStringIndexForPosition(line, CGPoint(x: along, y: 0))
        if index == kCFNotFound { return nil }
        index = min(max(index, lineRange.location), max(lineRange.location + lineRange.length - 1, lineRange.location))
        return index
    }
}

/// 竖排段首缩进的占位：沿列方向占一个字宽，列宽方向居中且不撑宽
final class SpacerRunMetrics {
    let advance: CGFloat
    init(advance: CGFloat) { self.advance = advance }
}

enum SpacerRun {
    static func delegate(advance: CGFloat) -> CTRunDelegate? {
        var callbacks = CTRunDelegateCallbacks(
            version: CFIndex(kCTRunDelegateVersion1),
            dealloc: { ref in Unmanaged<SpacerRunMetrics>.fromOpaque(ref).release() },
            getAscent: { ref in Unmanaged<SpacerRunMetrics>.fromOpaque(ref).takeUnretainedValue().advance * 0.4 },
            getDescent: { ref in Unmanaged<SpacerRunMetrics>.fromOpaque(ref).takeUnretainedValue().advance * 0.4 },
            getWidth: { ref in Unmanaged<SpacerRunMetrics>.fromOpaque(ref).takeUnretainedValue().advance })
        let metrics = Unmanaged.passRetained(SpacerRunMetrics(advance: advance)).toOpaque()
        return CTRunDelegateCreate(&callbacks, metrics)
    }
}
