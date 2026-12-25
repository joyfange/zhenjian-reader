import SwiftUI
import SwiftData
import Charts

/// 阅读统计（参考 主流阅读软件 的今日卡片 + 概览网格 + 热力图，主流阅读软件 的时间范围切换 + 排行）
struct StatsView: View {
    @ObservedObject private var stats = ReadingStatsStore.shared
    /// 只在点按时读（开书取纸色等），不订阅变化（见 ReaderSettings.shared）
    private var settings: ReaderSettings { .shared }
    @Environment(\.colorScheme) private var colorScheme

    /// 统计页用自己的多彩配色，不跟随主题强调色；今日卡片的渐变每次打开统计页随机一套
    @State private var paletteIndex = Int.random(in: 0..<StatsPalette.heroes.count)
    @State private var showRecords = false
    private var heroColors: [Color] { StatsPalette.heroes[paletteIndex % StatsPalette.heroes.count] }
    /// 成就按全部的书算（锁上私密书架不会让成就消失）；列书名的地方用 visibleBooks
    @Query private var books: [Book]
    @Query private var annotations: [Annotation]
    @ObservedObject private var privacy = PrivateShelf.shared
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

    /// 书名、封面出现的地方（读了哪些书、某天读了什么）：私密书架锁着时不含私密书（v0.63.0）。
    /// 时长总数照算（只是数字，不露书名）
    private var bookMap: [UUID: Book] {
        Dictionary(privacy.visible(books).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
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
                    booksCard(summary)
                    heatmapCard
                    if summary.hours.contains(where: { $0 > 0 }) { hoursCard(summary) }
                    achievementsCard
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 100)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showRecords) { ReadRecordsView() }
            .animation(.easeInOut(duration: 0.25), value: period)
        } }
    }

    // MARK: 标题

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("阅读统计").font(.themed(.largeTitle).bold())
            Text("累计 \(ReadingStatsStore.format(stats.totalSeconds)) · 每一页，都算数")
                .font(.themed(.subheadline)).foregroundStyle(.secondary)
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
                // 用 App 自己的弹出菜单：iOS 26 的系统 Menu 放在滚动页里，滚动时按钮会和卡片错位
                PopoverMenu(items: [15, 30, 45, 60, 90, 120].map { minutes in
                    PopoverMenuItem(title: "\(minutes) 分钟", checked: minutes == dailyGoal) { dailyGoal = minutes }
                }) {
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
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                metric("阅读时长", ReadingStatsStore.format(summary.total), tint: StatsPalette.series[0],
                       detail: compareText(summary.total) ?? (summary.listen > 0 ? "含听书 \(ReadingStatsStore.format(summary.listen))" : nil))
                Divider().frame(height: 44)
                metric("阅读天数", "\(summary.activeDays) 天", tint: StatsPalette.series[1], detail: "共 \(dayCount) 天")
            }
            Divider().padding(.horizontal, 14)
            HStack(spacing: 0) {
                metric("日均阅读", ReadingStatsStore.format(summary.total / dayCount), tint: StatsPalette.series[2], detail: nil)
                Divider().frame(height: 44)
                metric("连续阅读", "\(stats.streak) 天", tint: StatsPalette.series[3], detail: "最长 \(stats.longestStreak) 天")
            }
        }
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func metric(_ title: String, _ value: String, tint: Color, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Capsule().fill(tint.gradient).frame(width: 4, height: 12)
                Text(title).font(.themed(.caption)).foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(detail ?? " ")
                .font(.themed(.caption2))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 与上一个同类时间段相比（本周比上周同期、本月比上月同期、今年比去年同期）
    private func compareText(_ total: Int) -> String? {
        guard period != .all else { return nil }
        let component: Calendar.Component = period == .week ? .weekOfYear : (period == .month ? .month : .year)
        guard let start = calendar.date(byAdding: component, value: -1, to: range.start),
              let end = calendar.date(byAdding: component, value: -1, to: range.end) else { return nil }
        let previous = stats.summary(from: start, to: end).total
        let name = period == .week ? "上周" : (period == .month ? "上月" : "去年")
        guard previous > 0 else { return total > 0 ? "\(name)同期没有记录" : nil }
        let change = Int((Double(total - previous) / Double(previous) * 100).rounded())
        return change >= 0 ? "比\(name)同期多 \(change)%" : "比\(name)同期少 \(-change)%"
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
                        .background(StatsPalette.read.opacity(0.14), in: Capsule())
                }
            }
            Chart(data.bars) { bar in
                BarMark(x: .value("日期", bar.date, unit: data.unit), y: .value("分钟", bar.minutes))
                    .foregroundStyle(by: .value("类型", bar.kind))
                    .cornerRadius(4)
                    .opacity(selectedBar == nil || calendar.isDate(bar.date, equalTo: selectedBar!, toGranularity: data.unit) ? 1 : 0.35)
            }
            .chartForegroundStyleScale(["阅读": StatsPalette.read, "听书": StatsPalette.listen])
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
                    .foregroundStyle(StatsPalette.hourColor(item.offset).opacity(item.offset == peak ? 1 : 0.55).gradient)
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
        level == 0 ? Color.secondary.opacity(0.14) : StatsPalette.heat[min(level, 4) - 1]
    }

    // MARK: 读了哪些书：环形占比 + 排行

    @ViewBuilder
    private func booksCard(_ summary: ReadingStatsStore.Summary) -> some View {
        let items = summary.books
            .compactMap { id, seconds in bookMap[id].map { (book: $0, seconds: seconds) } }
            .filter { $0.seconds >= 60 }
            .sorted { $0.seconds > $1.seconds }
        let top = Array(items.prefix(5))
        let rest = items.dropFirst(5).reduce(0) { $0 + $1.seconds }
        let total = max(items.reduce(0) { $0 + $1.seconds }, 1)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(period.rawValue)读了哪些书").font(.themed(.headline))
                Spacer()
                if !items.isEmpty { Text("\(items.count) 本").font(.themed(.caption)).foregroundStyle(.secondary) }
            }
            if items.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "book.closed").foregroundStyle(.secondary)
                    Text("这段时间还没有阅读记录，打开一本书开始吧。")
                        .font(.themed(.subheadline))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            } else {
                if items.count >= 2 {
                    let slices = top.enumerated().map { (seconds: $0.element.seconds, color: StatsPalette.color($0.offset)) }
                        + (rest > 0 ? [(seconds: rest, color: Color.gray.opacity(0.4))] : [])
                    HStack(spacing: 16) {
                        Chart(Array(slices.enumerated()), id: \.offset) { item in
                            SectorMark(angle: .value("时长", item.element.seconds), innerRadius: .ratio(0.64), angularInset: 1.5)
                                .cornerRadius(3)
                                .foregroundStyle(item.element.color.gradient)
                        }
                        .frame(width: 92, height: 92)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(ReadingStatsStore.format(summary.total))
                                .font(.system(size: 22, weight: .bold, design: .rounded))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                            Text("最多的是《\(top[0].book.title)》，占 \(Int((Double(top[0].seconds) / Double(total) * 100).rounded()))%")
                                .font(.themed(.caption))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 0)
                    }
                }
                ForEach(Array(top.enumerated()), id: \.element.book.id) { index, item in
                    Button {
                        AppRouter.shared.open(item.book, paperColor: settings.paperColor(for: colorScheme), fromCover: false)
                    } label: {
                        HStack(spacing: 12) {
                            BookCoverView(title: item.book.title, author: item.book.author, coverPath: item.book.coverPath)
                                .frame(width: 34, height: 48)
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Circle().fill(StatsPalette.color(index)).frame(width: 7, height: 7)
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
                                            .fill(StatsPalette.color(index).gradient)
                                            .frame(width: max(6, proxy.size.width * CGFloat(item.seconds) / CGFloat(max(top[0].seconds, 1))))
                                    }
                                }
                                .frame(height: 5)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Divider()
            Button { showRecords = true } label: {
                HStack {
                    Text("全部阅读记录").font(.themed(.subheadline).weight(.medium))
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    // MARK: 阅读成就（横向一排，已达成的在前）

    private struct Badge: Identifiable {
        let id: String
        let title: String
        let icon: String
        let color: Color
        let done: Bool
        let progress: Double
    }

    private var badges: [Badge] {
        let hours = Double(stats.totalSeconds) / 3600
        let streak = Double(stats.longestStreak)
        let finished = Double(books.filter { ShelfFilter.finished.contains($0) }.count)
        let days = Double(stats.activeDays)
        let notes = Double(annotations.count)
        var index = 0
        func badge(_ id: String, _ title: String, _ icon: String, _ value: Double, _ goal: Double) -> Badge {
            defer { index += 1 }
            return Badge(id: id, title: title, icon: icon, color: StatsPalette.color(index), done: value >= goal, progress: min(value / goal, 1))
        }
        let list = [
            badge("h1", "初读 1 小时", "hourglass", hours, 1),
            badge("h10", "累计 10 小时", "clock.fill", hours, 10),
            badge("h100", "累计 100 小时", "crown.fill", hours, 100),
            badge("s3", "连读 3 天", "flame.fill", streak, 3),
            badge("s7", "连读 7 天", "flame.circle.fill", streak, 7),
            badge("s30", "连读 30 天", "sparkles", streak, 30),
            badge("f1", "读完 1 本", "checkmark.seal.fill", finished, 1),
            badge("f10", "读完 10 本", "books.vertical.fill", finished, 10),
            badge("d100", "读书 100 天", "calendar.badge.checkmark", days, 100),
            badge("n50", "笔记 50 条", "bookmark.fill", notes, 50),
        ]
        return list.filter(\.done) + list.filter { !$0.done }
    }

    private var achievementsCard: some View {
        let list = badges
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("阅读成就").font(.themed(.headline))
                Spacer()
                Text("已达成 \(list.filter(\.done).count)/\(list.count)").font(.themed(.caption).monospacedDigit()).foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(list) { item in
                        VStack(spacing: 6) {
                            ZStack {
                                Circle().stroke(item.color.opacity(0.16), lineWidth: 4)
                                Circle()
                                    .trim(from: 0, to: item.progress)
                                    .stroke(item.color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                                Image(systemName: item.icon)
                                    .font(.system(size: 19, weight: .semibold))
                                    .foregroundStyle(item.done ? AnyShapeStyle(item.color.gradient) : AnyShapeStyle(Color.secondary.opacity(0.45)))
                            }
                            .frame(width: 52, height: 52)
                            Text(item.title)
                                .font(.themed(.caption2).weight(item.done ? .semibold : .regular))
                                .foregroundStyle(item.done ? Color.primary : Color.secondary)
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(18)
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}


// MARK: - 配色

/// 统计页固定的多彩配色，不随主题变化
enum StatsPalette {
    private static func hex(_ value: UInt32) -> Color {
        Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    /// 今日卡片的渐变（每次打开统计页随机一套）
    static let heroes: [[Color]] = [
        [hex(0x5B6CF9), hex(0x9B5CF6)],   // 蓝紫
        [hex(0xFF7A59), hex(0xFF4F8B)],   // 珊瑚粉
        [hex(0x12B5A6), hex(0x2F80ED)],   // 青蓝
        [hex(0xF7971E), hex(0xF2552C)],   // 橙红
        [hex(0x11998E), hex(0x38C172)],   // 翠绿
        [hex(0xEC6EAD), hex(0x7B61FF)],   // 粉紫
        [hex(0x3A7BD5), hex(0x00D2FF)],   // 海蓝
        [hex(0xFC5C7D), hex(0x6A82FB)],   // 玫瑰蓝
        [hex(0xF857A6), hex(0xFF5858)],   // 莓红
        [hex(0x8E2DE2), hex(0x4A00E0)],   // 深紫
        [hex(0x00B09B), hex(0x96C93D)],   // 青柠
        [hex(0xFF9966), hex(0xFF5E62)],   // 蜜桃
        [hex(0x4568DC), hex(0xB06AB3)],   // 暮色
        [hex(0x1D976C), hex(0x1FB5C9)],   // 湖绿
        [hex(0xDA4453), hex(0x89216B)],   // 酒红
        [hex(0x2B5876), hex(0x4E4376)],   // 夜蓝
    ]

    /// 多本书、多段数据依次取色
    static let series: [Color] = [
        hex(0x5B7CFA), hex(0xFF8A4C), hex(0x2EC4B6), hex(0xF15BB5),
        hex(0xFFC43D), hex(0x9B5DE5), hex(0x06D6A0), hex(0xEF476F),
        hex(0x118AB2), hex(0xF77F00), hex(0x8AC926), hex(0xC77DFF),
        hex(0x00B4D8), hex(0xE76F51), hex(0x43AA8B), hex(0xFF70A6),
    ]

    static func color(_ index: Int) -> Color { series[((index % series.count) + series.count) % series.count] }

    static let read = hex(0x5B7CFA)
    static let listen = hex(0xFF9F43)

    /// 热力图 1~4 级
    static let heat: [Color] = [hex(0xB7EFC5), hex(0x6EDC9A), hex(0x2DB87A), hex(0x157A55)]

    /// 阅读时段按一天里的时间换色：清晨橙、上午黄、午间绿、下午青、晚上蓝、深夜紫
    static func hourColor(_ hour: Int) -> Color {
        switch hour {
        case 5..<9: return hex(0xFF9F43)
        case 9..<12: return hex(0xFFC43D)
        case 12..<14: return hex(0x06D6A0)
        case 14..<18: return hex(0x2EC4B6)
        case 18..<22: return hex(0x5B7CFA)
        default: return hex(0x9B5DE5)
        }
    }
}


// MARK: - 全部阅读记录（参照 主流阅读软件「阅读记录」）：玻璃长条、搜索、排序、多选删除

struct ReadRecordsView: View {
    @ObservedObject private var stats = ReadingStatsStore.shared
    /// 只在点按时读（开书取纸色等），不订阅变化（见 ReaderSettings.shared）
    private var settings: ReaderSettings { .shared }
    @Environment(\.colorScheme) private var colorScheme
    @Query private var allBooks: [Book]
    @ObservedObject private var privacy = PrivateShelf.shared
    private var books: [Book] { privacy.visible(allBooks) }
    @State private var query = ""
    @State private var sort: Sort = .time
    @State private var isSelecting = false
    @State private var selection: Set<UUID> = []
    @State private var pendingDelete: [UUID] = []
    @State private var confirmClear = false

    enum Sort: String, CaseIterable, Identifiable {
        case time = "时长", recent = "最近", name = "书名"
        var id: String { rawValue }
    }

    private var rows: [(book: Book, record: ReadingStatsStore.BookRecord)] {
        let records = stats.bookRecords()
        var list = books.compactMap { book in records[book.id].map { (book: book, record: $0) } }
            .filter { $0.record.total >= 1 }
        let text = query.trimmingCharacters(in: .whitespaces)
        if !text.isEmpty {
            list = list.filter { $0.book.title.localizedCaseInsensitiveContains(text) || $0.book.author.localizedCaseInsensitiveContains(text) }
        }
        switch sort {
        case .time: list.sort { $0.record.total > $1.record.total }
        case .recent: list.sort { ($0.record.last ?? .distantPast) > ($1.record.last ?? .distantPast) }
        case .name: list.sort { $0.book.title.localizedStandardCompare($1.book.title) == .orderedAscending }
        }
        return list
    }

    var body: some View {
        let list = rows
        ThemePageContainer(scope: .statistics) {
            ScrollView {
                LazyVStack(spacing: 10) {
                    summaryStrip
                    searchField
                    GlassSegmented(options: Sort.allCases.map { (value: $0, title: $0.rawValue) }, selection: $sort,
                                   icons: ["clock", "calendar", "textformat"])
                    if list.isEmpty {
                        Text(query.isEmpty ? "还没有阅读记录" : "没有找到匹配的书")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.top, 40)
                    }
                    ForEach(Array(list.enumerated()), id: \.element.book.id) { index, item in
                        SelectableRow(id: item.book.id, isSelecting: isSelecting, selection: $selection) {
                            row(item.book, item.record, index: index)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .glassPanel(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .contextMenu {
                            if !isSelecting {
                                Button("删除这本书的阅读记录", systemImage: "trash", role: .destructive) { pendingDelete = [item.book.id] }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, isSelecting ? 140 : 40)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
                .animation(.snappy, value: sort)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .navigationTitle("阅读记录")
        .navigationBarTitleDisplayMode(.inline)
        .hidesRootTabBar()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                SelectModeButton(isSelecting: $isSelecting, disabled: list.isEmpty) { selection.removeAll() }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isSelecting {
                BatchSelectionBar(selection: $selection, all: list.map(\.book.id), unit: "本", hint: "点书选择", actions: [
                    BatchAction(title: "删除记录", icon: "trash", destructive: true) {
                        pendingDelete = Array(selection.intersection(Set(list.map(\.book.id))))
                    },
                    BatchAction(title: "清空全部", icon: "trash.slash", destructive: true, alwaysEnabled: true) { confirmClear = true },
                ])
            }
        }
        .confirmationDialog(pendingDelete.count == 1 ? "删除这本书的阅读记录？" : "删除 \(pendingDelete.count) 本书的阅读记录？",
                            isPresented: Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                for id in pendingDelete { stats.forget(id) }
                selection.subtract(pendingDelete)
                pendingDelete = []
            }
        } message: {
            Text("只删除时长记录，书和笔记保留。总时长会随之减少。")
        }
        .confirmationDialog("清空全部阅读记录？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空", role: .destructive) {
                stats.clearAll()
                selection.removeAll()
                isSelecting = false
            }
        } message: {
            Text("所有统计、热力图和成就都会归零，无法恢复。书和笔记保留。")
        }
    }

    private var summaryStrip: some View {
        HStack(spacing: 0) {
            stripItem("累计", ReadingStatsStore.format(stats.totalSeconds), StatsPalette.color(0))
            Divider().frame(height: 36)
            stripItem("听书", ReadingStatsStore.format(stats.totalListenSeconds), StatsPalette.color(1))
            Divider().frame(height: 36)
            stripItem("读书天数", "\(stats.activeDays) 天", StatsPalette.color(2))
        }
        .padding(.vertical, 12)
        .glassPanel(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func stripItem(_ title: String, _ value: String, _ tint: Color) -> some View {
        VStack(spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(tint)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索书名或作者", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .glassPanel(in: Capsule())
    }

    private func row(_ book: Book, _ record: ReadingStatsStore.BookRecord, index: Int) -> some View {
        Button {
            AppRouter.shared.open(book, paperColor: settings.paperColor(for: colorScheme), fromCover: false)
        } label: {
            HStack(spacing: 12) {
                BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
                    .frame(width: 40, height: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(book.title).font(.subheadline.weight(.medium)).lineLimit(1)
                    HStack(spacing: 4) {
                        Text(ReadingStatsStore.format(record.total))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(StatsPalette.color(index))
                        Text("· 读过 \(record.days) 天").font(.caption).foregroundStyle(.secondary)
                        if record.listen > 0 {
                            Text("· 听 \(ReadingStatsStore.format(record.listen))").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                    if let last = record.last {
                        Text("最近 \(last.formatted(.dateTime.year().month().day())) · 进度 \(Int(min(max(book.progress, 0), 1) * 100))%")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
