import SwiftUI
import UIKit

// 书架的「书脊」视图和「…」卡片（v0.68.0）

/// 书架的显示方式
enum ShelfViewMode: String, CaseIterable, Identifiable {
    case list, grid, spine
    var id: String { rawValue }

    var title: String {
        switch self {
        case .list: return "列表"
        case .grid: return "网格"
        case .spine: return "书脊"
        }
    }

    var icon: String {
        switch self {
        case .list: return "list.bullet"
        case .grid: return "square.grid.2x2"
        case .spine: return "books.vertical"
        }
    }
}

// MARK: - 「…」卡片

enum ShelfMoreAction {
    case select, random, privateShelf, trash, groupsAndTags
    case sort(ShelfSort)
}

/// 「…」卡片：上面切换视图，中间一排常用操作，下面两行（排序、分组与标签）；排序是卡片里的二级页
struct ShelfMoreCard: View {
    @Binding var viewMode: ShelfViewMode
    @Binding var sortPage: Bool
    let sort: ShelfSort
    let ascending: Bool
    let privacyEnabled: Bool
    let privacyUnlocked: Bool
    let action: (ShelfMoreAction) -> Void

    private let width: CGFloat = 288

    var body: some View {
        Group {
            if sortPage {
                sortList
                    .transition(.asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .trailing)).combined(with: .opacity))
            } else {
                main
                    .transition(.asymmetric(insertion: .move(edge: .leading), removal: .move(edge: .leading)).combined(with: .opacity))
            }
        }
        .frame(width: width)
        .clipped()
    }

    private var main: some View {
        VStack(spacing: 14) {
            GlassSegmented(options: ShelfViewMode.allCases.map { (value: $0, title: $0.title) },
                           selection: $viewMode,
                           icons: ShelfViewMode.allCases.map(\.icon))
            HStack(spacing: 8) {
                tile("选择", icon: "checkmark.circle") { action(.select) }
                tile("随便翻", icon: "dice") { action(.random) }
                if privacyEnabled {
                    tile(privacyUnlocked ? "隐藏私密" : "私密书架", icon: privacyUnlocked ? "lock" : "lock.open") {
                        action(.privateShelf)
                    }
                }
                tile("回收站", icon: "trash") { action(.trash) }
            }
            VStack(spacing: 0) {
                row("排序", value: sort.name, valueIcon: ascending ? "arrow.up" : "arrow.down") {
                    withAnimation(.easeInOut(duration: 0.22)) { sortPage = true }
                }
                row("分组与标签", value: nil, valueIcon: nil) { action(.groupsAndTags) }
            }
        }
        .padding(14)
    }

    private var sortList: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.22)) { sortPage = false }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").font(.system(size: 14, weight: .semibold))
                    Text("排序").font(.system(size: 16, weight: .semibold))
                    Spacer()
                    Text("再点一次换方向").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 18)
                .frame(height: 46)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            ForEach(ShelfSort.allCases) { item in
                let current = item == sort
                Button { action(.sort(item)) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 14, weight: .semibold))
                            .opacity(current ? 1 : 0)
                            .frame(width: 16)
                        Text(item.name).font(.system(size: 16))
                        Spacer(minLength: 8)
                        if current {
                            Image(systemName: ascending ? "arrow.up" : "arrow.down")
                                .font(.system(size: 14, weight: .medium))
                        }
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 18)
                    .frame(height: 42)
                    .contentShape(Rectangle())
                }
                .buttonStyle(ShelfCardRowStyle())
            }
        }
        .padding(.vertical, 6)
    }

    private func tile(_ title: String, icon: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 18, weight: .regular))
                Text(title).font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 62)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(ShelfTileStyle())
    }

    private func row(_ title: String, value: String?, valueIcon: String?, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 16)).foregroundStyle(.primary)
                Spacer(minLength: 8)
                if let value {
                    Text(value).font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
                }
                if let valueIcon {
                    Image(systemName: valueIcon).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 6)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(ShelfCardRowStyle())
    }
}

private struct ShelfCardRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.primary.opacity(0.08) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct ShelfTileStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - 书脊的尺寸与分层

enum ShelfSpineLayout {
    static let gap: CGFloat = 3
    static let maxHeight: CGFloat = 170
    static let seriesWidth: CGFloat = 50
    /// 书脊排在隔板上，两头各留一点
    static let inset: CGFloat = 8

    /// 宽度看篇幅：没算出字数的书按文件大小估（大约 3 字节一个字），22 到 44 之间
    static func width(_ book: Book) -> CGFloat {
        let words = book.wordCount > 0 ? Double(book.wordCount) : Double(max(book.fileSize, 0)) / 3
        let extra = log2(max(words, 0) / 50_000 + 1) * 7
        return 22 + CGFloat(min(max(extra, 0), 22)).rounded()
    }

    /// 高度按书名稳定地差一点，排在一起不死板
    static func height(_ title: String) -> CGFloat {
        let steps: [CGFloat] = [0, 10, 18, 6, 14]
        return maxHeight - steps[BookCoverView.seed(title) % steps.count]
    }

    static func width(_ entry: ShelfEntry) -> CGFloat {
        switch entry {
        case .book(let book): return width(book)
        case .series: return seriesWidth
        }
    }

    /// 按可用宽度一层层排
    static func rows(_ entries: [ShelfEntry], width available: CGFloat) -> [[ShelfEntry]] {
        let limit = max(available - inset * 2, 60)
        var rows: [[ShelfEntry]] = []
        var current: [ShelfEntry] = []
        var used: CGFloat = 0
        for entry in entries {
            let w = width(entry)
            let next = current.isEmpty ? w : used + gap + w
            if next > limit, !current.isEmpty {
                rows.append(current)
                current = [entry]
                used = w
            } else {
                current.append(entry)
                used = next
            }
        }
        if !current.isEmpty { rows.append(current) }
        return rows
    }
}

// MARK: - 封面取色（后台算，算好后书脊换色）

@MainActor
final class ShelfSpineColors: ObservableObject {
    static let shared = ShelfSpineColors()
    @Published private(set) var colors: [String: String] = [:]
    private var pending: Set<String> = []
    private var failed: Set<String> = []

    /// 封面的平均色（十六进制）；还没算好时返回 nil 并在后台开始算
    func color(for coverPath: String?) -> String? {
        guard let coverPath, !coverPath.isEmpty else { return nil }
        if let hex = colors[coverPath] { return hex }
        request(coverPath)
        return nil
    }

    private func request(_ coverPath: String) {
        guard !pending.contains(coverPath), !failed.contains(coverPath),
              let url = BookStorage.coverURL(relativePath: coverPath) else { return }
        pending.insert(coverPath)
        let file = url.path
        Task.detached(priority: .utility) {
            let hex = UIImage(contentsOfFile: file).flatMap { AppThemeColor.extract(from: $0)?.average }
            await MainActor.run {
                let store = ShelfSpineColors.shared
                store.pending.remove(coverPath)
                if let hex {
                    store.colors[coverPath] = hex
                } else {
                    store.failed.insert(coverPath)
                }
            }
        }
    }
}

/// 书脊配色：底色、明暗、文字色
struct SpinePalette {
    let base: UIColor
    let text: Color
    let dark: Bool

    init(coverHex: String?, title: String) {
        if let coverHex {
            base = AppThemeColor.uiColor(coverHex)
        } else {
            let colors = BookCoverView.palettes[BookCoverView.seed(title) % BookCoverView.palettes.count]
            base = UIColor(colors[0])
        }
        let luminance = Self.luminance(base)
        dark = luminance < 0.42
        text = dark ? Color.white.opacity(0.94) : Color.black.opacity(0.82)
    }

    func shade(_ amount: CGFloat) -> Color {
        Color(uiColor: Self.mix(base, with: amount > 0 ? .white : .black, fraction: abs(amount)))
    }

    static func luminance(_ color: UIColor) -> CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return 0.5 }
        return 0.299 * r + 0.587 * g + 0.114 * b
    }

    static func mix(_ a: UIColor, with b: UIColor, fraction: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        guard a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1), b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2) else { return a }
        let t = min(max(fraction, 0), 1)
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: 1)
    }
}

// MARK: - 一根书脊

/// 书脊上竖着写的字：中文一个字一行，英文、数字整段转 90°
struct SpineTitle: View {
    let text: String
    let fontSize: CGFloat
    let maxLength: CGFloat
    var weight: Font.Weight = .semibold

    private var isCJK: Bool {
        let scalars = text.unicodeScalars.filter { !$0.properties.isWhitespace }
        guard !scalars.isEmpty else { return false }
        let cjk = scalars.filter { $0.value >= 0x2E80 }.count
        return Double(cjk) / Double(scalars.count) >= 0.5
    }

    var body: some View {
        if isCJK {
            let capacity = max(Int(maxLength / (fontSize * 1.08)), 1)
            let chars = Array(text.filter { !$0.isWhitespace })
            let shown: [String] = chars.count > capacity
                ? chars.prefix(max(capacity - 1, 1)).map(String.init) + ["…"]
                : chars.map(String.init)
            VStack(spacing: fontSize * 0.08) {
                ForEach(shown.indices, id: \.self) { index in
                    Text(shown[index])
                        .font(.system(size: fontSize, weight: weight))
                        .frame(height: fontSize)
                        .rotationEffect(shown[index] == "…" ? .degrees(90) : .zero)
                }
            }
        } else {
            Text(text)
                .font(.system(size: fontSize, weight: weight))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: maxLength)
                .fixedSize(horizontal: false, vertical: true)
                .rotationEffect(.degrees(90))
                .frame(width: fontSize * 1.3, height: maxLength)
        }
    }
}

struct BookSpineView: View {
    let book: Book
    /// 被点中（下面弹出详情）时抽出来一点
    var lifted = false
    @ObservedObject private var colors = ShelfSpineColors.shared
    @Environment(\.appTheme) private var appTheme

    var body: some View {
        let width = ShelfSpineLayout.width(book)
        let height = ShelfSpineLayout.height(book.title)
        let palette = SpinePalette(coverHex: colors.color(for: book.coverPath), title: book.title)
        let status = book.effectiveStatus
        let fontSize = min(max(width * 0.46, 11), 15)
        let showAuthor = !book.author.isEmpty && width >= 28
        let titleRoom = height - 46 - (showAuthor ? 34 : 0)
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        ZStack(alignment: .top) {
            // 圆脊的明暗：两边暗、中间偏左一道高光
            LinearGradient(stops: [
                .init(color: palette.shade(-0.28), location: 0),
                .init(color: palette.shade(0.06), location: 0.32),
                .init(color: palette.shade(0), location: 0.6),
                .init(color: palette.shade(-0.30), location: 1)
            ], startPoint: .leading, endPoint: .trailing)
            // 上下两道烫金线
            VStack(spacing: 0) {
                bands(palette)
                Spacer(minLength: 0)
                bands(palette)
            }
            .padding(.vertical, 12)
            VStack(spacing: 6) {
                if let color = statusColor(status) {
                    Capsule().fill(color).frame(width: max(width - 12, 8), height: 4)
                } else {
                    Color.clear.frame(height: 4)
                }
                SpineTitle(text: book.title, fontSize: fontSize, maxLength: max(titleRoom, fontSize))
                    .foregroundStyle(palette.text)
                Spacer(minLength: 0)
                if showAuthor {
                    SpineTitle(text: String(book.author.prefix(3)), fontSize: 9, maxLength: 30, weight: .regular)
                        .foregroundStyle(palette.text.opacity(0.75))
                }
                if book.stars >= 4 {
                    Image(systemName: "star.fill")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(Color(red: 0.95, green: 0.75, blue: 0.3))
                }
            }
            .padding(.top, 20)
            .padding(.bottom, 20)
            // 右边缘一条细线：已读进度（从下往上长）
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Rectangle()
                        .fill(palette.text.opacity(0.55))
                        .frame(width: 2, height: max(height * progress, 0))
                }
            }
        }
        .frame(width: width, height: height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(lifted ? 0.28 : 0.14), radius: lifted ? 6 : 1.5, x: 1, y: lifted ? 4 : 1)
        .offset(y: lifted ? -14 : (status == .reading ? -4 : 0))
        .animation(.spring(response: 0.36, dampingFraction: 0.78), value: lifted)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(book.title + (book.author.isEmpty ? "" : "，" + book.author) + "，" + book.progressLabel)
        .accessibilityAddTraits(.isButton)
    }

    private var progress: CGFloat {
        if book.effectiveStatus == .finished { return 1 }
        if book.lastReadAt == nil { return 0 }
        return CGFloat(min(max(book.progress, 0), 1))
    }

    private func bands(_ palette: SpinePalette) -> some View {
        VStack(spacing: 2) {
            Rectangle().frame(height: 1)
            Rectangle().frame(height: 0.5)
        }
        .foregroundStyle(palette.dark ? Color(red: 0.92, green: 0.80, blue: 0.52).opacity(0.55) : Color.black.opacity(0.22))
        .padding(.horizontal, 3)
    }

    private func statusColor(_ status: BookStatus) -> Color? {
        switch status {
        case .reading: return appTheme.isStandard ? Color(red: 0.24, green: 0.56, blue: 0.95) : .accentColor
        case .finished: return Color(red: 0.36, green: 0.68, blue: 0.40)
        case .want: return Color(red: 0.95, green: 0.65, blue: 0.25)
        case .abandoned: return Color.gray
        case .unread: return nil
        }
    }
}

/// 系列：一个书匣，书匣上写系列名和卷数
struct SeriesSpineView: View {
    let item: ShelfSeriesItem
    @ObservedObject private var colors = ShelfSpineColors.shared

    var body: some View {
        let width = ShelfSpineLayout.seriesWidth
        let height = ShelfSpineLayout.maxHeight
        let cover = item.coverBook
        let palette = SpinePalette(coverHex: colors.color(for: cover.coverPath), title: item.series.name)
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        ZStack(alignment: .top) {
            LinearGradient(colors: [palette.shade(-0.22), palette.shade(0.04), palette.shade(-0.26)],
                           startPoint: .leading, endPoint: .trailing)
            // 书匣里几本书的分隔
            HStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { index in
                    if index > 0 { Rectangle().fill(Color.black.opacity(0.16)).frame(width: 0.8) }
                    Color.clear
                }
            }
            VStack(spacing: 6) {
                Text("\(item.volumes.count)本")
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(palette.text.opacity(0.16), in: Capsule())
                SpineTitle(text: item.series.name, fontSize: 13, maxLength: height - 70)
                Spacer(minLength: 0)
                Image(systemName: "square.stack.fill").font(.system(size: 9))
            }
            .foregroundStyle(palette.text)
            .padding(.vertical, 12)
        }
        .frame(width: width, height: height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.black.opacity(0.14), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.14), radius: 1.5, x: 1, y: 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("系列 " + item.series.name + "，\(item.volumes.count) 本")
        .accessibilityAddTraits(.isButton)
    }
}

/// 隔板
struct ShelfPlank: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        Color.clear
            .frame(height: 12)
            .glassPanel(in: shape)
            .overlay(alignment: .top) {
                Rectangle().fill(Color.white.opacity(0.35)).frame(height: 0.7).padding(.horizontal, 4)
            }
            .shadow(color: .black.opacity(0.12), radius: 6, y: 4)
    }
}

/// 点一根书脊后在这一层下面弹出的详情卡：封面、书名、作者、进度、继续阅读
struct ShelfSpineDetail: View {
    let book: Book
    let open: () -> Void
    let close: () -> Void
    @Environment(\.appTheme) private var appTheme

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
                .aspectRatio(0.72, contentMode: .fit)
                .frame(width: 70)
                .bookTransitionSource(book.id)
                .onTapGesture(perform: open)
            VStack(alignment: .leading, spacing: 5) {
                Text(book.title)
                    .font(.themed(.headline))
                    .lineLimit(2)
                Text(book.author.isEmpty ? BookFormatName.short(book.format) : book.author)
                    .font(.themed(.footnote))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(book.progressLabel)
                        .font(.themed(.caption))
                        .foregroundStyle(.secondary)
                    StarRow(rating: book.stars, size: 8)
                }
                Spacer(minLength: 4)
                Button(action: open) {
                    Text(book.lastReadAt == nil ? "开始阅读" : "继续阅读")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(ThemeTint.onFill(appTheme))
                        .padding(.horizontal, 16)
                        .frame(height: 32)
                        .background(Capsule().fill(ThemeTint.fill(appTheme)))
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("收起")
        }
        .padding(12)
        .frame(height: 124)
        .glassPanel(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
