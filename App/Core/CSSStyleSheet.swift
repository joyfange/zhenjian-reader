import Foundation
import CoreText

/// 元素在选择器匹配时需要的信息
struct CSSElement {
    let tag: String
    let classes: [String]
    let id: String?
}

/// 简单选择器：标签、类、ID 的组合，以空格或 > 连接成后代链
struct CSSSelector {
    struct Compound {
        var tag: String?
        var classes: [String] = []
        var id: String?

        func matches(_ element: CSSElement) -> Bool {
            if let tag, tag != "*", tag != element.tag { return false }
            if let id, id != element.id { return false }
            for name in classes where !element.classes.contains(name) { return false }
            return true
        }
    }

    let parts: [Compound]
    let specificity: Int

    /// 不支持的写法（伪类、属性选择器、兄弟选择器）返回 nil，整条规则跳过
    static func parse(_ text: String) -> CSSSelector? {
        let cleaned = text.replacingOccurrences(of: ">", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !cleaned.contains(":"), !cleaned.contains("["), !cleaned.contains("+"), !cleaned.contains("~") else {
            return nil
        }
        var parts: [Compound] = []
        var ids = 0, classes = 0, tags = 0
        for token in cleaned.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "\r" }) {
            var compound = Compound()
            var current = ""
            var mode: Character = "t"
            func flush() {
                guard !current.isEmpty else { return }
                switch mode {
                case ".": compound.classes.append(current); classes += 1
                case "#": compound.id = current; ids += 1
                default:
                    compound.tag = current.lowercased()
                    if current != "*" { tags += 1 }
                }
                current = ""
            }
            for ch in token {
                if ch == "." || ch == "#" {
                    flush()
                    mode = ch
                } else {
                    current.append(ch)
                }
            }
            flush()
            if compound.tag == nil && compound.classes.isEmpty && compound.id == nil { return nil }
            parts.append(compound)
        }
        guard !parts.isEmpty else { return nil }
        return CSSSelector(parts: parts, specificity: ids * 10_000 + classes * 100 + tags)
    }

    /// path：从根到当前元素
    func matches(_ path: [CSSElement]) -> Bool {
        guard let element = path.last, let last = parts.last, last.matches(element) else { return false }
        var partIndex = parts.count - 2
        var pathIndex = path.count - 2
        while partIndex >= 0 {
            var found = false
            while pathIndex >= 0 {
                if parts[partIndex].matches(path[pathIndex]) {
                    found = true
                    pathIndex -= 1
                    break
                }
                pathIndex -= 1
            }
            if !found { return false }
            partIndex -= 1
        }
        return true
    }
}

struct CSSRule {
    let selector: CSSSelector
    let declarations: [String: String]
    let order: Int
}

/// EPUB 样式表：解析 link / @import / style，登记 @font-face 字体
final class CSSStyleSheet {
    private(set) var rules: [CSSRule] = []
    /// 字体族名（小写）→ 已注册字体的 PostScript 名
    private(set) var fontFamilies: [String: String] = [:]
    private var loadedFiles: Set<String> = []

    // MARK: - 缓存（同一本书的章节共用样式表）

    private static var cache: [String: CSSStyleSheet] = [:]
    private static var cacheOrder: [String] = []

    static func cached(key: String, build: () -> CSSStyleSheet) -> CSSStyleSheet {
        if let sheet = cache[key] { return sheet }
        let sheet = build()
        cache[key] = sheet
        cacheOrder.append(key)
        if cacheOrder.count > 24 {
            cache.removeValue(forKey: cacheOrder.removeFirst())
        }
        return sheet
    }

    // MARK: - 载入

    func addFile(_ url: URL, depth: Int = 0) {
        let path = url.standardizedFileURL.path
        guard depth < 6, !loadedFiles.contains(path), let data = try? Data(contentsOf: url) else { return }
        loadedFiles.insert(path)
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: TextEncodingDetector.gb18030) ?? ""
        add(css: text, base: url.deletingLastPathComponent(), depth: depth)
    }

    func add(css: String, base: URL, depth: Int = 0) {
        let stripped = css.replacingOccurrences(of: "/\\*[\\s\\S]*?\\*/", with: " ", options: .regularExpression)
        let chars = Array(stripped)
        var index = 0

        func skipWhitespace() {
            while index < chars.count, chars[index].isWhitespace { index += 1 }
        }
        func read(until stop: Character) -> String {
            var result = ""
            while index < chars.count, chars[index] != stop {
                result.append(chars[index])
                index += 1
            }
            return result
        }
        /// 读一个 { } 块的内容（处理嵌套），index 停在块后
        func readBlock() -> String {
            guard index < chars.count, chars[index] == "{" else { return "" }
            index += 1
            var depthCount = 1
            var result = ""
            while index < chars.count {
                let ch = chars[index]
                if ch == "{" { depthCount += 1 }
                if ch == "}" {
                    depthCount -= 1
                    if depthCount == 0 { index += 1; break }
                }
                result.append(ch)
                index += 1
            }
            return result
        }

        while index < chars.count {
            skipWhitespace()
            guard index < chars.count else { break }
            if chars[index] == "@" {
                var name = ""
                index += 1
                while index < chars.count, chars[index].isLetter || chars[index] == "-" {
                    name.append(chars[index])
                    index += 1
                }
                let lower = name.lowercased()
                var prelude = ""
                while index < chars.count, chars[index] != ";", chars[index] != "{" {
                    prelude.append(chars[index])
                    index += 1
                }
                if index < chars.count, chars[index] == ";" {
                    index += 1
                    if lower == "import", let target = Self.firstURL(in: prelude) ?? Self.quoted(prelude) {
                        addFile(base.appending(path: Self.cleanPath(target)), depth: depth + 1)
                    }
                    continue
                }
                let block = readBlock()
                if lower == "font-face" {
                    registerFontFace(Self.parseDeclarations(block), base: base)
                }
                // @media 等其他块整体跳过
                continue
            }
            let selectorText = read(until: "{")
            guard index < chars.count else { break }
            let block = readBlock()
            var declarations = Self.parseDeclarations(block)
            Self.resolveURLs(in: &declarations, base: base)
            guard !declarations.isEmpty else { continue }
            for part in selectorText.split(separator: ",") {
                if let selector = CSSSelector.parse(String(part)) {
                    rules.append(CSSRule(selector: selector, declarations: declarations, order: rules.count))
                }
            }
        }
    }

    /// 匹配到的全部声明，按优先级与先后顺序合并
    func declarations(for path: [CSSElement]) -> [String: String] {
        var matched: [CSSRule] = []
        for rule in rules where rule.selector.matches(path) { matched.append(rule) }
        guard !matched.isEmpty else { return [:] }
        matched.sort { ($0.selector.specificity, $0.order) < ($1.selector.specificity, $1.order) }
        var result: [String: String] = [:]
        for rule in matched {
            for (key, value) in rule.declarations { result[key] = value }
        }
        return result
    }

    func fontName(forFamilyList list: String) -> String? {
        for raw in list.split(separator: ",") {
            let family = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'")).lowercased()
            if let name = fontFamilies[family] { return name }
        }
        return nil
    }

    // MARK: - @font-face

    private static var registeredFonts: [String: String] = [:]

    private func registerFontFace(_ declarations: [String: String], base: URL) {
        guard let familyRaw = declarations["font-family"], let src = declarations["src"] else { return }
        let family = familyRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'")).lowercased()
        guard !family.isEmpty, fontFamilies[family] == nil else { return }
        for candidate in Self.allURLs(in: src) {
            if candidate.contains("://") || candidate.hasPrefix("res:") || candidate.hasPrefix("/") { continue }
            let url = base.appending(path: Self.cleanPath(candidate)).standardizedFileURL
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            if let name = Self.registerFont(at: url) {
                fontFamilies[family] = name
                return
            }
        }
    }

    private static func registerFont(at url: URL) -> String? {
        if let name = registeredFonts[url.path] { return name }
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let first = descriptors.first,
              let name = CTFontDescriptorCopyAttribute(first, kCTFontNameAttribute) as? String else { return nil }
        var error: Unmanaged<CFError>?
        _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
        // 已注册过同名字体时会报错，但字体本身可用
        registeredFonts[url.path] = name
        return name
    }

    // MARK: - 工具

    static func parseDeclarations(_ block: String) -> [String: String] {
        var result: [String: String] = [:]
        for item in block.split(separator: ";") {
            guard let colon = item.firstIndex(of: ":") else { continue }
            let key = item[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            var value = item[item.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if let range = value.range(of: "!important", options: .caseInsensitive) {
                value.removeSubrange(range)
                value = value.trimmingCharacters(in: .whitespaces)
            }
            guard !key.isEmpty, !value.isEmpty else { continue }
            switch key {
            case "margin", "padding":
                let values = value.split(separator: " ").map(String.init)
                guard !values.isEmpty else { continue }
                let top = values[0]
                let right = values.count > 1 ? values[1] : top
                let bottom = values.count > 2 ? values[2] : top
                let left = values.count > 3 ? values[3] : right
                result["\(key)-top"] = top
                result["\(key)-right"] = right
                result["\(key)-bottom"] = bottom
                result["\(key)-left"] = left
            case "background":
                if value.lowercased().contains("url(") { result["background-image"] = value }
                if let color = tokens(value).first(where: { HTMLAttributedConverter.parseColor($0) != nil }) {
                    result["background-color"] = color
                }
            case "border", "border-top", "border-right", "border-bottom", "border-left":
                let sides = key == "border" ? ["top", "right", "bottom", "left"] : [String(key.dropFirst("border-".count))]
                var width = "medium"
                var style = "none"
                var color = "currentcolor"
                for token in tokens(value) {
                    let lower = token.lowercased()
                    if borderStyles.contains(lower) {
                        style = lower
                    } else if HTMLAttributedConverter.parseColor(token) != nil {
                        color = token
                    } else {
                        width = lower
                    }
                }
                for side in sides {
                    result["border-\(side)-width"] = width
                    result["border-\(side)-style"] = style
                    result["border-\(side)-color"] = color
                }
            case "border-width", "border-style", "border-color":
                let property = String(key.dropFirst("border-".count))
                let values = tokens(value)
                guard !values.isEmpty else { continue }
                let top = values[0]
                let right = values.count > 1 ? values[1] : top
                let bottom = values.count > 2 ? values[2] : top
                let left = values.count > 3 ? values[3] : right
                result["border-top-\(property)"] = top
                result["border-right-\(property)"] = right
                result["border-bottom-\(property)"] = bottom
                result["border-left-\(property)"] = left
            default:
                result[key] = value
            }
        }
        return result
    }

    static let borderStyles: Set<String> = [
        "none", "hidden", "dotted", "dashed", "solid", "double", "groove", "ridge", "inset", "outset",
    ]

    /// 按空白拆分，括号里的空白不拆（rgba(0, 0, 0, 0.5)）
    static func tokens(_ value: String) -> [String] {
        var result: [String] = []
        var current = ""
        var depth = 0
        for character in value {
            if character == "(" { depth += 1 }
            if character == ")" { depth = max(0, depth - 1) }
            if character.isWhitespace && depth == 0 {
                if !current.isEmpty { result.append(current) }
                current = ""
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// 把 background-image 里的相对地址换成绝对路径（相对样式表所在目录）
    static func resolveURLs(in declarations: inout [String: String], base: URL) {
        guard let value = declarations["background-image"] else { return }
        if let target = firstURL(in: value), !target.contains("://") {
            declarations["background-image"] = base.appending(path: cleanPath(target)).standardizedFileURL.path
        } else {
            declarations.removeValue(forKey: "background-image")
        }
    }

    static func firstURL(in text: String) -> String? {
        allURLs(in: text).first
    }

    static func allURLs(in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "url\\(\\s*['\"]?([^'\")]+)['\"]?\\s*\\)", options: .caseInsensitive) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map {
            ns.substring(with: $0.range(at: 1)).trimmingCharacters(in: .whitespaces)
        }
    }

    static func quoted(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2, let first = trimmed.first, first == "\"" || first == "'" else { return nil }
        return String(trimmed.dropFirst().dropLast())
    }

    static func cleanPath(_ path: String) -> String {
        let decoded = path.removingPercentEncoding ?? path
        return EPUBParser.stripFragment(decoded)
    }
}
