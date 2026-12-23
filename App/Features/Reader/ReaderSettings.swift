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

// MARK: - 主题（ReaderTheme、ReaderThemeLibrary 见 ReaderThemeLibrary.swift）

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
    /// 章节标题样式（不使用时为 nil，用上面的简单标题）
    var chapterTitle: ChapterTitleStyle? = nil
    /// 正则高亮（总开关关闭时为空）
    var highlightRules: [ReaderHighlightRule] = []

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
    /// 全 App 共用的一份（App 启动时创建）。只在点按时读设置的页面（书架、笔记、统计……开书时取纸色）用它，
    /// 不用 @EnvironmentObject 订阅：否则在阅读页拖一下滑杆，后面整个书架、统计页也跟着每一格重画一遍
    static let shared = ReaderSettings()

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
    @Published var theme: ReaderTheme { didSet { save(theme.id, Keys.theme) } }
    @Published var dayTheme: ReaderTheme { didSet { save(dayTheme.id, Keys.dayTheme) } }
    @Published var nightTheme: ReaderTheme { didSet { save(nightTheme.id, Keys.nightTheme) } }
    /// 主题库（改色、新建、删除、隐藏）变化时加一，让阅读页和设置页刷新
    @Published private(set) var themeRevision = 0
    @Published var followSystemAppearance: Bool { didSet { save(followSystemAppearance, Keys.followSystem) } }
    @Published var customBackground: RGBAColor { didSet { saveColor(customBackground, Keys.customBackground) } }
    @Published var customText: RGBAColor { didSet { saveColor(customText, Keys.customText) } }
    @Published var customImagePath: String? { didSet { save(customImagePath, Keys.customImage) } }
    @Published var pageTurn: PageTurnStyle { didSet { save(pageTurn.rawValue, Keys.pageTurn) } }
    @Published var showHeader: Bool { didSet { save(showHeader, Keys.showHeader) } }
    @Published var showFooter: Bool { didSet { save(showFooter, Keys.showFooter) } }
    /// 页眉页脚每格显示的内容与样式
    @Published var tipConfig: ReaderTipConfig {
        // 拖页眉页脚边距滑杆时每一格都会改：合并成停下 0.4 秒后存一次（切到后台时立刻存）
        didSet { scheduleTipConfigSave() }
    }
    private var tipSaveWork: DispatchWorkItem?

    private func scheduleTipConfigSave() {
        tipSaveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveTipConfigNow() }
        tipSaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func saveTipConfigNow() {
        tipSaveWork?.cancel()
        tipSaveWork = nil
        if let data = try? JSONEncoder().encode(tipConfig) { UserDefaults.standard.set(data, forKey: Keys.tipConfig) }
    }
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
        static let tipConfig = "reader.tipConfig"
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
        _theme = Published(initialValue: ReaderTheme(id: ReaderThemeLibrary.migrate(d.string(forKey: Keys.theme) ?? "parchment")))
        _dayTheme = Published(initialValue: ReaderTheme(id: ReaderThemeLibrary.migrate(d.string(forKey: Keys.dayTheme) ?? "parchment")))
        _nightTheme = Published(initialValue: ReaderTheme(id: ReaderThemeLibrary.migrate(d.string(forKey: Keys.nightTheme) ?? "night")))
        _followSystemAppearance = Published(initialValue: bool(Keys.followSystem, false))
        _customBackground = Published(initialValue: color(Keys.customBackground, RGBAColor(red: 0.93, green: 0.90, blue: 0.84)))
        _customText = Published(initialValue: color(Keys.customText, RGBAColor(red: 0.2, green: 0.18, blue: 0.15)))
        _customImagePath = Published(initialValue: d.string(forKey: Keys.customImage))
        _pageTurn = Published(initialValue: PageTurnStyle(rawValue: d.string(forKey: Keys.pageTurn) ?? "") ?? .cover)
        _showHeader = Published(initialValue: bool(Keys.showHeader, true))
        _showFooter = Published(initialValue: bool(Keys.showFooter, true))
        _tipConfig = Published(initialValue: d.data(forKey: Keys.tipConfig)
            .flatMap { try? JSONDecoder().decode(ReaderTipConfig.self, from: $0) } ?? .standard)
        _keepScreenOn = Published(initialValue: bool(Keys.keepScreenOn, true))
        _useSystemBrightness = Published(initialValue: bool(Keys.useSystemBrightness, true))
        _brightness = Published(initialValue: double(Keys.brightness, 0.6))
        _chineseConversion = Published(initialValue: ChineseConversion(rawValue: d.integer(forKey: Keys.chineseConversion)) ?? .off)
        // 导入的字体被删除时回到系统字体
        if let name = customFontName, UIFont(name: name, size: 12) == nil { customFontName = nil }
        if let path = customImagePath, !FileManager.default.fileExists(atPath: CustomThemeImage.url(for: path).path) {
            customImagePath = nil
        }
        migrateCustomTheme()
        validateThemes()
        NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            guard let self, self.tipSaveWork != nil else { return }
            self.saveTipConfigNow()
        }
    }

    /// 旧版的「自定义」主题转成一个新建主题（只做一次）
    private func migrateCustomTheme() {
        let flag = "reader.themesMigratedV2"
        guard !defaults.bool(forKey: flag) else { return }
        defaults.set(true, forKey: flag)
        let usesCustom = [theme.id, dayTheme.id, nightTheme.id].contains("custom")
        guard usesCustom else { return }
        let custom = ReaderThemeLibrary.UserTheme(
            id: ReaderThemeLibrary.newUserThemeID(), name: "自定义",
            dark: customBackground.luminance < 0.4,
            background: customBackground, text: customText,
            imageName: customImagePath, usesImage: customImagePath != nil)
        ReaderThemeLibrary.saveUserTheme(custom)
        let replacement = ReaderTheme(id: custom.id)
        if theme.id == "custom" { theme = replacement }
        if dayTheme.id == "custom" { dayTheme = custom.dark ? .paper : replacement }
        if nightTheme.id == "custom" { nightTheme = custom.dark ? replacement : .night }
    }

    /// 选中的主题被删掉时换回默认
    private func validateThemes() {
        if !ReaderThemeLibrary.exists(theme.id) { theme = theme.isDark ? fallbackTheme(dark: true) : fallbackTheme(dark: false) }
        if !ReaderThemeLibrary.exists(dayTheme.id) || dayTheme.isDark { dayTheme = fallbackTheme(dark: false) }
        if !ReaderThemeLibrary.exists(nightTheme.id) || !nightTheme.isDark { nightTheme = fallbackTheme(dark: true) }
        // 在 init 里赋值不会触发 didSet，这里显式保存一次
        save(theme.id, Keys.theme)
        save(dayTheme.id, Keys.dayTheme)
        save(nightTheme.id, Keys.nightTheme)
    }

    func fallbackTheme(dark: Bool) -> ReaderTheme {
        ReaderThemeLibrary.themes(dark: dark, includeHidden: true).first ?? (dark ? .night : .paper)
    }

    /// 修改主题库（改色、新建、删除、隐藏）；之后刷新并检查选中的主题是否还在
    func updateThemes(_ change: () -> Void) {
        change()
        validateThemes()
        themeRevision += 1
    }

    private func save(_ value: Any?, _ key: String) {
        if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    private func saveColor(_ value: RGBAColor, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    func palette(for theme: ReaderTheme) -> ReaderPalette {
        _ = themeRevision
        return ReaderThemeLibrary.palette(for: theme.id)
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

    func layoutStyle(systemDark: Bool, replaceRevision: Int = 0, chapterTitle: ChapterTitleStyle? = nil,
                     highlightRules: [ReaderHighlightRule] = []) -> LayoutStyle {
        LayoutStyle(fontSize: fontSize, lineSpacing: lineSpacing, paragraphSpacing: paragraphSpacing,
                    letterSpacing: letterSpacing, indent: indent, justified: justified, boldText: boldText,
                    fontDesign: fontDesign, customFontName: customFontName, titleCentered: titleCentered,
                    titleSizeDelta: titleSizeDelta, titleBold: titleBold, publisherStyles: publisherStyles,
                    palette: effectivePalette(systemDark: systemDark),
                    conversion: chineseConversion, replaceRevision: replaceRevision,
                    vertical: verticalText && pageTurn != .scroll,
                    chapterTitle: chapterTitle, highlightRules: highlightRules)
    }

    /// 选择主题：同时记住它是日间还是夜间主题
    func select(_ newTheme: ReaderTheme) {
        theme = newTheme
        if newTheme.isDark { nightTheme = newTheme } else { dayTheme = newTheme }
    }

    func toggleNight(systemDark: Bool) {
        let current = effectiveTheme(systemDark: systemDark)
        followSystemAppearance = false
        if current.isDark {
            theme = dayTheme.isDark ? fallbackTheme(dark: false) : dayTheme
        } else {
            theme = nightTheme.isDark ? nightTheme : fallbackTheme(dark: true)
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
