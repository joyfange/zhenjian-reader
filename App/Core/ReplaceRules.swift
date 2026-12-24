import Foundation
import SwiftUI
import UniformTypeIdentifiers
import JavaScriptCore
import QuartzCore

// MARK: - 规则

/// 替换净化规则（字段与 主流阅读软件 的 ReplaceRule 对应，可直接导入 主流阅读软件 导出的 JSON）
struct ReplaceRule: Codable, Identifiable, Hashable {
    var id = UUID()
    var name = ""
    var group = ""
    var pattern = ""
    var replacement = ""
    var isRegex = true
    /// 只对这些书生效：书名（包含即可），多个用逗号、分号或换行分开；空表示所有书
    var scope = ""
    /// 这些书不生效，写法同上
    var excludeScope = ""
    /// 作用于章节名
    var scopeTitle = false
    /// 作用于正文
    var scopeContent = true
    var isEnabled = true
    var order = 0
    /// 一条规则处理一章最多用的时间（毫秒），超时这一章跳过这条规则（主流阅读软件 的 timeoutMillisecond，默认 3000）
    var timeoutMillisecond = 3000

    var displayName: String { name.isEmpty ? pattern : name }
    /// 替换为 @js: 开头：每处匹配交给脚本处理，脚本里 result 是匹配到的文字，返回值替换它（与 主流阅读软件 相同）
    var isScriptReplacement: Bool { replacement.hasPrefix("@js:") }

    /// 规则是否能用：正则要能编译
    var validationError: String? {
        if pattern.isEmpty { return "替换内容不能为空" }
        if isRegex, (try? NSRegularExpression(pattern: pattern)) == nil { return "正则表达式写法有误" }
        return nil
    }

    func applies(toBook title: String) -> Bool {
        let includes = Self.names(scope)
        if !includes.isEmpty, !includes.contains(where: { title.contains($0) }) { return false }
        let excludes = Self.names(excludeScope)
        return !excludes.contains(where: { title.contains($0) })
    }

    private static func names(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: ",，;；\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

extension ReplaceRule {
    private enum CodingKeys: String, CodingKey {
        case id, name, group, pattern, replacement, isRegex, scope, excludeScope, scopeTitle, scopeContent, isEnabled, order
        case timeoutMillisecond
    }

    /// 缺少的字段用默认值：旧版本保存的规则（没有超时字段）照常读出
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        group = try c.decodeIfPresent(String.self, forKey: .group) ?? ""
        pattern = try c.decodeIfPresent(String.self, forKey: .pattern) ?? ""
        replacement = try c.decodeIfPresent(String.self, forKey: .replacement) ?? ""
        isRegex = try c.decodeIfPresent(Bool.self, forKey: .isRegex) ?? true
        scope = try c.decodeIfPresent(String.self, forKey: .scope) ?? ""
        excludeScope = try c.decodeIfPresent(String.self, forKey: .excludeScope) ?? ""
        scopeTitle = try c.decodeIfPresent(Bool.self, forKey: .scopeTitle) ?? false
        scopeContent = try c.decodeIfPresent(Bool.self, forKey: .scopeContent) ?? true
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        order = try c.decodeIfPresent(Int.self, forKey: .order) ?? 0
        timeoutMillisecond = try c.decodeIfPresent(Int.self, forKey: .timeoutMillisecond) ?? 3000
    }
}

// MARK: - 编译好的处理器

/// 一本书当前要用的文字处理：替换净化 + 繁简转换。排版、章节名、全文搜索都走它，保证三处一致。
struct TextProcessor: @unchecked Sendable {
    private struct Compiled {
        let regex: NSRegularExpression?
        let pattern: String
        let replacement: String
        let title: Bool
        let content: Bool
        /// @js: 后面的脚本；nil 表示普通替换
        let script: String?
        let timeout: TimeInterval
    }

    private let rules: [Compiled]
    let conversion: ChineseConversion

    static let none = TextProcessor(rules: [], conversion: .off)

    private init(rules: [Compiled], conversion: ChineseConversion) {
        self.rules = rules
        self.conversion = conversion
    }

    init(rules source: [ReplaceRule], bookTitle: String, conversion: ChineseConversion) {
        self.conversion = conversion
        rules = source
            .filter { $0.isEnabled && $0.validationError == nil && ($0.scopeTitle || $0.scopeContent) && $0.applies(toBook: bookTitle) }
            .sorted { $0.order < $1.order }
            .map { rule in
                Compiled(regex: rule.isRegex ? try? NSRegularExpression(pattern: rule.pattern, options: [.anchorsMatchLines]) : nil,
                         pattern: rule.pattern, replacement: rule.replacement,
                         title: rule.scopeTitle, content: rule.scopeContent,
                         script: rule.isScriptReplacement ? String(rule.replacement.dropFirst(4)) : nil,
                         timeout: TimeInterval(min(max(rule.timeoutMillisecond, 100), 60_000)) / 1000)
            }
    }

    var isIdentity: Bool { rules.isEmpty && conversion == .off }

    /// 章节名
    func title(_ text: String) -> String {
        var result = text
        for rule in rules where rule.title { result = Self.replace(result, rule) }
        return ChineseConverter.shared.convert(result, mode: conversion)
    }

    /// TXT 正文（纯文本）
    func content(_ text: String) -> String {
        var result = text
        for rule in rules where rule.content { result = Self.replace(result, rule) }
        return ChineseConverter.shared.convert(result, mode: conversion)
    }

    /// EPUB 等富文本正文：原地替换，跳过图片附件
    func content(_ text: NSMutableAttributedString) {
        for rule in rules where rule.content { Self.replace(text, rule) }
        ChineseConverter.shared.convert(text, mode: conversion)
    }

    private static func replace(_ text: String, _ rule: Compiled) -> String {
        guard !text.isEmpty else { return text }
        if rule.regex == nil, rule.script == nil {
            return text.replacingOccurrences(of: rule.pattern, with: rule.replacement)
        }
        guard let matches = edits(in: text, rule) else { return text }
        guard !matches.isEmpty else { return text }
        let result = NSMutableString(string: text)
        for (range, value) in matches.reversed() { result.replaceCharacters(in: range, with: value) }
        return result as String
    }

    /// 每处匹配要换成的文字。超时（主流阅读软件：timeoutMillisecond）返回 nil，这一章跳过这条规则
    private static func edits(in text: String, _ rule: Compiled) -> [(NSRange, String)]? {
        let string = text as NSString
        let deadline = Date().addingTimeInterval(rule.timeout)
        var timedOut = false
        var ranges: [(NSRange, String)] = []
        let script = rule.script.map { ReplaceScript($0) }
        if let regex = rule.regex {
            regex.enumerateMatches(in: text, options: [.reportProgress], range: NSRange(location: 0, length: string.length)) { match, _, stop in
                if Date() > deadline {
                    timedOut = true
                    stop.pointee = true
                    return
                }
                guard let match else { return }
                let value: String
                if let script {
                    value = script.run(string.substring(with: match.range))
                } else {
                    value = regex.replacementString(for: match, in: text, offset: 0, template: rule.replacement)
                }
                ranges.append((match.range, value))
            }
        } else {
            var searchRange = NSRange(location: 0, length: string.length)
            while searchRange.length > 0 {
                if Date() > deadline {
                    timedOut = true
                    break
                }
                let range = string.range(of: rule.pattern, options: [], range: searchRange)
                if range.location == NSNotFound || range.length == 0 { break }
                ranges.append((range, script?.run(string.substring(with: range)) ?? rule.replacement))
                searchRange = NSRange(location: NSMaxRange(range), length: string.length - NSMaxRange(range))
            }
        }
        return timedOut ? nil : ranges
    }

    private static func replace(_ text: NSMutableAttributedString, _ rule: Compiled) {
        let string = text.string as NSString
        guard string.length > 0 else { return }
        guard let matches = edits(in: text.string, rule) else { return }
        // 从后往前替换，前面的位置不受影响；含图片的片段不动
        for (range, value) in matches.reversed() where range.length > 0 {
            if string.range(of: "\u{FFFC}", options: [], range: range).location != NSNotFound { continue }
            text.replaceCharacters(in: range, with: value)
        }
    }
}


/// @js: 替换脚本（与 主流阅读软件 一致）：脚本里 result 是匹配到的文字，脚本最后一个表达式的值替换它。
/// 出错时保留原文，不影响阅读。
/// v0.61.1：每次执行最多 0.5 秒（ScriptSandbox），超时一次就停用这条脚本（其余匹配都保留原文），死循环的规则不再冻住 App
final class ReplaceScript {
    private let source: String
    private let context: JSContext?
    private var failed = false
    /// 超时过：之后不再运行
    private var disabled = false

    init(_ source: String) {
        self.source = source
        context = ScriptSandbox.makeContext()
        context?.exceptionHandler = { [weak self] _, _ in self?.failed = true }
    }

    func run(_ matched: String) -> String {
        guard let context, !disabled else { return matched }
        failed = false
        context.setObject(matched, forKeyedSubscript: "result" as NSString)
        let start = CACurrentMediaTime()
        let value = context.evaluateScript(source)
        if ScriptSandbox.ranOutOfTime(since: start) { disabled = true }
        guard !failed, let value else { return matched }
        if value.isUndefined || value.isNull { return "" }
        return value.toString() ?? matched
    }
}

// MARK: - 存储

@MainActor
final class ReplaceRuleStore: ObservableObject {
    static let shared = ReplaceRuleStore()

    private static let enabledKey = "replace.enabled"

    @Published private(set) var rules: [ReplaceRule] = []
    /// 总开关
    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            revision += 1
        }
    }
    /// 规则或开关每变一次加一，阅读页据此重新排版
    @Published private(set) var revision = 0

    private let fileURL: URL = {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appending(path: "replace_rules.json")
    }()

    private init() {
        isEnabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
        if let data = try? Data(contentsOf: fileURL) {
            // 读不出来时不再立刻写回内置默认（v0.61.1）：原始文件先备份，能读出来的规则留下
            rules = SafeDecode.array(ReplaceRule.self, from: data, name: "replace_rules") ?? Self.builtIn
        } else {
            rules = Self.builtIn
            persist()
        }
    }

    /// 从备份恢复后重新读取
    func reload() {
        isEnabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
        if let data = try? Data(contentsOf: fileURL),
           let decoded = SafeDecode.array(ReplaceRule.self, from: data, name: "replace_rules") {
            rules = decoded
        }
        revision += 1
    }

    func processor(bookTitle: String, conversion: ChineseConversion) -> TextProcessor {
        TextProcessor(rules: isEnabled ? rules : [], bookTitle: bookTitle, conversion: conversion)
    }

    func save(_ rule: ReplaceRule) {
        if let index = rules.firstIndex(where: { $0.id == rule.id }) {
            rules[index] = rule
        } else {
            var added = rule
            added.order = (rules.map(\.order).max() ?? 0) + 1
            rules.append(added)
        }
        changed()
    }

    func setEnabled(_ enabled: Bool, for id: UUID) {
        guard let index = rules.firstIndex(where: { $0.id == id }), rules[index].isEnabled != enabled else { return }
        rules[index].isEnabled = enabled
        changed()
    }

    func delete(at offsets: IndexSet) {
        let sorted = sortedRules
        let ids = Set(offsets.map { sorted[$0].id })
        rules.removeAll { ids.contains($0.id) }
        changed()
    }

    func move(from source: IndexSet, to destination: Int) {
        var sorted = sortedRules
        sorted.move(fromOffsets: source, toOffset: destination)
        for index in sorted.indices { sorted[index].order = index + 1 }
        rules = sorted
        changed()
    }

    func setEnabled(_ enabled: Bool, ids: Set<UUID>) {
        var changedAny = false
        for index in rules.indices where ids.contains(rules[index].id) && rules[index].isEnabled != enabled {
            rules[index].isEnabled = enabled
            changedAny = true
        }
        if changedAny { changed() }
    }

    func delete(_ ids: Set<UUID>) {
        rules.removeAll { ids.contains($0.id) }
        changed()
    }

    func setGroup(_ group: String, ids: Set<UUID>) {
        let value = group.trimmingCharacters(in: .whitespaces)
        for index in rules.indices where ids.contains(rules[index].id) { rules[index].group = value }
        changed()
    }

    func moveToTop(_ ids: Set<UUID>) {
        let sorted = sortedRules
        reorder(sorted.filter { ids.contains($0.id) } + sorted.filter { !ids.contains($0.id) })
    }

    func moveToBottom(_ ids: Set<UUID>) {
        let sorted = sortedRules
        reorder(sorted.filter { !ids.contains($0.id) } + sorted.filter { ids.contains($0.id) })
    }

    /// 按给定顺序重排（拖动排序用，只拖动筛选后的部分时其余规则保持原位）
    func move(ids visible: [UUID], from source: IndexSet, to destination: Int) {
        var moved = visible
        moved.move(fromOffsets: source, toOffset: destination)
        let visibleSet = Set(visible)
        var queue = moved.makeIterator()
        let reordered = sortedRules.map { rule -> ReplaceRule in
            guard visibleSet.contains(rule.id), let next = queue.next(), let target = rules.first(where: { $0.id == next }) else { return rule }
            return target
        }
        reorder(reordered)
    }

    private func reorder(_ list: [ReplaceRule]) {
        var list = list
        for index in list.indices { list[index].order = index + 1 }
        rules = list
        changed()
    }

    @discardableResult
    func duplicate(_ id: UUID) -> ReplaceRule? {
        guard var copy = rules.first(where: { $0.id == id }) else { return nil }
        copy.id = UUID()
        copy.name = (copy.name.isEmpty ? copy.pattern : copy.name) + " 副本"
        copy.order = (rules.map(\.order).max() ?? 0) + 1
        rules.append(copy)
        changed()
        return copy
    }

    var groups: [String] {
        var seen = Set<String>()
        return sortedRules.compactMap { rule in
            let group = rule.group.trimmingCharacters(in: .whitespaces)
            guard !group.isEmpty, seen.insert(group).inserted else { return nil }
            return group
        }
    }

    /// 内置规则里当前缺少的补回来；返回补回的条数
    func restoreBuiltIns() -> Int {
        var next = (rules.map(\.order).max() ?? 0) + 1
        var count = 0
        for rule in Self.builtIn where !rules.contains(where: { $0.pattern == rule.pattern }) {
            var added = rule
            added.id = UUID()
            added.order = next
            next += 1
            rules.append(added)
            count += 1
        }
        if count > 0 { changed() }
        return count
    }

    static func legadoJSON(_ rule: ReplaceRule, index: Int = 0) -> [String: Any] {
        ["id": Int(Date().timeIntervalSince1970 * 1000) + index, "name": rule.name, "group": rule.group,
         "pattern": rule.pattern, "replacement": rule.replacement, "isRegex": rule.isRegex,
         "scope": rule.scope, "excludeScope": rule.excludeScope, "scopeTitle": rule.scopeTitle,
         "scopeContent": rule.scopeContent, "isEnabled": rule.isEnabled, "order": rule.order, "timeoutMillisecond": rule.timeoutMillisecond]
    }

    func jsonText(_ id: UUID) -> String? {
        guard let rule = rules.first(where: { $0.id == id }),
              let data = try? JSONSerialization.data(withJSONObject: Self.legadoJSON(rule), options: [.prettyPrinted, .withoutEscapingSlashes])
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// 解析一条规则的 JSON（编辑页「粘贴规则 JSON」用）
    static func parse(_ text: String) -> ReplaceRule? {
        guard let data = text.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let item = (object as? [String: Any]) ?? (object as? [[String: Any]])?.first
        guard let item else { return nil }
        return rule(from: item)
    }

    private static func rule(from item: [String: Any]) -> ReplaceRule? {
        guard let pattern = item["pattern"] as? String, !pattern.isEmpty else { return nil }
        var rule = ReplaceRule()
        rule.name = item["name"] as? String ?? ""
        rule.group = item["group"] as? String ?? ""
        rule.pattern = pattern
        rule.replacement = item["replacement"] as? String ?? ""
        rule.isRegex = bool(item["isRegex"]) ?? true
        rule.scope = item["scope"] as? String ?? ""
        rule.excludeScope = item["excludeScope"] as? String ?? ""
        rule.scopeTitle = bool(item["scopeTitle"]) ?? false
        rule.scopeContent = bool(item["scopeContent"]) ?? true
        rule.isEnabled = bool(item["isEnabled"]) ?? true
        if let timeout = (item["timeoutMillisecond"] as? NSNumber)?.intValue, timeout > 0 { rule.timeoutMillisecond = timeout }
        return rule
    }

    var sortedRules: [ReplaceRule] { rules.sorted { $0.order < $1.order } }

    /// 导入 JSON（主流阅读软件 导出的规则数组或单条规则，也可以是本软件导出的）；返回导入条数
    func importRules(from data: Data) throws -> Int {
        let object = try JSONSerialization.jsonObject(with: data)
        let items: [[String: Any]]
        if let array = object as? [[String: Any]] {
            items = array
        } else if let single = object as? [String: Any] {
            items = [single]
        } else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var next = (rules.map(\.order).max() ?? 0) + 1
        var imported = 0
        for item in items {
            guard var rule = Self.rule(from: item) else { continue }
            guard rule.validationError == nil else { continue }
            // 同样的规则已经有了就跳过
            if rules.contains(where: { $0.pattern == rule.pattern && $0.replacement == rule.replacement && $0.isRegex == rule.isRegex }) {
                continue
            }
            rule.order = next
            next += 1
            rules.append(rule)
            imported += 1
        }
        if imported > 0 { changed() }
        return imported
    }

    /// 导出成 主流阅读软件 兼容的 JSON 文件；ids 为空时导出全部
    func exportFile(_ ids: Set<UUID> = []) -> URL? {
        let list = ids.isEmpty ? sortedRules : sortedRules.filter { ids.contains($0.id) }
        let items = list.enumerated().map { Self.legadoJSON($0.element, index: $0.offset) }
        guard let data = try? JSONSerialization.data(withJSONObject: items, options: [.prettyPrinted, .withoutEscapingSlashes]) else { return nil }
        let url = FileManager.default.temporaryDirectory.appending(path: ids.isEmpty ? "替换规则.json" : "替换规则（\(list.count) 条）.json")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    private static func bool(_ value: Any?) -> Bool? {
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.boolValue }
        if let text = value as? String { return ["true", "1"].contains(text.lowercased()) }
        return nil
    }

    private func changed() {
        persist()
        revision += 1
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(rules) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    /// 首次使用时内置的几条常用净化规则
    private static let builtIn: [ReplaceRule] = [
        ReplaceRule(name: "去除网址广告",
                    pattern: #"(?i)(?:https?://)?(?:www|m|wap)[.．][a-z0-9-]{2,}[.．](?:com|net|org|cc|cn|la|me|tv|info|co)\b[/a-z0-9._-]*"#,
                    replacement: "", order: 1),
        ReplaceRule(name: "去除翻页提示",
                    pattern: #"[(（]?本章未完[^\n]{0,12}?(?:继续阅读|下一页)[)）]?|[-—]*\s*(?:请)?(?:点击|翻到)?下一页继续阅读\s*[-—]*"#,
                    replacement: "", order: 2),
        ReplaceRule(name: "去除求票求收藏",
                    pattern: #"^[(（【]?(?:求|跪求)(?:月票|推荐票|收藏|订阅|打赏)[^\n]{0,20}$"#,
                    replacement: "", isEnabled: false, order: 3),
        ReplaceRule(name: "省略号统一", pattern: #"\.{3,}|。{3,}|…(?!…)"#, replacement: "……", isEnabled: false, order: 4),
    ]
}

// MARK: - 界面

/// 替换净化（主流阅读软件 + 主流阅读软件）：
/// 主流阅读软件：启用开关、分组、搜索、编辑 / 测试 / 复制 / 删除、拖动排序、从文件 / 网址 / 剪贴板导入、导出全部、规则 JSON 复制粘贴；
/// 主流阅读软件：多选（全选 / 全不选）批量删除并确认、阅读时选中文字直接新建净化规则。
/// 另外：按分组筛选、批量启用停用 / 设分组 / 置顶置底 / 导出、恢复内置规则。
struct ReplaceRulesView: View {
    @ObservedObject private var store = ReplaceRuleStore.shared
    let bookTitle: String?

    @State private var editing: ReplaceRule?
    @State private var message: String?
    @State private var exportURL: URL?
    @State private var search = ""
    @State private var groupFilter: String?
    @State private var isSelecting = false
    @State private var selection = Set<UUID>()
    @State private var pendingDelete: Set<UUID> = []
    @State private var askingURL = false
    @State private var importAddress = ""
    @State private var askingGroup = false
    @State private var groupInput = ""

    private static let ungrouped = "\u{0}未分组"

    private var filtered: [ReplaceRule] {
        let keyword = search.trimmingCharacters(in: .whitespaces)
        return store.sortedRules.filter { rule in
            if let groupFilter {
                if groupFilter == Self.ungrouped {
                    if !rule.group.trimmingCharacters(in: .whitespaces).isEmpty { return false }
                } else if rule.group.trimmingCharacters(in: .whitespaces) != groupFilter {
                    return false
                }
            }
            guard !keyword.isEmpty else { return true }
            return rule.name.localizedCaseInsensitiveContains(keyword) || rule.pattern.localizedCaseInsensitiveContains(keyword)
                || rule.group.localizedCaseInsensitiveContains(keyword) || rule.replacement.localizedCaseInsensitiveContains(keyword)
        }
    }

    var body: some View {
        let rules = filtered
        List {
            Group {
                if !isSelecting {
                    Section {
                        Toggle("启用替换净化", isOn: $store.isEnabled)
                    } footer: {
                        Text("规则按顺序作用于正文（可选章节名），支持正则，可以导入通用格式的净化规则 JSON。关掉后所有规则都不生效，规则本身保留。")
                    }
                }
                if !store.groups.isEmpty {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                groupChip("全部", value: nil)
                                ForEach(store.groups, id: \.self) { groupChip($0, value: $0) }
                                groupChip("未分组", value: Self.ungrouped)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                Section {
                    if rules.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "wand.and.stars").font(.system(size: 30)).foregroundStyle(.secondary)
                            Text(store.rules.isEmpty ? "还没有净化规则" : "没有找到相关规则").font(.headline)
                            Text(store.rules.isEmpty ? "点右上角 + 新建、导入净化规则，或恢复内置规则。阅读时选中文字也能直接新建。" : "换个关键词或分组试试")
                                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                    }
                    ForEach(rules) { rule in
                        SelectableRow(id: rule.id, isSelecting: isSelecting, selection: $selection) {
                            row(rule)
                        }
                    }
                    .onMove { source, destination in
                        store.move(ids: rules.map(\.id), from: source, to: destination)
                    }
                    .moveDisabled(!isSelecting || !search.isEmpty)
                } header: {
                    Text("规则（\(store.rules.filter(\.isEnabled).count)/\(store.rules.count) 条启用）")
                } footer: {
                    if !rules.isEmpty {
                        Text("点规则编辑，点圆点启用或停用，左滑也可以；点「…」测试、复制、置顶或删除。点「选择」可以多选批量操作、拖动排序。")
                    }
                }
                .opacity(store.isEnabled ? 1 : 0.55)
            }
            .glassListRow()
        }
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(isSelecting && search.isEmpty ? .active : .inactive))
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "名称、匹配内容或分组")
        .themePage(.settings)
        .hidesRootTabBar()
        .navigationTitle("替换净化")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                SelectModeButton(isSelecting: $isSelecting, disabled: store.rules.isEmpty) { selection.removeAll() }
            }
            if !isSelecting {
                ToolbarItem(placement: .topBarTrailing) {
                    PopoverMenu(items: addMenu) {
                        Image(systemName: "plus").font(.system(size: 17, weight: .semibold)).frame(width: 34, height: 34)
                    }
                    .accessibilityLabel("新建或导入")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isSelecting {
                BatchSelectionBar(selection: $selection, all: rules.map(\.id), unit: "条", hint: "点规则选择，拖动右侧把手排序", actions: [
                    BatchAction(title: "启用", icon: "checkmark.circle") { store.setEnabled(true, ids: selection) },
                    BatchAction(title: "停用", icon: "nosign") { store.setEnabled(false, ids: selection) },
                    BatchAction(title: "分组", icon: "folder") {
                        groupInput = ""
                        askingGroup = true
                    },
                    BatchAction(title: "置顶", icon: "arrow.up.to.line") { store.moveToTop(selection) },
                    BatchAction(title: "导出", icon: "square.and.arrow.up") { exportURL = store.exportFile(selection) },
                    BatchAction(title: "删除", icon: "trash", destructive: true) { pendingDelete = selection }
                ])
            }
        }
        .sheet(item: $editing) { rule in
            ReplaceRuleEditor(rule: rule, groups: store.groups, bookTitle: bookTitle) { store.save($0) }
                .glassSheetBackground()
        }
        .sheet(isPresented: Binding(get: { exportURL != nil }, set: { if !$0 { exportURL = nil } })) {
            if let exportURL { ActivitySheet(items: [exportURL]) }
        }
        .confirmationDialog(pendingDelete.count == 1 ? "删除这条规则？" : "删除选中的 \(pendingDelete.count) 条规则？",
                            isPresented: Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                store.delete(pendingDelete)
                selection.subtract(pendingDelete)
                pendingDelete = []
            }
            Button("取消", role: .cancel) { pendingDelete = [] }
        } message: {
            Text("内置规则删除后可以用「恢复内置规则」找回。")
        }
        .alert("设置分组", isPresented: $askingGroup) {
            TextField("分组名（留空表示取消分组）", text: $groupInput)
            Button("确定") { store.setGroup(groupInput, ids: selection) }
            Button("取消", role: .cancel) {}
        } message: {
            Text(store.groups.isEmpty ? "给选中的 \(selection.count) 条规则设分组" : "已有分组：" + store.groups.joined(separator: "、"))
        }
        .alert("从网址导入", isPresented: $askingURL) {
            TextField("https://", text: $importAddress)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("导入") { Task { await importFromURL() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("净化规则 JSON 的网址（单条或数组都可以），已有的相同规则会跳过。")
        }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    // MARK: 行

    private func row(_ rule: ReplaceRule) -> some View {
        HStack(spacing: 12) {
            if !isSelecting {
                Button {
                    store.setEnabled(!rule.isEnabled, for: rule.id)
                } label: {
                    Image(systemName: rule.isEnabled ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20))
                        .foregroundStyle(rule.isEnabled ? Color.accentColor : Color.secondary)
                        .frame(width: 28, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(rule.isEnabled ? "停用\(rule.displayName)" : "启用\(rule.displayName)")
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(rule.displayName).foregroundStyle(rule.isEnabled ? Color.primary : Color.secondary).lineLimit(1)
                    if !rule.group.isEmpty {
                        Text(rule.group)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                    }
                }
                Text(summary(rule)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { if !isSelecting { editing = rule } }
            if !isSelecting {
                PopoverMenu(items: rowMenu(rule)) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 40)
                        .contentShape(Rectangle())
                }
            }
        }
        .padding(.vertical, 2)
        .swipeActions(edge: .trailing) {
            if !isSelecting {
                Button("删除", role: .destructive) { pendingDelete = [rule.id] }
                Button(rule.isEnabled ? "停用" : "启用") { store.setEnabled(!rule.isEnabled, for: rule.id) }
                    .tint(rule.isEnabled ? .gray : .accentColor)
            }
        }
    }

    private func groupChip(_ title: String, value: String?) -> some View {
        let selected = groupFilter == value
        return Button {
            groupFilter = value
        } label: {
            Text(title)
                .font(.footnote.weight(selected ? .semibold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? Color.accentColor : Color.primary.opacity(0.07), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func rowMenu(_ rule: ReplaceRule) -> [PopoverMenuItem] {
        [
            PopoverMenuItem(title: "编辑与测试", icon: "pencil", afterDismiss: true) { editing = rule },
            PopoverMenuItem(title: "复制规则 JSON", icon: "doc.on.doc") {
                if let text = store.jsonText(rule.id) {
                    UIPasteboard.general.string = text
                    message = "已复制规则 JSON"
                }
            },
            PopoverMenuItem(title: "复制一份", icon: "plus.square.on.square", afterDismiss: true) {
                if let copy = store.duplicate(rule.id) { editing = copy }
            },
            PopoverMenuItem(title: "置顶", icon: "arrow.up.to.line") { store.moveToTop([rule.id]) },
            PopoverMenuItem(title: "置底", icon: "arrow.down.to.line") { store.moveToBottom([rule.id]) },
            PopoverMenuItem(title: "删除", icon: "trash", destructive: true, afterDismiss: true) { pendingDelete = [rule.id] }
        ]
    }

    private var addMenu: [PopoverMenuItem] {
        [
            PopoverMenuItem(title: "新建规则", icon: "plus", afterDismiss: true) { editing = ReplaceRule() },
            PopoverMenuItem(title: "从文件导入", icon: "square.and.arrow.down", afterDismiss: true) { importFile() },
            PopoverMenuItem(title: "从剪贴板导入", icon: "doc.on.clipboard") { importClipboard() },
            PopoverMenuItem(title: "从网址导入", icon: "link", afterDismiss: true) {
                importAddress = ""
                askingURL = true
            },
            PopoverMenuItem(title: "导出全部规则", icon: "square.and.arrow.up", afterDismiss: true) {
                if let url = store.exportFile() { exportURL = url } else { message = "导出失败" }
            },
            PopoverMenuItem(title: "恢复内置规则", icon: "arrow.counterclockwise") {
                let count = store.restoreBuiltIns()
                message = count > 0 ? "已恢复 \(count) 条内置规则" : "内置规则都在"
            }
        ]
    }

    private func summary(_ rule: ReplaceRule) -> String {
        var parts: [String] = []
        parts.append(rule.isRegex ? "正则" : "文字")
        if !rule.scope.isEmpty { parts.append("限：\(rule.scope)") }
        if !rule.excludeScope.isEmpty { parts.append("除：\(rule.excludeScope)") }
        if rule.scopeTitle { parts.append(rule.scopeContent ? "正文+章节名" : "仅章节名") }
        parts.append(rule.replacement.isEmpty ? "删除「\(rule.pattern.prefix(20))」" : "→ \(rule.replacement)")
        return parts.joined(separator: " · ")
    }

    // MARK: 导入

    private func importFile() {
        DocumentPicker.shared.present(types: [.json, .plainText, .text], allowsMultiple: false) { urls in
            guard let url = urls.first else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                message = "无法读取这个文件"
                return
            }
            report(data)
        }
    }

    private func importClipboard() {
        guard let text = UIPasteboard.general.string, let data = text.data(using: .utf8) else {
            message = "剪贴板里没有文字"
            return
        }
        report(data)
    }

    private func importFromURL() async {
        let address = importAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: address), url.scheme == "http" || url.scheme == "https" else {
            message = "网址无效"
            return
        }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            report(data)
        } catch {
            message = "下载失败：\(error.localizedDescription)"
        }
    }

    private func report(_ data: Data) {
        do {
            let count = try store.importRules(from: data)
            message = count > 0 ? "导入了 \(count) 条规则" : "没有新规则（可能都已存在或写法有误）"
        } catch {
            message = "不是有效的替换规则 JSON"
        }
    }
}

/// 编辑一条规则：基本信息、匹配与替换、作用范围、测试（带书名判断范围）、复制 / 粘贴规则 JSON、放弃修改确认
struct ReplaceRuleEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var rule: ReplaceRule
    var groups: [String] = []
    var bookTitle: String? = nil
    let onSave: (ReplaceRule) -> Void
    @State private var original: ReplaceRule?
    @State private var sample = ""
    @State private var testTitle = ""
    @State private var testBook = ""
    @State private var confirmDiscard = false
    @State private var message: String?

    private var testResult: (content: String, title: String, applies: Bool)? {
        guard !(sample.isEmpty && testTitle.isEmpty), rule.validationError == nil else { return nil }
        var test = rule
        test.isEnabled = true
        let applies = test.applies(toBook: testBook)
        let processor = TextProcessor(rules: [test], bookTitle: testBook, conversion: .off)
        return (processor.content(sample), processor.title(testTitle), applies)
    }

    var body: some View {
        NavigationStack {
            Form { Group {
                Section("基本信息") {
                    TextField("名称（可不填）", text: $rule.name)
                    HStack {
                        TextField("分组（可不填）", text: $rule.group)
                        if !groups.isEmpty {
                            PopoverMenu(items: groups.map { group in
                                PopoverMenuItem(title: group, checked: rule.group == group) { rule.group = group }
                            }) {
                                Image(systemName: "chevron.up.chevron.down").foregroundStyle(.secondary).frame(width: 30, height: 30)
                            }
                        }
                    }
                    Toggle("启用", isOn: $rule.isEnabled)
                }
                Section {
                    Toggle("使用正则表达式", isOn: $rule.isRegex)
                    TextField("匹配内容", text: $rule.pattern, axis: .vertical)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField("替换为（留空即删除）", text: $rule.replacement, axis: .vertical)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    if let error = rule.validationError, !rule.pattern.isEmpty {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                } header: {
                    Text("匹配与替换")
                } footer: {
                    Text("正则替换可以用 $1、$2 引用分组；不用正则时按文字原样匹配。替换为以 @js: 开头时按脚本处理：result 是匹配到的文字，脚本的返回值替换它，例如 @js:result.replace(/\\s+/g, \"\")。")
                }
                Section {
                    Toggle("作用于正文", isOn: $rule.scopeContent)
                    Toggle("作用于章节名", isOn: $rule.scopeTitle)
                    TextField("只用于这些书（书名，逗号分隔）", text: $rule.scope)
                    TextField("不用于这些书", text: $rule.excludeScope)
                } header: {
                    Text("作用范围")
                } footer: {
                    Text("书名包含所填文字即算命中，留空表示所有书。规则按列表顺序依次执行。")
                }
                Section {
                    HStack {
                        Text("排序编号")
                        Spacer()
                        TextField("0", value: $rule.order, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 120)
                    }
                    HStack {
                        Text("超时（毫秒）")
                        Spacer()
                        TextField("3000", value: $rule.timeoutMillisecond, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 120)
                    }
                } header: {
                    Text("执行")
                } footer: {
                    Text("编号小的先执行，也可以在列表里拖动排序。一条规则处理一章超过设定时间就跳过，避免写错的正则卡住阅读，范围 100 - 60000。")
                }
                Section {
                    TextField("书名（用来判断作用范围，可不填）", text: $testBook)
                    TextField("章节名（可不填）", text: $testTitle)
                    TextField("测试正文", text: $sample, axis: .vertical)
                        .lineLimit(3...10)
                    if let result = testResult {
                        if !result.applies {
                            Text("这本书不在规则的作用范围内，结果保持原文。").font(.footnote).foregroundStyle(.orange)
                        } else if result.content == sample && result.title == testTitle {
                            Text("没有改变文字（请检查匹配内容和作用范围）").font(.footnote).foregroundStyle(.secondary)
                        } else {
                            if rule.scopeTitle, !testTitle.isEmpty {
                                Text("章节名：" + (result.title.isEmpty ? "（空）" : result.title)).font(.footnote)
                            }
                            if rule.scopeContent, !sample.isEmpty {
                                Text(result.content.isEmpty ? "（正文为空）" : result.content).font(.footnote)
                            }
                        }
                    }
                } header: {
                    Text("测试")
                } footer: {
                    Text("结果按当前填写的内容实时计算，不用先保存。")
                }
            }.glassListRow() }
            .scrollContentBackground(.hidden)
            .navigationTitle(rule.name.isEmpty ? "净化规则" : rule.name)
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(original != nil && original != rule)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") {
                        if let original, original != rule { confirmDiscard = true } else { dismiss() }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    PopoverMenu(items: [
                        PopoverMenuItem(title: "复制规则 JSON", icon: "doc.on.doc") {
                            if let data = try? JSONSerialization.data(withJSONObject: ReplaceRuleStore.legadoJSON(rule),
                                                                      options: [.prettyPrinted, .withoutEscapingSlashes]) {
                                UIPasteboard.general.string = String(data: data, encoding: .utf8)
                                message = "已复制规则 JSON"
                            }
                        },
                        PopoverMenuItem(title: "粘贴规则 JSON", icon: "doc.on.clipboard") {
                            guard let text = UIPasteboard.general.string, var pasted = ReplaceRuleStore.parse(text) else {
                                message = "剪贴板里不是净化规则 JSON"
                                return
                            }
                            pasted.id = rule.id
                            pasted.order = rule.order
                            rule = pasted
                        }
                    ]) {
                        Image(systemName: "ellipsis.circle").frame(width: 34, height: 34)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        onSave(rule)
                        dismiss()
                    }
                    .disabled(rule.validationError != nil || !(rule.scopeContent || rule.scopeTitle))
                }
            }
            .onAppear {
                if original == nil { original = rule }
                if testBook.isEmpty, let bookTitle { testBook = bookTitle }
            }
            .confirmationDialog("放弃未保存的修改？", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("放弃修改", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) {}
            }
            .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好", role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
        }
    }
}

/// 系统分享面板
struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
