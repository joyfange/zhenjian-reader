import SwiftUI
import SwiftData
import Charts

/// 阅读统计（参考 legado 的今日卡片 + 概览网格 + 热力图，Yuedu 的时间范围切换 + 排行）
struct StatsView: View {
    @ObservedObject private var stats = ReadingStatsStore.shared
    @EnvironmentObject private var settings: ReaderSettings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var appTheme

    /// 统计卡片的主色：经典主题保持原来的蓝紫，外观主题跟随强调色
    private var heroColors: [Color] {
        appTheme.isStandard
            ? [Color(red: 0.36, green: 0.42, blue: 0.95), Color(red: 0.55, green: 0.33, blue: 0.85)]
            : [Color.accentColor, Color.accentColor.opacity(0.72)]
    }

    private var chartColor: Color { appTheme.isStandard ? Color.orange : Color.accentColor }
    @Query private var books: [Book]
    @Query private var annotations: [Annotation]
    @AppStorage("stats.dailyGoal") private var dailyGoal = 30
    @State private var period: Period = .week
    @State private var selectedBar: Date?
    @State private var selectedDay: Date?

    enum Period: String, CaseIterable, Identifiable {
        case week = "本周", month = "本月", year = "今年", all = "全部"
        var id: String { rawValue }
    }

    private var calendar: Calendar {
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        return calendar
    }

    private var bookMap: [UUID: Book] {
        Dictionary(books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// 时间范围的起止日
    private var range: (start: Date, end: Date) {
        let today = calendar.startOfDay(for: Date())
        switch period {
        case .week:
            return (calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today, today)
        case .month:
            return (calendar.dateInterval(of: .month, for: today)?.start ?? today, today)
        case .year:
            return (calendar.dateInterval(of: .year, for: today)?.start ?? today, today)
        case .all:
            return (min(stats.firstDate.map { calendar.startOfDay(for: $0) } ?? today, today), today)
        }
    }

    var body: some View {
        NavigationStack { ThemePageContainer(scope: .statistics) {
            ScrollView {
                VStack(spacing: 16) {
                    header
                    todayCard
                    periodPicker
                    let summary = stats.summary(from: range.start, to: range.end)
                    overviewGrid(summary)
                    trendCard
                    if summary.hours.contains(where: { $0 > 0 }) { hoursCard(summary) }
                    heatmapCard
                    rankingCard(summary)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 100)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .toolbar(.hidden, for: .navigationBar)
            .animation(.easeInOut(duration: 0.25), value: period)
        } }
    }

    // MARK: 标题

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("阅读统计").font(.themed(.largeTitle).bold())
            Text("每一页，都算数").font(.themed(.subheadline)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 12)
        .padding(.horizontal, 4)
    }

    // MARK: 今日

    private var todayCard: some View {
        let today = stats.todaySeconds
        let goal = max(dailyGoal, 1) * 60
        let ratio = min(Double(today) / Double(goal), 1)
        return HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("今日阅读").font(.themed(.subheadline).weight(.medium))
                    Text(Date().formatted(.dateTime.month().day().weekday(.abbreviated)))
                        .font(.themed(.caption))
                        .opacity(0.8)
                }
                Text(ReadingStatsStore.format(today))
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                Text(today >= goal ? "今日目标已完成，真棒" : "距离今日目标还差 \(max(0, (goal - today + 59) / 60)) 分钟")
                    .font(.themed(.caption))
                    .opacity(0.9)
                Menu {
                    Picker("每日目标", selection: $dailyGoal) {
                        ForEach([15, 30, 45, 60, 90, 120], id: \.self) { Text("\($0) 分钟").tag($0) }
                    }
                } label: {
                    Label("每日目标 \(dailyGoal) 分钟", systemImage: "target")
                        .font(.themed(.caption).weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.white.opacity(0.22), in: Capsule())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ZStack {
                Circle().stroke(.white.opacity(0.25), lineWidth: 10)
                Circle()
                    .trim(from: 0, to: ratio)
                    .stroke(.white, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text("\(Int(ratio * 100))").font(.themed(.title2).weight(.bold).monospacedDigit())
                    Text("%").font(.themed(.caption2))
                }
            }
            .frame(width: 92, height: 92)
            .animation(.easeOut(duration: 0.6), value: ratio)
        }
        .foregroundStyle(.white)
        .padding(20)
        .background {
            ZStack(alignment: .bottomTrailing) {
                LinearGradient(colors: heroColors, startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "books.vertical.fill")
                    .font(.system(size: 120))
                    .foregroundStyle(.white.opacity(0.08))
                    .offset(x: 18, y: 26)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: (heroColors.first ?? .accentColor).opacity(0.3), radius: 16, y: 8)
    }

    private var periodPicker: some View {
        GlassSegmented(options: Period.allCases.map { (value: $0, title: $0.rawValue) }, selection: $period)
    }

    // MARK: 概览

    private func overviewGrid(_ summary: ReadingStatsStore.Summary) -> some View {
        let dayCount = max(1, (calendar.dateComponents([.day], from: range.start, to: range.end).day ?? 0) + 1)
        let finished = books.filter { ShelfFilter.finished.contains($0) }.count
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            tile("阅读时长", ReadingStatsStore.format(summary.total), icon: "clock.fill", tint: .blue)
            tile("阅读天数", "\(summary.activeDays) 天", icon: "calendar", tint: .orange)
            tile("日均阅读", ReadingStatsStore.format(summary.total / dayCount), icon: "chart.line.uptrend.xyaxis", tint: .green)
            tile("读过的书", "\(summary.books.filter { $0.value >= 60 && bookMap[$0.key] != nil }.count) 本", icon: "books.vertical.fill", tint: .purple)
            tile("连续阅读", "\(stats.streak) 天", icon: "flame.fill", tint: .red, detail: "最长 \(stats.longestStreak) 天")
            tile("听书时长", ReadingStatsStore.format(summary.listen), icon: "headphones", tint: .teal)
            tile("已读完", "\(finished) 本", icon: "checkmark.seal.fill", tint: .mint)
            tile("书签笔记", "\(annotations.count) 条", icon: "highlighter", tint: .pink)
        }
    }

    private func tile(_ title: String, _ value: String, icon: String, tint: Color, detail: String? = nil) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 38, height: 38)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.themed(.caption)).foregroundStyle(.secondary)
                Text(value)
                    .font(.system(size: 17, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let detail {
                    Text(detail).font(.themed(.caption2)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
        .glassPanel(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: 趋势

    private struct Bar: Identifiable {
        let id = UUID()
        let date: Date
        let minutes: Double
        let kind: String
    }

    /// 本周、本月按天；今年、全部按月
    private var trendBars: (bars: [Bar], unit: Calendar.Component) {
        var bars: [Bar] = []
        switch period {
        case .week, .month:
            var day = range.start
            let end = period == .week ? (calendar.date(byAdding: .day, value: 6, to: range.start) ?? range.end) : range.end
            while day <= end {
                let summary = stats.summary(from: day, to: day)
                bars.append(Bar(date: day, minutes: Double(summary.read) / 60, kind: "阅读"))
                bars.append(Bar(date: day, minutes: Double(summary.listen) / 60, kind: "听书"))
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
            return (bars, .day)
        case .year, .all:
            let start = period == .year ? range.start
                : (calendar.date(byAdding: .month, value: -11, to: calendar.dateInterval(of: .month, for: range.end)?.start ?? range.end) ?? range.start)
            var month = calendar.dateInterval(of: .month, for: start)?.start ?? start
            while month <= range.end {
                let last = calendar.date(byAdding: DateComponents(month: 1, day: -1), to: month) ?? month
                let summary = stats.summary(from: month, to: last)
                bars.append(Bar(date: month, minutes: Double(summary.read) / 60, kind: "阅读"))
                bars.append(Bar(date: month, minutes: Double(summary.listen) / 60, kind: "听书"))
                guard let next = calendar.date(byAdding: .month, value: 1, to: month) else { break }
                month = next
            }
            return (bars, .month)
        }
    }

    /// 横轴刻度：本周每天、本月每 7 天、按月时每月
    private func axisDates(_ data: (bars: [Bar], unit: Calendar.Component)) -> [Date] {
        var seen = Set<Date>()
        let dates = data.bars.map(\.date).filter { seen.insert($0).inserted }
        guard data.unit == .day, period == .month else { return dates }
        return dates.enumerated().filter { $0.offset % 7 == 0 }.map(\.element)
    }

    private func axisLabel(_ date: Date, unit: Calendar.Component) -> String {
        if unit == .month { return "\(calendar.component(.month, from: date))月" }
        if period == .week { return ["日", "一", "二", "三", "四", "五", "六"][calendar.component(.weekday, from: date) - 1] }
        return "\(calendar.component(.day, from: date))日"
    }

    private var trendCard: some View {
        let data = trendBars
        let selectedTotal: Double? = selectedBar.map { date in
            data.bars.filter { calendar.isDate($0.date, equalTo: date, toGranularity: data.unit) }.reduce(0) { $0 + $1.minutes }
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(data.unit == .day ? "每日阅读" : "每月阅读").font(.themed(.headline))
                    Text("单位：分钟").font(.themed(.caption2)).foregroundStyle(.secondary)
                }
                Spacer()
                if let selectedBar, let selectedTotal {
                    Text("\(selectedBar.formatted(data.unit == .day ? .dateTime.month().day() : .dateTime.year().month())) · \(ReadingStatsStore.format(Int(selectedTotal * 60)))")
                        .font(.themed(.caption).weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                }
            }
            Chart(data.bars) { bar in
                BarMark(x: .value("日期", bar.date, unit: data.unit), y: .value("分钟", bar.minutes))
                    .foregroundStyle(by: .value("类型", bar.kind))
                    .cornerRadius(4)
                    .opacity(selectedBar == nil || calendar.isDate(bar.date, equalTo: selectedBar!, toGranularity: data.unit) ? 1 : 0.35)
            }
            .chartForegroundStyleScale(["阅读": Color.accentColor, "听书": Color.teal])
            .chartLegend(position: .top, alignment: .trailing)
            .chartXSelection(value: $selectedBar)
            .chartXAxis {
                AxisMarks(values: axisDates(data)) { value in
                    AxisValueLabel {
                        if let date = value.as(Date.self) { Text(axisLabel(date, unit: data.unit)) }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3]))
                    AxisValueLabel { if let minutes = value.as(Double.self) { Text("\(Int(minutes))") } }
                }
            }
            .frame(height: 190)
        }
        .padding(18)
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    // MARK: 时段

    private func hoursCard(_ summary: ReadingStatsStore.Summary) -> some View {
        let peak = summary.hours.enumerated().max { $0.element < $1.element }?.offset ?? 0
        let label: String = {
            switch peak {
            case 5..<9: return "清晨"
            case 9..<12: return "上午"
            case 12..<14: return "午间"
            case 14..<18: return "下午"
            case 18..<22: return "晚上"
            default: return "深夜"
            }
        }()
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("阅读时段").font(.themed(.headline))
                Spacer()
                Text("你最常在\(label)阅读（\(peak):00 左右）").font(.themed(.caption)).foregroundStyle(.secondary)
            }
            Chart(Array(summary.hours.enumerated()), id: \.offset) { item in
                BarMark(x: .value("时", item.offset), y: .value("分钟", Double(item.element) / 60))
                    .foregroundStyle(item.offset == peak ? chartColor.gradient : chartColor.opacity(0.35).gradient)
                    .cornerRadius(3)
            }
            .chartXScale(domain: 0...23)
            .chartXAxis {
                AxisMarks(values: [0, 6, 12, 18, 23]) { value in
                    AxisValueLabel { if let hour = value.as(Int.self) { Text("\(hour)时") } }
                }
            }
            .chartYAxis(.hidden)
            .frame(height: 110)
        }
        .padding(18)
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    // MARK: 热力图

    private var heatmapCard: some View {
        let weeks = 18
        let today = calendar.startOfDay(for: Date())
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let start = calendar.date(byAdding: .day, value: -7 * (weeks - 1), to: thisWeek) ?? today
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("阅读热力图").font(.themed(.headline))
                Spacer()
                Text("共读 \(stats.activeDays) 天 · 最长连续 \(stats.longestStreak) 天")
                    .font(.themed(.caption))
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 4) {
                ForEach(0..<weeks, id: \.self) { week in
                    let weekStart = calendar.date(byAdding: .day, value: week * 7, to: start) ?? today
                    VStack(spacing: 3) {
                        Text(monthLabel(weekStart, previous: week == 0 ? nil : calendar.date(byAdding: .day, value: -7, to: weekStart)))
                            .font(.system(size: 8))
                            .foregroundStyle(.secondary)
                            .frame(height: 12)
                            .fixedSize()
                        ForEach(0..<7, id: \.self) { day in
                            let date = calendar.date(byAdding: .day, value: day, to: weekStart) ?? today
                            let selected = selectedDay.map { calendar.isDate($0, inSameDayAs: date) } ?? false
                            RoundedRectangle(cornerRadius: 3)
                                .fill(date > today ? Color.clear : color(level: level(stats.seconds(on: date))))
                                .aspectRatio(1, contentMode: .fit)
                                .overlay {
                                    if selected { RoundedRectangle(cornerRadius: 3).stroke(Color.primary, lineWidth: 1.5) }
                                }
                                .onTapGesture {
                                    guard date <= today else { return }
                                    withAnimation(.easeOut(duration: 0.2)) { selectedDay = selected ? nil : date }
                                }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            HStack(spacing: 4) {
                if let selectedDay { dayDetail(selectedDay) } else {
                    Text("点格子查看当天").font(.themed(.caption2)).foregroundStyle(.secondary)
                }
                Spacer()
                Text("少").font(.themed(.caption2)).foregroundStyle(.secondary)
                ForEach(0..<5) { level in
                    RoundedRectangle(cornerRadius: 2).fill(color(level: level)).frame(width: 10, height: 10)
                }
                Text("多").font(.themed(.caption2)).foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func dayDetail(_ date: Date) -> some View {
        let titles = stats.books(on: date).sorted { $0.value > $1.value }.compactMap { bookMap[$0.key]?.title }
        return VStack(alignment: .leading, spacing: 2) {
            Text("\(date.formatted(.dateTime.month().day())) · \(ReadingStatsStore.format(stats.seconds(on: date)))")
                .font(.themed(.caption).weight(.semibold))
            if !titles.isEmpty {
                Text(titles.prefix(3).map { "《\($0)》" }.joined())
                    .font(.themed(.caption2))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private func monthLabel(_ date: Date, previous: Date?) -> String {
        let month = calendar.component(.month, from: date)
        guard let previous else { return "\(month)月" }
        return calendar.component(.month, from: previous) != month ? "\(month)月" : ""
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
        level == 0 ? Color.secondary.opacity(0.14)
            : (appTheme.isStandard ? Color.green : Color.accentColor).opacity(0.22 + Double(level) * 0.19)
    }

    // MARK: 排行

    private func rankingCard(_ summary: ReadingStatsStore.Summary) -> some View {
        let ranking = summary.books
            .compactMap { id, seconds in bookMap[id].map { (book: $0, seconds: seconds) } }
            .filter { $0.seconds >= 60 }
            .sorted { $0.seconds > $1.seconds }
            .prefix(10)
        let total = max(ranking.reduce(0) { $0 + $1.seconds }, 1)
        let top = ranking.first?.seconds ?? 1
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("\(period.rawValue)读得最多").font(.themed(.headline))
                Spacer()
                if !ranking.isEmpty { Text("\(ranking.count) 本").font(.themed(.caption)).foregroundStyle(.secondary) }
            }
            if ranking.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "book.closed").foregroundStyle(.secondary)
                    Text("这段时间还没有阅读记录，打开一本书开始吧。")
                        .font(.themed(.subheadline))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }
            ForEach(Array(ranking.enumerated()), id: \.element.book.id) { index, item in
                Button {
                    AppRouter.shared.open(item.book, paperColor: settings.paperColor(for: colorScheme), fromCover: false)
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            if index < 3 {
                                Image(systemName: "medal.fill")
                                    .font(.system(size: 20))
                                    .foregroundStyle([Color.yellow, Color.gray, Color.brown][index].gradient)
                            } else {
                                Text("\(index + 1)").font(.themed(.subheadline).weight(.bold).monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 24)
                        BookCoverView(title: item.book.title, author: item.book.author, coverPath: item.book.coverPath)
                            .frame(width: 36, height: 50)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(item.book.title).font(.themed(.subheadline).weight(.medium)).lineLimit(1)
                                Spacer(minLength: 6)
                                Text(ReadingStatsStore.format(item.seconds))
                                    .font(.themed(.caption).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            GeometryReader { proxy in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.secondary.opacity(0.12))
                                    Capsule()
                                        .fill(LinearGradient(colors: appTheme.isStandard ? [Color.accentColor, Color.purple]
                                                                : [Color.accentColor.opacity(0.6), Color.accentColor],
                                                             startPoint: .leading, endPoint: .trailing))
                                        .frame(width: max(6, proxy.size.width * CGFloat(item.seconds) / CGFloat(top)))
                                }
                            }
                            .frame(height: 6)
                            Text("占 \(Int((Double(item.seconds) / Double(total) * 100).rounded()))% · 进度 \(Int(min(max(item.book.progress, 0), 1) * 100))%")
                                .font(.themed(.caption2))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}
