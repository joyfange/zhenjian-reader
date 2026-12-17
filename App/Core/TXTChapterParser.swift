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

    static func parse(_ text: String) -> [Chapter] {
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        var best: [NSRange] = []
        for set in ruleSets {
            let pattern = "^(?:" + set.patterns.map { "(?:\($0))" }.joined(separator: "|") + ")"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else { continue }
            let ranges = regex.matches(in: text, options: [], range: full).map(\.range).filter { $0.length > 0 }
            if ranges.count > best.count { best = ranges }
        }

        guard best.count >= 3 else { return splitBySize(ns) }

        var chapters: [Chapter] = []
        if best[0].location > 0 {
            let preface = ns.substring(with: NSRange(location: 0, length: best[0].location))
            if !preface.trimmingCharacters(in: trimSet).isEmpty {
                chapters.append(Chapter(title: "前言", start: 0, length: best[0].location))
            }
        }
        for (index, range) in best.enumerated() {
            let end = index + 1 < best.count ? best[index + 1].location : ns.length
            let title = ns.substring(with: range).trimmingCharacters(in: trimSet)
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
