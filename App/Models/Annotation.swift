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

    /// 划线样式：荧光笔 / 直线 / 波浪线 / 删除线
    var style: HighlightStyle {
        get { styleRaw.flatMap(HighlightStyle.init(rawValue:)) ?? .marker }
        set { styleRaw = newValue == .marker ? nil : newValue.rawValue }
    }

    var hasNote: Bool { !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// 想法里的 #标签（如「#人物 #伏笔」）
    var tags: [String] { NoteTags.parse(note) }

    /// 带出处的引用文字（复制、分享用）
    func citation(bookTitle: String, author: String) -> String {
        var lines = ["「\(text.trimmingCharacters(in: .whitespacesAndNewlines))」"]
        var source = "—— 《\(bookTitle)》"
        if !author.isEmpty { source += " \(author)" }
        if !chapterTitle.isEmpty { source += " · \(chapterTitle)" }
        lines.append(source)
        if hasNote { lines.append("想法：\(note)") }
        return lines.joined(separator: "\n")
    }
}

/// 划线样式（参照纸书上的几种笔：荧光笔、直线、波浪线、删除线）
enum HighlightStyle: String, CaseIterable, Identifiable, Codable {
    case marker, underline, wavy, strike

    var id: String { rawValue }

    var name: String {
        switch self {
        case .marker: return "荧光笔"
        case .underline: return "直线"
        case .wavy: return "波浪线"
        case .strike: return "删除线"
        }
    }

    var shortName: String {
        switch self {
        case .marker: return "荧光"
        case .underline: return "直线"
        case .wavy: return "波浪"
        case .strike: return "删除"
        }
    }

    static let lastKey = "reader.highlight.lastStyle"
    static let lastColorKey = "reader.highlight.lastColor"

    /// 新划线用的样式 / 颜色：记住上次选的
    static var last: HighlightStyle {
        get { UserDefaults.standard.string(forKey: lastKey).flatMap(HighlightStyle.init(rawValue:)) ?? .marker }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: lastKey) }
    }

    static var lastColor: Int {
        get { min(max(UserDefaults.standard.integer(forKey: lastColorKey), 0), HighlightColors.all.count - 1) }
        set { UserDefaults.standard.set(newValue, forKey: lastColorKey) }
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
}

/// 高亮颜色（前 4 个是旧版就有的，序号不能变；v0.60.5 加了紫、橙、红）
enum HighlightColors {
    static let all: [UIColor] = [
        UIColor(red: 1.0, green: 0.82, blue: 0.2, alpha: 1),
        UIColor(red: 0.36, green: 0.80, blue: 0.45, alpha: 1),
        UIColor(red: 0.33, green: 0.62, blue: 1.0, alpha: 1),
        UIColor(red: 1.0, green: 0.45, blue: 0.6, alpha: 1),
        UIColor(red: 0.66, green: 0.48, blue: 0.95, alpha: 1),
        UIColor(red: 1.0, green: 0.58, blue: 0.22, alpha: 1),
        UIColor(red: 0.92, green: 0.26, blue: 0.24, alpha: 1),
    ]

    static let names = ["黄", "绿", "蓝", "粉", "紫", "橙", "红"]

    static func name(_ index: Int) -> String { names[min(max(index, 0), names.count - 1)] }

    static func color(_ index: Int) -> UIColor {
        all[min(max(index, 0), all.count - 1)]
    }
}
