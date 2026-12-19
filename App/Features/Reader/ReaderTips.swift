import SwiftUI
import UIKit

// MARK: - 页眉页脚（legado + Yuedu）
//
// legado：页眉、页脚各分左 / 中 / 右三格，每格可选章节名、书名、时间、电量、页码、进度等，或不显示；
//         可以分别显示 / 隐藏页眉页脚、显示分隔线。
// legado-ri / Yuedu：更多内容（章节名简短、章节序号、日期、星期、电量图标、本次阅读时长、自定义文字），
//         章首页不显示页眉，字号与颜色深浅可调，预设方案一键套用。
// 另外：页脚细进度条、设置页实时预览。

enum ReaderTipKind: String, Codable, CaseIterable, Identifiable {
    case none
    case chapterTitle, chapterShort, bookName
    case time, date, weekday, dateTime
    case battery, batteryIcon, timeBattery
    case page, pageText, chapterProgress, totalProgress, pageProgress
    case chapterIndex, chapterIndexShort
    case readingTime
    case customText

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "不显示"
        case .chapterTitle: return "章节名"
        case .chapterShort: return "章节名（简短）"
        case .bookName: return "书名"
        case .time: return "时间"
        case .date: return "日期"
        case .weekday: return "星期"
        case .dateTime: return "日期 + 时间"
        case .battery: return "电量"
        case .batteryIcon: return "电量图标"
        case .timeBattery: return "时间 + 电量"
        case .page: return "页码（3/20）"
        case .pageText: return "页码（第 3 页/共 20 页）"
        case .chapterProgress: return "本章进度"
        case .totalProgress: return "全书进度"
        case .pageProgress: return "页码 + 全书进度"
        case .chapterIndex: return "章节（第 5 章/共 100 章）"
        case .chapterIndexShort: return "章节（5/100）"
        case .readingTime: return "本次阅读时长"
        case .customText: return "自定义文字"
        }
    }
}

struct ReaderTipBar: Codable, Equatable {
    var left: ReaderTipKind
    var center: ReaderTipKind
    var right: ReaderTipKind
}

struct ReaderTipConfig: Codable, Equatable {
    var header = ReaderTipBar(left: .chapterTitle, center: .none, right: .none)
    var footer = ReaderTipBar(left: .timeBattery, center: .none, right: .pageProgress)
    /// 文字大小（pt）
    var fontSize: Double = 11.5
    /// 颜色深浅：正文颜色的不透明度
    var opacity: Double = 0.5
    var headerLine = false
    var footerLine = false
    /// 章节第一页不显示页眉（标题已经在正文里）
    var hideHeaderOnChapterStart = false
    /// 页脚上方显示全书进度细条
    var footerProgressBar = false
    var customText = ""

    static let standard = ReaderTipConfig()

    init() {}

    /// 缺少的字段用默认值（以后加新选项不会让旧设置读不出来）
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = ReaderTipConfig()
        header = try container.decodeIfPresent(ReaderTipBar.self, forKey: .header) ?? fallback.header
        footer = try container.decodeIfPresent(ReaderTipBar.self, forKey: .footer) ?? fallback.footer
        fontSize = try container.decodeIfPresent(Double.self, forKey: .fontSize) ?? fallback.fontSize
        opacity = try container.decodeIfPresent(Double.self, forKey: .opacity) ?? fallback.opacity
        headerLine = try container.decodeIfPresent(Bool.self, forKey: .headerLine) ?? fallback.headerLine
        footerLine = try container.decodeIfPresent(Bool.self, forKey: .footerLine) ?? fallback.footerLine
        hideHeaderOnChapterStart = try container.decodeIfPresent(Bool.self, forKey: .hideHeaderOnChapterStart)
            ?? fallback.hideHeaderOnChapterStart
        footerProgressBar = try container.decodeIfPresent(Bool.self, forKey: .footerProgressBar) ?? fallback.footerProgressBar
        customText = try container.decodeIfPresent(String.self, forKey: .customText) ?? fallback.customText
    }

    struct Preset: Identifiable {
        let id: String
        let name: String
        let apply: (inout ReaderTipConfig) -> Void
    }

    static let presets: [Preset] = [
        Preset(id: "classic", name: "经典") {
            $0.header = ReaderTipBar(left: .chapterTitle, center: .none, right: .none)
            $0.footer = ReaderTipBar(left: .timeBattery, center: .none, right: .pageProgress)
            $0.headerLine = false
            $0.footerLine = false
            $0.footerProgressBar = false
        },
        Preset(id: "simple", name: "简洁") {
            $0.header = ReaderTipBar(left: .none, center: .chapterShort, right: .none)
            $0.footer = ReaderTipBar(left: .none, center: .page, right: .none)
            $0.headerLine = false
            $0.footerLine = false
            $0.footerProgressBar = false
        },
        Preset(id: "book", name: "书本") {
            $0.header = ReaderTipBar(left: .bookName, center: .none, right: .chapterShort)
            $0.footer = ReaderTipBar(left: .time, center: .page, right: .batteryIcon)
            $0.headerLine = true
            $0.footerLine = true
            $0.footerProgressBar = false
        },
        Preset(id: "detail", name: "详细") {
            $0.header = ReaderTipBar(left: .chapterTitle, center: .none, right: .chapterIndexShort)
            $0.footer = ReaderTipBar(left: .timeBattery, center: .readingTime, right: .pageProgress)
            $0.headerLine = false
            $0.footerLine = false
            $0.footerProgressBar = true
        }
    ]

    /// 用到了自定义文字
    var usesCustomText: Bool {
        [header.left, header.center, header.right, footer.left, footer.center, footer.right].contains(.customText)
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
    var isChapterStart: Bool { page <= 1 }

    static let sample = ReaderTipValues(bookTitle: "枕上诗书", chapterTitle: "第十二章 雨来佳", page: 3, pageCount: 20,
                                        chapterNumber: 12, chapterCount: 100, totalProgress: 0.123,
                                        sessionStart: Date().addingTimeInterval(-25 * 60))
}

enum ReaderTipFormatter {
    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let date: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    private static let weekday: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "EEE"
        return formatter
    }()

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

    /// 文字；电量图标返回带图标的富文本
    static func attributed(_ kind: ReaderTipKind, values: ReaderTipValues, config: ReaderTipConfig,
                           font: UIFont, color: UIColor, now: Date = Date()) -> NSAttributedString? {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        func plain(_ text: String) -> NSAttributedString? {
            text.isEmpty ? nil : NSAttributedString(string: text, attributes: attributes)
        }
        switch kind {
        case .none: return nil
        case .chapterTitle: return plain(values.chapterTitle)
        case .chapterShort: return plain(shortChapter(values.chapterTitle))
        case .bookName: return plain(values.bookTitle)
        case .time: return plain(time.string(from: now))
        case .date: return plain(date.string(from: now))
        case .weekday: return plain(weekday.string(from: now))
        case .dateTime: return plain(date.string(from: now) + " " + time.string(from: now))
        case .battery: return plain(batteryLevel().map { "\($0)%" } ?? "")
        case .timeBattery:
            var text = time.string(from: now)
            if let level = batteryLevel() { text += "  电量 \(level)%" }
            return plain(text)
        case .batteryIcon:
            guard let level = batteryLevel() else { return nil }
            let symbol: String
            switch level {
            case 88...: symbol = "battery.100"
            case 63..<88: symbol = "battery.75"
            case 38..<63: symbol = "battery.50"
            case 13..<38: symbol = "battery.25"
            default: symbol = "battery.0"
            }
            let result = NSMutableAttributedString()
            let configuration = UIImage.SymbolConfiguration(pointSize: font.pointSize, weight: .regular)
            if let image = UIImage(systemName: symbol, withConfiguration: configuration)?
                .withTintColor(color, renderingMode: .alwaysOriginal) {
                let attachment = NSTextAttachment(image: image)
                attachment.bounds = CGRect(x: 0, y: (font.capHeight - image.size.height) / 2,
                                           width: image.size.width, height: image.size.height)
                result.append(NSAttributedString(attachment: attachment))
                result.append(NSAttributedString(string: " ", attributes: attributes))
            }
            result.append(NSAttributedString(string: "\(level)%", attributes: attributes))
            return result
        case .page: return plain("\(values.page)/\(max(values.pageCount, 1))")
        case .pageText: return plain("第 \(values.page) 页/共 \(max(values.pageCount, 1)) 页")
        case .chapterProgress:
            return plain(percent(Double(values.page) / Double(max(values.pageCount, 1))))
        case .totalProgress: return plain(percent(values.totalProgress))
        case .pageProgress: return plain("\(values.page)/\(max(values.pageCount, 1))  " + percent(values.totalProgress))
        case .chapterIndex: return plain("第 \(values.chapterNumber) 章/共 \(values.chapterCount) 章")
        case .chapterIndexShort: return plain("\(values.chapterNumber)/\(values.chapterCount)")
        case .readingTime:
            let minutes = max(Int(now.timeIntervalSince(values.sessionStart) / 60), 0)
            return plain(minutes < 60 ? "已读 \(minutes) 分钟" : "已读 \(minutes / 60) 小时 \(minutes % 60) 分")
        case .customText: return plain(config.customText)
        }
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
    private var config = ReaderTipConfig.standard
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

    func configure(position: Position, config: ReaderTipConfig, values: ReaderTipValues, textColor: UIColor) {
        self.position = position
        self.config = config
        progress = values.totalProgress
        let bar = position == .header ? config.header : config.footer
        let color = textColor.withAlphaComponent(min(max(config.opacity, 0.2), 1))
        let font = UIFont.monospacedDigitSystemFont(ofSize: CGFloat(min(max(config.fontSize, 9), 14)), weight: .regular)
        let now = Date()
        leftLabel.attributedText = ReaderTipFormatter.attributed(bar.left, values: values, config: config, font: font, color: color, now: now)
        centerLabel.attributedText = ReaderTipFormatter.attributed(bar.center, values: values, config: config, font: font, color: color, now: now)
        rightLabel.attributedText = ReaderTipFormatter.attributed(bar.right, values: values, config: config, font: font, color: color, now: now)
        line.backgroundColor = textColor.withAlphaComponent(min(config.opacity, 1) * 0.35)
        line.isHidden = !(position == .header ? config.headerLine : config.footerLine)
        let showsBar = position == .footer && config.footerProgressBar
        progressTrack.isHidden = !showsBar
        progressTrack.backgroundColor = textColor.withAlphaComponent(0.12)
        progressFill.backgroundColor = textColor.withAlphaComponent(min(config.opacity + 0.15, 1))
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bar = position == .header ? config.header : config.footer
        let width = bounds.width
        let height = bounds.height
        let gap: CGFloat = 8
        if bar.center == .none {
            // 没有中间格：左右按内容分配，长的一边（通常是章节名）可以多占
            let leftWidth = leftLabel.attributedText == nil ? 0 : leftLabel.intrinsicContentSize.width
            let rightWidth = rightLabel.attributedText == nil ? 0 : rightLabel.intrinsicContentSize.width
            let available = max(width - gap, 0)
            var rightFrameWidth = min(rightWidth, available)
            var leftFrameWidth = available - rightFrameWidth
            if leftWidth < leftFrameWidth { leftFrameWidth = leftWidth } else if rightWidth > available / 2 {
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

    private var config: ReaderTipConfig { settings.tipConfig }

    private func binding<T>(_ keyPath: WritableKeyPath<ReaderTipConfig, T>) -> Binding<T> {
        Binding(get: { settings.tipConfig[keyPath: keyPath] },
                set: { value in settings.tipConfig[keyPath: keyPath] = value })
    }

    private var kindOptions: [(value: ReaderTipKind, title: String)] {
        ReaderTipKind.allCases.map { (value: $0, title: $0.title) }
    }

    var body: some View {
        MinePage(title: "页眉与页脚") {
            preview
            VStack(alignment: .leading, spacing: 8) {
                Text("预设方案")
                    .font(.themed(.footnote).weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 6)
                HStack(spacing: 8) {
                    ForEach(ReaderTipConfig.presets) { preset in
                        Button {
                            preset.apply(&settings.tipConfig)
                        } label: {
                            Text(preset.name)
                                .font(.themed(.subheadline))
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .glassPanel(in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            MinePageSection(title: "页眉") {
                Toggle("显示页眉", isOn: $settings.showHeader).frame(minHeight: 50)
                if settings.showHeader {
                    MinePageDivider()
                    slot("左", binding(\.header.left))
                    MinePageDivider()
                    slot("中", binding(\.header.center))
                    MinePageDivider()
                    slot("右", binding(\.header.right))
                    MinePageDivider()
                    Toggle("页眉分隔线", isOn: binding(\.headerLine)).frame(minHeight: 50)
                    MinePageDivider()
                    Toggle("章节首页不显示页眉", isOn: binding(\.hideHeaderOnChapterStart)).frame(minHeight: 50)
                }
            }
            MinePageSection(title: "页脚") {
                Toggle("显示页脚", isOn: $settings.showFooter).frame(minHeight: 50)
                if settings.showFooter {
                    MinePageDivider()
                    slot("左", binding(\.footer.left))
                    MinePageDivider()
                    slot("中", binding(\.footer.center))
                    MinePageDivider()
                    slot("右", binding(\.footer.right))
                    MinePageDivider()
                    Toggle("页脚分隔线", isOn: binding(\.footerLine)).frame(minHeight: 50)
                    MinePageDivider()
                    Toggle("全书进度细条", isOn: binding(\.footerProgressBar)).frame(minHeight: 50)
                }
            }
            if settings.showHeader || settings.showFooter {
                MinePageSection(title: "样式", footer: config.usesCustomText ? nil : "格子里选「自定义文字」后，在这里填写要显示的文字。") {
                    ValueSlider(title: "文字大小", value: binding(\.fontSize), range: 9...14, step: 0.5,
                                format: ValueSlider.decimals(1), unit: "pt")
                    MinePageDivider()
                    ValueSlider(title: "颜色深浅", value: binding(\.opacity), range: 0.2...1, step: 0.05,
                                format: ValueSlider.percent, unit: "%", inputScale: 100)
                    MinePageDivider()
                    HStack {
                        Text("自定义文字")
                        TextField("例如：好好学习", text: binding(\.customText))
                            .multilineTextAlignment(.trailing)
                            .foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 50)
                }
            }
            MinePageSection(title: nil) {
                Button {
                    settings.tipConfig = .standard
                    settings.showHeader = true
                    settings.showFooter = true
                } label: {
                    HStack {
                        Text("恢复默认").foregroundStyle(.red)
                        Spacer()
                    }
                    .frame(minHeight: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func slot(_ title: String, _ selection: Binding<ReaderTipKind>) -> some View {
        PopoverPickerRow(title: title, options: kindOptions, selection: selection)
    }

    /// 实时预览：用当前阅读主题的颜色画一页
    private var preview: some View {
        let palette = settings.palette(for: settings.effectiveTheme(systemDark: systemDark))
        let text = palette.textColor
        return VStack(spacing: 0) {
            if settings.showHeader {
                TipBarPreview(position: .header, config: config, textColor: text)
                    .frame(height: 16)
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(0..<4, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color(uiColor: text).opacity(0.16))
                        .frame(height: 6)
                        .padding(.trailing, index == 3 ? 80 : 0)
                }
            }
            .padding(.vertical, 14)
            if settings.showFooter {
                TipBarPreview(position: .footer, config: config, textColor: text)
                    .frame(height: 16)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(Color(uiColor: palette.backgroundColor), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }
}

private struct TipBarPreview: UIViewRepresentable {
    let position: ReaderTipBarView.Position
    let config: ReaderTipConfig
    let textColor: UIColor

    func makeUIView(context: Context) -> ReaderTipBarView { ReaderTipBarView(frame: .zero) }

    func updateUIView(_ view: ReaderTipBarView, context: Context) {
        view.configure(position: position, config: config, values: .sample, textColor: textColor)
    }
}
