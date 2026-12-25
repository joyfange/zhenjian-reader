import SwiftUI
import UIKit
import SwiftData
import Charts

/// 阅读统计（参考 主流阅读软件 的今日卡片 + 概览网格 + 热力图，主流阅读软件 的时间范围切换 + 排行）。
/// v0.64.0（规格 E）：顶部今日 / 本周 / 本月三张玻璃数字卡 + 每日目标达成环；热力图可切近 12 周 / 全年；
/// 加了阅读速度趋势和可分享的月度 / 年度报告图；图表改用主题强调色（降饱和的深浅），不再是一套固定的多彩配色；
/// 没有数据时显示引导而不是空图表；数字一律等宽
struct StatsView: View {
    @ObservedObject private var stats = ReadingStatsStore.shared
    /// 只在点按时读（开书取纸色等），不订阅变化（见 ReaderSettings.shared）
    private var settings: ReaderSettings { .shared }
    @Environment(\.colorScheme) private var colorScheme

    @State private var showRecords = false
    @State private var showReport = false
    /// 热力图范围：12 = 近 12 周，53 = 全年
    @AppStorage("stats.heatWeeks") private var heatWeeks = 12
    /// 成就按全部的书算（锁上私密书架不会让成就消失）；列书名的地方用 bookMap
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

    /// 书名、封面出现的地方（读了哪些书、某天读了什么）：v0.64.0 起私密书一律不列（解锁了也不列，私密书只在书架「私密」页签里）。
    /// 时长总数照算（只是数字，不露书名）
    private var bookMap: [UUID: Book] {
        Dictionary(books.filter { !privacy.masks($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// 主题强调色（经典主题是系统强调色）：v0.64.1 起只用在热力图（统计页的视觉锚点）和引导图标上；
    /// 其他图表、数字卡按含义用 StatsTone 里一组低饱和的颜色，不再整页都是主题色
    private var accent: Color { Color.accentColor }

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
                    topSection
                    periodSection(stats.summary(from: range.start, to: range.end))
                    achievementsCard
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 100)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            // v0.64.0（B）：标题在导航栏左侧，和书架 / 笔记 / 我的同一套位置和字号；右边是分享阅读报告
            .rootPageTitle("统计")
            .rootPageTrailingCircles {
                Button { showReport = true } label: {
                    HeaderCircleIcon(symbol: "square.and.arrow.up", glass: HeaderGlass.available)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("分享阅读报告")
            }
            .sheet(isPresented: $showReport) {
                ReadingReportSheet()
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
            .navigationDestination(isPresented: $showRecords) { ReadRecordsView() }
            .animation(.easeInOut(duration: 0.25), value: period)
        } }
    }

    /// 顶部：累计、（没有记录时的）引导、今日 / 本周 / 本月、每日目标、热力图（拆开写，免得一个 VStack 里视图太多）
    private var topSection: some View {
        VStack(spacing: 16) {
            header
            if stats.totalSeconds == 0 { emptyGuide }
            numberCards
            goalCard
            heatmapCard
        }
    }

    /// 跟着「本周 / 本月 / 今年 / 全部」变的几张卡
    private func periodSection(_ summary: ReadingStatsStore.Summary) -> some View {
        VStack(spacing: 16) {
            periodPicker
            overviewGrid(summary)
            trendCard
            speedCard
            if summary.hours.contains(where: { $0 > 0 }) { hoursCard(summary) }
            booksCard(summary)
        }
    }

    // MARK: 标题

    private var header: some View {
        Text("累计 \(ReadingStatsStore.format(stats.totalSeconds)) · 每一页，都算数")
            .font(.themed(.subheadline))
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
            .padding(.horizontal, 4)
    }

    /// 还没有任何阅读记录：告诉用户怎么开始，而不是一页空图表
    private var emptyGuide: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 4) {
                Text("还没有阅读记录").font(.themed(.headline))
                Text("打开一本书读上几分钟，这里就会出现你的热力图、连续阅读天数、阅读时段和阅读速度。听书的时长也算。")
                    .font(.themed(.subheadline))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    // MARK: 今日 / 本周 / 本月

    private var numberCards: some View {
        let today = calendar.startOfDay(for: Date())
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let monthStart = calendar.dateInterval(of: .month, for: today)?.start ?? today
        return HStack(spacing: 10) {
            StatsNumberCard(title: "今日", seconds: stats.todaySeconds, tint: StatsTone.read)
            StatsNumberCard(title: "本周", seconds: stats.summary(from: weekStart, to: today).total, tint: StatsTone.days)
            StatsNumberCard(title: "本月", seconds: stats.summary(from: monthStart, to: today).total, tint: StatsTone.average)
        }
    }

    // MARK: 每日目标

    private var goalCard: some View {
        let today = stats.todaySeconds
        let goal = max(dailyGoal, 1) * 60
        let ratio = min(Double(today) / Double(goal), 1)
        return HStack(spacing: 18) {
            StatsGoalRing(ratio: ratio, tint: StatsTone.goal)
                .frame(width: 84, height: 84)
            VStack(alignment: .leading, spacing: 6) {
                Text(today >= goal ? "今日目标已完成" : "距离今日目标还差 \(max(0, (goal - today + 59) / 60)) 分钟")
                    .font(.themed(.subheadline).weight(.semibold))
                    .monospacedDigit()
                Text("连续阅读 \(stats.streak) 天 · 最长 \(stats.longestStreak) 天")
                    .font(.themed(.caption))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                // 用 App 自己的弹出菜单：iOS 26 的系统 Menu 放在滚动页里，滚动时按钮会和卡片错位
                PopoverMenu(items: [15, 30, 45, 60, 90, 120].map { minutes in
                    PopoverMenuItem(title: "\(minutes) 分钟", checked: minutes == dailyGoal) { dailyGoal = minutes }
                }) {
                    Label("每日目标 \(dailyGoal) 分钟", systemImage: "target")
                        .font(.themed(.caption).weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(StatsTone.goal.opacity(0.14), in: Capsule())
                        .expandedHitArea(vertical: 8)
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18)
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var periodPicker: some View {
        GlassSegmented(options: Period.allCases.map { (value: $0, title: $0.rawValue) }, selection: $period)
    }

    // MARK: 概览

    private func overviewGrid(_ summary: ReadingStatsStore.Summary) -> some View {
        let dayCount = max(1, (calendar.dateComponents([.day], from: range.start, to: range.end).day ?? 0) + 1)
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                metric("阅读时长", ReadingStatsStore.format(summary.total), tint: StatsTone.read,
                       detail: compareText(summary.total) ?? (summary.listen > 0 ? "含听书 \(ReadingStatsStore.format(summary.listen))" : nil))
                Divider().frame(height: 44)
                metric("阅读天数", "\(summary.activeDays) 天", tint: StatsTone.days, detail: "共 \(dayCount) 天")
            }
            Divider().padding(.horizontal, 14)
            HStack(spacing: 0) {
                metric("日均阅读", ReadingStatsStore.format(summary.total / dayCount), tint: StatsTone.average, detail: nil)
                Divider().frame(height: 44)
                metric("连续阅读", "\(stats.streak) 天", tint: StatsTone.streak, detail: "最长 \(stats.longestStreak) 天")
            }
        }
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func metric(_ title: String, _ value: String, tint: Color, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Capsule().fill(tint).frame(width: 4, height: 12)
                Text(title).font(.themed(.caption)).foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(detail ?? " ")
                .font(.themed(.caption2).monospacedDigit())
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
                        .background(StatsTone.read.opacity(0.14), in: Capsule())
                }
            }
            if data.bars.allSatisfy({ $0.minutes <= 0 }) {
                // 这段时间没有记录：不画一张空图表
                StatsEmptyHint(text: "这段时间还没有阅读记录，打开一本书开始吧。", icon: "book.closed")
                    .frame(height: 120)
            } else {
                trendChart(data)
            }
        }
        .padding(18)
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func trendChart(_ data: (bars: [Bar], unit: Calendar.Component)) -> some View {
            Chart(data.bars) { bar in
                BarMark(x: .value("日期", bar.date, unit: data.unit), y: .value("分钟", bar.minutes))
                    .foregroundStyle(by: .value("类型", bar.kind))
                    .cornerRadius(4)
                    .opacity(selectedBar == nil || calendar.isDate(bar.date, equalTo: selectedBar!, toGranularity: data.unit) ? 1 : 0.35)
            }
            .chartForegroundStyleScale(["阅读": StatsTone.read, "听书": StatsTone.listen])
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
                    AxisValueLabel { if let minutes = value.as(Double.self) { Text("\(Int(minutes))").monospacedDigit() } }
                }
            }
            .frame(height: 190)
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
                Text("你最常在\(label)阅读（\(peak):00 左右）").font(.themed(.caption).monospacedDigit()).foregroundStyle(.secondary)
            }
            Chart(Array(summary.hours.enumerated()), id: \.offset) { item in
                BarMark(x: .value("时", item.offset), y: .value("分钟", Double(item.element) / 60))
                    .foregroundStyle(StatsTone.hour(item.offset).opacity(item.offset == peak ? 1 : 0.5))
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

    /// 热力图（GitHub 式，统计页的视觉锚点）：近 12 周铺满卡片宽度；全年 53 周格子固定大小、横向滑动，打开时停在最近一周
    private var heatmapCard: some View {
        let weeks = heatWeeks >= 53 ? 53 : 12
        let today = calendar.startOfDay(for: Date())
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let start = calendar.date(byAdding: .day, value: -7 * (weeks - 1), to: thisWeek) ?? today
        let periodDays = heatDays(from: start, to: today)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("阅读热力图").font(.themed(.headline))
                Spacer()
                PopoverMenu(items: [
                    PopoverMenuItem(title: "近 12 周", checked: weeks == 12) { heatWeeks = 12 },
                    PopoverMenuItem(title: "近一年（53 周）", checked: weeks == 53) { heatWeeks = 53 },
                ]) {
                    HStack(spacing: 3) {
                        Text(weeks == 53 ? "近一年" : "近 12 周")
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
                    }
                    .font(.themed(.caption).weight(.medium))
                    .foregroundStyle(.secondary)
                    .expandedHitArea(horizontal: 8, vertical: 12)
                }
            }
            Text("这段时间读了 \(periodDays) 天 · 连续 \(stats.streak) 天 · 最长连续 \(stats.longestStreak) 天")
                .font(.themed(.caption).monospacedDigit())
                .foregroundStyle(.secondary)
            if weeks > 12 {
                ScrollView(.horizontal, showsIndicators: false) {
                    heatGrid(weeks: weeks, start: start, today: today, cell: 12)
                }
                .defaultScrollAnchor(.trailing)
            } else {
                heatGrid(weeks: weeks, start: start, today: today, cell: nil)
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

    /// 热力图范围里读过（≥1 分钟）的天数
    private func heatDays(from start: Date, to end: Date) -> Int {
        let startKey = ReadingStatsStore.key(start)
        let endKey = ReadingStatsStore.key(end)
        return stats.days.filter { $0.key >= startKey && $0.key <= endKey && $0.value.total >= 60 }.count
    }

    /// cell 为 nil：列宽平分卡片宽度（近 12 周）；有值：每格固定大小（全年，放在横向滚动里）
    private func heatGrid(weeks: Int, start: Date, today: Date, cell: CGFloat?) -> some View {
        HStack(alignment: .top, spacing: cell == nil ? 4 : 3) {
            ForEach(0..<weeks, id: \.self) { week in
                heatColumn(week: week, start: start, today: today, cell: cell)
            }
        }
    }

    private func heatColumn(week: Int, start: Date, today: Date, cell: CGFloat?) -> some View {
        let weekStart = calendar.date(byAdding: .day, value: week * 7, to: start) ?? today
        return VStack(spacing: 3) {
            Text(monthLabel(weekStart, previous: week == 0 ? nil : calendar.date(byAdding: .day, value: -7, to: weekStart)))
                .font(.system(size: 8).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(height: 12)
                .fixedSize()
            ForEach(0..<7, id: \.self) { day in
                heatCell(calendar.date(byAdding: .day, value: day, to: weekStart) ?? today, today: today, cell: cell)
            }
        }
        .frame(width: cell)
        .frame(maxWidth: cell == nil ? CGFloat.infinity : nil)
    }

    private func heatCell(_ date: Date, today: Date, cell: CGFloat?) -> some View {
        let selected = selectedDay.map { calendar.isDate($0, inSameDayAs: date) } ?? false
        return RoundedRectangle(cornerRadius: 3)
            .fill(date > today ? Color.clear : color(level: level(stats.seconds(on: date))))
            .aspectRatio(1, contentMode: .fit)
            .frame(width: cell, height: cell)
            .overlay {
                if selected { RoundedRectangle(cornerRadius: 3).stroke(Color.primary, lineWidth: 1.5) }
            }
            .onTapGesture {
                guard date <= today else { return }
                withAnimation(.easeOut(duration: 0.2)) { selectedDay = selected ? nil : date }
            }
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

    /// 0 级灰；1～4 级主题强调色由浅到深（降饱和的同一色系）
    private func color(level: Int) -> Color {
        let shades: [Double] = [0.22, 0.42, 0.65, 0.9]
        return level == 0 ? Color.secondary.opacity(0.14) : accent.opacity(shades[min(level, 4) - 1])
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
                    let slices = top.enumerated().map { (seconds: $0.element.seconds, color: shade($0.offset)) }
                        + (rest > 0 ? [(seconds: rest, color: Color.gray.opacity(0.4))] : [])
                    HStack(spacing: 16) {
                        Chart(Array(slices.enumerated()), id: \.offset) { item in
                            SectorMark(angle: .value("时长", item.element.seconds), innerRadius: .ratio(0.64), angularInset: 1.5)
                                .cornerRadius(3)
                                .foregroundStyle(item.element.color)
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
                                    Circle().fill(shade(index)).frame(width: 7, height: 7)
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
                                            .fill(shade(index))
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

    /// 排行第 index 名的颜色（v0.64.1：五本书五种低饱和色，环形图一眼分得清；以前是主题色由深到浅）
    private func shade(_ index: Int) -> Color {
        StatsTone.books[min(max(index, 0), StatsTone.books.count - 1)]
    }

    // MARK: 阅读速度

    /// 每周的阅读速度（字 / 分钟，近 8 周）：只算阅读页上往后翻过的页（v0.64.0 开始记录）
    private var speedCard: some View {
        let today = calendar.startOfDay(for: Date())
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let points: [StatsSpeedPoint] = (0..<8).reversed().compactMap { back in
            guard let start = calendar.date(byAdding: .day, value: -7 * back, to: thisWeek),
                  let end = calendar.date(byAdding: .day, value: 6, to: start),
                  let value = stats.speed(from: start, to: min(end, today)) else { return nil }
            return StatsSpeedPoint(week: start, value: value)
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("阅读速度").font(.themed(.headline))
                    Text("单位：字 / 分钟，按周").font(.themed(.caption2)).foregroundStyle(.secondary)
                }
                Spacer()
                if let last = points.last {
                    Text(speedSummary(points, last: last))
                        .font(.themed(.caption).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            if points.count < 2 {
                StatsEmptyHint(text: points.isEmpty
                               ? "在阅读页翻页读上一阵，这里会画出每周的阅读速度。从这个版本开始记录，听书和跳转不算。"
                               : "再读一周就能看到速度的变化。",
                               icon: "speedometer")
                    .frame(height: 96)
            } else {
                StatsSpeedChart(points: points, tint: StatsTone.speed)
                    .frame(height: 150)
            }
        }
        .padding(18)
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func speedSummary(_ points: [StatsSpeedPoint], last: StatsSpeedPoint) -> String {
        let text = "最近 \(Int(last.value.rounded())) 字/分"
        guard points.count >= 2 else { return text }
        let previous = points[points.count - 2].value
        guard previous > 0 else { return text }
        let change = Int(((last.value - previous) / previous * 100).rounded())
        return text + (change >= 0 ? " · +\(change)%" : " · \(change)%")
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
        // 成就按类别上色（时长 / 连读 / 读完 / 天数 / 笔记），和上面卡片里同一含义的颜色一致
        func badge(_ id: String, _ title: String, _ icon: String, _ value: Double, _ goal: Double, _ color: Color) -> Badge {
            Badge(id: id, title: title, icon: icon, color: color, done: value >= goal, progress: min(value / goal, 1))
        }
        let list = [
            badge("h1", "初读 1 小时", "hourglass", hours, 1, StatsTone.read),
            badge("h10", "累计 10 小时", "clock.fill", hours, 10, StatsTone.read),
            badge("h100", "累计 100 小时", "crown.fill", hours, 100, StatsTone.read),
            badge("s3", "连读 3 天", "flame.fill", streak, 3, StatsTone.streak),
            badge("s7", "连读 7 天", "flame.circle.fill", streak, 7, StatsTone.streak),
            badge("s30", "连读 30 天", "sparkles", streak, 30, StatsTone.streak),
            badge("f1", "读完 1 本", "checkmark.seal.fill", finished, 1, StatsTone.goal),
            badge("f10", "读完 10 本", "books.vertical.fill", finished, 10, StatsTone.goal),
            badge("d100", "读书 100 天", "calendar.badge.checkmark", days, 100, StatsTone.days),
            badge("n50", "笔记 50 条", "bookmark.fill", notes, 50, StatsTone.speed),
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


// MARK: - 统计页的小部件（v0.64.0）

/// 今日 / 本周 / 本月的玻璃数字卡：不到 1 小时写分钟，满 1 小时写小时（一位小数），数字等宽不跳
struct StatsNumberCard: View {
    let title: String
    let seconds: Int
    let tint: Color

    private var parts: (value: String, unit: String) {
        let minutes = seconds / 60
        if minutes < 60 { return ("\(minutes)", "分钟") }
        return (String(format: "%.1f", Double(minutes) / 60), "小时")
    }

    var body: some View {
        let shown = parts
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Capsule().fill(tint).frame(width: 3, height: 10)
                Text(title).font(.themed(.caption)).foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(shown.value)
                    .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                Text(shown.unit).font(.themed(.caption2)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// 每日目标达成环
struct StatsGoalRing: View {
    let ratio: Double
    let tint: Color

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.16), lineWidth: 9)
            Circle()
                .trim(from: 0, to: min(max(ratio, 0), 1))
                .stroke(tint, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text("\(Int((min(max(ratio, 0), 1) * 100).rounded()))")
                    .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                Text("%").font(.themed(.caption2)).foregroundStyle(.secondary)
            }
        }
        .animation(.easeOut(duration: 0.6), value: ratio)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("今日目标完成 \(Int((min(max(ratio, 0), 1) * 100).rounded()))%")
    }
}

/// 图表没有数据时的引导（代替空图表）
struct StatsEmptyHint: View {
    let text: String
    let icon: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 22))
                .foregroundStyle(.tertiary)
            Text(text)
                .font(.themed(.caption))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

struct StatsSpeedPoint: Identifiable {
    var id: Date { week }
    let week: Date
    let value: Double
}

/// 阅读速度折线（按周）
struct StatsSpeedChart: View {
    let points: [StatsSpeedPoint]
    let tint: Color

    var body: some View {
        Chart(points) { point in
            LineMark(x: .value("周", point.week, unit: .weekOfYear), y: .value("字/分钟", point.value))
                .foregroundStyle(tint.opacity(0.85))
                .interpolationMethod(.monotone)
            PointMark(x: .value("周", point.week, unit: .weekOfYear), y: .value("字/分钟", point.value))
                .foregroundStyle(tint)
                .symbolSize(28)
        }
        .chartXAxis {
            AxisMarks(values: points.map(\.week)) { value in
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text("\(Calendar.current.component(.month, from: date))/\(Calendar.current.component(.day, from: date))")
                            .monospacedDigit()
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3]))
                AxisValueLabel { if let speed = value.as(Double.self) { Text("\(Int(speed))").monospacedDigit() } }
            }
        }
    }
}

// MARK: - 配色

/// 统计页按含义分的一组颜色（v0.64.1，用户：「统计界面颜色太单一了全是主题色」）。
/// 都是降了饱和度的中间色，深色模式各自提亮一档；同一含义全页同一个颜色（阅读时长 = 雾蓝、天数 = 豆沙玫瑰、
/// 日均 = 琥珀、连读 = 赭石、听书 = 青、速度 / 笔记 = 藕紫、目标 / 读完 = 苔绿）。热力图仍用主题强调色
enum StatsTone {
    private static func tone(_ light: UInt32, _ dark: UInt32) -> Color {
        func make(_ value: UInt32) -> UIColor {
            UIColor(red: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                    blue: CGFloat(value & 0xFF) / 255, alpha: 1)
        }
        let lightColor = make(light), darkColor = make(dark)
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? darkColor : lightColor })
    }

    static let read = tone(0x5B7DB1, 0x86A6DA)
    static let listen = tone(0x4E9A93, 0x72BFB6)
    static let days = tone(0xB0708A, 0xD394AC)
    static let average = tone(0xC28F45, 0xDEAE68)
    static let streak = tone(0xC06C52, 0xDD8E74)
    static let speed = tone(0x8869A8, 0xAA8DCB)
    static let goal = tone(0x5E9474, 0x82B898)
    /// 深夜
    static let night = tone(0x5D6499, 0x8E95CB)

    /// 「读了哪些书」前五名
    static let books: [Color] = [read, average, goal, speed, streak]

    /// 阅读时段按一天里的时间上色：清晨上午琥珀、白天雾蓝、晚上藕紫、深夜靛蓝
    static func hour(_ hour: Int) -> Color {
        switch hour {
        case 5..<12: return average
        case 12..<18: return read
        case 18..<22: return speed
        default: return night
        }
    }
}

/// 阅读记录页的多彩配色（统计页本身用 StatsTone）
enum StatsPalette {
    private static func hex(_ value: UInt32) -> Color {
        Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    /// 多本书、多段数据依次取色
    static let series: [Color] = [
        hex(0x5B7CFA), hex(0xFF8A4C), hex(0x2EC4B6), hex(0xF15BB5),
        hex(0xFFC43D), hex(0x9B5DE5), hex(0x06D6A0), hex(0xEF476F),
        hex(0x118AB2), hex(0xF77F00), hex(0x8AC926), hex(0xC77DFF),
        hex(0x00B4D8), hex(0xE76F51), hex(0x43AA8B), hex(0xFF70A6),
    ]

    static func color(_ index: Int) -> Color { series[((index % series.count) + series.count) % series.count] }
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
