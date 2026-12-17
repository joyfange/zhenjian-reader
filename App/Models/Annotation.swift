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
}

enum AnnotationKind {
    static let bookmark = "bookmark"
    static let highlight = "highlight"
}

/// 高亮颜色
enum HighlightColors {
    static let all: [UIColor] = [
        UIColor(red: 1.0, green: 0.82, blue: 0.2, alpha: 1),
        UIColor(red: 0.36, green: 0.80, blue: 0.45, alpha: 1),
        UIColor(red: 0.33, green: 0.62, blue: 1.0, alpha: 1),
        UIColor(red: 1.0, green: 0.45, blue: 0.6, alpha: 1),
    ]

    static func color(_ index: Int) -> UIColor {
        all[min(max(index, 0), all.count - 1)]
    }
}
