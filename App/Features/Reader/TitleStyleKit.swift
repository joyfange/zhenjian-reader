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

/// 一个部分（整体容器 / 章节序号 / 章名）的样式。全部写在 CSS 里：编辑页的常规、边框、边距都是这段 CSS 的读写界面
struct TitleBox: Codable, Hashable {
    var css = ""
    /// 背景图片用法：0 作为背景 · 1 显示成图片（隐藏文字，原文不变）
    var imageUsage = 0

    init(css: String = "", imageUsage: Int = 0) {
        self.css = css
        self.imageUsage = imageUsage
    }

    private enum CodingKeys: String, CodingKey {
        case css, imageUsage
        // 旧版（v0.49.0）的分项字段，读到时并进 CSS
        case textColor, backgroundColor, backgroundImage, imageFit, decoration, font, align, italic, fontSize, weight, bold
        case letterSpacing, strokeWidth, strokeColor, shadowStrength, shadowColor, borderWidth, borderRadius, borderColor
        case indent, padding, margin
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(css, forKey: .css)
        try c.encode(imageUsage, forKey: .imageUsage)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        imageUsage = v(.imageUsage, 0)
        var decls = CSSDecls(v(.css, ""))
        // 旧字段
        func color(_ key: CodingKeys) -> String? { (try? c.decodeIfPresent(TitleColor.self, forKey: key)).flatMap { $0 }.flatMap(TitleCSS.cssColor) }
        var legacy = CSSDecls("")
        if let value = color(.textColor) { legacy["color"] = value }
        if let value = color(.backgroundColor) { legacy["background-color"] = value }
        if let image = v(.backgroundImage, String?.none) { legacy["background-image"] = "url(\"../\(image)\")"; legacy["background-repeat"] = "no-repeat"; legacy["background-size"] = "cover" }
        let size: Double = v(.fontSize, 0); if size > 0 { legacy["font-size"] = TitleCSS.px(size) }
        let weight: Double = v(.weight, 0); if weight > 0 { legacy["font-weight"] = String(Int(weight) * 100) }
        let italic: Bool = v(.italic, false); if italic { legacy["font-style"] = "italic" }
        let spacing: Double = v(.letterSpacing, 0); if spacing != 0 { legacy["letter-spacing"] = TitleCSS.px(spacing) }
        let align: Int = v(.align, 0); if align > 0, align < TitleCSS.alignValues.count { legacy["text-align"] = TitleCSS.alignValues[align] }
        let border: Double = v(.borderWidth, 0)
        if border > 0 { legacy["border-width"] = TitleCSS.px(border); legacy["border-style"] = "solid"; if let value = color(.borderColor) { legacy["border-color"] = value } }
        let radius: Double = v(.borderRadius, 0); if radius > 0 { legacy["border-radius"] = TitleCSS.px(radius) }
        let padding: [Double] = v(.padding, [0, 0, 0, 0])
        if padding.count == 4, padding.contains(where: { $0 != 0 }) {
            legacy["padding"] = [padding[2], padding[1], padding[3], padding[0]].map(TitleCSS.px).joined(separator: " ")
        }
        let margin: [Double] = v(.margin, [0, 0, 0, 0])
        if margin.count == 4, margin.contains(where: { $0 != 0 }) {
            legacy["margin"] = [margin[2], margin[1], margin[3], margin[0]].map(TitleCSS.px).joined(separator: " ")
        }
        for (name, value) in decls.items { legacy[name] = value }
        decls = legacy
        css = decls.text
    }

    static let aligns = ["默认", "左对齐", "居中", "右对齐", "两端对齐"]
    static let decorations = ["无装饰", "下划线", "双下划线", "虚线下划线", "点状下划线", "波浪下划线", "删除线"]
    static let decorationValues = ["", "underline", "underline double", "underline dashed", "underline dotted", "underline wavy", "line-through"]
    static let imageFits = ["自定义", "拉伸填充", "居中裁剪", "完整显示", "9-Slice 拉伸"]
}

/// CSS 声明列表：保持原来的顺序和写法，改一项只动那一项
struct CSSDecls {
    private(set) var items: [(String, String)] = []

    init(_ text: String) {
        var source = text
        while let start = source.range(of: "/*"), let end = source.range(of: "*/", range: start.upperBound..<source.endIndex) {
            source.removeSubrange(start.lowerBound..<end.upperBound)
        }
        var current = ""
        var depth = 0
        var quote: Character?
        func flush() {
            let item = current.trimmingCharacters(in: .whitespacesAndNewlines)
            current = ""
            guard let colon = item.firstIndex(of: ":") else { return }
            let name = item[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = item[item.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !value.isEmpty else { return }
            items.append((name, value))
        }
        for character in source {
            if let q = quote {
                if character == q { quote = nil }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == "(" {
                depth += 1
            } else if character == ")" {
                depth = max(depth - 1, 0)
            } else if character == ";" && depth == 0 {
                flush()
                continue
            }
            current.append(character)
        }
        flush()
    }

    subscript(name: String) -> String? {
        get { items.last { $0.0 == name }?.1 }
        set {
            guard let newValue, !newValue.trimmingCharacters(in: .whitespaces).isEmpty else {
                items.removeAll { $0.0 == name }
                return
            }
            if let index = items.firstIndex(where: { $0.0 == name }) {
                items[index].1 = newValue
                items = items.enumerated().filter { $0.offset == index || $0.element.0 != name }.map { $0.element }
            } else {
                items.append((name, newValue))
            }
        }
    }

    var text: String { items.map { "\($0.0): \($0.1);" }.joined(separator: "\n") }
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

    static let types = ["单行标题", "序号在上", "标题在上"]

    var displayName: String { name.isEmpty ? "未命名样式" : name }
    var hasHeader: Bool { header.enabled && !header.images.isEmpty }
}

// MARK: - CSS 读写

enum TitleCSS {
    enum Part { case box, number, title }

    /// 编辑页里的数值按 1em = 14px 显示
    static let emPx = 14.0

    static let alignValues = ["", "left", "center", "right", "justify"]

    static func hex(_ color: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255), Int(a * 255))
    }

    static func px(_ value: Double) -> String {
        if value == 0 { return "0" }
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? "\(Int(rounded))px" : "\(rounded)px"
    }

    /// 长度换成 px（em 按 14px）
    static func pxValue(_ text: String?) -> Double? {
        guard let token = text?.trimmingCharacters(in: .whitespaces).lowercased(), !token.isEmpty else { return nil }
        if token == "0" { return 0 }
        if token.hasSuffix("px"), let n = Double(token.dropLast(2)) { return n }
        if token.hasSuffix("rem"), let n = Double(token.dropLast(3)) { return n * emPx }
        if token.hasSuffix("em"), let n = Double(token.dropLast(2)) { return n * emPx }
        if token.hasSuffix("pt"), let n = Double(token.dropLast(2)) { return n * 4 / 3 }
        return Double(token)
    }

    static func tokens(_ value: String) -> [String] { CSSStyleSheet.tokens(value) }

    /// 四边（上、右、下、左）：先看简写，再看单边
    static func sides(_ decls: CSSDecls, _ property: String) -> [String] {
        var result = ["0", "0", "0", "0"]
        if let value = decls[property] {
            let t = tokens(value)
            if !t.isEmpty {
                let top = t[0], right = t.count > 1 ? t[1] : top, bottom = t.count > 2 ? t[2] : top, left = t.count > 3 ? t[3] : right
                result = [top, right, bottom, left]
            }
        }
        for (index, side) in ["top", "right", "bottom", "left"].enumerated() {
            if let value = decls["\(property)-\(side)"] { result[index] = value }
        }
        return result
    }

    /// 改一边：有简写就改简写，否则写单边
    static func setSide(_ decls: inout CSSDecls, _ property: String, _ index: Int, _ value: Double) {
        let names = ["top", "right", "bottom", "left"]
        if decls["\(property)-\(names[index])"] != nil || decls[property] == nil {
            if decls[property] == nil {
                var all = ["0", "0", "0", "0"]
                for (i, side) in names.enumerated() { if let v = decls["\(property)-\(side)"] { all[i] = v } }
                all[index] = px(value)
                for side in names { decls["\(property)-\(side)"] = nil }
                decls[property] = all.allSatisfy({ $0 == "0" }) ? nil : compact(all)
                return
            }
            decls["\(property)-\(names[index])"] = px(value)
            return
        }
        var all = sides(decls, property)
        all[index] = px(value)
        decls[property] = compact(all)
    }

    private static func compact(_ all: [String]) -> String {
        if all[0] == all[2] && all[1] == all[3] { return all[0] == all[1] ? all[0] : "\(all[0]) \(all[1])" }
        return all.joined(separator: " ")
    }

    // MARK: 颜色

    static let tokenPlaceholders: [String: String] = [
        "text": "textColor", "background": "backgroundColor", "accent": "primaryColor", "role": "roleColor", "muted": "mutedColor",
    ]

    static func cssColor(_ color: TitleColor) -> String? {
        if color.token == "transparent" { return "transparent" }
        if let token = color.token, let name = tokenPlaceholders[token] {
            return color.alpha < 0.999 ? "{\(name)|a:\(trim(color.alpha))}" : "{\(name)}"
        }
        let c = UIColor(readerHex: color.hex) ?? .black
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: nil)
        return "rgba(\(Int((r * 255).rounded())),\(Int((g * 255).rounded())),\(Int((b * 255).rounded())),\(trim(color.alpha)))"
    }

    private static func trim(_ value: Double) -> String {
        let r = (value * 100).rounded() / 100
        return r == r.rounded() ? String(Int(r)) : String(r)
    }

    /// 从 CSS 值读颜色（占位符读成主题色）
    static func titleColor(_ value: String?) -> TitleColor? {
        guard let raw = value?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        if raw.lowercased() == "transparent" { return .theme("transparent") }
        if raw.hasPrefix("{"), raw.hasSuffix("}") {
            let inner = raw.dropFirst().dropLast()
            let parts = inner.split(separator: "|")
            let name = String(parts.first ?? "")
            var alpha = 1.0
            if parts.count > 1, parts[1].hasPrefix("a:") { alpha = Double(parts[1].dropFirst(2)) ?? 1 }
            let map = ["textColor": "text", "backgroundColor": "background", "primaryColor": "accent", "accentColor": "accent",
                       "roleColor": "role", "mutedColor": "muted"]
            if let token = map[name] { return .theme(token, alpha) }
            return nil
        }
        guard let color = HTMLAttributedConverter.parseColor(raw) else { return nil }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return .fixed(String(format: "%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded())), Double(a))
    }

    /// 动态颜色占位符换成实际颜色
    static func substitute(_ css: String, palette: TitleColorPalette) -> String {
        guard css.contains("{") else { return css }
        let pattern = try? NSRegularExpression(pattern: #"\{(textColor|backgroundColor|primaryColor|accentColor|mutedColor|roleColor)(?:\|a:([0-9.]+))?\}"#)
        guard let pattern else { return css }
        let ns = css as NSString
        var output = ""
        var last = 0
        for match in pattern.matches(in: css, range: NSRange(location: 0, length: ns.length)) {
            output += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            let name = ns.substring(with: match.range(at: 1))
            var color: UIColor
            switch name {
            case "textColor": color = palette.text
            case "backgroundColor": color = palette.background
            case "mutedColor": color = palette.muted
            case "roleColor": color = palette.role
            default: color = palette.accent
            }
            if match.range(at: 2).location != NSNotFound, let alpha = Double(ns.substring(with: match.range(at: 2))) {
                var a: CGFloat = 0
                color.getRed(nil, green: nil, blue: nil, alpha: &a)
                color = color.withAlphaComponent(a * CGFloat(min(max(alpha, 0), 1)))
            }
            output += hex(color)
            last = match.range.location + match.range.length
        }
        output += ns.substring(from: last)
        return output
    }

    static func fontFamily(_ font: String) -> String? {
        switch font {
        case "", "system": return nil
        case "serif": return "STSongti-SC-Regular"
        default: return font
        }
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    // MARK: 背景图片

    /// 背景图片（第一张 url 或头图引用）：文件名，头图引用为 "@head"
    static func backgroundImage(_ decls: CSSDecls) -> String? {
        guard let value = decls["background-image"] else { return nil }
        if value.contains("head-image") { return "@head" }
        guard let range = value.range(of: #"url\(\s*['"]?([^'")]+)['"]?\s*\)"#, options: .regularExpression) else { return nil }
        let inner = value[range].replacingOccurrences(of: #"^url\(\s*['"]?|['"]?\s*\)$"#, with: "", options: .regularExpression)
        return (inner as NSString).lastPathComponent
    }

    /// 背景图片适配：0 自定义 · 1 拉伸填充 · 2 居中裁剪 · 3 完整显示 · 4 9-Slice 拉伸
    static func imageFit(_ decls: CSSDecls) -> Int {
        if decls["-zj-image-fit"] == "9-slice" || decls["reeden-background-nine-slice"] != nil { return 4 }
        let size = decls["background-size"]?.lowercased().trimmingCharacters(in: .whitespaces) ?? ""
        let position = decls["background-position"]?.lowercased() ?? "center"
        guard !size.contains(",") else { return 0 }
        if size == "100% 100%", position.contains("center") || position == "0 0" { return 1 }
        if size == "cover", position.contains("center") { return 2 }
        if size == "contain", position.contains("center") { return 3 }
        return 0
    }

    static func setImageFit(_ decls: inout CSSDecls, _ fit: Int) {
        decls["-zj-image-fit"] = nil
        if fit != 4 { NineSlice.clear(&decls) }
        switch fit {
        case 1: decls["background-size"] = "100% 100%"; decls["background-position"] = "center"
        case 2: decls["background-size"] = "cover"; decls["background-position"] = "center"
        case 3: decls["background-size"] = "contain"; decls["background-position"] = "center"
        case 4: decls["background-size"] = "100% 100%"; decls["background-position"] = "center"; decls["-zj-image-fit"] = "9-slice"
        default: break
        }
        if fit > 0 { decls["background-repeat"] = "no-repeat" }
    }
}

// MARK: - 渲染

enum TitleStyleRenderer {
    private static var renderDirectory: URL {
        ReaderTitleStyleStore.assetDirectory.appendingPathComponent(".render", isDirectory: true)
    }

    /// 这一章用图组里的哪张图
    static func headerImageName(_ v2: TitleStyleV2, chapterIndex: Int) -> String? {
        let images = v2.header.images
        guard !images.isEmpty else { return nil }
        switch v2.header.mode {
        case 1: return images[((chapterIndex % images.count) + images.count) % images.count]
        case 2:
            var hash = UInt64(bitPattern: Int64(chapterIndex)) &* 2654435761 &+ 97
            hash ^= hash >> 13
            return images[Int(hash % UInt64(images.count))]
        default: return images[min(max(v2.header.selected, 0), images.count - 1)]
        }
    }

    /// 一章的标题块（不以换行结尾）。includeHeader：要不要加头图（章首已有插图且勾了跳过时传 false）
    static func block(title: String, style v2: TitleStyleV2, layout: LayoutStyle, width: CGFloat, regex: String,
                      chapterIndex: Int, includeHeader: Bool = true) -> NSAttributedString {
        let output = NSMutableAttributedString()
        if includeHeader, v2.hasHeader, !layout.vertical {
            output.append(headerPiece(title: title, style: v2, layout: layout, width: width, chapterIndex: chapterIndex))
        }
        let text = textBlock(title: title, style: v2, layout: layout, width: width, regex: regex, chapterIndex: chapterIndex)
        if text.length > 0 {
            let offset = output.length
            shiftDecorations(in: text, by: offset)
            output.append(text)
            // 标题和正文之间留一段距离
            let last = output.length - 1
            let current = (output.attribute(.paragraphStyle, at: last, effectiveRange: nil) as? NSParagraphStyle) ?? NSParagraphStyle()
            let paragraph = (current.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
            paragraph.paragraphSpacing += CGFloat(layout.fontSize) * 1.6
            let lineStart = (output.string as NSString).lineRange(for: NSRange(location: last, length: 0))
            output.addAttribute(.paragraphStyle, value: paragraph, range: lineStart)
        }
        return output
    }

    /// 每部分的默认样式（用户 CSS 写在它后面，同名属性以用户的为准）
    private static func defaults(_ part: TitleCSS.Part, layout: LayoutStyle, numberOnTop: Bool, nameOnTop: Bool) -> CSSDecls {
        var d = CSSDecls("")
        let base = max(layout.fontSize, 1)
        switch part {
        case .box:
            d["text-align"] = "center"
            d["margin"] = "0"
            d["text-indent"] = "0"
        case .number:
            d["font-size"] = "0.8em"
            d["font-weight"] = "normal"
            d["color"] = "{textColor|a:0.55}"
            d["margin"] = numberOnTop ? "0 0 6px 0" : "0"
            d["text-indent"] = "0"
        case .title:
            d["font-size"] = String(format: "%.3fem", (base + layout.titleSizeDelta) / base)
            d["font-weight"] = layout.titleBold ? "bold" : "normal"
            d["margin"] = nameOnTop ? "0 0 6px 0" : "0"
            d["text-indent"] = "0"
        }
        return d
    }

    /// 某部分最终交给排版引擎的 CSS（占位符、头图引用、多层背景都换好）
    private static func finalCSS(_ box: TitleBox, part: TitleCSS.Part, v2: TitleStyleV2, layout: LayoutStyle, palette: TitleColorPalette,
                                 headImage: String?, numberOnTop: Bool, nameOnTop: Bool, extra: [String: String]) -> String {
        var decls = defaults(part, layout: layout, numberOnTop: numberOnTop, nameOnTop: nameOnTop)
        for (name, value) in CSSDecls(box.css).items {
            // 简写覆盖默认的单边
            if name == "margin" || name == "padding" {
                for side in ["top", "right", "bottom", "left"] { decls["\(name)-\(side)"] = nil }
            }
            decls[name] = value
        }
        if let value = decls["font-bold"] ?? decls["reeden-font-bold"] {
            decls["font-bold"] = nil
            decls["reeden-font-bold"] = nil
            decls["-zj-font-bold"] = String(max((Double(value) ?? 1) - 1, 0))
        }
        // 背景图片：显示成图片时不当背景
        if box.imageUsage == 1 { decls["background-image"] = nil }
        if let value = decls["background-image"] {
            let directory = ReaderTitleStyleStore.assetDirectory
            var layers: [String] = []
            for item in commaList(value) {
                let lower = item.lowercased()
                if lower.hasPrefix("linear-gradient") || lower.hasPrefix("radial-gradient") {
                    // 渐变：取第一个颜色当纯色层
                    let inner = item.drop { $0 != "(" }.dropFirst().dropLast()
                    let first = commaList(String(inner)).first { HTMLAttributedConverter.parseColor(TitleCSS.substitute($0, palette: palette)) != nil }
                    layers.append("c:" + TitleCSS.substitute(first ?? "transparent", palette: palette))
                } else if lower.contains("head-image") {
                    if let headImage { layers.append("i:" + directory.appendingPathComponent(headImage).path) }
                    else { layers.append("c:transparent") }
                } else if let range = item.range(of: #"url\(\s*['"]?([^'")]+)['"]?\s*\)"#, options: .regularExpression) {
                    let inner = item[range].replacingOccurrences(of: #"^url\(\s*['"]?|['"]?\s*\)$"#, with: "", options: .regularExpression)
                    layers.append("i:" + directory.appendingPathComponent((inner as NSString).lastPathComponent).path)
                }
            }
            decls["background-image"] = nil
            if decls["-zj-image-fit"] == "9-slice" || decls["-zj-slice"] != nil, layers.count == 1, layers[0].hasPrefix("i:") {
                decls["background-image"] = "url(\"../\((String(layers[0].dropFirst(2)) as NSString).lastPathComponent)\")"
                decls["border-image"] = decls["background-image"]
                decls["background-size"] = nil
            } else if !layers.isEmpty {
                decls["-zj-bg-images"] = layers.joined(separator: "|")
            }
            decls["-zj-image-fit"] = nil
        }
        for (name, value) in extra { decls[name] = value }
        return TitleCSS.substitute(decls.items.map { "\($0.0): \($0.1)" }.joined(separator: "; "), palette: palette)
            .replacingOccurrences(of: "<", with: "").replacingOccurrences(of: "}", with: "")
    }

    static func commaList(_ value: String) -> [String] {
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

    /// 文字部分：生成 XHTML 交给排版引擎。width: fit-content 先排一遍量出文字宽度，再算左右外边距
    static func textBlock(title: String, style v2: TitleStyleV2, layout: LayoutStyle, width: CGFloat, regex: String,
                          chapterIndex: Int = 0) -> NSAttributedString {
        let palette = TitleColorPalette(style: layout)
        let parts = ReaderTitleRenderer.split(title, regex: regex)
        let twoLines = v2.type != 0 && !parts.number.isEmpty
        let nameText = twoLines ? (parts.name.isEmpty ? title : parts.name) : title
        let numberOnTop = twoLines && v2.type == 1
        let nameOnTop = twoLines && v2.type == 2
        let headImage = headerImageName(v2, chapterIndex: chapterIndex)
        let base = CGFloat(max(layout.fontSize, 1))
        // 9-Slice：按图片和字号算出内边距，交给排版引擎的切图参数
        var v2 = v2
        v2.box = nineSliceExpanded(v2.box, part: .box, v2: v2, layout: layout, width: width, headImage: headImage)
        v2.number = nineSliceExpanded(v2.number, part: .number, v2: v2, layout: layout, width: width, headImage: headImage)
        v2.title = nineSliceExpanded(v2.title, part: .title, v2: v2, layout: layout, width: width, headImage: headImage)

        func paragraph(_ box: TitleBox, _ text: String, cls: String) -> String {
            if box.imageUsage == 1, let name = TitleCSS.backgroundImage(CSSDecls(box.css)) {
                let file = name == "@head" ? (headImage ?? "") : name
                return "<p class=\"\(cls)\"><img src=\"../\(TitleCSS.escape(file))\" alt=\"\"/></p>"
            }
            return "<p class=\"\(cls)\">\(TitleCSS.escape(text))</p>"
        }

        func render(_ extra: [TitleCSS.Part: [String: String]]) -> NSAttributedString {
            var body = ""
            if twoLines {
                let number = paragraph(v2.number, parts.number, cls: "zt-num")
                let name = paragraph(v2.title, nameText, cls: "zt-name")
                body = nameOnTop ? name + number : number + name
            } else {
                body = paragraph(v2.title, nameText, cls: "zt-name")
            }
            if v2.box.imageUsage == 1, let name = TitleCSS.backgroundImage(CSSDecls(v2.box.css)) {
                let file = name == "@head" ? (headImage ?? "") : name
                body = "<p><img src=\"../\(TitleCSS.escape(file))\" alt=\"\"/></p>"
            }
            func css(_ box: TitleBox, _ part: TitleCSS.Part) -> String {
                finalCSS(box, part: part, v2: v2, layout: layout, palette: palette, headImage: headImage,
                         numberOnTop: numberOnTop, nameOnTop: nameOnTop, extra: extra[part] ?? [:])
            }
            let html = """
            <?xml version="1.0" encoding="utf-8"?>
            <html xmlns="http://www.w3.org/1999/xhtml"><head><style>
            .zt-box { \(css(v2.box, .box)) }
            .zt-num { \(css(v2.number, .number)) }
            .zt-name { \(css(v2.title, .title)) }
            </style></head><body><div class="zt-box">\(body)</div></body></html>
            """
            guard let url = write(html) else { return NSAttributedString() }
            var copy = layout
            copy.publisherStyles = true
            let size = CGSize(width: max(width, 40), height: 4000)
            return HTMLAttributedConverter.convert(fileURL: url, style: copy, maxImageSize: size, titleMode: true).text
        }

        // 需要量宽度的部分
        var fits: [(TitleCSS.Part, TitleBox, String?)] = []
        if CSSDecls(v2.box.css)["width"]?.contains("fit-content") == true { fits.append((.box, v2.box, nil)) }
        if CSSDecls(v2.title.css)["width"]?.contains("fit-content") == true { fits.append((.title, v2.title, nameText)) }
        if twoLines, CSSDecls(v2.number.css)["width"]?.contains("fit-content") == true { fits.append((.number, v2.number, parts.number)) }
        let first = render([:])
        guard !fits.isEmpty, first.length > 0 else { return first }

        // 量每段文字的实际宽度
        let framesetter = CTFramesetterCreateWithAttributedString(first)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: max(width, 40), height: 4000), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: first.length), path, nil)
        let lines = (CTFrameGetLines(frame) as? [CTLine]) ?? []
        let string = first.string as NSString
        func lineWidth(_ line: CTLine) -> CGFloat {
            CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) - CGFloat(CTLineGetTrailingWhitespaceWidth(line))
        }
        func measure(_ text: String?) -> CGFloat {
            var widest: CGFloat = 0
            let range = text.map { string.range(of: $0) }
            for line in lines {
                let r = CTLineGetStringRange(line)
                let lineText = string.substring(with: NSRange(location: r.location, length: r.length))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !lineText.isEmpty, !lineText.allSatisfy({ $0 == "\u{FFFC}" || $0 == "\u{200B}" }) else { continue }
                if let range, range.location != NSNotFound {
                    guard r.location < range.location + range.length, r.location + r.length > range.location else { continue }
                }
                widest = max(widest, lineWidth(line))
            }
            return widest
        }
        var extra: [TitleCSS.Part: [String: String]] = [:]
        for (part, box, text) in fits {
            let decls = CSSDecls(box.css)
            // 这一部分的字号（em 换算用）
            var em = base
            if let size = decls["font-size"]?.lowercased() {
                if size.hasSuffix("em"), let n = Double(size.replacingOccurrences(of: "rem", with: "").replacingOccurrences(of: "em", with: "")) { em = base * CGFloat(n) }
                else if size.hasSuffix("px"), let n = Double(size.dropLast(2)) { em = CGFloat(n) * base / 16 }
            }
            func points(_ token: String) -> CGFloat {
                let t = token.lowercased()
                if t.hasSuffix("rem"), let n = Double(t.dropLast(3)) { return CGFloat(n) * base }
                if t.hasSuffix("em"), let n = Double(t.dropLast(2)) { return CGFloat(n) * em }
                if t.hasSuffix("px"), let n = Double(t.dropLast(2)) { return CGFloat(n) * base / 16 }
                if t.hasSuffix("%"), let n = Double(t.dropLast()) { return CGFloat(n) / 100 * width }
                return CGFloat(Double(t) ?? 0) * base / 16
            }
            let padding = TitleCSS.sides(decls, "padding")
            let borderWidths = TitleCSS.sides(decls, "border-width")
            var border: CGFloat = 0
            for (index, side) in ["right", "left"].enumerated() {
                if let value = decls["border-\(side)"] ?? decls["border"] {
                    border += CSSStyleSheet.tokens(value).compactMap { t -> CGFloat? in
                        let p = points(t); return t.first?.isNumber == true ? p : nil
                    }.first ?? 0
                } else {
                    border += points(borderWidths[index == 0 ? 1 : 3])
                }
            }
            var total = measure(text) + points(padding[1]) + points(padding[3]) + border + 2
            // max-width：百分比、em、calc(百分比 - em)
            if let maxWidth = decls["max-width"]?.lowercased() {
                var limit: CGFloat?
                if maxWidth.hasPrefix("calc(") {
                    let inner = maxWidth.dropFirst(5).dropLast().replacingOccurrences(of: " ", with: "")
                    let pieces = inner.components(separatedBy: "-")
                    if pieces.count == 2 { limit = points(pieces[0]) - points(pieces[1]) }
                    else if let plus = inner.components(separatedBy: "+") as [String]?, plus.count == 2 { limit = points(plus[0]) + points(plus[1]) }
                } else {
                    limit = points(maxWidth)
                }
                if let limit, limit > 0 { total = min(total, limit) }
            }
            total = min(total, width)
            let free = max(width - total, 0)
            let margins = TitleCSS.sides(decls, "margin")
            let leftAuto = margins[3] == "auto", rightAuto = margins[1] == "auto"
            var left: CGFloat, right: CGFloat
            if leftAuto || rightAuto || (!leftAuto && !rightAuto && decls["margin"] == nil && part == .box) {
                left = leftAuto || !rightAuto ? free / 2 : 0
                right = free - left
                if leftAuto && !rightAuto { left = free; right = 0 }
                if rightAuto && !leftAuto { left = 0; right = free }
                if leftAuto && rightAuto { left = free / 2; right = free / 2 }
            } else {
                // 没写 auto：跟着整体的对齐方式摆
                let align = CSSDecls(v2.box.css)["text-align"] ?? "center"
                switch align {
                case "left": left = 0; right = free
                case "right": left = free; right = 0
                default: left = free / 2; right = free / 2
                }
            }
            func cssPx(_ value: CGFloat) -> String { String(format: "%.2fpx", value * 16 / base) }
            extra[part] = ["margin-left": cssPx(left), "margin-right": cssPx(right), "width": "auto", "max-width": "none"]
        }
        return render(extra)
    }

    /// 9-Slice 背景：气泡按「橙框高 = 一个字高」、卡片按「原图宽 = 这一块的宽」算出比例，
    /// 内容边距乘比例就是文字四周的内边距；排版引擎按 -zj-slice 切图拉伸
    static func nineSliceExpanded(_ box: TitleBox, part: TitleCSS.Part, v2: TitleStyleV2, layout: LayoutStyle, width: CGFloat,
                                  headImage: String?) -> TitleBox {
        var d = CSSDecls(box.css)
        guard box.imageUsage != 1, TitleCSS.imageFit(d) == 4, let name = TitleCSS.backgroundImage(d) else { return box }
        let file = name == "@head" ? headImage : name
        guard let file, let image = ReaderTitleStyleStore.assetImage(file) else { return box }
        let size = NineSlice.pixelSize(image)
        guard size.width > 2, size.height > 2 else { return box }
        let slice = NineSlice.read(d, size: size)
        let base = CGFloat(max(layout.fontSize, 1))
        // 这一部分的字号（点）：整体用章名的字号
        func points(_ value: String?, relativeTo reference: CGFloat) -> CGFloat? {
            guard let v = value?.lowercased().trimmingCharacters(in: .whitespaces) else { return nil }
            if v.hasSuffix("rem"), let n = Double(v.dropLast(3)) { return CGFloat(n) * base }
            if v.hasSuffix("em"), let n = Double(v.dropLast(2)) { return CGFloat(n) * reference }
            if v.hasSuffix("px"), let n = Double(v.dropLast(2)) { return CGFloat(n) * base / 16 }
            if v.hasSuffix("%"), let n = Double(v.dropLast()) { return CGFloat(n) / 100 * reference }
            return nil
        }
        let titleDefault = base + CGFloat(layout.titleSizeDelta)
        let boxFont = points(CSSDecls(v2.box.css)["font-size"], relativeTo: base) ?? base
        let fontPt: CGFloat
        switch part {
        case .number: fontPt = points(d["font-size"], relativeTo: boxFont) ?? boxFont * 0.8
        case .title: fontPt = points(d["font-size"], relativeTo: boxFont) ?? titleDefault
        case .box: fontPt = points(CSSDecls(v2.title.css)["font-size"], relativeTo: boxFont) ?? titleDefault
        }
        let content = slice.contentRect(size)
        let pct = CGFloat(slice.scale) / 100
        let s: CGFloat = slice.bubble ? fontPt / max(content.height, 1) * pct : max(width, 40) / size.width * pct
        func cssPx(_ value: Double) -> String { String(format: "%.2fpx", CGFloat(value) * s * 16 / base) }
        d["padding"] = "\(cssPx(slice.content[0])) \(cssPx(slice.content[1])) \(cssPx(slice.content[2])) \(cssPx(slice.content[3]))"
        for side in ["top", "right", "bottom", "left"] { d["padding-\(side)"] = nil }
        if slice.bubble { d["line-height"] = "1.2" }
        d["-zj-slice"] = slice.engineSpec(pointsPerPixel: Double(s))
        var result = box
        result.css = d.text
        return result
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
        design.headerImages = [headerImageName(v2, chapterIndex: chapterIndex) ?? header.images[0]]
        design.headerMode = 0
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
