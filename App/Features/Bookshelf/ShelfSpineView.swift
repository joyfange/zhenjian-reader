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

/// 书脊装帧（v0.68.2）
enum ShelfSpineStyle: String, CaseIterable, Identifiable {
    case cloth, leather, paper, label
    var id: String { rawValue }
    static let key = "shelf.spineStyle"

    var title: String {
        switch self {
        case .cloth: return "布面精装"
        case .leather: return "皮面精装"
        case .paper: return "平装"
        case .label: return "贴签"
        }
    }
}

/// 「…」卡片的页
enum ShelfMorePage {
    case main, sort, spineStyle
}

// MARK: - 「…」卡片

enum ShelfMoreAction {
    case select, random, privateShelf, trash, groupsAndTags
    case sort(ShelfSort)
}

/// 「…」卡片：上面切换视图，中间一排常用操作，下面两行（排序、分组与标签）；排序是卡片里的二级页
struct ShelfMoreCard: View {
    @Binding var viewMode: ShelfViewMode
    @Binding var page: ShelfMorePage
    let sort: ShelfSort
    let ascending: Bool
    let privacyEnabled: Bool
    let privacyUnlocked: Bool
    let action: (ShelfMoreAction) -> Void

    @AppStorage(ShelfSpineStyle.key) private var spineStyleRaw = ShelfSpineStyle.cloth.rawValue
    @AppStorage(ShelfSpineLayout.beltKey) private var showsBelt = true
    private var spineStyle: ShelfSpineStyle { ShelfSpineStyle(rawValue: spineStyleRaw) ?? .cloth }

    private let width: CGFloat = 264

    var body: some View {
        Group {
            if page == .sort {
                sortList
                    .transition(.asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .trailing)).combined(with: .opacity))
            } else if page == .spineStyle {
                styleList
                    .transition(.asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .trailing)).combined(with: .opacity))
            } else {
                main
                    .transition(.asymmetric(insertion: .move(edge: .leading), removal: .move(edge: .leading)).combined(with: .opacity))
            }
        }
        .frame(width: width)
        .clipped()
    }

    /// v0.68.1：和其他弹出菜单同一种行样式，按用途分三段（显示 / 整理 / 操作），段之间一道浅色分隔
    private var main: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("显示").font(.system(size: 16))
                Spacer(minLength: 8)
                ShelfModePicker(selection: $viewMode)
            }
            .padding(.horizontal, 18)
            .frame(height: 50)
            if viewMode == .spine {
                row("书脊样式", value: spineStyle.title, chevron: true) {
                    withAnimation(.easeInOut(duration: 0.22)) { page = .spineStyle }
                }
                .transition(.opacity)
            }
            separator
            row("排序", value: sort.name, valueIcon: ascending ? "arrow.up" : "arrow.down", chevron: true) {
                withAnimation(.easeInOut(duration: 0.22)) { page = .sort }
            }
            row("分组与标签", icon: "folder", chevron: false) { action(.groupsAndTags) }
            separator
            row("选择", icon: "checkmark.circle") { action(.select) }
            row("随便翻一本", icon: "dice") { action(.random) }
            if privacyEnabled {
                row(privacyUnlocked ? "隐藏私密书" : "私密书架", icon: privacyUnlocked ? "lock" : "lock.open") {
                    action(.privateShelf)
                }
            }
            row("回收站", icon: "trash") { action(.trash) }
        }
        .padding(.vertical, 6)
    }

    private var separator: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.06))
            .frame(height: 6)
            .padding(.vertical, 4)
    }

    private var sortList: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.22)) { page = .main }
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

    private var styleList: some View {
        VStack(spacing: 0) {
            backHeader("书脊样式")
            ForEach(ShelfSpineStyle.allCases) { style in
                checkRow(style.title, checked: style == spineStyle) {
                    withAnimation(.easeInOut(duration: 0.2)) { spineStyleRaw = style.rawValue }
                }
            }
            separator
            checkRow("分组腰封", checked: showsBelt) {
                withAnimation(.easeInOut(duration: 0.2)) { showsBelt.toggle() }
            }
        }
        .padding(.vertical, 6)
    }

    private func backHeader(_ title: String) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.22)) { page = .main }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left").font(.system(size: 14, weight: .semibold))
                Text(title).font(.system(size: 16, weight: .semibold))
                Spacer()
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 18)
            .frame(height: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func checkRow(_ title: String, checked: Bool, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark")
                    .font(.system(size: 14, weight: .semibold))
                    .opacity(checked ? 1 : 0)
                    .frame(width: 16)
                Text(title).font(.system(size: 16))
                Spacer(minLength: 8)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 18)
            .frame(height: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(ShelfCardRowStyle())
    }

    private func row(_ title: String, icon: String? = nil, value: String? = nil, valueIcon: String? = nil,
                     chevron: Bool = false, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 16)).foregroundStyle(.primary).lineLimit(1)
                Spacer(minLength: 8)
                if let value {
                    Text(value).font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
                }
                if let valueIcon {
                    Image(systemName: valueIcon).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                }
                if chevron {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
                } else if let icon {
                    Image(systemName: icon).font(.system(size: 15)).foregroundStyle(.primary).frame(width: 22)
                }
            }
            .padding(.horizontal, 18)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(ShelfCardRowStyle())
    }
}

/// 「显示」行右边的三颗图标：列表 / 网格 / 书脊，选中的一颗是实心强调色
private struct ShelfModePicker: View {
    @Binding var selection: ShelfViewMode
    @Environment(\.appTheme) private var appTheme
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ShelfViewMode.allCases) { mode in
                let selected = mode == selection
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { selection = mode }
                } label: {
                    Image(systemName: mode.icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(selected ? ThemeTint.onFill(appTheme) : Color.secondary)
                        .frame(width: 38, height: 30)
                        .background {
                            if selected {
                                Capsule().fill(ThemeTint.fill(appTheme))
                                    .matchedGeometryEffect(id: "mode", in: namespace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mode.title)
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.06), in: Capsule())
    }
}

private struct ShelfCardRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.primary.opacity(0.08) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - 书脊的尺寸与分层

enum ShelfSpineLayout {
    static let gap: CGFloat = 2
    static let maxHeight: CGFloat = 156
    static let seriesWidth: CGFloat = 32
    /// 书脊排在隔板上，两头各留一点
    static let inset: CGFloat = 8
    /// 分组腰封开关
    static let beltKey = "shelf.spineBelt"

    /// 宽度看篇幅（v0.68.1 变薄）：没算出字数的书按文件大小估（大约 3 字节一个字），16 到 28 之间
    static func width(_ book: Book) -> CGFloat {
        let words = book.wordCount > 0 ? Double(book.wordCount) : Double(max(book.fileSize, 0)) / 3
        let extra = log2(max(words, 0) / 100_000 + 1) * 4
        return 16 + CGFloat(min(max(extra, 0), 12)).rounded()
    }

    /// 高度按书名稳定地差一点，排在一起不死板
    static func height(_ title: String) -> CGFloat {
        let steps: [CGFloat] = [0, 8, 14, 4, 11]
        return maxHeight - steps[BookCoverView.seed(title) % steps.count]
    }

    /// 转过来露出封面时的宽度
    static func coverWidth(_ book: Book) -> CGFloat {
        (height(book.title) * 0.7).rounded()
    }

    static func width(_ entry: ShelfEntry, focus: UUID? = nil) -> CGFloat {
        switch entry {
        case .book(let book): return width(book)
        case .series: return seriesWidth
        }
    }

    /// 抽出来的书露出的封面盖住了右边哪几本
    static func covered(rows: [[ShelfEntry]], focus: UUID?) -> (book: Book?, ids: Set<UUID>) {
        guard let focus else { return (nil, []) }
        for row in rows {
            var x: CGFloat = 0
            var focusBook: Book?
            var limit: CGFloat = 0
            var ids: Set<UUID> = []
            for entry in row {
                let w = width(entry)
                if let _ = focusBook {
                    if x < limit - 3 { ids.insert(entry.id) }
                } else if case .book(let book) = entry, book.id == focus {
                    focusBook = book
                    // 抽出来后封面在原来的右边线外多露出半个深度
                    limit = x + w + SpinePullGeometry.depth(height: height(book.title)).width * 0.5
                }
                x += w + gap
            }
            if let focusBook { return (focusBook, ids) }
        }
        return (nil, [])
    }

    /// 按可用宽度一层层排；点中的书按封面宽度算
    static func rows(_ entries: [ShelfEntry], width available: CGFloat, focus: UUID? = nil) -> [[ShelfEntry]] {
        let limit = max(available - inset * 2, 60)
        var rows: [[ShelfEntry]] = []
        var current: [ShelfEntry] = []
        var used: CGFloat = 0
        for entry in entries {
            let w = width(entry, focus: focus)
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
    @ObservedObject private var colors = ShelfSpineColors.shared
    @ObservedObject private var store = ShelfStore.shared
    @Environment(\.appTheme) private var appTheme
    @AppStorage(ShelfSpineStyle.key) private var styleRaw = ShelfSpineStyle.cloth.rawValue
    @AppStorage(ShelfSpineLayout.beltKey) private var showsBelt = true

    private var style: ShelfSpineStyle { ShelfSpineStyle(rawValue: styleRaw) ?? .cloth }

    /// 腰封上写的分组名（没分组、或关了腰封时为 nil）
    private var beltText: String? {
        guard showsBelt, let id = store.group(of: book.id),
              let name = store.groups.first(where: { $0.id == id })?.name, !name.isEmpty else { return nil }
        return String(name.prefix(2))
    }

    var body: some View {
        let width = ShelfSpineLayout.width(book)
        let height = ShelfSpineLayout.height(book.title)
        let palette = SpinePalette(coverHex: colors.color(for: book.coverPath), title: book.title)
        let status = book.effectiveStatus
        let fontSize = min(max(width * 0.52, 9.5), 13)
        let belt = beltText
        let titleRoom = height - 40 - (belt == nil ? 0 : 30)
        let shape = RoundedRectangle(cornerRadius: style == .paper ? 1.5 : 3, style: .continuous)
        ZStack(alignment: .top) {
            spineFill(palette)
            if style == .cloth || style == .leather {
                // 上下的烫金线（皮面是凸起的竹节）
                VStack(spacing: 0) {
                    bands(palette)
                    Spacer(minLength: 0)
                    bands(palette)
                }
                .padding(.vertical, 6)
            }
            if let belt {
                // 腰封（参考 Reeden 的分类腰封）：书脊下部一圈浅色纸带，竖写分组名前两个字
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    SpineTitle(text: belt, fontSize: 8, maxLength: 20, weight: .bold)
                        .foregroundStyle(palette.dark ? Color.black.opacity(0.75) : Color.white.opacity(0.95))
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .background(palette.dark ? Color(red: 0.95, green: 0.92, blue: 0.85) : Color.black.opacity(0.62))
                        .padding(.bottom, 18)
                }
            }
            VStack(spacing: 6) {
                // 状态：顶上一颗小圆点
                Circle().fill(statusColor(status) ?? .clear).frame(width: 5, height: 5)
                // 五星书：顶上一枚「精选」小签
                if book.stars >= 5 && width >= 20 {
                    SpineTitle(text: "精选", fontSize: 7.5, maxLength: 18, weight: .bold)
                        .foregroundStyle(palette.dark ? Color.white.opacity(0.9) : Color.black.opacity(0.7))
                        .padding(.vertical, 2)
                        .frame(width: max(width - 7, 10))
                        .background(palette.text.opacity(0.18), in: RoundedRectangle(cornerRadius: 2, style: .continuous))
                }
                if style == .label {
                    // 贴签：书名印在一张米色纸签上
                    SpineTitle(text: book.title, fontSize: min(fontSize, max(width - 9, 8)),
                               maxLength: max(titleRoom - (book.stars >= 5 ? 30 : 0) - 10, fontSize))
                        .foregroundStyle(Color.black.opacity(0.82))
                        .padding(.vertical, 5)
                        .frame(width: max(width - 6, 10))
                        .background {
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(Color(red: 0.97, green: 0.95, blue: 0.89))
                                .overlay(RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5))
                                .shadow(color: .black.opacity(0.15), radius: 0.8, y: 0.5)
                        }
                } else {
                    SpineTitle(text: book.title, fontSize: fontSize,
                               maxLength: max(titleRoom - (book.stars >= 5 ? 30 : 0), fontSize))
                        .foregroundStyle(palette.text)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 14)
            .padding(.bottom, 16)
            // 右边缘一条细线：已读进度（从下往上长）
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Rectangle()
                        .fill(palette.text.opacity(0.55))
                        .frame(width: 1.5, height: max(height * progress, 0))
                }
            }
        }
        .frame(width: width, height: height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.14), radius: 1.2, x: 0.5, y: 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(book.title + (book.author.isEmpty ? "" : "，" + book.author) + "，" + book.progressLabel)
        .accessibilityAddTraits(.isButton)
    }

    private var progress: CGFloat {
        if book.effectiveStatus == .finished { return 1 }
        if book.lastReadAt == nil { return 0 }
        return CGFloat(min(max(book.progress, 0), 1))
    }

    @ViewBuilder
    private func spineFill(_ palette: SpinePalette) -> some View {
        switch style {
        case .cloth:
            // 圆脊的明暗：两边暗、中间偏左一道高光，再叠一层布纹
            LinearGradient(stops: [
                .init(color: palette.shade(-0.28), location: 0),
                .init(color: palette.shade(0.06), location: 0.32),
                .init(color: palette.shade(0), location: 0.6),
                .init(color: palette.shade(-0.30), location: 1)
            ], startPoint: .leading, endPoint: .trailing)
            .overlay { SpineClothTexture(seed: BookCoverView.seed(book.title)).opacity(palette.dark ? 0.10 : 0.07) }
        case .leather:
            // 皮面：更深、更亮的一道高光
            LinearGradient(stops: [
                .init(color: palette.shade(-0.45), location: 0),
                .init(color: palette.shade(-0.08), location: 0.25),
                .init(color: palette.shade(0.18), location: 0.42),
                .init(color: palette.shade(-0.12), location: 0.62),
                .init(color: palette.shade(-0.48), location: 1)
            ], startPoint: .leading, endPoint: .trailing)
        case .paper:
            // 平装：几乎是平的，只在右侧一条折痕
            palette.shade(0)
                .overlay(alignment: .trailing) {
                    Rectangle().fill(Color.black.opacity(0.10)).frame(width: 1)
                }
        case .label:
            // 贴签：素色底，左右轻微的圆脊明暗
            LinearGradient(colors: [palette.shade(-0.16), palette.shade(0.02), palette.shade(-0.18)],
                           startPoint: .leading, endPoint: .trailing)
        }
    }

    @ViewBuilder
    private func bands(_ palette: SpinePalette) -> some View {
        let gold = palette.dark ? Color(red: 0.92, green: 0.80, blue: 0.52).opacity(0.6) : Color.black.opacity(0.22)
        if style == .leather {
            // 竹节：一道凸起（上亮下暗）
            VStack(spacing: 0) {
                Rectangle().fill(Color.white.opacity(0.18)).frame(height: 1)
                Rectangle().fill(palette.shade(-0.1)).frame(height: 2.5)
                Rectangle().fill(Color.black.opacity(0.35)).frame(height: 1)
            }
            .overlay(alignment: .bottom) { Rectangle().fill(gold).frame(height: 0.6).offset(y: 3) }
        } else {
            Rectangle().frame(height: 0.8)
                .foregroundStyle(gold)
                .padding(.horizontal, 3)
        }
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
                Text("\(item.volumes.count)")
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(palette.text.opacity(0.16), in: Capsule())
                SpineTitle(text: item.series.name, fontSize: 11.5, maxLength: height - 60)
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

/// 书脊视图里的一本书（v0.68.4，照用户给的参考录屏）：点中后书被从书架上往外抽出一截——
/// 书脊整面不变、往左下挪一点（离读者更近），上面露出书顶的纸页，右边露出靠书脊那一截封面（斜着，压在右边的书上）；
/// 再点一次开书。书占的位置不变，旁边的书不动
struct SpineBookView: View {
    let book: Book
    let out: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let height = ShelfSpineLayout.height(book.title)
        let width = ShelfSpineLayout.width(book)
        SpinePulledBook(book: book, progress: out ? 1 : 0)
            .frame(width: width, height: height, alignment: .topLeading)
            .bookTransitionSource(book.id)
            .zIndex(out ? 1 : 0)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(book.title + "，" + book.progressLabel)
            .accessibilityHint(out ? "轻点打开" : "轻点把书抽出来")
            .accessibilityAddTraits(.isButton)
            .transaction { transaction in
                if reduceMotion { transaction.animation = .easeOut(duration: 0.15) }
            }
    }
}

/// 抽出的几何（斜二测）：抽出深度在屏幕上是往右上的一段 (depthX, -depthY)；
/// 书的正面（书脊）往左下挪，书顶、封面这两个面从正面的上边、右边往右上延伸
enum SpinePullGeometry {
    /// 抽出来时深度在屏幕上的横、竖分量（按书高算）
    static func depth(height: CGFloat) -> CGSize {
        CGSize(width: (height * 0.075).rounded(), height: (height * 0.15).rounded())
    }

    /// 书脊正面相对原位置的位移
    static func shift(height: CGFloat, progress: CGFloat) -> CGSize {
        let depth = depth(height: height)
        return CGSize(width: -depth.width * 0.5 * progress, height: depth.height * 0.35 * progress)
    }
}

private struct SpinePulledBook: View, Animatable {
    let book: Book
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let height = ShelfSpineLayout.height(book.title)
        let width = ShelfSpineLayout.width(book)
        let full = SpinePullGeometry.depth(height: height)
        let dx = full.width * progress
        let dy = full.height * progress
        let shift = SpinePullGeometry.shift(height: height, progress: progress)
        // 露出来的那一截封面在封面图上的宽度（封面按书高 0.7 的比例画，取靠书脊的 45%）
        let coverWidth = ShelfSpineLayout.coverWidth(book)
        let strip = max((coverWidth * 0.45).rounded(), 1)
        ZStack(alignment: .topLeading) {
            if progress > 0.02 {
                // 地上的影子
                Ellipse()
                    .fill(Color.black.opacity(0.22 * progress))
                    .frame(width: width + dx * 2, height: 8)
                    .blur(radius: 4)
                    .offset(x: shift.width - 2, y: height + shift.height - 5)
                // 右边：靠书脊的一截封面，斜成平行四边形
                BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
                    .frame(width: coverWidth, height: height)
                    .frame(width: strip, height: height, alignment: .leading)
                    .clipped()
                    .overlay(Color.black.opacity(0.22))
                    .projectionEffect(ProjectionTransform(
                        CGAffineTransform(a: dx / strip, b: -dy / strip, c: 0, d: 1, tx: 0, ty: 0)))
                    .offset(x: width + shift.width, y: shift.height)
                // 上面：书顶（两边是封皮，中间是纸页）
                SpineTopFace(depthX: dx, depthY: dy)
                    .frame(width: width + dx, height: dy)
                    .offset(x: shift.width, y: shift.height - dy)
            }
            BookSpineView(book: book)
                .offset(shift)
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }
}

/// 书顶：平行四边形，前边是书脊的上边，往右上延伸到 (depthX, -depthY)
private struct SpineTopFace: View {
    let depthX: CGFloat
    let depthY: CGFloat

    var body: some View {
        Canvas { context, size in
            let w = size.width - depthX
            let h = size.height
            var face = Path()
            face.move(to: CGPoint(x: 0, y: h))
            face.addLine(to: CGPoint(x: w, y: h))
            face.addLine(to: CGPoint(x: w + depthX, y: 0))
            face.addLine(to: CGPoint(x: depthX, y: 0))
            face.closeSubpath()
            context.fill(face, with: .linearGradient(
                Gradient(colors: [Color(red: 0.97, green: 0.95, blue: 0.89), Color(red: 0.84, green: 0.81, blue: 0.74)]),
                startPoint: CGPoint(x: 0, y: h), endPoint: CGPoint(x: depthX, y: 0)))
            // 纸页的细线：和深度方向平行
            let pages = max(Int(w / 1.6), 2)
            for index in 1..<pages {
                let x = w * CGFloat(index) / CGFloat(pages)
                var line = Path()
                line.move(to: CGPoint(x: x, y: h))
                line.addLine(to: CGPoint(x: x + depthX, y: 0))
                context.stroke(line, with: .color(.black.opacity(0.08)), lineWidth: 0.4)
            }
            // 两边的封皮
            for x in [CGFloat(0.6), w - 0.6] {
                var edge = Path()
                edge.move(to: CGPoint(x: x, y: h))
                edge.addLine(to: CGPoint(x: x + depthX, y: 0))
                context.stroke(edge, with: .color(.black.opacity(0.55)), lineWidth: 1.2)
            }
        }
        .allowsHitTesting(false)
    }
}

/// 布纹：细密的横竖线，按书名固定（每次画出来一样）
struct SpineClothTexture: View {
    let seed: Int

    var body: some View {
        Canvas { context, size in
            var value = UInt32(truncatingIfNeeded: seed &+ 7)
            func next() -> CGFloat {
                value = value &* 1_664_525 &+ 1_013_904_223
                return CGFloat(value >> 8) / CGFloat(1 << 24)
            }
            var y: CGFloat = 0
            while y < size.height {
                let rect = CGRect(x: 0, y: y, width: size.width, height: 0.5)
                context.fill(Path(rect), with: .color(.black.opacity(0.4 + next() * 0.6)))
                y += 1.6
            }
            var x: CGFloat = 0.8
            while x < size.width {
                let rect = CGRect(x: x, y: 0, width: 0.4, height: size.height)
                context.fill(Path(rect), with: .color(.white.opacity(0.3 + next() * 0.5)))
                x += 2.2
            }
        }
        .allowsHitTesting(false)
    }
}

/// 点中的书在隔板下面的一行字：书名 · 作者 · 进度
struct SpineCaption: View {
    let book: Book

    var body: some View {
        HStack(spacing: 6) {
            Text(book.title).font(.themed(.footnote).weight(.semibold)).lineLimit(1)
            Text([book.author, book.progressLabel].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.themed(.caption))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            StarRow(rating: book.stars, size: 7)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.horizontal, 8)
    }
}
