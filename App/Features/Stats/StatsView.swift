import SwiftUI
import SwiftData
import Charts

/// 阅读统计：今日、连续天数、累计；近 7 天柱状图；近 20 周热力图；每本书时长排行
struct StatsView: View {
    @ObservedObject private var stats = ReadingStatsStore.shared
    @Query private var books: [Book]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    summaryCard
                    weekCard
                    heatmapCard
                    rankingCard
                    shelfCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 90)
            }
            .navigationTitle("统计")
        }
    }

    // MARK: 概览

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("今日阅读").font(.subheadline).foregroundStyle(.secondary)
                Text(ReadingStatsStore.format(stats.todaySeconds))
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }
            HStack(spacing: 0) {
                metric("\(stats.streak) 天", "连续阅读")
                metric("\(stats.activeDays) 天", "阅读天数")
                metric(ReadingStatsStore.format(stats.totalSeconds), "累计时长")
            }
            if stats.totalListenSeconds > 0 {
                Text("其中听书 \(ReadingStatsStore.format(stats.totalListenSeconds))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func metric(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 近 7 天

    private struct Bar: Identifiable {
        let id = UUID()
        let day: Date
        let minutes: Double
        let kind: String
    }

    private var weekCard: some View {
        let days = stats.recentDays(7)
        let bars = days.flatMap { day in
            [Bar(day: day.date, minutes: Double(day.read) / 60, kind: "阅读"),
             Bar(day: day.date, minutes: Double(day.listen) / 60, kind: "听书")]
        }
        let total = days.reduce(0) { $0 + $1.read + $1.listen }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("近 7 天").font(.headline)
                Spacer()
                Text("共 \(ReadingStatsStore.format(total))，日均 \(ReadingStatsStore.format(total / 7))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Chart(bars) { bar in
                BarMark(x: .value("日期", bar.day, unit: .day), y: .value("分钟", bar.minutes))
                    .foregroundStyle(by: .value("类型", bar.kind))
                    .cornerRadius(4)
            }
            .chartForegroundStyleScale(["阅读": Color.accentColor, "听书": Color.teal])
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { value in
                    AxisValueLabel(format: .dateTime.weekday(.narrow))
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let minutes = value.as(Double.self) { Text("\(Int(minutes))") }
                    }
                }
            }
            .frame(height: 170)
        }
        .padding(18)
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    // MARK: 热力图

    private var heatmapCard: some View {
        let weeks = 20
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        // 从本周一往前推 weeks-1 周
        let weekday = (calendar.component(.weekday, from: today) + 5) % 7
        let thisMonday = calendar.date(byAdding: .day, value: -weekday, to: today) ?? today
        let start = calendar.date(byAdding: .day, value: -7 * (weeks - 1), to: thisMonday) ?? today
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("阅读日历").font(.headline)
                Spacer()
                HStack(spacing: 3) {
                    Text("少").font(.caption2).foregroundStyle(.secondary)
                    ForEach(0..<5) { level in
                        RoundedRectangle(cornerRadius: 2).fill(color(level: level)).frame(width: 10, height: 10)
                    }
                    Text("多").font(.caption2).foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .top, spacing: 3) {
                ForEach(0..<weeks, id: \.self) { week in
                    VStack(spacing: 3) {
                        ForEach(0..<7, id: \.self) { day in
                            let date = calendar.date(byAdding: .day, value: week * 7 + day, to: start) ?? today
                            RoundedRectangle(cornerRadius: 2.5)
                                .fill(date > today ? Color.clear : color(level: level(stats.seconds(on: date))))
                                .aspectRatio(1, contentMode: .fit)
                        }
                    }
                }
            }
        }
        .padding(18)
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func level(_ seconds: Int) -> Int {
        switch seconds {
        case ..<60: return 0
        case ..<900: return 1
        case ..<1800: return 2
        case ..<3600: return 3
        default: return 4
        }
    }

    private func color(level: Int) -> Color {
        level == 0 ? Color.secondary.opacity(0.15) : Color.accentColor.opacity(0.25 + Double(level) * 0.18)
    }

    // MARK: 排行

    private var rankingCard: some View {
        let map = Dictionary(books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ranking = stats.perBook()
            .compactMap { id, value in map[id].map { (book: $0, seconds: value.read + value.listen) } }
            .filter { $0.seconds >= 60 }
            .sorted { $0.seconds > $1.seconds }
            .prefix(8)
        let top = ranking.first?.seconds ?? 1
        return VStack(alignment: .leading, spacing: 12) {
            Text("读得最多").font(.headline)
            if ranking.isEmpty {
                Text("开始阅读后，这里会显示每本书花了多少时间。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(ranking.enumerated()), id: \.element.book.id) { index, item in
                HStack(spacing: 12) {
                    Text("\(index + 1)")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(index < 3 ? Color.accentColor : Color.secondary)
                        .frame(width: 18)
                    BookCoverView(title: item.book.title, author: item.book.author, coverPath: item.book.coverPath)
                        .frame(width: 32, height: 44)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.book.title).font(.subheadline).lineLimit(1)
                        GeometryReader { proxy in
                            Capsule()
                                .fill(Color.accentColor.opacity(0.7))
                                .frame(width: max(6, proxy.size.width * CGFloat(item.seconds) / CGFloat(top)))
                        }
                        .frame(height: 5)
                    }
                    Text(ReadingStatsStore.format(item.seconds))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    // MARK: 书架

    private var shelfCard: some View {
        let finished = books.filter { ShelfFilter.finished.contains($0) }.count
        let reading = books.filter { ShelfFilter.reading.contains($0) }.count
        return HStack(spacing: 0) {
            metric("\(books.count) 本", "书架")
            metric("\(reading) 本", "正在读")
            metric("\(finished) 本", "已读完")
        }
        .padding(18)
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}
