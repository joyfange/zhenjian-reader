import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 规则

/// 替换净化规则（字段与 legado 的 ReplaceRule 对应，可直接导入 legado 导出的 JSON）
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

    var displayName: String { name.isEmpty ? pattern : name }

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

// MARK: - 编译好的处理器

/// 一本书当前要用的文字处理：替换净化 + 繁简转换。排版、章节名、全文搜索都走它，保证三处一致。
struct TextProcessor: @unchecked Sendable {
    private struct Compiled {
        let regex: NSRegularExpression?
        let pattern: String
        let replacement: String
        let title: Bool
        let content: Bool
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
                         title: rule.scopeTitle, content: rule.scopeContent)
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
        if let regex = rule.regex {
            return regex.stringByReplacingMatches(in: text, options: [], range: NSRange(location: 0, length: (text as NSString).length),
                                                  withTemplate: rule.replacement)
        }
        return text.replacingOccurrences(of: rule.pattern, with: rule.replacement)
    }

    private static func replace(_ text: NSMutableAttributedString, _ rule: Compiled) {
        let string = text.string as NSString
        guard string.length > 0 else { return }
        let matches: [(NSRange, String)]
        if let regex = rule.regex {
            matches = regex.matches(in: text.string, options: [], range: NSRange(location: 0, length: string.length)).map {
                ($0.range, regex.replacementString(for: $0, in: text.string, offset: 0, template: rule.replacement))
            }
        } else {
            var found: [(NSRange, String)] = []
            var searchRange = NSRange(location: 0, length: string.length)
            while searchRange.length > 0 {
                let range = string.range(of: rule.pattern, options: [], range: searchRange)
                if range.location == NSNotFound || range.length == 0 { break }
                found.append((range, rule.replacement))
                searchRange = NSRange(location: NSMaxRange(range), length: string.length - NSMaxRange(range))
            }
            matches = found
        }
        // 从后往前替换，前面的位置不受影响；含图片的片段不动
        for (range, value) in matches.reversed() where range.length > 0 {
            if string.range(of: "\u{FFFC}", options: [], range: range).location != NSNotFound { continue }
            text.replaceCharacters(in: range, with: value)
        }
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
        if let data = try? Data(contentsOf: fileURL), let decoded = try? JSONDecoder().decode([ReplaceRule].self, from: data) {
            rules = decoded
        } else {
            rules = Self.builtIn
            persist()
        }
    }

    /// 从备份恢复后重新读取
    func reload() {
        isEnabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
        if let data = try? Data(contentsOf: fileURL), let decoded = try? JSONDecoder().decode([ReplaceRule].self, from: data) {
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

    var sortedRules: [ReplaceRule] { rules.sorted { $0.order < $1.order } }

    /// 导入 JSON（legado 导出的规则数组或单条规则，也可以是本软件导出的）；返回导入条数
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
            guard let pattern = item["pattern"] as? String, !pattern.isEmpty else { continue }
            var rule = ReplaceRule()
            rule.name = item["name"] as? String ?? ""
            rule.group = item["group"] as? String ?? ""
            rule.pattern = pattern
            rule.replacement = item["replacement"] as? String ?? ""
            rule.isRegex = Self.bool(item["isRegex"]) ?? true
            rule.scope = item["scope"] as? String ?? ""
            rule.excludeScope = item["excludeScope"] as? String ?? ""
            rule.scopeTitle = Self.bool(item["scopeTitle"]) ?? false
            rule.scopeContent = Self.bool(item["scopeContent"]) ?? true
            rule.isEnabled = Self.bool(item["isEnabled"]) ?? true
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

    /// 导出成 legado 兼容的 JSON 文件
    func exportFile() -> URL? {
        let items: [[String: Any]] = sortedRules.enumerated().map { index, rule in
            ["id": Int(Date().timeIntervalSince1970 * 1000) + index, "name": rule.name, "group": rule.group,
             "pattern": rule.pattern, "replacement": rule.replacement, "isRegex": rule.isRegex,
             "scope": rule.scope, "excludeScope": rule.excludeScope, "scopeTitle": rule.scopeTitle,
             "scopeContent": rule.scopeContent, "isEnabled": rule.isEnabled, "order": rule.order]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: items, options: [.prettyPrinted]) else { return nil }
        let url = FileManager.default.temporaryDirectory.appending(path: "替换规则.json")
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

/// 替换净化：总开关、规则列表（开关、排序、删除）、新建、导入导出
struct ReplaceRulesView: View {
    @ObservedObject private var store = ReplaceRuleStore.shared
    let bookTitle: String?

    @State private var editing: ReplaceRule?
    @State private var message: String?
    @State private var exportURL: URL?

    @State private var deleting: ReplaceRule?

    // 玻璃界面：和「我的」里其他设置页一样的分组卡片
    var body: some View {
        let rules = store.sortedRules
        MinePage(title: "替换净化") {
            MinePageSection(title: nil, footer: "规则按顺序作用于正文（可选章节名），支持正则，可导入 legado 导出的替换规则 JSON。") {
                Toggle("启用替换净化", isOn: $store.isEnabled).frame(minHeight: 50)
            }
            MinePageSection(title: rules.isEmpty ? "规则" : "规则（\(rules.filter(\.isEnabled).count)/\(rules.count) 条启用）",
                            footer: rules.isEmpty ? nil : "点规则编辑；点右侧「…」可以上移、下移或删除。") {
                if rules.isEmpty {
                    Text("还没有规则").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                }
                ForEach(Array(rules.enumerated()), id: \.element.id) { index, rule in
                    if index > 0 { MinePageDivider() }
                    HStack(spacing: 10) {
                        Button {
                            editing = rule
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(rule.displayName).foregroundStyle(.primary).lineLimit(1)
                                Text(summary(rule))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Toggle("", isOn: Binding(get: { rule.isEnabled },
                                                 set: { store.setEnabled($0, for: rule.id) }))
                            .labelsHidden()
                        PopoverMenu(items: rowMenu(rule, index: index, count: rules.count)) {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 30, height: 40)
                                .contentShape(Rectangle())
                        }
                    }
                }
                .opacity(store.isEnabled ? 1 : 0.5)
                MinePageDivider()
                Button { editing = newRule() } label: {
                    Label("新建规则", systemImage: "plus")
                        .foregroundStyle(Color.accentColor)
                        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            MinePageSection(title: "导入与导出") {
                actionRow("从文件导入", icon: "square.and.arrow.down") { importFile() }
                MinePageDivider()
                actionRow("从剪贴板导入", icon: "doc.on.clipboard") { importClipboard() }
                MinePageDivider()
                actionRow("导出全部规则", icon: "square.and.arrow.up") { exportURL = store.exportFile() }
            }
        }
        .sheet(item: $editing) { rule in
            ReplaceRuleEditor(rule: rule) { store.save($0) }
                .glassSheetBackground()
        }
        .sheet(isPresented: Binding(get: { exportURL != nil }, set: { if !$0 { exportURL = nil } })) {
            if let exportURL { ActivitySheet(items: [exportURL]) }
        }
        .confirmationDialog("删除规则「\(deleting?.displayName ?? "")」？",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let rule = deleting, let index = store.sortedRules.firstIndex(where: { $0.id == rule.id }) {
                    store.delete(at: IndexSet(integer: index))
                }
                deleting = nil
            }
            Button("取消", role: .cancel) { deleting = nil }
        }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func rowMenu(_ rule: ReplaceRule, index: Int, count: Int) -> [PopoverMenuItem] {
        var items = [PopoverMenuItem(title: "编辑", icon: "pencil", afterDismiss: true) { editing = rule }]
        if index > 0 {
            items.append(PopoverMenuItem(title: "上移", icon: "arrow.up") {
                store.move(from: IndexSet(integer: index), to: index - 1)
            })
        }
        if index < count - 1 {
            items.append(PopoverMenuItem(title: "下移", icon: "arrow.down") {
                store.move(from: IndexSet(integer: index), to: index + 2)
            })
        }
        items.append(PopoverMenuItem(title: "删除", icon: "trash", destructive: true, afterDismiss: true) { deleting = rule })
        return items
    }

    private func actionRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func summary(_ rule: ReplaceRule) -> String {
        var parts: [String] = []
        if rule.isRegex { parts.append("正则") }
        if !rule.scope.isEmpty { parts.append("限：\(rule.scope)") }
        if rule.scopeTitle { parts.append(rule.scopeContent ? "正文+章节名" : "仅章节名") }
        parts.append(rule.replacement.isEmpty ? "删除" : "→ \(rule.replacement)")
        return parts.joined(separator: " · ")
    }

    private func newRule() -> ReplaceRule {
        ReplaceRule()
    }

    private func importFile() {
        DocumentPicker.shared.present(types: [.json, .plainText, .text], allowsMultiple: false) { urls in
            guard let url = urls.first else { return }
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

    private func report(_ data: Data) {
        do {
            let count = try store.importRules(from: data)
            message = count > 0 ? "导入了 \(count) 条规则" : "没有新规则（可能都已存在或写法有误）"
        } catch {
            message = "不是有效的替换规则 JSON"
        }
    }
}

/// 编辑一条规则，带实时试用
struct ReplaceRuleEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var rule: ReplaceRule
    let onSave: (ReplaceRule) -> Void
    @State private var sample = ""

    private var preview: String {
        guard !sample.isEmpty, rule.validationError == nil else { return "" }
        var test = rule
        test.isEnabled = true
        test.scope = ""
        test.excludeScope = ""
        test.scopeContent = true
        return TextProcessor(rules: [test], bookTitle: "", conversion: .off).content(sample)
    }

    var body: some View {
        NavigationStack {
            Form { Group {
                Section("规则") {
                    TextField("名称（可不填）", text: $rule.name)
                    TextField("替换内容", text: $rule.pattern, axis: .vertical)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField("替换为（留空即删除）", text: $rule.replacement, axis: .vertical)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Toggle("使用正则表达式", isOn: $rule.isRegex)
                    if let error = rule.validationError, !rule.pattern.isEmpty {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                }
                Section {
                    Toggle("作用于正文", isOn: $rule.scopeContent)
                    Toggle("作用于章节名", isOn: $rule.scopeTitle)
                    TextField("只用于这些书（书名，逗号分隔）", text: $rule.scope)
                    TextField("不用于这些书", text: $rule.excludeScope)
                    Toggle("启用", isOn: $rule.isEnabled)
                } header: {
                    Text("范围")
                } footer: {
                    Text("书名包含所填文字即算命中，留空表示所有书。正则里的 $1、$2 可引用分组。")
                }
                Section("试一试") {
                    TextField("输入一段文字", text: $sample, axis: .vertical)
                    if !preview.isEmpty {
                        Text(preview).foregroundStyle(.secondary)
                    }
                }
            }.listRowBackground(GlassListRowBackground()) }
            .scrollContentBackground(.hidden)
            .navigationTitle(rule.name.isEmpty ? "替换规则" : rule.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        onSave(rule)
                        dismiss()
                    }
                    .disabled(rule.validationError != nil || !(rule.scopeContent || rule.scopeTitle))
                }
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
