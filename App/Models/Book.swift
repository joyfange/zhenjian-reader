import Foundation
import SwiftData

/// 书架上的一本书。正文以 UTF-8 文本保存在 Documents/Books 目录。
@Model
final class Book {
    @Attribute(.unique) var id: UUID
    var title: String
    var author: String
    var format: String
    var addedAt: Date
    var lastReadAt: Date?
    var chapterIndex: Int
    /// 当前页在章节排版文本中的起始位置（UTF-16 偏移）
    var chapterOffset: Int
    var progress: Double
    var chapterCount: Int
    var currentChapterTitle: String
    var fileSize: Int
    /// 封面图片路径，相对 Books 目录
    var coverPath: String?

    init(id: UUID = UUID(), title: String, author: String, format: String, chapterCount: Int, fileSize: Int) {
        self.id = id
        self.title = title
        self.author = author
        self.format = format
        self.addedAt = Date()
        self.lastReadAt = nil
        self.chapterIndex = 0
        self.chapterOffset = 0
        self.progress = 0
        self.chapterCount = chapterCount
        self.currentChapterTitle = ""
        self.fileSize = fileSize
        self.coverPath = nil
    }

    var progressLabel: String {
        lastReadAt == nil ? "未读" : String(format: "已读 %.0f%%", progress * 100)
    }
}

/// 章节在全文中的位置（UTF-16 偏移）
struct Chapter: Codable, Hashable {
    var title: String
    var start: Int
    var length: Int
    /// EPUB 章节文件，相对书籍解压目录
    var href: String? = nil
}
