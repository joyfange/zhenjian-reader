import SwiftUI
import UIKit

// MARK: - 颜色

/// 可存储、可比较的颜色（sRGB 0～1）
struct RGBAColor: Hashable, Codable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double = 1

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    init(_ color: UIColor) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        if !color.getRed(&r, green: &g, blue: &b, alpha: &a) {
            var white: CGFloat = 0
            color.getWhite(&white, alpha: &a)
            r = white; g = white; b = white
        }
        red = Double(min(max(r, 0), 1))
        green = Double(min(max(g, 0), 1))
        blue = Double(min(max(b, 0), 1))
        alpha = Double(min(max(a, 0), 1))
    }

    var uiColor: UIColor { UIColor(red: red, green: green, blue: blue, alpha: alpha) }
    var color: Color { Color(uiColor: uiColor) }
    /// 感知亮度
    var luminance: Double { 0.299 * red + 0.587 * green + 0.114 * blue }
}

/// 阅读页配色：背景、文字、可选背景图
struct ReaderPalette: Hashable {
    var background: RGBAColor
    var text: RGBAColor
    var backgroundImagePath: String?

    var backgroundColor: UIColor { background.uiColor }
    var textColor: UIColor { text.uiColor }
    var secondaryColor: UIColor { text.uiColor.withAlphaComponent(0.5) }
    var isDark: Bool { background.luminance < 0.4 }
}

// MARK: - 主题

enum ReaderTheme: String, CaseIterable, Identifiable, Hashable {
    case paper, white, green, blue, pink, gray, night, black, custom

    var id: String { rawValue }

    static var presets: [ReaderTheme] { allCases.filter { $0 != .custom } }

    var name: String {
        switch self {
        case .paper: return "羊皮纸"
        case .white: return "纯白"
        case .green: return "护眼绿"
        case .blue: return "淡蓝"
        case .pink: return "樱粉"
        case .gray: return "深灰"
        case .night: return "夜间"
        case .black: return "纯黑"
        case .custom: return "自定义"
        }
    }

    /// 预设配色；自定义主题由 ReaderSettings 提供
    var presetPalette: ReaderPalette {
        switch self {
        case .paper: return ReaderPalette(background: RGBAColor(red: 0.961, green: 0.925, blue: 0.851), text: RGBAColor(red: 0.231, green: 0.188, blue: 0.137))
        case .white: return ReaderPalette(background: RGBAColor(red: 0.99, green: 0.99, blue: 0.99), text: RGBAColor(red: 0.13, green: 0.13, blue: 0.13))
        case .green: return ReaderPalette(background: RGBAColor(red: 0.808, green: 0.906, blue: 0.812), text: RGBAColor(red: 0.141, green: 0.212, blue: 0.145))
        case .blue: return ReaderPalette(background: RGBAColor(red: 0.851, green: 0.902, blue: 0.949), text: RGBAColor(red: 0.133, green: 0.180, blue: 0.239))
        case .pink: return ReaderPalette(background: RGBAColor(red: 0.976, green: 0.902, blue: 0.910), text: RGBAColor(red: 0.290, green: 0.176, blue: 0.196))
        case .gray: return ReaderPalette(background: RGBAColor(red: 0.20, green: 0.21, blue: 0.22), text: RGBAColor(red: 0.78, green: 0.78, blue: 0.76))
        case .night: return ReaderPalette(background: RGBAColor(red: 0.071, green: 0.075, blue: 0.082), text: RGBAColor(red: 0.588, green: 0.584, blue: 0.565))
        case .black: return ReaderPalette(background: RGBAColor(red: 0, green: 0, blue: 0), text: RGBAColor(red: 0.55, green: 0.55, blue: 0.55))
        case .custom: return ReaderTheme.paper.presetPalette
        }
    }
}

// MARK: - 翻页、字体、对齐

enum PageTurnStyle: String, CaseIterable, Identifiable, Hashable {
    case cover, slide, curl, scroll, none

    var id: String { rawValue }
    var name: String {
        switch self {
        case .cover: return "覆盖"
        case .slide: return "平移"
        case .curl: return "仿真"
        case .scroll: return "滚动"
        case .none: return "无"
        }
    }
}

enum ReaderFontDesign: String, CaseIterable, Identifiable, Hashable {
    case system, serif, rounded

    var id: String { rawValue }
    var name: String {
        switch self {
        case .system: return "系统"
        case .serif: return "衬线"
        case .rounded: return "圆体"
        }
    }

    var uiDesign: UIFontDescriptor.SystemDesign {
        switch self {
        case .system: return .default
        case .serif: return .serif
        case .rounded: return .rounded
        }
    }
}

// MARK: - 排版参数

/// 影响排版的全部参数；任一变化都会触发重新分页
struct LayoutStyle: Hashable {
    var fontSize: Double = 19
    var lineSpacing: Double = 9
    var paragraphSpacing: Double = 10
    /// 字距（字号的倍数）
    var letterSpacing: Double = 0
    /// 段首缩进（字数）
    var indent: Int = 2
    var justified: Bool = true
    var boldText: Bool = false
    var fontDesign: ReaderFontDesign = .system
    /// 导入字体的 PostScript 名；nil 用系统字体
    var customFontName: String?
    var titleCentered: Bool = false
    /// 章节标题字号 = 正文字号 + 增量
    var titleSizeDelta: Double = 6
    var titleBold: Bool = true
    /// EPUB 使用书内样式
    var publisherStyles: Bool = true
    var palette: ReaderPalette = ReaderTheme.paper.presetPalette
    /// 繁简转换
    var conversion: ChineseConversion = .off
    /// 替换规则版本：规则一改就重新排版
    var replaceRevision = 0
    /// 竖排（从右往左成列）；只用于 TXT，滚动翻页时不生效
    var vertical = false

    static let `default` = LayoutStyle()

    var bodyWeight: UIFont.Weight { boldText ? .semibold : .regular }

    func font(size: Double, weight: UIFont.Weight) -> UIFont {
        let pointSize = CGFloat(size)
        if let name = customFontName, let custom = UIFont(name: name, size: pointSize) {
            if weight == .regular { return custom }
            let descriptor = custom.fontDescriptor.withSymbolicTraits(custom.fontDescriptor.symbolicTraits.union(.traitBold))
            return descriptor.map { UIFont(descriptor: $0, size: pointSize) } ?? custom
        }
        let base = UIFont.systemFont(ofSize: pointSize, weight: weight)
        guard let descriptor = base.fontDescriptor.withDesign(fontDesign.uiDesign) else { return base }
        return UIFont(descriptor: descriptor, size: pointSize)
    }

    /// 正文字距（点）
    var kern: CGFloat { CGFloat(fontSize * letterSpacing) }
}

// MARK: - 设置

final class ReaderSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var fontSize: Double { didSet { save(fontSize, Keys.fontSize) } }
    @Published var lineSpacing: Double { didSet { save(lineSpacing, Keys.lineSpacing) } }
    @Published var paragraphSpacing: Double { didSet { save(paragraphSpacing, Keys.paragraphSpacing) } }
    @Published var letterSpacing: Double { didSet { save(letterSpacing, Keys.letterSpacing) } }
    @Published var indent: Int { didSet { save(indent, Keys.indent) } }
    @Published var justified: Bool { didSet { save(justified, Keys.justified) } }
    @Published var boldText: Bool { didSet { save(boldText, Keys.boldText) } }
    @Published var margin: Double { didSet { save(margin, Keys.margin) } }
    @Published var verticalMargin: Double { didSet { save(verticalMargin, Keys.verticalMargin) } }
    @Published var fontDesign: ReaderFontDesign { didSet { save(fontDesign.rawValue, Keys.fontDesign) } }
    @Published var customFontName: String? { didSet { save(customFontName, Keys.customFontName) } }
    @Published var titleCentered: Bool { didSet { save(titleCentered, Keys.titleCentered) } }
    @Published var titleSizeDelta: Double { didSet { save(titleSizeDelta, Keys.titleSizeDelta) } }
    @Published var titleBold: Bool { didSet { save(titleBold, Keys.titleBold) } }
    @Published var publisherStyles: Bool { didSet { save(publisherStyles, Keys.publisherStyles) } }
    @Published var theme: ReaderTheme { didSet { save(theme.rawValue, Keys.theme) } }
    @Published var dayTheme: ReaderTheme { didSet { save(dayTheme.rawValue, Keys.dayTheme) } }
    @Published var nightTheme: ReaderTheme { didSet { save(nightTheme.rawValue, Keys.nightTheme) } }
    @Published var followSystemAppearance: Bool { didSet { save(followSystemAppearance, Keys.followSystem) } }
    @Published var customBackground: RGBAColor { didSet { saveColor(customBackground, Keys.customBackground) } }
    @Published var customText: RGBAColor { didSet { saveColor(customText, Keys.customText) } }
    @Published var customImagePath: String? { didSet { save(customImagePath, Keys.customImage) } }
    @Published var pageTurn: PageTurnStyle { didSet { save(pageTurn.rawValue, Keys.pageTurn) } }
    @Published var showHeader: Bool { didSet { save(showHeader, Keys.showHeader) } }
    @Published var showFooter: Bool { didSet { save(showFooter, Keys.showFooter) } }
    @Published var keepScreenOn: Bool { didSet { save(keepScreenOn, Keys.keepScreenOn) } }
    @Published var useSystemBrightness: Bool { didSet { save(useSystemBrightness, Keys.useSystemBrightness) } }
    @Published var brightness: Double { didSet { save(brightness, Keys.brightness) } }
    @Published var chineseConversion: ChineseConversion { didSet { save(chineseConversion.rawValue, Keys.chineseConversion) } }
    @Published var verticalText: Bool { didSet { save(verticalText, Keys.verticalText) } }

    private enum Keys {
        static let fontSize = "reader.fontSize"
        static let lineSpacing = "reader.lineSpacing"
        static let paragraphSpacing = "reader.paragraphSpacing"
        static let letterSpacing = "reader.letterSpacing"
        static let indent = "reader.indent"
        static let verticalText = "reader.verticalText"
        static let justified = "reader.justified"
        static let boldText = "reader.boldText"
        static let margin = "reader.margin"
        static let verticalMargin = "reader.verticalMargin"
        static let fontDesign = "reader.fontDesign"
        static let customFontName = "reader.customFontName"
        static let titleCentered = "reader.titleCentered"
        static let titleSizeDelta = "reader.titleSizeDelta"
        static let titleBold = "reader.titleBold"
        static let publisherStyles = "reader.publisherStyles"
        static let theme = "reader.theme"
        static let dayTheme = "reader.dayTheme"
        static let nightTheme = "reader.nightTheme"
        static let followSystem = "reader.followSystemAppearance"
        static let customBackground = "reader.customBackground"
        static let customText = "reader.customText"
        static let customImage = "reader.customImage"
        static let pageTurn = "reader.pageTurn"
        static let showHeader = "reader.showHeader"
        static let showFooter = "reader.showFooter"
        static let keepScreenOn = "reader.keepScreenOn"
        static let useSystemBrightness = "reader.useSystemBrightness"
        static let brightness = "reader.brightness"
        static let chineseConversion = "reader.chineseConversion"
    }

    init() {
        let d = UserDefaults.standard
        func double(_ key: String, _ fallback: Double) -> Double { d.object(forKey: key) as? Double ?? fallback }
        func bool(_ key: String, _ fallback: Bool) -> Bool { d.object(forKey: key) as? Bool ?? fallback }
        func color(_ key: String, _ fallback: RGBAColor) -> RGBAColor {
            guard let data = d.data(forKey: key), let value = try? JSONDecoder().decode(RGBAColor.self, from: data) else { return fallback }
            return value
        }
        _fontSize = Published(initialValue: double(Keys.fontSize, 19))
        _lineSpacing = Published(initialValue: double(Keys.lineSpacing, 9))
        _paragraphSpacing = Published(initialValue: double(Keys.paragraphSpacing, 10))
        _letterSpacing = Published(initialValue: double(Keys.letterSpacing, 0))
        _indent = Published(initialValue: d.object(forKey: Keys.indent) as? Int ?? 2)
        _verticalText = Published(initialValue: d.bool(forKey: Keys.verticalText))
        _justified = Published(initialValue: bool(Keys.justified, true))
        _boldText = Published(initialValue: bool(Keys.boldText, false))
        _margin = Published(initialValue: double(Keys.margin, 24))
        _verticalMargin = Published(initialValue: double(Keys.verticalMargin, 8))
        _fontDesign = Published(initialValue: ReaderFontDesign(rawValue: d.string(forKey: Keys.fontDesign) ?? "") ?? .system)
        _customFontName = Published(initialValue: d.string(forKey: Keys.customFontName))
        _titleCentered = Published(initialValue: bool(Keys.titleCentered, false))
        _titleSizeDelta = Published(initialValue: double(Keys.titleSizeDelta, 6))
        _titleBold = Published(initialValue: bool(Keys.titleBold, true))
        _publisherStyles = Published(initialValue: bool(Keys.publisherStyles, true))
        _theme = Published(initialValue: ReaderTheme(rawValue: d.string(forKey: Keys.theme) ?? "") ?? .paper)
        _dayTheme = Published(initialValue: ReaderTheme(rawValue: d.string(forKey: Keys.dayTheme) ?? "") ?? .paper)
        _nightTheme = Published(initialValue: ReaderTheme(rawValue: d.string(forKey: Keys.nightTheme) ?? "") ?? .night)
        _followSystemAppearance = Published(initialValue: bool(Keys.followSystem, false))
        _customBackground = Published(initialValue: color(Keys.customBackground, RGBAColor(red: 0.93, green: 0.90, blue: 0.84)))
        _customText = Published(initialValue: color(Keys.customText, RGBAColor(red: 0.2, green: 0.18, blue: 0.15)))
        _customImagePath = Published(initialValue: d.string(forKey: Keys.customImage))
        _pageTurn = Published(initialValue: PageTurnStyle(rawValue: d.string(forKey: Keys.pageTurn) ?? "") ?? .cover)
        _showHeader = Published(initialValue: bool(Keys.showHeader, true))
        _showFooter = Published(initialValue: bool(Keys.showFooter, true))
        _keepScreenOn = Published(initialValue: bool(Keys.keepScreenOn, true))
        _useSystemBrightness = Published(initialValue: bool(Keys.useSystemBrightness, true))
        _brightness = Published(initialValue: double(Keys.brightness, 0.6))
        _chineseConversion = Published(initialValue: ChineseConversion(rawValue: d.integer(forKey: Keys.chineseConversion)) ?? .off)
        // 导入的字体被删除时回到系统字体
        if let name = customFontName, UIFont(name: name, size: 12) == nil { customFontName = nil }
        if let path = customImagePath, !FileManager.default.fileExists(atPath: CustomThemeImage.url(for: path).path) {
            customImagePath = nil
        }
    }

    private func save(_ value: Any?, _ key: String) {
        if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    private func saveColor(_ value: RGBAColor, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    func palette(for theme: ReaderTheme) -> ReaderPalette {
        guard theme == .custom else { return theme.presetPalette }
        return ReaderPalette(background: customBackground, text: customText,
                             backgroundImagePath: customImagePath.map { CustomThemeImage.url(for: $0).path })
    }

    /// 当前生效的主题：开启「跟随系统」时系统深色用夜间主题、浅色用日间主题
    func effectiveTheme(systemDark: Bool) -> ReaderTheme {
        guard followSystemAppearance else { return theme }
        return systemDark ? nightTheme : dayTheme
    }

    func effectivePalette(systemDark: Bool) -> ReaderPalette {
        // 外观主题开启「绑定阅读主题」时，阅读底色与文字跟随外观主题
        if let bound = ReaderThemeBinding.palette(dark: systemDark) { return bound }
        return palette(for: effectiveTheme(systemDark: systemDark))
    }

    func layoutStyle(systemDark: Bool, replaceRevision: Int = 0) -> LayoutStyle {
        LayoutStyle(fontSize: fontSize, lineSpacing: lineSpacing, paragraphSpacing: paragraphSpacing,
                    letterSpacing: letterSpacing, indent: indent, justified: justified, boldText: boldText,
                    fontDesign: fontDesign, customFontName: customFontName, titleCentered: titleCentered,
                    titleSizeDelta: titleSizeDelta, titleBold: titleBold, publisherStyles: publisherStyles,
                    palette: effectivePalette(systemDark: systemDark),
                    conversion: chineseConversion, replaceRevision: replaceRevision,
                    vertical: verticalText && pageTurn != .scroll)
    }

    /// 选择主题：同时记住它是日间还是夜间主题
    func select(_ newTheme: ReaderTheme) {
        theme = newTheme
        if palette(for: newTheme).isDark { nightTheme = newTheme } else { dayTheme = newTheme }
    }

    func toggleNight(systemDark: Bool) {
        let current = effectiveTheme(systemDark: systemDark)
        followSystemAppearance = false
        if palette(for: current).isDark {
            theme = palette(for: dayTheme).isDark ? .paper : dayTheme
        } else {
            theme = palette(for: nightTheme).isDark ? nightTheme : .night
        }
    }

    func resetTypography() {
        fontSize = 19
        lineSpacing = 9
        paragraphSpacing = 10
        letterSpacing = 0
        indent = 2
        justified = true
        boldText = false
        margin = 24
        verticalMargin = 8
        titleCentered = false
        titleSizeDelta = 6
        titleBold = true
    }
}

/// 自定义主题背景图，保存在 Documents/Themes
enum CustomThemeImage {
    static var directory: URL {
        let url = URL.documentsDirectory.appending(path: "Themes", directoryHint: .isDirectory)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    static func url(for name: String) -> URL { directory.appending(path: name) }

    /// 保存图片（缩到长边 2400 以内）并返回文件名
    static func save(_ data: Data) -> String? {
        guard let image = UIImage(data: data) else { return nil }
        let maxSide: CGFloat = 2400
        let scale = min(1, maxSide / max(image.size.width, image.size.height, 1))
        let size = CGSize(width: floor(image.size.width * scale), height: floor(image.size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let jpeg = resized.jpegData(compressionQuality: 0.88) else { return nil }
        let name = "background-\(UUID().uuidString).jpg"
        do {
            try jpeg.write(to: url(for: name), options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    static func remove(_ name: String?) {
        guard let name else { return }
        try? FileManager.default.removeItem(at: url(for: name))
    }
}
