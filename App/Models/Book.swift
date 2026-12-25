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
    /// 手动阅读状态（v0.62.0 新增，可选）：nil = 自动（按进度推算）；否则是 BookStatus 的 rawValue（want / reading / finished / abandoned）
    var statusRaw: String? = nil
    /// 正文字数（v0.62.0 新增，带默认值）：0 = 还没统计；-1 = 统计过但没有文字（PDF、漫画、读不出文字）
    var wordCount: Int = 0
    /// 评分（v0.63.0 新增，带默认值）：0 = 未评，1–5 星
    var rating: Int = 0
    /// 短评（v0.63.0 新增，带默认值）：空 = 没写
    var review: String = ""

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
        switch effectiveStatus {
        case .want: return "想读"
        case .abandoned: return "已弃置"
        case .finished: return "已读完"
        // 没打开过、手动标成正在读的书：显示「正在读」，和所在的页签一致
        case .reading: return lastReadAt == nil ? "正在读" : String(format: "已读 %.0f%%", progress * 100)
        case .unread: return "未读"
        }
    }

    /// 按进度推算的状态：没打开过 = 未读；读到 99.5% 以上 = 已读完；其余 = 正在读
    var autoStatus: BookStatus {
        if lastReadAt == nil { return .unread }
        return progress >= 0.995 ? .finished : .reading
    }

    /// 手动设置的状态（没设置为 nil）。存的值认不出来时当作没设置
    var manualStatus: BookStatus? {
        get { statusRaw.flatMap(BookStatus.init(rawValue:)).flatMap { $0 == .unread ? nil : $0 } }
        set { statusRaw = (newValue == nil || newValue == .unread) ? nil : newValue?.rawValue }
    }

    /// 书架上显示、筛选用的状态：手动设置优先，否则按进度推算
    var effectiveStatus: BookStatus { manualStatus ?? autoStatus }

    /// 评分限定在 0…5（手改备份、旧数据都按这个读）
    var stars: Int { min(max(rating, 0), 5) }
}

/// 阅读状态（v0.62.0）。unread 只由推算得出（没打开过），不能手动设置
enum BookStatus: String, CaseIterable, Identifiable {
    case unread, want, reading, finished, abandoned

    var id: String { rawValue }

    var name: String {
        switch self {
        case .unread: return "未读"
        case .want: return "想读"
        case .reading: return "正在读"
        case .finished: return "已读完"
        case .abandoned: return "弃置"
        }
    }

    var icon: String {
        switch self {
        case .unread: return "book.closed"
        case .want: return "bookmark"
        case .reading: return "book"
        case .finished: return "checkmark.circle"
        case .abandoned: return "archivebox"
        }
    }

    /// 长按菜单、批量栏里可以手动设置的四种
    static let manualCases: [BookStatus] = [.want, .reading, .finished, .abandoned]
}

/// 章节在全文中的位置（UTF-16 偏移）
struct Chapter: Codable, Hashable {
    var title: String
    var start: Int
    var length: Int
    /// EPUB 章节文件，相对书籍解压目录
    var href: String? = nil
}
