import Foundation
import SwiftData
import UIKit

/// 书签与高亮 / 笔记。位置记在章节排版文本里（UTF-16 偏移），同时保存原文，
/// 排版设置变化后按原文重新定位
@Model
final class Annotation {
    @Attribute(.unique) var id: UUID
    var bookID: UUID
    /// "bookmark" 或 "highlight"
    var kind: String
    var chapterIndex: Int
    var offset: Int
    var length: Int
    var text: String
    var note: String
    var colorIndex: Int
    var chapterTitle: String
    var createdAt: Date
    /// 划线样式（v0.60.5 新增，可选：旧数据为 nil = 荧光笔）。存 HighlightStyle 的 rawValue
    var styleRaw: String?
    /// 最近一次修改想法 / 颜色 / 样式的时间（v0.60.5 新增，可选）
    var updatedAt: Date?
    /// 收藏（置顶）的时间（v0.64.0 新增，可选：nil = 没收藏，旧数据都是 nil）。收藏的笔记排在这本书的最前面
    var favoritedAt: Date?

    init(bookID: UUID, kind: String, chapterIndex: Int, offset: Int, length: Int, text: String,
         chapterTitle: String, colorIndex: Int = 0, note: String = "") {
        self.id = UUID()
        self.bookID = bookID
        self.kind = kind
        self.chapterIndex = chapterIndex
        self.offset = offset
        self.length = length
        self.text = text
        self.note = note
        self.colorIndex = colorIndex
        self.chapterTitle = chapterTitle
        self.createdAt = Date()
    }

    var isBookmark: Bool { kind == AnnotationKind.bookmark }

    /// 划线样式：荧光笔 / 直线 / 波浪线 / 删除线。设置任何一种笔都会让擦掉的线重新出现
    var style: HighlightStyle {
        get { styleRaw.flatMap(HighlightStyle.init(rawValue:)) ?? .marker }
        set { styleRaw = newValue == .marker ? nil : newValue.rawValue }
    }

    /// 有没有画线（擦除后只留想法的为 false：正文上不画线、点正文不选中它，只在原文末尾留想法标记）
    var hasLine: Bool { kind != AnnotationKind.highlight || styleRaw != AnnotationKind.noLineStyle }

    /// 擦除（v0.61.1）：只擦线。有想法的留下想法（变成只有想法、没有线）；没有想法的整条删掉。返回 true 表示要整条删除
    func eraseLine() -> Bool {
        guard hasNote else { return true }
        styleRaw = AnnotationKind.noLineStyle
        updatedAt = Date()
        return false
    }

    /// 笔记编辑页保存：想法、颜色、笔。只有想法的那种：只有真的换了颜色或笔才重新画线（编辑页默认显示的荧光笔不算）
    func applyEdit(note newNote: String, color: Int, style newStyle: HighlightStyle) {
        note = newNote.trimmingCharacters(in: .whitespacesAndNewlines)
        if !isBookmark {
            if hasLine || color != colorIndex || newStyle != style {
                colorIndex = color
                style = newStyle
            }
        }
        updatedAt = Date()
    }

    /// 只有想法没有线、想法又被清空了：这条已经什么都没有，应当删掉
    var isEmptyNoteOnly: Bool { !isBookmark && !hasLine && !hasNote }

    var hasNote: Bool { !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// 显示、复制用的原文：去掉插图 / 首字下沉占位符（U+FFFC），段落分隔符换成换行
    var displayText: String { Annotation.clean(text) }

    static func clean(_ raw: String) -> String {
        guard raw.contains("\u{FFFC}") || raw.contains("\u{2029}") || raw.contains("\u{2028}") else { return raw }
        return raw.replacingOccurrences(of: "\u{FFFC}", with: "")
            .replacingOccurrences(of: "\u{2029}", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
    }

    /// 想法里的 #标签（如「#人物 #伏笔」）
    var tags: [String] { NoteTags.parse(note) }

    /// 带出处的引用文字（复制、分享用）
    func citation(bookTitle: String, author: String) -> String {
        var lines = ["「\(displayText.trimmingCharacters(in: .whitespacesAndNewlines))」"]
        var source = "—— 《\(bookTitle)》"
        if !author.isEmpty { source += " \(author)" }
        if !chapterTitle.isEmpty { source += " · \(chapterTitle)" }
        lines.append(source)
        if hasNote { lines.append("想法：\(note)") }
        return lines.joined(separator: "\n")
    }
}

/// 划线样式（参照纸书上的几种笔：荧光笔、直线、波浪线、虚线、删除线、字色）。
/// rawValue 存进数据库，不能改；v0.60.6 加了 dashed、text（旧版本读到会当荧光笔显示）
enum HighlightStyle: String, CaseIterable, Identifiable, Codable {
    case marker, underline, wavy, dashed, strike
    case textColor = "text"

    var id: String { rawValue }

    var name: String {
        switch self {
        case .marker: return "荧光笔"
        case .underline: return "直线"
        case .wavy: return "波浪线"
        case .dashed: return "虚线"
        case .strike: return "删除线"
        case .textColor: return "字色"
        }
    }

    var shortName: String {
        switch self {
        case .marker: return "荧光"
        case .underline: return "直线"
        case .wavy: return "波浪"
        case .dashed: return "虚线"
        case .strike: return "删除"
        case .textColor: return "字色"
        }
    }

    /// 画在字下面的线（直线、波浪线、虚线）
    var isUnderline: Bool { self == .underline || self == .wavy || self == .dashed }

    static let lastKey = "reader.highlight.lastStyle"
    static let lastColorKey = "reader.highlight.lastColor"

    /// 新划线用的样式 / 颜色：记住上次选的
    static var last: HighlightStyle {
        get { UserDefaults.standard.string(forKey: lastKey).flatMap(HighlightStyle.init(rawValue:)) ?? .marker }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: lastKey) }
    }

    static var lastColor: Int {
        get { min(max(UserDefaults.standard.integer(forKey: lastColorKey), 0), HighlightColors.count - 1) }
        set { UserDefaults.standard.set(newValue, forKey: lastColorKey) }
    }
}

/// 直线 / 波浪线 / 虚线离字多远、多粗（我的笔记设置里可调）。按字号的比例算，换字号时一起变
enum HighlightLineSettings {
    static let gapKey = "reader.highlight.lineGap"
    static let weightKey = "reader.highlight.lineWeight"

    struct Option: Hashable {
        let value: Double
        let name: String
    }

    /// 线和字底的距离（字号的倍数）：贴近 / 标准 / 宽松
    static let gapOptions: [Option] = [Option(value: 0.07, name: "贴近"), Option(value: 0.14, name: "标准"), Option(value: 0.22, name: "宽松")]
    /// 粗细（标准粗细的倍数）
    static let weightOptions: [Option] = [Option(value: 0.75, name: "细"), Option(value: 1.0, name: "标准"), Option(value: 1.4, name: "粗")]

    static var gap: Double {
        get {
            let stored = UserDefaults.standard.double(forKey: gapKey)
            return stored > 0 ? min(max(stored, 0.03), 0.4) : 0.14
        }
        set { UserDefaults.standard.set(newValue, forKey: gapKey) }
    }

    static var weight: Double {
        get {
            let stored = UserDefaults.standard.double(forKey: weightKey)
            return stored > 0 ? min(max(stored, 0.5), 2) : 1.0
        }
        set { UserDefaults.standard.set(newValue, forKey: weightKey) }
    }
}

/// 想法里的 #标签：# 后面到空白或标点为止
enum NoteTags {
    private static let stops = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: "#＃，。、；：！？,.;:!?()（）[]【】「」『』“”\"'"))

    static func parse(_ text: String) -> [String] {
        guard text.contains("#") || text.contains("＃") else { return [] }
        var result: [String] = []
        var current: String?
        func flush() {
            if let tag = current, !tag.isEmpty, tag.count <= 20, !result.contains(tag) { result.append(tag) }
            current = nil
        }
        for scalar in text.unicodeScalars {
            if scalar == "#" || scalar == "＃" {
                flush()
                current = ""
            } else if current != nil {
                if stops.contains(scalar) { flush() } else { current?.unicodeScalars.append(scalar) }
            }
        }
        flush()
        return result
    }
}

enum AnnotationKind {
    static let bookmark = "bookmark"
    static let highlight = "highlight"
    /// 擦掉了线、只留想法时 styleRaw 存的值（v0.61.1）。不新增数据库字段：旧版本读到它会当荧光笔显示，备份照常带上
    static let noLineStyle = "none"
}

/// 高亮颜色（前 4 个是旧版就有的，序号不能变；v0.60.5 加了紫、橙、红；v0.60.6 加了第 8 个「主题色」跟随阅读主题）。
/// 前 7 个可以在「笔记颜色」里改色值、改名字（存在 UserDefaults，序号不变，旧划线跟着变）
enum HighlightColors {
    static let defaults: [UIColor] = [
        UIColor(red: 1.0, green: 0.82, blue: 0.2, alpha: 1),
        UIColor(red: 0.36, green: 0.80, blue: 0.45, alpha: 1),
        UIColor(red: 0.33, green: 0.62, blue: 1.0, alpha: 1),
        UIColor(red: 1.0, green: 0.45, blue: 0.6, alpha: 1),
        UIColor(red: 0.66, green: 0.48, blue: 0.95, alpha: 1),
        UIColor(red: 1.0, green: 0.58, blue: 0.22, alpha: 1),
        UIColor(red: 0.92, green: 0.26, blue: 0.24, alpha: 1),
    ]
    static let defaultNames = ["黄", "绿", "蓝", "粉", "紫", "橙", "红"]
    /// 主题色的序号（跟随阅读主题，不能改）
    static let themeIndex = 7
    static let count = 8

    static let colorsKey = "reader.highlight.customColors"
    static let namesKey = "reader.highlight.customNames"

    private static let lock = NSLock()
    private static var cachedColors: [Int: UIColor]?
    private static var cachedNames: [Int: String]?
    private static var accent = UIColor(red: 0.68, green: 0.27, blue: 0.20, alpha: 1)

    /// 阅读页打开 / 换主题时更新主题色
    static func setThemeAccent(_ color: UIColor) {
        lock.lock(); defer { lock.unlock() }
        accent = color
    }

    private static func overrides() -> (colors: [Int: UIColor], names: [Int: String]) {
        lock.lock(); defer { lock.unlock() }
        if let cachedColors, let cachedNames { return (cachedColors, cachedNames) }
        var colors: [Int: UIColor] = [:]
        for (key, value) in (UserDefaults.standard.dictionary(forKey: colorsKey) as? [String: String]) ?? [:] {
            let digits = value.hasPrefix("#") ? String(value.dropFirst()) : value
            if let index = Int(key), index >= 0, index < themeIndex, digits.count == 6, UInt64(digits, radix: 16) != nil {
                colors[index] = RGBAColor.hex(digits).uiColor
            }
        }
        var names: [Int: String] = [:]
        for (key, value) in (UserDefaults.standard.dictionary(forKey: namesKey) as? [String: String]) ?? [:] {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if let index = Int(key), index >= 0, index < themeIndex, !trimmed.isEmpty { names[index] = String(trimmed.prefix(6)) }
        }
        cachedColors = colors
        cachedNames = names
        return (colors, names)
    }

    /// 所有颜色（含主题色），按序号
    static var all: [UIColor] { (0..<count).map(color) }

    static func color(_ index: Int) -> UIColor {
        let i = min(max(index, 0), count - 1)
        if i == themeIndex {
            lock.lock(); defer { lock.unlock() }
            return accent
        }
        return overrides().colors[i] ?? defaults[i]
    }

    /// 颜色名（不带「色」字）
    static func name(_ index: Int) -> String {
        let i = min(max(index, 0), count - 1)
        if i == themeIndex { return "主题" }
        return overrides().names[i] ?? defaultNames[i]
    }

    static func isCustomized(_ index: Int) -> Bool {
        guard index >= 0, index < themeIndex else { return false }
        let current = overrides()
        return current.colors[index] != nil || current.names[index] != nil
    }

    /// 改某个颜色（nil = 恢复默认）
    static func setColor(_ color: UIColor?, at index: Int) {
        guard index >= 0, index < themeIndex else { return }
        var stored = (UserDefaults.standard.dictionary(forKey: colorsKey) as? [String: String]) ?? [:]
        if let color { stored[String(index)] = RGBAColor(color).hexString } else { stored.removeValue(forKey: String(index)) }
        UserDefaults.standard.set(stored, forKey: colorsKey)
        invalidate()
    }

    /// 改名字（空 = 恢复默认名）
    static func setName(_ name: String?, at index: Int) {
        guard index >= 0, index < themeIndex else { return }
        var stored = (UserDefaults.standard.dictionary(forKey: namesKey) as? [String: String]) ?? [:]
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == defaultNames[index] { stored.removeValue(forKey: String(index)) } else { stored[String(index)] = String(trimmed.prefix(6)) }
        UserDefaults.standard.set(stored, forKey: namesKey)
        invalidate()
    }

    static func reset(_ index: Int) {
        setColor(nil, at: index)
        setName(nil, at: index)
    }

    /// 备份恢复等改了 UserDefaults 后重新读
    static func invalidate() {
        lock.lock(); defer { lock.unlock() }
        cachedColors = nil
        cachedNames = nil
    }
}
