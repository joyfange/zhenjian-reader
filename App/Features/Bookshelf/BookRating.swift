import SwiftUI

/// 评分与短评卡（v0.63.0）。
/// · 在书架长按菜单 / 详情页里把一本书标为已读完时弹出（这本书还没评过分才弹；批量改状态不弹）；可以跳过。
/// · 详情页「评分与短评」卡片点「写短评」也用它编辑。
struct BookRatingSheet: View {
    let book: Book
    /// true：刚标为已读完时弹出（按钮是「跳过」）；false：详情页里编辑（按钮是「取消」）
    var afterFinishing = false
    @Environment(\.dismiss) private var dismiss
    @State private var rating = 0
    @State private var review = ""
    @State private var loaded = false
    @FocusState private var reviewFocused: Bool

    static let reviewLimit = 300

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    bookRow
                    StarPicker(rating: $rating, size: 30)
                        .frame(maxWidth: .infinity)
                    reviewField
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(afterFinishing ? "读完了，给它打个分？" : "评分与短评")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(afterFinishing ? "跳过" : "取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") { save() }
                        .fontWeight(.semibold)
                }
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            rating = book.stars
            review = book.review
        }
    }

    private var bookRow: some View {
        HStack(spacing: 12) {
            BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
                .frame(width: 44, height: 62)
            VStack(alignment: .leading, spacing: 3) {
                Text(book.title).font(.themed(.headline)).lineLimit(2)
                if !book.author.isEmpty {
                    Text(book.author).font(.themed(.subheadline)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var reviewField: some View {
        VStack(alignment: .trailing, spacing: 4) {
            TextField("写一句短评（可不写）", text: $review, axis: .vertical)
                .lineLimit(3...8)
                .focused($reviewFocused)
                .padding(12)
                .glassPanel(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .onChange(of: review) { _, value in
                    if value.count > Self.reviewLimit { review = String(value.prefix(Self.reviewLimit)) }
                }
            Text("\(review.count)/\(Self.reviewLimit)")
                .font(.themed(.caption2).monospacedDigit())
                .foregroundStyle(.tertiary)
        }
    }

    private func save() {
        book.rating = min(max(rating, 0), 5)
        book.review = review.trimmingCharacters(in: .whitespacesAndNewlines)
        dismiss()
    }
}

/// 五颗星：点第 N 颗 = N 星；再点当前那颗 = 清除评分
struct StarPicker: View {
    @Binding var rating: Int
    var size: CGFloat = 26
    /// 紧凑：星星挨得近一些（每颗点按区宽 size + 14、高 44），详情页用（v0.64.0）
    var compact = false

    var body: some View {
        HStack(spacing: compact ? 0 : size * 0.3) {
            ForEach(1...5, id: \.self) { value in
                Button {
                    rating = rating == value ? 0 : value
                    UISelectionFeedbackGenerator().selectionChanged()
                } label: {
                    Image(systemName: value <= rating ? "star.fill" : "star")
                        .font(.system(size: size, weight: .medium))
                        .foregroundStyle(value <= rating ? Color.orange : Color.secondary.opacity(0.6))
                        .frame(width: compact ? size + 14 : max(size + 8, 44), height: max(size + 8, 44))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(value) 星")
                .accessibilityAddTraits(value == rating ? .isSelected : [])
            }
        }
    }
}

/// 详情页的评分与短评（v0.64.0：不再是一张卡片——小星星左对齐，旁边一个小字的「写短评」链接，有短评时显示在下面）
struct BookRatingCard: View {
    let book: Book
    @State private var editing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text("评分").font(.themed(.subheadline)).foregroundStyle(.secondary)
                StarPicker(rating: Binding(get: { book.stars }, set: { book.rating = $0 }), size: 17, compact: true)
                Spacer(minLength: 8)
                Button { editing = true } label: {
                    Text(book.review.isEmpty ? "写短评" : "编辑短评")
                        .font(.themed(.footnote))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
            }
            if !book.review.isEmpty {
                Text(book.review)
                    .font(.themed(.subheadline))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $editing) {
            BookRatingSheet(book: book)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .glassSheetBackground()
        }
    }
}
