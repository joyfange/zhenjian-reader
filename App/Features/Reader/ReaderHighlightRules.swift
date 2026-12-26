import SwiftUI
import UIKit
import CoreText

// 正则高亮（参照 主流阅读软件 与 主流阅读软件 的正则高亮）：用正则找出正文里的对话、提示等，按规则改文字颜色、加背景色块、加粗、下划线、
// 字号与字间距；浅色 / 深色主题各一套颜色；内置五种引号规则（名称与正则固定，可改样式），可添加自定义规则；
// 选项：不跨段、引号跨段补偿（引号没闭合时高亮到段尾，下一段到闭合引号为止）、忽略大小写；导入导出（也认 主流阅读软件 的规则）。

struct ReaderHighlightRule: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var pattern: String
    var builtIn = false
    var enabled = true
    /// 文字颜色（RRGGBB；空 = 不改）
    var lightColor = "F08A00"
    var darkColor = "FFB340"
    /// 背景色块（空 = 不加）
    var lightBackground = ""
    var darkBackground = ""
    /// 背景不透明度、圆角
    var backgroundOpacity = 0.22
    var backgroundRadius = 3.0
    var bold = false
    var underline = false
    /// 字号倍数（1 = 不变）
    var fontScale = 1.0
    /// 字间距（pt）
    var letterSpacing = 0.0
    var noCrossParagraph = true
    var quoteCompensation = true
    var ignoreCase = false
    /// 生效范围（v0.67.0）：空 = 全部书；否则只对这些书生效（记下书名，列表里显示用）
    var books: [ReaderHighlightBookRef] = []

    /// 这本书用不用这条规则
    func applies(to bookID: String?) -> Bool {
        books.isEmpty || books.contains { $0.id == bookID }
    }

    init(id: String, name: String, pattern: String, builtIn: Bool = false, enabled: Bool = true,
         lightColor: String = "F08A00", darkColor: String = "FFB340") {
        self.id = id
        self.name = name
        self.pattern = pattern
        self.builtIn = builtIn
        self.enabled = enabled
        self.lightColor = lightColor
        self.darkColor = darkColor
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, pattern, builtIn, enabled, lightColor, darkColor, lightBackground, darkBackground
        case backgroundOpacity, backgroundRadius, bold, underline, fontScale, letterSpacing
        case noCrossParagraph, quoteCompensation, ignoreCase, books
        // 主流阅读软件 的字段
        case fontWeight, pageCompensation
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        id = v(.id, "custom." + UUID().uuidString)
        name = v(.name, "规则")
        pattern = v(.pattern, "")
        builtIn = v(.builtIn, false)
        enabled = v(.enabled, true)
        lightColor = Self.cleanHex(v(.lightColor, "F08A00"))
        darkColor = Self.cleanHex(v(.darkColor, "FFB340"))
        lightBackground = Self.cleanHex(v(.lightBackground, ""))
        darkBackground = Self.cleanHex(v(.darkBackground, ""))
        backgroundOpacity = v(.backgroundOpacity, 0.22)
        backgroundRadius = v(.backgroundRadius, 3)
        let legacyWeight: Int? = try? c.decodeIfPresent(Int.self, forKey: .fontWeight)
        bold = v(.bold, (legacyWeight ?? 400) >= 600)
        underline = v(.underline, false)
        fontScale = v(.fontScale, 1)
        letterSpacing = v(.letterSpacing, 0)
        noCrossParagraph = v(.noCrossParagraph, true)
        quoteCompensation = v(.quoteCompensation, v(.pageCompensation, true))
        ignoreCase = v(.ignoreCase, false)
        books = v(.books, [ReaderHighlightBookRef]())
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(name, forKey: .name); try c.encode(pattern, forKey: .pattern)
        try c.encode(builtIn, forKey: .builtIn); try c.encode(enabled, forKey: .enabled)
        try c.encode(lightColor, forKey: .lightColor); try c.encode(darkColor, forKey: .darkColor)
        try c.encode(lightBackground, forKey: .lightBackground); try c.encode(darkBackground, forKey: .darkBackground)
        try c.encode(backgroundOpacity, forKey: .backgroundOpacity); try c.encode(backgroundRadius, forKey: .backgroundRadius)
        try c.encode(bold, forKey: .bold); try c.encode(underline, forKey: .underline)
        try c.encode(fontScale, forKey: .fontScale); try c.encode(letterSpacing, forKey: .letterSpacing)
        try c.encode(noCrossParagraph, forKey: .noCrossParagraph); try c.encode(quoteCompensation, forKey: .quoteCompensation)
        try c.encode(ignoreCase, forKey: .ignoreCase)
        if !books.isEmpty { try c.encode(books, forKey: .books) }
    }

    static func cleanHex(_ value: String) -> String {
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        return text.count == 6 && UInt32(text, radix: 16) != nil ? text.uppercased() : ""
    }

    var regexError: String? {
        if pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "正则不能为空" }
        if (try? NSRegularExpression(pattern: pattern)) == nil { return "正则写法有误" }
        return nil
    }

    /// 引号类规则的开、闭引号（用于跨段补偿）：内置规则，或形如 “[^“”\n]*” 的自定义规则
    var quotePair: (open: Character, close: Character)? {
        let chars = Array(pattern)
        // X[^XY\n]*Y
        if chars.count == 10, chars[1] == "[", chars[2] == "^", chars[0] == chars[3], chars[4] == chars[9],
           chars[5] == "\\", chars[6] == "n", chars[7] == "]", chars[8] == "*", chars[0] != chars[9] {
            return (chars[0], chars[9])
        }
        // X[^Y\n]*Y
        if chars.count == 9, chars[1] == "[", chars[2] == "^", chars[3] == chars[8], chars[4] == "\\",
           chars[5] == "n", chars[6] == "]", chars[7] == "*", chars[0] != chars[8] {
            return (chars[0], chars[8])
        }
        return nil
    }

    var summary: String {
        var parts: [String] = []
        if !lightColor.isEmpty || !darkColor.isEmpty { parts.append("文字色") }
        if !lightBackground.isEmpty || !darkBackground.isEmpty { parts.append("背景") }
        if bold { parts.append("加粗") }
        if underline { parts.append("下划线") }
        if abs(fontScale - 1) > 0.01 { parts.append(String(format: "%.2f×", fontScale)) }
        var text = parts.isEmpty ? "无样式" : parts.joined(separator: " · ")
        if books.count == 1 { text += " · 仅《\(books[0].title)》" } else if books.count > 1 { text += " · 仅 \(books.count) 本书" }
        return text
    }

    static func builtInRule(_ id: String, _ name: String, open: String, close: String, enabled: Bool = true,
                            light: String, dark: String) -> ReaderHighlightRule {
        ReaderHighlightRule(id: id, name: name, pattern: "\(open)[^\(open)\(close)\\n]*\(close)",
                            builtIn: true, enabled: enabled, lightColor: light, darkColor: dark)
    }

    static let builtIns: [ReaderHighlightRule] = [
        builtInRule("builtin.double", "“对话”", open: "“", close: "”", light: "F08A00", dark: "FFB340"),
        builtInRule("builtin.single", "‘对话’", open: "‘", close: "’", light: "1E7BEF", dark: "64A8FF"),
        builtInRule("builtin.corner", "「对话」", open: "「", close: "」", light: "2DAF4F", dark: "5DD47E"),
        builtInRule("builtin.whiteCorner", "『对话』", open: "『", close: "』", light: "A64FD6", dark: "C77DEB"),
        builtInRule("builtin.lenticular", "【提示】", open: "【", close: "】", enabled: false, light: "E5483D", dark: "FF6961"),
    ]
}

/// 规则只对某本书生效时记下的书
struct ReaderHighlightBookRef: Codable, Hashable {
    var id: String
    var title: String
}

// MARK: - 存储

final class ReaderHighlightStore: ObservableObject {
    static let shared = ReaderHighlightStore()
    private static let key = "reader.highlightRules.v1"

    private struct Saved: Codable {
        var enabled: Bool
        var rules: [ReaderHighlightRule]
    }

    /// 总开关：默认关闭（打开后内置的对话高亮生效）
    @Published private(set) var enabled = false
    @Published private(set) var rules: [ReaderHighlightRule] = ReaderHighlightRule.builtIns

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key) {
            if let saved = try? JSONDecoder().decode(Saved.self, from: data) {
                enabled = saved.enabled
                rules = Self.merge(saved.rules)
            } else {
                // 读不出来（v0.61.1）：原始数据先备份，能读出来的规则留下，不让下次保存用默认规则把它覆盖
                SafeDecode.backUp(data, name: "highlight_rules")
                struct LenientSaved: Decodable {
                    var enabled: Bool?
                    var rules: [LenientItem<ReaderHighlightRule>]
                }
                if let lenient = try? JSONDecoder().decode(LenientSaved.self, from: data) {
                    enabled = lenient.enabled ?? false
                    rules = Self.merge(lenient.rules.compactMap(\.value))
                }
            }
        }
    }

    /// 阅读排版用：总开关关闭或没有启用的规则时为空
    /// 某本书的阅读排版用：只对别的书生效的规则不算（v0.67.0）
    func activeRules(bookID: String?) -> [ReaderHighlightRule] {
        enabled ? rules.filter { $0.enabled && $0.regexError == nil && $0.applies(to: bookID) } : []
    }

    /// 选中文字一键高亮（v0.67.0）：同一个词、同样范围的规则已经有了就更新样式，不重复添加
    /// - Parameter keepBuiltIns: 总开关原来关着时，打开它会让内置的对话高亮一起生效；false 时把内置规则关掉
    func addWordRule(_ rule: ReaderHighlightRule, keepBuiltIns: Bool) {
        var value = rule
        value.builtIn = false
        if !enabled {
            enabled = true
            if !keepBuiltIns {
                for index in rules.indices where rules[index].builtIn { rules[index].enabled = false }
            }
        }
        if let index = rules.firstIndex(where: { !$0.builtIn && $0.pattern == value.pattern && Set($0.books.map(\.id)) == Set(value.books.map(\.id)) }) {
            value.id = rules[index].id
            rules[index] = value
        } else {
            rules.append(value)
        }
        persist()
    }

    var builtInRules: [ReaderHighlightRule] { rules.filter(\.builtIn) }
    var customRules: [ReaderHighlightRule] { rules.filter { !$0.builtIn } }

    /// 内置规则名称、正则固定；存档里没有的内置规则补上
    private static func merge(_ stored: [ReaderHighlightRule]) -> [ReaderHighlightRule] {
        var result: [ReaderHighlightRule] = []
        for definition in ReaderHighlightRule.builtIns {
            if var saved = stored.first(where: { $0.id == definition.id }) {
                saved.name = definition.name
                saved.pattern = definition.pattern
                saved.builtIn = true
                result.append(saved)
            } else {
                result.append(definition)
            }
        }
        var seen = Set(result.map(\.id))
        for var rule in stored where !rule.builtIn {
            if !seen.insert(rule.id).inserted { rule.id = "custom." + UUID().uuidString; seen.insert(rule.id) }
            result.append(rule)
        }
        return result
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(Saved(enabled: enabled, rules: rules)) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }
        enabled = value
        persist()
    }

    func setRuleEnabled(_ id: String, _ value: Bool) {
        guard let index = rules.firstIndex(where: { $0.id == id }), rules[index].enabled != value else { return }
        rules[index].enabled = value
        persist()
    }

    func save(_ rule: ReaderHighlightRule) {
        var value = rule
        if let index = rules.firstIndex(where: { $0.id == rule.id }) {
            if rules[index].builtIn {
                value.name = rules[index].name
                value.pattern = rules[index].pattern
                value.builtIn = true
            }
            guard rules[index] != value else { return }
            rules[index] = value
        } else {
            value.builtIn = false
            rules.append(value)
        }
        persist()
    }

    func delete(_ id: String) {
        guard let index = rules.firstIndex(where: { $0.id == id }), !rules[index].builtIn else { return }
        rules.remove(at: index)
        persist()
    }

    func move(_ id: String, by delta: Int) {
        guard let index = rules.firstIndex(where: { $0.id == id }), !rules[index].builtIn else { return }
        let target = index + delta
        guard rules.indices.contains(target), !rules[target].builtIn else { return }
        rules.swapAt(index, target)
        persist()
    }

    func reset() {
        enabled = true
        rules = ReaderHighlightRule.builtIns
        persist()
    }

    private struct ExportFile: Codable {
        var format = "zhenjian.highlightRules"
        var version = 1
        var rules: [ReaderHighlightRule]
    }

    func exportText() -> String? {
        guard let data = try? JSONEncoder().encode(ExportFile(rules: rules)) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// 导入（也认 主流阅读软件 导出的规则 JSON、单独的规则数组）；返回导入的自定义规则数，nil 表示不是规则
    func importText(_ text: String) -> Int? {
        guard let data = text.data(using: .utf8) else { return nil }
        let imported: [ReaderHighlightRule]
        if let file = try? JSONDecoder().decode(ExportFile.self, from: data) {
            imported = file.rules
        } else if let list = try? JSONDecoder().decode([ReaderHighlightRule].self, from: data) {
            imported = list
        } else if let single = try? JSONDecoder().decode(ReaderHighlightRule.self, from: data) {
            imported = [single]
        } else {
            return nil
        }
        let valid = imported.filter { $0.regexError == nil }
        guard !valid.isEmpty else { return nil }
        var count = 0
        for rule in valid {
            if rule.builtIn, let index = rules.firstIndex(where: { $0.id == rule.id }) {
                var value = rule
                value.name = rules[index].name
                value.pattern = rules[index].pattern
                rules[index] = value
            } else if let index = rules.firstIndex(where: { !$0.builtIn && $0.id == rule.id }) {
                rules[index] = rule
                count += 1
            } else {
                var value = rule
                value.builtIn = false
                if rules.contains(where: { $0.id == value.id }) { value.id = "custom." + UUID().uuidString }
                rules.append(value)
                count += 1
            }
        }
        enabled = true
        persist()
        return count
    }
}

// MARK: - 应用到正文

enum ReaderHighlighter {
    private static let cache = NSCache<NSString, NSRegularExpression>()

    private static func expression(_ rule: ReaderHighlightRule) -> NSRegularExpression? {
        let key = (rule.ignoreCase ? "i:" : "s:") + rule.pattern
        if let cached = cache.object(forKey: key as NSString) { return cached }
        guard let value = try? NSRegularExpression(pattern: rule.pattern, options: rule.ignoreCase ? [.caseInsensitive] : []) else {
            return nil
        }
        cache.setObject(value, forKey: key as NSString)
        return value
    }

    /// 在 range 范围内按规则高亮；后面的规则覆盖前面的
    static func apply(_ rules: [ReaderHighlightRule], to text: NSMutableAttributedString, range: NSRange,
                      dark: Bool, vertical: Bool) {
        guard !rules.isEmpty, range.length > 0, NSMaxRange(range) <= text.length else { return }
        let string = text.string as NSString
        for rule in rules {
            guard let regex = expression(rule) else { continue }
            var targets: [NSRange] = []
            if rule.noCrossParagraph {
                var location = range.location
                while location < NSMaxRange(range) {
                    var paragraph = string.paragraphRange(for: NSRange(location: location, length: 0))
                    paragraph = NSIntersectionRange(paragraph, range)
                    if paragraph.length == 0 { break }
                    var body = paragraph
                    // 不含段尾换行
                    while body.length > 0, string.character(at: NSMaxRange(body) - 1) == 0x0A { body.length -= 1 }
                    if body.length > 0 { targets.append(contentsOf: matches(regex, rule: rule, in: string, paragraph: body)) }
                    location = NSMaxRange(paragraph)
                }
            } else {
                targets = regex.matches(in: string as String, range: range).map(\.range).filter { $0.length > 0 }
            }
            for target in targets { style(target, in: text, rule: rule, dark: dark, vertical: vertical) }
        }
    }

    /// 一段里的匹配；引号跨段补偿：段里引号没闭合时高亮到段尾，段首没有开引号却有闭引号时从段首高亮到闭引号
    private static func matches(_ regex: NSRegularExpression, rule: ReaderHighlightRule, in string: NSString,
                                paragraph: NSRange) -> [NSRange] {
        var result = regex.matches(in: string as String, range: paragraph).map(\.range).filter { $0.length > 0 }
        guard rule.quoteCompensation, let pair = rule.quotePair else { return result }
        let text = string.substring(with: paragraph)
        let open = String(pair.open), close = String(pair.close)
        let ns = text as NSString
        let firstOpen = ns.range(of: open)
        let firstClose = ns.range(of: close)
        if firstClose.location != NSNotFound, firstOpen.location == NSNotFound || firstClose.location < firstOpen.location {
            // v0.66.2：从段首缩进（全角空格、空白）之后开始，背景色块和下划线不再盖住缩进
            var start = 0
            while start < firstClose.location, let scalar = Unicode.Scalar(ns.character(at: start)),
                  CharacterSet.whitespaces.contains(scalar) || scalar == "\u{3000}" {
                start += 1
            }
            let head = NSRange(location: paragraph.location + start, length: firstClose.location + firstClose.length - start)
            if !result.contains(where: { NSIntersectionRange($0, head).length > 0 }) { result.append(head) }
        }
        let lastOpen = ns.range(of: open, options: .backwards)
        let lastClose = ns.range(of: close, options: .backwards)
        if lastOpen.location != NSNotFound, lastClose.location == NSNotFound || lastClose.location < lastOpen.location {
            let tail = NSRange(location: paragraph.location + lastOpen.location, length: ns.length - lastOpen.location)
            if !result.contains(where: { NSIntersectionRange($0, tail).length > 0 }) { result.append(tail) }
        }
        return result
    }

    private static func style(_ range: NSRange, in text: NSMutableAttributedString, rule: ReaderHighlightRule,
                              dark: Bool, vertical: Bool) {
        let colorHex = dark ? rule.darkColor : rule.lightColor
        if let color = UIColor(readerHex: colorHex) {
            text.addAttribute(.foregroundColor, value: color, range: range)
            text.addAttribute(NSAttributedString.Key(kCTForegroundColorAttributeName as String), value: color.cgColor, range: range)
        }
        if rule.bold || abs(rule.fontScale - 1) > 0.01 {
            text.enumerateAttribute(.font, in: range) { value, sub, _ in
                guard let font = value as? UIFont else { return }
                var result = font.withSize(font.pointSize * CGFloat(min(max(rule.fontScale, 0.5), 2)))
                if rule.bold {
                    if let descriptor = result.fontDescriptor.withSymbolicTraits(result.fontDescriptor.symbolicTraits.union(.traitBold)) {
                        result = UIFont(descriptor: descriptor, size: result.pointSize)
                    } else {
                        // v0.66.2：导入的字体很多没有粗体，以前选了「加粗」没有任何效果。
                        // 没有粗体时用描边加粗（负值 = 填充 + 描边，颜色跟文字色）
                        text.addAttribute(.strokeWidth, value: -3.0, range: sub)
                    }
                }
                text.addAttribute(.font, value: result, range: sub)
            }
        }
        if rule.letterSpacing != 0 {
            // v0.66.2：在正文原有字间距上叠加，以前直接覆盖，正文设了字间距时高亮的字反而挤在一起
            text.enumerateAttribute(.kern, in: range) { value, sub, _ in
                let base = (value as? CGFloat) ?? 0
                text.addAttribute(.kern, value: base + CGFloat(rule.letterSpacing), range: sub)
            }
        }
        if rule.underline {
            text.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
        }
        // 背景色块（v0.67.0 起竖排也画：竖排按列计算位置）
        if let background = UIColor(readerHex: dark ? rule.darkBackground : rule.lightBackground) {
            let box = InlineBox(color: background.withAlphaComponent(CGFloat(min(max(rule.backgroundOpacity, 0.05), 1))),
                                radius: CGFloat(rule.backgroundRadius), paddingX: 1, paddingY: 1)
            text.addAttribute(.readerInlineBox, value: box, range: range)
        }
    }
}

// MARK: - 设置页

struct ReaderHighlightSettingsPage: View {
    @ObservedObject var settings: ReaderSettings
    let systemDark: Bool
    /// 从阅读页打开时的当前书（规则可以设成只对这本书生效）
    var book: ReaderHighlightBookRef? = nil
    @ObservedObject private var store = ReaderHighlightStore.shared
    @State private var message: String?
    @State private var confirmReset = false

    var body: some View {
        MinePage(title: "正则高亮") {
            ReaderHighlightPreview(rules: store.enabled ? store.rules.filter(\.enabled) : [],
                                   settings: settings, systemDark: systemDark)
            MinePageSection(title: nil, footer: "打开后，正文里符合规则的文字按规则显示；TXT、EPUB、MOBI、Markdown 都生效（漫画没有文字，不适用）。") {
                Toggle("正则高亮", isOn: Binding(get: { store.enabled }, set: { store.setEnabled($0) }))
                    .frame(minHeight: 50)
            }
            if store.enabled {
                MinePageSection(title: "内置规则", footer: "内置规则的名称和正则不能改，样式可以改。") {
                    ForEach(Array(store.builtInRules.enumerated()), id: \.element.id) { index, rule in
                        if index > 0 { MinePageDivider() }
                        ruleRow(rule)
                    }
                }
                MinePageSection(title: "自定义规则", footer: "按从上到下的顺序生效，后面的规则会覆盖前面的样式。") {
                    ForEach(Array(store.customRules.enumerated()), id: \.element.id) { index, rule in
                        ruleRow(rule)
                        MinePageDivider()
                    }
                    NavigationLink {
                        ReaderHighlightRuleEditor(rule: ReaderHighlightRule(id: "custom." + UUID().uuidString, name: "",
                                                                             pattern: ""), isNew: true, settings: settings, book: book)
                    } label: {
                        Label("添加规则", systemImage: "plus")
                            .foregroundStyle(Color.accentColor)
                            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            MinePageSection(title: "分享", footer: "导出会把全部规则复制成一段文字；也能导入通用格式的高亮规则。") {
                actionRow("导出到剪贴板", icon: "square.and.arrow.up") {
                    if let text = store.exportText() {
                        UIPasteboard.general.string = text
                        message = "已复制高亮规则"
                    }
                }
                MinePageDivider()
                actionRow("从剪贴板导入", icon: "square.and.arrow.down") {
                    guard let text = UIPasteboard.general.string, let count = store.importText(text) else {
                        message = "剪贴板里不是高亮规则"
                        return
                    }
                    message = count > 0 ? "已导入 \(count) 条规则" : "已更新内置规则的样式"
                }
                MinePageDivider()
                actionRow("恢复默认", icon: "arrow.counterclockwise", destructive: true) { confirmReset = true }
            }
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        }
        .confirmationDialog("恢复默认规则？", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("恢复默认", role: .destructive) { store.reset() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("自定义规则会被删除，内置规则恢复原来的颜色。")
        }
    }

    private func ruleRow(_ rule: ReaderHighlightRule) -> some View {
        HStack(spacing: 10) {
            NavigationLink {
                ReaderHighlightRuleEditor(rule: rule, isNew: false, settings: settings, book: book)
            } label: {
                HStack(spacing: 10) {
                    Circle()
                        .fill(Color(uiColor: UIColor(readerHex: rule.lightColor.isEmpty ? rule.lightBackground : rule.lightColor) ?? .secondaryLabel))
                        .frame(width: 12, height: 12)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(rule.name.isEmpty ? "未命名" : rule.name).lineLimit(1)
                        Text(rule.regexError ?? rule.summary)
                            .font(.themed(.caption))
                            .foregroundStyle(rule.regexError == nil ? Color.secondary : Color.red)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                }
                .frame(minHeight: 54)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Toggle(rule.name, isOn: Binding(get: { rule.enabled }, set: { store.setRuleEnabled(rule.id, $0) }))
                .labelsHidden()
        }
    }

    private func actionRow(_ title: String, icon: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .foregroundStyle(destructive ? Color.red : Color.primary)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 示例段落：用当前阅读主题与正文字体实时显示规则效果
private struct ReaderHighlightPreview: View {
    let rules: [ReaderHighlightRule]
    @ObservedObject var settings: ReaderSettings
    let systemDark: Bool
    var sample = ReaderHighlightPreview.defaultSample
    /// 指定用日间 / 夜间阅读主题预览（规则编辑页按正在改的浅色 / 深色颜色预览）；nil 按当前阅读主题
    var forceDark: Bool? = nil

    static let defaultSample = "他抬头问道：“今晚还走吗？”她只是笑：‘再说吧。’窗外有人喊「开船了」，信上写着『三更』。【系统提示：任务已更新】"

    var body: some View {
        let palette = forceDark.map { settings.palette(for: $0 ? settings.nightTheme : settings.dayTheme) }
            ?? settings.effectivePalette(systemDark: systemDark)
        let style = settings.layoutStyle(systemDark: systemDark)
        let text = NSMutableAttributedString(string: sample, attributes: [
            .font: style.font(size: min(settings.fontSize, 20), weight: style.bodyWeight),
            .foregroundColor: palette.textColor,
        ])
        ReaderHighlighter.apply(rules, to: text, range: NSRange(location: 0, length: text.length),
                                dark: palette.isDark, vertical: false)
        // 预览用 UILabel：把色块换成系统背景色属性
        text.enumerateAttribute(.readerInlineBox, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if let box = value as? InlineBox { text.addAttribute(.backgroundColor, value: box.color, range: range) }
        }
        return HighlightLabel(text: text)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .background(Color(uiColor: palette.backgroundColor), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }
}

private struct HighlightLabel: UIViewRepresentable {
    let text: NSAttributedString

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    func updateUIView(_ label: UILabel, context: Context) { label.attributedText = text }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UILabel, context: Context) -> CGSize? {
        let width = proposal.width ?? 320
        return CGSize(width: width, height: uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
    }
}

// MARK: - 规则编辑

private struct ReaderHighlightRuleEditor: View {
    @State var rule: ReaderHighlightRule
    let isNew: Bool
    /// 有它时顶部钉一块实时预览（用阅读主题和正文字体画这条规则的效果）
    var settings: ReaderSettings? = nil
    /// 从阅读页打开时的当前书
    var book: ReaderHighlightBookRef? = nil
    @ObservedObject private var store = ReaderHighlightStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var editingDark = false
    @State private var sample = "他说：“你好。”"
    @State private var confirmDelete = false

    private var matchCount: Int {
        guard rule.regexError == nil,
              let regex = try? NSRegularExpression(pattern: rule.pattern, options: rule.ignoreCase ? [.caseInsensitive] : []) else { return 0 }
        return regex.numberOfMatches(in: sample, range: NSRange(location: 0, length: (sample as NSString).length))
    }

    private func hexBinding(_ path: WritableKeyPath<ReaderHighlightRule, String>, fallback: UIColor) -> Binding<Color> {
        Binding(get: { Color(uiColor: UIColor(readerHex: rule[keyPath: path]) ?? fallback) },
                set: { rule[keyPath: path] = UIColor($0).readerHex })
    }

    private var colorPath: WritableKeyPath<ReaderHighlightRule, String> { editingDark ? \.darkColor : \.lightColor }
    private var backgroundPath: WritableKeyPath<ReaderHighlightRule, String> { editingDark ? \.darkBackground : \.lightBackground }

    /// 预览用：这一条规则（不管开没开），正则写错时不画
    private var previewRules: [ReaderHighlightRule] {
        guard !rule.pattern.isEmpty, rule.regexError == nil else { return [] }
        var value = rule
        value.enabled = true
        return [value]
    }

    private var previewSample: String {
        let typed = sample.trimmingCharacters(in: .whitespacesAndNewlines)
        return rule.builtIn || typed.isEmpty ? ReaderHighlightPreview.defaultSample : typed
    }

    var body: some View {
        // 预览钉在顶部（v0.60.8）：调颜色、色块浓度、字号时一直看得到效果；按正在改的浅色 / 深色预览
        MinePage(title: isNew ? "添加规则" : (rule.builtIn ? rule.name : "编辑规则"), pinned: {
            if let settings {
                PinnedPreviewDock(storageKey: "highlightRule.previewCollapsed") {
                    ReaderHighlightPreview(rules: previewRules, settings: settings, systemDark: editingDark,
                                           sample: previewSample, forceDark: editingDark)
                }
            }
        }) {
            MinePageSection(title: "规则", footer: rule.builtIn ? "内置规则的名称和正则不能改。" : (rule.regexError ?? "例如 “[^“”\\n]*” 匹配双引号里的对话。")) {
                if rule.builtIn {
                    HStack { Text("名称"); Spacer(); Text(rule.name).foregroundStyle(.secondary) }.frame(minHeight: 50)
                    MinePageDivider()
                    Text(rule.pattern).font(.system(.footnote, design: .monospaced)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                } else {
                    TextField("名称，例如：对话", text: $rule.name).frame(minHeight: 50)
                    MinePageDivider()
                    TextField("正则", text: $rule.pattern, axis: .vertical)
                        .font(.system(.footnote, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.vertical, 12)
                }
            }
            if !rule.builtIn {
                MinePageSection(title: "试一试", footer: rule.regexError == nil ? "这段文字里有 \(matchCount) 处匹配。" : nil) {
                    TextField("输入一段文字", text: $sample, axis: .vertical).padding(.vertical, 12)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                GlassSegmented(options: [(value: false, title: "浅色主题"), (value: true, title: "深色主题")], selection: $editingDark)
                MinePageSection(title: nil) {
                    Toggle("文字颜色", isOn: Binding(get: { !rule[keyPath: colorPath].isEmpty },
                                                 set: { rule[keyPath: colorPath] = $0 ? (editingDark ? "FFB340" : "F08A00") : "" }))
                        .frame(minHeight: 50)
                    if !rule[keyPath: colorPath].isEmpty {
                        MinePageDivider()
                        ColorPicker("颜色", selection: hexBinding(colorPath, fallback: .orange), supportsOpacity: false)
                            .frame(minHeight: 50)
                    }
                    MinePageDivider()
                    Toggle("背景色块", isOn: Binding(get: { !rule[keyPath: backgroundPath].isEmpty },
                                                 set: { rule[keyPath: backgroundPath] = $0 ? (editingDark ? "FFB340" : "F08A00") : "" }))
                        .frame(minHeight: 50)
                    if !rule[keyPath: backgroundPath].isEmpty {
                        MinePageDivider()
                        ColorPicker("色块颜色", selection: hexBinding(backgroundPath, fallback: .orange), supportsOpacity: false)
                            .frame(minHeight: 50)
                    }
                }
            }
            MinePageSection(title: "样式") {
                if !rule.lightBackground.isEmpty || !rule.darkBackground.isEmpty {
                    ValueSlider(title: "色块浓度", value: $rule.backgroundOpacity, range: 0.05...1, step: 0.05,
                                format: ValueSlider.percent, unit: "%", inputScale: 100)
                    MinePageDivider()
                    ValueSlider(title: "色块圆角", value: $rule.backgroundRadius, range: 0...12, step: 0.5,
                                format: ValueSlider.decimals(1), unit: "pt")
                    MinePageDivider()
                }
                Toggle("加粗", isOn: $rule.bold).frame(minHeight: 50)
                MinePageDivider()
                Toggle("下划线", isOn: $rule.underline).frame(minHeight: 50)
                MinePageDivider()
                ValueSlider(title: "字号", value: $rule.fontScale, range: 0.7...1.5, step: 0.05,
                            format: ValueSlider.decimals(2), unit: "×")
                MinePageDivider()
                ValueSlider(title: "字间距", value: $rule.letterSpacing, range: 0...8, step: 0.5,
                            format: ValueSlider.decimals(1), unit: "pt")
            }
            MinePageSection(title: "生效范围", footer: rule.books.isEmpty ? "对全部书生效。" : "只对列出的书生效，其它书不受影响。") {
                if let book {
                    Toggle("只对《\(book.title)》生效", isOn: Binding(get: { rule.books.contains { $0.id == book.id } }, set: { on in
                        rule.books.removeAll { $0.id == book.id }
                        if on { rule.books.append(book) }
                    }))
                    .frame(minHeight: 50)
                }
                let others = rule.books.filter { $0.id != book?.id }
                ForEach(others, id: \.id) { other in
                    if book != nil || other.id != others.first?.id { MinePageDivider() }
                    HStack {
                        Text("《\(other.title)》").lineLimit(1)
                        Spacer(minLength: 8)
                        Button { rule.books.removeAll { $0.id == other.id } } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("移除《\(other.title)》")
                    }
                    .frame(minHeight: 50)
                }
                if !rule.books.isEmpty {
                    MinePageDivider()
                    Button { rule.books.removeAll() } label: {
                        Label("改为全部书生效", systemImage: "books.vertical")
                            .foregroundStyle(Color.accentColor)
                            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else if book == nil {
                    HStack { Text("范围"); Spacer(); Text("全部书").foregroundStyle(.secondary) }.frame(minHeight: 50)
                }
            }
            MinePageSection(title: "选项", footer: "引号跨段补偿：一段里引号没闭合时高亮到段尾，下一段从段首高亮到闭合引号（只对引号类规则生效）。") {
                Toggle("不跨段匹配", isOn: $rule.noCrossParagraph).frame(minHeight: 50)
                MinePageDivider()
                Toggle("引号跨段补偿", isOn: $rule.quoteCompensation).frame(minHeight: 50)
                MinePageDivider()
                Toggle("忽略大小写", isOn: $rule.ignoreCase).frame(minHeight: 50)
            }
            if !isNew, !rule.builtIn {
                MinePageSection(title: nil) {
                    Button { store.move(rule.id, by: -1) } label: {
                        Label("上移", systemImage: "arrow.up").frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    MinePageDivider()
                    Button { store.move(rule.id, by: 1) } label: {
                        Label("下移", systemImage: "arrow.down").frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    MinePageDivider()
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Label("删除规则", systemImage: "trash").foregroundStyle(.red)
                            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("保存") {
                    var value = rule
                    if value.name.trimmingCharacters(in: .whitespaces).isEmpty { value.name = "自定义规则" }
                    store.save(value)
                    dismiss()
                }
                .fontWeight(.semibold)
                .disabled(rule.regexError != nil)
            }
        }
        .confirmationDialog("删除这条规则？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                store.delete(rule.id)
                dismiss()
            }
            Button("取消", role: .cancel) {}
        }
        .onAppear { editingDark = false }
    }
}

// MARK: - 颜色与 RRGGBB 互转（标题样式、正则高亮共用）

extension UIColor {
    /// "RRGGBB" 或 "#RRGGBB"；其它写法返回 nil
    convenience init?(readerHex: String) {
        var text = readerHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(red: CGFloat((value >> 16) & 0xff) / 255, green: CGFloat((value >> 8) & 0xff) / 255,
                  blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }

    /// "RRGGBB"（sRGB，忽略透明度）
    var readerHex: String {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        let resolved = resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        guard resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return "000000" }
        func channel(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X", channel(red), channel(green), channel(blue))
    }
}

// MARK: - 选中文字一键高亮（v0.67.0）

/// 阅读页选中条「高亮」：把选中的词（人名、地名、关键词）做成一条高亮规则，不用自己写正则。
/// 默认只对当前书生效；同一个词已经有规则时直接改它的样式，也可以在这里删掉。
struct ReaderWordHighlightRequest: Identifiable {
    let id = UUID()
    let term: String
    let book: ReaderHighlightBookRef
}

struct ReaderWordHighlightSheet: View {
    let request: ReaderWordHighlightRequest
    var onSaved: (String) -> Void = { _ in }
    @ObservedObject private var store = ReaderHighlightStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    private enum Mode: Hashable { case text, background, both }

    private static let colors: [(light: String, dark: String)] = [
        ("F08A00", "FFB340"), ("1E7BEF", "64A8FF"), ("2DAF4F", "5DD47E"), ("A64FD6", "C77DEB"),
        ("E5483D", "FF6961"), ("0FA3B1", "4DD0E1"), ("E0457B", "FF7EA8"), ("A0642B", "D6A06A"),
    ]

    /// 已有规则用的是自定义颜色（不在预设里）时，加在预设后面，保存时不会被换掉
    @State private var extra: [(light: String, dark: String)] = []
    @State private var term = ""
    @State private var colorIndex = 0
    @State private var mode = Mode.text
    @State private var bold = false
    @State private var thisBookOnly = true
    @State private var keepBuiltIns = false
    @State private var loaded = false
    @State private var confirmDelete = false

    private var cleanTerm: String {
        String(term.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
    }

    private var pattern: String { NSRegularExpression.escapedPattern(for: cleanTerm) }

    private var scope: [ReaderHighlightBookRef] { thisBookOnly ? [request.book] : [] }

    /// 同一个词、同样范围的已有规则
    private var existing: ReaderHighlightRule? {
        guard !cleanTerm.isEmpty else { return nil }
        return store.rules.first { !$0.builtIn && $0.pattern == pattern && Set($0.books.map(\.id)) == Set(scope.map(\.id)) }
    }

    private var rule: ReaderHighlightRule {
        var value = ReaderHighlightRule(id: existing?.id ?? "custom." + UUID().uuidString, name: cleanTerm, pattern: pattern)
        let pair = palette[min(max(colorIndex, 0), palette.count - 1)]
        value.lightColor = mode == .background ? "" : pair.light
        value.darkColor = mode == .background ? "" : pair.dark
        value.lightBackground = mode == .text ? "" : pair.light
        value.darkBackground = mode == .text ? "" : pair.dark
        value.backgroundOpacity = existing?.backgroundOpacity ?? 0.22
        value.backgroundRadius = existing?.backgroundRadius ?? 3
        value.bold = bold
        value.underline = existing?.underline ?? false
        value.fontScale = existing?.fontScale ?? 1
        value.letterSpacing = existing?.letterSpacing ?? 0
        value.noCrossParagraph = true
        value.quoteCompensation = false
        value.ignoreCase = existing?.ignoreCase ?? false
        value.books = scope
        return value
    }

    private var palette: [(light: String, dark: String)] { Self.colors + extra }

    private var preview: NSAttributedString {
        let dark = colorScheme == .dark
        let word = cleanTerm.isEmpty ? "示例" : cleanTerm
        let sample = "……\(word)走了过来，大家都看向\(word)……"
        let text = NSMutableAttributedString(string: sample, attributes: [
            .font: UIFont.preferredFont(forTextStyle: .body),
            .foregroundColor: UIColor.label,
        ])
        ReaderHighlighter.apply([rule], to: text, range: NSRange(location: 0, length: text.length), dark: dark, vertical: false)
        text.enumerateAttribute(.readerInlineBox, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if let box = value as? InlineBox { text.addAttribute(.backgroundColor, value: box.color, range: range) }
        }
        return text
    }

    var body: some View {
        NavigationStack {
            MinePage(title: "高亮这个词") {
                HighlightLabel(text: preview)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                MinePageSection(title: nil, footer: existing == nil ? "书里所有出现这个词的地方都会按下面的样式显示。" : "这个词已经有高亮规则，保存会更新它的样式。") {
                    TextField("要高亮的词", text: $term)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .frame(minHeight: 50)
                }
                MinePageSection(title: "颜色") {
                    HStack(spacing: 0) {
                        ForEach(palette.indices, id: \.self) { index in
                            let hex = colorScheme == .dark ? palette[index].dark : palette[index].light
                            Button { colorIndex = index } label: {
                                Circle()
                                    .fill(Color(uiColor: UIColor(readerHex: hex) ?? .orange))
                                    .frame(width: 26, height: 26)
                                    .overlay(Circle().strokeBorder(Color.primary.opacity(colorIndex == index ? 0.9 : 0), lineWidth: 2).padding(-4))
                                    .frame(maxWidth: .infinity, minHeight: 50)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("颜色 \(index + 1)")
                            .accessibilityAddTraits(colorIndex == index ? .isSelected : [])
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    GlassSegmented(options: [(value: Mode.text, title: "文字色"), (value: Mode.background, title: "背景色块"),
                                             (value: Mode.both, title: "两者")], selection: $mode)
                    MinePageSection(title: nil) {
                        Toggle("加粗", isOn: $bold).frame(minHeight: 50)
                        MinePageDivider()
                        Toggle("只对《\(request.book.title)》生效", isOn: $thisBookOnly).frame(minHeight: 50)
                    }
                }
                if !store.enabled {
                    MinePageSection(title: nil, footer: "正则高亮现在是关着的，保存后会打开。不勾选时，内置的对话高亮保持不显示。") {
                        Toggle("同时显示对话高亮", isOn: $keepBuiltIns).frame(minHeight: 50)
                    }
                }
                if existing != nil {
                    MinePageSection(title: nil) {
                        Button(role: .destructive) { confirmDelete = true } label: {
                            Label("取消这个词的高亮", systemImage: "trash").foregroundStyle(.red)
                                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        store.addWordRule(rule, keepBuiltIns: keepBuiltIns)
                        onSaved("已高亮「\(cleanTerm)」")
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(cleanTerm.isEmpty)
                }
            }
            .confirmationDialog("取消「\(cleanTerm)」的高亮？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("取消高亮", role: .destructive) {
                    if let existing { store.delete(existing.id) }
                    onSaved("已取消「\(cleanTerm)」的高亮")
                    dismiss()
                }
                Button("保留", role: .cancel) {}
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            term = request.term
            // 这个词已经有规则（本书或全部书）：带出它的范围和样式
            let word = String(request.term.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
            let escaped = NSRegularExpression.escapedPattern(for: word)
            let found = store.rules.first { !$0.builtIn && $0.pattern == escaped && $0.books.map(\.id) == [request.book.id] }
                ?? store.rules.first { !$0.builtIn && $0.pattern == escaped && $0.books.isEmpty }
            if let found {
                thisBookOnly = !found.books.isEmpty
                bold = found.bold
                let light = found.lightColor.isEmpty ? found.lightBackground : found.lightColor
                let dark = found.lightColor.isEmpty ? found.darkBackground : found.darkColor
                if let index = Self.colors.firstIndex(where: { $0.light == light && $0.dark == dark }) {
                    colorIndex = index
                } else if !light.isEmpty || !dark.isEmpty {
                    extra = [(light: light.isEmpty ? dark : light, dark: dark.isEmpty ? light : dark)]
                    colorIndex = Self.colors.count
                }
                mode = found.lightColor.isEmpty ? .background : (found.lightBackground.isEmpty ? .text : .both)
            } else {
                // 默认颜色：轮着用，避免几个人名都是同一个颜色
                let words = store.rules.filter { !$0.builtIn && $0.quotePair == nil }.count
                colorIndex = words % Self.colors.count
            }
        }
    }
}
