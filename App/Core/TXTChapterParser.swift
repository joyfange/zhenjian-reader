import Foundation

/// TXT 自动分章。多组目录规则各自匹配，取命中最多的一组；都不命中时按字数切分。
enum TXTChapterParser {
    struct RuleSet {
        let name: String
        let patterns: [String]
    }

    private static let blank = #"[ \t\u3000]*"#

    static let ruleSets: [RuleSet] = [
        RuleSet(name: "第X章", patterns: [
            blank + #"第[0-9０-９零〇一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]{1,9}[章节回卷集部篇幕话][^\n]{0,40}$"#,
            blank + #"(?:序章|序言|序幕|楔子|引子|引言|前言|尾声|后记|终章|番外|完本感言)[^\n]{0,30}$"#,
        ]),
        RuleSet(name: "Chapter", patterns: [
            blank + #"(?i:chapter)[ \t]*[0-9IVXLC]{1,6}\b[^\n]{0,40}$"#,
            blank + #"(?i:prologue|epilogue)[^\n]{0,30}$"#,
        ]),
        RuleSet(name: "数字标题", patterns: [
            blank + #"[0-9０-９]{1,4}[、.．:：][ \t\u3000]*[^\n]{1,30}$"#,
        ]),
        RuleSet(name: "正文 + 数字", patterns: [
            blank + #"(?:正文)?[ \t]*[0-9]{1,4}[ \t\u3000]+[^\n]{1,30}$"#,
        ]),
    ]

    static let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}"))

    /// 目录页手动选择的规则（参考 legado 的 TXT 目录规则，正则为自写）。自动识别只用上面几组，避免宽松规则误判。
    struct TOCRule: Identifiable, Hashable {
        let name: String
        let example: String
        let pattern: String
        var id: String { name }
    }

    private static let digits = "0-9０-９零〇一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟"
    private static let space = #"[ \t\u3000]"#

    static let tocRules: [TOCRule] = [
        TOCRule(name: "第X章 / 节 / 回 / 卷", example: "第一章 标题、第12回",
                pattern: blank + "第[\(digits)]{1,9}[章节回卷集部篇幕话]" + #"[^\n]{0,40}$"#),
        TOCRule(name: "第X章（含序章、番外）", example: "楔子、第一章、番外一",
                pattern: ruleSets[0].patterns.map { "(?:\($0))" }.joined(separator: "|")),
        TOCRule(name: "卷 + 章", example: "第一卷 第三章 标题",
                pattern: blank + "(?:第[\(digits)]{1,6}[卷部]\(space)*)?第[\(digits)]{1,9}[章节回]" + #"[^\n]{0,40}$"#),
        TOCRule(name: "章 + 序号（无「第」）", example: "章一 标题、卷三：标题",
                pattern: blank + "[章卷][\(digits)]{1,8}(?:\(space)|[:：、.．])" + #"[^\n]{0,30}$"#),
        TOCRule(name: "纯数字标题", example: "1、12、0012 单独一行",
                pattern: blank + "[0-9０-９]{1,5}\(space)*$"),
        TOCRule(name: "数字 + 分隔符 + 标题", example: "1、标题　12. 标题",
                pattern: ruleSets[2].patterns[0]),
        TOCRule(name: "中文数字 + 分隔符 + 标题", example: "一、标题　十二．标题",
                pattern: blank + "[零〇一二两三四五六七八九十百千]{1,6}[、.．:：]\(space)*" + #"[^\n]{1,30}$"#),
        TOCRule(name: "正文 + 序号 + 标题", example: "正文 12 标题",
                pattern: ruleSets[3].patterns[0]),
        TOCRule(name: "Chapter / Part / Section", example: "Chapter 1、Part IV",
                pattern: blank + #"(?i:chapter|part|section|episode|book|volume)[ \t]*[0-9IVXLC]{1,6}\b[^\n]{0,40}$"#),
        TOCRule(name: "特殊符号 + 标题", example: "【第一章】、☆标题、◆ 12",
                pattern: blank + #"[【〔〖「『〈［\[☆★◆◇●○■□§][^\n]{1,30}$"#),
        TOCRule(name: "括号序号 + 标题", example: "（一）标题、(12) 标题",
                pattern: blank + "[（(][\(digits)]{1,6}[)）]" + #"[^\n]{0,30}$"#),
        TOCRule(name: "书名 + 序号", example: "某某书 12、某某书（十二）",
                pattern: blank + #"[^\n\s]{2,15}?"# + "\(space)*[（(]?[\(digits)]{1,6}[)）]?\(space)*$"),
    ]

    /// 用一条正则分章；命中不到 2 处返回 nil
    static func parse(_ text: String, pattern: String) -> [Chapter]? {
        let ns = text as NSString
        guard let regex = try? NSRegularExpression(pattern: "^(?:" + pattern + ")", options: [.anchorsMatchLines]) else { return nil }
        let ranges = regex.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
            .map(\.range).filter { $0.length > 0 }
        guard ranges.count >= 2 else { return nil }
        return chapters(ns, ranges)
    }

    /// 某条正则在全文里能命中几处（目录规则列表里预览用）
    static func count(_ text: String, pattern: String) -> Int {
        guard let regex = try? NSRegularExpression(pattern: "^(?:" + pattern + ")", options: [.anchorsMatchLines]) else { return 0 }
        return regex.numberOfMatches(in: text, options: [], range: NSRange(location: 0, length: (text as NSString).length))
    }

    static func isValid(_ pattern: String) -> Bool {
        !pattern.isEmpty && (try? NSRegularExpression(pattern: "^(?:" + pattern + ")", options: [.anchorsMatchLines])) != nil
    }

    /// 自动分章（参照 Yuedu）：目录规则里所有启用的规则各自匹配，取找到章节最多的一条，数量相同取靠前的；
    /// 都找不到 3 章时按长度分段。
    static func parse(_ text: String) -> [Chapter] {
        let ns = text as NSString
        var best: (ranges: [NSRange], rule: TXTTocRule)?
        for rule in TXTTocRuleStore.snapshot() where rule.enable {
            guard let ranges = matchRanges(ns, rule: rule) else { continue }
            if ranges.count > (best?.ranges.count ?? 0) { best = (ranges, rule) }
        }
        guard let best, best.ranges.count >= 3 else { return splitBySize(ns) }
        return chapters(ns, best.ranges, titleScript: best.rule.replacement)
    }

    /// 用一条目录规则分章；找不到 2 章返回 nil
    static func parse(_ text: String, rule: TXTTocRule) -> [Chapter]? {
        let ns = text as NSString
        guard let ranges = matchRanges(ns, rule: rule), ranges.count >= 2 else { return nil }
        return chapters(ns, ranges, titleScript: rule.replacement)
    }

    /// 一条规则能找到的章节标题（编辑页预览、阅读页统计用）
    static func titles(_ text: String, rule: TXTTocRule, limit: Int = .max) -> (titles: [String], count: Int) {
        let ns = text as NSString
        guard let ranges = matchRanges(ns, rule: rule) else { return ([], 0) }
        let processor = TitleProcessor(script: rule.replacement)
        let titles = ranges.prefix(limit).map { processor.process(ns.substring(with: $0).trimmingCharacters(in: trimSet)) }
        return (titles, ranges.count)
    }

    /// 规则在全文里的标题位置（章节正则 + 分卷正则）。正则写法与 legado 相同：多行模式，不自动加 ^。
    /// 分卷标题只在后面紧跟章节标题时才算一章（参照 Yuedu），避免章节正文里的卷名列表被误分。
    static func matchRanges(_ ns: NSString, rule: TXTTocRule) -> [NSRange]? {
        let chapterPattern = rule.rule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !chapterPattern.isEmpty,
              let chapterRegex = try? NSRegularExpression(pattern: rule.rule, options: [.anchorsMatchLines]) else { return nil }
        let full = NSRange(location: 0, length: ns.length)
        var ranges = chapterRegex.matches(in: ns as String, options: [], range: full).map(\.range).filter { $0.length > 0 }
        let volumePattern = rule.volumeRule.trimmingCharacters(in: .whitespacesAndNewlines)
        if !volumePattern.isEmpty, !ranges.isEmpty,
           let volumeRegex = try? NSRegularExpression(pattern: rule.volumeRule, options: [.anchorsMatchLines]) {
            let starts = Set(ranges.map(\.location))
            var extra: [NSRange] = []
            for match in volumeRegex.matches(in: ns as String, options: [], range: full) where match.range.length > 0 {
                let volume = match.range
                guard !ranges.contains(where: { NSIntersectionRange($0, volume).length > 0 }) else { continue }
                // 卷名这一行结束后，跳过空白，下一处必须是章节标题
                let lineEnd = ns.range(of: "\n", options: [], range: NSRange(location: NSMaxRange(volume), length: ns.length - NSMaxRange(volume)))
                var position = lineEnd.location == NSNotFound ? ns.length : lineEnd.location
                while position < ns.length, let scalar = UnicodeScalar(ns.character(at: position)),
                      CharacterSet.whitespacesAndNewlines.contains(scalar) || scalar == "\u{3000}" {
                    position += 1
                }
                if starts.contains(where: { $0 >= NSMaxRange(volume) && $0 <= position }) {
                    // 卷标题从行首算起
                    let lineStart = ns.lineRange(for: NSRange(location: volume.location, length: 0)).location
                    extra.append(NSRange(location: lineStart, length: NSMaxRange(volume) - lineStart))
                }
            }
            if !extra.isEmpty {
                ranges = (ranges + extra).sorted { $0.location < $1.location }
            }
        }
        return ranges
    }

    private static func chapters(_ ns: NSString, _ best: [NSRange], titleScript: String = "") -> [Chapter] {
        let processor = TitleProcessor(script: titleScript)
        var chapters: [Chapter] = []
        if best[0].location > 0 {
            let preface = ns.substring(with: NSRange(location: 0, length: best[0].location))
            if !preface.trimmingCharacters(in: trimSet).isEmpty {
                chapters.append(Chapter(title: "前言", start: 0, length: best[0].location))
            }
        }
        for (index, range) in best.enumerated() {
            let end = index + 1 < best.count ? best[index + 1].location : ns.length
            let title = processor.process(ns.substring(with: range).trimmingCharacters(in: trimSet))
            chapters.append(Chapter(title: title, start: range.location, length: end - range.location))
        }
        return chapters
    }

    static func splitBySize(_ ns: NSString, target: Int = 6000) -> [Chapter] {
        var chapters: [Chapter] = []
        var start = 0
        var number = 1
        while start < ns.length {
            var end = min(start + target, ns.length)
            if end < ns.length {
                let window = NSRange(location: end, length: min(1500, ns.length - end))
                let newline = ns.range(of: "\n", options: [], range: window)
                if newline.location != NSNotFound { end = newline.location + 1 }
            }
            chapters.append(Chapter(title: "第\(number)节", start: start, length: end - start))
            start = end
            number += 1
        }
        if chapters.isEmpty { chapters.append(Chapter(title: "正文", start: 0, length: ns.length)) }
        return chapters
    }
}
