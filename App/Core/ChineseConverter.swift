import Foundation

/// 繁简转换方式（阅读设置 › 文字处理）
enum ChineseConversion: Int, CaseIterable, Identifiable, Hashable {
    case off = 0
    case toSimplified = 1
    case toTraditional = 2
    case toTaiwan = 3

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .off: return "关闭"
        case .toSimplified: return "繁转简"
        case .toTraditional: return "简转繁"
        case .toTaiwan: return "简转繁（台湾）"
        }
    }
}

/// 繁简转换：OpenCC 的词典 + 正向最长匹配分词，先按词组转（「头发→頭髮」「干部→幹部」「后来→後來」），
/// 没有词组再逐字转；比 ICU 的逐字变换（legado-ios / Yuedu 用的 Hans-Hant）准确得多。
///
/// 只做「转换前后 UTF-16 长度相同」的替换，章节文字长度不变，阅读进度、书签、笔记、朗读位置都不会错位。
/// 个别长度不同的词条（扩展区汉字）退回逐字转换，仍不等长的字保持原样。
/// 词典来自 OpenCC（Apache-2.0），预处理成「词\t译文」每行一条，打包在 App 里。
final class ChineseConverter: @unchecked Sendable {
    static let shared = ChineseConverter()

    private final class Table {
        var map: [String: String] = [:]
        /// 首字 → 以它开头的最长词条（字数）
        var longest: [UnicodeScalar: Int] = [:]
    }

    private let lock = NSLock()
    private var tables: [String: Table] = [:]

    private func table(_ name: String) -> Table {
        lock.lock()
        defer { lock.unlock() }
        if let table = tables[name] { return table }
        let table = Table()
        if let url = Bundle.main.url(forResource: name, withExtension: "txt"),
           let content = try? String(contentsOf: url, encoding: .utf8) {
            content.enumerateLines { line, _ in
                guard let tab = line.firstIndex(of: "\t") else { return }
                let key = String(line[..<tab])
                let value = String(line[line.index(after: tab)...])
                guard let first = key.unicodeScalars.first, !value.isEmpty else { return }
                table.map[key] = value
                let count = key.unicodeScalars.count
                if count > table.longest[first] ?? 0 { table.longest[first] = count }
            }
        }
        tables[name] = table
        return table
    }

    /// 需要替换的位置（UTF-16 范围）与译文；每处替换前后长度相同
    func replacements(in text: String, mode: ChineseConversion) -> [(NSRange, String)] {
        switch mode {
        case .off:
            return []
        case .toSimplified:
            return convert(text, table: table("opencc_t2s"))
        case .toTraditional:
            return convert(text, table: table("opencc_s2t"))
        case .toTaiwan:
            // 先简转繁，再把字形换成台湾习惯写法（逐字，等长）
            let first = convert(text, table: table("opencc_s2t"))
            let traditional = Self.apply(first, to: text)
            let variants = convert(traditional, table: table("opencc_tw"))
            return Self.merge(first, variants, original: text, converted: traditional)
        }
    }

    /// 转换一段纯文本（章节名等）
    func convert(_ text: String, mode: ChineseConversion) -> String {
        guard mode != .off, !text.isEmpty else { return text }
        return Self.apply(replacements(in: text, mode: mode), to: text)
    }

    /// 在富文本上原地转换（等长替换，属性和图片附件不受影响）
    func convert(_ text: NSMutableAttributedString, mode: ChineseConversion) {
        guard mode != .off, text.length > 0 else { return }
        for (range, value) in replacements(in: text.string, mode: mode) {
            text.replaceCharacters(in: range, with: value)
        }
    }

    // MARK: 匹配

    private func convert(_ text: String, table: Table) -> [(NSRange, String)] {
        guard !table.map.isEmpty, !text.isEmpty else { return [] }
        let scalars = Array(text.unicodeScalars)
        var result: [(NSRange, String)] = []
        var index = 0
        var offset = 0
        while index < scalars.count {
            let scalar = scalars[index]
            let maxCount = min(table.longest[scalar] ?? 0, scalars.count - index)
            var matched = 1
            if maxCount > 0 {
                var count = maxCount
                while count >= 1 {
                    let key = Self.string(scalars[index..<(index + count)])
                    if let value = table.map[key] {
                        matched = count
                        appendReplacement(key: key, value: value, scalars: scalars[index..<(index + count)],
                                          offset: offset, table: table, into: &result)
                        break
                    }
                    count -= 1
                }
            }
            for k in index..<(index + matched) { offset += scalars[k].utf16.count }
            index += matched
        }
        return result
    }

    private func appendReplacement(key: String, value: String, scalars: ArraySlice<UnicodeScalar>, offset: Int,
                                   table: Table, into result: inout [(NSRange, String)]) {
        guard key != value else { return }
        let keyLength = key.utf16.count
        if value.utf16.count == keyLength {
            result.append((NSRange(location: offset, length: keyLength), value))
            return
        }
        // 词条长度变了：逐字转换，只换等长的字
        var position = offset
        for scalar in scalars {
            let character = String(scalar)
            let length = scalar.utf16.count
            if let single = table.map[character], single != character, single.utf16.count == length {
                result.append((NSRange(location: position, length: length), single))
            }
            position += length
        }
    }

    private static func string(_ slice: ArraySlice<UnicodeScalar>) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: slice)
        return String(view)
    }

    // MARK: 组合

    private static func apply(_ replacements: [(NSRange, String)], to text: String) -> String {
        guard !replacements.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        for (range, value) in replacements { mutable.replaceCharacters(in: range, with: value) }
        return mutable as String
    }

    /// 两轮替换都是等长的：按最终结果逐个 UTF-16 位置比较原文，合并成一份替换表
    private static func merge(_ first: [(NSRange, String)], _ second: [(NSRange, String)],
                              original: String, converted: String) -> [(NSRange, String)] {
        guard !second.isEmpty else { return first }
        let final = apply(second, to: converted) as NSString
        let source = original as NSString
        guard final.length == source.length else { return first }
        var result: [(NSRange, String)] = []
        var start = -1
        var index = 0
        while index <= source.length {
            let differs = index < source.length && final.character(at: index) != source.character(at: index)
            if differs {
                if start < 0 { start = index }
            } else if start >= 0 {
                var range = NSRange(location: start, length: index - start)
                range = source.rangeOfComposedCharacterSequences(for: range)
                result.append((range, final.substring(with: range)))
                start = -1
            }
            index += 1
        }
        return result
    }
}
