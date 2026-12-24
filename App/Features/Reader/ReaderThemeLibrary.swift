import SwiftUI
import UIKit

// MARK: - 阅读主题（参照 主流阅读软件 的 ReaderThemeLibrary，并加入 主流阅读软件 的「自动文字颜色」）
//
// - 内置浅色 / 深色预设，可以直接改文字、背景颜色和背景图（改的是预设自己）；
// - 可以新建任意多个浅色 / 深色主题；
// - 每个主题都可以隐藏；内置预设删除后可以在「管理主题」里恢复；
// - 主题包可以导出 / 导入（配色、背景图、字号、间距、边距、标题）。

struct ReaderTheme: Hashable, Identifiable {
    let id: String

    init(id: String) { self.id = id }

    static let paper = ReaderTheme(id: "parchment")
    static let night = ReaderTheme(id: "night")

    var name: String { ReaderThemeLibrary.name(of: id) }
    var isDark: Bool { ReaderThemeLibrary.isDark(id) }
    var presetPalette: ReaderPalette { ReaderThemeLibrary.palette(for: id) }
    var isBuiltin: Bool { ReaderThemeLibrary.builtin(id) != nil }
    var isUser: Bool { ReaderThemeLibrary.userTheme(id) != nil }
}

enum ReaderThemeLibrary {
    struct Builtin {
        let id: String
        let name: String
        let dark: Bool
        let background: RGBAColor
        let text: RGBAColor
    }

    /// 内置预设：参考微信读书 / Apple 图书的纸色与夜间色（主流阅读软件），另保留原来的「樱粉」
    static let builtins: [Builtin] = [
        .init(id: "wechat", name: "微信读书", dark: false, background: hex(0xC0EDC6), text: hex(0x0B0B0B)),
        .init(id: "preset1", name: "纯白", dark: false, background: hex(0xFFFFFF), text: hex(0x1F1F1F)),
        .init(id: "warmWhite", name: "暖白", dark: false, background: hex(0xFAF6EE), text: hex(0x37322B)),
        .init(id: "parchment", name: "羊皮纸", dark: false, background: hex(0xF1E4C6), text: hex(0x4A3A22)),
        .init(id: "preset5", name: "天青", dark: false, background: hex(0xD9E8EF), text: hex(0x2F3E46)),
        .init(id: "sakura", name: "樱粉", dark: false, background: hex(0xF9E6E8), text: hex(0x4A2D32)),
        .init(id: "night", name: "夜间", dark: true, background: hex(0x000000), text: hex(0xADADAD)),
        .init(id: "graphite", name: "石墨", dark: true, background: hex(0x1C1C1E), text: hex(0xC4C4C8)),
        .init(id: "deepBlue", name: "深蓝", dark: true, background: hex(0x111B2A), text: hex(0xA9B8CB)),
        .init(id: "inkGreen", name: "墨绿", dark: true, background: hex(0x0F2018), text: hex(0xA8C4B2)),
        .init(id: "mocha", name: "暮褐", dark: true, background: hex(0x1F1A15), text: hex(0xC5B69C))
    ]

    struct Override: Codable, Equatable {
        var background: RGBAColor?
        var text: RGBAColor?
        var imageName: String?
        var usesImage = false
    }

    struct UserTheme: Codable, Equatable, Identifiable {
        var id: String
        var name: String
        var dark: Bool
        var background: RGBAColor
        var text: RGBAColor
        var imageName: String?
        var usesImage = false
    }

    static let overridesKey = "reader.themeOverrides"
    static let userThemesKey = "reader.userThemes"
    static let hiddenKey = "reader.hiddenThemes"
    static let deletedKey = "reader.deletedThemes"
    static let userPrefix = "user-"
    static let maxUserThemes = 40

    private static var defaults: UserDefaults { .standard }

    static func hex(_ value: UInt32) -> RGBAColor {
        RGBAColor(red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }

    /// 旧版本的主题 id 换成新 id
    static func migrate(_ id: String) -> String {
        switch id {
        case "paper": return "parchment"
        case "white": return "preset1"
        case "green": return "wechat"
        case "blue": return "preset5"
        case "pink": return "sakura"
        case "gray": return "graphite"
        case "black": return "night"
        default: return id
        }
    }

    // MARK: 存取

    private static func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        if let value = try? JSONDecoder().decode(T.self, from: data) { return value }
        // 读不出来（v0.61.1）：下次保存前先把原始数据备份一份
        SafeDecode.backUp(data, name: key)
        return nil
    }

    private static func store<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    static func overrides() -> [String: Override] { load([String: Override].self, overridesKey) ?? [:] }
    static func override(_ id: String) -> Override? { overrides()[id] }

    static func setOverride(_ id: String, _ value: Override?) {
        var all = overrides()
        let oldImage = all[id]?.imageName
        all[id] = value
        store(all, overridesKey)
        if let oldImage, oldImage != value?.imageName { CustomThemeImage.remove(oldImage) }
    }

    static func userThemes() -> [UserTheme] { load([UserTheme].self, userThemesKey) ?? [] }
    static func userTheme(_ id: String) -> UserTheme? {
        guard id.hasPrefix(userPrefix) else { return nil }
        return userThemes().first { $0.id == id }
    }

    static func saveUserTheme(_ theme: UserTheme) {
        var all = userThemes()
        if let index = all.firstIndex(where: { $0.id == theme.id }) {
            let oldImage = all[index].imageName
            all[index] = theme
            store(all, userThemesKey)
            if let oldImage, oldImage != theme.imageName { CustomThemeImage.remove(oldImage) }
        } else {
            all.append(theme)
            store(all, userThemesKey)
        }
    }

    static func newUserThemeID() -> String { userPrefix + UUID().uuidString.lowercased() }

    static func hiddenIDs() -> Set<String> { Set(defaults.stringArray(forKey: hiddenKey) ?? []) }
    static func setHidden(_ id: String, _ hidden: Bool) {
        var ids = hiddenIDs()
        if hidden { ids.insert(id) } else { ids.remove(id) }
        defaults.set(ids.sorted(), forKey: hiddenKey)
    }

    static func deletedIDs() -> Set<String> { Set(defaults.stringArray(forKey: deletedKey) ?? []) }

    /// 删除：新建的直接删掉；内置预设记为已删除（连同改过的颜色、背景图），可以恢复
    static func delete(_ id: String) {
        if let theme = userTheme(id) {
            store(userThemes().filter { $0.id != id }, userThemesKey)
            CustomThemeImage.remove(theme.imageName)
        } else if builtin(id) != nil {
            setOverride(id, nil)
            var ids = deletedIDs()
            ids.insert(id)
            defaults.set(ids.sorted(), forKey: deletedKey)
        }
        setHidden(id, false)
    }

    static func restoreDeleted(_ id: String) {
        var ids = deletedIDs()
        ids.remove(id)
        defaults.set(ids.sorted(), forKey: deletedKey)
    }

    // MARK: 查询

    static func builtin(_ id: String) -> Builtin? { builtins.first { $0.id == id } }

    static func exists(_ id: String) -> Bool {
        if builtin(id) != nil { return !deletedIDs().contains(id) }
        return userTheme(id) != nil
    }

    static func name(of id: String) -> String {
        if let builtin = builtin(id) { return builtin.name }
        return userTheme(id)?.name ?? "自定义"
    }

    static func isDark(_ id: String) -> Bool {
        if let builtin = builtin(id) { return builtin.dark }
        if let user = userTheme(id) { return user.dark }
        return false
    }

    static func originalPalette(_ id: String) -> ReaderPalette? {
        builtin(id).map { ReaderPalette(background: $0.background, text: $0.text) }
    }

    static func palette(for id: String) -> ReaderPalette {
        if let builtin = builtin(id) {
            let custom = override(id)
            return ReaderPalette(background: custom?.background ?? builtin.background,
                                 text: custom?.text ?? builtin.text,
                                 backgroundImagePath: imagePath(custom?.imageName, uses: custom?.usesImage ?? false))
        }
        if let user = userTheme(id) {
            return ReaderPalette(background: user.background, text: user.text,
                                 backgroundImagePath: imagePath(user.imageName, uses: user.usesImage))
        }
        let fallback = builtins.first { $0.id == "parchment" }!
        return ReaderPalette(background: fallback.background, text: fallback.text)
    }

    /// 主题的背景图文件名（不管是否在用）
    static func imageName(_ id: String) -> String? {
        if builtin(id) != nil { return override(id)?.imageName }
        return userTheme(id)?.imageName
    }

    static func usesImage(_ id: String) -> Bool {
        if builtin(id) != nil { return override(id)?.usesImage ?? false }
        return userTheme(id)?.usesImage ?? false
    }

    private static func imagePath(_ name: String?, uses: Bool) -> String? {
        guard uses, let name else { return nil }
        let url = CustomThemeImage.url(for: name)
        return FileManager.default.fileExists(atPath: url.path) ? url.path : nil
    }

    /// 某一排要显示的主题（内置在前，新建的在后）
    static func themes(dark: Bool, includeHidden: Bool = false) -> [ReaderTheme] {
        let hidden = includeHidden ? [] : hiddenIDs()
        let deleted = deletedIDs()
        let presets = builtins.filter { $0.dark == dark && !deleted.contains($0.id) && !hidden.contains($0.id) }.map { ReaderTheme(id: $0.id) }
        let users = userThemes().filter { $0.dark == dark && !hidden.contains($0.id) }.map { ReaderTheme(id: $0.id) }
        return presets + users
    }

    /// 主流阅读软件 的「自动文字颜色」：按背景亮度给出清晰、带一点底色倾向的文字颜色
    static func automaticText(for background: RGBAColor) -> RGBAColor {
        let base = background.uiColor
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        base.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        if background.luminance >= 0.5 {
            return RGBAColor(UIColor(hue: hue, saturation: min(saturation, 0.35) * 0.6, brightness: 0.16, alpha: 1))
        } else {
            return RGBAColor(UIColor(hue: hue, saturation: min(saturation, 0.3) * 0.5, brightness: 0.74, alpha: 1))
        }
    }

    /// 文字与背景对比度（WCAG）
    static func contrast(_ a: RGBAColor, _ b: RGBAColor) -> Double {
        func channel(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        func lum(_ c: RGBAColor) -> Double { 0.2126 * channel(c.red) + 0.7152 * channel(c.green) + 0.0722 * channel(c.blue) }
        let l1 = lum(a), l2 = lum(b)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }
}

// MARK: - 主题包（导出 / 导入）

struct ReaderThemePack: Codable {
    static let formatID = "zhenjian.readerTheme"
    static let fileExtension = "zjreadtheme"

    var format = ReaderThemePack.formatID
    var version = 1
    var name: String
    var dark: Bool
    var background: RGBAColor
    var text: RGBAColor
    var usesImage: Bool
    var imageData: Data?
    var fontSize: Double?
    var lineSpacing: Double?
    var paragraphSpacing: Double?
    var letterSpacing: Double?
    var indent: Int?
    var justified: Bool?
    var boldText: Bool?
    var margin: Double?
    var verticalMargin: Double?
    var titleCentered: Bool?
    var titleSizeDelta: Double?
    var titleBold: Bool?
}
