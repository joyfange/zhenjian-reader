import SwiftUI
import SwiftData

/// 可分享的月度 / 年度阅读报告图（v0.64.0，规格 E4）。
/// 用 ImageRenderer 把一张固定宽度的卡片画成图片，存成 PNG 交给系统分享面板，或者存到相册。
/// 私密书：时长、天数这些总数照算（只是数字），书名一律不出现在图里（解锁了也不出现）
struct ReadingReportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var appTheme
    @ObservedObject private var stats = ReadingStatsStore.shared
    @ObservedObject private var privacy = PrivateShelf.shared
    @Query private var books: [Book]
    @State private var kind: ReadingReport.Kind = .month
    @State private var shared: ExportedFile?
    @State private var message: String?

    /// 图片里用的强调色：按浅色模式取主题强调色（图片总是浅色底）
    private var accent: Color { ResolvedAppPalette(theme: appTheme, dark: false).accent }

    private var report: ReadingReport {
        ReadingReport.make(kind, stats: stats, books: books, privacy: privacy)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    GlassSegmented(options: ReadingReport.Kind.allCases.map { (value: $0, title: $0.title) }, selection: $kind)
                    card
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
                    Text("图里不会出现私密书的书名；总时长、天数包含所有书。")
                        .font(.themed(.caption))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(20)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("阅读报告")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("关闭")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { saveToPhotos() } label: { Label("保存到相册", systemImage: "photo.on.rectangle") }
                        Button { share() } label: { Label("分享", systemImage: "square.and.arrow.up") }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("分享报告")
                }
            }
            .sheet(item: $shared) { file in
                ActivitySheet(items: [file.url]).presentationDetents([.medium, .large])
            }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好", role: .cancel) {}
            }
        }
    }

    private var card: ReadingReportCard {
        ReadingReportCard(report: report, accent: accent)
    }

    @MainActor
    private func renderImage() -> UIImage? {
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        return renderer.uiImage
    }

    private func saveToPhotos() {
        guard let image = renderImage() else {
            message = "图片没能生成，请再试一次"
            return
        }
        UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
        message = "已保存到相册"
    }

    private func share() {
        guard let image = renderImage(), let data = image.pngData() else {
            message = "图片没能生成，请再试一次"
            return
        }
        let url = FileManager.default.temporaryDirectory.appending(path: "\(report.title).png")
        do {
            try data.write(to: url, options: .atomic)
            shared = ExportedFile(url: url)
        } catch {
            message = "图片没能保存：\(error.localizedDescription)"
        }
    }
}

/// 报告里的数字（只放数字和不是私密书的书名）
struct ReadingReport {
    enum Kind: String, CaseIterable, Identifiable {
        case month, year
        var id: String { rawValue }
        var title: String { self == .month ? "本月" : "今年" }
    }

    let kind: Kind
    let title: String
    let total: Int
    let activeDays: Int
    let dayCount: Int
    let longestRun: Int
    let bookCount: Int
    let peak: String?
    let speed: Double?
    /// 月报：每天的等级（0～4，未来的日子为 -1）；年报：每月分钟数
    let cells: [Int]
    /// 月报：这个月 1 号是星期几（周一为 0）
    let leadingBlanks: Int
    let topBooks: [(title: String, seconds: Int)]

    @MainActor
    static func make(_ kind: Kind, stats: ReadingStatsStore, books: [Book], privacy: PrivateShelf) -> ReadingReport {
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        let today = calendar.startOfDay(for: Date())
        let interval = calendar.dateInterval(of: kind == .month ? .month : .year, for: today)
        let start = interval?.start ?? today
        let summary = stats.summary(from: start, to: today)
        let dayCount = max(1, (calendar.dateComponents([.day], from: start, to: today).day ?? 0) + 1)

        // 区间内最长的连续阅读天数
        var longest = 0
        var run = 0
        var day = start
        while day <= today {
            if stats.seconds(on: day) >= 60 { run += 1; longest = max(longest, run) } else { run = 0 }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }

        var cells: [Int] = []
        var blanks = 0
        if kind == .month {
            let weekday = calendar.component(.weekday, from: start)
            blanks = (weekday + 5) % 7
            let length = calendar.range(of: .day, in: .month, for: start)?.count ?? 30
            for offset in 0..<length {
                guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { continue }
                cells.append(date > today ? -1 : level(stats.seconds(on: date)))
            }
        } else {
            for month in 0..<12 {
                guard let first = calendar.date(byAdding: .month, value: month, to: start),
                      let last = calendar.date(byAdding: DateComponents(month: 1, day: -1), to: first) else { continue }
                cells.append(first > today ? 0 : stats.summary(from: first, to: min(last, today)).total / 60)
            }
        }

        let peakHour = summary.hours.enumerated().max { $0.element < $1.element }
        let peak: String? = peakHour.flatMap { $0.element >= 60 ? "\(period(of: $0.offset)) \($0.offset):00 左右" : nil }

        let titles = Dictionary(books.filter { !privacy.masks($0.id) }.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        let top = summary.books
            .filter { $0.value >= 60 }
            .sorted { $0.value > $1.value }
            .compactMap { id, seconds in titles[id].map { (title: $0, seconds: seconds) } }
        let year = calendar.component(.year, from: start)
        let title = kind == .month ? "\(year) 年 \(calendar.component(.month, from: start)) 月阅读报告" : "\(year) 年阅读报告"
        return ReadingReport(kind: kind, title: title, total: summary.total, activeDays: summary.activeDays, dayCount: dayCount,
                             longestRun: longest, bookCount: summary.books.values.filter { $0 >= 60 }.count, peak: peak,
                             speed: stats.speed(from: start, to: today), cells: cells, leadingBlanks: blanks,
                             topBooks: Array(top.prefix(3)))
    }

    static func level(_ seconds: Int) -> Int {
        switch seconds {
        case ..<60: return 0
        case ..<900: return 1
        case ..<1800: return 2
        case ..<3600: return 3
        default: return 4
        }
    }

    static func period(of hour: Int) -> String {
        switch hour {
        case 5..<9: return "清晨"
        case 9..<12: return "上午"
        case 12..<14: return "午间"
        case 14..<18: return "下午"
        case 18..<22: return "晚上"
        default: return "深夜"
        }
    }
}

/// 报告卡片本身（固定 360pt 宽、浅色底，不用玻璃材质——ImageRenderer 画不出系统材质）
struct ReadingReportCard: View {
    let report: ReadingReport
    let accent: Color

    private var totalParts: (value: String, unit: String) {
        let minutes = report.total / 60
        if minutes < 60 { return ("\(minutes)", "分钟") }
        return (String(format: "%.1f", Double(minutes) / 60), "小时")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("枕简 · 阅读报告")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                Text(report.title)
                    .font(.system(size: 22, weight: .bold))
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(totalParts.value)
                    .font(.system(size: 46, weight: .bold, design: .rounded).monospacedDigit())
                Text(totalParts.unit)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            metrics
            activity
            if !report.topBooks.isEmpty { topBooks }
            Text("每一页，都算数")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(24)
        .frame(width: 360, alignment: .leading)
        .background(
            LinearGradient(colors: [Color(white: 0.995), accent.opacity(0.12)], startPoint: .top, endPoint: .bottom)
                .background(Color.white)
        )
        .foregroundStyle(Color.black.opacity(0.86))
        .environment(\.colorScheme, .light)
    }

    /// 不用 Lazy 容器：ImageRenderer 画图时懒加载的格子可能还没出来
    private var metrics: some View {
        VStack(alignment: .leading, spacing: 12) {
            // v0.64.1：每项一条小色标，颜色和统计页里同一含义的一致（StatsTone）
            HStack(alignment: .top, spacing: 12) {
                metric("阅读天数", "\(report.activeDays) / \(report.dayCount) 天", tint: StatsTone.days)
                metric("最长连续", "\(report.longestRun) 天", tint: StatsTone.streak)
            }
            HStack(alignment: .top, spacing: 12) {
                metric("读过的书", "\(report.bookCount) 本", tint: StatsTone.goal)
                if let speed = report.speed {
                    metric("阅读速度", "\(Int(speed.rounded())) 字/分", tint: StatsTone.speed)
                } else {
                    metric("最常时段", report.peak ?? "—", tint: StatsTone.average)
                }
            }
        }
    }

    private func metric(_ title: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Capsule().fill(tint).frame(width: 3, height: 9)
                Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Text(value).font(.system(size: 16, weight: .semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var activity: some View {
        if report.kind == .month {
            monthGrid
        } else {
            yearBars
        }
    }

    /// 月报：一个月的日历格，颜色深浅是当天读了多久
    private var monthGrid: some View {
        let slots: [Int] = Array(repeating: -2, count: report.leadingBlanks) + report.cells
        let weeks = (slots.count + 6) / 7
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { name in
                    Text(name).font(.system(size: 9)).foregroundStyle(.secondary).frame(width: 30)
                }
            }
            ForEach(0..<weeks, id: \.self) { week in
                HStack(spacing: 6) {
                    ForEach(0..<7, id: \.self) { weekday in
                        let index = week * 7 + weekday
                        RoundedRectangle(cornerRadius: 5)
                            .fill(color(index < slots.count ? slots[index] : -2))
                            .frame(width: 30, height: 18)
                    }
                }
            }
        }
    }

    private func color(_ value: Int) -> Color {
        switch value {
        case -2: return .clear
        case -1: return Color.black.opacity(0.03)
        case 0: return Color.black.opacity(0.07)
        default:
            let shades: [Double] = [0.25, 0.45, 0.68, 0.92]
            return accent.opacity(shades[min(value, 4) - 1])
        }
    }

    /// 年报：12 个月的柱子（分钟）
    private var yearBars: some View {
        let peak = max(report.cells.max() ?? 0, 1)
        return HStack(alignment: .bottom, spacing: 6) {
            ForEach(Array(report.cells.enumerated()), id: \.offset) { index, minutes in
                VStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(minutes > 0 ? accent.opacity(0.8) : Color.black.opacity(0.07))
                        .frame(height: max(4, 80 * CGFloat(minutes) / CGFloat(peak)))
                    Text("\(index + 1)").font(.system(size: 9).monospacedDigit()).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 100, alignment: .bottom)
    }

    private var topBooks: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("读得最多").font(.system(size: 11)).foregroundStyle(.secondary)
            ForEach(Array(report.topBooks.enumerated()), id: \.offset) { index, item in
                HStack(spacing: 8) {
                    Text("\(index + 1)")
                        .font(.system(size: 12, weight: .bold).monospacedDigit())
                        .foregroundStyle(StatsTone.books[min(index, StatsTone.books.count - 1)])
                        .frame(width: 14)
                    Text("《\(item.title)》").font(.system(size: 14, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(ReadingStatsStore.format(item.seconds))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
