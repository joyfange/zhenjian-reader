import UIKit
import SwiftUI

// 枕简自己的章节标题系统（v0.60.0 起）：结构化参数描述一套标题样式，不需要手写 CSS。
// 一套样式 = 结构（序号 / 章名 / 卷名 / 副标题怎么排）+ 文字（字体、大小、颜色、渐变、描边、阴影）
//          + 卡片（底色、边框、圆角、纹理图、九宫格）+ 头图 + 装饰（分隔花饰、角花、水印大字）
//          + 版式（上下留白、标题区高度、独占一页、首字下沉）+ 清洗（去掉求票等杂字、繁简）。

// MARK: - 颜色

/// 标题里的一种颜色：可以跟随阅读主题（正文色、强调色、淡色、背景色），也可以自定义；夜间可单独设色
struct TitleColor: Codable, Hashable {
    enum Source: String, Codable, CaseIterable, Identifiable {
        case text, accent, muted, background, custom
        var id: String { rawValue }
        var name: String {
            switch self {
            case .text: return "正文色"
            case .accent: return "强调色"
            case .muted: return "淡色"
            case .background: return "背景色"
            case .custom: return "自定义"
            }
        }
    }

    var source: Source = .text
    var color = RGBAColor(red: 0.2, green: 0.2, blue: 0.2)
    /// 夜间单独的颜色（nil = 自动适配或与日间相同）
    var nightColor: RGBAColor? = nil
    var opacity: Double = 1

    static func theme(_ source: Source, _ opacity: Double = 1) -> TitleColor {
        TitleColor(source: source, opacity: opacity)
    }

    static func hex(_ value: String, _ opacity: Double = 1, night: String? = nil) -> TitleColor {
        TitleColor(source: .custom, color: RGBAColor.hex(value), nightColor: night.map { RGBAColor.hex($0) }, opacity: opacity)
    }
}

extension RGBAColor {
    /// "#RRGGBB" / "RRGGBB" / "#RRGGBBAA"
    static func hex(_ raw: String) -> RGBAColor {
        var text = raw.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard let value = UInt64(text, radix: 16) else { return RGBAColor(red: 0, green: 0, blue: 0) }
        if text.count == 8 {
            return RGBAColor(red: Double((value >> 24) & 0xFF) / 255, green: Double((value >> 16) & 0xFF) / 255,
                             blue: Double((value >> 8) & 0xFF) / 255, alpha: Double(value & 0xFF) / 255)
        }
        return RGBAColor(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                         blue: Double(value & 0xFF) / 255)
    }

    var hexString: String {
        String(format: "#%02X%02X%02X", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }
}

/// 阅读主题给标题用的几种颜色
struct TitleThemeColors {
    let text: UIColor
    let background: UIColor
    let accent: UIColor
    let isDark: Bool

    var muted: UIColor { text.withAlphaComponent(0.55) }

    init(palette: ReaderPalette) {
        text = palette.textColor
        background = palette.backgroundColor
        isDark = palette.isDark
        // 阅读主题没有单独的强调色：浅色纸用朱砂，深色用暖金，再向正文色靠一点，和主题协调
        let base = isDark ? RGBAColor(red: 0.86, green: 0.70, blue: 0.45) : RGBAColor(red: 0.68, green: 0.27, blue: 0.20)
        let t = palette.text
        accent = RGBAColor(red: base.red * 0.85 + t.red * 0.15, green: base.green * 0.85 + t.green * 0.15,
                           blue: base.blue * 0.85 + t.blue * 0.15).uiColor
    }
}

enum TitleColorRole {
    /// 文字、线条：深色主题下和背景太接近时自动翻转明暗
    case ink
    /// 卡片底色、色块：深色主题下浅色底自动压暗
    case fill
}

extension TitleColor {
    func resolve(_ theme: TitleThemeColors, role: TitleColorRole = .ink, autoDark: Bool = true) -> UIColor {
        let base: UIColor
        switch source {
        case .text: base = theme.text
        case .accent: base = theme.accent
        case .muted: base = theme.muted
        case .background: base = theme.background
        case .custom:
            if theme.isDark, let nightColor {
                base = nightColor.uiColor
            } else if theme.isDark, autoDark {
                base = TitleColor.adaptForDark(color.uiColor, role: role, background: theme.background)
            } else {
                base = color.uiColor
            }
        }
        var alpha: CGFloat = 1
        base.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        return base.withAlphaComponent(alpha * CGFloat(min(max(opacity, 0), 1)))
    }

    static func adaptForDark(_ color: UIColor, role: TitleColorRole, background: UIColor) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return color }
        let lum = RGBAColor(color).luminance
        let bgLum = RGBAColor(background).luminance
        switch role {
        case .ink:
            // 和背景对比不够：翻转明暗，保留色相
            guard abs(lum - bgLum) < 0.35 else { return color }
            return UIColor(hue: h, saturation: s * 0.75, brightness: min(1, max(0.62, 1 - b * 0.6)), alpha: a)
        case .fill:
            guard lum > 0.45 else { return color }
            return UIColor(hue: h, saturation: s * 0.55, brightness: 0.16 + b * 0.12, alpha: a)
        }
    }
}

// MARK: - 填充、描边、阴影

struct TitleFill: Codable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case none, solid, linear, radial
        var id: String { rawValue }
        var name: String {
            switch self {
            case .none: return "无"
            case .solid: return "纯色"
            case .linear: return "线性渐变"
            case .radial: return "径向渐变"
            }
        }
    }

    var kind: Kind = .solid
    var color: TitleColor = .theme(.text)
    var color2: TitleColor = .theme(.accent)
    /// 线性渐变方向（度）：0 从左到右，90 从上到下
    var angle: Double = 90

    static func solid(_ color: TitleColor) -> TitleFill { TitleFill(kind: .solid, color: color) }
    static let none = TitleFill(kind: .none)
    static func gradient(_ a: TitleColor, _ b: TitleColor, angle: Double = 90) -> TitleFill {
        TitleFill(kind: .linear, color: a, color2: b, angle: angle)
    }
}

struct TitleStroke: Codable, Hashable {
    /// 描边粗细（pt），0 = 不描边
    var width: Double = 0
    var color: TitleColor = .theme(.background)
}

struct TitleShadow: Codable, Hashable {
    var enabled = false
    var color: TitleColor = .hex("#000000", 0.35)
    var x: Double = 0
    var y: Double = 2
    var blur: Double = 4
}

/// 文字后面的标记：胶囊、色块、半高荧光、下划线
struct TitleMarker: Codable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case none, pill, box, highlight, underline, doubleUnderline, wavy
        var id: String { rawValue }
        var name: String {
            switch self {
            case .none: return "无"
            case .pill: return "胶囊"
            case .box: return "色块"
            case .highlight: return "半高荧光"
            case .underline: return "下划线"
            case .doubleUnderline: return "双下划线"
            case .wavy: return "波浪线"
            }
        }
    }

    var kind: Kind = .none
    var color: TitleColor = .theme(.accent, 0.25)
    var paddingX: Double = 8
    var paddingY: Double = 3
    var radius: Double = 4
    var thickness: Double = 1.5
}

// MARK: - 文字

struct TitleTextStyle: Codable, Hashable {
    /// 字体：见 TitleFonts（reading 跟随正文 · system 苹方 · serif · rounded · mono · 其余为字体 PostScript 名）
    var font: String = TitleFonts.reading
    /// true：size 是正文字号的倍数；false：size 是固定点数
    var relativeSize = true
    var size: Double = 1.35
    var weight: Int = 600
    var italic = false
    var uppercase = false
    /// 字距（em）
    var letterSpacing: Double = 0.04
    /// 行高（倍）
    var lineHeight: Double = 1.25
    var fill: TitleFill = .solid(.theme(.text))
    var stroke = TitleStroke()
    var shadow = TitleShadow()
    var marker = TitleMarker()
    /// 段落缩进（字数，按这段文字的字号算；左对齐时生效）
    var indent: Double = 0

    func pointSize(body: Double) -> CGFloat {
        CGFloat(relativeSize ? max(body * size, 4) : max(size, 4))
    }

    static func small(_ color: TitleColor = .theme(.muted), scale: Double = 0.72, weight: Int = 400, spacing: Double = 0.12) -> TitleTextStyle {
        TitleTextStyle(size: scale, weight: weight, letterSpacing: spacing, lineHeight: 1.2, fill: .solid(color))
    }
}

// MARK: - 结构

/// 数字写法
enum TitleNumeral: String, Codable, CaseIterable, Identifiable {
    case original, chinese, chineseFormal, arabic, roman, romanLower, english, circled
    var id: String { rawValue }
    var name: String {
        switch self {
        case .original: return "原样"
        case .chinese: return "中文 十二"
        case .chineseFormal: return "大写 拾贰"
        case .arabic: return "数字 12"
        case .roman: return "罗马 XII"
        case .romanLower: return "罗马 xii"
        case .english: return "英文 Twelve"
        case .circled: return "圈码 ⑫"
        }
    }
}

struct TitleNumbering: Codable, Hashable {
    var numeral: TitleNumeral = .original
    /// 序号模板：{n} 数字，{u} 原来的单位（章、回、节…）。只在 numeral 不是「原样」时使用
    var template = "第{n}{u}"
    /// 阿拉伯数字补零位数（0 不补）
    var padDigits = 0
    /// 序言、楔子、番外等没有数字的章节：把这几个字当序号显示
    var specialAsNumber = true
}

struct TitleVolume: Codable, Hashable {
    enum Mode: String, Codable, CaseIterable, Identifiable {
        case above, inline, hide
        var id: String { rawValue }
        var name: String {
            switch self {
            case .above: return "单独一行"
            case .inline: return "并入标题"
            case .hide: return "隐藏"
            }
        }
    }

    /// 「第一卷 风起 第十二章 灯塔来信」这类标题里的卷名怎么显示
    var mode: Mode = .above
    var numeral: TitleNumeral = .original
    var template = "第{n}{u}"
    var text: TitleTextStyle = .small(.theme(.muted), scale: 0.7, weight: 500, spacing: 0.2)
    /// 只有卷名的标题（卷首页）独占一页、上下居中
    var fullPage = true
}

enum TitleSubtitleMode: String, Codable, CaseIterable, Identifiable {
    case none, split, firstLine, both
    var id: String { rawValue }
    var name: String {
        switch self {
        case .none: return "不显示"
        case .split: return "拆分章名"
        case .firstLine: return "正文首行题记"
        case .both: return "两者都用"
        }
    }
}

struct TitleCleanup: Codable, Hashable {
    /// 去掉标题末尾括号里的求票、加更等说明
    var removeNotes = true
    /// 要删掉的杂字（空格分隔）
    var junkWords = "求月票 求推荐 求收藏 求订阅 求追读 加更 爆更 二更 三更 四更 万字更新 大章"
    var collapseSpaces = true
    /// 去掉末尾的逗号、句号、顿号
    var trimPunctuation = true
    /// 自定义删除（正则，匹配到的内容删掉）
    var removeRegex = ""
    /// 自定义拆分（正则：第一个捕获组是序号，第二个是章名；空 = 内置识别）
    var splitRegex = ""
    /// 0 跟随阅读设置 · 1 转简体 · 2 转繁体
    var conversion = 0
    var namePrefix = ""
    var nameSuffix = ""
    var subtitle: TitleSubtitleMode = .split
    /// EPUB 章节正文里没有 h1–h3 标题时，按目录里的章名补一个标题
    var insertMissing = false
}

enum TitleArrangement: String, Codable, CaseIterable, Identifiable {
    case numberAbove, nameAbove, inline, sideBySide, nameOnly, vertical
    var id: String { rawValue }
    var name: String {
        switch self {
        case .numberAbove: return "序号在上"
        case .nameAbove: return "章名在上"
        case .inline: return "同一行"
        case .sideBySide: return "左右并排"
        case .nameOnly: return "只显示章名"
        case .vertical: return "竖排"
        }
    }
}

enum TitleAlign: String, Codable, CaseIterable, Identifiable {
    case leading, center, trailing
    var id: String { rawValue }
    var name: String {
        switch self {
        case .leading: return "左"
        case .center: return "中"
        case .trailing: return "右"
        }
    }
    var nsAlignment: NSTextAlignment {
        switch self {
        case .leading: return .left
        case .center: return .center
        case .trailing: return .right
        }
    }
}

enum TitleVAlign: String, Codable, CaseIterable, Identifiable {
    case top, center, bottom
    var id: String { rawValue }
    var name: String {
        switch self {
        case .top: return "靠上"
        case .center: return "居中"
        case .bottom: return "靠下"
        }
    }
}

struct TitleLayout: Codable, Hashable {
    var arrangement: TitleArrangement = .numberAbove
    var align: TitleAlign = .center
    /// 同一行时序号与章名之间的分隔
    var separator = "  "
    /// 序号、章名、副标题之间的间距
    var gap: Double = 6
    /// 标题上方留白
    var topMargin: Double = 24
    /// 标题与正文的距离
    var bottomSpacing: Double = 28
    /// 标题区最小高度（0 = 按内容）
    var minHeight: Double = 0
    var verticalAlign: TitleVAlign = .center
    /// 每章标题独占一页（扉页）
    var fullPage = false
    /// 左右各缩进（pt）
    var sideInset: Double = 0
    /// EPUB：替换掉书里的章首标题后，书里标题前后自带的留白（标题的边距、内边距，后面分隔线的边距）怎么处理
    var bookSpacing: TitleBookSpacing = .collapse
    /// 长章名自动缩小，尽量排进几行（0 = 不缩小）；最多缩到原字号的 70%
    var fitLines = 0
}

/// 书中章首标题自带的留白（EPUB）
enum TitleBookSpacing: String, Codable, CaseIterable, Identifiable {
    case keep, collapse, remove
    var id: String { rawValue }
    var name: String {
        switch self {
        case .keep: return "保留"
        case .collapse: return "合并（推荐）"
        case .remove: return "去掉"
        }
    }
}

// MARK: - 卡片、图片

struct TitleImage: Codable, Hashable {
    enum Rotation: String, Codable, CaseIterable, Identifiable {
        case fixed, sequential, random
        var id: String { rawValue }
        var name: String {
            switch self {
            case .fixed: return "固定第一张"
            case .sequential: return "按章轮换"
            case .random: return "每章随机"
            }
        }
    }

    enum Fit: String, Codable, CaseIterable, Identifiable {
        case fill, fit, stretch, tile, nineSlice, nineSliceTile, original
        var id: String { rawValue }
        var name: String {
            switch self {
            case .fill: return "填充裁切"
            case .fit: return "完整显示"
            case .stretch: return "拉伸"
            case .tile: return "平铺"
            case .nineSlice: return "九宫格拉伸"
            case .nineSliceTile: return "九宫格平铺"
            case .original: return "原始大小"
            }
        }
    }

    enum Anchor: String, Codable, CaseIterable, Identifiable {
        case top, center, bottom
        var id: String { rawValue }
        var name: String {
            switch self {
            case .top: return "靠上"
            case .center: return "居中"
            case .bottom: return "靠下"
            }
        }
    }

    /// 「填充裁切」时取图的哪一块：按对齐（靠上 / 居中 / 靠下）、自动对准人脸或画面主体、手动拖动取景框
    enum Framing: String, Codable, CaseIterable, Identifiable {
        case anchor, auto, manual
        var id: String { rawValue }
        var name: String {
            switch self {
            case .anchor: return "按对齐"
            case .auto: return "自动对准人脸"
            case .manual: return "手动取景"
            }
        }
    }

    var enabled = false
    /// 图片：builtin:名字 为内置图，其余为「标题图片」目录里的文件名
    var sources: [String] = []
    var rotation: Rotation = .fixed
    var fit: Fit = .fill
    var anchor: Anchor = .center
    var opacity: Double = 1
    /// 模糊半径（pt）
    var blur: Double = 0
    /// 亮度（1 原样）
    var brightness: Double = 1
    var tint: TitleColor = .theme(.accent)
    /// 着色强度（0 不着色）
    var tintStrength: Double = 0
    /// 夜间额外压暗
    var nightDim: Double = 0.25
    /// 九宫格：上、左、下、右的固定边（占原图的比例）
    var sliceTop: Double = 0.3
    var sliceLeft: Double = 0.3
    var sliceBottom: Double = 0.3
    var sliceRight: Double = 0.3
    /// 九宫格边角 / 平铺图块的缩放
    var scale: Double = 1
    /// 填充裁切的取景方式（旧样式没有这一项，解码后是「按对齐」，效果不变）
    var framing: Framing = .anchor
    /// 手动取景的焦点（占原图宽高的比例，0～1）：裁切时尽量让这一点落在画面中间
    var focusX: Double = 0.5
    var focusY: Double = 0.5
    /// 填充裁切时再放大（1 = 刚好铺满）：放大后取景框更小，能只取脸部
    var zoom: Double = 1

    func source(for chapterIndex: Int) -> String? {
        guard !sources.isEmpty else { return nil }
        switch rotation {
        case .fixed: return sources[0]
        case .sequential: return sources[abs(chapterIndex) % sources.count]
        case .random:
            // 按章节固定的伪随机：同一章每次看到的是同一张
            var x = UInt64(truncatingIfNeeded: chapterIndex &* 2654435761 &+ 97)
            x ^= x >> 13; x = x &* 0x5bd1e995; x ^= x >> 15
            return sources[Int(x % UInt64(sources.count))]
        }
    }
}

struct TitleBox: Codable, Hashable {
    enum Width: String, Codable, CaseIterable, Identifiable {
        case full, fit, percent
        var id: String { rawValue }
        var name: String {
            switch self {
            case .full: return "铺满"
            case .fit: return "贴合文字"
            case .percent: return "按比例"
            }
        }
    }

    enum BorderStyle: String, Codable, CaseIterable, Identifiable {
        case solid, dashed, dotted, double
        var id: String { rawValue }
        var name: String {
            switch self {
            case .solid: return "实线"
            case .dashed: return "虚线"
            case .dotted: return "点线"
            case .double: return "双线"
            }
        }
    }

    var enabled = false
    var width: Width = .full
    var widthPercent: Double = 0.8
    var fill: TitleFill = .none
    var paddingTop: Double = 14
    var paddingBottom: Double = 14
    var paddingLeft: Double = 16
    var paddingRight: Double = 16
    var radius: Double = 8
    var borderColor: TitleColor = .theme(.muted, 0.6)
    var borderTop: Double = 0
    var borderRight: Double = 0
    var borderBottom: Double = 0
    var borderLeft: Double = 0
    var borderStyle: BorderStyle = .solid
    var shadow = TitleShadow()
    /// 卡片纹理图（支持九宫格、平铺）
    var texture = TitleImage()
    /// 卡片左侧圆形头像：取头图（没有头图时取纹理图）里的主体
    var avatar = false
    /// 外边距：卡片和标题区四周的距离
    var marginTop: Double = 0
    var marginBottom: Double = 0
    var marginLeft: Double = 0
    var marginRight: Double = 0
}

struct TitleHeader: Codable, Hashable {
    enum Fade: String, Codable, CaseIterable, Identifiable {
        case none, bottom, topBottom, edges
        var id: String { rawValue }
        var name: String {
            switch self {
            case .none: return "无"
            case .bottom: return "底部渐隐"
            case .topBottom: return "上下渐隐"
            case .edges: return "四周渐隐"
            }
        }
    }

    enum Placement: String, Codable, CaseIterable, Identifiable {
        case above, overlap, behind
        var id: String { rawValue }
        var name: String {
            switch self {
            case .above: return "在标题上方"
            case .overlap: return "标题压图"
            case .behind: return "标题叠在图上"
            }
        }
    }

    var image = TitleImage()
    /// 宽高比（宽 / 高）
    var aspect: Double = 2.4
    /// 最高占页面高度的比例
    var maxHeight: Double = 0.4
    /// 出血：铺满屏幕左右（屏幕宽）
    var bleed = false
    /// 顶到屏幕顶边（只在出血时有效）：章首页头图从屏幕最上边开始，铺到状态栏、页眉和上边距下面
    var bleedTop = false
    /// 头图顶到屏幕顶边的那一页，页眉（章节名等）怎么办
    var runningHeader: TitleRunningHeader = .hide
    /// 不出血时的宽度（占正文宽度）
    var widthPercent: Double = 1
    var radius: Double = 10
    var fade: Fade = .none
    var placement: Placement = .above
    /// 标题压图的深度（pt）
    var overlap: Double = 24
    /// 头图与标题的间距（在上方时）
    var gap: Double = 14
    /// EPUB 章首已经有插图时不再加头图
    var skipWhenChapterHasImage = true
    /// 渐隐的范围（占头图高度的比例）
    var fadeSize: Double = 0.38
    /// 蒙版：边缘形状（撕纸、笔刷、波浪、云烟…或自选灰度图）
    var mask = TitleHeaderMask()
    /// 叠色：在图上盖一层颜色或渐变（如渐变到背景色，让图融进纸面）
    var overlay: TitleFill = .none
}

extension TitleHeader {
    /// 实际是否顶到屏幕顶边
    var bleedsToTop: Bool { bleed && bleedTop }

    /// 头图实际排出来的大小（渲染和编辑页共用同一套算法）
    /// pageWidth：屏幕宽（出血时）；textWidth：正文宽；pageHeight：正文区高；topInset：正文区离屏幕顶边的距离
    func metrics(pageWidth: CGFloat, textWidth: CGFloat, pageHeight: CGFloat, topInset: CGFloat, fullPage: Bool = false) -> TitleHeaderMetrics {
        let width = bleed ? pageWidth : textWidth * CGFloat(min(max(widthPercent, 0.2), 1))
        let wanted = width / CGFloat(max(aspect, 0.3))
        let capFraction = CGFloat(min(max(maxHeight, 0.1), 0.9))
        let cap = pageHeight * capFraction
        let height = min(wanted, cap)
        let size = CGSize(width: floor(width), height: floor(max(height, 20)))
        let extra: CGFloat = (bleed && bleedTop && !fullPage) ? max(topInset, 0) : 0
        // 想保持所选比例，「最高占页面」至少要多少
        let needed = pageHeight > 1 ? Double(wanted / pageHeight) : Double(capFraction)
        return TitleHeaderMetrics(size: size, topExtra: extra, wantedHeight: wanted, capped: wanted > cap + 0.5,
                                  neededMaxHeight: needed, capHeight: cap, pageHeight: pageHeight)
    }
}

/// 头图实际大小：用来提示「最高占页面」把比例压扁了，也给取景框用
struct TitleHeaderMetrics: Equatable {
    /// 头图本身（不含顶到顶边时多出的上方一段）
    var size: CGSize
    /// 顶到屏幕顶边时上方多出的一段（状态栏、页眉、上边距）
    var topExtra: CGFloat
    /// 按所选比例想要的高度
    var wantedHeight: CGFloat
    /// 被「最高占页面」限制了高度
    var capped: Bool
    /// 保持所选比例需要的「最高占页面」
    var neededMaxHeight: Double
    /// 「最高占页面」换算出来的高度上限（pt）
    var capHeight: CGFloat = 0
    /// 正文区高度（「最高占页面」按它算百分比）
    var pageHeight: CGFloat = 0

    /// 实际的宽高比（头图本身）
    var effectiveAspect: Double { Double(size.width / max(size.height, 1)) }
    /// 屏幕上真正露出来的图（含顶边多出的一段）
    var visibleSize: CGSize { CGSize(width: size.width, height: size.height + topExtra) }
    var visibleAspect: Double { Double(visibleSize.width / max(visibleSize.height, 1)) }
}

/// 头图顶到屏幕顶边时页眉的处理
enum TitleRunningHeader: String, Codable, CaseIterable, Identifiable {
    case hide, overlay
    var id: String { rawValue }
    var name: String {
        switch self {
        case .hide: return "隐藏页眉"
        case .overlay: return "页眉压在图上"
        }
    }
}

/// 头图蒙版：把图的边缘裁成不规则形状，露出下面的纸色
struct TitleHeaderMask: Codable, Hashable {
    enum Shape: String, Codable, CaseIterable, Identifiable {
        case none, soft, wave, torn, deckle, brush, cloud, hills, custom
        var id: String { rawValue }
        var name: String {
            switch self {
            case .none: return "无"
            case .soft: return "柔边"
            case .wave: return "波浪"
            case .torn: return "撕纸"
            case .deckle: return "毛边"
            case .brush: return "笔刷"
            case .cloud: return "云烟"
            case .hills: return "山峦"
            case .custom: return "自选图"
            }
        }
    }

    enum Edge: String, Codable, CaseIterable, Identifiable {
        case bottom, top, both
        var id: String { rawValue }
        var name: String {
            switch self {
            case .bottom: return "底边"
            case .top: return "顶边"
            case .both: return "上下"
            }
        }
    }

    var shape: Shape = .none
    var edge: Edge = .bottom
    /// 边缘形状占头图高度的比例
    var depth: Double = 0.22
    /// 随机形状的变化（换一个）
    var seed: Int = 1
    /// 自选蒙版图（灰度：白色保留、黑色透出纸色）
    var source = ""
    /// 自选图反转明暗
    var invert = false
}

// MARK: - 装饰

struct TitleOrnament: Codable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case none, line, doubleLine, dashed, dotted, diamond, dots, stars, floral, wave, custom
        var id: String { rawValue }
        var name: String {
            switch self {
            case .none: return "无"
            case .line: return "细线"
            case .doubleLine: return "双线"
            case .dashed: return "虚线"
            case .dotted: return "点线"
            case .diamond: return "菱纹 —◆—"
            case .dots: return "三点 · · ·"
            case .stars: return "星芒 ✦✦✦"
            case .floral: return "花饰 —❦—"
            case .wave: return "波浪"
            case .custom: return "自定义符号"
            }
        }
    }

    enum Position: String, Codable, CaseIterable, Identifiable {
        case above, below, both, between
        var id: String { rawValue }
        var name: String {
            switch self {
            case .above: return "标题上方"
            case .below: return "标题下方"
            case .both: return "上下都有"
            case .between: return "序号与章名之间"
            }
        }
    }

    var kind: Kind = .none
    var position: Position = .below
    /// 长度（占内容宽度的比例）
    var width: Double = 0.3
    var thickness: Double = 1
    /// 花饰、星芒等符号的大小
    var size: Double = 14
    /// 与文字的距离
    var spacing: Double = 12
    var color: TitleColor = .theme(.muted)
    var customText = "❖"
}

struct TitleCorners: Codable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case none, brackets, doubleBrackets, dots, floral, cut
        var id: String { rawValue }
        var name: String {
            switch self {
            case .none: return "无"
            case .brackets: return "直角括线"
            case .doubleBrackets: return "双层括线"
            case .dots: return "圆点"
            case .floral: return "角花 ❀"
            case .cut: return "斜切角"
            }
        }
    }

    var kind: Kind = .none
    var size: Double = 14
    var thickness: Double = 1.5
    var inset: Double = 5
    var color: TitleColor = .theme(.accent)
}

struct TitleWatermark: Codable, Hashable {
    enum Source: String, Codable, CaseIterable, Identifiable {
        case arabic, roman, chinese, custom
        var id: String { rawValue }
        var name: String {
            switch self {
            case .arabic: return "数字"
            case .roman: return "罗马数字"
            case .chinese: return "中文数字"
            case .custom: return "自定义文字"
            }
        }
    }

    var enabled = false
    var source: Source = .arabic
    var customText = "章"
    /// 正文字号的倍数
    var size: Double = 5
    var font = "Georgia-Bold"
    var color: TitleColor = .theme(.accent, 0.12)
    var align: TitleAlign = .center
    var offsetX: Double = 0
    var offsetY: Double = 0
    var italic = false
}

struct TitleDropCap: Codable, Hashable {
    enum Style: String, Codable, CaseIterable, Identifiable {
        case plain, filled, outlined
        var id: String { rawValue }
        var name: String {
            switch self {
            case .plain: return "纯文字"
            case .filled: return "色块底"
            case .outlined: return "方框"
            }
        }
    }

    var enabled = false
    /// 下沉几行（2～4）
    var lines = 2
    /// 字体（title = 跟随章名字体）
    var font = TitleFonts.followName
    var weight = 700
    var color: TitleColor = .theme(.accent)
    var style: Style = .plain
    var boxColor: TitleColor = .theme(.accent, 0.14)
}

// MARK: - 一套标题样式

struct ChapterTitleStyle: Codable, Hashable, Identifiable {
    var id = UUID().uuidString
    var name = "新标题样式"
    var group = ""
    var summary = ""
    var layout = TitleLayout()
    var numbering = TitleNumbering()
    var volume = TitleVolume()
    var cleanup = TitleCleanup()
    var numberText: TitleTextStyle = .small()
    var nameText = TitleTextStyle()
    var subtitleText: TitleTextStyle = .small(.theme(.muted), scale: 0.78, weight: 400, spacing: 0.04)
    var box = TitleBox()
    var header = TitleHeader()
    var ornament = TitleOrnament()
    var corners = TitleCorners()
    var watermark = TitleWatermark()
    var dropCap = TitleDropCap()
    /// 深色主题下自动调整自定义颜色
    var autoDark = true

    var isPreset: Bool { id.hasPrefix(TitlePresets.prefix) }
}

// MARK: - 宽松解码：新版本加字段、旧数据缺字段都不会解码失败

enum TitleCodec {
    static func decode<T: Codable>(_ type: T.Type, from object: Any, defaults: T) -> T? {
        guard let base = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(defaults)) else { return nil }
        let merged = merge(base, object)
        guard JSONSerialization.isValidJSONObject(merged),
              let data = try? JSONSerialization.data(withJSONObject: merged) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func style(from object: Any) -> ChapterTitleStyle? {
        decode(ChapterTitleStyle.self, from: migrated(object), defaults: ChapterTitleStyle())
    }

    /// 旧数据升级：v0.60.2 及以前的「出血」同时包含「顶到屏幕上边」，拆成两个开关后保持原来的意思
    static func migrated(_ object: Any) -> Any {
        guard var root = object as? [String: Any], var header = root["header"] as? [String: Any] else { return object }
        if header["bleedTop"] == nil, (header["bleed"] as? Bool) == true {
            header["bleedTop"] = true
            root["header"] = header
        }
        return root
    }

    private static func merge(_ base: Any, _ incoming: Any) -> Any {
        guard let b = base as? [String: Any], let i = incoming as? [String: Any] else { return incoming }
        var result = b
        for (key, value) in i {
            if let existing = b[key] { result[key] = merge(existing, value) } else { result[key] = value }
        }
        return result
    }
}

// MARK: - 标题识别：卷 / 章 / 特殊章 / 无序号

struct ParsedTitle: Hashable {
    enum Kind: Hashable { case chapter, volume, special, plain }

    var kind: Kind = .plain
    var volumeLabel: String?
    var volumeNumber: Int?
    var volumeUnit = "卷"
    var volumeName: String?
    var numberLabel: String?
    var number: Int?
    var unit = "章"
    var name = ""
    var subtitle: String?
    /// 英文 Chapter 12 写法
    var english = false
}

enum TitleParser {
    static let digits = "0-9０-９零〇一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟"
    private static let separators = CharacterSet(charactersIn: " \u{3000}:：、.·．-—_|｜,，")
    private static let cache = NSCache<NSString, NSRegularExpression>()

    static func regex(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression? {
        let key = "\(options.rawValue)|" + pattern as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let value = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        cache.setObject(value, forKey: key)
        return value
    }

    private static func firstMatch(_ pattern: String, in text: String, options: NSRegularExpression.Options = []) -> NSTextCheckingResult? {
        regex(pattern, options: options)?.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length))
    }

    private static func group(_ match: NSTextCheckingResult, _ index: Int, in text: String) -> String? {
        guard index < match.numberOfRanges else { return nil }
        let range = match.range(at: index)
        guard range.location != NSNotFound else { return nil }
        return (text as NSString).substring(with: range)
    }

    private static func trimSeparators(_ text: String) -> String {
        text.trimmingCharacters(in: separators.union(.whitespacesAndNewlines))
    }

    static func parse(_ raw: String, cleanup: TitleCleanup) -> ParsedTitle {
        var result = ParsedTitle()
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // 自定义拆分规则优先
        if !cleanup.splitRegex.isEmpty, let match = firstMatch(cleanup.splitRegex, in: text), match.numberOfRanges >= 3 {
            let label = group(match, 1, in: text).map(trimSeparators) ?? ""
            result.name = group(match, 2, in: text).map(trimSeparators) ?? ""
            if !label.isEmpty {
                result.numberLabel = label
                result.kind = .chapter
                if let numberMatch = firstMatch("([\(digits)]+)", in: label), let value = group(numberMatch, 1, in: label) {
                    result.number = TitleNumber.parse(value)
                }
                if let unitMatch = firstMatch("[\(digits)]+\\s*([章节回话幕折篇集卷部])", in: label), let unit = group(unitMatch, 1, in: label) {
                    result.unit = unit
                }
            }
            splitSubtitle(&result, cleanup: cleanup)
            return result
        }

        // 卷：第一卷 / 卷一 / Volume 1 / Book 2 / Part 3
        let volumePatterns = [
            "^(第\\s*([\(digits)]+)\\s*([卷部集]))",
            "^((卷)\\s*([\(digits)]+))",
            "^((?:Volume|VOLUME|Vol\\.?|Book|BOOK|Part|PART)\\s+([0-9]+|[IVXLCDMivxlcdm]+))\\b",
        ]
        for (index, pattern) in volumePatterns.enumerated() {
            guard let match = firstMatch(pattern, in: text) else { continue }
            result.volumeLabel = group(match, 1, in: text)
            if index == 1 {
                result.volumeNumber = group(match, 3, in: text).flatMap(TitleNumber.parse)
                result.volumeUnit = "卷"
            } else if index == 0 {
                result.volumeNumber = group(match, 2, in: text).flatMap(TitleNumber.parse)
                result.volumeUnit = group(match, 3, in: text) ?? "卷"
            } else {
                result.volumeNumber = group(match, 2, in: text).flatMap(TitleNumber.parse)
                result.volumeUnit = "卷"
            }
            text = String((text as NSString).substring(from: NSMaxRange(match.range(at: 0))))
            break
        }

        // 章：第十二章 / 第12回 / Chapter 12 / 12. / 十二、
        let chapterAnywhere = "(第\\s*([\(digits)]+)\\s*([章节回话幕折篇]))"
        if result.volumeLabel != nil {
            if let match = firstMatch(chapterAnywhere, in: text) {
                let before = (text as NSString).substring(to: match.range.location)
                let name = trimSeparators(before)
                result.volumeName = name.isEmpty ? nil : name
                text = (text as NSString).substring(from: match.range.location)
            } else if let match = firstMatch("(?:Chapter|CHAPTER)\\s+[0-9IVXLCDM]+", in: text) {
                let before = (text as NSString).substring(to: match.range.location)
                let name = trimSeparators(before)
                result.volumeName = name.isEmpty ? nil : name
                text = (text as NSString).substring(from: match.range.location)
            } else {
                let name = trimSeparators(text)
                result.kind = .volume
                result.volumeName = name.isEmpty ? nil : name
                return result
            }
        }
        text = text.trimmingCharacters(in: .whitespaces)

        if let match = firstMatch("^(第\\s*([\(digits)]+)\\s*([章节回话幕折篇集]))", in: text) {
            result.kind = .chapter
            result.numberLabel = group(match, 1, in: text)
            result.number = group(match, 2, in: text).flatMap(TitleNumber.parse)
            result.unit = group(match, 3, in: text) ?? "章"
            result.name = trimSeparators((text as NSString).substring(from: NSMaxRange(match.range)))
        } else if let match = firstMatch("^((?:Chapter|CHAPTER|chapter|Ch\\.|CH\\.)\\s*([0-9]+|[IVXLCDMivxlcdm]+|[A-Za-z]+(?:-[A-Za-z]+)?)\\b)", in: text) {
            let value = group(match, 2, in: text) ?? ""
            if let number = TitleNumber.parse(value) ?? TitleNumber.parseEnglish(value) {
                result.kind = .chapter
                result.english = true
                result.numberLabel = group(match, 1, in: text)
                result.number = number
                result.unit = "章"
                result.name = trimSeparators((text as NSString).substring(from: NSMaxRange(match.range)))
            } else {
                result.name = text
            }
        } else if let match = firstMatch("^(序章|序言|序幕|序|楔子|引子|引言|前言|开篇|尾声|后记|终章|大结局|番外[\(digits)]*|外传[\(digits)]*|附录[\(digits)]*|间章|幕间|完本感言|上架感言|Prologue|Epilogue|Interlude|Preface|Afterword)(?=$|[\\s\u{3000}:：、.·\\-—_|｜])", in: text) {
            result.kind = .special
            result.numberLabel = group(match, 1, in: text)
            result.name = trimSeparators((text as NSString).substring(from: NSMaxRange(match.range)))
        } else if let match = firstMatch("^([0-9０-９]{1,5})(?:[.．、:：\\s\u{3000}]+|$)", in: text) {
            result.kind = .chapter
            result.numberLabel = group(match, 1, in: text)
            result.number = group(match, 1, in: text).flatMap(TitleNumber.parse)
            result.unit = "章"
            result.name = trimSeparators((text as NSString).substring(from: NSMaxRange(match.range)))
        } else if let match = firstMatch("^([零〇一二两三四五六七八九十百千]{1,8})[、.．:：]\\s*", in: text) {
            result.kind = .chapter
            result.numberLabel = group(match, 1, in: text)
            result.number = group(match, 1, in: text).flatMap(TitleNumber.parse)
            result.unit = "章"
            result.name = trimSeparators((text as NSString).substring(from: NSMaxRange(match.range)))
        } else {
            result.kind = .plain
            result.name = text
        }
        splitSubtitle(&result, cleanup: cleanup)
        return result
    }

    private static func splitSubtitle(_ result: inout ParsedTitle, cleanup: TitleCleanup) {
        guard cleanup.subtitle == .split || cleanup.subtitle == .both else { return }
        let name = result.name
        for mark in ["——", "──", " — ", " - ", "：", ": ", "｜", " | "] {
            guard let range = name.range(of: mark) else { continue }
            let head = trimSeparators(String(name[..<range.lowerBound]))
            let tail = trimSeparators(String(name[range.upperBound...]))
            guard !head.isEmpty, !tail.isEmpty else { continue }
            result.name = head
            result.subtitle = tail
            return
        }
    }

    // MARK: 清洗

    static func clean(_ raw: String, cleanup: TitleCleanup, readerConversion: ChineseConversion) -> String {
        var text = raw.replacingOccurrences(of: "\u{2028}", with: " ").replacingOccurrences(of: "\n", with: " ")
        switch cleanup.conversion {
        case 1: text = ChineseConverter.shared.convert(text, mode: .toSimplified)
        case 2: text = ChineseConverter.shared.convert(text, mode: .toTraditional)
        default:
            // 跟随阅读设置：EPUB 的标题在繁简转换之前就画成了图，这里要自己转（TXT 的标题已转过，再转一次结果不变）
            if readerConversion != .off { text = ChineseConverter.shared.convert(text, mode: readerConversion) }
        }
        if !cleanup.removeRegex.isEmpty, let expression = regex(cleanup.removeRegex) {
            text = expression.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "")
        }
        let words = cleanup.junkWords.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "，" || $0 == "\n" }).map(String.init)
        if cleanup.removeNotes {
            // 末尾括号里有杂字或求票类说明：整段括号删掉
            let keywords = (words + ["求", "加更", "月票", "打赏", "盟主", "感谢", "更新", "推荐票", "订阅"])
                .map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
            let pattern = "[\\s\u{3000}]*[（(【\\[〔{<《][^（）()【】\\[\\]〔〕{}<>《》]*(?:\(keywords))[^（）()【】\\[\\]〔〕{}<>《》]*[）)】\\]〕}>》]"
            if let expression = regex(pattern) {
                text = expression.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "")
            }
        }
        // 杂字只在标题末尾时删除（避免误删「三更半夜」这类正文用词）
        let tail = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{3000}，,。.!！~～-—_·"))
        var trimmed = true
        while trimmed {
            trimmed = false
            text = text.trimmingCharacters(in: tail)
            for word in words where !word.isEmpty && text.hasSuffix(word) && text.count > word.count {
                text = String(text.dropLast(word.count))
                trimmed = true
            }
        }
        if cleanup.collapseSpaces, let expression = regex("[\\s\u{3000}]+") {
            text = expression.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: " ")
        }
        text = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}")))
        if cleanup.trimPunctuation {
            text = text.trimmingCharacters(in: CharacterSet(charactersIn: "，,。、;；·-—_ \u{3000}"))
        }
        return text.isEmpty ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : text
    }
}

// MARK: - 数字识别与改写

enum TitleNumber {
    private static let chineseDigits: [Character: Int] = [
        "零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9,
        "壹": 1, "贰": 2, "叁": 3, "肆": 4, "伍": 5, "陆": 6, "柒": 7, "捌": 8, "玖": 9,
    ]
    private static let chineseUnits: [Character: Int] = ["十": 10, "拾": 10, "百": 100, "佰": 100, "千": 1000, "仟": 1000]

    static func parse(_ raw: String) -> Int? {
        let text = raw.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        // 全角数字转半角
        let halfWidth = String(text.unicodeScalars.map { scalar -> Character in
            if scalar.value >= 0xFF10 && scalar.value <= 0xFF19, let s = UnicodeScalar(scalar.value - 0xFF10 + 0x30) {
                return Character(s)
            }
            return Character(scalar)
        })
        if let value = Int(halfWidth) { return value }
        if let roman = parseRoman(halfWidth) { return roman }
        return parseChinese(halfWidth)
    }

    static func parseChinese(_ text: String) -> Int? {
        var total = 0
        var section = 0
        var current = 0
        var seen = false
        // 「一二三」这种逐位写法
        if text.count > 1, text.allSatisfy({ chineseDigits[$0] != nil }) {
            var value = 0
            for char in text { value = value * 10 + (chineseDigits[char] ?? 0) }
            return value
        }
        for char in text {
            if let digit = chineseDigits[char] {
                current = digit
                seen = true
            } else if let unit = chineseUnits[char] {
                section += (current == 0 && !seen ? 1 : (current == 0 ? 1 : current)) * unit
                current = 0
                seen = true
            } else if char == "万" {
                total += (section + current) * 10000
                section = 0
                current = 0
                seen = true
            } else {
                return nil
            }
        }
        guard seen else { return nil }
        return total + section + current
    }

    static func parseRoman(_ text: String) -> Int? {
        let map: [Character: Int] = ["I": 1, "V": 5, "X": 10, "L": 50, "C": 100, "D": 500, "M": 1000]
        let upper = text.uppercased()
        guard !upper.isEmpty, upper.allSatisfy({ map[$0] != nil }) else { return nil }
        var total = 0
        var previous = 0
        for char in upper.reversed() {
            let value = map[char] ?? 0
            if value < previous { total -= value } else { total += value; previous = value }
        }
        return total > 0 && roman(total, lower: false) == upper ? total : nil
    }

    private static let ones = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
                               "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
    private static let tens = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]

    static func parseEnglish(_ text: String) -> Int? {
        let lower = text.lowercased()
        if let index = ones.firstIndex(of: lower) { return index }
        if let index = tens.firstIndex(of: lower), index >= 2 { return index * 10 }
        let parts = lower.split(separator: "-").map(String.init)
        if parts.count == 2, let t = tens.firstIndex(of: parts[0]), t >= 2, let o = ones.firstIndex(of: parts[1]), o < 10 {
            return t * 10 + o
        }
        return nil
    }

    static func format(_ value: Int, as numeral: TitleNumeral, pad: Int = 0) -> String {
        switch numeral {
        case .original, .arabic:
            let text = String(value)
            return pad > text.count ? String(repeating: "0", count: pad - text.count) + text : text
        case .chinese: return chinese(value, formal: false)
        case .chineseFormal: return chinese(value, formal: true)
        case .roman: return value > 0 && value < 4000 ? roman(value, lower: false) : String(value)
        case .romanLower: return value > 0 && value < 4000 ? roman(value, lower: true) : String(value)
        case .english: return english(value)
        case .circled: return circled(value)
        }
    }

    static func roman(_ value: Int, lower: Bool) -> String {
        let table: [(Int, String)] = [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"),
                                      (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")]
        var rest = value
        var text = ""
        for (number, symbol) in table {
            while rest >= number { text += symbol; rest -= number }
        }
        return lower ? text.lowercased() : text
    }

    static func chinese(_ value: Int, formal: Bool) -> String {
        guard value > 0 else { return formal ? "零" : "零" }
        let digits = formal ? ["零", "壹", "贰", "叁", "肆", "伍", "陆", "柒", "捌", "玖"]
                            : ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九"]
        let units = formal ? ["", "拾", "佰", "仟"] : ["", "十", "百", "千"]
        func section(_ n: Int) -> String {
            var text = ""
            var zero = false
            for position in stride(from: 3, through: 0, by: -1) {
                let divisor = Int(pow(10.0, Double(position)))
                let digit = (n / divisor) % 10
                if digit == 0 {
                    if !text.isEmpty { zero = true }
                } else {
                    if zero { text += digits[0]; zero = false }
                    text += digits[digit] + units[position]
                }
            }
            return text
        }
        var text = ""
        let high = value / 10000
        let low = value % 10000
        if high > 0 {
            text = section(high) + "万"
            if low > 0 && low < 1000 { text += digits[0] }
        }
        if low > 0 { text += section(low) }
        // 十几：一十二 → 十二（大写保留「壹拾贰」的写法时也去掉开头的壹）
        if value >= 10 && value < 20 {
            text = String(text.dropFirst())
        }
        return text
    }

    static func english(_ value: Int) -> String {
        func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
        guard value >= 0 && value < 1000 else { return String(value) }
        if value < 20 { return capitalized(ones[value]) }
        if value < 100 {
            let t = tens[value / 10]
            return capitalized(value % 10 == 0 ? t : t + "-" + ones[value % 10])
        }
        let rest = value % 100
        let head = ones[value / 100] + " hundred"
        return capitalized(rest == 0 ? head : head + " and " + english(rest).lowercased())
    }

    static func circled(_ value: Int) -> String {
        if value >= 1 && value <= 20, let scalar = UnicodeScalar(0x2460 + value - 1) { return String(Character(scalar)) }
        if value >= 21 && value <= 35, let scalar = UnicodeScalar(0x3251 + value - 21) { return String(Character(scalar)) }
        if value >= 36 && value <= 50, let scalar = UnicodeScalar(0x32B1 + value - 36) { return String(Character(scalar)) }
        return String(value)
    }

    /// 按模板写出序号：{n} 数字，{u} 单位
    static func render(template: String, number: Int, unit: String, numeral: TitleNumeral, pad: Int) -> String {
        template.replacingOccurrences(of: "{n}", with: format(number, as: numeral, pad: pad))
            .replacingOccurrences(of: "{u}", with: unit)
    }
}

// MARK: - 最终显示的文字

/// 一章标题按样式处理后的各部分文字
struct TitleDisplayParts: Hashable {
    var kind: ParsedTitle.Kind = .plain
    var volume: String?
    var number: String?
    var name: String = ""
    var subtitle: String?
    var arabic: Int?

    static func make(title: String, subtitle extra: String?, style: ChapterTitleStyle,
                     readerConversion: ChineseConversion) -> TitleDisplayParts {
        let cleaned = TitleParser.clean(title, cleanup: style.cleanup, readerConversion: readerConversion)
        let parsed = TitleParser.parse(cleaned, cleanup: style.cleanup)
        var parts = TitleDisplayParts()
        parts.kind = parsed.kind
        parts.arabic = parsed.number

        // 卷
        if let label = parsed.volumeLabel {
            var text = label
            if style.volume.numeral != .original, let number = parsed.volumeNumber {
                text = TitleNumber.render(template: style.volume.template, number: number, unit: parsed.volumeUnit,
                                          numeral: style.volume.numeral, pad: 0)
            }
            if let name = parsed.volumeName, !name.isEmpty { text += " " + name }
            parts.volume = text
        }

        // 序号
        switch parsed.kind {
        case .chapter:
            if let number = parsed.number, style.numbering.numeral != .original {
                parts.number = TitleNumber.render(template: style.numbering.template, number: number, unit: parsed.unit,
                                                  numeral: style.numbering.numeral, pad: style.numbering.padDigits)
            } else {
                parts.number = parsed.numberLabel
            }
        case .special:
            if style.numbering.specialAsNumber {
                parts.number = parsed.numberLabel
            } else {
                parts.number = nil
            }
        case .volume, .plain:
            parts.number = nil
        }

        var name = parsed.name
        if parsed.kind == .special, !style.numbering.specialAsNumber {
            name = [parsed.numberLabel ?? "", parsed.name].filter { !$0.isEmpty }.joined(separator: " ")
        }
        if parsed.kind == .volume {
            // 卷首页：卷序号当「序号」，卷名当「章名」
            parts.number = parts.volume.map { _ -> String in
                if style.volume.numeral != .original, let number = parsed.volumeNumber {
                    return TitleNumber.render(template: style.volume.template, number: number, unit: parsed.volumeUnit,
                                              numeral: style.volume.numeral, pad: 0)
                }
                return parsed.volumeLabel ?? ""
            }
            name = parsed.volumeName ?? ""
            parts.volume = nil
        }
        if name.isEmpty, parsed.kind == .chapter, style.layout.arrangement == .nameOnly {
            name = parts.number ?? ""
        }
        if !name.isEmpty { name = style.cleanup.namePrefix + name + style.cleanup.nameSuffix }
        parts.name = name
        if style.volume.mode == .hide { parts.volume = nil }

        var subtitles: [String] = []
        if let sub = parsed.subtitle, !sub.isEmpty { subtitles.append(sub) }
        if let extra, !extra.isEmpty, style.cleanup.subtitle == .firstLine || style.cleanup.subtitle == .both {
            subtitles.append(extra)
        }
        parts.subtitle = subtitles.isEmpty ? nil : subtitles.joined(separator: "\n")
        return parts
    }

    /// 可读的一行（预览、无障碍用）
    var plain: String {
        [volume, number, name, subtitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}
