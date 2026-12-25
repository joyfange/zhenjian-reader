import SwiftUI

/// 系列页、书籍详情页底部常驻的继续阅读条（v0.64.0，规格第 2 条：两处同一个样子）。
/// 左边小字：读到哪里、进度；右边主按钮高 50、圆角 25，深色底浅色字（深色模式反过来，免得黑按钮落在黑底上看不见），
/// 主题色只用在图标上。用 safeAreaInset 放在页面底部：在底部安全区（Home 指示条）和听书迷你条之上，
/// 列表内容自动让出底部，最后几项不会被挡住；滚动时一直在底部
struct ContinueReadingBar: View {
    let title: String
    let detail: String?
    let buttonTitle: String
    let action: () -> Void

    static let buttonHeight: CGFloat = 50

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.themed(.subheadline).weight(.semibold))
                    .lineLimit(1)
                if let detail {
                    Text(detail)
                        .font(.themed(.caption).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button(action: action) {
                HStack(spacing: 8) {
                    Image(systemName: "book.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.tint)
                    Text(buttonTitle)
                        .font(.themed(.headline))
                        .lineLimit(1)
                }
                .foregroundStyle(Color(uiColor: .systemBackground))
                .padding(.horizontal, 22)
                .frame(height: Self.buttonHeight)
                .background(Capsule().fill(Color.primary.opacity(0.92)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
        }
        .padding(.leading, 20)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .glassPanel(in: Capsule())
        .frame(maxWidth: 560)
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
    }
}

/// 继续阅读条左边的文字
@MainActor
enum ContinueReadingText {
    /// 「读到 第十二章 风起」；没打开过时「尚未开始阅读」
    static func position(of book: Book) -> String {
        guard book.lastReadAt != nil else { return "尚未开始阅读" }
        let chapter = book.currentChapterTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !chapter.isEmpty { return "读到 " + chapter }
        return book.format == "pdf" ? "读到第 \(book.chapterIndex + 1) 页" : "读到第 \(book.chapterIndex + 1) 章"
    }

    static func percent(_ value: Double) -> String {
        "\(Int((min(max(value, 0), 1) * 100).rounded()))%"
    }
}
