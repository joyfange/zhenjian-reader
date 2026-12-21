import UIKit
import CoreText

// MARK: - 标题样式（新版）：整体容器 / 章节序号 / 章名 / 头图，各自可调常规、边框、边距和自定义 CSS。
// 文字部分生成一小段带 CSS 的 XHTML，交给 EPUB 排版引擎排（背景、边框、圆角、内外边距、描边、阴影都由引擎画）；
// 头图沿用章节头图的处理（裁切、亮度、蒙版、贴顶出血），可以压在标题上。

/// 颜色：固定颜色，或跟随阅读主题的颜色（文字色、背景色、强调色……），带透明度
struct TitleColor: Codable, Hashable {
    /// nil 固定颜色；text 文字色 · background 背景色 · accent 强调色 · role 角色颜色 · muted 次要色 · transparent 透明
    var token: String?
    /// RRGGBB
    var hex = "000000"
    var alpha = 1.0

    static func fixed(_ hex: String, _ alpha: Double = 1) -> TitleColor { TitleColor(token: nil, hex: hex, alpha: alpha) }
    static func theme(_ token: String, _ alpha: Double = 1) -> TitleColor { TitleColor(token: token, hex: "000000", alpha: alpha) }

    static let tokens: [(id: String, name: String)] = [
        ("transparent", "透明"), ("text", "文字色"), ("background", "背景色"),
        ("accent", "强调色"), ("role", "角色颜色"), ("muted", "次要色"),
    ]

    func resolve(_ palette: TitleColorPalette) -> UIColor {
        let base: UIColor
        switch token {
        case "transparent": return UIColor(red: 0, green: 0, blue: 0, alpha: 0)
        case "text": base = palette.text
        case "background": base = palette.background
        case "accent": base = palette.accent
        case "role": base = palette.role
        case "muted": base = palette.muted
        default: base = UIColor(readerHex: hex) ?? .black
        }
        var a: CGFloat = 0
        base.getRed(nil, green: nil, blue: nil, alpha: &a)
        return base.withAlphaComponent(min(max(CGFloat(alpha), 0), 1) * a)
    }

    /// 显示用：#AARRGGBB（主题色显示名称）
    func label(_ palette: TitleColorPalette) -> String {
        if let token, let name = Self.tokens.first(where: { $0.id == token })?.name {
            return alpha < 0.999 ? "\(name) \(Int((alpha * 100).rounded()))%" : name
        }
        return "#" + String(format: "%02X", Int((min(max(alpha, 0), 1) * 255).rounded())) + hex.uppercased()
    }
}

/// 主题色的实际值（随阅读主题变化）
struct TitleColorPalette {
    var text: UIColor
    var background: UIColor
    var accent: UIColor
    var role: UIColor
    var muted: UIColor

    init(style: LayoutStyle) {
        text = style.palette.textColor
        background = style.palette.backgroundColor
        let dark = style.palette.isDark
        accent = Self.appAccent(dark: dark)
        role = UIColor(readerHex: dark ? "E08A6B" : "B5523B") ?? text
        muted = text.withAlphaComponent(0.5)
    }

    /// App 主题的强调色（读存档，不依赖主线程）
    static func appAccent(dark: Bool) -> UIColor {
        if let data = UserDefaults.standard.data(forKey: AppThemeStore.storageKey),
           let theme = try? JSONDecoder().decode(AppTheme.self, from: data),
           let color = UIColor(readerHex: dark ? theme.dark.accent : theme.light.accent) {
            // 经典主题的强调色是黑 / 白：标题里改用朱红，免得和文字一样
            var s: CGFloat = 0
            color.getHue(nil, saturation: &s, brightness: nil, alpha: nil)
            if s > 0.15 { return color }
        }
        return UIColor(readerHex: dark ? "E5735A" : "C0392B") ?? .red
    }
}

/// 一个部分（整体容器 / 章节序号 / 章名）的样式
struct TitleBox: Codable, Hashable {
    var textColor: TitleColor?
    var backgroundColor: TitleColor?
    /// 背景图（标题资源里的文件名）
    var backgroundImage: String?
    /// 图片用法：0 作为背景 · 1 显示成图片（隐藏文字，原文不变）
    var imageUsage = 0
    /// 背景图片适配：0 自定义 · 1 拉伸填充 · 2 居中裁剪 · 3 完整显示 · 4 9-Slice 拉伸
    var imageFit = 0
    /// 装饰样式：0 无装饰 · 1 单实线 · 2 波浪线 · 3 虚线 · 4 点线 · 5 双实线 · 6 荧光 · 7 删除线
    var decoration = 0
    /// 字体：空 = 默认（跟随标题字体设置）· system 系统 · serif 宋体 · 其余为导入字体的 PostScript 名
    var font = ""
    /// 对齐：0 默认 · 1 左对齐 · 2 居中 · 3 右对齐 · 4 两端对齐
    var align = 0
    var italic = false
    /// 字号（px，0 = 默认）
    var fontSize = 0.0
    /// 字重 1–9（0 = 默认）
    var weight = 0.0
    /// 加粗等级 0–9（描边加粗）
    var bold = 0.0
    /// 字间距（px）
    var letterSpacing = 0.0
    var strokeWidth = 0.0
    var strokeColor: TitleColor?
    var shadowStrength = 0.0
    var shadowColor: TitleColor?
    var borderWidth = 0.0
    var borderRadius = 0.0
    var borderColor: TitleColor?
    /// 段落缩进（字数），-1 = 默认
    var indent = -1
    /// 内边距、外边距：左 右 上 下（px）
    var padding = [0.0, 0.0, 0.0, 0.0]
    var margin = [0.0, 0.0, 0.0, 0.0]
    /// 自定义 CSS（声明，写在这个部分的规则里）
    var css = ""

    init() {}

    private enum CodingKeys: String, CodingKey {
        case textColor, backgroundColor, backgroundImage, imageUsage, imageFit, decoration, font, align, italic, fontSize,
             weight, bold, letterSpacing, strokeWidth, strokeColor, shadowStrength, shadowColor, borderWidth, borderRadius,
             borderColor, indent, padding, margin, css
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        textColor = v(.textColor, nil); backgroundColor = v(.backgroundColor, nil); backgroundImage = v(.backgroundImage, nil)
        imageUsage = v(.imageUsage, 0); imageFit = v(.imageFit, 0); decoration = v(.decoration, 0); font = v(.font, "")
        align = v(.align, 0); italic = v(.italic, false); fontSize = v(.fontSize, 0); weight = v(.weight, 0); bold = v(.bold, 0)
        letterSpacing = v(.letterSpacing, 0); strokeWidth = v(.strokeWidth, 0); strokeColor = v(.strokeColor, nil)
        shadowStrength = v(.shadowStrength, 0); shadowColor = v(.shadowColor, nil); borderWidth = v(.borderWidth, 0)
        borderRadius = v(.borderRadius, 0); borderColor = v(.borderColor, nil); indent = v(.indent, -1)
        padding = v(.padding, [0, 0, 0, 0]); margin = v(.margin, [0, 0, 0, 0]); css = v(.css, "")
        if padding.count != 4 { padding = [0, 0, 0, 0] }
        if margin.count != 4 { margin = [0, 0, 0, 0] }
    }

    static let decorations = ["无装饰", "单实线", "波浪线", "虚线", "点线", "双实线", "荧光", "删除线"]
    static let aligns = ["默认", "左对齐", "居中", "右对齐", "两端对齐"]
    static let imageFits = ["自定义", "拉伸填充", "居中裁剪", "完整显示", "9-Slice 拉伸"]
    static let imageUsages = ["作为背景", "显示成图片（隐藏文字，原文不变）"]
}

/// 头图
struct TitleHeader: Codable, Hashable {
    var enabled = false
    /// 图组（标题资源里的文件名）
    var images: [String] = []
    /// 打勾的那张（固定取图时每章都用它）
    var selected = 0
    /// 取图方式：0 固定 · 1 按章轮换 · 2 随机
    var mode = 0
    /// 蒙版：0 无 · 1 底部渐隐 · 2 上下渐隐 · 3 四周渐隐 · 4 撕纸下边 · 5 撕纸上下 · 6 笔刷下边 · 7 云边 · 8 波浪下边
    var mask = 0
    /// 图片比例：0 2:1 · 1 7:4 · 2 16:9 · 3 3:2
    var ratio = 3
    /// 裁切位置：0 靠上 · 1 居中 · 2 靠下
    var crop = 2
    /// 标题位置：0 在图下方 · 1 压在图上
    var titlePosition = 1
    /// 贴顶出血：头图贴到屏幕顶边和左右两边，这一页不显示页眉
    var bleed = false
    /// 宽度（%）
    var width = 100.0
    /// 最大高度（占页面高度的 %）
    var maxHeight = 50.0
    /// 压图（px）：标题压在图上的深度
    var overlap = 20.0
    /// 图片亮度 -50…50
    var brightness = 0.0
    /// 跳过已有头图的章节（章首本来就有图时，不再加头图）
    var skipExisting = true

    init() {}

    private enum CodingKeys: String, CodingKey {
        case enabled, images, selected, mode, mask, ratio, crop, titlePosition, bleed, width, maxHeight, overlap, brightness, skipExisting
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        enabled = v(.enabled, false); images = v(.images, []); selected = v(.selected, 0); mode = v(.mode, 0)
        mask = v(.mask, 0); ratio = v(.ratio, 3); crop = v(.crop, 2); titlePosition = v(.titlePosition, 1)
        bleed = v(.bleed, false); width = v(.width, 100); maxHeight = v(.maxHeight, 50); overlap = v(.overlap, 20)
        brightness = v(.brightness, 0); skipExisting = v(.skipExisting, true)
    }

    static let modes = ["固定", "按章轮换", "随机"]
    static let modeHints = ["每一章都用同一张图", "按章节顺序轮流用图组里的图", "每章随机用一张（同一章固定不变）"]
    static let masks = ["无", "底部渐隐", "上下渐隐", "四周渐隐", "撕纸下边", "撕纸上下", "笔刷下边", "云边", "波浪下边"]
    static let ratios = ["2:1", "7:4", "16:9", "3:2"]
    static let ratioValues: [Double] = [2, 7.0 / 4, 16.0 / 9, 1.5]
    static let crops = ["靠上", "居中", "靠下"]
    static let titlePositions = ["在图下方", "压在图上"]
}

/// 一套标题样式
struct TitleStyleV2: Codable, Hashable, Identifiable {
    var id = UUID().uuidString
    var name = ""
    /// 标题类型：0 单行标题 · 1 双行标题（序号在上）· 2 双行标题（章名在上）
    var type = 0
    /// 所属分组（空 = 默认）
    var group = ""
    var box = TitleBox()
    var number = TitleBox()
    var title = TitleBox()
    var header = TitleHeader()
    /// 章名前加头图的小圆头像（头图卡片：在「头图」里换图，卡片上的头像跟着换）
    var avatar = false

    init() {}

    private enum CodingKeys: String, CodingKey { case id, name, type, group, box, number, title, header, avatar }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        id = v(.id, UUID().uuidString); name = v(.name, ""); type = v(.type, 0); group = v(.group, "")
        box = v(.box, TitleBox()); number = v(.number, TitleBox()); title = v(.title, TitleBox()); header = v(.header, TitleHeader())
        avatar = v(.avatar, false)
    }

    static let types = ["单行标题", "双行标题（序号在上）", "双行标题（章名在上）"]

    var displayName: String { name.isEmpty ? "未命名样式" : name }
    var hasHeader: Bool { header.enabled && !header.images.isEmpty }
}

// MARK: - CSS 生成

enum TitleCSS {
    enum Part { case box, number, title }

    static func hex(_ color: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        func c(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X%02X", c(r), c(g), c(b), c(a))
    }

    /// 动态颜色占位：{textColor} {backgroundColor} {primaryColor} {accentColor} {mutedColor} {roleColor}，可加 |a:0.15
    static func substitute(_ css: String, palette: TitleColorPalette) -> String {
        guard css.contains("{") else { return css }
        let map: [String: UIColor] = [
            "textColor": palette.text, "backgroundColor": palette.background, "primaryColor": palette.accent,
            "accentColor": palette.accent, "mutedColor": palette.muted, "roleColor": palette.role,
        ]
        guard let regex = try? NSRegularExpression(pattern: "\\{(\\w+)(?:\\|a:([0-9.]+))?\\}") else { return css }
        let ns = css as NSString
        var result = ""
        var last = 0
        for match in regex.matches(in: css, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            let name = ns.substring(with: match.range(at: 1))
            if var color = map[name] {
                if match.range(at: 2).location != NSNotFound, let alpha = Double(ns.substring(with: match.range(at: 2))) {
                    color = color.withAlphaComponent(CGFloat(min(max(alpha, 0), 1)))
                }
                result += hex(color)
            } else {
                result += ns.substring(with: match.range)
            }
            last = NSMaxRange(match.range)
        }
        result += ns.substring(from: last)
        return result
    }

    static func fontFamily(_ font: String) -> String? {
        switch font {
        case "": return nil
        case "system": return "PingFangSC-Regular"
        case "serif": return "STSongti-SC-Regular"
        default: return font
        }
    }

    /// 一个部分的 CSS 声明
    /// gapBelow：双行标题里排在上面的那一行，下面留出行距
    static func declarations(_ box: TitleBox, part: Part, palette: TitleColorPalette, defaults: TitleDefaults,
                             gapBelow: Bool = false) -> String {
        var lines: [String] = []
        let text = box.textColor?.resolve(palette)
        if let text { lines.append("color: \(hex(text))") }
        else if part == .number { lines.append("color: \(hex(palette.text.withAlphaComponent(0.55)))") }
        if let background = box.backgroundColor?.resolve(palette) { lines.append("background-color: \(hex(background))") }
        if let image = box.backgroundImage, box.imageUsage == 0 {
            lines.append("background-image: url(\"../\(image)\")")
            switch box.imageFit {
            case 1: lines.append("background-size: 100% 100%")
            case 3: lines.append("background-size: contain")
            case 4: lines.append("border-image: url(\"../\(image)\")")
            default: lines.append("background-size: cover")
            }
        }
        if part != .box {
            let size = box.fontSize > 0 ? "\(box.fontSize)px" : (part == .number ? defaults.numberSize : defaults.titleSize)
            lines.append("font-size: \(size)")
            if box.weight > 0 { lines.append("font-weight: \(Int(box.weight.rounded()) * 100)") }
            else if part == .title, defaults.titleBold { lines.append("font-weight: bold") }
            else { lines.append("font-weight: normal") }
        }
        if let family = fontFamily(box.font) ?? (part == .box ? nil : defaults.fontFamily) {
            lines.append("font-family: \"\(family)\"")
        }
        if box.bold > 0 { lines.append("-zj-font-bold: \(Int(box.bold.rounded()))") }
        if box.italic { lines.append("font-style: italic") }
        switch box.align {
        case 1: lines.append("text-align: left")
        case 2: lines.append("text-align: center")
        case 3: lines.append("text-align: right")
        case 4: lines.append("text-align: justify")
        default: if part == .box { lines.append("text-align: \(defaults.align)") }
        }
        if box.letterSpacing != 0 { lines.append("letter-spacing: \(box.letterSpacing)px") }
        if box.strokeWidth > 0 {
            let color = box.strokeColor?.resolve(palette) ?? text ?? palette.text
            lines.append("-webkit-text-stroke: \(box.strokeWidth)px \(hex(color))")
        }
        if box.shadowStrength > 0 {
            let color = box.shadowColor?.resolve(palette) ?? UIColor.black.withAlphaComponent(0.35)
            let s = box.shadowStrength
            lines.append("text-shadow: \(s * 0.5)px \(s * 0.5)px \(s)px \(hex(color))")
        }
        if box.borderWidth > 0 {
            let color = box.borderColor?.resolve(palette) ?? palette.text.withAlphaComponent(0.4)
            lines.append("border: \(box.borderWidth)px solid \(hex(color))")
        }
        if box.borderRadius > 0 { lines.append("border-radius: \(box.borderRadius)px") }
        let p = box.padding, m = box.margin
        if p.contains(where: { $0 != 0 }) { lines.append("padding: \(p[2])px \(p[1])px \(p[3])px \(p[0])px") }
        let marginTop = m[2] + (part == .box ? defaults.boxTop : 0)
        let marginBottom = m[3] + (part == .box ? defaults.boxBottom : (gapBelow ? defaults.numberGap : 0))
        lines.append("margin: \(marginTop)px \(m[1])px \(marginBottom)px \(m[0])px")
        lines.append("text-indent: \(box.indent >= 0 ? box.indent : 0)em")
        return lines.joined(separator: "; ")
    }

    /// 文字本身的装饰（装在 span 上，线条跟着字走）
    static func textDecoration(_ box: TitleBox, palette: TitleColorPalette) -> String {
        let color = hex(box.textColor?.resolve(palette) ?? palette.accent)
        switch box.decoration {
        case 1: return "text-decoration: underline \(color)"
        case 2: return "text-decoration: underline wavy \(color)"
        case 3: return "text-decoration: underline dashed \(color)"
        case 4: return "text-decoration: underline dotted \(color)"
        case 5: return "text-decoration: underline double \(color)"
        case 6: return "background-color: \(hex(palette.accent.withAlphaComponent(0.22))); padding: 0 0.15em; border-radius: 0.15em"
        case 7: return "text-decoration: line-through \(color)"
        default: return ""
        }
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// 没有单独设置时的默认值（来自阅读设置的「标题」）
struct TitleDefaults {
    var titleSize: String
    var numberSize: String
    var titleBold: Bool
    var align: String
    var fontFamily: String?
    var boxTop: Double
    var boxBottom: Double
    var numberGap: Double

    init(style: LayoutStyle) {
        let base = max(style.fontSize, 1)
        titleSize = String(format: "%.3fem", (base + style.titleSizeDelta) / base)
        numberSize = "0.8em"
        titleBold = style.titleBold
        align = "center"
        fontFamily = nil
        boxTop = 8
        boxBottom = 28
        numberGap = 6
    }
}

// MARK: - 渲染

enum TitleStyleRenderer {
    private static var renderDirectory: URL {
        ReaderTitleStyleStore.assetDirectory.appendingPathComponent(".render", isDirectory: true)
    }

    /// 一章的标题块（不以换行结尾）。includeHeader：要不要加头图（章首已有插图且勾了跳过时传 false）
    static func block(title: String, style v2: TitleStyleV2, layout: LayoutStyle, width: CGFloat, regex: String,
                      chapterIndex: Int, includeHeader: Bool = true) -> NSAttributedString {
        let output = NSMutableAttributedString()
        if includeHeader, v2.hasHeader, !layout.vertical {
            output.append(headerPiece(title: title, style: v2, layout: layout, width: width, chapterIndex: chapterIndex))
        }
        let text = textBlock(title: title, style: v2, layout: layout, width: width, regex: regex)
        if text.length > 0 {
            let offset = output.length
            shiftDecorations(in: text, by: offset)
            output.append(text)
        }
        return output
    }

    /// 文字部分：生成 XHTML 交给排版引擎
    static func textBlock(title: String, style v2: TitleStyleV2, layout: LayoutStyle, width: CGFloat, regex: String) -> NSAttributedString {
        let palette = TitleColorPalette(style: layout)
        let defaults = TitleDefaults(style: layout)
        let parts = ReaderTitleRenderer.split(title, regex: regex)
        func block(_ box: TitleBox, _ part: TitleCSS.Part, _ text: String, cls: String) -> String {
            if let image = box.backgroundImage, box.imageUsage == 1 {
                return "<div class=\"\(cls)\"><img src=\"../\(TitleCSS.escape(image))\" style=\"width:100%\"/></div>"
            }
            let decoration = TitleCSS.textDecoration(box, palette: palette)
            let span = decoration.isEmpty ? TitleCSS.escape(text)
                : "<span style=\"\(decoration)\">\(TitleCSS.escape(text))</span>"
            return "<p class=\"\(cls)\">\(span)</p>"
        }
        var body = ""
        switch v2.type {
        case 1 where !parts.number.isEmpty:
            body = block(v2.number, .number, parts.number, cls: "zt-num") + block(v2.title, .title, parts.name.isEmpty ? title : parts.name, cls: "zt-name")
        case 2 where !parts.number.isEmpty:
            body = block(v2.title, .title, parts.name.isEmpty ? title : parts.name, cls: "zt-name") + block(v2.number, .number, parts.number, cls: "zt-num")
        default:
            body = block(v2.title, .title, title, cls: "zt-name")
        }
        // 「width: fit-content」：按文字宽度估算左右外边距，盒子只包住文字
        func fitted(_ box: TitleBox, _ text: String, _ part: TitleCSS.Part, extra: CGFloat = 0) -> TitleBox {
            guard box.css.contains("fit-content") else { return box }
            var copy = box
            let base = CGFloat(layout.fontSize)
            let size: CGFloat
            if box.fontSize > 0 { size = CGFloat(box.fontSize) * base / 16 }
            else if part == .number { size = base * 0.8 }
            else { size = base + CGFloat(layout.titleSizeDelta) }
            let font = UIFont.systemFont(ofSize: size, weight: box.weight >= 6 || (box.weight == 0 && layout.titleBold) ? .semibold : .regular)
            let measured = (text as NSString).size(withAttributes: [.font: font, .kern: CGFloat(box.letterSpacing) * base / 16]).width
            let inner = measured + extra + CGFloat(box.padding[0] + box.padding[1]) * base / 16
                + CGFloat(box.borderWidth * 2) * base / 16 + 4
            let free = max(width - inner, 0) * 16 / base
            switch box.align == 0 ? 2 : box.align {
            case 1: copy.margin[1] += Double(free)
            case 3: copy.margin[0] += Double(free)
            default:
                copy.margin[0] += Double(free / 2)
                copy.margin[1] += Double(free / 2)
            }
            copy.css = copy.css.replacingOccurrences(of: "fit-content", with: "auto")
            return copy
        }
        let nameText = v2.type == 0 || parts.number.isEmpty ? title : (parts.name.isEmpty ? title : parts.name)
        let avatarSize = avatarDiameter(v2, layout: layout)
        let fittedTitle = fitted(v2.title, nameText, .title, extra: v2.avatar ? avatarSize + 6 : 0)
        let fittedNumber = fitted(v2.number, parts.number, .number)
        let numberOnTop = v2.type == 1
        let nameOnTop = v2.type == 2
        let css = """
        .zt-box { \(TitleCSS.declarations(v2.box, part: .box, palette: palette, defaults: defaults)); \(TitleCSS.substitute(v2.box.css, palette: palette)) }
        .zt-num { \(TitleCSS.declarations(fittedNumber, part: .number, palette: palette, defaults: defaults, gapBelow: numberOnTop)); \(TitleCSS.substitute(fittedNumber.css, palette: palette)) }
        .zt-name { \(TitleCSS.declarations(fittedTitle, part: .title, palette: palette, defaults: defaults, gapBelow: nameOnTop)); \(TitleCSS.substitute(fittedTitle.css, palette: palette)) }
        """
        let containerImage: String
        if let image = v2.box.backgroundImage, v2.box.imageUsage == 1 {
            containerImage = "<img src=\"../\(TitleCSS.escape(image))\" style=\"width:100%\"/>"
        } else {
            containerImage = ""
        }
        let html = """
        <?xml version="1.0" encoding="utf-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml"><head><style>
        \(css.replacingOccurrences(of: "<", with: ""))
        </style></head><body><div class="zt-box">\(containerImage.isEmpty ? body : containerImage)</div></body></html>
        """
        guard let url = write(html) else { return NSAttributedString() }
        var copy = layout
        copy.publisherStyles = true
        let size = CGSize(width: max(width, 40), height: 4000)
        let converted = HTMLAttributedConverter.convert(fileURL: url, style: copy, maxImageSize: size, titleMode: true)
        guard v2.avatar, let avatar = avatarImage(v2, diameter: avatarSize) else { return converted.text }
        // 头像：插在章名前面（行内小图，跟着头图换）
        let text = NSMutableAttributedString(attributedString: converted.text)
        let location = (text.string as NSString).range(of: nameText).location
        guard location != NSNotFound else { return text }
        var attributes = text.attributes(at: location, effectiveRange: nil)
        let font = (attributes[.font] as? UIFont) ?? UIFont.systemFont(ofSize: avatarSize)
        let path = TitleImageFiles.path(for: avatar, key: "avatar-\(v2.header.images.first ?? "")-\(v2.header.selected)-\(Int(avatarSize))")
        let advance = ("一" as NSString).size(withAttributes: [.font: font]).width
        var piece = attributes
        piece[.readerImagePath] = path
        piece[.readerImageFitSize] = NSValue(cgSize: avatar.size)
        piece[.kern] = avatar.size.width - advance + 6
        piece[.foregroundColor] = UIColor.clear
        piece[NSAttributedString.Key(kCTForegroundColorAttributeName as String)] = UIColor.clear.cgColor
        piece.removeValue(forKey: .underlineStyle)
        piece.removeValue(forKey: .readerStrike)
        piece.removeValue(forKey: .strokeWidth)
        attributes.removeValue(forKey: .readerImagePath)
        text.insert(NSAttributedString(string: "一", attributes: piece), at: location)
        return text
    }

    static func avatarDiameter(_ v2: TitleStyleV2, layout: LayoutStyle) -> CGFloat {
        let base = CGFloat(layout.fontSize)
        let size = v2.title.fontSize > 0 ? CGFloat(v2.title.fontSize) * base / 16 : base + CGFloat(layout.titleSizeDelta)
        return max(size * 1.25, 14)
    }

    /// 头图的小圆头像（取打勾的那张，居中裁成圆形，带细白边）
    static func avatarImage(_ v2: TitleStyleV2, diameter: CGFloat) -> UIImage? {
        let images = v2.header.images
        guard !images.isEmpty else { return nil }
        let name = images[min(max(v2.header.selected, 0), images.count - 1)]
        guard let source = ReaderTitleStyleStore.assetImage(name) else { return nil }
        let size = CGSize(width: diameter, height: diameter)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let rect = CGRect(origin: .zero, size: size)
            UIBezierPath(ovalIn: rect).addClip()
            let scale = max(diameter / max(source.size.width, 1), diameter / max(source.size.height, 1)) * 1.35
            let drawn = CGSize(width: source.size.width * scale, height: source.size.height * scale)
            source.draw(in: CGRect(x: (diameter - drawn.width) / 2, y: (diameter - drawn.height) * 0.7,
                                   width: drawn.width, height: drawn.height))
            UIColor.white.withAlphaComponent(0.9).setStroke()
            let ring = UIBezierPath(ovalIn: rect.insetBy(dx: 0.75, dy: 0.75))
            ring.lineWidth = 1.5
            ring.stroke()
        }
    }

    private static func write(_ html: String) -> URL? {
        let directory = renderDirectory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var hash: UInt64 = 1469598103934665603
        for byte in html.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        let url = directory.appendingPathComponent(String(hash, radix: 36) + ".xhtml")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        do {
            try html.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    /// 头图：沿用章节头图的绘制（裁切、亮度、蒙版、贴顶出血）
    static func headerPiece(title: String, style v2: TitleStyleV2, layout: LayoutStyle, width: CGFloat,
                            chapterIndex: Int) -> NSAttributedString {
        let header = v2.header
        guard !header.images.isEmpty else { return NSAttributedString() }
        let textWidth = max(width, 120)
        let ratio = TitleHeader.ratioValues[min(max(header.ratio, 0), TitleHeader.ratioValues.count - 1)]
        let imageWidth = header.bleed ? textWidth : textWidth * CGFloat(min(max(header.width, 20), 100) / 100)
        let pageHeight = max(UIScreen.main.bounds.height - 120, 300)
        let height = min(imageWidth / CGFloat(ratio), pageHeight * CGFloat(min(max(header.maxHeight, 10), 100) / 100))
        var design = TitleDesign()
        design.headerEnabled = true
        if header.mode == 0 {
            design.headerImages = [header.images[min(max(header.selected, 0), header.images.count - 1)]]
        } else {
            design.headerImages = header.images
        }
        design.headerMode = header.mode
        design.headerHeight = Double(height)
        design.headerCrop = header.crop
        design.headerBrightness = 1 + header.brightness / 100
        design.headerWidth = header.bleed ? 1 : min(max(header.width, 20), 100) / 100
        design.headerSkipExisting = header.skipExisting
        design.headerFade = header.mask
        design.headerBleed = header.bleed
        design.headerCorner = 0
        let overlap = header.titlePosition == 1 ? CGFloat(min(max(header.overlap, 0), Double(height) * 0.8)) : 0
        design.headerGap = header.titlePosition == 1 ? 0 : 12
        var template = design.template
        template.elements = template.elements.filter { $0.id == "td-header" }
        template.topSpacing = 0
        template.bottomSpacing = 0
        guard let config = layout.titleStyle else { return NSAttributedString() }
        let context = ReaderTitleRenderContext(
            config: config, template: template, fontSize: CGFloat(layout.fontSize), foreground: layout.palette.textColor,
            readingFont: { size, weight in layout.font(size: Double(size), weight: weight) },
            forEngine: true, vertical: false, maxWidth: textWidth, chapterIndex: chapterIndex)
        let piece = NSMutableAttributedString(attributedString: ReaderTitleRenderer.attributedTitle(title, context: context))
        guard overlap > 0.5, piece.length > 0 else { return piece }
        // 压图：占位行矮一截（图片高度减去压图），图片顶边对齐、多出来的压到标题上
        let full = NSRange(location: 0, length: piece.length)
        piece.enumerateAttribute(.readerImageFitSize, in: full) { value, range, _ in
            guard let size = (value as? NSValue)?.cgSizeValue else { return }
            let lineHeight = max(size.height - overlap, 8)
            let font = UIFont.systemFont(ofSize: max(8, min(lineHeight / 1.15, 240)))
            let advance = ("一" as NSString).size(withAttributes: [.font: font]).width
            piece.addAttributes([.font: font, .kern: size.width - advance,
                                 .readerImageAnchorTop: NSNumber(value: true)], range: range)
            let after = NSMaxRange(range)
            if after < piece.length {
                piece.addAttribute(.font, value: font, range: NSRange(location: after, length: 1))
            }
        }
        return piece
    }

    /// 富文本里块装饰（背景、边框）的位置整体挪动 delta（插进别的文本之后用）
    static func shiftDecorations(in text: NSAttributedString, by delta: Int) {
        guard delta != 0, text.length > 0 else { return }
        var seen = Set<ObjectIdentifier>()
        text.enumerateAttribute(.readerBlockDecorations, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            guard let stack = value as? [BlockDecoration] else { return }
            for decoration in stack where !seen.contains(ObjectIdentifier(decoration)) {
                seen.insert(ObjectIdentifier(decoration))
                decoration.start += delta
                if decoration.end != Int.max { decoration.end += delta }
            }
        }
    }

    /// 替换章首标题后：原文里在替换位置之后的块装饰跟着挪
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

// MARK: - 头图蒙版（不规则边缘）

enum HeaderMasks {
    /// 固定种子的伪随机数：同一张图每次擦出的边一样
    private struct Seeded {
        var state: UInt64
        mutating func next() -> CGFloat {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((state >> 33) % 10_000) / 10_000
        }
    }

    /// 在图片上擦出不规则边缘（4 撕纸下边 · 5 撕纸上下 · 6 笔刷下边 · 7 云边 · 8 波浪下边）
    static func erase(mode: Int, size: CGSize, context cg: CGContext) {
        cg.saveGState()
        cg.setBlendMode(.destinationOut)
        cg.setFillColor(UIColor.black.cgColor)
        switch mode {
        case 4:
            cg.addPath(torn(size: size, top: false))
        case 5:
            cg.addPath(torn(size: size, top: false))
            cg.addPath(torn(size: size, top: true))
        case 6:
            cg.addPath(brush(size: size))
        case 7:
            cg.addPath(cloud(size: size))
        case 8:
            cg.addPath(wave(size: size))
        default:
            break
        }
        cg.fillPath()
        cg.restoreGState()
    }

    private static func torn(size: CGSize, top: Bool) -> CGPath {
        var random = Seeded(state: top ? 7 : 3)
        let band = max(size.height * 0.07, 6)
        let path = CGMutablePath()
        let base = top ? 0 : size.height
        path.move(to: CGPoint(x: 0, y: base))
        var x: CGFloat = 0
        while x < size.width {
            let depth = band * (0.25 + random.next() * 0.75)
            path.addLine(to: CGPoint(x: x, y: top ? depth : size.height - depth))
            x += 3 + random.next() * 9
        }
        path.addLine(to: CGPoint(x: size.width, y: top ? band * 0.5 : size.height - band * 0.5))
        path.addLine(to: CGPoint(x: size.width, y: base))
        path.closeSubpath()
        return path
    }

    private static func brush(size: CGSize) -> CGPath {
        var random = Seeded(state: 11)
        let band = max(size.height * 0.16, 10)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: size.height))
        var x: CGFloat = 0
        while x <= size.width {
            // 笔刷：大起伏 + 细碎毛刺
            let wave = sin(x / max(size.width, 1) * .pi * 3) * 0.3 + 0.5
            let depth = band * (wave * 0.7 + random.next() * 0.3)
            path.addLine(to: CGPoint(x: x, y: size.height - depth))
            if random.next() > 0.82 {
                path.addLine(to: CGPoint(x: x + 1, y: size.height - depth - band * 0.35 * random.next()))
            }
            x += 2 + random.next() * 4
        }
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.closeSubpath()
        return path
    }

    private static func cloud(size: CGSize) -> CGPath {
        var random = Seeded(state: 5)
        let path = CGMutablePath()
        let base = size.height * 0.94
        path.addRect(CGRect(x: 0, y: base, width: size.width, height: size.height - base))
        var x: CGFloat = 0
        while x < size.width + 10 {
            let radius = size.height * (0.03 + random.next() * 0.04)
            path.addEllipse(in: CGRect(x: x - radius, y: base - radius * 0.6, width: radius * 2, height: radius * 2))
            x += radius * 1.4
        }
        return path
    }

    private static func wave(size: CGSize) -> CGPath {
        let path = CGMutablePath()
        let amplitude = max(size.height * 0.035, 3)
        let base = size.height - amplitude * 2
        path.move(to: CGPoint(x: 0, y: size.height))
        var x: CGFloat = 0
        while x <= size.width {
            path.addLine(to: CGPoint(x: x, y: base + sin(x / max(size.width, 1) * .pi * 8) * amplitude))
            x += 2
        }
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.closeSubpath()
        return path
    }

    /// 选择蒙版时的缩略图
    static func thumbnail(_ mode: Int, size: CGSize = CGSize(width: 96, height: 60)) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { context in
            let rect = CGRect(origin: .zero, size: size)
            UIColor(white: 0.62, alpha: 1).setFill()
            context.fill(rect)
            let cg = context.cgContext
            if mode >= 4 {
                erase(mode: mode, size: size, context: cg)
            } else if mode > 0,
                      let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                                colors: [UIColor(white: 0, alpha: 0).cgColor, UIColor.black.cgColor] as CFArray,
                                                locations: [0, 1]) {
                cg.setBlendMode(.destinationOut)
                let band = size.height * 0.42
                cg.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size.height - band), end: CGPoint(x: 0, y: size.height), options: [])
                if mode >= 2 { cg.drawLinearGradient(gradient, start: CGPoint(x: 0, y: band * 0.7), end: .zero, options: []) }
                if mode >= 3 {
                    let side = size.width * 0.16
                    cg.drawLinearGradient(gradient, start: CGPoint(x: side, y: 0), end: .zero, options: [])
                    cg.drawLinearGradient(gradient, start: CGPoint(x: size.width - side, y: 0), end: CGPoint(x: size.width, y: 0), options: [])
                }
            }
        }
    }
}
