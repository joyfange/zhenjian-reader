import SwiftUI

/// 随便翻一本（v0.63.0，书架「…」菜单）：从未读、想读的书里随机抽一本。
/// 卡片显示封面、书名、作者、字数；「就这本」开书，「再抽一本」换一本（不会连着抽到同一本）。
/// 抽书不改阅读状态，开书后按平常的规则变成正在读
struct RandomBookSheet: View {
    let candidates: [Book]
    let onOpen: (Book) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var currentID: UUID?
    /// 这一轮抽过的（都抽过一遍后重新开始），尽量不重复
    @State private var drawn: Set<UUID> = []

    private var current: Book? {
        guard let currentID else { return nil }
        return candidates.first { $0.id == currentID }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                if let book = current {
                    BookPickCard(book: book)
                        .id(book.id)
                        .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                removal: .move(edge: .leading).combined(with: .opacity)))
                }
                Spacer(minLength: 0)
                buttons
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 16)
            .navigationTitle("随便翻一本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .onAppear {
            if currentID == nil { draw() }
        }
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            Button {
                withAnimation(.easeInOut(duration: 0.25)) { draw() }
                UISelectionFeedbackGenerator().selectionChanged()
            } label: {
                Label("再抽一本", systemImage: "dice")
                    .font(.themed(.headline))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .glassButtonStyle()
            .disabled(candidates.count < 2)
            Button {
                if let book = current { onOpen(book) }
            } label: {
                Label("就这本", systemImage: "book.fill")
                    .font(.themed(.headline))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .glassProminentButtonStyle()
            .disabled(current == nil)
        }
    }

    private func draw() {
        var pool = candidates.filter { !drawn.contains($0.id) && $0.id != currentID }
        if pool.isEmpty {
            // 都抽过了：重新开始一轮（只排除眼前这一本）
            drawn = currentID.map { [$0] } ?? []
            pool = candidates.filter { $0.id != currentID }
        }
        guard let next = pool.randomElement() ?? candidates.first else { return }
        drawn.insert(next.id)
        currentID = next.id
    }
}

/// 抽到的那本书：封面、书名、作者、字数、状态
private struct BookPickCard: View {
    let book: Book

    var body: some View {
        VStack(spacing: 10) {
            BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
                .frame(width: 112, height: 156)
                .shadow(color: .black.opacity(0.2), radius: 10, y: 6)
            Text(book.title)
                .font(.themed(.title3).weight(.bold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
            Text(book.author.isEmpty ? "作者未知" : book.author)
                .font(.themed(.subheadline))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(details)
                .font(.themed(.caption))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private var details: String {
        let words = BookWordCounter.label(book.wordCount) ?? (book.wordCount == 0 ? "字数统计中" : "无字数")
        return [book.effectiveStatus.name, words, BookFormatName.short(book.format)].joined(separator: " · ")
    }
}
