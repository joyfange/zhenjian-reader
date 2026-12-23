import SwiftUI
import UIKit

// MARK: - 页眉页脚（主流阅读软件 + 主流阅读软件-ri + 主流阅读软件 合并）
//
// 主流阅读软件：页眉 / 页脚各左中右三格，每格一种内容；分隔线；页眉页脚边距；文字颜色。
// 主流阅读软件-ri：章节首页与正文页分别设置；时间（含秒）、自定义日期格式、电量图标（含 / 不含数字）、
//            进度条、阅读时长、剩余时间、自定义文本；组件可用正文字体。
// 主流阅读软件：一格可以放多项、用分隔点隔开；字号 8–16、字重、颜色（跟随正文 / 自定义）、不透明度；
//        页眉页脚到屏幕边的距离、左右边距；章节首页不显示页眉；预设导入导出。
// 没有搬：主流阅读软件-ri 的「自由拖动摆放」——主流阅读软件 已经改回「格子」，因为自由摆放的组件会压到正文上，
//        滚动翻页时也没法留出位置；「状态栏显示时隐藏页眉」——本应用阅读时状态栏一直隐藏。

enum ReaderTipKind: String, Codable, CaseIterable, Identifiable {
    case none
    case chapterTitle, chapterShort, bookName
    case time, time12, timeSeconds, date, customDate, weekday, dateTime
    case battery, batteryIcon, batteryIconOnly, timeBattery
    case page, pageText, chapterProgress, totalProgress, pageProgress, progressBar
    case chapterIndex, chapterIndexShort
    case readingTime, remainingTime
    case customText

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "不显示"
        case .chapterTitle: return "章节名"
        case .chapterShort: return "章节名（简短）"
        case .bookName: return "书名"
        case .time: return "时间（24 小时）"
        case .time12: return "时间（12 小时）"
        case .timeSeconds: return "时间（含秒）"
        case .date: return "日期"
        case .customDate: return "自定义日期格式"
        case .weekday: return "星期"
        case .dateTime: return "日期 + 时间"
        case .battery: return "电量（数字）"
        case .batteryIcon: return "电量图标 + 数字"
        case .batteryIconOnly: return "电量图标"
        case .timeBattery: return "时间 + 电量"
        case .page: return "页码（3/20）"
        case .pageText: return "页码（第 3 页/共 20 页）"
        case .chapterProgress: return "本章进度"
        case .totalProgress: return "全书进度"
        case .pageProgress: return "页码 + 全书进度"
        case .progressBar: return "进度条"
        case .chapterIndex: return "章节（第 5 章/共 100 章）"
        case .chapterIndexShort: return "章节（5/100）"
        case .readingTime: return "本次阅读时长"
        case .remainingTime: return "本章剩余时间"
        case .customText: return "自定义文字"
        }
    }

    /// 选择内容页的分组（顺序同 主流阅读软件-ri）
    static let groups: [(String, [ReaderTipKind])] = [
        ("基础", [.chapterTitle, .chapterShort, .bookName]),
        ("进度", [.page, .pageText, .chapterProgress, .totalProgress, .pageProgress, .progressBar]),
        ("章节", [.chapterIndex, .chapterIndexShort]),
        ("时间", [.time, .time12, .timeSeconds, .date, .customDate, .weekday, .dateTime]),
        ("电量", [.battery, .batteryIcon, .batteryIconOnly, .timeBattery]),
        ("统计", [.readingTime, .remainingTime]),
        ("其他", [.customText])
    ]
}

/// 一格里的内容：可以多项，按顺序并排
typealias ReaderTipSlot = [ReaderTipKind]

struct ReaderTipBar: Codable, Equatable {
    var left: ReaderTipSlot
    var center: ReaderTipSlot
    var right: ReaderTipSlot

    init(left: ReaderTipSlot, center: ReaderTipSlot, right: ReaderTipSlot) {
        self.left = left
        self.center = center
        self.right = right
    }

    private enum CodingKeys: String, CodingKey { case left, center, right }

    /// 兼容 v0.26：那时每格只有一项
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func slot(_ key: CodingKeys) -> ReaderTipSlot {
            if let many = try? c.decode([ReaderTipKind].self, forKey: key) { return many.filter { $0 != .none } }
            if let one = try? c.decode(ReaderTipKind.self, forKey: key) { return one == .none ? [] : [one] }
            return []
        }
        left = slot(.left)
        center = slot(.center)
        right = slot(.right)
    }

    var isEmpty: Bool { left.isEmpty && center.isEmpty && right.isEmpty }
    var allKinds: [ReaderTipKind] { left + center + right }
}

enum ReaderTipSeparator: String, Codable, CaseIterable, Identifiable {
    case dot, bar, space
    var id: String { rawValue }
    var title: String {
        switch self {
        case .dot: return "圆点 ·"
        case .bar: return "竖线 |"
        case .space: return "空格"
        }
    }
    var text: String {
        switch self {
        case .dot: return "  ·  "
        case .bar: return "  |  "
        case .space: return "   "
        }
    }
}

enum ReaderTipWeight: String, Codable, CaseIterable, Identifiable {
    case light, regular, medium, semibold, bold
    var id: String { rawValue }
    var title: String {
        switch self {
        case .light: return "细"
        case .regular: return "常规"
        case .medium: return "中等"
        case .semibold: return "半粗"
        case .bold: return "粗"
        }
    }
    var uiWeight: UIFont.Weight {
        switch self {
        case .light: return .light
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        }
    }
}

struct ReaderTipConfig: Codable, Equatable {
    var header = ReaderTipBar(left: [.chapterTitle], center: [], right: [])
    var footer = ReaderTipBar(left: [.timeBattery], center: [], right: [.pageProgress])
    /// 章节首页单独设置（主流阅读软件-ri 的「章节首页 / 正文页」、主流阅读软件 的 chapterOpeningFields）
    var separateChapterStart = false
    var startHeader = ReaderTipBar(left: [], center: [], right: [])
    var startFooter = ReaderTipBar(left: [], center: [.page], right: [])
    /// 文字大小（pt）
    var fontSize: Double = 11.5
    var weight: ReaderTipWeight = .regular
    /// 用阅读正文的字体
    var followsBodyFont = false
    /// 颜色深浅：文字颜色的不透明度
    var opacity: Double = 0.5
    var usesCustomColor = false
    var customColor = RGBAColor(red: 0.55, green: 0.45, blue: 0.35)
    var separator: ReaderTipSeparator = .space
    var headerLine = false
    var footerLine = false
    /// 章节第一页不显示页眉（没有单独设置章节首页时）
    var hideHeaderOnChapterStart = false
    /// 页脚上方显示全书进度细条
    var footerProgressBar = false
    /// 页眉离屏幕顶部、页脚离屏幕底部再多留的距离
    var headerEdge: Double = 0
    var footerEdge: Double = 0
    /// 页眉页脚左右再往里收的距离
    var sideInset: Double = 0
    /// 页眉、页脚四边边距（参照 主流阅读软件「页眉页脚边距」）：左右相对正文边缘，负数往屏幕边靠；
    /// 页眉上边距 = 离屏幕顶部再多留的距离（负数进安全区），页眉下边距 = 与正文的距离；页脚同理
    var headerTop: Double = 0
    var headerBottom: Double = 0
    var headerLeft: Double = 0
    var headerRight: Double = 0
    var footerTop: Double = 0
    var footerBottom: Double = 0
    var footerLeft: Double = 0
    var footerRight: Double = 0
    var customText = ""
    var customDateFormat = "yyyy-MM-dd"

    static let standard = ReaderTipConfig()
    static let fontRange: ClosedRange<Double> = 8...16
    /// 离屏幕边（可负，进安全区）、与正文之间、左右的边距范围
    static let outerRange: ClosedRange<Double> = -30...60
    static let innerRange: ClosedRange<Double> = 0...60
    static let sideRange: ClosedRange<Double> = -30...60

    static func clamp(_ value: Double, _ range: ClosedRange<Double>) -> CGFloat {
        CGFloat(min(max(value, range.lowerBound), range.upperBound))
    }

    init() {}

    /// 缺少的字段用默认值（旧设置照常读出，以后加新选项也不会读不出来）
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ReaderTipConfig()
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        header = value(.header, d.header)
        footer = value(.footer, d.footer)
        separateChapterStart = value(.separateChapterStart, d.separateChapterStart)
        startHeader = value(.startHeader, d.startHeader)
        startFooter = value(.startFooter, d.startFooter)
        fontSize = value(.fontSize, d.fontSize)
        weight = value(.weight, d.weight)
        followsBodyFont = value(.followsBodyFont, d.followsBodyFont)
        opacity = value(.opacity, d.opacity)
        usesCustomColor = value(.usesCustomColor, d.usesCustomColor)
        customColor = value(.customColor, d.customColor)
        separator = value(.separator, d.separator)
        headerLine = value(.headerLine, d.headerLine)
        footerLine = value(.footerLine, d.footerLine)
        hideHeaderOnChapterStart = value(.hideHeaderOnChapterStart, d.hideHeaderOnChapterStart)
        footerProgressBar = value(.footerProgressBar, d.footerProgressBar)
        headerEdge = value(.headerEdge, d.headerEdge)
        footerEdge = value(.footerEdge, d.footerEdge)
        sideInset = value(.sideInset, d.sideInset)
        // 旧版只有「离顶部 / 离底部 / 左右缩进」：没存过四边边距时从旧值换算
        headerTop = value(.headerTop, headerEdge)
        headerBottom = value(.headerBottom, d.headerBottom)
        headerLeft = value(.headerLeft, sideInset)
        headerRight = value(.headerRight, sideInset)
        footerTop = value(.footerTop, d.footerTop)
        footerBottom = value(.footerBottom, footerEdge)
        footerLeft = value(.footerLeft, sideInset)
        footerRight = value(.footerRight, sideInset)
        customText = value(.customText, d.customText)
        customDateFormat = value(.customDateFormat, d.customDateFormat)
    }

    struct Preset: Identifiable {
        let id: String
        let name: String
        let header: ReaderTipBar
        let footer: ReaderTipBar
        var headerLine = false
        var footerLine = false
        var progressBar = false
    }

    static let presets: [Preset] = [
        Preset(id: "classic", name: "经典",
               header: ReaderTipBar(left: [.chapterTitle], center: [], right: []),
               footer: ReaderTipBar(left: [.timeBattery], center: [], right: [.pageProgress])),
        Preset(id: "simple", name: "简洁",
               header: ReaderTipBar(left: [], center: [.chapterShort], right: []),
               footer: ReaderTipBar(left: [], center: [.page], right: [])),
        Preset(id: "book", name: "书本",
               header: ReaderTipBar(left: [.bookName], center: [], right: [.chapterShort]),
               footer: ReaderTipBar(left: [.time], center: [.page], right: [.batteryIcon]),
               headerLine: true, footerLine: true),
        Preset(id: "detail", name: "详细",
               header: ReaderTipBar(left: [.chapterTitle], center: [], right: [.chapterIndexShort]),
               footer: ReaderTipBar(left: [.time, .batteryIcon], center: [.readingTime], right: [.page, .totalProgress]),
               progressBar: true)
    ]

    mutating func apply(_ preset: Preset) {
        header = preset.header
        footer = preset.footer
        headerLine = preset.headerLine
        footerLine = preset.footerLine
        footerProgressBar = preset.progressBar
    }

    /// 这一页用哪套页眉 / 页脚
    func bars(chapterStart: Bool) -> (header: ReaderTipBar?, footer: ReaderTipBar) {
        if chapterStart, separateChapterStart { return (startHeader, startFooter) }
        if chapterStart, hideHeaderOnChapterStart { return (nil, footer) }
        return (header, footer)
    }

    private var allKinds: [ReaderTipKind] {
        header.allKinds + footer.allKinds + (separateChapterStart ? startHeader.allKinds + startFooter.allKinds : [])
    }
    var usesCustomText: Bool { allKinds.contains(.customText) }
    var usesCustomDate: Bool { allKinds.contains(.customDate) }

    /// 文字一行的高度（页眉页脚区域按它留位置）
    var lineHeight: CGFloat { ceil(CGFloat(min(max(fontSize, Self.fontRange.lowerBound), Self.fontRange.upperBound)) * 1.35) }

    func font(bodyFontName: String?) -> UIFont {
        let size = CGFloat(min(max(fontSize, Self.fontRange.lowerBound), Self.fontRange.upperBound))
        if followsBodyFont, let name = bodyFontName, let custom = UIFont(name: name, size: size) {
            return custom
        }
        return UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight.uiWeight)
    }

    func textColor(base: UIColor) -> UIColor {
        (usesCustomColor ? customColor.uiColor : base).withAlphaComponent(min(max(opacity, 0.1), 1))
    }
}

/// 一页上页眉页脚要用的数据
struct ReaderTipValues {
    var bookTitle = ""
    var chapterTitle = ""
    var page = 1
    var pageCount = 1
    var chapterNumber = 1
    var chapterCount = 1
    var totalProgress: Double = 0
    var sessionStart = Date()
    /// 这次阅读平均每页用的秒数；翻页太少时为 nil
    var secondsPerPage: Double?
    /// 阅读正文的字体（「使用正文字体」时用）
    var bodyFontName: String?
    var isChapterStart: Bool { page <= 1 }

    static let sample = ReaderTipValues(bookTitle: "枕上诗书", chapterTitle: "第十二章 雨来佳", page: 3, pageCount: 20,
                                        chapterNumber: 12, chapterCount: 100, totalProgress: 0.123,
                                        sessionStart: Date().addingTimeInterval(-25 * 60), secondsPerPage: 40)
}

enum ReaderTipFormatter {
    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = format
        return formatter
    }

    private static let time24 = formatter("HH:mm")
    private static let time12 = formatter("a h:mm")
    private static let timeSeconds = formatter("HH:mm:ss")
    private static let date = formatter("M月d日")
    private static let weekday = formatter("EEE")
    private static var customCache: (String, DateFormatter)?

    private static let chapterPrefix = try? NSRegularExpression(
        pattern: #"^\s*第\s*[0-9０-９零〇一二三四五六七八九十百千万两]+\s*[章节回卷集部篇话]\s*[:：、.．]?\s*"#)

    static func batteryLevel() -> Int? {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        return level >= 0 ? Int((level * 100).rounded()) : nil
    }

    static func shortChapter(_ title: String) -> String {
        guard let regex = chapterPrefix else { return title }
        let range = NSRange(location: 0, length: (title as NSString).length)
        let stripped = regex.stringByReplacingMatches(in: title, range: range, withTemplate: "")
            .trimmingCharacters(in: .whitespaces)
        return stripped.isEmpty ? title : stripped
    }

    private static func percent(_ value: Double) -> String {
        String(format: "%.1f%%", min(max(value, 0), 1) * 100)
    }

    private static func customDate(_ format: String, _ now: Date) -> String {
        let pattern = format.trimmingCharacters(in: .whitespaces).isEmpty ? "yyyy-MM-dd" : format
        if let cached = customCache, cached.0 == pattern { return cached.1.string(from: now) }
        let made = formatter(pattern)
        customCache = (pattern, made)
        return made.string(from: now)
    }

    private static func batteryImage(_ level: Int, font: UIFont, color: UIColor) -> NSAttributedString? {
        let symbol: String
        switch level {
        case 88...: symbol = "battery.100"
        case 63..<88: symbol = "battery.75"
        case 38..<63: symbol = "battery.50"
        case 13..<38: symbol = "battery.25"
        default: symbol = "battery.0"
        }
        let configuration = UIImage.SymbolConfiguration(pointSize: font.pointSize, weight: .regular)
        guard let image = UIImage(systemName: symbol, withConfiguration: configuration)?
            .withTintColor(color, renderingMode: .alwaysOriginal) else { return nil }
        let attachment = NSTextAttachment(image: image)
        attachment.bounds = CGRect(x: 0, y: (font.capHeight - image.size.height) / 2,
                                   width: image.size.width, height: image.size.height)
        return NSAttributedString(attachment: attachment)
    }

    private static func progressImage(_ fraction: Double, font: UIFont, color: UIColor) -> NSAttributedString {
        let width = max(font.pointSize * 3.2, 28)
        let height: CGFloat = 3
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height)).image { _ in
            color.withAlphaComponent(color.cgColor.alpha * 0.3).setFill()
            UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: width, height: height), cornerRadius: height / 2).fill()
            color.setFill()
            let filled = max(width * CGFloat(min(max(fraction, 0), 1)), height)
            UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: filled, height: height), cornerRadius: height / 2).fill()
        }
        let attachment = NSTextAttachment(image: image)
        attachment.bounds = CGRect(x: 0, y: (font.capHeight - height) / 2, width: width, height: height)
        return NSAttributedString(attachment: attachment)
    }

    /// 一项的内容；电量图标、进度条是图片
    static func attributed(_ kind: ReaderTipKind, values: ReaderTipValues, config: ReaderTipConfig,
                           font: UIFont, color: UIColor, now: Date = Date()) -> NSAttributedString? {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        func plain(_ text: String) -> NSAttributedString? {
            text.isEmpty ? nil : NSAttributedString(string: text, attributes: attributes)
        }
        let pageCount = max(values.pageCount, 1)
        switch kind {
        case .none: return nil
        case .chapterTitle: return plain(values.chapterTitle)
        case .chapterShort: return plain(shortChapter(values.chapterTitle))
        case .bookName: return plain(values.bookTitle)
        case .time: return plain(time24.string(from: now))
        case .time12: return plain(time12.string(from: now))
        case .timeSeconds: return plain(timeSeconds.string(from: now))
        case .date: return plain(date.string(from: now))
        case .customDate: return plain(customDate(config.customDateFormat, now))
        case .weekday: return plain(weekday.string(from: now))
        case .dateTime: return plain(date.string(from: now) + " " + time24.string(from: now))
        case .battery: return plain(batteryLevel().map { "\($0)%" } ?? "")
        case .timeBattery:
            var text = time24.string(from: now)
            if let level = batteryLevel() { text += "  电量 \(level)%" }
            return plain(text)
        case .batteryIcon, .batteryIconOnly:
            guard let level = batteryLevel() else { return nil }
            let result = NSMutableAttributedString()
            if let icon = batteryImage(level, font: font, color: color) { result.append(icon) }
            if kind == .batteryIcon {
                if result.length > 0 { result.append(NSAttributedString(string: " ", attributes: attributes)) }
                result.append(NSAttributedString(string: "\(level)%", attributes: attributes))
            }
            return result.length > 0 ? result : nil
        case .page: return plain("\(values.page)/\(pageCount)")
        case .pageText: return plain("第 \(values.page) 页/共 \(pageCount) 页")
        case .chapterProgress: return plain(percent(Double(values.page) / Double(pageCount)))
        case .totalProgress: return plain(percent(values.totalProgress))
        case .pageProgress: return plain("\(values.page)/\(pageCount)  " + percent(values.totalProgress))
        case .progressBar: return progressImage(values.totalProgress, font: font, color: color)
        case .chapterIndex: return plain("第 \(values.chapterNumber) 章/共 \(values.chapterCount) 章")
        case .chapterIndexShort: return plain("\(values.chapterNumber)/\(values.chapterCount)")
        case .readingTime:
            let minutes = max(Int(now.timeIntervalSince(values.sessionStart) / 60), 0)
            return plain(minutes < 60 ? "已读 \(minutes) 分钟" : "已读 \(minutes / 60) 小时 \(minutes % 60) 分")
        case .remainingTime:
            let left = max(pageCount - values.page, 0)
            guard left > 0 else { return plain("本章读完") }
            // 翻页太少时按每页 30 秒估算
            let seconds = Double(left) * (values.secondsPerPage ?? 30)
            let minutes = max(Int((seconds / 60).rounded(.up)), 1)
            return plain(minutes < 60 ? "本章剩余 \(minutes) 分钟" : "本章剩余 \(minutes / 60) 小时 \(minutes % 60) 分")
        case .customText: return plain(config.customText)
        }
    }

    /// 一格：多项按顺序并排，中间用分隔符
    static func slot(_ kinds: ReaderTipSlot, values: ReaderTipValues, config: ReaderTipConfig,
                     font: UIFont, color: UIColor, now: Date) -> NSAttributedString? {
        let parts = kinds.compactMap { attributed($0, values: values, config: config, font: font, color: color, now: now) }
        guard !parts.isEmpty else { return nil }
        let result = NSMutableAttributedString()
        for (index, part) in parts.enumerated() {
            if index > 0 {
                result.append(NSAttributedString(string: config.separator.text, attributes: [.font: font, .foregroundColor: color]))
            }
            result.append(part)
        }
        return result
    }
}

/// 页眉或页脚的一条：左 / 中 / 右三格 + 可选分隔线 / 进度条
final class ReaderTipBarView: UIView {
    enum Position { case header, footer }

    private let leftLabel = UILabel()
    private let centerLabel = UILabel()
    private let rightLabel = UILabel()
    private let line = UIView()
    private let progressTrack = UIView()
    private let progressFill = UIView()
    private var position: Position = .header
    private var hasCenter = false
    private var progress: Double = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        leftLabel.textAlignment = .left
        centerLabel.textAlignment = .center
        rightLabel.textAlignment = .right
        for label in [leftLabel, centerLabel, rightLabel] {
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
        }
        addSubview(line)
        addSubview(progressTrack)
        progressTrack.addSubview(progressFill)
        progressTrack.layer.cornerRadius = 1
        progressFill.layer.cornerRadius = 1
        progressTrack.clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// bar 为 nil 时整条不显示（章节首页不显示页眉）
    func configure(position: Position, bar: ReaderTipBar?, config: ReaderTipConfig, values: ReaderTipValues, textColor: UIColor) {
        self.position = position
        isHidden = bar == nil
        guard let bar else {
            leftLabel.attributedText = nil
            centerLabel.attributedText = nil
            rightLabel.attributedText = nil
            return
        }
        progress = values.totalProgress
        hasCenter = !bar.center.isEmpty
        let color = config.textColor(base: textColor)
        let font = config.font(bodyFontName: values.bodyFontName)
        let now = Date()
        leftLabel.attributedText = ReaderTipFormatter.slot(bar.left, values: values, config: config, font: font, color: color, now: now)
        centerLabel.attributedText = ReaderTipFormatter.slot(bar.center, values: values, config: config, font: font, color: color, now: now)
        rightLabel.attributedText = ReaderTipFormatter.slot(bar.right, values: values, config: config, font: font, color: color, now: now)
        line.backgroundColor = color.withAlphaComponent(color.cgColor.alpha * 0.6)
        line.isHidden = !(position == .header ? config.headerLine : config.footerLine)
        let showsBar = position == .footer && config.footerProgressBar
        progressTrack.isHidden = !showsBar
        progressTrack.backgroundColor = color.withAlphaComponent(color.cgColor.alpha * 0.25)
        progressFill.backgroundColor = color
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        let height = bounds.height
        let gap: CGFloat = 8
        if !hasCenter {
            // 没有中间格：左右按内容分配，放不下时长的一边（通常是章节名）截断
            let leftWidth = leftLabel.attributedText == nil ? 0 : ceil(leftLabel.intrinsicContentSize.width)
            let rightWidth = rightLabel.attributedText == nil ? 0 : ceil(rightLabel.intrinsicContentSize.width)
            let available = max(width - gap, 0)
            var rightFrameWidth = min(rightWidth, available)
            var leftFrameWidth = min(leftWidth, available - rightFrameWidth)
            if leftWidth > leftFrameWidth, rightWidth > available / 2 {
                rightFrameWidth = max(available / 2, available - leftWidth)
                leftFrameWidth = available - rightFrameWidth
            }
            leftLabel.frame = CGRect(x: 0, y: 0, width: leftFrameWidth, height: height)
            rightLabel.frame = CGRect(x: width - rightFrameWidth, y: 0, width: rightFrameWidth, height: height)
            centerLabel.frame = .zero
        } else {
            let third = (width - gap * 2) / 3
            leftLabel.frame = CGRect(x: 0, y: 0, width: third, height: height)
            centerLabel.frame = CGRect(x: third + gap, y: 0, width: third, height: height)
            rightLabel.frame = CGRect(x: width - third, y: 0, width: third, height: height)
        }
        let lineY = position == .header ? height + 3 : -4
        line.frame = CGRect(x: 0, y: lineY, width: width, height: 0.5)
        progressTrack.frame = CGRect(x: 0, y: -5, width: width, height: 2)
        progressFill.frame = CGRect(x: 0, y: 0, width: width * CGFloat(min(max(progress, 0), 1)), height: 2)
    }
}

// MARK: - 设置页

struct ReaderTipSettingsPage: View {
    @ObservedObject var settings: ReaderSettings
    let systemDark: Bool
    /// 钉在顶部的预览：从阅读页打开时后面就是真实页面，不再画预览（v0.61.0）
    var showsPreview = true
    @State private var editingStart = false
    @State private var message: String?

    private var config: ReaderTipConfig { settings.tipConfig }

    private func binding<T>(_ keyPath: WritableKeyPath<ReaderTipConfig, T>) -> Binding<T> {
        Binding(get: { settings.tipConfig[keyPath: keyPath] },
                set: { value in settings.tipConfig[keyPath: keyPath] = value })
    }

    /// 关掉「章节首页单独设置」后一律编辑正文页（避免切换残留导致改的是看不见的那一套）
    private var editsStart: Bool { editingStart && config.separateChapterStart }
    private var headerPath: WritableKeyPath<ReaderTipConfig, ReaderTipBar> { editsStart ? \.startHeader : \.header }
    private var footerPath: WritableKeyPath<ReaderTipConfig, ReaderTipBar> { editsStart ? \.startFooter : \.footer }

    var body: some View {
        // 预览钉在顶部、按阅读页真实的尺寸和边距画；最常调的边距紧跟在预览下面（v0.60.8）
        Group {
            if showsPreview {
                MinePage(title: "页眉与页脚", pinned: {
                    PinnedPreviewDock(title: editsStart ? "预览 · 章节首页" : "预览", storageKey: "tipSettings.previewCollapsed") {
                        ReaderTipLivePreview(settings: settings, systemDark: systemDark, editsStart: editsStart)
                    }
                }) { pageContent }
            } else {
                MinePage(title: "页眉与页脚") { pageContent }
            }
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        }
    }

    @ViewBuilder
    private var pageContent: some View {
            if settings.showHeader || settings.showFooter {
                positionSection
            }
            presetRow
            MinePageSection(title: nil, footer: config.separateChapterStart
                            ? "章节首页（每章第一页）和正文页分别设置；下面的页眉、页脚格子按所选的页面编辑。"
                            : nil) {
                Toggle("章节首页单独设置", isOn: binding(\.separateChapterStart).animation()).frame(minHeight: 50)
                if config.separateChapterStart {
                    MinePageDivider()
                    Picker("编辑", selection: $editingStart) {
                        Text("正文页").tag(false)
                        Text("章节首页").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .padding(.vertical, 10)
                }
            }
            MinePageSection(title: editsStart ? "页眉（章节首页）" : "页眉") {
                Toggle("显示页眉", isOn: $settings.showHeader).frame(minHeight: 50)
                if settings.showHeader {
                    MinePageDivider()
                    slotRow("左", headerPath.appending(path: \.left))
                    MinePageDivider()
                    slotRow("中", headerPath.appending(path: \.center))
                    MinePageDivider()
                    slotRow("右", headerPath.appending(path: \.right))
                    MinePageDivider()
                    Toggle("页眉分隔线", isOn: binding(\.headerLine)).frame(minHeight: 50)
                    if !config.separateChapterStart {
                        MinePageDivider()
                        Toggle("章节首页不显示页眉", isOn: binding(\.hideHeaderOnChapterStart)).frame(minHeight: 50)
                    }
                }
            }
            MinePageSection(title: editsStart ? "页脚（章节首页）" : "页脚") {
                Toggle("显示页脚", isOn: $settings.showFooter).frame(minHeight: 50)
                if settings.showFooter {
                    MinePageDivider()
                    slotRow("左", footerPath.appending(path: \.left))
                    MinePageDivider()
                    slotRow("中", footerPath.appending(path: \.center))
                    MinePageDivider()
                    slotRow("右", footerPath.appending(path: \.right))
                    MinePageDivider()
                    Toggle("页脚分隔线", isOn: binding(\.footerLine)).frame(minHeight: 50)
                    MinePageDivider()
                    Toggle("全书进度细条", isOn: binding(\.footerProgressBar)).frame(minHeight: 50)
                }
            }
            if settings.showHeader || settings.showFooter {
                styleSection
            }
            MinePageSection(title: "方案", footer: "导出会把页眉页脚设置复制成一段文字，可以发给别人；别人复制后点「导入」即可。") {
                actionRow("导出到剪贴板", icon: "square.and.arrow.up") {
                    if let data = try? JSONEncoder().encode(config), let text = String(data: data, encoding: .utf8) {
                        UIPasteboard.general.string = text
                        message = "已复制页眉页脚方案"
                    }
                }
                MinePageDivider()
                actionRow("从剪贴板导入", icon: "square.and.arrow.down") {
                    guard let text = UIPasteboard.general.string, let data = text.data(using: .utf8),
                          let imported = try? JSONDecoder().decode(ReaderTipConfig.self, from: data),
                          text.contains("\"header\"") || text.contains("\"footer\"") else {
                        message = "剪贴板里不是页眉页脚方案"
                        return
                    }
                    settings.tipConfig = imported
                    message = "已导入"
                }
                MinePageDivider()
                actionRow("恢复默认", icon: "arrow.counterclockwise", destructive: true) {
                    settings.tipConfig = .standard
                    settings.showHeader = true
                    settings.showFooter = true
                    editingStart = false
                }
            }
    }

    private var presetRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("预设方案")
                .font(.themed(.footnote).weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 6)
            HStack(spacing: 8) {
                ForEach(ReaderTipConfig.presets) { preset in
                    Button {
                        settings.tipConfig.apply(preset)
                        editingStart = false
                    } label: {
                        Text(preset.name)
                            .font(.themed(.subheadline))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .glassPanel(in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var styleSection: some View {
        MinePageSection(title: "文字") {
            ValueSlider(title: "文字大小", value: binding(\.fontSize), range: ReaderTipConfig.fontRange, step: 0.5,
                        format: ValueSlider.decimals(1), unit: "pt")
            MinePageDivider()
            PopoverPickerRow(title: "字重", options: ReaderTipWeight.allCases.map { (value: $0, title: $0.title) },
                             selection: binding(\.weight))
            MinePageDivider()
            Toggle("使用正文字体", isOn: binding(\.followsBodyFont)).frame(minHeight: 50)
            MinePageDivider()
            Toggle("自定义颜色", isOn: binding(\.usesCustomColor)).frame(minHeight: 50)
            if config.usesCustomColor {
                MinePageDivider()
                ColorPicker("文字颜色", selection: Binding(get: { config.customColor.color },
                                                       set: { settings.tipConfig.customColor = RGBAColor(UIColor($0)) }),
                            supportsOpacity: false)
                    .frame(minHeight: 50)
            }
            MinePageDivider()
            ValueSlider(title: "不透明度", value: binding(\.opacity), range: 0.1...1, step: 0.05,
                        format: ValueSlider.percent, unit: "%", inputScale: 100)
            MinePageDivider()
            PopoverPickerRow(title: "同一格多项之间", options: ReaderTipSeparator.allCases.map { (value: $0, title: $0.title) },
                             selection: binding(\.separator))
        }
    }

    /// 页眉、页脚各自的四边边距（参照 主流阅读软件）
    @ViewBuilder
    private var positionSection: some View {
        if settings.showHeader {
            MinePageSection(title: "页眉边距", footer: "上边距调成负数，页眉会往屏幕顶边靠；下边距是页眉和正文之间的距离。") {
                marginSlider("上边距", \.headerTop, ReaderTipConfig.outerRange)
                MinePageDivider()
                marginSlider("下边距", \.headerBottom, ReaderTipConfig.innerRange)
                MinePageDivider()
                marginSlider("左边距", \.headerLeft, ReaderTipConfig.sideRange)
                MinePageDivider()
                marginSlider("右边距", \.headerRight, ReaderTipConfig.sideRange)
            }
        }
        if settings.showFooter {
            MinePageSection(title: "页脚边距", footer: "下边距调成负数，页脚会往屏幕底边靠；上边距是页脚和正文之间的距离。左右边距从正文边缘算起，负数往屏幕边靠。") {
                marginSlider("上边距", \.footerTop, ReaderTipConfig.innerRange)
                MinePageDivider()
                marginSlider("下边距", \.footerBottom, ReaderTipConfig.outerRange)
                MinePageDivider()
                marginSlider("左边距", \.footerLeft, ReaderTipConfig.sideRange)
                MinePageDivider()
                marginSlider("右边距", \.footerRight, ReaderTipConfig.sideRange)
            }
        }
    }

    private func marginSlider(_ title: String, _ path: WritableKeyPath<ReaderTipConfig, Double>,
                              _ range: ClosedRange<Double>) -> some View {
        ValueSlider(title: title, value: binding(path), range: range, step: 1,
                    format: ValueSlider.integer, unit: "pt")
    }

    private var contentSection: some View {
        MinePageSection(title: "内容", footer: config.usesCustomDate ? "日期格式例如 yyyy-MM-dd、M月d日 EEEE、HH:mm。" : nil) {
            if config.usesCustomText {
                HStack {
                    Text("自定义文字")
                    TextField("例如：好好学习", text: binding(\.customText))
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(.secondary)
                }
                .frame(minHeight: 50)
            }
            if config.usesCustomText, config.usesCustomDate { MinePageDivider() }
            if config.usesCustomDate {
                HStack {
                    Text("日期格式")
                    TextField("yyyy-MM-dd", text: binding(\.customDateFormat))
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(.secondary)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .frame(minHeight: 50)
            }
        }
    }

    private func actionRow(_ title: String, icon: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 22)
                Text(title)
                Spacer()
            }
            .foregroundStyle(destructive ? Color.red : Color.primary)
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func slotRow(_ title: String, _ path: WritableKeyPath<ReaderTipConfig, ReaderTipSlot>) -> some View {
        let kinds = settings.tipConfig[keyPath: path]
        return NavigationLink {
            ReaderTipSlotPicker(title: title, selection: binding(path),
                                customText: binding(\.customText), customDateFormat: binding(\.customDateFormat))
        } label: {
            HStack(spacing: 8) {
                Text(title)
                Spacer(minLength: 12)
                Text(kinds.isEmpty ? "不显示" : kinds.map { kind in
                    kind == .customText && !config.customText.isEmpty ? "「\(config.customText)」" : kind.title
                }.joined(separator: " + "))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

}

/// 页眉页脚设置页的实时预览（「我的」里用；阅读页里直接改真实页面，不用它）。
/// 按阅读页真实的屏幕尺寸、安全区、正文边距和页眉页脚四边边距排版（和 PageGeometry 同一套算法），再整体缩小。
/// v0.61.0 重画：以前是上下两条小图中间一个「⋯」，正文是一道道灰条、两边还有强调色竖线，看起来像线框图。
/// 现在是一张完整的小书页：页面底色、阴影，正文是真的字（阅读字体），中间一段淡出表示省略；
/// 正文左右边缘的参考线只在拖滑杆时出现
struct ReaderTipLivePreview: View {
    @ObservedObject var settings: ReaderSettings
    let systemDark: Bool
    let editsStart: Bool
    @ObservedObject private var drag = SliderDragState.shared

    /// 阅读页的屏幕尺寸和安全区（取当前窗口；取不到时按常见的 6.1 英寸屏）
    private static func screen() -> (size: CGSize, insets: UIEdgeInsets) {
        if let window = BookOpener.keyWindow(), window.bounds.width > 1 {
            return (window.bounds.size, window.safeAreaInsets)
        }
        return (CGSize(width: 393, height: 852), UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0))
    }

    private static let sampleLines = [
        "　　雨从傍晚一直下到深夜，檐下的灯笼被风吹得摇摇晃晃。",
        "他把书合上，听着窗外的雨声，想起很多年前的那个夏天。",
        "　　那时候巷口还有一家旧书店，老板总爱坐在门口晒太阳。",
        "后来书店关了，巷子也拆了，只剩下这几本泛黄的旧书。"
    ]

    var body: some View {
        let screen = Self.screen()
        let geometry = PageGeometry(size: screen.size, insets: screen.insets, margin: CGFloat(settings.margin),
                                    verticalMargin: CGFloat(settings.verticalMargin),
                                    showHeader: settings.showHeader, showFooter: settings.showFooter,
                                    tips: settings.tipConfig)
        let text = geometry.textFrame
        let header = geometry.headerFrame
        let footer = geometry.footerFrame
        let lineStep = CGFloat(settings.fontSize + settings.lineSpacing) * 1.2
        // 顶部：屏幕顶边到正文头两行；底部：正文最后两行到屏幕底边
        let topEnd = min(text.minY + lineStep * 2 + 4, screen.size.height / 2)
        let bottomStart = max(text.maxY - lineStep * 2 - 4, screen.size.height / 2)
        let fold: CGFloat = 26
        let total = topEnd + fold + (screen.size.height - bottomStart)
        let palette = settings.palette(for: settings.effectiveTheme(systemDark: systemDark))
        var values = ReaderTipValues.sample
        if editsStart { values.page = 1 }
        let bars = settings.tipConfig.bars(chapterStart: values.isChapterStart)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return GeometryReader { proxy in
            let scale = proxy.size.width / screen.size.width
            VStack(spacing: 0) {
                band(geometry: geometry, palette: palette, values: values, bars: bars,
                     from: 0, to: topEnd, width: screen.size.width, scale: scale, top: true,
                     lineStep: lineStep, header: header, footer: footer)
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.78),
                                                 .init(color: .black.opacity(0.15), location: 1)],
                                         startPoint: .top, endPoint: .bottom))
                Color.clear.frame(height: fold * scale)
                band(geometry: geometry, palette: palette, values: values, bars: bars,
                     from: bottomStart, to: screen.size.height, width: screen.size.width, scale: scale, top: false,
                     lineStep: lineStep, header: header, footer: footer)
                    .mask(LinearGradient(stops: [.init(color: .black.opacity(0.15), location: 0), .init(color: .black, location: 0.22),
                                                 .init(color: .black, location: 1)],
                                         startPoint: .top, endPoint: .bottom))
            }
            .background(Color(uiColor: palette.backgroundColor))
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        }
        .aspectRatio(screen.size.width / max(total, 1), contentMode: .fit)
        .padding(.horizontal, 22)
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("页眉页脚预览")
    }

    private func band(geometry: PageGeometry, palette: ReaderPalette, values: ReaderTipValues,
                      bars: (header: ReaderTipBar?, footer: ReaderTipBar), from: CGFloat, to: CGFloat,
                      width: CGFloat, scale: CGFloat, top: Bool, lineStep: CGFloat,
                      header: CGRect, footer: CGRect) -> some View {
        let height = max(to - from, 1)
        let text = geometry.textFrame
        let ink = Color(uiColor: palette.textColor)
        let uiFont = LayoutStyle(fontSize: settings.fontSize, fontDesign: settings.fontDesign,
                                 customFontName: settings.customFontName)
            .font(size: settings.fontSize, weight: settings.boldText ? .semibold : .regular)
        let bodyFont = Font(uiFont as CTFont)
        // 正文：顶部画开头两行，底部画末尾两行（真的字，阅读字体和字号）
        let lineTops: [CGFloat] = top ? [text.minY, text.minY + lineStep] : [text.maxY - lineStep * 2, text.maxY - lineStep]
        let lineTexts = top ? Array(Self.sampleLines.prefix(2)) : Array(Self.sampleLines.suffix(2))
        return ZStack(alignment: .topLeading) {
            Color(uiColor: palette.backgroundColor)
            if drag.isDragging {
                // 拖滑杆时标出正文左右边缘：页眉页脚的左右边距从这里算起
                Rectangle().fill(Color.accentColor.opacity(0.45))
                    .frame(width: 1, height: height)
                    .offset(x: text.minX)
                Rectangle().fill(Color.accentColor.opacity(0.45))
                    .frame(width: 1, height: height)
                    .offset(x: text.maxX - 1)
            }
            ForEach(Array(lineTops.enumerated()), id: \.offset) { index, y in
                Text(lineTexts[index])
                    .font(bodyFont)
                    .foregroundStyle(ink.opacity(0.85))
                    .lineLimit(1)
                    .frame(width: text.width, alignment: .leading)
                    .clipped()
                    .offset(x: text.minX, y: y - from)
            }
            if top, geometry.showHeader, let bar = bars.header {
                TipBarPreview(position: .header, bar: bar, config: settings.tipConfig, values: values,
                              textColor: palette.textColor)
                    .frame(width: header.width, height: header.height)
                    .offset(x: header.minX, y: header.minY - from)
            }
            if !top, geometry.showFooter {
                TipBarPreview(position: .footer, bar: bars.footer, config: settings.tipConfig, values: values,
                              textColor: palette.textColor)
                    .frame(width: footer.width, height: footer.height)
                    .offset(x: footer.minX, y: footer.minY - from)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
        .scaleEffect(scale, anchor: .topLeading)
        .frame(width: width * scale, height: height * scale, alignment: .topLeading)
    }
}

/// 选择一格要显示的内容：可以多选，按点选的先后排列
struct ReaderTipSlotPicker: View {
    let title: String
    @Binding var selection: ReaderTipSlot
    /// 自定义文字、自定义日期格式：选中这一项时就在它下面直接填写（所有位置共用）
    @Binding var customText: String
    @Binding var customDateFormat: String
    @State private var textDraft = ""
    @State private var formatDraft = ""
    @FocusState private var focused: ReaderTipKind?

    /// 排版浮窗（另一个文件）也要用：写出初始化方法
    init(title: String, selection: Binding<ReaderTipSlot>, customText: Binding<String>, customDateFormat: Binding<String>) {
        self.title = title
        _selection = selection
        _customText = customText
        _customDateFormat = customDateFormat
    }

    var body: some View {
        MinePage(title: "\(title)侧内容") {
            MinePageSection(title: nil, footer: "可以选多项，按点选的先后从左到右排列；再点一次取消。") {
                Button {
                    selection = []
                } label: {
                    HStack {
                        Text("不显示")
                        Spacer()
                        RadioMark(selected: selection.isEmpty)
                    }
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            ForEach(ReaderTipKind.groups, id: \.0) { group in
                MinePageSection(title: group.0) {
                    ForEach(Array(group.1.enumerated()), id: \.element) { index, kind in
                        if index > 0 { MinePageDivider() }
                        row(kind)
                        if kind == .customText, selection.contains(.customText) {
                            inputRow(placeholder: "输入要显示的文字，例如：好好学习", text: $textDraft, kind: .customText)
                        }
                        if kind == .customDate, selection.contains(.customDate) {
                            inputRow(placeholder: "日期格式，例如 yyyy-MM-dd、M月d日 EEEE", text: $formatDraft, kind: .customDate)
                        }
                    }
                }
            }
        }
        .onAppear {
            textDraft = customText
            formatDraft = customDateFormat
        }
        .onDisappear(perform: commit)
        .onChange(of: focused) { _, _ in commit() }
    }

    /// 输入时不逐字重排正文：离开输入框、按完成或返回时才保存
    private func commit() {
        let text = String(textDraft.prefix(60))
        if text != customText { customText = text }
        let format = formatDraft.trimmingCharacters(in: .whitespaces)
        if format != customDateFormat { customDateFormat = format.isEmpty ? "yyyy-MM-dd" : format }
    }

    private func inputRow(placeholder: String, text: Binding<String>, kind: ReaderTipKind) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(placeholder, text: text)
                .focused($focused, equals: kind)
                .submitLabel(.done)
                .onSubmit(commit)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
            if kind == .customDate {
                Text("预览：" + previewDate)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if text.wrappedValue.isEmpty {
                Text("还没有填写，页面上不会显示这一项。")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.bottom, 10)
    }

    private var previewDate: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        let format = formatDraft.trimmingCharacters(in: .whitespaces)
        formatter.dateFormat = format.isEmpty ? "yyyy-MM-dd" : format
        return formatter.string(from: Date())
    }

    private func row(_ kind: ReaderTipKind) -> some View {
        let order = selection.firstIndex(of: kind)
        return Button {
            if let order { selection.remove(at: order) } else { selection.append(kind) }
        } label: {
            HStack {
                Text(kind.title)
                Spacer()
                if let order {
                    Text("\(order + 1)")
                        .font(.system(.footnote, design: .rounded).weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.accentColor))
                } else {
                    Circle().strokeBorder(Color.secondary.opacity(0.5), lineWidth: 1.5).frame(width: 24, height: 24)
                }
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct TipBarPreview: UIViewRepresentable {
    let position: ReaderTipBarView.Position
    let bar: ReaderTipBar?
    let config: ReaderTipConfig
    let values: ReaderTipValues
    let textColor: UIColor

    func makeUIView(context: Context) -> ReaderTipBarView { ReaderTipBarView(frame: .zero) }

    func updateUIView(_ view: ReaderTipBarView, context: Context) {
        view.configure(position: position, bar: bar, config: config, values: values, textColor: textColor)
    }
}
