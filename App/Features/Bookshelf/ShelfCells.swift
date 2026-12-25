import SwiftUI
import UIKit

// 书架上的格子、卡片与封面（v0.62.0 从 BookshelfView.swift 拆出来）

enum BookFormatName {
    /// 短格式名（网格没有作者时、列表的格式标记用）
    static func short(_ format: String) -> String {
        switch format {
        case "epub": return "EPUB"
        case "pdf": return "PDF"
        case "md": return "MD"
        case "cbz": return "漫画"
        case "mobi": return "MOBI"
        default: return "TXT"
        }
    }
}

/// 网格里的一本书：封面，下面紧贴书名（一行）、作者（没有作者时显示格式）、进度
struct BookGridCell: View {
    let book: Book

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
                .aspectRatio(0.72, contentMode: .fit)
                .bookTransitionSource(book.id)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 4)
            Text(book.title)
                .font(.themed(.subheadline))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(book.author.isEmpty ? BookFormatName.short(book.format) : book.author)
                .font(.themed(.caption2))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(book.progressLabel)
                .font(.themed(.caption2))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// 网格里的一个系列：叠起来的封面 + 本数角标，下面系列名、本数、总进度
struct SeriesGridCell: View {
    let item: ShelfSeriesItem

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            StackedCover(book: item.coverBook, count: item.volumes.count)
                .aspectRatio(0.72, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 4)
            Text(item.series.name)
                .font(.themed(.subheadline))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("系列 · \(item.volumes.count) 本")
                .font(.themed(.caption2))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(SeriesProgressLabel.text(item))
                .font(.themed(.caption2))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

enum SeriesProgressLabel {
    static func text(_ item: ShelfSeriesItem) -> String {
        if item.volumes.allSatisfy({ $0.effectiveStatus == .finished }) { return "已读完" }
        if item.volumes.allSatisfy({ $0.lastReadAt == nil && $0.effectiveStatus != .finished }) { return "未读" }
        return String(format: "已读 %.0f%%", item.progress * 100)
    }
}

/// 叠层封面：后面两层错开的书影，前面是封面（登记成这一卷的翻书来源），右下角「N 本」
struct StackedCover: View {
    let book: Book
    let count: Int
    @Environment(\.appTheme) private var appTheme

    private var radius: CGFloat { appTheme.isStandard ? 6 : CGFloat(appTheme.customization.coverCornerRadius) }

    var body: some View {
        GeometryReader { proxy in
            let step = max(min(proxy.size.width * 0.06, 8), 3)
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.primary.opacity(0.10))
                    .padding(EdgeInsets(top: 0, leading: step * 2, bottom: step * 2, trailing: 0))
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.primary.opacity(0.18))
                    .padding(EdgeInsets(top: step, leading: step, bottom: step, trailing: step))
                BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
                    .bookTransitionSource(book.id)
                    .padding(EdgeInsets(top: step * 2, leading: 0, bottom: 0, trailing: step * 2))
                    .overlay(alignment: .bottomTrailing) {
                        Text("\(count) 本")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.black.opacity(0.55)))
                            .padding(EdgeInsets(top: 0, leading: 0, bottom: 5, trailing: step * 2 + 5))
                    }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}

/// 列表卡片：封面、书名与格式标签、作者与未读章数、读到哪里、最新章节
struct BookListCard: View {
    let book: Book

    private var unreadCount: Int {
        let read = book.lastReadAt == nil ? 0 : book.chapterIndex + 1
        return max(book.chapterCount - read, 0)
    }

    private var statusBadge: String? {
        switch book.effectiveStatus {
        case .want: return "想读"
        case .abandoned: return "弃置"
        case .finished: return "已读完"
        default: return nil
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
                .frame(width: 66, height: 92)
                .bookTransitionSource(book.id)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(book.title)
                        .font(.themed(.headline))
                        .lineLimit(1)
                    FormatTag(format: book.format)
                    if let statusBadge {
                        Text(statusBadge)
                            .font(.themed(.caption2))
                            .foregroundStyle(.secondary)
                    }
                }
                Text("\(book.author.isEmpty ? "作者未知" : book.author) · \(unreadCount) 章未读")
                    .font(.themed(.subheadline))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(book.lastReadAt == nil || book.currentChapterTitle.isEmpty ? "尚未开始阅读" : "读至 \(book.currentChapterTitle)")
                    .font(.themed(.subheadline))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let last = ShelfInfoCache.lastChapterTitle(for: book) {
                    Text(last)
                        .font(.themed(.subheadline))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .glassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// 列表里的系列卡片
struct SeriesListCard: View {
    let item: ShelfSeriesItem

    var body: some View {
        let current = item.current
        HStack(alignment: .top, spacing: 14) {
            StackedCover(book: item.coverBook, count: item.volumes.count)
                .frame(width: 74, height: 100)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(item.series.name)
                        .font(.themed(.headline))
                        .lineLimit(1)
                    Text("系列")
                        .font(.themed(.caption2).weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .foregroundStyle(.secondary)
                        .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                Text("\(item.volumes.count) 本 · \(SeriesProgressLabel.text(item))")
                    .font(.themed(.subheadline))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(current.lastReadAt == nil ? "从《\(current.title)》开始" : "在读《\(current.title)》")
                    .font(.themed(.subheadline))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !current.author.isEmpty {
                    Text(current.author)
                        .font(.themed(.subheadline))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .glassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// 书架顶部的「继续阅读」卡片：小封面 + 书名 / 章节 / 细进度条 / 预计剩余 + 圆形继续按钮
struct ContinueReadingCard: View {
    let book: Book
    /// 「还需约 3.5 小时」（没有字数时为 nil，显示读到第几章）
    var remaining: String? = nil
    let action: () -> Void
    @Environment(\.appTheme) private var appTheme

    private var progress: Double { min(max(book.progress, 0), 1) }
    private var tint: Color { ThemeTint.fill(appTheme) }

    private var footnote: String {
        if let remaining { return remaining }
        let total = max(book.chapterCount, 1)
        return book.format == "pdf" ? "第 \(book.chapterIndex + 1) / \(total) 页" : "第 \(book.chapterIndex + 1) / \(total) 章"
    }

    var body: some View {
        HStack(spacing: 12) {
            BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
                .frame(width: 44, height: 62)
                // 点继续阅读卡片时从这张小封面翻开
                .bookTransitionSource(book.id, slot: "continue")
            VStack(alignment: .leading, spacing: 3) {
                Text(book.title).font(.themed(.subheadline).weight(.semibold)).lineLimit(1)
                Text(book.currentChapterTitle.isEmpty ? "第 \(book.chapterIndex + 1) 章" : book.currentChapterTitle)
                    .font(.themed(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.1))
                            Capsule().fill(tint).frame(width: max(proxy.size.width * progress, progress > 0 ? 3 : 0))
                        }
                    }
                    .frame(height: 3)
                    Text(String(format: "%.0f%%", progress * 100))
                        .font(.themed(.caption2).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 2)
                Text(footnote)
                    .font(.themed(.caption2))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: action) {
                Image(systemName: "play.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(appTheme.isStandard ? Color(uiColor: .systemBackground) : .white)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(tint))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("继续阅读")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture(perform: action)
        .glassPanel(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
    }
}

struct FormatTag: View {
    let format: String
    @Environment(\.appTheme) private var appTheme

    private var label: (String, Color) {
        switch format {
        case "epub": return ("EPUB", .blue)
        case "pdf": return ("PDF", .red)
        case "md": return ("MD", .purple)
        case "cbz": return ("漫画", .orange)
        case "mobi": return ("MOBI", .teal)
        default: return ("TXT", .green)
        }
    }

    /// 外观主题 › 书架 › 格式标记文字颜色：彩色 / 文字色 / 自定义
    private var color: Color {
        guard !appTheme.isStandard else { return label.1 }
        switch appTheme.customization.shelfTagColor {
        case .colorful: return label.1
        case .text: return .primary
        case .custom: return AppThemeColor.color(appTheme.customization.shelfTagCustomColor)
        }
    }

    var body: some View {
        if appTheme.isStandard || appTheme.customization.shelfShowTags {
            Text(label.0)
                .font(.themed(.caption2).weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .foregroundStyle(color)
                .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
    }
}

/// 列表里显示的最新章节名（读目录文件一次后缓存）
@MainActor
enum ShelfInfoCache {
    private static var lastChapter: [UUID: String] = [:]

    static func lastChapterTitle(for book: Book) -> String? {
        if let cached = lastChapter[book.id] { return cached.isEmpty ? nil : cached }
        let title = BookStorage.loadChapters(for: book.id).last?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        lastChapter[book.id] = title
        return title.isEmpty ? nil : title
    }

    static func forget(_ id: UUID) {
        lastChapter.removeValue(forKey: id)
    }
}

/// 书籍封面：有图用图，没有时按书名生成渐变封面（v0.62.0：配色从 6 组加到 12 组，按书名哈希挑，相邻的书更容易分清）
struct BookCoverView: View {
    let title: String
    let author: String
    var coverPath: String? = nil

    static let palettes: [[Color]] = [
        [Color(red: 0.36, green: 0.27, blue: 0.55), Color(red: 0.58, green: 0.42, blue: 0.70)],
        [Color(red: 0.13, green: 0.36, blue: 0.42), Color(red: 0.24, green: 0.58, blue: 0.58)],
        [Color(red: 0.55, green: 0.22, blue: 0.20), Color(red: 0.80, green: 0.42, blue: 0.32)],
        [Color(red: 0.18, green: 0.30, blue: 0.52), Color(red: 0.36, green: 0.52, blue: 0.76)],
        [Color(red: 0.30, green: 0.40, blue: 0.22), Color(red: 0.52, green: 0.62, blue: 0.36)],
        [Color(red: 0.42, green: 0.32, blue: 0.22), Color(red: 0.68, green: 0.54, blue: 0.38)],
        [Color(red: 0.50, green: 0.20, blue: 0.38), Color(red: 0.76, green: 0.40, blue: 0.56)],
        [Color(red: 0.16, green: 0.40, blue: 0.32), Color(red: 0.30, green: 0.62, blue: 0.48)],
        [Color(red: 0.58, green: 0.40, blue: 0.12), Color(red: 0.84, green: 0.64, blue: 0.30)],
        [Color(red: 0.26, green: 0.26, blue: 0.34), Color(red: 0.46, green: 0.46, blue: 0.58)],
        [Color(red: 0.12, green: 0.42, blue: 0.56), Color(red: 0.30, green: 0.66, blue: 0.78)],
        [Color(red: 0.46, green: 0.16, blue: 0.16), Color(red: 0.66, green: 0.30, blue: 0.24)],
    ]

    @Environment(\.appTheme) private var appTheme
    @Environment(\.colorScheme) private var colorScheme

    private var coverImage: UIImage? {
        // 外观主题 › 默认封面：没有封面的书（或开启强制使用时所有书）用默认封面
        let custom = appTheme.customization
        let fallback = appTheme.isStandard ? nil : ThemeAssetStore.shared.image(for: custom.defaultCover(dark: colorScheme == .dark))
        if let fallback, custom.forceDefaultCover { return fallback }
        guard let url = BookStorage.coverURL(relativePath: coverPath), let image = ReaderImageCache.image(at: url.path) else {
            return fallback
        }
        return image
    }

    private var cornerRadius: CGFloat {
        appTheme.isStandard ? 6 : CGFloat(appTheme.customization.coverCornerRadius)
    }

    var body: some View {
        Group {
            if let image = coverImage {
                Color.clear
                    .overlay(Image(uiImage: image).resizable().scaledToFill())
                    .clipped()
            } else {
                generated
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 4, x: 0, y: 3)
    }

    /// 按书名算出的稳定编号（同一本书每次一样）
    static func seed(_ title: String) -> Int {
        title.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
    }

    private var generated: some View {
        let colors = Self.palettes[Self.seed(title) % Self.palettes.count]
        return ZStack(alignment: .topLeading) {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            Rectangle()
                .fill(Color.white.opacity(0.18))
                .frame(width: 5)
                .frame(maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 15, weight: .bold, design: .serif))
                    .foregroundStyle(.white)
                    .lineLimit(4)
                    .minimumScaleFactor(0.6)
                Spacer(minLength: 0)
                if !author.isEmpty {
                    Text(author)
                        .font(.themed(.caption2))
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1)
                }
            }
            .padding(EdgeInsets(top: 12, leading: 13, bottom: 10, trailing: 8))
        }
    }
}
