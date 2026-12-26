import SwiftUI
import UIKit
import UniformTypeIdentifiers

// 外观主题（参照 主流阅读软件 iOS 移植版的「外观主题」设计，代码按本 App 结构自写）：
// 主题切换（配色色块、单独设置深色主题、跟随系统、绑定阅读主题）、书架、默认封面、启动图、
// 颜色与字体、页面背景、界面效果、卡片背景，以及导出 / 分享码 / 导入 / 重置。
// 默认主题（经典）完全保持原来的系统外观：系统背景、液态玻璃卡片、系统文字颜色。

// MARK: - 颜色工具

enum AppThemeColor {
    static func isValid(_ hex: String) -> Bool {
        hex.utf8.count == 6 && hex.utf8.allSatisfy { (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }
    }

    static func components(_ hex: String) -> (Double, Double, Double) {
        guard isValid(hex), let value = UInt32(hex, radix: 16) else { return (0, 0, 0) }
        return (Double((value >> 16) & 255) / 255, Double((value >> 8) & 255) / 255, Double(value & 255) / 255)
    }

    static func color(_ hex: String) -> Color {
        let (r, g, b) = components(hex)
        return Color(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }

    static func uiColor(_ hex: String) -> UIColor {
        let (r, g, b) = components(hex)
        return UIColor(red: r, green: g, blue: b, alpha: 1)
    }

    static func hex(_ color: Color, scheme: ColorScheme) -> String {
        let native = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard native.getRed(&r, green: &g, blue: &b, alpha: &a), r.isFinite, g.isFinite, b.isFinite else { return "000000" }
        return String(format: "%02X%02X%02X", Int((min(max(r, 0), 1) * 255).rounded()),
                      Int((min(max(g, 0), 1) * 255).rounded()), Int((min(max(b, 0), 1) * 255).rounded()))
    }

    static func luminance(_ hex: String) -> Double {
        let (r, g, b) = components(hex)
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    static func contrast(_ a: String, _ b: String) -> Double {
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// 从图片取色（v0.66.0）：缩成 32×32 读像素，平均色作底色，饱和度最高的一簇作强调色。取不到时返回 nil
    static func extract(from image: UIImage) -> (average: String, accent: String)? {
        guard let cgImage = image.cgImage else { return nil }
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        var sum = (0.0, 0.0, 0.0)
        var count = 0.0
        // 强调色：按色相分 12 格，累计「饱和度 × 亮度」，取权重最大的一格的平均色
        var buckets = [(r: Double, g: Double, b: Double, weight: Double)](repeating: (0, 0, 0, 0), count: 12)
        for index in 0..<(side * side) {
            let alpha = Double(pixels[index * 4 + 3]) / 255
            guard alpha > 0.5 else { continue }
            let r = Double(pixels[index * 4]) / 255 / alpha
            let g = Double(pixels[index * 4 + 1]) / 255 / alpha
            let b = Double(pixels[index * 4 + 2]) / 255 / alpha
            sum.0 += r; sum.1 += g; sum.2 += b; count += 1
            let maxC = max(r, g, b), minC = min(r, g, b)
            let saturation = maxC > 0 ? (maxC - minC) / maxC : 0
            guard saturation > 0.2, maxC > 0.2 else { continue }
            var hue: Double
            let delta = maxC - minC
            if maxC == r { hue = (g - b) / delta } else if maxC == g { hue = 2 + (b - r) / delta } else { hue = 4 + (r - g) / delta }
            hue = (hue / 6).truncatingRemainder(dividingBy: 1)
            if hue < 0 { hue += 1 }
            let slot = min(Int(hue * 12), 11)
            let weight = saturation * maxC
            buckets[slot].r += r * weight
            buckets[slot].g += g * weight
            buckets[slot].b += b * weight
            buckets[slot].weight += weight
        }
        guard count > 0 else { return nil }
        func hexOf(_ r: Double, _ g: Double, _ b: Double) -> String {
            func c(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
            return String(format: "%02X%02X%02X", c(r), c(g), c(b))
        }
        let average = hexOf(sum.0 / count, sum.1 / count, sum.2 / count)
        let best = buckets.max { $0.weight < $1.weight }
        let accent: String
        if let best, best.weight > 0.5 {
            accent = hexOf(best.r / best.weight, best.g / best.weight, best.b / best.weight)
        } else {
            // 几乎没有颜色的图（黑白、灰）：强调色用加深的平均色
            accent = mix(average, "000000", fraction: 0.55)
        }
        return (average, accent)
    }

    static func foreground(over backgrounds: [String]) -> String {
        let black = backgrounds.map { contrast("101010", $0) }.min() ?? 21
        let white = backgrounds.map { contrast("F5F5F5", $0) }.min() ?? 21
        return black >= white ? "101010" : "F5F5F5"
    }

    static func mix(_ a: String, _ b: String, fraction: Double) -> String {
        let x = components(a), y = components(b), t = min(max(fraction, 0), 1)
        func channel(_ a: Double, _ b: Double) -> Int { Int(((a * (1 - t) + b * t) * 255).rounded()) }
        return String(format: "%02X%02X%02X", channel(x.0, y.0), channel(x.1, y.1), channel(x.2, y.2))
    }
}

// MARK: - 色板

enum AppThemeBackgroundStyle: String, Codable {
    case solid, gradient
}

struct AppThemeSwatches: Codable, Equatable {
    var background: String
    var backgroundEnd: String
    var surface: String
    var accent: String
    var primaryText: String? = nil
    var secondaryText: String? = nil
    var tertiaryText: String? = nil
    var border: String? = nil
    var cardRadius: Double? = nil

    var allColors: [String] {
        [background, backgroundEnd, surface, accent] + [primaryText, secondaryText, tertiaryText, border].compactMap { $0 }
    }

    func readableBackgrounds(style: AppThemeBackgroundStyle) -> [String] {
        style == .gradient
            ? [surface] + (0...8).map { AppThemeColor.mix(background, backgroundEnd, fraction: Double($0) / 8) }
            : [background, surface]
    }

    func resolvedPrimary(style: AppThemeBackgroundStyle) -> String {
        primaryText ?? AppThemeColor.foreground(over: readableBackgrounds(style: style))
    }

    func resolvedSecondary(style: AppThemeBackgroundStyle) -> String {
        if let secondaryText { return secondaryText }
        let primary = resolvedPrimary(style: style)
        let muted = AppThemeColor.mix(primary, surface, fraction: 0.4)
        let readable = readableBackgrounds(style: style).allSatisfy { AppThemeColor.contrast(muted, $0) >= 3 }
        return readable ? muted : AppThemeColor.mix(primary, surface, fraction: 0.2)
    }

    func resolvedTertiary(style: AppThemeBackgroundStyle) -> String {
        tertiaryText ?? AppThemeColor.mix(resolvedSecondary(style: style), background, fraction: 0.35)
    }
}

// MARK: - 主题切换配色

/// 「主题切换」里的一套配色：海洋蓝、落日橙……以及「新建」的配色。只决定强调色与页面底色。
struct ThemeColorPreset: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var accent: String
    var tileStart: String
    var tileEnd: String
    var darkAccent: String
    var darkBackground: String
    var darkBackgroundEnd: String
    var darkSurface: String

    static let maximumCustom = 24
    static let customPrefix = "custom."

    var isCustom: Bool { id.hasPrefix(Self.customPrefix) }

    var isValid: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !id.isEmpty && id.count <= 80 && !trimmed.isEmpty && trimmed.count <= 20
            && [accent, tileStart, tileEnd, darkAccent, darkBackground, darkBackgroundEnd, darkSurface].allSatisfy(AppThemeColor.isValid)
    }

    var lightBackground: String { AppThemeColor.mix(tileStart, "FFFFFF", fraction: 0.35) }
    var lightBackgroundEnd: String { AppThemeColor.mix(tileEnd, "FFFFFF", fraction: 0.6) }

    /// 新建：只选名称、强调色和底色，深色版本自动推算
    static func custom(name: String, accent: String, background: String, id: String? = nil) -> ThemeColorPreset {
        ThemeColorPreset(
            id: id ?? customPrefix + UUID().uuidString.lowercased(),
            name: name,
            accent: accent,
            tileStart: background,
            tileEnd: AppThemeColor.mix(background, accent, fraction: 0.08),
            darkAccent: AppThemeColor.mix(accent, "FFFFFF", fraction: 0.2),
            darkBackground: AppThemeColor.mix("0E0E10", accent, fraction: 0.10),
            darkBackgroundEnd: AppThemeColor.mix("0E0E10", accent, fraction: 0.18),
            darkSurface: AppThemeColor.mix("1C1C1E", accent, fraction: 0.14))
    }

    static let builtIns: [ThemeColorPreset] = [
        ThemeColorPreset(id: "ocean", name: "海洋蓝", accent: "007AFF", tileStart: "CBE5F4", tileEnd: "CAEEEC",
                         darkAccent: "3D9BFF", darkBackground: "0C1724", darkBackgroundEnd: "112434", darkSurface: "1A2C3E"),
        ThemeColorPreset(id: "sunset", name: "落日橙", accent: "FF5F2F", tileStart: "FDDDCF", tileEnd: "FED2D8",
                         darkAccent: "FF8257", darkBackground: "22130E", darkBackgroundEnd: "2E1A17", darkSurface: "3B241E"),
        ThemeColorPreset(id: "forest", name: "森林绿", accent: "2CBC4D", tileStart: "D6EFD4", tileEnd: "DDEED1",
                         darkAccent: "4CD46B", darkBackground: "0D1E13", darkBackgroundEnd: "142A1A", darkSurface: "1E3525"),
        ThemeColorPreset(id: "lavender", name: "薰衣草", accent: "A248D9", tileStart: "E6D9F9", tileEnd: "EBD9FA",
                         darkAccent: "BF7DEB", darkBackground: "1A1324", darkBackgroundEnd: "251A33", darkSurface: "312542"),
        ThemeColorPreset(id: "rose", name: "玫瑰粉", accent: "FF2548", tileStart: "FCDDE7", tileEnd: "F9DEEF",
                         darkAccent: "FF5C78", darkBackground: "241016", darkBackgroundEnd: "321820", darkSurface: "40222C"),
        ThemeColorPreset(id: "amber", name: "琥珀金", accent: "FB8800", tileStart: "FAEED0", tileEnd: "F6E9D3",
                         darkAccent: "FFA733", darkBackground: "221A0B", darkBackgroundEnd: "2E2311", darkSurface: "3C2F19"),
    ]

    static func all(_ custom: ThemeCustomization) -> [ThemeColorPreset] {
        builtIns + (custom.customColorThemes ?? [])
    }

    static func find(_ id: String?, in custom: ThemeCustomization) -> ThemeColorPreset? {
        guard let id else { return nil }
        return all(custom).first { $0.id == id }
    }

    /// 把选中的配色写进主题的亮 / 深色色板（其它设置不动）
    static func apply(_ custom: ThemeCustomization, to theme: inout AppTheme) {
        guard let light = find(custom.colorThemeID, in: custom) else { return }
        let dark = custom.separateDarkTheme ? (find(custom.darkColorThemeID, in: custom) ?? light) : light
        theme.backgroundStyle = .gradient
        theme.light.background = light.lightBackground
        theme.light.backgroundEnd = light.lightBackgroundEnd
        theme.light.surface = "FFFFFF"
        theme.light.accent = light.accent
        theme.dark.background = dark.darkBackground
        theme.dark.backgroundEnd = dark.darkBackgroundEnd
        theme.dark.surface = dark.darkSurface
        theme.dark.accent = dark.darkAccent
    }
}

// MARK: - 外观设置

/// 「从背景图取色」之前的配色（v0.66.1）：取色只改底色、强调色和文字颜色，这里记下原来的值；
/// 取色用的那张背景图被移除或换掉时自动恢复，也可以在页面背景里手动恢复
struct ThemePaletteSnapshot: Codable, Equatable {
    struct Colors: Codable, Equatable {
        var background: String
        var backgroundEnd: String
        var accent: String
        var primaryText: String?
        var secondaryText: String?
        var tertiaryText: String?

        init(_ swatches: AppThemeSwatches) {
            background = swatches.background
            backgroundEnd = swatches.backgroundEnd
            accent = swatches.accent
            primaryText = swatches.primaryText
            secondaryText = swatches.secondaryText
            tertiaryText = swatches.tertiaryText
        }

        func restore(into swatches: inout AppThemeSwatches) {
            swatches.background = background
            swatches.backgroundEnd = backgroundEnd
            swatches.accent = accent
            swatches.primaryText = primaryText
            swatches.secondaryText = secondaryText
            swatches.tertiaryText = tertiaryText
        }

        var isValid: Bool {
            [background, backgroundEnd, accent].allSatisfy(AppThemeColor.isValid)
                && [primaryText, secondaryText, tertiaryText].compactMap { $0 }.allSatisfy(AppThemeColor.isValid)
        }
    }

    /// 取色用的背景图
    var imageID: String
    var backgroundStyle: AppThemeBackgroundStyle
    var light: Colors
    var dark: Colors
}

extension AppTheme {
    /// 「从背景图取色」前先记下原配色；已经记过（连续取色）就保留最早的那一份，只更新图片
    mutating func rememberPaletteBeforePicking(imageID: String) {
        if customization.paletteSnapshot == nil {
            customization.paletteSnapshot = ThemePaletteSnapshot(imageID: imageID, backgroundStyle: backgroundStyle,
                                                                 light: .init(light), dark: .init(dark))
        } else {
            customization.paletteSnapshot?.imageID = imageID
        }
    }

    /// 恢复取色前的配色；没有记录时什么都不做，返回 false
    @discardableResult
    mutating func restorePaletteBeforePicking() -> Bool {
        guard let snapshot = customization.paletteSnapshot else { return false }
        backgroundStyle = snapshot.backgroundStyle
        snapshot.light.restore(into: &light)
        snapshot.dark.restore(into: &dark)
        customization.paletteSnapshot = nil
        return true
    }

    /// 取色用的背景图已经不在任何页面上用了
    var paletteImageRemoved: Bool {
        guard let id = customization.paletteSnapshot?.imageID else { return false }
        let custom = customization
        if custom.pageBackgroundImage == id || custom.darkPageBackgroundImage == id { return false }
        return !(custom.pageBackgrounds ?? [:]).values.contains { $0.images.contains(id) }
    }
}

enum ThemeInterfaceEffect: String, Codable {
    /// 系统：本 App 原来的液态玻璃 / 毛玻璃
    case system, transparent, frosted
}

enum ThemeCardImageMode: String, Codable, CaseIterable, Identifiable {
    case fill, fit, stretch, tile
    var id: String { rawValue }
    var title: String {
        switch self {
        case .fill: return "填充"
        case .fit: return "适应"
        case .stretch: return "拉伸"
        case .tile: return "平铺"
        }
    }
}

/// 阅读页底栏样式：经典工具栏 / 聊天输入框式
enum ThemeReaderBarStyle: String, Codable, CaseIterable, Identifiable {
    case classic, chat
    var id: String { rawValue }
    var title: String { self == .classic ? "经典" : "聊天输入框" }
}

/// 阅读工具栏里可换图标的四个按钮
enum ThemeReaderToolbarItem: String, CaseIterable, Identifiable {
    case toc, tts, search, style
    var id: String { rawValue }
    var title: String {
        switch self {
        case .toc: return "目录"
        case .tts: return "朗读"
        case .search: return "搜索"
        case .style: return "设置"
        }
    }
    var symbol: String {
        switch self {
        case .toc: return "list.bullet"
        case .tts: return "speaker.wave.2"
        case .search: return "magnifyingglass"
        case .style: return "textformat.size"
        }
    }
    func key(dark: Bool) -> String { rawValue + (dark ? ".dark" : ".light") }
}

/// Tab 栏图标的四种状态
enum ThemeTabIconState: String, CaseIterable, Identifiable {
    case normal, selected, darkNormal, darkSelected
    var id: String { rawValue }
    var title: String {
        switch self {
        case .normal: return "未选中"
        case .selected: return "选中"
        case .darkNormal: return "深色未选中"
        case .darkSelected: return "深色选中"
        }
    }
    var isSelected: Bool { self == .selected || self == .darkSelected }
    var isDark: Bool { self == .darkNormal || self == .darkSelected }
    static func state(selected: Bool, dark: Bool) -> ThemeTabIconState {
        dark ? (selected ? .darkSelected : .darkNormal) : (selected ? .selected : .normal)
    }
    /// 没设置这个状态的图片时依次退回的状态
    var fallbacks: [ThemeTabIconState] {
        switch self {
        case .normal: return [.normal]
        case .selected: return [.selected, .normal]
        case .darkNormal: return [.darkNormal, .normal]
        case .darkSelected: return [.darkSelected, .selected, .darkNormal, .normal]
        }
    }
}

/// 书架顶部样式
enum ThemeShelfTopStyle: String, Codable, CaseIterable, Identifiable {
    case groupsAndSearch, groups, search, plain
    var id: String { rawValue }
    var title: String {
        switch self {
        case .groupsAndSearch: return "分类与搜索"
        case .groups: return "仅分类"
        case .search: return "仅搜索"
        case .plain: return "仅标题"
        }
    }
    var showsGroups: Bool { self == .groupsAndSearch || self == .groups }
    var showsSearch: Bool { self == .groupsAndSearch || self == .search }
}

/// 书架标签的文字颜色
enum ThemeTagColorStyle: String, Codable, CaseIterable, Identifiable {
    case colorful, text, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .colorful: return "彩色"
        case .text: return "文字色"
        case .custom: return "自定义"
        }
    }
}

/// 「页面背景」的编辑范围：全局默认或单独某个页面
enum ThemePageScope: String, Codable, CaseIterable, Identifiable {
    case global, shelf, notes, statistics, search, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .global: return "全局默认"
        case .shelf: return "书架"
        case .notes: return "笔记"
        case .statistics: return "统计"
        case .search: return "搜索"
        case .settings: return "我的"
        }
    }
}

struct ThemePageBackground: Codable, Equatable {
    var lightBackground: String? = nil
    var lightBackgroundEnd: String? = nil
    var darkBackground: String? = nil
    var darkBackgroundEnd: String? = nil
    var lightImage: String? = nil
    var darkImage: String? = nil

    var isEmpty: Bool { self == ThemePageBackground() }
    var colors: [String] { [lightBackground, lightBackgroundEnd, darkBackground, darkBackgroundEnd].compactMap { $0 } }
    var images: [String] { [lightImage, darkImage].compactMap { $0 } }
    var hasColors: Bool { !colors.isEmpty }
    func image(dark: Bool) -> String? { dark ? (darkImage ?? lightImage) : lightImage }
}

struct ThemeCustomization: Codable, Equatable {
    // 主题切换
    var colorThemeID: String? = nil
    var darkColorThemeID: String? = nil
    var separateDarkTheme = false
    var darkThemeFollowsSystem = true
    var bindReaderTheme = false
    var customColorThemes: [ThemeColorPreset]? = nil
    // 阅读界面
    var readerBarStyle: ThemeReaderBarStyle = .classic
    var readerToolbarIconSize: Double = 19
    /// 键为「toc.light」「tts.dark」等，值为主题图片标识
    var readerToolbarIcons: [String: String]? = nil
    // Tab 栏
    var showsSearchTab = true
    var tabBarMinimizesOnScroll = false
    var showTabLabels = true
    var classicTabBar = false
    var tabIconSize: Double = 24
    /// 键为「shelf.selected」「notes.darkNormal」等，值为主题图片标识
    var tabStateIcons: [String: String]? = nil
    // 书架
    var shelfColumns = 3
    var coverWidth: Double = 112
    var shelfTopStyle: ThemeShelfTopStyle = .groupsAndSearch
    var shelfShowTags = true
    var shelfTagColor: ThemeTagColorStyle = .colorful
    var shelfTagCustomColor = "007AFF"
    // 默认封面
    var defaultCoverImage: String? = nil
    var darkDefaultCoverImage: String? = nil
    var forceDefaultCover = false
    var coverCornerRadius: Double = 6
    // 启动图
    var launchEnabled = true
    var launchImage: String? = nil
    var darkLaunchImage: String? = nil
    // 颜色与字体
    var fontPostScriptName: String? = nil
    // 页面背景
    var pageBackgroundImage: String? = nil
    var darkPageBackgroundImage: String? = nil
    var backgroundImageOpacity: Double = 1
    /// 背景图模糊（0…1，对应 0…30 pt，v0.66.0）
    var backgroundImageBlur: Double = 0
    /// 背景图淡化：在图上盖一层主题底色（0…0.8，v0.66.0），花的背景图上文字也看得清
    var backgroundImageDim: Double = 0
    var pageBackgrounds: [String: ThemePageBackground]? = nil
    // 界面效果
    var effect: ThemeInterfaceEffect = .system
    var transparentOpacity: Double = 0
    var frostedOpacity: Double = 0.1
    var glowIntensity: Double = 0.6
    /// 光晕颜色（十六进制，v0.66.0）；nil = 跟随强调色
    var glowColor: String? = nil
    var readerPanelFollowsTheme = false
    var progressBarFollowsTheme = false
    // 卡片背景
    var customCard = false
    var cardOpacity: Double = 0.6
    var cardBorderOpacity: Double = 0.3
    var cardBorderWidth: Double = 0.7
    var cardImage: String? = nil
    var darkCardImage: String? = nil
    var cardImageMode: ThemeCardImageMode = .fill
    // 从背景图取色前的配色（v0.66.1）
    var paletteSnapshot: ThemePaletteSnapshot? = nil

    static let shelfColumnsRange = 2...6
    static let backgroundDimRange: ClosedRange<Double> = 0...0.8
    /// 背景图模糊的最大半径
    static let backgroundBlurMaxRadius: CGFloat = 30

    /// 光晕实际用的颜色：选了光晕颜色就用它，否则跟随强调色
    func glowTint(accent: Color) -> Color {
        glowColor.map { AppThemeColor.color($0) } ?? accent
    }
    static let coverWidthRange: ClosedRange<Double> = 60...180

    init() {}

    private enum CodingKeys: String, CodingKey {
        case colorThemeID, darkColorThemeID, separateDarkTheme, darkThemeFollowsSystem, bindReaderTheme, customColorThemes
        case readerBarStyle, readerToolbarIconSize, readerToolbarIcons
        case showsSearchTab, tabBarMinimizesOnScroll, showTabLabels, classicTabBar, tabIconSize, tabStateIcons
        case shelfColumns, coverWidth, shelfTopStyle, shelfShowTags, shelfTagColor, shelfTagCustomColor
        case defaultCoverImage, darkDefaultCoverImage, forceDefaultCover, coverCornerRadius
        case launchEnabled, launchImage, darkLaunchImage, fontPostScriptName
        case pageBackgroundImage, darkPageBackgroundImage, backgroundImageOpacity, backgroundImageBlur, backgroundImageDim, pageBackgrounds
        case effect, transparentOpacity, frostedOpacity, glowIntensity, glowColor, readerPanelFollowsTheme, progressBarFollowsTheme
        case customCard, cardOpacity, cardBorderOpacity, cardBorderWidth, cardImage, darkCardImage, cardImageMode
        case paletteSnapshot
    }

    /// 缺少的字段用默认值，取值超出范围时收回到范围内（导入别人的主题不会出错）
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
        }
        func o<T: Decodable>(_ key: CodingKeys) -> T? {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil
        }
        func unit(_ value: Double) -> Double { value.isFinite ? min(max(value, 0), 1) : 0 }
        colorThemeID = o(.colorThemeID)
        darkColorThemeID = o(.darkColorThemeID)
        separateDarkTheme = v(.separateDarkTheme, false)
        darkThemeFollowsSystem = v(.darkThemeFollowsSystem, true)
        bindReaderTheme = v(.bindReaderTheme, false)
        let presets: [ThemeColorPreset]? = o(.customColorThemes)
        customColorThemes = presets.map { Array($0.filter(\.isValid).prefix(ThemeColorPreset.maximumCustom)) }
        if customColorThemes?.isEmpty == true { customColorThemes = nil }
        readerBarStyle = v(.readerBarStyle, .classic)
        let toolbarSize = v(.readerToolbarIconSize, 19.0)
        readerToolbarIconSize = toolbarSize.isFinite ? min(max(toolbarSize, 12), 30) : 19
        let toolbarIcons: [String: String]? = o(.readerToolbarIcons)
        readerToolbarIcons = toolbarIcons?.filter { ThemeAssetStore.isValidID($0.value) }
        if readerToolbarIcons?.isEmpty == true { readerToolbarIcons = nil }
        showsSearchTab = v(.showsSearchTab, true)
        tabBarMinimizesOnScroll = v(.tabBarMinimizesOnScroll, false)
        showTabLabels = v(.showTabLabels, true)
        classicTabBar = v(.classicTabBar, false)
        let tabSize = v(.tabIconSize, 24.0)
        tabIconSize = tabSize.isFinite ? min(max(tabSize, 16), 36) : 24
        let tabIcons: [String: String]? = o(.tabStateIcons)
        tabStateIcons = tabIcons?.filter { ThemeAssetStore.isValidID($0.value) }
        if tabStateIcons?.isEmpty == true { tabStateIcons = nil }
        shelfTopStyle = v(.shelfTopStyle, .groupsAndSearch)
        shelfShowTags = v(.shelfShowTags, true)
        shelfTagColor = v(.shelfTagColor, .colorful)
        let tagColor = v(.shelfTagCustomColor, "007AFF")
        shelfTagCustomColor = AppThemeColor.isValid(tagColor) ? tagColor : "007AFF"
        shelfColumns = min(max(v(.shelfColumns, 3), Self.shelfColumnsRange.lowerBound), Self.shelfColumnsRange.upperBound)
        let width = v(.coverWidth, 112.0)
        coverWidth = width.isFinite ? min(max(width, Self.coverWidthRange.lowerBound), Self.coverWidthRange.upperBound) : 112
        defaultCoverImage = o(.defaultCoverImage)
        darkDefaultCoverImage = o(.darkDefaultCoverImage)
        forceDefaultCover = v(.forceDefaultCover, false)
        let radius = v(.coverCornerRadius, 6.0)
        coverCornerRadius = radius.isFinite ? min(max(radius, 0), 20) : 6
        launchEnabled = v(.launchEnabled, true)
        launchImage = o(.launchImage)
        darkLaunchImage = o(.darkLaunchImage)
        fontPostScriptName = o(.fontPostScriptName)
        pageBackgroundImage = o(.pageBackgroundImage)
        darkPageBackgroundImage = o(.darkPageBackgroundImage)
        backgroundImageOpacity = unit(v(.backgroundImageOpacity, 1.0))
        backgroundImageBlur = unit(v(.backgroundImageBlur, 0.0))
        backgroundImageDim = min(unit(v(.backgroundImageDim, 0.0)), Self.backgroundDimRange.upperBound)
        let pages: [String: ThemePageBackground]? = o(.pageBackgrounds)
        pageBackgrounds = pages?.filter { ThemePageScope(rawValue: $0.key) != nil && !$0.value.isEmpty
            && $0.value.colors.allSatisfy(AppThemeColor.isValid) }
        if pageBackgrounds?.isEmpty == true { pageBackgrounds = nil }
        effect = v(.effect, .system)
        transparentOpacity = unit(v(.transparentOpacity, 0.0))
        frostedOpacity = unit(v(.frostedOpacity, 0.1))
        glowIntensity = unit(v(.glowIntensity, 0.6))
        let glow: String? = o(.glowColor)
        glowColor = glow.flatMap { AppThemeColor.isValid($0) ? $0 : nil }
        readerPanelFollowsTheme = v(.readerPanelFollowsTheme, false)
        progressBarFollowsTheme = v(.progressBarFollowsTheme, false)
        customCard = v(.customCard, false)
        cardOpacity = unit(v(.cardOpacity, 0.6))
        cardBorderOpacity = unit(v(.cardBorderOpacity, 0.3))
        let border = v(.cardBorderWidth, 0.7)
        cardBorderWidth = border.isFinite ? min(max(border, 0), 4) : 0.7
        cardImage = o(.cardImage)
        darkCardImage = o(.darkCardImage)
        cardImageMode = v(.cardImageMode, .fill)
        let snapshot: ThemePaletteSnapshot? = o(.paletteSnapshot)
        paletteSnapshot = snapshot.flatMap { $0.light.isValid && $0.dark.isValid ? $0 : nil }
    }

    func pageBackground(_ scope: ThemePageScope) -> ThemePageBackground? {
        guard scope != .global, let value = pageBackgrounds?[scope.rawValue], !value.isEmpty else { return nil }
        return value
    }

    func pageBackgroundImage(dark: Bool) -> String? {
        dark ? (darkPageBackgroundImage ?? pageBackgroundImage) : pageBackgroundImage
    }

    func pageBackgroundImage(dark: Bool, scope: ThemePageScope) -> String? {
        pageBackground(scope)?.image(dark: dark) ?? pageBackgroundImage(dark: dark)
    }

    func hasPageBackground(scope: ThemePageScope) -> Bool {
        pageBackgroundImage != nil || darkPageBackgroundImage != nil || pageBackground(scope)?.images.isEmpty == false
    }

    func launchImage(dark: Bool) -> String? {
        guard launchEnabled else { return nil }
        return dark ? (darkLaunchImage ?? launchImage) : launchImage
    }

    func defaultCover(dark: Bool) -> String? {
        dark ? (darkDefaultCoverImage ?? defaultCoverImage) : defaultCoverImage
    }

    var hasDefaultCover: Bool { defaultCoverImage != nil || darkDefaultCoverImage != nil }

    func cardImage(dark: Bool) -> String? {
        dark ? (darkCardImage ?? cardImage) : cardImage
    }

    func readerToolbarIcon(_ item: ThemeReaderToolbarItem, dark: Bool) -> String? {
        let icons = readerToolbarIcons ?? [:]
        return dark ? (icons[item.key(dark: true)] ?? icons[item.key(dark: false)]) : icons[item.key(dark: false)]
    }

    func tabIcon(_ tabKey: String, state: ThemeTabIconState) -> String? {
        let icons = tabStateIcons ?? [:]
        for candidate in state.fallbacks {
            if let id = icons[tabKey + "." + candidate.rawValue] { return id }
        }
        return nil
    }

    var assetIDs: Set<String> {
        var ids = Set([defaultCoverImage, darkDefaultCoverImage, launchImage, darkLaunchImage,
                       pageBackgroundImage, darkPageBackgroundImage, cardImage, darkCardImage].compactMap { $0 })
        ids.formUnion((readerToolbarIcons ?? [:]).values)
        ids.formUnion((tabStateIcons ?? [:]).values)
        for value in (pageBackgrounds ?? [:]).values { ids.formUnion(value.images) }
        return ids
    }

    /// 导入主题时图片重新保存，标识会变
    mutating func remapAssets(_ map: (String) -> String?) {
        func remap(_ id: String?) -> String? { id.flatMap(map) }
        defaultCoverImage = remap(defaultCoverImage)
        darkDefaultCoverImage = remap(darkDefaultCoverImage)
        launchImage = remap(launchImage)
        darkLaunchImage = remap(darkLaunchImage)
        pageBackgroundImage = remap(pageBackgroundImage)
        darkPageBackgroundImage = remap(darkPageBackgroundImage)
        cardImage = remap(cardImage)
        darkCardImage = remap(darkCardImage)
        func remapDictionary(_ value: [String: String]?) -> [String: String]? {
            var result: [String: String] = [:]
            for (key, id) in value ?? [:] {
                if let mapped = map(id) { result[key] = mapped }
            }
            return result.isEmpty ? nil : result
        }
        readerToolbarIcons = remapDictionary(readerToolbarIcons)
        tabStateIcons = remapDictionary(tabStateIcons)
        if let pages = pageBackgrounds {
            var result: [String: ThemePageBackground] = [:]
            for (key, var value) in pages {
                value.lightImage = remap(value.lightImage)
                value.darkImage = remap(value.darkImage)
                if !value.isEmpty { result[key] = value }
            }
            pageBackgrounds = result.isEmpty ? nil : result
        }
    }
}

// MARK: - 主题

struct AppTheme: Codable, Equatable {
    var name: String
    var backgroundStyle: AppThemeBackgroundStyle
    var light: AppThemeSwatches
    var dark: AppThemeSwatches
    var customization: ThemeCustomization

    static let cardRadiusRange: ClosedRange<Double> = 8...30

    /// 经典：保持系统原生外观（未改任何外观设置时）
    static let standard = AppTheme(
        name: "经典",
        backgroundStyle: .solid,
        light: AppThemeSwatches(background: "F9F9F9", backgroundEnd: "F9F9F9", surface: "FFFFFF", accent: "1A1A1A"),
        dark: AppThemeSwatches(background: "111111", backgroundEnd: "111111", surface: "1F1F1F", accent: "EBEBEB"),
        customization: ThemeCustomization())

    var isStandard: Bool { self == .standard }

    func swatches(dark: Bool) -> AppThemeSwatches { dark ? self.dark : light }

    /// 用户看到的名字：所选配色名（单独设置深色时「亮 · 深」），否则主题名
    var displayName: String {
        let custom = customization
        if let light = ThemeColorPreset.find(custom.colorThemeID, in: custom) {
            if custom.separateDarkTheme, let dark = ThemeColorPreset.find(custom.darkColorThemeID, in: custom), dark.id != light.id {
                return "\(light.name) · \(dark.name)"
            }
            return light.name
        }
        return isStandard ? "经典" : name
    }

    var structurallyValid: Bool {
        [light, dark].allSatisfy { $0.allColors.allSatisfy(AppThemeColor.isValid) }
            && customization.assetIDs.allSatisfy(ThemeAssetStore.isValidID)
    }
}

// MARK: - 图片

/// 主题图片：保存在 Documents/ThemeAssets，文件名为 UUID.jpg
final class ThemeAssetStore {
    static let shared = ThemeAssetStore()
    private let cache = NSCache<NSString, UIImage>()

    static var directory: URL {
        let url = URL.documentsDirectory.appending(path: "ThemeAssets", directoryHint: .isDirectory)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    static func isValidID(_ id: String) -> Bool {
        guard id.hasSuffix(".jpg") else { return false }
        return UUID(uuidString: String(id.dropLast(4))) != nil
    }

    enum AssetError: LocalizedError {
        case unreadable
        var errorDescription: String? { "无法读取这张图片。" }
    }

    /// 保存图片：最长边缩到 2400，存为 JPEG
    func importData(_ data: Data) throws -> String {
        guard let image = UIImage(data: data) else { throw AssetError.unreadable }
        let maxSide: CGFloat = 2400
        let size = image.size
        let scale = min(1, maxSide / max(size.width, size.height, 1))
        let target = CGSize(width: max(1, floor(size.width * scale)), height: max(1, floor(size.height * scale)))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let rendered = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        guard let jpeg = rendered.jpegData(compressionQuality: 0.86) else { throw AssetError.unreadable }
        let id = UUID().uuidString.lowercased() + ".jpg"
        try jpeg.write(to: Self.directory.appending(path: id), options: .atomic)
        cache.setObject(rendered, forKey: id as NSString)
        return id
    }

    func data(for id: String) -> Data? {
        guard Self.isValidID(id) else { return nil }
        return try? Data(contentsOf: Self.directory.appending(path: id))
    }

    func image(for id: String?) -> UIImage? {
        guard let id, Self.isValidID(id) else { return nil }
        if let cached = cache.object(forKey: id as NSString) { return cached }
        guard let image = UIImage(contentsOfFile: Self.directory.appending(path: id).path) else { return nil }
        cache.setObject(image, forKey: id as NSString)
        return image
    }

    func remove(_ id: String) {
        guard Self.isValidID(id) else { return }
        cache.removeObject(forKey: id as NSString)
        try? FileManager.default.removeItem(at: Self.directory.appending(path: id))
    }

    /// 清掉不再被主题引用的图片
    func prune(keeping ids: Set<String>) {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: Self.directory.path)) ?? []
        for name in files where Self.isValidID(name) && !ids.contains(name) {
            remove(name)
        }
    }
}

// MARK: - 存储

/// 当前外观主题：保存在 UserDefaults，改动立即应用到整个 App
@MainActor
final class AppThemeStore: ObservableObject {
    static let shared = AppThemeStore()
    static let storageKey = "app.theme.v1"

    @Published private(set) var theme: AppTheme

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(AppTheme.self, from: data), decoded.structurallyValid {
            theme = decoded
        } else {
            theme = .standard
        }
        ReaderThemeBinding.update(theme)
        ThemeFontRuntime.update(theme)
    }

    func save(_ value: AppTheme) {
        guard value != theme else { return }
        theme = value
        if value.isStandard {
            UserDefaults.standard.removeObject(forKey: Self.storageKey)
        } else if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
        ReaderThemeBinding.update(value)
        ThemeFontRuntime.update(value)
        ThemeAssetStore.shared.prune(keeping: value.customization.assetIDs)
    }
}

/// 「绑定阅读主题」：阅读页底色与文字跟随外观主题（ReaderSettings 非主线程隔离，单独存一份快照）
enum ReaderThemeBinding {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var snapshot: AppTheme?

    static func update(_ theme: AppTheme) {
        lock.lock()
        snapshot = theme.customization.bindReaderTheme ? theme : nil
        lock.unlock()
    }

    static var isBound: Bool {
        lock.lock()
        defer { lock.unlock() }
        return snapshot != nil
    }

    static func palette(dark: Bool) -> ReaderPalette? {
        lock.lock()
        let theme = snapshot
        lock.unlock()
        guard let theme else { return nil }
        let swatch = theme.swatches(dark: dark)
        let background = AppThemeColor.mix(swatch.background, swatch.backgroundEnd, fraction: 0.5)
        let text = swatch.resolvedPrimary(style: theme.backgroundStyle)
        let (br, bg, bb) = AppThemeColor.components(background)
        let (tr, tg, tb) = AppThemeColor.components(text)
        return ReaderPalette(background: RGBAColor(red: br, green: bg, blue: bb), text: RGBAColor(red: tr, green: tg, blue: tb))
    }
}

/// 「颜色与字体」里的界面字体：各页面的文字样式通过 Font.themed 读取
enum ThemeFontRuntime {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var current: String?

    static func update(_ theme: AppTheme) {
        lock.lock()
        current = theme.isStandard ? nil : theme.customization.fontPostScriptName.flatMap { $0.isEmpty ? nil : $0 }
        lock.unlock()
    }

    static var name: String? {
        lock.lock()
        defer { lock.unlock() }
        return current
    }
}

extension Font {
    /// 系统文字样式；外观主题选了界面字体时换成该字体（大小随动态字体）
    static func themed(_ style: Font.TextStyle) -> Font {
        guard let name = ThemeFontRuntime.name else { return .system(style) }
        let ui: UIFont.TextStyle
        switch style {
        case .largeTitle: ui = .largeTitle
        case .title: ui = .title1
        case .title2: ui = .title2
        case .title3: ui = .title3
        case .headline: ui = .headline
        case .subheadline: ui = .subheadline
        case .callout: ui = .callout
        case .footnote: ui = .footnote
        case .caption: ui = .caption1
        case .caption2: ui = .caption2
        default: ui = .body
        }
        let font = Font.custom(name, size: UIFont.preferredFont(forTextStyle: ui).pointSize, relativeTo: style)
        return style == .headline ? font.weight(.semibold) : font
    }
}

// MARK: - 导出 / 导入

struct ThemeExportPackage: Codable {
    static let formatID = "zhenjian.theme"
    var format: String
    var version: Int
    var theme: AppTheme
    var assets: [String: String]?
}

enum ThemeFileCodec {
    static let fileExtension = "zjtheme"
    static let sharePrefix = "枕间主题码:"

    static var importTypes: [UTType] {
        var types: [UTType] = [.json, .data]
        if let type = UTType(filenameExtension: fileExtension) { types.insert(type, at: 0) }
        return types
    }

    static func package(_ theme: AppTheme) -> Data? {
        var assets: [String: String] = [:]
        for id in theme.customization.assetIDs {
            if let data = ThemeAssetStore.shared.data(for: id) { assets[id] = data.base64EncodedString() }
        }
        var value = theme
        value.name = theme.displayName
        let package = ThemeExportPackage(format: ThemeExportPackage.formatID, version: 1, theme: value,
                                         assets: assets.isEmpty ? nil : assets)
        return try? JSONEncoder().encode(package)
    }

    static func writeFile(_ theme: AppTheme) -> URL? {
        guard let data = package(theme) else { return nil }
        let safe = theme.displayName.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let url = FileManager.default.temporaryDirectory.appending(path: "\(safe.isEmpty ? "主题" : safe).\(fileExtension)")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    static func shareCode(_ theme: AppTheme) -> String? {
        package(theme).map { sharePrefix + $0.base64EncodedString() }
    }

    static func data(fromShareCode text: String) -> Data? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = trimmed.range(of: sharePrefix) else { return nil }
        let body = trimmed[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        return Data(base64Encoded: body, options: .ignoreUnknownCharacters)
    }

    struct Parsed {
        var theme: AppTheme
        var assets: [String: String]
    }

    static func parse(_ data: Data) -> Parsed? {
        guard data.count <= 60_000_000 else { return nil }
        if let package = try? JSONDecoder().decode(ThemeExportPackage.self, from: data), package.format == ThemeExportPackage.formatID {
            return Parsed(theme: package.theme, assets: package.assets ?? [:])
        }
        if let theme = try? JSONDecoder().decode(AppTheme.self, from: data) {
            return Parsed(theme: theme, assets: [:])
        }
        return nil
    }

    /// 导入：图片重新保存到本机，返回可直接使用的主题
    static func materialize(_ parsed: Parsed) -> AppTheme? {
        var theme = parsed.theme
        guard [theme.light, theme.dark].allSatisfy({ $0.allColors.allSatisfy(AppThemeColor.isValid) }) else { return nil }
        var mapped: [String: String] = [:]
        for id in theme.customization.assetIDs {
            if let encoded = parsed.assets[id], let bytes = Data(base64Encoded: encoded),
               let newID = try? ThemeAssetStore.shared.importData(bytes) {
                mapped[id] = newID
            } else if ThemeAssetStore.shared.image(for: id) != nil {
                mapped[id] = id
            }
        }
        theme.customization.remapAssets { mapped[$0] }
        ThemeColorPreset.apply(theme.customization, to: &theme)
        return theme.structurallyValid ? theme : nil
    }
}

// MARK: - 环境与解析

private struct AppThemeKey: EnvironmentKey {
    static let defaultValue = AppTheme.standard
}

private struct ThemePageScopeKey: EnvironmentKey {
    static let defaultValue = ThemePageScope.global
}

private struct ThemeInReaderKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var appTheme: AppTheme {
        get { self[AppThemeKey.self] }
        set { self[AppThemeKey.self] = newValue }
    }

    var themePageScope: ThemePageScope {
        get { self[ThemePageScopeKey.self] }
        set { self[ThemePageScopeKey.self] = newValue }
    }

    /// 在阅读页里：卡片只有开启「阅读半屏卡片跟随外观」才跟随主题
    var themeInReader: Bool {
        get { self[ThemeInReaderKey.self] }
        set { self[ThemeInReaderKey.self] = newValue }
    }
}

/// 某个明暗下解析好的颜色
struct ResolvedAppPalette {
    let isStandard: Bool
    let accent: Color
    let primary: Color
    let secondary: Color
    let tertiary: Color
    let background: Color
    let backgroundEnd: Color
    let gradient: Bool
    let surface: Color
    let border: Color
    let cardRadius: CGFloat?

    init(theme: AppTheme, dark: Bool) {
        isStandard = theme.isStandard
        let s = theme.swatches(dark: dark)
        let style = theme.backgroundStyle
        if isStandard {
            accent = .accentColor
            primary = Color(uiColor: .label)
            secondary = Color(uiColor: .secondaryLabel)
            tertiary = Color(uiColor: .tertiaryLabel)
            background = Color(uiColor: .systemBackground)
            backgroundEnd = background
            gradient = false
            surface = Color(uiColor: .secondarySystemBackground)
            border = Color(uiColor: .separator)
            cardRadius = nil
            return
        }
        accent = AppThemeColor.color(s.accent)
        primary = AppThemeColor.color(s.resolvedPrimary(style: style))
        secondary = AppThemeColor.color(s.resolvedSecondary(style: style))
        tertiary = AppThemeColor.color(s.resolvedTertiary(style: style))
        background = AppThemeColor.color(s.background)
        backgroundEnd = AppThemeColor.color(s.backgroundEnd)
        gradient = style == .gradient && s.background != s.backgroundEnd
        surface = AppThemeColor.color(s.surface)
        border = AppThemeColor.color(s.border ?? AppThemeColor.mix(s.surface, "000000", fraction: 0.2))
        cardRadius = s.cardRadius.map { CGFloat(min(max($0, AppTheme.cardRadiusRange.lowerBound), AppTheme.cardRadiusRange.upperBound)) }
    }
}

/// 页面底：主题底色（纯色或渐变）+ 背景图；经典主题不画，保持系统背景
struct AppThemeCanvas: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.themePageScope) private var scope

    var body: some View {
        if theme.isStandard {
            Color.clear
        } else {
            let palette = ResolvedAppPalette(theme: theme, dark: scheme == .dark)
            let custom = theme.customization
            base(palette)
                .overlay {
                    if let image = ThemeAssetStore.shared.image(for: custom.pageBackgroundImage(dark: scheme == .dark, scope: scope)) {
                        GeometryReader { geometry in
                            Image(uiImage: image).resizable().scaledToFill()
                                .frame(width: geometry.size.width, height: geometry.size.height)
                                .clipped()
                                .blur(radius: custom.backgroundImageBlur * ThemeCustomization.backgroundBlurMaxRadius, opaque: true)
                                .overlay { palette.background.opacity(custom.backgroundImageDim) }
                                .opacity(custom.backgroundImageOpacity)
                        }
                    }
                }
                .overlay {
                    if custom.effect == .transparent, custom.glowIntensity > 0 {
                        GeometryReader { geometry in
                            RadialGradient(colors: [custom.glowTint(accent: palette.accent).opacity(0.18 * custom.glowIntensity),
                                                    custom.glowTint(accent: palette.accent).opacity(0)],
                                           center: .center, startRadius: 0,
                                           endRadius: max(geometry.size.width, geometry.size.height) * 0.6)
                        }
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func base(_ palette: ResolvedAppPalette) -> some View {
        let dark = scheme == .dark
        if let page = theme.customization.pageBackground(scope), page.hasColors {
            let swatch = theme.swatches(dark: dark)
            let start = (dark ? page.darkBackground : page.lightBackground) ?? swatch.background
            let end = (dark ? page.darkBackgroundEnd : page.lightBackgroundEnd) ?? swatch.backgroundEnd
            LinearGradient(colors: [AppThemeColor.color(start), AppThemeColor.color(end)], startPoint: .top, endPoint: .bottom)
        } else if palette.gradient {
            LinearGradient(colors: [palette.background, palette.backgroundEnd], startPoint: .top, endPoint: .bottom)
        } else {
            palette.background
        }
    }
}

/// 页面接入主题：设置页面范围、铺主题底、列表底透明。结构不随主题变化，导航状态不会被重置。
struct ThemePageModifier: ViewModifier {
    let scope: ThemePageScope
    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(theme.isStandard ? .automatic : .hidden)
            .background { AppThemeCanvas().ignoresSafeArea() }
            .environment(\.themePageScope, scope)
    }
}

extension View {
    func themePage(_ scope: ThemePageScope) -> some View {
        modifier(ThemePageModifier(scope: scope))
    }
}

/// 应用外壳：强调色、文字三级颜色、界面字体（经典主题不改）
struct AppThemeChrome: ViewModifier {
    /// false：不设文字三级颜色。根视图（标签栏所在）用 false——标签栏的图标会取环境里的文字颜色，
    /// 设了就会画成文字色（黑色）而不跟随强调色；文字颜色改由各页面内容自己设（AppThemeForeground）
    var foreground = true
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let palette = ResolvedAppPalette(theme: theme, dark: scheme == .dark)
        let fontName = theme.isStandard ? nil : theme.customization.fontPostScriptName.flatMap { $0.isEmpty ? nil : $0 }
        return content
            .tint(theme.isStandard ? nil : palette.accent)
            // Color.accentColor（勾选、图标、选中项等）也跟随主题强调色
            .accentColor(theme.isStandard ? nil : palette.accent)
            .modifier(AppThemeForeground(enabled: foreground))
            .font(fontName.map { Font.custom($0, size: 17, relativeTo: .body) })
    }
}

/// 外观主题的文字三级颜色（主 / 次 / 三级）
struct AppThemeForeground: ViewModifier {
    var enabled = true
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        if enabled {
            let palette = ResolvedAppPalette(theme: theme, dark: scheme == .dark)
            content.foregroundStyle(palette.primary, palette.secondary, palette.tertiary)
        } else {
            content
        }
    }
}

// MARK: - 卡片底

/// 卡片底的用途（v0.64.2）：普通卡片，还是浮在别的内容上面的浮层（弹出菜单、长按卡片、说明气泡）
enum ThemeSurfaceRole {
    case card
    /// 浮层下面可能是封面、正文这种花的内容：透明 / 卡片背景模式下也垫一层玻璃，并保证最低不透明度，文字始终看得清
    case overlay
}

/// 界面效果的取值范围与可读性下限（v0.64.2）：设置页的滑杆和实际绘制用同一套数
extension ThemeCustomization {
    /// 透明：0% 到 100%（v0.65.1 恢复 0%：页面卡片可以完全贴合主题背景图）
    static let transparentOpacityRange: ClosedRange<Double> = 0...1
    /// 毛玻璃：0% 纯磨砂，100% 主题卡片色完全盖住模糊（v0.65.4 起整条滑杆连续变化）
    static let frostedOpacityRange: ClosedRange<Double> = 0...1
    /// 浮层的最低不透明度（透明 / 毛玻璃 / 卡片背景）
    static let overlayMinimumTransparent: Double = 0.88
    static let overlayMinimumFrosted: Double = 0.25
    static let overlayMinimumCard: Double = 0.88

    var effectiveTransparentOpacity: Double {
        let range = Self.transparentOpacityRange
        return transparentOpacity.isFinite ? min(max(transparentOpacity, range.lowerBound), range.upperBound) : range.lowerBound
    }

    var effectiveFrostedOpacity: Double {
        let range = Self.frostedOpacityRange
        return frostedOpacity.isFinite ? min(max(frostedOpacity, range.lowerBound), range.upperBound) : range.lowerBound
    }
}

/// 所有玻璃卡片（glassPanel）的底（v0.65.2）。
///
/// 原则：一种界面效果 = 一种材质，页面卡片、弹出卡片、长按卡片、半屏弹窗、阅读页面板都是同一种材质，
/// 浮起来的（压在正文、封面上的）只在同一种材质里加厚，保证看得清。外观主题下所有材质都带主题卡片色。
/// · 系统：液态玻璃（iOS 26，不加 .interactive()，按下不变透明），外观主题下玻璃淡淡染一层主题底色；
///   浮起的面板玻璃下面只垫一层最薄的模糊（不铺实色），仍然是玻璃。
/// · 毛玻璃：真模糊（UIVisualEffectView）+ 雾面 + 主题卡片色。「卡片色浓度」0% = 纯磨砂（白雾），
///   拉高时雾面同步退掉、主题色和一点强调色加深，整条滑杆的变化看得出来。
/// · 透明：回到 v0.64.1 以前的画法——只有一层主题卡片色，没有细边、没有描边光晕；
///   0% 时什么都不画，卡片完全贴合背景图。光晕改成卡片底的柔光，并随不透明度一起淡出（0% 时没有）。
///   浮起的面板同样是纯色，至少 88% 不透明。
/// · 卡片背景：自定义颜色、边框、图片；浮起的面板至少 88% 不透明。
struct ThemedSurfaceModifier: ViewModifier {
    let shape: AnyShape
    let isRoundedRect: Bool
    let interactive: Bool
    var role: ThemeSurfaceRole = .card
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.themeInReader) private var inReader
    /// 系统设置「降低透明度」：一律画实色底，优先于外观偏好
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let mode = ThemeSurfaceMode.resolve(theme: theme, inReader: inReader)
        let palette = ResolvedAppPalette(theme: theme, dark: scheme == .dark)
        let surfaceShape: AnyShape = (mode == .card && isRoundedRect && palette.cardRadius != nil)
            ? AnyShape(RoundedRectangle(cornerRadius: palette.cardRadius ?? 14, style: .continuous))
            : shape
        // 浮起的面板：弹出层，或者阅读页里压在正文上的面板
        let floating = role == .overlay || inReader
        return content.background {
            ThemedSurfaceBackground(mode: mode, floating: floating, overText: inReader,
                                    solid: reduceTransparency,
                                    themed: ThemeSurfaceMode.themed(theme: theme, inReader: inReader),
                                    shape: surfaceShape, palette: palette, custom: theme.customization, dark: scheme == .dark)
        }
    }
}

/// 当前生效的界面效果（卡片、弹出层、半屏面板共用一个判断）
enum ThemeSurfaceMode {
    case glass, frosted, transparent, card

    /// 是否按外观主题绘制（经典主题、阅读页不跟随时保持系统原样）
    static func themed(theme: AppTheme, inReader: Bool) -> Bool {
        !theme.isStandard && (!inReader || theme.customization.readerPanelFollowsTheme)
    }

    static func resolve(theme: AppTheme, inReader: Bool) -> ThemeSurfaceMode {
        let custom = theme.customization
        if !themed(theme: theme, inReader: inReader) { return .glass }
        if custom.customCard { return .card }
        switch custom.effect {
        case .system: return .glass
        case .frosted: return .frosted
        case .transparent: return .transparent
        }
    }
}

struct ThemedSurfaceBackground: View {
    let mode: ThemeSurfaceMode
    let floating: Bool
    /// 压在正文上（阅读页）：玻璃下面垫薄模糊，背后的字糊开
    var overText = false
    /// 降低透明度：实色底
    var solid = false
    /// 外观主题：玻璃染主题底色
    let themed: Bool
    let shape: AnyShape
    let palette: ResolvedAppPalette
    let custom: ThemeCustomization
    let dark: Bool
    @ObservedObject private var appState = AppBackgroundState.shared

    var body: some View {
        ZStack {
            if solid {
                shape.fill(themed ? palette.surface : Color(uiColor: .secondarySystemBackground))
            } else {
                surface
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var surface: some View {
            switch mode {
            case .glass:
                if appState.isBackground {
                    // 多任务截图截不到实时玻璃：后台时画接近玻璃观感的半透明底
                    shape.fill(themed ? palette.background.opacity(0.75)
                               : (dark ? Color(white: 0.16).opacity(0.7) : Color.white.opacity(0.7)))
                } else {
                    if overText {
                        // 阅读页的面板压在正文上：玻璃下面垫一层最薄的模糊，让背后的字糊开，不铺任何实色。
                        // 书架等页面的弹出卡片就是纯玻璃，和系统菜单一样（v0.65.2 铺了 62% 卡片色，白色卡片色的主题成了白板）
                        BlurBackdrop(style: dark ? .systemUltraThinMaterialDark : .systemUltraThinMaterialLight)
                            .clipShape(shape)
                    }
                    // 外观主题：玻璃染主题底色（页面那层颜色），而不是卡片色——卡片色常常是纯白，
                    // 染上去就不像玻璃了。染色很淡，仍然看得出折射和背后的颜色
                    LiquidGlass(shape: shape, floating: floating,
                                tint: themed ? palette.background.opacity(floating ? 0.35 : 0.2) : nil)
                }
            case .frosted:
                frosted
            case .transparent:
                let base = custom.effectiveTransparentOpacity
                let opacity = floating ? max(base, ThemeCustomization.overlayMinimumTransparent) : base
                if opacity > 0 {
                    if !floating, custom.glowIntensity > 0 {
                        // 光晕：卡片底的主题色柔光，随不透明度一起淡出，0% 时没有（不会剩一圈白影）
                        shape.fill(custom.glowTint(accent: palette.accent).opacity(0.16 * custom.glowIntensity * min(1, opacity / 0.4)))
                            .blur(radius: 9)
                    }
                    shape.fill(palette.surface.opacity(opacity))
                }
            case .card:
                let opacity = floating ? max(custom.cardOpacity, ThemeCustomization.overlayMinimumCard) : custom.cardOpacity
                shape.fill(palette.surface.opacity(opacity))
                if let image = ThemeAssetStore.shared.image(for: custom.cardImage(dark: dark)) {
                    ThemeCardImageFill(image: image, mode: custom.cardImageMode)
                        .opacity(max(custom.cardOpacity, 0.15))
                        .clipShape(shape)
                }
                if custom.cardBorderWidth > 0, custom.cardBorderOpacity > 0 {
                    shape.stroke(palette.border.opacity(custom.cardBorderOpacity), lineWidth: custom.cardBorderWidth)
                }
            }
    }

    /// 毛玻璃：真模糊 + 雾面 + 主题卡片色。浓度 0% 纯磨砂（白雾），越高雾面退掉、卡片色盖上来，100% 是卡片色实底
    @ViewBuilder
    private var frosted: some View {
        let level = min(max(custom.effectiveFrostedOpacity, 0), 1)
        let strength = floating ? max(level, ThemeCustomization.overlayMinimumFrosted) : level
        BlurBackdrop(style: floating
                     ? (dark ? .systemThickMaterialDark : .systemThickMaterialLight)
                     : (dark ? .systemMaterialDark : .systemMaterialLight))
            .clipShape(shape)
        // 雾面：0% 时一层乳白（深色为乳黑），浓度越高越淡
        shape.fill((dark ? Color.black : Color.white).opacity((dark ? 0.2 : 0.35) * (1 - strength)))
        // 主题卡片色：随浓度从 0 到 100%
        shape.fill(palette.surface.opacity(strength))
        // 亮边：雾面越重越明显，卡片色盖满时淡到几乎看不见
        shape.stroke(LinearGradient(colors: [Color.white.opacity((dark ? 0.25 : 0.8) * (1 - strength * 0.7)),
                                             Color.white.opacity((dark ? 0.05 : 0.2) * (1 - strength * 0.7))],
                                    startPoint: .top, endPoint: .bottom), lineWidth: 0.8)
    }
}

/// 半屏弹窗（sheet）的底跟随界面效果（v0.65.2）：经典主题保持 iOS 自己的弹窗玻璃；
/// 外观主题下四种效果都画和卡片同一种材质（按浮层加厚、带主题卡片色），不会出现页面有主题色、弹窗一块白
struct ThemedSheetBackground: ViewModifier {
    @Environment(\.appTheme) private var theme
    @Environment(\.themeInReader) private var inReader

    func body(content: Content) -> some View {
        if !ThemeSurfaceMode.themed(theme: theme, inReader: inReader) {
            if #available(iOS 26.0, *) {
                content
            } else {
                content.presentationBackground(.ultraThinMaterial)
            }
        } else {
            content.presentationBackground {
                Color.clear.glassPanel(in: Rectangle(), role: .overlay)
            }
        }
    }
}

/// 液态玻璃（iOS 26）；更早的系统用系统模糊材质。
/// 不加 .interactive()：交互玻璃按下时会变得更清透、背后的字整片透上来。
/// 玻璃只画在内容后面的独立图层里，并按形状裁掉，内容不进玻璃层，滚动、弹出时不会错位。
private struct LiquidGlass: View {
    let shape: AnyShape
    let floating: Bool
    var tint: Color? = nil

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            Color.clear
                .glassEffect(tint.map { Glass.regular.tint($0) } ?? Glass.regular, in: shape)
                .clipShape(shape)
        } else {
            fallback
        }
        #else
        fallback
        #endif
    }

    private var fallback: some View {
        ZStack {
            shape.fill(floating ? Material.regularMaterial : Material.thinMaterial)
            if let tint { shape.fill(tint) }
        }
    }
}

/// App 是否在后台（v0.64.3）：玻璃底在后台时换成半透明底用。
/// 弹出菜单、长按卡片放在自己建的 UIHostingController 里，那里没有 SwiftUI 场景，scenePhase 不可靠，
/// 所以按 UIKit 的前后台通知判断，任何宿主里都对
@MainActor
final class AppBackgroundState: ObservableObject {
    static let shared = AppBackgroundState()
    @Published private(set) var isBackground: Bool
    private var observers: [NSObjectProtocol] = []

    private init() {
        isBackground = UIApplication.shared.applicationState == .background
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppBackgroundState.shared.isBackground = true }
        })
        observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppBackgroundState.shared.isBackground = false }
        })
    }
}

/// 真正的背景模糊：UIVisualEffectView。SwiftUI 的 Material 放在自建的全屏透明 UIHostingController
/// （弹出菜单、长按卡片）里有时取不到背后的画面，只剩一块灰；UIKit 的模糊在任何宿主里都可靠。
struct BlurBackdrop: UIViewRepresentable {
    let style: UIBlurEffect.Style

    func makeUIView(context: Context) -> UIVisualEffectView {
        let view = UIVisualEffectView(effect: UIBlurEffect(style: style))
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: UIVisualEffectView, context: Context) {
        uiView.effect = UIBlurEffect(style: style)
    }
}

/// 卡片背景图：填充 / 适应 / 拉伸 / 平铺
struct ThemeCardImageFill: View {
    let image: UIImage
    let mode: ThemeCardImageMode

    var body: some View {
        GeometryReader { geometry in
            switch mode {
            case .fill:
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height).clipped()
            case .fit:
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(width: geometry.size.width, height: geometry.size.height)
            case .stretch:
                Image(uiImage: image).resizable()
                    .frame(width: geometry.size.width, height: geometry.size.height)
            case .tile:
                Image(uiImage: image).resizable(resizingMode: .tile)
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 启动图

/// 冷启动时显示一次启动图（1.2 秒后自动消失，点一下也可关闭）
struct ThemeLaunchHost: ViewModifier {
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @State private var image: UIImage?
    @State private var evaluated = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if let image {
                    ZStack {
                        Color.black.ignoresSafeArea()
                        Image(uiImage: image).resizable().scaledToFit().ignoresSafeArea()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(.easeOut(duration: 0.25)) { self.image = nil } }
                    .transition(.opacity)
                    .task {
                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                        withAnimation(.easeOut(duration: 0.3)) { self.image = nil }
                    }
                }
            }
            .onAppear {
                guard !evaluated else { return }
                evaluated = true
                image = ThemeAssetStore.shared.image(for: theme.customization.launchImage(dark: scheme == .dark))
            }
    }
}

/// 包住导航栈的根页面，铺主题页面底
struct ThemePageContainer<Content: View>: View {
    let scope: ThemePageScope
    @ViewBuilder var content: Content

    var body: some View {
        content.themePage(scope)
    }
}

// MARK: - 统一的主题强调色（v0.60.8）
//
// 全 App 只用这一套规则给图标、选中态上色，避免有的跟随主题、有的写死颜色：
// · 线性图标、小面积强调（勾、箭头、标签字）：`.themeIcon()` / `.tint` —— 外观主题是主题强调色，经典主题是系统强调色；
// · 大面积实心填充（选中胶囊、播放键、进度条）：`ThemeTint.fill(theme)` —— 经典主题用墨色，外观主题用强调色；
//   填充上的字 / 符号用 `ThemeTint.onFill(theme)`；
// · 阅读页的浮层按阅读主题的深浅色重新取一次强调色（`.readerChrome(dark:)`），夜间阅读时不会拿到日间的强调色。
enum ThemeTint {
    /// 大面积实心填充色
    static func fill(_ theme: AppTheme) -> Color { theme.isStandard ? .primary : .accentColor }
    /// 实心填充上的前景色
    static func onFill(_ theme: AppTheme) -> Color { theme.isStandard ? Color(uiColor: .systemBackground) : .white }
}

/// 按当前（可能是阅读页覆盖过的）深浅色重新设置强调色；经典主题不改，保持系统原生外观
struct ThemeTintModifier: ViewModifier {
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        if theme.isStandard {
            content
        } else {
            let accent = ResolvedAppPalette(theme: theme, dark: scheme == .dark).accent
            content.tint(accent).accentColor(accent)
        }
    }
}

extension View {
    /// 功能图标：整枚图标一个颜色（分层符号的次要层自动变浅），全 App 一致地跟随主题强调色。
    /// 不用 palette 双色：单层符号没有第二层，会整枚变成文字色，看起来有的跟随主题、有的不跟随。
    func themeIcon(active: Bool = true) -> some View {
        self.symbolRenderingMode(.hierarchical)
            .foregroundStyle(active ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
    }

    /// 阅读页浮层：设成阅读主题的深浅色，并按它重新取主题强调色
    func readerChrome(dark: Bool) -> some View {
        self.modifier(ThemeTintModifier())
            .environment(\.colorScheme, dark ? .dark : .light)
    }
}
