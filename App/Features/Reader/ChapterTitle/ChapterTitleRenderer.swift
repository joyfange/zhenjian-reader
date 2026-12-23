import UIKit
import CoreText
import CoreImage
import CryptoKit

extension NSAttributedString.Key {
    /// 标题卡片、头图、首字下沉的占位：点按时不当作插图打开
    static let readerTitleCard = NSAttributedString.Key("ZJReaderTitleCard")
    /// 章首头图「顶到屏幕顶边」：值是页眉处理方式（0 隐藏页眉 · 1 页眉压在图上）
    static let readerTitleHeaderTop = NSAttributedString.Key("ZJReaderTitleHeaderTop")
}

// MARK: - 图片资源

/// 标题用的图片：内置图（builtin:名字，打包在 App 里）和导入的图（Documents/TitleAssets）
enum TitleAssets {
    static let builtIns: [(id: String, name: String)] = [
        ("builtin:head_owl", "书堆猫头鹰"),
        ("builtin:head_fox", "提灯小狐"),
    ]

    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 24
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()

    static var directory: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TitleAssets", isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    static func displayName(_ source: String) -> String {
        builtIns.first { $0.id == source }?.name ?? "我的图片"
    }

    static func image(_ source: String) -> UIImage? {
        guard !source.isEmpty else { return nil }
        if let cached = cache.object(forKey: source as NSString) { return cached }
        var image: UIImage?
        if source.hasPrefix("builtin:") {
            let name = String(source.dropFirst("builtin:".count))
            if let url = Bundle.main.url(forResource: name, withExtension: "jpg") ?? Bundle.main.url(forResource: name, withExtension: "png") {
                image = UIImage(contentsOfFile: url.path)
            }
        } else {
            image = UIImage(contentsOfFile: directory.appendingPathComponent(source).path)
        }
        if let image { cache.setObject(image, forKey: source as NSString, cost: ReaderImageCache.cost(of: image)) }
        return image
    }

    /// 导入的图片（新的在前）
    static func userAssets() -> [String] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return urls.filter { ["png", "jpg", "jpeg", "webp", "heic"].contains($0.pathExtension.lowercased()) }
            .sorted {
                let a = (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                return a > b
            }
            .map(\.lastPathComponent)
    }

    /// 保存导入的图片（长边不超过 2000），有透明通道存 PNG，否则 JPEG；返回文件名
    static func save(_ data: Data) -> String? {
        guard let image = UIImage(data: data), let cg = image.cgImage else { return nil }
        let maxSide: CGFloat = 2000
        let pixel = CGSize(width: CGFloat(cg.width), height: CGFloat(cg.height))
        let factor = min(1, maxSide / max(pixel.width, pixel.height, 1))
        let size = CGSize(width: floor(pixel.width * factor), height: floor(pixel.height * factor))
        let alpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(cg.alphaInfo)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = !alpha
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        let name = "title-\(UUID().uuidString.prefix(8).lowercased())" + (alpha ? ".png" : ".jpg")
        guard let bytes = alpha ? resized.pngData() : resized.jpegData(compressionQuality: 0.9) else { return nil }
        do {
            try bytes.write(to: directory.appendingPathComponent(name), options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    static func delete(_ name: String) {
        guard !name.hasPrefix("builtin:") else { return }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        cache.removeObject(forKey: name as NSString)
    }

    static func data(_ source: String) -> Data? {
        guard !source.hasPrefix("builtin:") else { return nil }
        return try? Data(contentsOf: directory.appendingPathComponent(source))
    }
}

// MARK: - 排好的标题图片缓存（阅读页按文件路径画图）

enum TitleRenderCache {
    private static let lock = NSLock()
    private static var written = Set<String>()
    private static var prepared = false

    static var directory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TitleRender", isDirectory: true)
    }

    static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// 按内容键缓存一张图：同样的样式、标题、尺寸只画一次
    /// persist = false：只要图片（样式库缩略图），不写文件、不进阅读页缓存，省掉 PNG 编码和写盘
    static func path(key: String, persist: Bool = true, make: () -> UIImage?) -> (path: String, image: UIImage)? {
        if !persist {
            guard let image = make() else { return nil }
            return (path: "", image: image)
        }
        let url = directory.appendingPathComponent(digest(key) + ".png")
        lock.lock()
        if !prepared {
            // 每次启动清掉上次的缓存，避免越积越多
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            prepared = true
        }
        let done = written.contains(url.path)
        lock.unlock()
        if done, let image = ReaderImageCache.image(at: url.path) { return (url.path, image) }
        guard let image = make() else { return nil }
        if let data = image.pngData() { try? data.write(to: url, options: .atomic) }
        ReaderImageCache.store(image, at: url.path)
        lock.lock()
        written.insert(url.path)
        lock.unlock()
        return (url.path, image)
    }
}

// MARK: - 图片绘制（填充、完整、拉伸、平铺、九宫格、透明度、模糊、亮度、着色、夜间压暗）

enum TitleImagePainter {
    private static let context = CIContext(options: nil)
    /// 模糊结果缓存：拖「模糊」滑块时每个半径一张大图，不限数量会越积越多
    private static let blurCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 8
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()

    static func blurred(_ image: UIImage, radius: Double, key: String) -> UIImage {
        guard radius > 0.1, let cg = image.cgImage else { return image }
        let cacheKey = "\(key)|\(radius)" as NSString
        if let cached = blurCache.object(forKey: cacheKey) { return cached }
        let input = CIImage(cgImage: cg)
        let output = input.clampedToExtent().applyingGaussianBlur(sigma: radius * Double(image.scale)).cropped(to: input.extent)
        guard let result = context.createCGImage(output, from: input.extent) else { return image }
        let blurred = UIImage(cgImage: result, scale: image.scale, orientation: image.imageOrientation)
        blurCache.setObject(blurred, forKey: cacheKey, cost: ReaderImageCache.cost(of: blurred))
        return blurred
    }

    /// 在 UIKit 坐标的当前上下文里，把图片按设置画进 rect（调用方负责裁剪形状）
    static func draw(_ source: UIImage, key: String, spec: TitleImage, in rect: CGRect, theme: TitleThemeColors) {
        guard let ctx = UIGraphicsGetCurrentContext(), rect.width > 0.5, rect.height > 0.5 else { return }
        let image = blurred(source, radius: spec.blur, key: key)
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.setAlpha(CGFloat(min(max(spec.opacity, 0), 1)))
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        // 自动取景：在原图（没模糊的）上找人脸 / 主体，同一张图只找一次
        let subject = spec.fit == .fill && spec.framing == .auto ? TitleSubjectFinder.subject(for: source, key: key) : nil
        drawFitted(image, spec: spec, in: rect, context: ctx, subject: subject)
        ctx.setBlendMode(.sourceAtop)
        if spec.brightness < 0.999 {
            ctx.setFillColor(UIColor.black.withAlphaComponent(CGFloat(min(1 - spec.brightness, 0.9))).cgColor)
            ctx.fill(rect)
        } else if spec.brightness > 1.001 {
            ctx.setFillColor(UIColor.white.withAlphaComponent(CGFloat(min(spec.brightness - 1, 0.9))).cgColor)
            ctx.fill(rect)
        }
        if spec.tintStrength > 0.001 {
            let tint = spec.tint.resolve(theme, role: .fill, autoDark: false)
            ctx.setFillColor(tint.withAlphaComponent(CGFloat(min(spec.tintStrength, 1))).cgColor)
            ctx.fill(rect)
        }
        if theme.isDark, spec.nightDim > 0.001 {
            ctx.setFillColor(UIColor.black.withAlphaComponent(CGFloat(min(spec.nightDim, 0.9))).cgColor)
            ctx.fill(rect)
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    private static func drawFitted(_ image: UIImage, spec: TitleImage, in rect: CGRect, context: CGContext, subject: TitleSubject?) {
        let natural = image.size
        guard natural.width > 0, natural.height > 0 else { return }
        func anchoredY(_ height: CGFloat) -> CGFloat {
            switch spec.anchor {
            case .top: return rect.minY
            case .center: return rect.midY - height / 2
            case .bottom: return rect.maxY - height
            }
        }
        switch spec.fit {
        case .fill:
            // 取景：按对齐 / 自动对准人脸 / 手动焦点，可再放大
            image.draw(in: TitleCropMath.fillRect(natural: natural, in: rect, spec: spec, subject: subject))
        case .fit:
            let scale = min(rect.width / natural.width, rect.height / natural.height)
            let size = CGSize(width: natural.width * scale, height: natural.height * scale)
            image.draw(in: CGRect(x: rect.midX - size.width / 2, y: anchoredY(size.height), width: size.width, height: size.height))
        case .stretch:
            image.draw(in: rect)
        case .original:
            let size = CGSize(width: natural.width * CGFloat(spec.scale), height: natural.height * CGFloat(spec.scale))
            image.draw(in: CGRect(x: rect.midX - size.width / 2, y: anchoredY(size.height), width: size.width, height: size.height))
        case .tile:
            guard let cg = image.cgImage else { return }
            let tile = UIImage(cgImage: cg, scale: image.scale / CGFloat(max(spec.scale, 0.05)), orientation: image.imageOrientation)
            context.saveGState()
            context.setPatternPhase(CGSize(width: rect.minX, height: rect.minY))
            UIColor(patternImage: tile).setFill()
            context.fill(rect)
            context.restoreGState()
        case .nineSlice, .nineSliceTile:
            guard let cg = image.cgImage else { return }
            var scale = CGFloat(max(spec.scale, 0.05))
            var base = UIImage(cgImage: cg, scale: image.scale / scale, orientation: .up)
            func insets(_ size: CGSize) -> UIEdgeInsets {
                let top = size.height * CGFloat(min(max(spec.sliceTop, 0), 0.49))
                let bottom = size.height * CGFloat(min(max(spec.sliceBottom, 0), 0.49))
                let left = size.width * CGFloat(min(max(spec.sliceLeft, 0), 0.49))
                let right = size.width * CGFloat(min(max(spec.sliceRight, 0), 0.49))
                return UIEdgeInsets(top: top, left: left, bottom: bottom, right: right)
            }
            var caps = insets(base.size)
            // 边角放不下时整体缩小
            let shrink = min(1, rect.width / max(caps.left + caps.right + 1, 1), rect.height / max(caps.top + caps.bottom + 1, 1))
            if shrink < 1 {
                scale *= shrink
                base = UIImage(cgImage: cg, scale: image.scale / scale, orientation: .up)
                caps = insets(base.size)
            }
            base.resizableImage(withCapInsets: caps, resizingMode: spec.fit == .nineSlice ? .stretch : .tile).draw(in: rect)
        }
    }
}

// MARK: - 排版环境

struct TitleEnvironment {
    var bodySize: Double
    var bodyFont: (CGFloat, UIFont.Weight) -> UIFont
    var theme: TitleThemeColors
    /// 正文宽度
    var width: CGFloat
    /// 正文区高度（独占一页用）
    var pageHeight: CGFloat
    /// 屏幕宽度（头图出血用）
    var pageWidth: CGFloat
    /// 正文区离屏幕顶边的距离（出血头图往上铺的高度）
    var topInset: CGFloat
    var conversion: ChineseConversion
    var chapterIndex: Int

    init(layout: LayoutStyle, width: CGFloat, geometry: PageGeometry?, chapterIndex: Int) {
        bodySize = layout.fontSize
        bodyFont = { size, weight in layout.font(size: Double(size), weight: weight) }
        theme = TitleThemeColors(palette: layout.palette)
        let frame = geometry?.textFrame
        self.width = max(width > 0 ? width : (frame?.width ?? 320), 60)
        pageHeight = max(frame?.height ?? 600, 120)
        pageWidth = geometry?.size.width ?? (self.width + 48)
        topInset = frame?.minY ?? 40
        conversion = layout.conversion
        self.chapterIndex = chapterIndex
    }

    /// 缓存键里和排版有关的部分
    var signature: String {
        let font = bodyFont(CGFloat(bodySize), .regular).fontName
        return "\(bodySize)|\(font)|\(width)|\(pageHeight)|\(pageWidth)|\(topInset)|\(RGBAColor(theme.text).hexString)|\(RGBAColor(theme.background).hexString)|\(theme.isDark)"
    }
}

// MARK: - 标题绘制

/// 一章标题画出来的结果：卡片图（文字和装饰）+ 可选的头图
struct TitleRenderResult {
    var card: UIImage
    var cardPath: String
    /// 卡片图的尺寸（比标题区多出上下留边，画在标题区中间）
    var cardSize: CGSize
    /// 标题区在正文里占的高度
    var lineHeight: CGFloat
    /// 标题与正文之间的距离（单独一行空白）
    var bottomSpacing: CGFloat
    var header: (image: UIImage, path: String, size: CGSize, lineHeight: CGFloat, bleed: Bool)?
    var spacer: CGFloat
    /// 头图顶到屏幕顶边
    var headerTop = false
}

enum ChapterTitleRenderer {
    private struct Block {
        var text: NSAttributedString
        var size: CGSize
        var style: TitleTextStyle
        /// 渐变填充的范围
        var gradients: [(NSRange, TitleFill)]
        /// 标记（胶囊、下划线…）画在哪段文字后面
        var marker: (TitleMarker, NSRange)?
    }

    private enum Item {
        case block(Block)
        case row(Block, Block)
        case columns([Block])
        case ornament
        case space(CGFloat)
    }

    static func renderScale() -> CGFloat { min(max(UIGraphicsImageRendererFormat.preferred().scale, 2), 3) }

    // MARK: 文字

    private static func attributes(_ style: TitleTextStyle, env: TitleEnvironment, align: NSTextAlignment,
                                   autoDark: Bool, lineBreak: NSLineBreakMode = .byWordWrapping) -> [NSAttributedString.Key: Any] {
        let size = style.pointSize(body: env.bodySize)
        let font = TitleFonts.font(style.font, size: size, weight: style.weight, body: env.bodyFont)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = align
        paragraph.lineBreakMode = lineBreak
        paragraph.lineHeightMultiple = CGFloat(min(max(style.lineHeight, 0.7), 3))
        // 段落缩进只在左对齐时生效（居中、右对齐时缩进会让文字看起来没对齐）
        if align == .left || align == .natural || align == .justified, style.indent > 0.01 {
            paragraph.firstLineHeadIndent = CGFloat(min(style.indent, 8)) * size
        }
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .paragraphStyle: paragraph,
            .kern: CGFloat(style.letterSpacing) * size,
        ]
        let fillColor: UIColor
        switch style.fill.kind {
        case .none: fillColor = .clear
        default: fillColor = style.fill.color.resolve(env.theme, role: .ink, autoDark: autoDark)
        }
        attrs[.foregroundColor] = fillColor
        if style.italic { attrs[.obliqueness] = 0.18 }
        if style.stroke.width > 0.01 {
            attrs[.strokeWidth] = -CGFloat(style.stroke.width) / size * 100
            attrs[.strokeColor] = style.stroke.color.resolve(env.theme, role: .ink, autoDark: autoDark)
        }
        if style.shadow.enabled {
            let shadow = NSShadow()
            shadow.shadowColor = style.shadow.color.resolve(env.theme, role: .ink, autoDark: false)
            shadow.shadowOffset = CGSize(width: style.shadow.x, height: style.shadow.y)
            shadow.shadowBlurRadius = CGFloat(style.shadow.blur)
            attrs[.shadow] = shadow
        }
        return attrs
    }

    private static func makeBlock(_ text: String, style: TitleTextStyle, env: TitleEnvironment, align: NSTextAlignment,
                                  maxWidth: CGFloat, autoDark: Bool, withMarker: Bool = true) -> Block {
        let string = style.uppercase ? text.uppercased() : text
        let attributed = NSAttributedString(string: string, attributes: attributes(style, env: env, align: align, autoDark: autoDark))
        let full = NSRange(location: 0, length: attributed.length)
        let gradients: [(NSRange, TitleFill)] = style.fill.kind == .linear || style.fill.kind == .radial ? [(full, style.fill)] : []
        return Block(text: attributed, size: measure(attributed, width: maxWidth), style: style, gradients: gradients,
                     marker: withMarker && style.marker.kind != .none ? (style.marker, full) : nil)
    }

    private static func measure(_ text: NSAttributedString, width: CGFloat) -> CGSize {
        guard text.length > 0 else { return .zero }
        let rect = text.boundingRect(with: CGSize(width: max(width, 10), height: 10_000),
                                     options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        return CGSize(width: min(naturalWidth(text) + firstIndent(text), max(width, 10)), height: ceil(rect.height))
    }

    /// 段落首行缩进（naturalWidth 不含它）
    static func firstIndent(_ text: NSAttributedString) -> CGFloat {
        guard text.length > 0, let paragraph = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle else { return 0 }
        return max(paragraph.firstLineHeadIndent, 0)
    }

    /// 不换行时最长一行的宽度
    static func naturalWidth(_ text: NSAttributedString) -> CGFloat {
        let string = text.string as NSString
        var widest: CGFloat = 0
        string.enumerateSubstrings(in: NSRange(location: 0, length: string.length), options: [.byLines, .substringNotRequired]) { _, range, _, _ in
            guard range.length > 0 else { return }
            let line = CTLineCreateWithAttributedString(text.attributedSubstring(from: range) as CFAttributedString)
            widest = max(widest, CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
        }
        return ceil(widest)
    }

    private static func json<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    // MARK: 入口

    /// 画一章标题。fullPage：卷首页等独占一页
    static func render(parts: TitleDisplayParts, style: ChapterTitleStyle, env: TitleEnvironment,
                       includeHeader: Bool, persist: Bool = true) -> TitleRenderResult? {
        let autoDark = style.autoDark
        let align = style.layout.align.nsAlignment
        let fullPage = style.layout.fullPage || (parts.kind == .volume && style.volume.fullPage)

        // 头图尺寸
        var headerSource: (UIImage, String)?
        if includeHeader, style.header.image.enabled, let source = style.header.image.source(for: env.chapterIndex),
           let image = TitleAssets.image(source) {
            headerSource = (image, source)
        }
        let bleed = headerSource != nil && style.header.bleed
        // 顶到屏幕顶边：头图从屏幕最上边画起（独占一页时标题要上下居中，不顶边）
        let bleedTop = bleed && style.header.bleedTop && !fullPage
        var headerSize = CGSize.zero
        if headerSource != nil {
            // 和编辑页「实际大小」提示同一套算法
            var spec = style.header
            spec.bleed = bleed
            headerSize = spec.metrics(pageWidth: env.pageWidth, textWidth: env.width, pageHeight: env.pageHeight,
                                      topInset: env.topInset, fullPage: fullPage).size
        }
        // 顶到屏幕顶边的头图要贴着正文区顶边，不留上方空白（只出血左右时照常留白）
        let spacer: CGFloat = bleedTop ? 0 : CGFloat(max(style.layout.topMargin, 0))

        // 卡片内容
        let canvasWidth = floor(env.width) - 1
        let sideInset = CGFloat(min(max(style.layout.sideInset, 0), Double(canvasWidth) * 0.3))
        let box = style.box
        // 卡片外边距（只在开启卡片时生效）
        let marginL = CGFloat(box.enabled ? min(max(box.marginLeft, 0), 120) : 0)
        let marginR = CGFloat(box.enabled ? min(max(box.marginRight, 0), 120) : 0)
        let marginT = CGFloat(box.enabled ? min(max(box.marginTop, 0), 200) : 0)
        let marginB = CGFloat(box.enabled ? min(max(box.marginBottom, 0), 200) : 0)
        let inner = max(canvasWidth - sideInset * 2 - marginL - marginR, 60)
        let borderH = CGFloat(box.enabled ? box.borderLeft + box.borderRight : 0)
        let borderV = CGFloat(box.enabled ? box.borderTop + box.borderBottom : 0)
        let padL = CGFloat(box.enabled ? box.paddingLeft : 0)
        let padR = CGFloat(box.enabled ? box.paddingRight : 0)
        let padT = CGFloat(box.enabled ? box.paddingTop : 0)
        let padB = CGFloat(box.enabled ? box.paddingBottom : 0)
        let boxMax: CGFloat = {
            guard box.enabled else { return inner }
            if box.width == .percent { return inner * CGFloat(min(max(box.widthPercent, 0.2), 1)) }
            return inner
        }()
        // 头像：取头图（或纹理图）里的主体
        var avatarImage: (UIImage, String)?
        if box.enabled, box.avatar {
            // 头像是卡片的一部分：即使本章不画头图（EPUB 章首已有插图而跳过），头像也照样取头图主体，和预览一致
            if let headerSource { avatarImage = headerSource }
            else if style.header.image.enabled, let source = style.header.image.source(for: env.chapterIndex),
                    let image = TitleAssets.image(source) {
                avatarImage = (image, source)
            } else if box.texture.enabled, let source = box.texture.source(for: env.chapterIndex), let image = TitleAssets.image(source) {
                avatarImage = (image, source)
            }
        }
        let avatarDiameter = CGFloat(env.bodySize) * 2.2
        let avatarSpace: CGFloat = avatarImage != nil ? avatarDiameter + 10 : 0
        let contentMax = max(boxMax - padL - padR - borderH - avatarSpace, 40)

        let items = buildItems(parts: parts, style: style, env: env, align: align, contentMax: contentMax, autoDark: autoDark)
        guard !items.isEmpty else { return nil }
        let gap = CGFloat(max(style.layout.gap, 0))
        let ornamentHeight = self.ornamentHeight(style.ornament)

        var contentWidth: CGFloat = 0
        var contentHeight: CGFloat = 0
        var textWidth: CGFloat = 0
        for (index, item) in items.enumerated() {
            let size = itemSize(item, gap: gap, ornamentHeight: ornamentHeight)
            if case .ornament = item {} else { textWidth = max(textWidth, size.width) }
            contentHeight += size.height
            if index > 0, needsGap(items[index - 1], item) { contentHeight += gap }
        }
        let hugging = (box.enabled && box.width == .fit) || (!box.enabled && style.layout.align != .center)
        let ornamentReference = hugging ? max(textWidth, 60) : contentMax
        let ornamentWidth = min(contentMax, ornamentReference * CGFloat(min(max(style.ornament.width, 0.05), 1)))
        let hasOrnament = items.contains { item in
            if case .ornament = item { return true }
            return false
        }
        contentWidth = max(textWidth, hasOrnament ? ornamentWidth : 0)
        contentWidth = min(max(contentWidth, 1), contentMax)

        // 盒子
        var boxWidth: CGFloat
        if box.enabled {
            switch box.width {
            case .full, .percent: boxWidth = boxMax
            case .fit: boxWidth = min(contentWidth + padL + padR + borderH + avatarSpace, boxMax)
            }
        } else {
            boxWidth = style.layout.align == .center ? inner : contentWidth
            if style.layout.arrangement == .vertical { boxWidth = contentWidth }
        }
        var boxHeight = contentHeight + padT + padB + borderV
        if avatarImage != nil { boxHeight = max(boxHeight, avatarDiameter + padT + padB + borderV) }
        // 卡片连同上下外边距占的高度
        let outerHeight = boxHeight + marginT + marginB

        // 标题区
        var headerLine: CGFloat = 0
        if headerSource != nil {
            switch style.header.placement {
            case .above: headerLine = headerSize.height + CGFloat(max(style.header.gap, 0))
            case .overlap: headerLine = max(headerSize.height - CGFloat(max(style.header.overlap, 0)), 6)
            case .behind: headerLine = max((headerSize.height - outerHeight) / 2, 6)
            }
        }
        // 标题区（排版占的高度）：内容、最小高度、独占一页；图片只画卡片附近，在标题区里上下居中
        let bottomSpacing = fullPage ? 0 : CGFloat(max(style.layout.bottomSpacing, 0))
        let room = max(env.pageHeight - spacer - headerLine - bottomSpacing - 2, 40)
        var areaHeight = max(outerHeight, CGFloat(max(style.layout.minHeight, 0)))
        // 头图压在标题下面时，标题区至少盖住头图剩下的部分，正文才不会压到图上；卡片贴着标题区顶边
        var pinTop = false
        if headerSource != nil, !fullPage {
            switch style.header.placement {
            case .above: break
            case .overlap:
                areaHeight = max(areaHeight, min(CGFloat(max(style.header.overlap, 0)), headerSize.height))
                pinTop = true
            case .behind:
                areaHeight = max(areaHeight, headerSize.height - headerLine)
                pinTop = true
            }
        }
        if fullPage { areaHeight = max(env.pageHeight - spacer - headerLine - 2, outerHeight) }
        areaHeight = min(areaHeight, room)
        // 阴影、角花、水印会超出盒子：图片上下各多留一些
        var margin: CGFloat = 16
        if style.watermark.enabled { margin = max(margin, CGFloat(env.bodySize * style.watermark.size) * 0.7) }
        let valign = fullPage ? TitleVAlign.center : (pinTop ? TitleVAlign.top : style.layout.verticalAlign)
        let spansArea = valign != .center && areaHeight > outerHeight + 0.5
        let imageHeight = (spansArea ? areaHeight : outerHeight) + margin * 2
        let boxY: CGFloat
        switch spansArea ? valign : .center {
        case .top: boxY = margin + marginT
        case .center: boxY = margin + marginT
        case .bottom: boxY = margin + max(areaHeight - outerHeight, 0) + marginT
        }
        let boxX: CGFloat
        switch style.layout.align {
        case .leading: boxX = sideInset + marginL
        case .center: boxX = (canvasWidth - boxWidth) / 2 + (marginL - marginR) / 2
        case .trailing: boxX = canvasWidth - sideInset - marginR - boxWidth
        }
        let boxRect = CGRect(x: boxX, y: boxY, width: boxWidth, height: boxHeight)
        let contentLeft = boxRect.minX + (box.enabled ? CGFloat(box.borderLeft) + padL + avatarSpace : 0)
        let contentRight = boxRect.maxX - (box.enabled ? CGFloat(box.borderRight) + padR : 0)
        let natural = contentHeight + padT + padB + borderV
        let contentRect = CGRect(x: contentLeft, y: boxRect.minY + (box.enabled ? CGFloat(box.borderTop) + padT : 0) + max((boxHeight - natural) / 2, 0),
                                 width: max(contentRight - contentLeft, 1), height: contentHeight)
        // 头像在左边上下居中
        let avatarRect = CGRect(x: boxRect.minX + CGFloat(box.borderLeft) + padL, y: boxRect.midY - avatarDiameter / 2,
                                width: avatarDiameter, height: avatarDiameter)

        let cardSize = CGSize(width: canvasWidth, height: max(ceil(imageHeight), 4))
        // card2：v0.60.4 起头像按人脸取景，旧缓存作废
        let cacheKey = "card2|" + json(style) + "|\(parts.plain)|\(parts.kind)|\(env.signature)|\(env.chapterIndex)|\(fullPage)|\(headerSource?.1 ?? "")|\(avatarImage?.1 ?? "")"
        guard let card = TitleRenderCache.path(key: cacheKey, persist: persist, make: {
            drawCard(size: cardSize, items: items, style: style, env: env, boxRect: boxRect, contentRect: contentRect,
                     avatar: avatarImage, avatarRect: avatarRect, parts: parts, gap: gap, ornamentHeight: ornamentHeight,
                     ornamentWidth: min(ornamentWidth, contentRect.width))
        }) else { return nil }

        var header: (image: UIImage, path: String, size: CGSize, lineHeight: CGFloat, bleed: Bool)?
        if let headerSource {
            let (source, name) = headerSource
            // 顶到屏幕顶边：画成「屏幕宽 × (正文区上方 + 头图高)」，页面按宽度铺满、底边对齐时不变形
            let extra = bleedTop ? max(env.topInset, 0) : 0
            let canvas = CGSize(width: headerSize.width, height: headerSize.height + extra)
            let headerKey = "header|\(name)|\(canvas)|\(bleed)|\(extra)|\(env.theme.isDark)|\(RGBAColor(env.theme.background).hexString)|\(RGBAColor(env.theme.accent).hexString)|\(RGBAColor(env.theme.text).hexString)|\(style.autoDark)|"
                + json(style.header)
            if let drawn = TitleRenderCache.path(key: headerKey, persist: persist, make: {
                drawHeader(source, key: name, spec: style.header, size: canvas, bleed: bleed, topExtra: extra, env: env,
                           autoDark: style.autoDark)
            }) {
                header = (drawn.image, drawn.path, headerSize, headerLine, bleed)
            }
        }
        return TitleRenderResult(card: card.image, cardPath: card.path, cardSize: cardSize, lineHeight: max(ceil(areaHeight), 4),
                                 bottomSpacing: bottomSpacing, header: header, spacer: spacer, headerTop: bleedTop && header != nil)
    }

    // MARK: 组装内容

    /// 长章名自动缩小：超过设定的行数时逐步缩小字号（最小到 70%）
    private static func fittedNameStyle(_ name: String, style: ChapterTitleStyle, env: TitleEnvironment, align: NSTextAlignment,
                                        maxWidth: CGFloat, autoDark: Bool) -> TitleTextStyle {
        var text = style.nameText
        let limit = style.layout.fitLines
        guard limit > 0, !name.isEmpty, style.layout.arrangement != .vertical else { return text }
        let width = max(maxWidth, 10)
        func lineCount(_ textStyle: TitleTextStyle) -> Int {
            let string = textStyle.uppercase ? name.uppercased() : name
            let attributed = NSAttributedString(string: string, attributes: attributes(textStyle, env: env, align: align, autoDark: autoDark))
            let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)
            let path = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: 10_000), transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
            return max((CTFrameGetLines(frame) as? [CTLine])?.count ?? 1, 1)
        }
        let base = text.size
        var scale = 1.0
        while lineCount(text) > limit, scale > 0.73 {
            scale -= 0.06
            text.size = base * scale
        }
        return text
    }

    private static func buildItems(parts: TitleDisplayParts, style: ChapterTitleStyle, env: TitleEnvironment, align: NSTextAlignment,
                                   contentMax: CGFloat, autoDark: Bool) -> [Item] {
        var items: [Item] = []
        let ornament = style.ornament.kind != .none
        let nameStyle = fittedNameStyle(parts.name, style: style, env: env, align: align, maxWidth: contentMax, autoDark: autoDark)
        if ornament, style.ornament.position == .above || style.ornament.position == .both { items.append(.ornament) }

        var number = parts.number
        var name = parts.name
        if let volume = parts.volume, style.volume.mode == .inline {
            if let current = number { number = volume + " " + current } else { name = volume + " " + name }
        } else if let volume = parts.volume, style.volume.mode == .above, style.layout.arrangement != .vertical {
            items.append(.block(makeBlock(volume, style: style.volume.text, env: env, align: align, maxWidth: contentMax, autoDark: autoDark)))
        }
        if name.isEmpty, number == nil { return items }

        let between = ornament && style.ornament.position == .between
        switch style.layout.arrangement {
        case .numberAbove, .nameAbove:
            var stack: [Item] = []
            if let number, !number.isEmpty {
                stack.append(.block(makeBlock(number, style: style.numberText, env: env, align: align, maxWidth: contentMax, autoDark: autoDark)))
            }
            if !name.isEmpty {
                stack.append(.block(makeBlock(name, style: nameStyle, env: env, align: align, maxWidth: contentMax, autoDark: autoDark)))
            }
            if style.layout.arrangement == .nameAbove { stack.reverse() }
            if between, stack.count == 2 { stack.insert(.ornament, at: 1) }
            items += stack
        case .nameOnly:
            let shown = name.isEmpty ? (number ?? "") : name
            items.append(.block(makeBlock(shown, style: nameStyle, env: env, align: align, maxWidth: contentMax, autoDark: autoDark)))
        case .inline:
            let numberAttrs = attributes(style.numberText, env: env, align: align, autoDark: autoDark)
            var nameAttrs = attributes(nameStyle, env: env, align: align, autoDark: autoDark)
            nameAttrs[.paragraphStyle] = numberAttrs[.paragraphStyle]
            let text = NSMutableAttributedString()
            var gradients: [(NSRange, TitleFill)] = []
            var marker: (TitleMarker, NSRange)?
            if let number, !number.isEmpty {
                let string = style.numberText.uppercase ? number.uppercased() : number
                let range = NSRange(location: 0, length: (string as NSString).length)
                text.append(NSAttributedString(string: string, attributes: numberAttrs))
                if style.numberText.fill.kind == .linear || style.numberText.fill.kind == .radial { gradients.append((range, style.numberText.fill)) }
                if style.numberText.marker.kind != .none { marker = (style.numberText.marker, range) }
                if !name.isEmpty { text.append(NSAttributedString(string: style.layout.separator, attributes: numberAttrs)) }
            }
            if !name.isEmpty {
                let string = nameStyle.uppercase ? name.uppercased() : name
                let range = NSRange(location: text.length, length: (string as NSString).length)
                text.append(NSAttributedString(string: string, attributes: nameAttrs))
                if nameStyle.fill.kind == .linear || nameStyle.fill.kind == .radial { gradients.append((range, nameStyle.fill)) }
                if marker == nil, nameStyle.marker.kind != .none { marker = (nameStyle.marker, range) }
            }
            // 段落样式取章名的行高
            if let paragraph = (nameAttrs[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle {
                paragraph.lineHeightMultiple = CGFloat(min(max(nameStyle.lineHeight, 0.7), 3))
                text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
            }
            items.append(.block(Block(text: text, size: measure(text, width: contentMax), style: nameStyle,
                                      gradients: gradients, marker: marker)))
        case .sideBySide:
            if let number, !number.isEmpty {
                let numberBlock = makeBlock(number, style: style.numberText, env: env, align: .center, maxWidth: contentMax * 0.45, autoDark: autoDark)
                let rest = max(contentMax - numberBlock.size.width - 14, 40)
                let nameBlock = makeBlock(name.isEmpty ? " " : name, style: nameStyle, env: env,
                                          align: style.layout.align == .trailing ? .right : .left, maxWidth: rest, autoDark: autoDark)
                items.append(.row(numberBlock, nameBlock))
            } else {
                items.append(.block(makeBlock(name, style: nameStyle, env: env, align: align, maxWidth: contentMax, autoDark: autoDark)))
            }
        case .vertical:
            // 竖排：每个字一行，章名一列、序号在它右边一列（从右往左读）
            func column(_ text: String, _ textStyle: TitleTextStyle) -> Block {
                let stacked = text.replacingOccurrences(of: " ", with: "").map { String($0) }.joined(separator: "\n")
                var vertical = textStyle
                vertical.lineHeight = max(textStyle.lineHeight * 0.92, 0.8)
                return makeBlock(stacked, style: vertical, env: env, align: .center, maxWidth: contentMax, autoDark: autoDark, withMarker: false)
            }
            var columns: [Block] = []
            if let volume = parts.volume, style.volume.mode == .above { columns.append(column(volume, style.volume.text)) }
            if let number, !number.isEmpty { columns.append(column(number, style.numberText)) }
            if !name.isEmpty { columns.append(column(name, nameStyle)) }
            items.append(.columns(columns))
        }
        if let subtitle = parts.subtitle, !subtitle.isEmpty, style.layout.arrangement != .vertical {
            items.append(.block(makeBlock(subtitle, style: style.subtitleText, env: env, align: align, maxWidth: contentMax, autoDark: autoDark)))
        }
        if ornament, style.ornament.position == .below || style.ornament.position == .both { items.append(.ornament) }
        return items
    }

    private static func needsGap(_ a: Item, _ b: Item) -> Bool {
        if case .ornament = a { return false }
        if case .ornament = b { return false }
        return true
    }

    private static func ornamentHeight(_ ornament: TitleOrnament) -> CGFloat {
        let t = CGFloat(max(ornament.thickness, 0.3))
        let s = CGFloat(max(ornament.size, 4))
        let body: CGFloat
        switch ornament.kind {
        case .none: body = 0
        case .line, .dashed: body = max(t, 1)
        case .dotted: body = max(t * 1.6, 2)
        case .doubleLine: body = t * 2 + 3
        case .wave: body = s * 0.4 + t
        case .diamond: body = s * 0.7
        case .dots: body = max(t * 2.6, 4)
        case .stars, .floral, .custom: body = s * 1.25
        }
        return body + CGFloat(max(ornament.spacing, 0)) * 2
    }

    private static func itemSize(_ item: Item, gap: CGFloat, ornamentHeight: CGFloat) -> CGSize {
        switch item {
        case .block(let block): return block.size
        case .row(let a, let b): return CGSize(width: a.size.width + 14 + b.size.width, height: max(a.size.height, b.size.height))
        case .columns(let columns):
            let width = columns.reduce(CGFloat(0)) { $0 + $1.size.width } + CGFloat(max(columns.count - 1, 0)) * max(gap, 8)
            return CGSize(width: width, height: columns.map(\.size.height).max() ?? 0)
        case .ornament: return CGSize(width: 0, height: ornamentHeight)
        case .space(let height): return CGSize(width: 0, height: height)
        }
    }

    // MARK: 画卡片

    private static func drawCard(size: CGSize, items: [Item], style: ChapterTitleStyle, env: TitleEnvironment,
                                 boxRect: CGRect, contentRect: CGRect, avatar: (UIImage, String)?, avatarRect: CGRect,
                                 parts: TitleDisplayParts, gap: CGFloat, ornamentHeight: CGFloat, ornamentWidth: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = renderScale()
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let ctx = renderer.cgContext
            let theme = env.theme
            let autoDark = style.autoDark
            if style.box.enabled { drawBox(style.box, rect: boxRect, env: env, autoDark: autoDark, chapterIndex: env.chapterIndex) }
            if style.watermark.enabled {
                drawWatermark(style.watermark, parts: parts, env: env, area: style.box.enabled ? boxRect : contentRect.insetBy(dx: -8, dy: -8),
                              clip: style.box.enabled ? boxPath(style.box, rect: boxRect) : nil, autoDark: autoDark)
            }
            if let avatar {
                let (image, key) = avatar
                ctx.saveGState()
                let circle = UIBezierPath(ovalIn: avatarRect)
                circle.addClip()
                // 照片里有人脸时以脸为中心取正方形；否则主体一般在画面中间略偏上：取中间的正方形
                let natural = image.size
                var side = min(natural.width, natural.height) * 0.62
                var crop = CGRect(x: natural.width / 2 - side / 2, y: natural.height * 0.42 - side / 2, width: side, height: side)
                let found = TitleSubjectFinder.subject(for: image, key: key)
                if found.kind == .faces {
                    let face = CGRect(x: found.bounds.minX * natural.width, y: found.bounds.minY * natural.height,
                                      width: found.bounds.width * natural.width, height: found.bounds.height * natural.height)
                    side = min(max(face.width, face.height) * 1.15, min(natural.width, natural.height))
                    let x = min(max(face.midX - side / 2, 0), natural.width - side)
                    let y = min(max(face.midY - side / 2, 0), natural.height - side)
                    crop = CGRect(x: x, y: y, width: side, height: side)
                }
                let scale = avatarRect.width / side
                image.draw(in: CGRect(x: avatarRect.minX - crop.minX * scale, y: avatarRect.minY - crop.minY * scale,
                                      width: image.size.width * scale, height: image.size.height * scale))
                ctx.restoreGState()
                let ring = style.nameText.fill.color.resolve(theme, role: .ink, autoDark: autoDark)
                ring.withAlphaComponent(0.9).setStroke()
                let border = UIBezierPath(ovalIn: avatarRect.insetBy(dx: 0.75, dy: 0.75))
                border.lineWidth = 1.5
                border.stroke()
            }

            var y = contentRect.minY
            for (index, item) in items.enumerated() {
                if index > 0, needsGap(items[index - 1], item) { y += gap }
                switch item {
                case .block(let block):
                    let rect = CGRect(x: contentRect.minX, y: y, width: contentRect.width, height: block.size.height)
                    drawBlock(block, in: rect, canvas: size, env: env, autoDark: autoDark)
                    y += block.size.height
                case .row(let number, let name):
                    let height = max(number.size.height, name.size.height)
                    let total = number.size.width + 14 + name.size.width
                    var x: CGFloat
                    switch style.layout.align {
                    case .leading: x = contentRect.minX
                    case .center: x = contentRect.midX - total / 2
                    case .trailing: x = contentRect.maxX - total
                    }
                    x = max(x, contentRect.minX)
                    drawBlock(number, in: CGRect(x: x, y: y + (height - number.size.height) / 2, width: number.size.width, height: number.size.height),
                              canvas: size, env: env, autoDark: autoDark)
                    // 竖线分隔
                    let lineX = x + number.size.width + 7
                    style.numberText.fill.color.resolve(theme, role: .ink, autoDark: autoDark).withAlphaComponent(0.35).setFill()
                    UIRectFill(CGRect(x: lineX - 0.5, y: y + height * 0.12, width: 1, height: height * 0.76))
                    drawBlock(name, in: CGRect(x: lineX + 7, y: y + (height - name.size.height) / 2, width: name.size.width, height: name.size.height),
                              canvas: size, env: env, autoDark: autoDark)
                    y += height
                case .columns(let columns):
                    let height = columns.map(\.size.height).max() ?? 0
                    let spacing = max(gap, 8)
                    let total = columns.reduce(CGFloat(0)) { $0 + $1.size.width } + CGFloat(max(columns.count - 1, 0)) * spacing
                    var right: CGFloat
                    switch style.layout.align {
                    case .leading: right = contentRect.minX + total
                    case .center: right = contentRect.midX + total / 2
                    case .trailing: right = contentRect.maxX
                    }
                    // 从右往左：卷、序号、章名
                    for column in columns {
                        let rect = CGRect(x: right - column.size.width, y: y, width: column.size.width, height: column.size.height)
                        drawBlock(column, in: rect, canvas: size, env: env, autoDark: autoDark)
                        right -= column.size.width + spacing
                    }
                    y += height
                case .ornament:
                    let rect = CGRect(x: contentRect.minX, y: y, width: contentRect.width, height: ornamentHeight)
                    drawOrnament(style.ornament, in: rect, length: ornamentWidth, align: style.layout.align, env: env, autoDark: autoDark)
                    y += ornamentHeight
                case .space(let height):
                    y += height
                }
            }
            if style.corners.kind != .none {
                let area = style.box.enabled ? boxRect : contentRect.insetBy(dx: -10, dy: -10)
                drawCorners(style.corners, rect: area, env: env, autoDark: autoDark)
            }
        }
    }

    private static func boxPath(_ box: TitleBox, rect: CGRect) -> UIBezierPath {
        let radius = min(CGFloat(max(box.radius, 0)), min(rect.width, rect.height) / 2)
        return radius > 0.1 ? UIBezierPath(roundedRect: rect, cornerRadius: radius) : UIBezierPath(rect: rect)
    }

    private static func drawBox(_ box: TitleBox, rect: CGRect, env: TitleEnvironment, autoDark: Bool, chapterIndex: Int) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let theme = env.theme
        let shape = boxPath(box, rect: rect)
        let borderColor = box.borderColor.resolve(theme, role: .ink, autoDark: autoDark)
        let widths = [box.borderTop, box.borderRight, box.borderBottom, box.borderLeft].map { CGFloat(max($0, 0)) }

        // 阴影
        if box.shadow.enabled {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: box.shadow.x, height: box.shadow.y), blur: CGFloat(max(box.shadow.blur, 0)),
                          color: box.shadow.color.resolve(theme, role: .ink, autoDark: false).cgColor)
            if box.fill.kind != .none {
                let caster = box.fill.kind == .solid ? box.fill.color.resolve(theme, role: .fill, autoDark: autoDark) : theme.background
                caster.withAlphaComponent(1).setFill()
                shape.fill()
            } else if widths.contains(where: { $0 > 0 }) {
                borderColor.setStroke()
                shape.lineWidth = widths.max() ?? 1
                shape.stroke()
            }
            ctx.restoreGState()
        }
        // 底色 / 渐变
        if box.fill.kind != .none {
            ctx.saveGState()
            shape.addClip()
            ChapterTitleRenderer.fill(box.fill, in: rect, env: env, role: .fill, autoDark: autoDark)
            ctx.restoreGState()
        }
        // 纹理图
        if box.texture.enabled, let source = box.texture.source(for: chapterIndex), let image = TitleAssets.image(source) {
            ctx.saveGState()
            shape.addClip()
            TitleImagePainter.draw(image, key: source, spec: box.texture, in: rect, theme: theme)
            ctx.restoreGState()
        }
        // 边框
        guard widths.contains(where: { $0 > 0 }) else { return }
        func dash(_ path: UIBezierPath, width: CGFloat) {
            switch box.borderStyle {
            case .dashed: path.setLineDash([width * 4, width * 2.5], count: 2, phase: 0)
            case .dotted:
                path.lineCapStyle = .round
                path.setLineDash([0.01, width * 2.6], count: 2, phase: 0)
            default: break
            }
        }
        let uniform = widths.allSatisfy { abs($0 - widths[0]) < 0.01 }
        borderColor.setStroke()
        borderColor.setFill()
        if uniform {
            let w = widths[0]
            let radius = min(CGFloat(max(box.radius, 0)), min(rect.width, rect.height) / 2)
            if box.borderStyle == .double, w >= 1.5 {
                let thin = max(w / 3, 0.5)
                for inset in [thin / 2, w - thin / 2] {
                    let path = UIBezierPath(roundedRect: rect.insetBy(dx: inset, dy: inset), cornerRadius: max(radius - inset, 0))
                    path.lineWidth = thin
                    path.stroke()
                }
            } else {
                let path = UIBezierPath(roundedRect: rect.insetBy(dx: w / 2, dy: w / 2), cornerRadius: max(radius - w / 2, 0))
                path.lineWidth = w
                dash(path, width: w)
                path.stroke()
            }
            return
        }
        // 各边不同：实线画成贴边色条（按圆角裁剪），虚线 / 点线画成线
        ctx.saveGState()
        shape.addClip()
        let sides: [(CGFloat, CGPoint, CGPoint, CGRect)] = [
            (widths[0], CGPoint(x: rect.minX, y: rect.minY + widths[0] / 2), CGPoint(x: rect.maxX, y: rect.minY + widths[0] / 2),
             CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: widths[0])),
            (widths[1], CGPoint(x: rect.maxX - widths[1] / 2, y: rect.minY), CGPoint(x: rect.maxX - widths[1] / 2, y: rect.maxY),
             CGRect(x: rect.maxX - widths[1], y: rect.minY, width: widths[1], height: rect.height)),
            (widths[2], CGPoint(x: rect.minX, y: rect.maxY - widths[2] / 2), CGPoint(x: rect.maxX, y: rect.maxY - widths[2] / 2),
             CGRect(x: rect.minX, y: rect.maxY - widths[2], width: rect.width, height: widths[2])),
            (widths[3], CGPoint(x: rect.minX + widths[3] / 2, y: rect.minY), CGPoint(x: rect.minX + widths[3] / 2, y: rect.maxY),
             CGRect(x: rect.minX, y: rect.minY, width: widths[3], height: rect.height)),
        ]
        for (width, start, end, strip) in sides where width > 0 {
            switch box.borderStyle {
            case .solid:
                UIRectFill(strip)
            case .double:
                let thin = max(width / 3, 0.5)
                let horizontal = strip.width > strip.height
                if horizontal {
                    UIRectFill(CGRect(x: strip.minX, y: strip.minY, width: strip.width, height: thin))
                    UIRectFill(CGRect(x: strip.minX, y: strip.maxY - thin, width: strip.width, height: thin))
                } else {
                    UIRectFill(CGRect(x: strip.minX, y: strip.minY, width: thin, height: strip.height))
                    UIRectFill(CGRect(x: strip.maxX - thin, y: strip.minY, width: thin, height: strip.height))
                }
            case .dashed, .dotted:
                let path = UIBezierPath()
                path.move(to: start)
                path.addLine(to: end)
                path.lineWidth = width
                dash(path, width: width)
                path.stroke()
            }
        }
        ctx.restoreGState()
    }

    /// 在当前上下文的 rect 里填充颜色或渐变
    static func fill(_ fill: TitleFill, in rect: CGRect, env: TitleEnvironment, role: TitleColorRole, autoDark: Bool) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let first = fill.color.resolve(env.theme, role: role, autoDark: autoDark)
        switch fill.kind {
        case .none:
            return
        case .solid:
            first.setFill()
            UIRectFill(rect)
        case .linear, .radial:
            let second = fill.color2.resolve(env.theme, role: role, autoDark: autoDark)
            guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                            colors: [first.cgColor, second.cgColor] as CFArray, locations: [0, 1]) else { return }
            if fill.kind == .radial {
                let center = CGPoint(x: rect.midX, y: rect.midY)
                ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center,
                                       endRadius: max(rect.width, rect.height) / 2, options: [.drawsAfterEndLocation])
            } else {
                let angle = CGFloat(fill.angle) * .pi / 180
                let dx = cos(angle), dy = sin(angle)
                let half = abs(rect.width * dx) / 2 + abs(rect.height * dy) / 2
                let center = CGPoint(x: rect.midX, y: rect.midY)
                ctx.drawLinearGradient(gradient, start: CGPoint(x: center.x - dx * half, y: center.y - dy * half),
                                       end: CGPoint(x: center.x + dx * half, y: center.y + dy * half),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
        }
    }

    // MARK: 文字块

    private static func lineRect(of block: Block, range: NSRange, in rect: CGRect) -> CGRect {
        // 标记只按第一行估算：测出这段文字前面和它自己的宽度
        let total = naturalWidth(block.text)
        let before = range.location > 0 ? naturalWidth(block.text.attributedSubstring(from: NSRange(location: 0, length: range.location))) : 0
        let own = naturalWidth(block.text.attributedSubstring(from: range))
        let lineWidth = min(total, rect.width)
        let paragraph = block.text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        var start: CGFloat
        switch paragraph?.alignment ?? .natural {
        case .center: start = rect.midX - lineWidth / 2
        case .right: start = rect.maxX - lineWidth
        default: start = rect.minX + firstIndent(block.text)
        }
        let singleLine = total <= rect.width + 0.5
        let height = singleLine ? rect.height : rect.height / max(ceil(total / max(rect.width, 1)), 1)
        if !singleLine { start = rect.minX }
        return CGRect(x: start + before, y: rect.minY, width: min(own, rect.width), height: height)
    }

    private static func drawMarker(_ marker: TitleMarker, around text: CGRect, env: TitleEnvironment, autoDark: Bool) {
        let color = marker.color.resolve(env.theme, role: .fill, autoDark: autoDark)
        let px = CGFloat(marker.paddingX), py = CGFloat(marker.paddingY)
        let t = CGFloat(max(marker.thickness, 0.5))
        color.setFill()
        color.setStroke()
        switch marker.kind {
        case .none:
            return
        case .pill:
            let r = text.insetBy(dx: -px, dy: -py)
            UIBezierPath(roundedRect: r, cornerRadius: r.height / 2).fill()
        case .box:
            let r = text.insetBy(dx: -px, dy: -py)
            UIBezierPath(roundedRect: r, cornerRadius: min(CGFloat(marker.radius), r.height / 2)).fill()
        case .highlight:
            let r = CGRect(x: text.minX - px, y: text.minY + text.height * 0.52, width: text.width + px * 2, height: text.height * 0.4)
            UIBezierPath(roundedRect: r, cornerRadius: min(CGFloat(marker.radius), r.height / 2)).fill()
        case .underline:
            UIRectFill(CGRect(x: text.minX - px, y: text.maxY - t + py, width: text.width + px * 2, height: t))
        case .doubleUnderline:
            UIRectFill(CGRect(x: text.minX - px, y: text.maxY - t + py, width: text.width + px * 2, height: t))
            UIRectFill(CGRect(x: text.minX - px, y: text.maxY + t * 1.5 + py, width: text.width + px * 2, height: t))
        case .wavy:
            let path = UIBezierPath()
            let y = text.maxY + py
            let wave = max(t * 3, 4)
            var x = text.minX - px
            path.move(to: CGPoint(x: x, y: y))
            var up = true
            while x < text.maxX + px {
                path.addQuadCurve(to: CGPoint(x: x + wave, y: y), controlPoint: CGPoint(x: x + wave / 2, y: y + (up ? -wave * 0.6 : wave * 0.6)))
                x += wave
                up.toggle()
            }
            path.lineWidth = t
            path.stroke()
        }
    }

    private static func drawBlock(_ block: Block, in rect: CGRect, canvas: CGSize, env: TitleEnvironment, autoDark: Bool) {
        guard block.text.length > 0, let ctx = UIGraphicsGetCurrentContext() else { return }
        if let found = block.marker {
            let (marker, range) = found
            drawMarker(marker, around: lineRect(of: block, range: range, in: rect), env: env, autoDark: autoDark)
        }
        // 第一遍：纯色、描边、阴影（渐变的字先用第一种颜色画，阴影才有形状）
        let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        block.text.draw(with: rect, options: options, context: nil)
        // 第二遍：渐变的字用字形做蒙版填渐变
        for (range, gradientFill) in block.gradients {
            let mask = NSMutableAttributedString(attributedString: block.text)
            let all = NSRange(location: 0, length: mask.length)
            mask.removeAttribute(.shadow, range: all)
            mask.removeAttribute(.strokeWidth, range: all)
            mask.addAttribute(.foregroundColor, value: UIColor.black, range: all)
            mask.addAttribute(.foregroundColor, value: UIColor.white, range: range)
            guard let image = grayMask(canvas: canvas, draw: { mask.draw(with: rect, options: options, context: nil) }) else { continue }
            ctx.saveGState()
            ctx.translateBy(x: 0, y: canvas.height)
            ctx.scaleBy(x: 1, y: -1)
            ctx.clip(to: CGRect(origin: .zero, size: canvas), mask: image)
            ctx.translateBy(x: 0, y: canvas.height)
            ctx.scaleBy(x: 1, y: -1)
            let tight = block.text.length == range.length ? textBounds(block, in: rect) : lineRect(of: block, range: range, in: rect)
            ChapterTitleRenderer.fill(gradientFill, in: tight, env: env, role: .ink, autoDark: autoDark)
            ctx.restoreGState()
        }
    }

    /// 文字实际占的范围（渐变按它铺开，颜色变化才明显）
    private static func textBounds(_ block: Block, in rect: CGRect) -> CGRect {
        let width = min(naturalWidth(block.text), rect.width)
        let paragraph = block.text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        switch paragraph?.alignment ?? .natural {
        case .center: return CGRect(x: rect.midX - width / 2, y: rect.minY, width: width, height: rect.height)
        case .right: return CGRect(x: rect.maxX - width, y: rect.minY, width: width, height: rect.height)
        default:
            let indent = firstIndent(block.text)
            return CGRect(x: rect.minX + indent, y: rect.minY, width: min(width, max(rect.width - indent, 1)), height: rect.height)
        }
    }

    /// 灰度蒙版：白色处可画
    private static func grayMask(canvas: CGSize, draw: () -> Void) -> CGImage? {
        let scale = renderScale()
        let width = Int(ceil(canvas.width * scale)), height = Int(ceil(canvas.height * scale))
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: scale, y: -scale)
        UIGraphicsPushContext(ctx)
        draw()
        UIGraphicsPopContext()
        return ctx.makeImage()
    }

    // MARK: 装饰

    private static func drawOrnament(_ ornament: TitleOrnament, in rect: CGRect, length: CGFloat, align: TitleAlign,
                                     env: TitleEnvironment, autoDark: Bool) {
        let color = ornament.color.resolve(env.theme, role: .ink, autoDark: autoDark)
        let t = CGFloat(max(ornament.thickness, 0.3))
        let s = CGFloat(max(ornament.size, 4))
        let width = min(max(length, 12), rect.width)
        let x: CGFloat
        switch align {
        case .leading: x = rect.minX
        case .center: x = rect.midX - width / 2
        case .trailing: x = rect.maxX - width
        }
        let midY = rect.midY
        let line = CGRect(x: x, y: midY - t / 2, width: width, height: t)
        color.setFill()
        color.setStroke()
        func glyph(_ text: String, at center: CGPoint, size: CGFloat) {
            let attributed = NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: size), .foregroundColor: color])
            let measured = attributed.size()
            attributed.draw(at: CGPoint(x: center.x - measured.width / 2, y: center.y - measured.height / 2))
        }
        switch ornament.kind {
        case .none:
            return
        case .line:
            UIRectFill(line)
        case .doubleLine:
            UIRectFill(line.offsetBy(dx: 0, dy: -(t / 2 + 1.5)))
            UIRectFill(line.offsetBy(dx: 0, dy: t / 2 + 1.5))
        case .dashed, .dotted:
            let path = UIBezierPath()
            path.move(to: CGPoint(x: x, y: midY))
            path.addLine(to: CGPoint(x: x + width, y: midY))
            if ornament.kind == .dashed {
                path.lineWidth = t
                path.setLineDash([t * 5, t * 3], count: 2, phase: 0)
            } else {
                path.lineWidth = t * 1.6
                path.lineCapStyle = .round
                path.setLineDash([0.01, t * 3.4], count: 2, phase: 0)
            }
            path.stroke()
        case .diamond:
            let half = s * 0.32
            let center = CGPoint(x: x + width / 2, y: midY)
            UIRectFill(CGRect(x: x, y: midY - t / 2, width: max(width / 2 - half * 1.8, 0), height: t))
            UIRectFill(CGRect(x: center.x + half * 1.8, y: midY - t / 2, width: max(width / 2 - half * 1.8, 0), height: t))
            let diamond = UIBezierPath()
            diamond.move(to: CGPoint(x: center.x, y: center.y - half))
            diamond.addLine(to: CGPoint(x: center.x + half, y: center.y))
            diamond.addLine(to: CGPoint(x: center.x, y: center.y + half))
            diamond.addLine(to: CGPoint(x: center.x - half, y: center.y))
            diamond.close()
            diamond.fill()
        case .dots:
            let r = max(t * 1.3, 1.5)
            let spacing = max(s * 0.9, r * 4)
            let center = x + width / 2
            for offset in [-spacing, 0, spacing] {
                UIBezierPath(ovalIn: CGRect(x: center + offset - r, y: midY - r, width: r * 2, height: r * 2)).fill()
            }
        case .stars:
            glyph("✦   ✦   ✦", at: CGPoint(x: x + width / 2, y: midY), size: s * 0.8)
        case .floral:
            let center = CGPoint(x: x + width / 2, y: midY)
            let room = s * 0.95
            UIRectFill(CGRect(x: x, y: midY - t / 2, width: max(width / 2 - room, 0), height: t))
            UIRectFill(CGRect(x: center.x + room, y: midY - t / 2, width: max(width / 2 - room, 0), height: t))
            glyph("❦", at: center, size: s)
        case .wave:
            let path = UIBezierPath()
            let wave = max(s * 0.45, 4)
            var px = x
            path.move(to: CGPoint(x: px, y: midY))
            var up = true
            while px < x + width - 0.5 {
                let step = min(wave, x + width - px)
                path.addQuadCurve(to: CGPoint(x: px + step, y: midY), controlPoint: CGPoint(x: px + step / 2, y: midY + (up ? -s * 0.2 : s * 0.2)))
                px += step
                up.toggle()
            }
            path.lineWidth = t
            path.stroke()
        case .custom:
            glyph(ornament.customText.isEmpty ? "❖" : ornament.customText, at: CGPoint(x: x + width / 2, y: midY), size: s)
        }
    }

    private static func drawCorners(_ corners: TitleCorners, rect: CGRect, env: TitleEnvironment, autoDark: Bool) {
        let color = corners.color.resolve(env.theme, role: .ink, autoDark: autoDark)
        let inset = CGFloat(corners.inset)
        let r = rect.insetBy(dx: inset, dy: inset)
        guard r.width > 4, r.height > 4 else { return }
        let s = min(CGFloat(max(corners.size, 3)), r.width / 2, r.height / 2)
        let t = CGFloat(max(corners.thickness, 0.3))
        color.setStroke()
        color.setFill()
        let points: [(CGPoint, CGFloat, CGFloat)] = [
            (CGPoint(x: r.minX, y: r.minY), 1, 1), (CGPoint(x: r.maxX, y: r.minY), -1, 1),
            (CGPoint(x: r.minX, y: r.maxY), 1, -1), (CGPoint(x: r.maxX, y: r.maxY), -1, -1),
        ]
        for (corner, sx, sy) in points {
            switch corners.kind {
            case .none:
                return
            case .brackets, .doubleBrackets:
                let path = UIBezierPath()
                path.move(to: CGPoint(x: corner.x + sx * s, y: corner.y))
                path.addLine(to: corner)
                path.addLine(to: CGPoint(x: corner.x, y: corner.y + sy * s))
                path.lineWidth = t
                path.lineCapStyle = .square
                path.stroke()
                if corners.kind == .doubleBrackets {
                    let gap = t * 2.5
                    let inner = UIBezierPath()
                    let c = CGPoint(x: corner.x + sx * gap, y: corner.y + sy * gap)
                    inner.move(to: CGPoint(x: c.x + sx * s * 0.6, y: c.y))
                    inner.addLine(to: c)
                    inner.addLine(to: CGPoint(x: c.x, y: c.y + sy * s * 0.6))
                    inner.lineWidth = max(t * 0.6, 0.5)
                    inner.stroke()
                }
            case .dots:
                let d = max(t * 2.4, 3)
                UIBezierPath(ovalIn: CGRect(x: corner.x - d / 2, y: corner.y - d / 2, width: d, height: d)).fill()
            case .floral:
                let attributed = NSAttributedString(string: "❀", attributes: [.font: UIFont.systemFont(ofSize: s), .foregroundColor: color])
                let size = attributed.size()
                attributed.draw(at: CGPoint(x: corner.x - size.width / 2 + sx * size.width * 0.2, y: corner.y - size.height / 2 + sy * size.height * 0.2))
            case .cut:
                let path = UIBezierPath()
                path.move(to: CGPoint(x: corner.x + sx * s, y: corner.y))
                path.addLine(to: CGPoint(x: corner.x, y: corner.y + sy * s))
                path.lineWidth = t
                path.stroke()
            }
        }
    }

    private static func drawWatermark(_ mark: TitleWatermark, parts: TitleDisplayParts, env: TitleEnvironment, area: CGRect,
                                      clip: UIBezierPath?, autoDark: Bool) {
        let text: String
        switch mark.source {
        case .custom: text = mark.customText
        case .arabic: text = parts.arabic.map { String($0) } ?? ""
        case .roman: text = parts.arabic.map { TitleNumber.format($0, as: .roman) } ?? ""
        case .chinese: text = parts.arabic.map { TitleNumber.format($0, as: .chinese) } ?? ""
        }
        guard !text.isEmpty, let ctx = UIGraphicsGetCurrentContext() else { return }
        let size = CGFloat(max(env.bodySize * mark.size, 10))
        let font = TitleFonts.font(mark.font, size: size, weight: 800, body: env.bodyFont)
        var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: mark.color.resolve(env.theme, role: .ink, autoDark: autoDark)]
        if mark.italic { attrs[.obliqueness] = 0.18 }
        let attributed = NSAttributedString(string: text, attributes: attrs)
        let measured = attributed.size()
        var x: CGFloat
        switch mark.align {
        case .leading: x = area.minX
        case .center: x = area.midX - measured.width / 2
        case .trailing: x = area.maxX - measured.width
        }
        x += CGFloat(mark.offsetX)
        let y = area.midY - measured.height / 2 + CGFloat(mark.offsetY)
        ctx.saveGState()
        clip?.addClip()
        attributed.draw(at: CGPoint(x: x, y: y))
        ctx.restoreGState()
    }

    // MARK: 头图

    /// topExtra：顶到屏幕顶边时画布上方多出的高度（正文区以上）；顶边的渐隐、蒙版不画在这一段（屏幕顶边不需要融进纸色）
    private static func drawHeader(_ source: UIImage, key: String, spec: TitleHeader, size: CGSize, bleed: Bool, topExtra: CGFloat = 0,
                                   env: TitleEnvironment, autoDark: Bool) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = renderScale()
        format.opaque = false
        let theme = env.theme
        var maskSpec = spec.mask
        if topExtra > 0.5 {
            // 顶边贴着屏幕：只保留底边的形状
            switch maskSpec.edge {
            case .top: maskSpec.shape = .none
            case .both: maskSpec.edge = .bottom
            case .bottom: break
            }
        }
        let maskImage = TitleMaskPainter.mask(maskSpec, canvas: size, scale: format.scale, topInset: topExtra)
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let ctx = renderer.cgContext
            let rect = CGRect(origin: .zero, size: size)
            // 蒙版：边缘形状以外的部分透明，露出纸色（和渐隐一样不画颜色，日夜间都自然融进背景）
            ctx.saveGState()
            if let maskImage {
                ctx.translateBy(x: 0, y: size.height)
                ctx.scaleBy(x: 1, y: -1)
                ctx.clip(to: rect, mask: maskImage)
                ctx.translateBy(x: 0, y: size.height)
                ctx.scaleBy(x: 1, y: -1)
            }
            ctx.saveGState()
            if !bleed, spec.radius > 0.1 {
                UIBezierPath(roundedRect: rect, cornerRadius: min(CGFloat(spec.radius), min(size.width, size.height) / 2)).addClip()
            }
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            TitleImagePainter.draw(source, key: key, spec: spec.image, in: rect, theme: theme)
            // 叠色：只盖在图上（透明处不画）
            if spec.overlay.kind != .none {
                ctx.setBlendMode(.sourceAtop)
                if spec.overlay.kind == .solid {
                    // UIRectFill 固定用 copy 混合，会把图整块盖掉；纯色用 CGContext 填，才按 sourceAtop 只盖在图上
                    ctx.setFillColor(spec.overlay.color.resolve(theme, role: .fill, autoDark: autoDark).cgColor)
                    ctx.fill(rect)
                } else {
                    ChapterTitleRenderer.fill(spec.overlay, in: rect, env: env, role: .fill, autoDark: autoDark)
                }
                ctx.setBlendMode(.normal)
            }
            ctx.endTransparencyLayer()
            ctx.restoreGState()
            defer { ctx.restoreGState() }
            // 渐隐：把边缘擦成透明，融进纸色
            guard spec.fade != .none,
                  let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                            colors: [UIColor.black.withAlphaComponent(0).cgColor, UIColor.black.cgColor] as CFArray,
                                            locations: [0, 1]) else { return }
            ctx.setBlendMode(.destinationOut)
            let fadeScale = CGFloat(min(max(spec.fadeSize, 0.05), 0.9))
            // 渐隐范围按头图本身的高度算（顶到屏幕顶边时多出的上方一段不算）
            let contentHeight = max(size.height - topExtra, 1)
            let band = contentHeight * fadeScale
            let topEdge = topExtra <= 0.5
            func fade(from start: CGPoint, to end: CGPoint) {
                ctx.saveGState()
                ctx.drawLinearGradient(gradient, start: start, end: end, options: [.drawsAfterEndLocation])
                ctx.restoreGState()
            }
            switch spec.fade {
            case .none: break
            case .bottom:
                fade(from: CGPoint(x: 0, y: size.height - band), to: CGPoint(x: 0, y: size.height))
            case .topBottom:
                fade(from: CGPoint(x: 0, y: size.height - band * 0.8), to: CGPoint(x: 0, y: size.height))
                if topEdge { fade(from: CGPoint(x: 0, y: band * 0.8), to: CGPoint(x: 0, y: 0)) }
            case .edges:
                let side = min(size.width, contentHeight) * 0.22 * fadeScale / 0.38
                fade(from: CGPoint(x: 0, y: size.height - side), to: CGPoint(x: 0, y: size.height))
                if topEdge { fade(from: CGPoint(x: 0, y: side), to: CGPoint(x: 0, y: 0)) }
                fade(from: CGPoint(x: side, y: 0), to: CGPoint(x: 0, y: 0))
                fade(from: CGPoint(x: size.width - side, y: 0), to: CGPoint(x: size.width, y: 0))
            }
        }
    }

    // MARK: 预览图（头图 + 卡片合成一张，样式库缩略图用）

    static func previewImage(style: ChapterTitleStyle, title: String, subtitle: String? = nil, layout: LayoutStyle,
                             width: CGFloat, pageHeight: CGFloat = 520, chapterIndex: Int = 11) -> UIImage? {
        var geometry = PageGeometry(size: CGSize(width: width, height: pageHeight + 40), insets: .zero, margin: 0, verticalMargin: 0,
                                    showHeader: false, showFooter: false)
        geometry.verticalMargin = 0
        var env = TitleEnvironment(layout: layout, width: width, geometry: geometry, chapterIndex: chapterIndex)
        env.pageWidth = width
        env.topInset = 0
        var copy = style
        copy.layout.fullPage = false
        copy.volume.fullPage = false
        let parts = TitleDisplayParts.make(title: title, subtitle: subtitle, style: copy, readerConversion: layout.conversion)
        guard let result = render(parts: parts, style: copy, env: env, includeHeader: true, persist: false) else { return nil }
        let headerHeight = result.header.map { max($0.size.height, $0.lineHeight) } ?? 0
        let cardTop = result.header?.lineHeight ?? 0
        let overflow = max((result.cardSize.height - result.lineHeight) / 2, 0)
        let total = overflow * 2 + max(cardTop + result.lineHeight, headerHeight)
        let format = UIGraphicsImageRendererFormat()
        format.scale = renderScale()
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: max(total, 10)), format: format).image { _ in
            if let header = result.header {
                let x = (width - header.size.width) / 2
                // 出血头图画成了「顶部留白 + 头图」，缩略图只取头图部分
                let drawHeight = header.bleed ? header.image.size.height * (header.size.width / max(header.image.size.width, 1)) : header.size.height
                header.image.draw(in: CGRect(x: x, y: overflow + header.size.height - drawHeight, width: header.size.width, height: drawHeight))
            }
            result.card.draw(in: CGRect(x: 0, y: overflow + cardTop + (result.lineHeight - result.cardSize.height) / 2,
                                        width: result.cardSize.width, height: result.cardSize.height))
        }
    }
}

// MARK: - 排进章节正文

enum ChapterTitleTypesetter {
    private static let tinyFont = UIFont.systemFont(ofSize: 0.01)

    private static func baseAttributes() -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = 0
        paragraph.paragraphSpacing = 0
        paragraph.paragraphSpacingBefore = 0
        return [
            .font: tinyFont,
            .paragraphStyle: paragraph,
            .foregroundColor: UIColor.clear,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): UIColor.clear.cgColor,
        ]
    }

    private static func placeholder(width: CGFloat, height: CGFloat, extra: [NSAttributedString.Key: Any]) -> NSAttributedString {
        var attrs = baseAttributes()
        for (key, value) in extra { attrs[key] = value }
        if let delegate = ImageRun.delegate(width: max(width, 1), height: max(height, 1)) {
            attrs[NSAttributedString.Key(kCTRunDelegateAttributeName as String)] = delegate
        }
        attrs[.readerTitleCard] = NSNumber(value: true)
        return NSAttributedString(string: "\u{FFFC}", attributes: attrs)
    }

    /// 换行（不占高度）
    static func lineBreak() -> NSAttributedString {
        NSAttributedString(string: "\n", attributes: baseAttributes())
    }

    /// 排好的标题：[上方留白] [头图] [卡片 + 隐藏的标题文字（搜索、朗读用）]，不带结尾换行
    static func block(title: String, subtitle: String?, style: ChapterTitleStyle, layout: LayoutStyle, env: TitleEnvironment,
                      includeHeader: Bool) -> NSAttributedString {
        let parts = TitleDisplayParts.make(title: title, subtitle: subtitle, style: style, readerConversion: layout.conversion)
        guard let result = ChapterTitleRenderer.render(parts: parts, style: style, env: env, includeHeader: includeHeader) else {
            return simple(title: title, style: style, layout: layout, env: env)
        }
        let output = NSMutableAttributedString()
        if result.spacer > 0.5 {
            output.append(placeholder(width: 1, height: result.spacer, extra: [:]))
            output.append(lineBreak())
        }
        if let header = result.header {
            var extra: [NSAttributedString.Key: Any] = [
                .readerImagePath: header.path,
                .readerImageFitSize: NSValue(cgSize: header.size),
                .readerImageAnchorTop: NSNumber(value: true),
            ]
            if header.bleed { extra[.readerImageBleed] = NSNumber(value: true) } else { extra[.readerImageAlign] = NSNumber(value: 1) }
            if result.headerTop {
                extra[.readerTitleHeaderTop] = NSNumber(value: style.header.runningHeader == .overlay ? 1 : 0)
            }
            output.append(placeholder(width: result.cardSize.width, height: header.lineHeight, extra: extra))
            output.append(lineBreak())
        }
        // 卡片：占标题区的高度，图片按记下的尺寸画在这一行的正中
        output.append(placeholder(width: result.cardSize.width, height: result.lineHeight, extra: [
            .readerImagePath: result.cardPath,
            .readerImageFitSize: NSValue(cgSize: result.cardSize),
            .readerImageAlign: NSNumber(value: 1),
        ]))
        // 隐藏的标题文字：几乎不占宽度、透明（搜索、朗读用）
        let hidden = title.replacingOccurrences(of: "\n", with: " ")
        if !hidden.isEmpty { output.append(NSAttributedString(string: hidden, attributes: baseAttributes())) }
        if result.bottomSpacing > 0.5 {
            output.append(lineBreak())
            output.append(placeholder(width: 1, height: result.bottomSpacing, extra: [:]))
        }
        return output
    }

    /// 竖排：标题画成一张竖着的题签卡片——章名一字一行、序号在右边一列（标题样式的「竖排」排法），
    /// 字体、颜色、描边阴影、卡片、标记、角花都照样式画；放在本章最右边单独一列，和正文隔开「标题下方间距」。
    /// 头图、副标题、首字下沉在竖排里不画。卡片比一列还长时整体缩小到一列放得下
    static func verticalBlock(title: String, style: ChapterTitleStyle, layout: LayoutStyle, env: TitleEnvironment) -> NSAttributedString? {
        var vertical = style
        vertical.layout.arrangement = .vertical
        vertical.layout.fullPage = false
        vertical.volume.fullPage = false
        vertical.header.image.enabled = false
        vertical.dropCap.enabled = false
        let parts = TitleDisplayParts.make(title: title, subtitle: nil, style: vertical, readerConversion: layout.conversion)
        guard let result = ChapterTitleRenderer.render(parts: parts, style: vertical, env: env, includeHeader: false) else { return nil }
        // 一列最长 = 正文区高度；最宽 = 正文区宽度的 45%
        let maxHeight = max(env.pageHeight * 0.96, 60)
        let maxWidth = max(env.width * 0.45, 40)
        let key = "vcard|\(result.cardPath)|\(maxWidth)|\(maxHeight)"
        guard let card = TitleRenderCache.path(key: key, make: { trimmedColumns(result.card) }) else { return nil }
        let natural = card.image.size
        guard natural.width > 1, natural.height > 1 else { return nil }
        let factor = min(1, maxWidth / natural.width, maxHeight / natural.height)
        let drawn = CGSize(width: max(floor(natural.width * factor), 1), height: max(floor(natural.height * factor), 1))

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .natural
        paragraph.lineSpacing = 0
        paragraph.paragraphSpacingBefore = 0
        paragraph.paragraphSpacing = CGFloat(max(style.layout.bottomSpacing, 0))
        var attrs: [NSAttributedString.Key: Any] = [
            .font: tinyFont,
            .paragraphStyle: paragraph,
            .foregroundColor: UIColor.clear,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): UIColor.clear.cgColor,
        ]
        let output = NSMutableAttributedString()
        var cardAttrs = attrs
        // 竖排的一列里：占位的「宽」是沿列方向的长度（卡片的高），「高」是列宽（卡片的宽）；图片按占位矩形直接画，不旋转
        if let delegate = ImageRun.delegate(width: drawn.height, height: drawn.width) {
            cardAttrs[NSAttributedString.Key(kCTRunDelegateAttributeName as String)] = delegate
        } else {
            return nil
        }
        cardAttrs[.readerImagePath] = card.path
        cardAttrs[.readerTitleCard] = NSNumber(value: true)
        output.append(NSAttributedString(string: "\u{FFFC}", attributes: cardAttrs))
        // 隐藏的标题文字（搜索、朗读用）
        let hidden = title.replacingOccurrences(of: "\n", with: " ")
        attrs[.readerTitleCard] = NSNumber(value: true)
        if !hidden.isEmpty { output.append(NSAttributedString(string: hidden, attributes: attrs)) }
        return output
    }

    /// 去掉卡片图左右两边的透明部分（竖排卡片只占画布中间一条）
    private static func trimmedColumns(_ image: UIImage) -> UIImage? {
        guard let cg = image.cgImage else { return image }
        let width = cg.width, height = cg.height
        guard width > 0, height > 0, width * height < 40_000_000 else { return image }
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let found: (Int, Int)? = data.withUnsafeMutableBytes { buffer -> (Int, Int)? in
            guard let base = buffer.baseAddress,
                  let context = CGContext(data: base, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            let bytes = buffer.bindMemory(to: UInt8.self)
            var minX = width
            var maxX = -1
            for y in 0..<height {
                let row = y * width * 4
                var x = 0
                while x < width {
                    if bytes[row + x * 4 + 3] > 6 {
                        if x < minX { minX = x }
                        if x > maxX { maxX = x }
                    }
                    // 这一行已经在已知范围之内的部分不用再看
                    if x >= minX && x < maxX { x = maxX } else { x += 1 }
                }
            }
            return maxX >= minX ? (minX, maxX) : nil
        }
        guard let bounds = found else { return nil }
        let minX = bounds.0
        let maxX = bounds.1
        let pad = Int(ceil(4 * image.scale))
        let left = max(minX - pad, 0)
        let right = min(maxX + pad, width - 1)
        guard let cropped = cg.cropping(to: CGRect(x: left, y: 0, width: right - left + 1, height: height)) else { return image }
        return UIImage(cgImage: cropped, scale: image.scale, orientation: .up)
    }

    /// 竖排或画不出来时：只按章名的字体、字号、颜色排一行文字
    static func simple(title: String, style: ChapterTitleStyle, layout: LayoutStyle, env: TitleEnvironment) -> NSAttributedString {
        let parts = TitleDisplayParts.make(title: title, subtitle: nil, style: style, readerConversion: layout.conversion)
        let size = style.nameText.pointSize(body: layout.fontSize)
        let font = TitleFonts.font(style.nameText.font, size: size, weight: style.nameText.weight, body: env.bodyFont)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = style.layout.align.nsAlignment
        paragraph.paragraphSpacing = CGFloat(max(style.layout.bottomSpacing, 0))
        paragraph.paragraphSpacingBefore = CGFloat(max(style.layout.topMargin, 0))
        let color = style.nameText.fill.color.resolve(env.theme, role: .ink, autoDark: style.autoDark)
        let text = [parts.number, parts.name].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        return NSAttributedString(string: text.isEmpty ? title : text, attributes: [
            .font: font, .paragraphStyle: paragraph, .foregroundColor: color,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor,
        ])
    }

    /// 正文第一行能不能当题记（以破折号、引号开头的短句）
    static func subtitleCandidate(_ line: String) -> Bool {
        let text = line.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{3000}")))
        guard !text.isEmpty, text.count <= 40 else { return false }
        return ["——", "—", "「", "“", "『", "\"", "《"].contains { text.hasPrefix($0) }
    }

    // MARK: EPUB：把章首的 h1–h3 换成标题样式

    static func replaceHeading(in base: NSAttributedString, range original: NSRange, chapterTitle: String, layout: LayoutStyle,
                               geometry: PageGeometry, chapterIndex: Int) -> (text: NSAttributedString, delta: Int, range: NSRange)? {
        guard let style = layout.chapterTitle, NSMaxRange(original) <= base.length else { return nil }
        let heading = (base.string as NSString).substring(with: original)
            .replacingOccurrences(of: "\u{2028}", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}\u{FFFC}")))
        let titleText = heading.isEmpty ? chapterTitle : heading
        guard !titleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let skip = style.header.skipWhenChapterHasImage && chapterOpensWithImage(base, titleRange: original)
        // 书里标题前面只有空白和盒子占位（标题所在块的上内边距、上边框）时一并换掉：
        // 上方留白以标题样式的「上方留白」为准，头图顶到屏幕顶边时也真的在页首
        var range = original
        if original.location > 0, style.layout.bookSpacing != .keep || style.header.bleedsToTop,
           (0..<original.location).allSatisfy({ isRemovableLead(base, at: $0, headingEnd: NSMaxRange(original)) }) {
            range = NSRange(location: 0, length: NSMaxRange(original))
        }
        let env = TitleEnvironment(layout: layout, width: geometry.textFrame.width, geometry: geometry, chapterIndex: chapterIndex)
        let made: NSAttributedString
        if layout.vertical {
            // 竖排：竖着的题签卡片；画不出来就保留书里原来的标题
            guard let vertical = verticalBlock(title: titleText, style: style, layout: layout, env: env) else { return nil }
            made = vertical
        } else {
            made = self.block(title: titleText, subtitle: nil, style: style, layout: layout, env: env, includeHeader: !skip)
        }
        let block = NSMutableAttributedString(attributedString: made)
        guard block.length > 0 else { return nil }
        let endsWithBreak = range.length > 0 && [0x0A, 0x2028, 0x2029].contains((base.string as NSString).character(at: NSMaxRange(range) - 1))
        // 补出来的标题（原文没有标题）后面也要换行
        if endsWithBreak || (range.length == 0 && base.length > 0) {
            block.append(lineBreak())
        }
        var delta = block.length - range.length
        shiftDecorations(in: base, after: NSMaxRange(range), by: delta)
        let replaced = NSMutableAttributedString(attributedString: base)
        replaced.replaceCharacters(in: range, with: block)
        let fullPage = style.layout.fullPage
        normalizeSpacing(after: range.location + block.length, in: replaced, mode: style.layout.bookSpacing,
                         titleGap: fullPage ? 0 : CGFloat(max(style.layout.bottomSpacing, 0)), bodySize: CGFloat(layout.fontSize))
        if style.dropCap.enabled, !layout.vertical {
            let inserted = TitleDropCapper.apply(to: replaced, from: range.location + block.length, width: env.width,
                                                 style: style, env: env)
            if let inserted {
                shiftDecorations(in: replaced, after: inserted.at, by: inserted.count)
                delta += inserted.count
            }
        }
        return (replaced, delta, range)
    }

    /// EPUB 章节里没有 h1–h3：正文第一段就是章名（书里用普通段落写标题）时换掉这一段，否则在章首补一个标题
    static func missingHeadingRange(in base: NSAttributedString, chapterTitle: String) -> NSRange {
        let string = base.string as NSString
        let length = string.length
        var index = 0
        while index < length, isBlank(base, at: index) { index += 1 }
        guard index < length else { return NSRange(location: 0, length: 0) }
        let paragraph = string.paragraphRange(for: NSRange(location: index, length: 0))
        let skipped = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}\u{00A0}\u{FFFC}\u{2028}"))
        func squash(_ text: String) -> String {
            var view = String.UnicodeScalarView()
            for scalar in text.unicodeScalars where !skipped.contains(scalar) { view.append(scalar) }
            return String(view)
        }
        let first = squash(string.substring(with: paragraph))
        let title = squash(chapterTitle)
        // 只认和目录章名一样（或只差一两个标点）的第一段，避免把正文当标题吃掉
        if !first.isEmpty, !title.isEmpty,
           first == title || (abs(first.count - title.count) <= 2 && (title.hasPrefix(first) || first.hasPrefix(title))) {
            return paragraph
        }
        return NSRange(location: 0, length: 0)
    }

    /// 有可见的文字（只有插图的封面页、插画页不补标题）
    static func hasVisibleText(_ text: NSAttributedString) -> Bool {
        let string = text.string as NSString
        let limit = min(string.length, 4000)
        for index in 0..<limit where string.character(at: index) != 0xFFFC && !isBlank(text, at: index) { return true }
        return false
    }

    /// 标题前面可以一并换掉的内容：空白，以及盒子占位行——只限标题自己的盒子（在标题后不远处结束），
    /// 或看不见的外层盒子（没有背景、边框、阴影，只有内边距）；整章套着带背景 / 边框的外框时不动，免得外框缺了顶边
    private static func isRemovableLead(_ text: NSAttributedString, at index: Int, headingEnd: Int) -> Bool {
        guard isBlank(text, at: index) else { return false }
        guard let stack = text.attribute(.readerBlockDecorations, at: index, effectiveRange: nil) as? [BlockDecoration] else { return true }
        return stack.allSatisfy { decoration in
            if decoration.end <= headingEnd + 4 { return true }
            let visible = decoration.background != nil || decoration.edges.contains(where: \.isVisible)
                || decoration.backgroundImage != nil || !decoration.layers.isEmpty || decoration.boxShadow != nil
            return !visible
        }
    }

    /// 空白字符、只占高度的盒子占位（没有图片、不是分隔线）
    private static func isBlank(_ text: NSAttributedString, at index: Int) -> Bool {
        let char = (text.string as NSString).character(at: index)
        if char == 0xFFFC {
            return text.attribute(.readerImagePath, at: index, effectiveRange: nil) == nil
                && text.attribute(.readerRuleColor, at: index, effectiveRange: nil) == nil
        }
        guard let scalar = UnicodeScalar(char) else { return false }
        return CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}\u{00A0}\u{2028}\u{2029}")).contains(scalar)
    }

    /// 标题之后、正文第一段之前（书里标题的下内边距 / 下边框占位、分隔线等）的段距。
    /// 段落样式里的段前距、段后距是相加的，而 CSS 里相邻的外边距会合并成较大的一个——书里标题的下外边距、
    /// 分隔线的上下外边距、正文第一段的上外边距叠在一起，加上标题样式自己的「标题下方间距」，标题和正文之间就空出一大段。
    /// collapse：按 CSS 合并相邻边距（标题下方间距也参与合并），单个边距最多 1.5 个正文字号；
    /// remove：书里的这些边距都去掉，只留「标题下方间距」（有分隔线时线的上下各一份）；keep：原样
    static func normalizeSpacing(after start: Int, in text: NSMutableAttributedString, mode: TitleBookSpacing,
                                 titleGap: CGFloat, bodySize: CGFloat) {
        guard mode != .keep, start < text.length else { return }
        let string = text.string as NSString
        let cap = max(bodySize, 10) * 1.5
        var previousAfter = titleGap
        var sawDecoration = false
        var index = start
        var steps = 0
        func update(_ range: NSRange, _ change: (NSMutableParagraphStyle) -> Void) {
            var found: [(NSRange, NSParagraphStyle)] = []
            text.enumerateAttribute(.paragraphStyle, in: range) { value, subrange, _ in
                if let style = value as? NSParagraphStyle { found.append((subrange, style)) }
            }
            for (subrange, style) in found {
                guard let copy = style.mutableCopy() as? NSMutableParagraphStyle else { continue }
                change(copy)
                text.addAttribute(.paragraphStyle, value: copy, range: subrange)
            }
        }
        func firstStyle(_ range: NSRange) -> NSParagraphStyle? {
            text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
        }
        while index < string.length, steps < 16 {
            steps += 1
            let paragraph = string.paragraphRange(for: NSRange(location: index, length: 0))
            guard paragraph.length > 0 else { break }
            var isBody = false
            var decorated = false
            for offset in paragraph.location..<NSMaxRange(paragraph) {
                let char = string.character(at: offset)
                if char == 0xFFFC {
                    if text.attribute(.readerImagePath, at: offset, effectiveRange: nil) != nil { isBody = true; break }
                    if text.attribute(.readerRuleColor, at: offset, effectiveRange: nil) != nil
                        || text.attribute(.readerBlockDecorations, at: offset, effectiveRange: nil) != nil { decorated = true }
                } else if !isBlank(text, at: offset) {
                    isBody = true
                    break
                }
            }
            let before = firstStyle(paragraph)?.paragraphSpacingBefore ?? 0
            if isBody {
                // 正文第一段：只改段前距
                let value: CGFloat
                switch mode {
                case .remove: value = sawDecoration ? titleGap : 0
                default: value = max(min(before, cap) - previousAfter, 0)
                }
                if abs(value - before) > 0.01 { update(paragraph) { $0.paragraphSpacingBefore = value } }
                return
            }
            sawDecoration = sawDecoration || decorated
            let after = firstStyle(paragraph)?.paragraphSpacing ?? 0
            switch mode {
            case .remove:
                update(paragraph) {
                    $0.paragraphSpacingBefore = 0
                    $0.paragraphSpacing = 0
                }
                previousAfter = 0
            default:
                let newBefore = max(min(before, cap) - previousAfter, 0)
                let newAfter = min(after, cap)
                update(paragraph) {
                    $0.paragraphSpacingBefore = newBefore
                    $0.paragraphSpacing = newAfter
                }
                // 合并：下一段的段前距和这一段的段后距取大的
                previousAfter = newAfter
            }
            index = NSMaxRange(paragraph)
        }
    }

    /// 标题前后紧挨着真正的插图（章首图）。
    /// 只认带图片路径、尺寸像插图的占位；书内样式产生的盒子占位行（边框、内边距）、<hr> 分隔线、
    /// 小图标都不算——v0.60.0 把它们也当成了插图，导致带边框标题或分隔线的 EPUB 章节把头图（连同头像）跳过了
    static func chapterOpensWithImage(_ text: NSAttributedString, titleRange: NSRange) -> Bool {
        let string = text.string as NSString
        let length = string.length
        let blanks = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}\u{2028}\u{2029}"))
        /// nil：空白或非插图占位，继续往外找；true：插图；false：碰到正文
        func classify(_ index: Int) -> Bool? {
            let char = string.character(at: index)
            if char == 0xFFFC {
                guard let path = text.attribute(.readerImagePath, at: index, effectiveRange: nil) as? String else { return nil }
                if text.attribute(.readerTitleCard, at: index, effectiveRange: nil) != nil { return nil }
                return isIllustration(path)
            }
            if let scalar = UnicodeScalar(char), blanks.contains(scalar) { return nil }
            return false
        }
        if titleRange.location > 0 {
            var back = min(titleRange.location, length) - 1
            while back >= 0 {
                if let found = classify(back) {
                    if found { return true }
                    break
                }
                back -= 1
            }
        }
        var index = min(NSMaxRange(titleRange), length)
        while index < length {
            if let found = classify(index) { return found }
            index += 1
        }
        return false
    }

    /// 图片文件够大才算插图（装饰小花、图标不算）
    private static func isIllustration(_ path: String) -> Bool {
        guard let image = ReaderImageCache.image(at: path) else { return false }
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        return pixelWidth >= 160 && pixelHeight >= 100
    }

    /// 替换后：原文里在 location 之后的块装饰（背景、边框）跟着挪
    static func shiftDecorations(in text: NSAttributedString, after location: Int, by delta: Int) {
        guard delta != 0, text.length > 0 else { return }
        var seen = Set<ObjectIdentifier>()
        text.enumerateAttribute(.readerBlockDecorations, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            guard let stack = value as? [BlockDecoration] else { return }
            for decoration in stack where !seen.contains(ObjectIdentifier(decoration)) {
                seen.insert(ObjectIdentifier(decoration))
                if decoration.start >= location { decoration.start += delta }
                if decoration.end != Int.max, decoration.end >= location { decoration.end += delta }
            }
        }
    }
}

// MARK: - 首字下沉

enum TitleDropCapper {
    private static let blanks = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{3000}\u{00A0}"))
    private static let breaks: Set<unichar> = [0x0A, 0x2029, 0x2028]
    private static let openers: Set<Character> = ["“", "「", "『", "《", "（", "(", "\"", "'", "‘", "〈", "【"]

    /// 给 from 之后的第一段加首字下沉。段落保持一段（v0.60.6 起不再拆段）：下沉字旁边第 2～N 行开头各插一个
    /// 和下沉字等宽的透明占位（U+FFFC），整段仍是同一个段落，两端对齐、段距、按段选择都不受影响。
    /// 返回第一个插入的位置和插入了几个字符（后面的块装饰、锚点要跟着挪）；没插入返回 nil
    @discardableResult
    static func apply(to text: NSMutableAttributedString, from start: Int, width: CGFloat, style: ChapterTitleStyle,
                      env: TitleEnvironment) -> (at: Int, count: Int)? {
        let string = text.string as NSString
        let length = string.length
        guard start < length, width > 60 else { return nil }
        // 第一处可见的字
        var c = start
        while c < length {
            let char = string.character(at: c)
            if breaks.contains(char) { c += 1; continue }
            if let scalar = UnicodeScalar(char), blanks.contains(scalar) { c += 1; continue }
            break
        }
        guard c < length, string.character(at: c) != 0xFFFC else { return nil }
        if text.attribute(.readerTitleCard, at: c, effectiveRange: nil) != nil { return nil }
        var paraStart = c
        while paraStart > start, !breaks.contains(string.character(at: paraStart - 1)) { paraStart -= 1 }
        var paraEnd = c
        while paraEnd < length, !breaks.contains(string.character(at: paraEnd)) { paraEnd += 1 }
        guard paraEnd - c >= 12 else { return nil }

        // 下沉的字：一个字（开头是引号时带上后面一个字）
        var capLength = (string.rangeOfComposedCharacterSequence(at: c)).length
        if let first = string.substring(with: NSRange(location: c, length: capLength)).first, openers.contains(first), c + capLength < paraEnd {
            capLength += string.rangeOfComposedCharacterSequence(at: c + capLength).length
        }
        let capString = string.substring(with: NSRange(location: c, length: capLength))
        guard let bodyFont = text.attribute(.font, at: c, effectiveRange: nil) as? UIFont else { return nil }
        let bodyParagraph = (text.attribute(.paragraphStyle, at: c, effectiveRange: nil) as? NSParagraphStyle) ?? NSParagraphStyle.default
        let lines = CGFloat(min(max(style.dropCap.lines, 2), 4))
        let lineAdvance = bodyFont.ascender - bodyFont.descender + max(bodyFont.leading, 0) + bodyParagraph.lineSpacing
        let capBoxHeight = ceil(bodyFont.ascender + (lines - 1) * lineAdvance)
        let inset: CGFloat = style.dropCap.style == .plain ? 0 : CGFloat(env.bodySize) * 0.18
        let glyphHeight = capBoxHeight - inset * 2

        // 量出字形实际高度，按它换算字号
        let fontKey = style.dropCap.font == TitleFonts.followName ? style.nameText.font : style.dropCap.font
        let probeFont = TitleFonts.font(fontKey, size: 100, weight: style.dropCap.weight, body: env.bodyFont)
        let probe = CTLineCreateWithAttributedString(NSAttributedString(string: capString, attributes: [.font: probeFont]) as CFAttributedString)
        let probeBounds = CTLineGetBoundsWithOptions(probe, .useGlyphPathBounds)
        guard probeBounds.height > 1 else { return nil }
        let capSize = min(100 * glyphHeight / probeBounds.height, CGFloat(env.bodySize) * 9)
        let capFont = TitleFonts.font(fontKey, size: capSize, weight: style.dropCap.weight, body: env.bodyFont)
        let factor = capSize / 100
        let glyphWidth = probeBounds.width * factor
        let boxWidth = ceil(glyphWidth + inset * 2)
        let gap = CGFloat(env.bodySize) * 0.35
        let capWidth = boxWidth + gap

        // 画下沉字
        let color = style.dropCap.color.resolve(env.theme, role: .ink, autoDark: style.autoDark)
        let boxColor = style.dropCap.boxColor.resolve(env.theme, role: .fill, autoDark: style.autoDark)
        let imageSize = CGSize(width: boxWidth, height: capBoxHeight)
        let key = "dropcap|\(capString)|\(fontKey)|\(capSize)|\(style.dropCap.weight)|\(style.dropCap.style.rawValue)|\(RGBAColor(color).hexString)|\(RGBAColor(color).alpha)|\(RGBAColor(boxColor).hexString)|\(RGBAColor(boxColor).alpha)|\(imageSize)"
        guard let cap = TitleRenderCache.path(key: key, make: {
            let format = UIGraphicsImageRendererFormat()
            format.scale = ChapterTitleRenderer.renderScale()
            format.opaque = false
            return UIGraphicsImageRenderer(size: imageSize, format: format).image { _ in
                let rect = CGRect(origin: .zero, size: imageSize)
                switch style.dropCap.style {
                case .plain: break
                case .filled:
                    boxColor.setFill()
                    UIBezierPath(roundedRect: rect, cornerRadius: min(4, rect.width / 6)).fill()
                case .outlined:
                    color.setStroke()
                    let path = UIBezierPath(rect: rect.insetBy(dx: 0.75, dy: 0.75))
                    path.lineWidth = 1.5
                    path.stroke()
                }
                // 字形顶边放在 inset 处
                let attributed = NSAttributedString(string: capString, attributes: [.font: capFont, .foregroundColor: color])
                let glyphTop = probeBounds.maxY * factor
                let origin = CGPoint(x: inset - probeBounds.minX * factor + (boxWidth - inset * 2 - glyphWidth) / 2,
                                     y: inset - (capFont.ascender - glyphTop))
                attributed.draw(at: origin)
            }
        }) else { return nil }

        // 下沉字旁边能排几行：按缩进后的宽度逐行试排
        let restStart = c + capLength
        let available = width - bodyParagraph.headIndent - abs(min(bodyParagraph.tailIndent, 0)) - capWidth
        guard available > 40 else { return nil }
        let rest = text.attributedSubstring(from: NSRange(location: restStart, length: paraEnd - restStart))
        let typesetter = CTTypesetterCreateWithAttributedString(rest as CFAttributedString)
        var offset = 0
        var used = 0
        /// 下沉字旁边每一行在 rest 里的起点
        var lineStarts: [Int] = []
        while used < Int(lines), offset < rest.length {
            let count = CTTypesetterSuggestLineBreak(typesetter, offset, Double(available))
            if count <= 0 { break }
            lineStarts.append(offset)
            offset += count
            used += 1
        }

        // 段首缩进的空白：缩成几乎不占宽
        var hiddenAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 0.01), .foregroundColor: UIColor.clear,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): UIColor.clear.cgColor,
        ]
        hiddenAttrs[.kern] = 0
        if c > paraStart { text.addAttributes(hiddenAttrs, range: NSRange(location: paraStart, length: c - paraStart)) }
        // 下沉字本身：占位宽度 capWidth，图片顶边对齐首行
        var capAttrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: UIColor.clear,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): UIColor.clear.cgColor,
            .readerImagePath: cap.path,
            .readerImageFitSize: NSValue(cgSize: imageSize),
            .readerImageAnchorTop: NSNumber(value: true),
            .readerTitleCard: NSNumber(value: true),
        ]
        if let delegate = ImageRun.delegate(width: capWidth, height: bodyFont.ascender) {
            capAttrs[NSAttributedString.Key(kCTRunDelegateAttributeName as String)] = delegate
        }
        let firstLength = string.rangeOfComposedCharacterSequence(at: c).length
        text.addAttributes(capAttrs, range: NSRange(location: c, length: firstLength))
        text.removeAttribute(.kern, range: NSRange(location: c, length: firstLength))
        if capLength > firstLength {
            text.addAttributes(hiddenAttrs, range: NSRange(location: c + firstLength, length: capLength - firstLength))
        }

        let indented = bodyParagraph.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
        indented.firstLineHeadIndent = bodyParagraph.headIndent
        indented.headIndent = bodyParagraph.headIndent + capWidth
        if offset >= rest.length {
            // 整段都在下沉字旁边：段后补足下沉字的高度
            indented.paragraphSpacing = max(bodyParagraph.paragraphSpacing, CGFloat(Int(lines) - used) * lineAdvance + 2)
            text.addAttribute(.paragraphStyle, value: indented, range: NSRange(location: paraStart, length: paraEnd - paraStart))
            return nil
        }
        // 下沉字旁边第 2～N 行：行首各插一个和下沉字等宽的透明占位，整段不拆开
        let lineWidth = available + capWidth
        if let inserted = insertSpacers(in: text, restStart: restStart, lineStarts: Array(lineStarts.dropFirst()), paraStart: paraStart,
                                        paraEnd: paraEnd, capWidth: capWidth, lineWidth: lineWidth, bodyParagraph: bodyParagraph) {
            return inserted
        }
        // 占位排不准（极少见）：退回旧做法，在拆分处插一个段落分隔符
        let split = restStart + offset
        indented.paragraphSpacing = 0
        let separatorAttrs = text.attributes(at: max(split - 1, 0), effectiveRange: nil)
        var cleanSeparator = separatorAttrs
        cleanSeparator.removeValue(forKey: NSAttributedString.Key(kCTRunDelegateAttributeName as String))
        cleanSeparator.removeValue(forKey: .readerImagePath)
        cleanSeparator.removeValue(forKey: .readerImageFitSize)
        cleanSeparator.removeValue(forKey: .readerImageAnchorTop)
        cleanSeparator.removeValue(forKey: .readerTitleCard)
        text.insert(NSAttributedString(string: "\u{2029}", attributes: cleanSeparator), at: split)
        text.addAttribute(.paragraphStyle, value: indented, range: NSRange(location: paraStart, length: split + 1 - paraStart))
        let following = bodyParagraph.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
        following.firstLineHeadIndent = bodyParagraph.headIndent
        following.paragraphSpacingBefore = 0
        text.addAttribute(.paragraphStyle, value: following, range: NSRange(location: split + 1, length: paraEnd + 1 - (split + 1)))
        return (split, 1)
    }

    /// 在下沉字旁边各行的行首插入透明占位，并用同样的宽度试排整段，确认每个占位都正好落在行首；
    /// 对不上就撤回、返回 nil（由调用方退回拆段做法）
    private static func insertSpacers(in text: NSMutableAttributedString, restStart: Int, lineStarts: [Int], paraStart: Int, paraEnd: Int,
                                      capWidth: CGFloat, lineWidth: CGFloat, bodyParagraph: NSParagraphStyle) -> (at: Int, count: Int)? {
        guard !lineStarts.isEmpty, lineWidth > 40 else { return nil }
        let original = text.attributedSubstring(from: NSRange(location: paraStart, length: paraEnd - paraStart))
        // 整段一个段落样式：首行不再缩进（缩进的空白已隐藏、下沉字在最左边）
        let whole = bodyParagraph.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
        whole.firstLineHeadIndent = bodyParagraph.headIndent
        text.addAttribute(.paragraphStyle, value: whole, range: NSRange(location: paraStart, length: paraEnd - paraStart))
        // 从后往前插，前面的位置不变
        var positions: [Int] = []
        for start in lineStarts.reversed() {
            let at = restStart + start
            guard at > paraStart, at < paraEnd + positions.count else { continue }
            var attrs = text.attributes(at: at, effectiveRange: nil)
            attrs.removeValue(forKey: .readerImagePath)
            attrs.removeValue(forKey: .readerImageFitSize)
            attrs.removeValue(forKey: .readerImageAnchorTop)
            attrs.removeValue(forKey: .readerTitleCard)
            attrs.removeValue(forKey: .kern)
            attrs.removeValue(forKey: .underlineStyle)
            attrs[.foregroundColor] = UIColor.clear
            attrs[NSAttributedString.Key(kCTForegroundColorAttributeName as String)] = UIColor.clear.cgColor
            guard let delegate = ImageRun.delegate(width: capWidth, height: 1) else { return undo(text, original, paraStart, inserted: positions.count) }
            attrs[NSAttributedString.Key(kCTRunDelegateAttributeName as String)] = delegate
            text.insert(NSAttributedString(string: "\u{FFFC}", attributes: attrs), at: at)
            positions.append(at)
        }
        guard positions.count == lineStarts.count else { return undo(text, original, paraStart, inserted: positions.count) }
        // 试排：每个占位都必须是一行的第一个字
        let newEnd = paraEnd + positions.count
        let paragraph = text.attributedSubstring(from: NSRange(location: paraStart, length: newEnd - paraStart))
        let typesetter = CTTypesetterCreateWithAttributedString(paragraph as CFAttributedString)
        var starts = Set<Int>()
        var cursor = 0
        var guardCount = 0
        while cursor < paragraph.length, guardCount < 400 {
            guardCount += 1
            let count = CTTypesetterSuggestLineBreak(typesetter, cursor, Double(lineWidth))
            if count <= 0 { break }
            cursor += count
            starts.insert(cursor)
        }
        // 插完以后第 k 个占位（按位置从前往后）在 restStart + 行起点 + k（前面每插一个，后面的都往后挪一位）
        let sortedStarts = lineStarts.sorted()
        let finalPositions = sortedStarts.enumerated().map { restStart + $0.element + $0.offset }
        let expected = finalPositions.map { $0 - paraStart }
        guard expected.allSatisfy({ starts.contains($0) }) else { return undo(text, original, paraStart, inserted: positions.count) }
        return (finalPositions.first ?? restStart, positions.count)
    }

    /// 撤回占位：整段换回原来的样子
    private static func undo(_ text: NSMutableAttributedString, _ original: NSAttributedString, _ paraStart: Int,
                             inserted: Int) -> (at: Int, count: Int)? {
        text.replaceCharacters(in: NSRange(location: paraStart, length: original.length + inserted), with: original)
        return nil
    }
}
