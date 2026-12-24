import Foundation
import JavaScriptCore
import QuartzCore

// MARK: - TXT 目录规则（合并 主流阅读软件 与 主流阅读软件）
//
// - 字段与 主流阅读软件 的 TxtTocRule 一致（name / rule / replacement / example / serialNumber / enable），
//   也读 主流阅读软件 MD3 与 主流阅读软件 的 chapterRule、volumeRule，导入导出可以直接互通。
// - 列表里的规则全部可以编辑、启用 / 停用、排序、删除；内置规则删掉后可以「恢复内置规则」。
// - 自动分章：所有启用的规则各自匹配，找到章节最多的那条胜出，数量相同取靠前的（主流阅读软件）。
// - 分卷正则：卷名只在后面紧跟章节标题时才算一章（主流阅读软件）。
// - 标题处理 JavaScript：用 result 拿到标题，返回新标题（主流阅读软件 的 replacement）。

struct TXTTocRule: Identifiable, Hashable {
    var id = UUID()
    var name: String
    /// 章节正则（多行模式，和 主流阅读软件 一样不自动加 ^）
    var rule: String
    /// 分卷正则（可空）
    var volumeRule: String = ""
    /// 标题处理 JavaScript（可空）
    var replacement: String = ""
    var example: String = ""
    var enable = true
    /// 内置规则的标识（恢复内置规则时用）；自己建的为 nil
    var builtin: String? = nil
    /// 从 主流阅读软件 导入时的原 id（再次导入同一条时更新而不是重复添加）
    var legadoID: Int64? = nil

    var isBuiltin: Bool { builtin != nil }

    /// 正则是否都能编译；返回错误说明
    var validationError: String? {
        let chapter = rule.trimmingCharacters(in: .whitespacesAndNewlines)
        if chapter.isEmpty { return "章节正则不能为空" }
        do { _ = try NSRegularExpression(pattern: rule, options: [.anchorsMatchLines]) } catch {
            return "章节正则有误：\(error.localizedDescription)"
        }
        if !volumeRule.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            do { _ = try NSRegularExpression(pattern: volumeRule, options: [.anchorsMatchLines]) } catch {
                return "分卷正则有误：\(error.localizedDescription)"
            }
        }
        return nil
    }
}

extension TXTTocRule: Codable {
    private enum CodingKeys: String, CodingKey {
        case uuid, id, name, rule, chapterRule, volumeRule, replacement, example, enable, builtin, serialNumber
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let uuid = try? c.decodeIfPresent(UUID.self, forKey: .uuid) {
            id = uuid
        } else {
            id = UUID()
        }
        // 主流阅读软件 的 id 是数字（有时写成字符串）
        if let number = try? c.decodeIfPresent(Int64.self, forKey: .id) {
            legadoID = number
        } else if let text = try? c.decodeIfPresent(String.self, forKey: .id), let number = Int64(text) {
            legadoID = number
        }
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        rule = (try? c.decodeIfPresent(String.self, forKey: .rule)) ?? (try? c.decodeIfPresent(String.self, forKey: .chapterRule)) ?? ""
        if rule.isEmpty { rule = (try? c.decodeIfPresent(String.self, forKey: .chapterRule)) ?? "" }
        volumeRule = (try? c.decodeIfPresent(String.self, forKey: .volumeRule)) ?? ""
        replacement = (try? c.decodeIfPresent(String.self, forKey: .replacement)) ?? ""
        example = (try? c.decodeIfPresent(String.self, forKey: .example)) ?? ""
        enable = (try? c.decodeIfPresent(Bool.self, forKey: .enable)) ?? true
        builtin = try? c.decodeIfPresent(String.self, forKey: .builtin)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .uuid)
        try c.encodeIfPresent(legadoID, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(rule, forKey: .rule)
        try c.encode(volumeRule, forKey: .volumeRule)
        try c.encode(replacement, forKey: .replacement)
        try c.encode(example, forKey: .example)
        try c.encode(enable, forKey: .enable)
        try c.encodeIfPresent(builtin, forKey: .builtin)
    }
}

/// 主流阅读软件 格式导出（主流阅读软件、主流阅读软件 MD3、主流阅读软件 都能导入）
private struct LegadoTocRuleExport: Encodable {
    let id: Int64
    let name: String
    let rule: String
    let chapterRule: String
    let volumeRule: String
    let replacement: String
    let example: String
    let serialNumber: Int
    let enable: Bool
}

// MARK: - 标题处理 JavaScript

/// v0.61.1：每次执行最多 0.5 秒（ScriptSandbox），超时一次就停用（其余标题保持原样），死循环的脚本不再卡住导入
struct TitleProcessor {
    private final class State { var disabled = false }
    private let context: JSContext?
    private let script: String
    private let state = State()

    init(script: String) {
        let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
        self.script = trimmed.hasPrefix("@js:") ? String(trimmed.dropFirst(4)) : trimmed
        context = trimmed.isEmpty ? nil : ScriptSandbox.makeContext()
    }

    func process(_ title: String) -> String {
        guard let context, !script.isEmpty, !state.disabled else { return title }
        context.exception = nil
        context.setObject(title, forKeyedSubscript: "result" as NSString)
        context.setObject(title, forKeyedSubscript: "title" as NSString)
        let start = CACurrentMediaTime()
        let evaluated = context.evaluateScript(script)
        if ScriptSandbox.ranOutOfTime(since: start) { state.disabled = true }
        guard let value = evaluated, context.exception == nil,
              !value.isUndefined, !value.isNull, let text = value.toString() else { return title }
        let output = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return output.isEmpty ? title : output
    }
}

// MARK: - 内置规则

enum TXTTocRuleDefaults {
    private static let blank = #"^[ \t\u3000]*"#
    private static let digits = "0-9０-９零〇一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟"
    private static let space = #"[ \t\u3000]"#
    private static let legadoNumerals = #"[\d〇零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]"#
    private static let volume = #"^[ \t\u3000]*第[0-9０-９零〇一二两三四五六七八九十百千万]{1,6}[卷部篇][^\n]{0,30}$"#

    /// 新装时的默认规则：前四条是原来的自动识别（默认启用），后面是可手动选用的格式和 主流阅读软件 的默认规则（默认停用）
    static let rules: [TXTTocRule] = [
        TXTTocRule(name: "第X章（含序章、番外）",
                   rule: blank + "(?:第[\(digits)]{1,9}[章节回卷集部篇幕话][^\\n]{0,40}|(?:序章|序言|序幕|楔子|引子|引言|前言|尾声|后记|终章|番外|完本感言)[^\\n]{0,30})$",
                   example: "楔子\n第一章 标题\n番外一", builtin: "zj.chapter"),
        TXTTocRule(name: "Chapter / Prologue",
                   rule: blank + #"(?:(?i:chapter)[ \t]*[0-9IVXLC]{1,6}\b[^\n]{0,40}|(?i:prologue|epilogue)[^\n]{0,30})$"#,
                   example: "Prologue\nChapter 1 The Beginning", builtin: "zj.english"),
        TXTTocRule(name: "数字 + 分隔符 + 标题",
                   rule: blank + #"[0-9０-９]{1,4}[、.．:：][ \t\u3000]*[^\n]{1,30}$"#,
                   example: "1、标题\n12. 标题", builtin: "zj.number"),
        TXTTocRule(name: "正文 + 数字 + 标题",
                   rule: blank + #"(?:正文)?[ \t]*[0-9]{1,4}[ \t\u3000]+[^\n]{1,30}$"#,
                   example: "正文 12 标题", builtin: "zj.body"),
        TXTTocRule(name: "第X卷 + 第X章（分卷）",
                   rule: blank + "第[\(digits)]{1,9}[章节回][^\\n]{0,40}$", volumeRule: volume,
                   example: "第一卷 起程\n第1章 开始", enable: false, builtin: "zj.volume"),
        TXTTocRule(name: "章 + 序号（无「第」）",
                   rule: blank + "[章卷][\(digits)]{1,8}(?:\(space)|[:：、.．])[^\\n]{0,30}$",
                   example: "章一 标题\n卷三：标题", enable: false, builtin: "zj.zhang"),
        TXTTocRule(name: "纯数字标题", rule: blank + "[0-9０-９]{1,5}\(space)*$",
                   example: "1\n12\n0012", enable: false, builtin: "zj.pureNumber"),
        TXTTocRule(name: "中文数字 + 分隔符 + 标题",
                   rule: blank + "[零〇一二两三四五六七八九十百千]{1,6}[、.．:：]\(space)*[^\\n]{1,30}$",
                   example: "一、标题\n十二．标题", enable: false, builtin: "zj.cnNumber"),
        TXTTocRule(name: "Chapter / Part / Section",
                   rule: blank + #"(?i:chapter|part|section|episode|book|volume)[ \t]*[0-9IVXLC]{1,6}\b[^\n]{0,40}$"#,
                   example: "Chapter 1\nPart IV", enable: false, builtin: "zj.part"),
        TXTTocRule(name: "特殊符号 + 标题", rule: blank + #"[【〔〖「『〈［\[☆★◆◇●○■□§][^\n]{1,30}$"#,
                   example: "【第一章】\n☆标题", enable: false, builtin: "zj.symbol"),
        TXTTocRule(name: "括号序号 + 标题", rule: blank + "[（(][\(digits)]{1,6}[)）][^\\n]{0,30}$",
                   example: "（一）标题\n(12) 标题", enable: false, builtin: "zj.bracket"),
        TXTTocRule(name: "书名 + 序号",
                   rule: blank + #"[^\n\s]{2,15}?"# + "\(space)*[（(]?[\(digits)]{1,6}[)）]?\(space)*$",
                   example: "某某书 12\n某某书（十二）", enable: false, builtin: "zj.titleNumber"),
        // 以下为 主流阅读软件 的默认目录规则（正则来自 主流阅读软件 的默认数据）
        TXTTocRule(name: "目录（去空白）",
                   rule: #"(?<=[　\s])(?:序章|楔子|正文(?!完|结)|终章|后记|尾声|番外|第\s{0,4}"# + legadoNumerals + #"+?\s{0,4}(?:章|节(?!课)|卷|集(?![合和]))).{0,30}$"#,
                   volumeRule: #"第\s{0,4}"# + legadoNumerals + #"+?\s{0,4}(?:卷|集(?![合和]))"#,
                   example: "　第一章 前面有空白", enable: false, builtin: "legado.-1", legadoID: -1),
        TXTTocRule(name: "目录",
                   rule: #"^[ 　\t]{0,4}(?:序章|楔子|正文(?!完|结)|终章|后记|尾声|番外|第\s{0,4}"# + legadoNumerals + #"+?\s{0,4}(?:章|节(?!课)|卷|集(?![合和])|部(?![分赛游])|篇(?!张))).{0,30}$"#,
                   volumeRule: #"第\s{0,4}"# + legadoNumerals + #"+?\s{0,4}(?:卷|集(?![合和]))"#,
                   example: "第一章 标准格式", enable: false, builtin: "legado.-2", legadoID: -2),
        TXTTocRule(name: "目录（含简介）",
                   rule: #"(?<=[　\s])(?:(?:内容|文章)?简介|文案|前言|序章|楔子|正文(?!完|结)|终章|后记|尾声|番外|第\s{0,4}"# + legadoNumerals + #"+?\s{0,4}(?:章|节(?!课)|卷|集(?![合和])|部(?![分赛游])|回(?![合来事去])|场(?![和合比电是])|篇(?!张))).{0,30}$"#,
                   example: "简介 某某", enable: false, builtin: "legado.-3", legadoID: -3),
        TXTTocRule(name: "目录（古典、轻小说备用）",
                   rule: #"^[ 　\t]{0,4}(?:序章|楔子|正文(?!完|结)|终章|后记|尾声|番外|第\s{0,4}"# + legadoNumerals + #"+?\s{0,4}(?:章|节(?!课)|卷|集(?![合和])|部(?![分赛游])|回(?![合来事去])|场(?![和合比电是])|话|篇(?!张))).{0,30}$"#,
                   example: "第一回 / 第一话", enable: false, builtin: "legado.-4", legadoID: -4),
        TXTTocRule(name: "数字（纯数字标题）", rule: #"(?<=[　\s])\d+\.?[ 　\t]{0,4}$"#,
                   example: "12", enable: false, builtin: "legado.-5", legadoID: -5),
        TXTTocRule(name: "大写数字（纯数字标题）",
                   rule: #"(?<=[　\s])[零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]{1,12}[ 　\t]{0,4}$"#,
                   example: "一百七十", enable: false, builtin: "legado.-6", legadoID: -6),
        TXTTocRule(name: "数字 分隔符 标题",
                   rule: #"^[ 　\t]{0,4}\d{1,5}[:：,.， 、_—\-]?.{1,30}$"#,
                   example: "1、标题\n02美好的明天", enable: false, builtin: "legado.-8", legadoID: -8),
        TXTTocRule(name: "大写数字 分隔符 标题",
                   rule: #"^[ 　\t]{0,4}(?:序章|楔子|正文(?!完|结)|终章|后记|尾声|番外|[零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]{1,8}章?)[ 、_—\-].{1,30}$"#,
                   example: "一、标题\n二十四章 标题", enable: false, builtin: "legado.-9", legadoID: -9),
        TXTTocRule(name: "正文 标题 / 序号", rule: #"^[ 　\t]{0,4}正文[ 　]{1,4}.{0,20}$"#,
                   example: "正文 标题", enable: false, builtin: "legado.-11", legadoID: -11),
        TXTTocRule(name: "Chapter / Section / Part / Episode 序号 标题",
                   rule: #"^[ 　\t]{0,4}(?:[Cc]hapter|[Ss]ection|[Pp]art|ＰＡＲＴ|[Nn][oO][.、]|[Ee]pisode|(?:内容|文章)?简介|文案|前言|序章|楔子|正文(?!完|结)|终章|后记|尾声|番外)\s{0,4}\d{1,4}.{0,30}$"#,
                   example: "Chapter 1 Title", enable: false, builtin: "legado.-12", legadoID: -12),
        TXTTocRule(name: "特殊符号 序号 标题",
                   rule: #"(?<=[\s　])[【〔〖「『〈［\[](?:第|[Cc]hapter)[\d零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]{1,10}[章节].{0,20}$"#,
                   example: "【第一章 标题", enable: false, builtin: "legado.-14", legadoID: -14),
        TXTTocRule(name: "特殊符号 标题（单个）",
                   rule: #"(?<=[\s　]{0,4})(?:[☆★✦✧].{1,30}|(?:内容|文章)?简介|文案|前言|序章|楔子|正文(?!完|结)|终章|后记|尾声|番外)[ 　]{0,4}$"#,
                   example: "☆、晋江常见格式", enable: false, builtin: "legado.-16", legadoID: -16),
        TXTTocRule(name: "章 / 卷 序号 标题",
                   rule: #"^[ \t　]{0,4}(?:(?:内容|文章)?简介|文案|前言|序章|楔子|正文(?!完|结)|终章|后记|尾声|番外|[卷章][\d零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]{1,8})[ 　]{0,4}.{0,30}$"#,
                   example: "卷五 标题", enable: false, builtin: "legado.-17", legadoID: -17),
        TXTTocRule(name: "顶格标题", rule: #"^\S.{1,20}$"#,
                   example: "20 字以内顶格写的都是标题", enable: false, builtin: "legado.-18", legadoID: -18),
        TXTTocRule(name: "书名 括号 序号",
                   rule: #"^[一-龥]{1,20}[ 　\t]{0,4}[(（][\d〇零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]{1,8}[)）][ 　\t]{0,4}$"#,
                   example: "标题(12)", enable: false, builtin: "legado.-22", legadoID: -22),
        TXTTocRule(name: "书名 序号",
                   rule: #"^[一-龥]{1,20}[ 　\t]{0,4}[\d〇零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]{1,8}[ 　\t]{0,4}$"#,
                   example: "标题124", enable: false, builtin: "legado.-23", legadoID: -23),
        TXTTocRule(name: "特定字符 标题 特定符号", rule: #"(?<=\={3,6}).{1,40}?(?=\=)"#,
                   example: "===标题===", enable: false, builtin: "legado.-24", legadoID: -24),
        TXTTocRule(name: "字数分割 分节阅读",
                   rule: #"(?<=[ 　\t]{0,4})(?:.{0,15}分[页节章段]阅读[-_ ]|第\s{0,4}[\d零一二两三四五六七八九十百千万]{1,6}\s{0,4}[页节]).{0,30}$"#,
                   example: "分节阅读\n第一页", enable: false, builtin: "legado.-25", legadoID: -25),
        TXTTocRule(name: "通用规则（激进）",
                   rule: #"(?im)^.{0,6}(?:[引楔]子|正文(?!完|结)|[引序前]言|[序终]章|扉页|[上中下][部篇卷]|卷首语|后记|尾声|番外|={2,4}|第\s{0,4}[\d〇零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]+?\s{0,4}(?:章|节(?!课)|卷|页[、 　]|集(?![合和])|部(?![分是门落])|篇(?!张))).{0,40}$|^.{0,6}[\d〇零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟a-z]{1,8}[、. 　].{0,20}$"#,
                   example: "适配更多非常用格式", enable: false, builtin: "legado.-26", legadoID: -26)
    ]
}

// MARK: - 存储

@MainActor
final class TXTTocRuleStore: ObservableObject {
    static let shared = TXTTocRuleStore()
    nonisolated static let key = "toc.rules.v2"
    nonisolated static let legacyKey = "toc.savedRules"

    @Published private(set) var rules: [TXTTocRule]

    private init() {
        rules = Self.snapshot()
        if UserDefaults.standard.data(forKey: Self.key) == nil { save() }
    }

    /// 当前规则（导入书籍可能在后台线程，直接读存储；还没有存过时给默认规则 + 旧版「我的规则」）
    nonisolated static func snapshot() -> [TXTTocRule] {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: key), let decoded = SafeDecode.array(TXTTocRule.self, from: data, name: "toc_rules") {
            return decoded
        }
        var result = TXTTocRuleDefaults.rules
        // 旧版「我的规则」：正则当时会自动加 ^，迁移时补上
        struct Legacy: Decodable { var name: String?; var pattern: String?; var example: String?; var isEnabled: Bool? }
        if let data = defaults.data(forKey: legacyKey), let legacy = try? JSONDecoder().decode([Legacy].self, from: data) {
            for item in legacy {
                guard let pattern = item.pattern, !pattern.isEmpty else { continue }
                result.append(TXTTocRule(name: item.name ?? "我的规则", rule: "^(?:" + pattern + ")",
                                         example: item.example ?? "", enable: item.isEnabled ?? true))
            }
        }
        return result
    }

    var enabledCount: Int { rules.filter(\.enable).count }

    func rule(_ id: UUID) -> TXTTocRule? { rules.first { $0.id == id } }

    func upsert(_ rule: TXTTocRule) {
        if let index = rules.firstIndex(where: { $0.id == rule.id }) {
            rules[index] = rule
        } else {
            rules.append(rule)
        }
        save()
    }

    func delete(_ ids: Set<UUID>) {
        rules.removeAll { ids.contains($0.id) }
        save()
    }

    func setEnabled(_ enabled: Bool, ids: Set<UUID>) {
        for index in rules.indices where ids.contains(rules[index].id) { rules[index].enable = enabled }
        save()
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        rules.move(fromOffsets: source, toOffset: destination)
        save()
    }

    func move(_ id: UUID, by offset: Int) {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard rules.indices.contains(target) else { return }
        rules.swapAt(index, target)
        save()
    }

    func moveToTop(_ ids: Set<UUID>) {
        let picked = rules.filter { ids.contains($0.id) }
        rules = picked + rules.filter { !ids.contains($0.id) }
        save()
    }

    func moveToBottom(_ ids: Set<UUID>) {
        let picked = rules.filter { ids.contains($0.id) }
        rules = rules.filter { !ids.contains($0.id) } + picked
        save()
    }

    /// 复制一条（放在原规则下面），返回副本
    @discardableResult
    func duplicate(_ id: UUID) -> TXTTocRule? {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = rules[index]
        copy.id = UUID()
        copy.builtin = nil
        copy.legadoID = nil
        copy.name += " 副本"
        rules.insert(copy, at: index + 1)
        save()
        return copy
    }

    /// 恢复内置规则：删掉的加回来，改过的内置规则恢复原样（自己建的规则不动）
    func restoreDefaults() -> Int {
        var restored = 0
        for (order, builtin) in TXTTocRuleDefaults.rules.enumerated() {
            if let index = rules.firstIndex(where: { $0.builtin == builtin.builtin }) {
                var value = builtin
                value.id = rules[index].id
                if rules[index] != value { rules[index] = value; restored += 1 }
            } else {
                rules.insert(builtin, at: min(order, rules.count))
                restored += 1
            }
        }
        save()
        return restored
    }

    /// 导入 主流阅读软件 / 主流阅读软件 / 本软件导出的目录规则 JSON（数组或单条）；返回导入或更新的条数
    func importData(_ data: Data) throws -> Int {
        let decoded: [TXTTocRule]
        if let list = try? JSONDecoder().decode([TXTTocRule].self, from: data) {
            decoded = list
        } else {
            decoded = [try JSONDecoder().decode(TXTTocRule.self, from: data)]
        }
        var count = 0
        for var item in decoded where !item.rule.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard item.validationError == nil else { continue }
            if item.name.trimmingCharacters(in: .whitespaces).isEmpty { item.name = "导入的规则" }
            if let legadoID = item.legadoID, let index = rules.firstIndex(where: { $0.legadoID == legadoID }) {
                item.id = rules[index].id
                item.builtin = rules[index].builtin
                rules[index] = item
            } else if let index = rules.firstIndex(where: { $0.rule == item.rule && $0.volumeRule == item.volumeRule }) {
                item.id = rules[index].id
                item.builtin = rules[index].builtin
                rules[index] = item
            } else {
                item.id = UUID()
                item.builtin = nil
                rules.append(item)
            }
            count += 1
        }
        if count > 0 { save() }
        return count
    }

    /// 导出为 主流阅读软件 格式 JSON；ids 为空时导出全部
    func exportFile(_ ids: Set<UUID> = []) -> URL? {
        let base = Int64(Date().timeIntervalSince1970 * 1000)
        let picked = ids.isEmpty ? rules : rules.filter { ids.contains($0.id) }
        let items = picked.enumerated().map { index, rule in
            LegadoTocRuleExport(id: rule.legadoID ?? (base + Int64(index)), name: rule.name, rule: rule.rule,
                                chapterRule: rule.rule, volumeRule: rule.volumeRule, replacement: rule.replacement,
                                example: rule.example, serialNumber: index + 1, enable: rule.enable)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(items) else { return nil }
        let url = FileManager.default.temporaryDirectory.appending(path: "txtTocRule.json")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(rules) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}
