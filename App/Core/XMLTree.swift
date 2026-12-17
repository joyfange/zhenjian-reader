import Foundation

/// 轻量 XML 树，元素名与属性名去掉命名空间前缀
final class XNode {
    let name: String
    let attributes: [String: String]
    var children: [XNode] = []
    var text = ""
    weak var parent: XNode?

    init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    func first(_ name: String) -> XNode? {
        children.first { $0.name == name }
    }

    func all(_ name: String) -> [XNode] {
        children.filter { $0.name == name }
    }

    /// 深度优先查找第一个匹配元素
    func descendant(where predicate: (XNode) -> Bool) -> XNode? {
        for child in children {
            if predicate(child) { return child }
            if let found = child.descendant(where: predicate) { return found }
        }
        return nil
    }

    func descendants(_ name: String) -> [XNode] {
        var result: [XNode] = []
        for child in children {
            if child.name == name { result.append(child) }
            result.append(contentsOf: child.descendants(name))
        }
        return result
    }

    /// 自身与后代的全部文本
    var allText: String {
        text + children.map(\.allText).joined()
    }
}

enum XMLTree {
    static func parse(_ data: Data) -> XNode? {
        let builder = Builder()
        let parser = XMLParser(data: HTMLEntities.xmlSafe(data))
        parser.delegate = builder
        parser.shouldResolveExternalEntities = false
        _ = parser.parse()
        return builder.root
    }

    static func localName(_ name: String) -> String {
        if let index = name.lastIndex(of: ":") { return String(name[name.index(after: index)...]) }
        return name
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: XNode?
        private var current: XNode?

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            var attrs: [String: String] = [:]
            for (key, value) in attributeDict { attrs[XMLTree.localName(key)] = value }
            let node = XNode(name: XMLTree.localName(elementName).lowercased(), attributes: attrs)
            node.parent = current
            if let current { current.children.append(node) } else { root = node }
            current = node
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            current = current?.parent
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            current?.text += string
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            current?.text += String(decoding: CDATABlock, as: UTF8.self)
        }
    }
}

/// XMLParser 不认识 HTML 命名实体，解析前转成数字实体
enum HTMLEntities {
    static let named: [String: String] = [
        "nbsp": "&#160;", "ensp": "&#8194;", "emsp": "&#8195;", "thinsp": "&#8201;",
        "mdash": "&#8212;", "ndash": "&#8211;", "hellip": "&#8230;", "middot": "&#183;",
        "ldquo": "&#8220;", "rdquo": "&#8221;", "lsquo": "&#8216;", "rsquo": "&#8217;",
        "laquo": "&#171;", "raquo": "&#187;", "bull": "&#8226;", "copy": "&#169;",
        "reg": "&#174;", "trade": "&#8482;", "times": "&#215;", "divide": "&#247;",
        "deg": "&#176;", "plusmn": "&#177;", "sect": "&#167;", "para": "&#182;",
        "yen": "&#165;", "euro": "&#8364;", "pound": "&#163;", "cent": "&#162;",
        "zwj": "&#8205;", "zwnj": "&#8204;", "shy": "&#173;", "iexcl": "&#161;", "iquest": "&#191;",
    ]

    private static let regex = try? NSRegularExpression(pattern: "&([a-zA-Z][a-zA-Z0-9]*);")

    static func xmlSafe(_ data: Data) -> Data {
        var text: String
        if let utf8 = String(data: data, encoding: .utf8) {
            text = utf8
        } else if let gb = String(data: data, encoding: TextEncodingDetector.gb18030) {
            text = gb.replacingOccurrences(of: #"encoding\s*=\s*["'][^"']*["']"#, with: "encoding=\"utf-8\"", options: .regularExpression)
        } else {
            return data
        }
        if let regex {
            let ns = text as NSString
            let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                let builtIn: Set<String> = ["amp", "lt", "gt", "quot", "apos"]
                let mutable = NSMutableString(string: text)
                for match in matches.reversed() {
                    let name = ns.substring(with: match.range(at: 1))
                    if builtIn.contains(name) { continue }
                    mutable.replaceCharacters(in: match.range, with: named[name.lowercased()] ?? "")
                }
                text = mutable as String
            }
        }
        return Data(text.utf8)
    }
}
