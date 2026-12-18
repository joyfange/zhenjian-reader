import Foundation

enum EPUBError: LocalizedError {
    case missingContainer
    case missingPackage
    case emptySpine

    var errorDescription: String? {
        switch self {
        case .missingContainer: return "EPUB 缺少 container.xml"
        case .missingPackage: return "EPUB 缺少 OPF 描述文件"
        case .emptySpine: return "EPUB 没有可阅读的章节"
        }
    }
}

struct EPUBTOCEntry {
    let title: String
    let href: String      // 相对书籍根目录，不含锚点
    let level: Int
    /// 锚点（# 后面的部分）
    var fragment: String? = nil
}

struct EPUBPackage {
    var title: String
    var author: String
    var coverHref: String?          // 相对书籍根目录
    var spine: [String]             // 相对书籍根目录
    var toc: [EPUBTOCEntry]
}

/// 解析已解压到目录的 EPUB（2 / 3）
enum EPUBParser {
    static func parse(root: URL) throws -> EPUBPackage {
        guard let containerData = try? Data(contentsOf: root.appending(path: "META-INF/container.xml")),
              let container = XMLTree.parse(containerData),
              let rootfile = container.descendant(where: { $0.name == "rootfile" }),
              let opfPath = rootfile.attributes["full-path"].map(decodePath) else {
            throw EPUBError.missingContainer
        }
        guard let opfData = try? Data(contentsOf: root.appending(path: opfPath)),
              let package = XMLTree.parse(opfData) else {
            throw EPUBError.missingPackage
        }
        let opfDir = directory(of: opfPath)

        let metadata = package.first("metadata")
        let title = metadata?.first("title")?.allText.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let author = metadata?.all("creator").map { $0.allText.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: "、") ?? ""

        struct Item { let href: String; let mediaType: String; let properties: String }
        var manifest: [String: Item] = [:]
        for item in package.first("manifest")?.all("item") ?? [] {
            guard let id = item.attributes["id"], let href = item.attributes["href"] else { continue }
            manifest[id] = Item(href: resolve(decodePath(href), against: opfDir),
                                mediaType: item.attributes["media-type"]?.lowercased() ?? "",
                                properties: item.attributes["properties"] ?? "")
        }

        let spineNode = package.first("spine")
        var spine: [String] = []
        for itemref in spineNode?.all("itemref") ?? [] {
            guard let idref = itemref.attributes["idref"], let item = manifest[idref] else { continue }
            if itemref.attributes["linear"]?.lowercased() == "no" { continue }
            spine.append(item.href)
        }
        guard !spine.isEmpty else { throw EPUBError.emptySpine }

        // 封面
        var coverHref = manifest.values.first(where: { $0.properties.contains("cover-image") })?.href
        if coverHref == nil,
           let coverID = metadata?.all("meta").first(where: { $0.attributes["name"] == "cover" })?.attributes["content"],
           let item = manifest[coverID], item.mediaType.hasPrefix("image") {
            coverHref = item.href
        }
        if coverHref == nil {
            coverHref = manifest.first(where: { $0.key.lowercased().contains("cover") && $0.value.mediaType.hasPrefix("image") })?.value.href
        }

        // 目录：EPUB3 nav 优先，其次 NCX
        var toc: [EPUBTOCEntry] = []
        if let nav = manifest.values.first(where: { $0.properties.split(separator: " ").contains("nav") }) {
            toc = parseNav(root: root, href: nav.href)
        }
        if toc.isEmpty {
            let ncxID = spineNode?.attributes["toc"]
            let ncx = ncxID.flatMap { manifest[$0] } ?? manifest.values.first(where: { $0.mediaType == "application/x-dtbncx+xml" })
            if let ncx { toc = parseNCX(root: root, href: ncx.href) }
        }

        return EPUBPackage(title: title, author: author, coverHref: coverHref, spine: spine, toc: toc)
    }

    // MARK: - TOC

    private static func parseNav(root: URL, href: String) -> [EPUBTOCEntry] {
        guard let data = try? Data(contentsOf: root.appending(path: href)), let tree = XMLTree.parse(data) else { return [] }
        let navs = tree.descendants("nav")
        guard let nav = navs.first(where: { $0.attributes["type"]?.contains("toc") == true }) ?? navs.first,
              let list = nav.descendant(where: { $0.name == "ol" || $0.name == "ul" }) else { return [] }
        let dir = directory(of: href)
        var result: [EPUBTOCEntry] = []
        func walk(_ list: XNode, level: Int) {
            for li in list.all("li") {
                if let link = li.descendant(where: { $0.name == "a" || $0.name == "span" }) {
                    let title = clean(link.allText)
                    if let target = link.attributes["href"], !title.isEmpty {
                        result.append(EPUBTOCEntry(title: title, href: resolve(stripFragment(decodePath(target)), against: dir), level: level,
                                                   fragment: fragment(of: decodePath(target))))
                    }
                }
                for sub in li.children where sub.name == "ol" || sub.name == "ul" { walk(sub, level: level + 1) }
            }
        }
        walk(list, level: 0)
        return result
    }

    private static func parseNCX(root: URL, href: String) -> [EPUBTOCEntry] {
        guard let data = try? Data(contentsOf: root.appending(path: href)), let tree = XMLTree.parse(data),
              let navMap = tree.descendant(where: { $0.name == "navmap" }) else { return [] }
        let dir = directory(of: href)
        var result: [EPUBTOCEntry] = []
        func walk(_ node: XNode, level: Int) {
            for point in node.all("navpoint") {
                let title = clean(point.first("navlabel")?.allText ?? "")
                if let src = point.first("content")?.attributes["src"], !title.isEmpty {
                    result.append(EPUBTOCEntry(title: title, href: resolve(stripFragment(decodePath(src)), against: dir), level: level,
                                               fragment: fragment(of: decodePath(src))))
                }
                walk(point, level: level + 1)
            }
        }
        walk(navMap, level: 0)
        return result
    }

    // MARK: - Chapters

    /// 以书脊为章节，标题取目录中指向该文件的第一项，否则取文件内标题
    static func chapters(for package: EPUBPackage, root: URL) -> [Chapter] {
        var titleByHref: [String: String] = [:]
        for entry in package.toc where titleByHref[entry.href] == nil {
            titleByHref[entry.href] = entry.title
        }
        var chapters: [Chapter] = []
        for (index, href) in package.spine.enumerated() {
            let title = titleByHref[href] ?? headingTitle(root.appending(path: href)) ?? (index == 0 ? "封面" : "第\(index)节")
            chapters.append(Chapter(title: title, start: 0, length: 0, href: href))
        }
        return chapters
    }

    private static let headingRegex = try? NSRegularExpression(
        pattern: "<(h[1-3]|title)[^>]*>([\\s\\S]*?)</\\1>", options: [.caseInsensitive])
    private static let tagRegex = try? NSRegularExpression(pattern: "<[^>]+>")

    private static func headingTitle(_ url: URL) -> String? {
        guard let regex = headingRegex, let tags = tagRegex,
              let data = try? Data(contentsOf: url),
              let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: TextEncodingDetector.gb18030) else { return nil }
        let ns = html as NSString
        for match in regex.matches(in: html, range: NSRange(location: 0, length: min(ns.length, 20_000))) {
            let inner = ns.substring(with: match.range(at: 2))
            let stripped = tags.stringByReplacingMatches(in: inner, range: NSRange(location: 0, length: (inner as NSString).length), withTemplate: "")
            let title = clean(stripped)
            if !title.isEmpty, title.count <= 40 { return title }
        }
        return nil
    }

    // MARK: - Paths

    static func clean(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func decodePath(_ path: String) -> String {
        path.removingPercentEncoding ?? path
    }

    static func fragment(of path: String) -> String? {
        guard let index = path.firstIndex(of: "#") else { return nil }
        let value = String(path[path.index(after: index)...])
        return value.isEmpty ? nil : value
    }

    static func stripFragment(_ path: String) -> String {
        if let index = path.firstIndex(of: "#") { return String(path[..<index]) }
        return path
    }

    static func directory(of path: String) -> String {
        guard let index = path.lastIndex(of: "/") else { return "" }
        return String(path[..<index])
    }

    /// 把相对路径拼到目录上并消解 . 与 ..
    static func resolve(_ href: String, against directory: String) -> String {
        if href.hasPrefix("/") { return normalize(String(href.dropFirst())) }
        return normalize(directory.isEmpty ? href : directory + "/" + href)
    }

    static func normalize(_ path: String) -> String {
        var parts: [Substring] = []
        for component in path.split(separator: "/") {
            if component == "." || component.isEmpty { continue }
            if component == ".." { if !parts.isEmpty { parts.removeLast() }; continue }
            parts.append(component)
        }
        return parts.joined(separator: "/")
    }
}
