import Foundation
import PDFKit
import UIKit

/// Markdown、漫画压缩包（CBZ）、PDF 的导入。
/// Markdown 与漫画转成 XHTML 章节，交给和 EPUB 相同的排版引擎；PDF 用系统 PDFKit 原样显示。
enum ExtraFormatImporter {
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "gif", "webp", "bmp", "heic", "heif", "avif"]

    // MARK: - Markdown

    static func prepareMarkdown(data: Data, fileTitle: String, fileAuthor: String) throws -> PreparedBook {
        guard let raw = TextEncodingDetector.decode(data) else { throw BookImportError.unreadable }
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw BookImportError.empty }

        let id = UUID()
        let directory = BookStorage.contentDirectory(for: id)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try MarkdownConverter.css.write(to: directory.appending(path: "md.css"), atomically: true, encoding: .utf8)
            let sections = MarkdownConverter.split(text)
            var chapters: [Chapter] = []
            for (index, section) in sections.enumerated() {
                let name = "md-\(index + 1).xhtml"
                let title = section.title.isEmpty ? (sections.count == 1 ? fileTitle : "第 \(index + 1) 节") : section.title
                let body = MarkdownConverter.html(section.body)
                try xhtml(title: title, css: "md.css", body: body).write(to: directory.appending(path: name),
                                                                        atomically: true, encoding: .utf8)
                chapters.append(Chapter(title: title, start: 0, length: 0, href: name))
            }
            try BookStorage.saveChapters(chapters, for: id)
            return PreparedBook(id: id, title: fileTitle, author: fileAuthor, format: "md",
                                chapterCount: chapters.count, fileSize: data.count, coverPath: nil)
        } catch {
            BookStorage.delete(id: id)
            throw error
        }
    }

    // MARK: - 漫画（CBZ / ZIP 图片包）

    static func prepareComic(at url: URL, fileTitle: String, fileAuthor: String) throws -> PreparedBook {
        let id = UUID()
        let directory = BookStorage.contentDirectory(for: id)
        do {
            let archive = try ZipArchive(url: url)
            try archive.extractAll(to: directory)
            let images = imageFiles(in: directory)
            guard !images.isEmpty else { throw BookImportError.empty }

            // 按所在文件夹分话；只有一个文件夹时每 30 页一节，方便在目录里跳
            var groups: [(String, [String])] = []
            for path in images {
                let folder = (path as NSString).deletingLastPathComponent
                if let last = groups.last, last.0 == folder {
                    groups[groups.count - 1].1.append(path)
                } else {
                    groups.append((folder, [path]))
                }
            }
            if groups.count == 1 {
                let all = groups[0].1
                groups = stride(from: 0, to: all.count, by: 30).map { start in
                    let end = min(start + 30, all.count)
                    return ("第 \(start + 1)–\(end) 页", Array(all[start..<end]))
                }
            }
            try comicCSS.write(to: directory.appending(path: "comic.css"), atomically: true, encoding: .utf8)
            var chapters: [Chapter] = []
            for (index, group) in groups.enumerated() {
                let name = "zj-comic-\(index + 1).xhtml"
                var title = (group.0 as NSString).lastPathComponent
                if title.isEmpty || title == "." { title = groups.count == 1 ? fileTitle : "第 \(index + 1) 话" }
                if group.0.hasPrefix("第 ") { title = group.0 }
                let body = group.1.map { path -> String in
                    let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
                    return "<p class=\"page\"><img src=\"\(MarkdownConverter.escape(encoded))\" alt=\"\"/></p>"
                }.joined(separator: "\n")
                try xhtml(title: title, css: "comic.css", body: body).write(to: directory.appending(path: name),
                                                                           atomically: true, encoding: .utf8)
                chapters.append(Chapter(title: title, start: 0, length: 0, href: name))
            }
            try BookStorage.saveChapters(chapters, for: id)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return PreparedBook(id: id, title: fileTitle, author: fileAuthor, format: "cbz",
                                chapterCount: chapters.count, fileSize: size, coverPath: id.uuidString + "/" + images[0])
        } catch {
            BookStorage.delete(id: id)
            throw error
        }
    }

    /// 解压目录里的图片（相对路径），按文件名自然顺序排列，跳过系统隐藏文件
    private static func imageFiles(in directory: URL) -> [String] {
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return []
        }
        let base = directory.standardizedFileURL.path
        var result: [String] = []
        for case let url as URL in enumerator {
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(base) else { continue }
            var relative = String(path.dropFirst(base.count))
            while relative.hasPrefix("/") { relative.removeFirst() }
            if relative.contains("__MACOSX") || (relative as NSString).lastPathComponent.hasPrefix(".") { continue }
            guard imageExtensions.contains(url.pathExtension.lowercased()) else { continue }
            result.append(relative)
        }
        return result.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private static let comicCSS = """
    body { margin: 0; padding: 0; }
    p.page { text-align: center; text-indent: 0; margin: 0; padding: 0; }
    p.page img { width: 100%; }
    """

    // MARK: - PDF

    static func preparePDF(at url: URL, fileTitle: String, fileAuthor: String) throws -> PreparedBook {
        guard let document = PDFDocument(url: url) else { throw BookImportError.unreadable }
        if document.isLocked { throw BookImportError.locked }
        guard document.pageCount > 0 else { throw BookImportError.empty }
        let id = UUID()
        let directory = BookStorage.contentDirectory(for: id)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: directory.appending(path: "book.pdf"))
            var chapters = outlineChapters(document)
            if chapters.isEmpty { chapters = [Chapter(title: fileTitle, start: 0, length: document.pageCount)] }
            try BookStorage.saveChapters(chapters, for: id)

            var coverPath: String?
            if let page = document.page(at: 0) {
                let thumbnail = page.thumbnail(of: CGSize(width: 400, height: 560), for: .mediaBox)
                if let data = thumbnail.jpegData(compressionQuality: 0.85) {
                    try data.write(to: directory.appending(path: "cover.jpg"))
                    coverPath = id.uuidString + "/cover.jpg"
                }
            }
            let attributes = document.documentAttributes ?? [:]
            let title = (attributes[PDFDocumentAttribute.titleAttribute] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let author = (attributes[PDFDocumentAttribute.authorAttribute] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return PreparedBook(id: id, title: title.isEmpty ? fileTitle : title, author: author.isEmpty ? fileAuthor : author,
                                format: "pdf", chapterCount: document.pageCount, fileSize: size, coverPath: coverPath)
        } catch {
            BookStorage.delete(id: id)
            throw error
        }
    }

    /// PDF 书签目录：start 存页码，length 存层级
    static func outlineChapters(_ document: PDFDocument) -> [Chapter] {
        guard let root = document.outlineRoot else { return [] }
        var result: [Chapter] = []
        func walk(_ item: PDFOutline, depth: Int) {
            for index in 0..<item.numberOfChildren {
                guard let child = item.child(at: index) else { continue }
                let label = (child.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !label.isEmpty, let page = child.destination?.page {
                    let pageIndex = document.index(for: page)
                    if pageIndex != NSNotFound { result.append(Chapter(title: label, start: pageIndex, length: depth)) }
                }
                if depth < 3 { walk(child, depth: depth + 1) }
            }
        }
        walk(root, depth: 0)
        return result
    }

    // MARK: - 公用

    static func xhtml(title: String, css: String, body: String) -> String {
        """
        <?xml version="1.0" encoding="utf-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml">
        <head><title>\(MarkdownConverter.escape(title))</title><link rel="stylesheet" type="text/css" href="\(css)"/></head>
        <body>
        \(body)
        </body>
        </html>
        """
    }
}

// MARK: - Markdown 转 XHTML

enum MarkdownConverter {
    struct Section {
        var title: String
        var body: [String]
    }

    static let css = """
    h1, h2, h3, h4, h5, h6 { text-align: center; text-indent: 0; font-weight: bold; margin: 1em 0 0.8em 0; }
    h1 { font-size: 1.5em; }
    h2 { font-size: 1.3em; }
    h3 { font-size: 1.15em; }
    p { text-indent: 2em; margin: 0.4em 0; }
    li { text-indent: 0; margin: 0.2em 0; }
    blockquote { margin: 0.6em 0 0.6em 0.4em; padding: 0.2em 0 0.2em 0.8em; border-left: 3px solid rgba(128,128,128,0.55); }
    blockquote p { text-indent: 0; }
    pre { text-indent: 0; margin: 0.6em 0; padding: 0.6em; background-color: rgba(128,128,128,0.14); border-radius: 6px; font-size: 0.85em; }
    code { font-family: monospace; }
    p.table { text-indent: 0; }
    hr { margin: 1em 0; }
    """

    /// 按标题分章：用出现至少两次的最高一级标题；没有就按 TXT 的章节规则；再没有就整篇一章
    static func split(_ text: String) -> [Section] {
        let lines = text.components(separatedBy: "\n")
        var counts = [Int](repeating: 0, count: 7)
        var inFence = false
        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inFence.toggle(); continue }
            if !inFence, let level = headingLevel(line) { counts[level] += 1 }
        }
        if let level = (1...3).first(where: { counts[$0] >= 2 }) {
            var sections: [Section] = []
            var current = Section(title: "", body: [])
            inFence = false
            for line in lines {
                if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inFence.toggle() }
                if !inFence, headingLevel(line) == level {
                    if !current.body.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) || !current.title.isEmpty {
                        if current.title.isEmpty { current.title = "前言" }
                        sections.append(current)
                    }
                    current = Section(title: plain(headingText(line)), body: [line])
                } else {
                    current.body.append(line)
                }
            }
            sections.append(current)
            return sections
        }
        let chapters = TXTChapterParser.parse(text)
        if chapters.count > 1 {
            let ns = text as NSString
            return chapters.map { chapter in
                let range = NSRange(location: chapter.start, length: chapter.length)
                guard NSMaxRange(range) <= ns.length else { return Section(title: chapter.title, body: []) }
                return Section(title: chapter.title, body: ns.substring(with: range).components(separatedBy: "\n"))
            }
        }
        return [Section(title: "", body: lines)]
    }

    static func headingLevel(_ line: String) -> Int? {
        var level = 0
        for character in line {
            if character == "#" { level += 1 } else { break }
        }
        guard (1...6).contains(level) else { return nil }
        let rest = line.dropFirst(level)
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        return level
    }

    static func headingText(_ line: String) -> String {
        var text = line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
        while text.hasSuffix("#") { text.removeLast() }
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// 去掉行内标记，用作目录标题
    static func plain(_ text: String) -> String {
        var result = text
        for (pattern, template) in [(#"!\[([^\]]*)\]\([^)]*\)"#, "$1"), (#"\[([^\]]+)\]\([^)]*\)"#, "$1"),
                                    (#"[*_~`]+"#, "")] {
            result = result.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func inline(_ text: String) -> String {
        var result = escape(text)
        let rules: [(String, String)] = [
            (#"`([^`]+)`"#, "<code>$1</code>"),
            (#"!\[([^\]]*)\]\([^)]*\)"#, "<i>$1</i>"),
            (#"\[([^\]]+)\]\([^)]*\)"#, "<u>$1</u>"),
            (#"\*\*\*([^*]+)\*\*\*"#, "<b><i>$1</i></b>"),
            (#"\*\*([^*]+)\*\*"#, "<b>$1</b>"),
            (#"__([^_]+)__"#, "<b>$1</b>"),
            (#"(?<![*\w])\*([^*\s][^*]*)\*(?!\*)"#, "<i>$1</i>"),
            (#"~~([^~]+)~~"#, "<s>$1</s>"),
        ]
        for (pattern, template) in rules {
            result = result.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return result
    }

    private static func joinLines(_ lines: [String]) -> String {
        var result = ""
        for line in lines.map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
            if let last = result.unicodeScalars.last, let first = line.unicodeScalars.first,
               last.isASCII, first.isASCII, CharacterSet.alphanumerics.contains(last) || ",.;:!?".unicodeScalars.contains(last) {
                result += " "
            }
            result += line
        }
        return result
    }

    private static func listMarker(_ line: String) -> (ordered: Bool, content: String)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        for marker in ["- ", "* ", "+ "] where trimmed.hasPrefix(marker) {
            return (false, String(trimmed.dropFirst(2)))
        }
        if let match = trimmed.range(of: #"^\d{1,4}[.)]\s+"#, options: .regularExpression) {
            return (true, String(trimmed[match.upperBound...]))
        }
        return nil
    }

    private static func isRule(_ line: String) -> Bool {
        let compact = line.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3, let first = compact.first, "-*_".contains(first) else { return false }
        return compact.allSatisfy { $0 == first }
    }

    static func html(_ lines: [String]) -> String {
        var output: [String] = []
        var paragraph: [String] = []
        var quote: [String] = []
        var list: [String] = []
        var listOrdered = false
        var fence: [String]?

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            let text = joinLines(paragraph)
            if !text.isEmpty { output.append("<p>\(inline(text))</p>") }
            paragraph.removeAll()
        }
        func flushQuote() {
            guard !quote.isEmpty else { return }
            let blocks = quote.split(separator: "", omittingEmptySubsequences: true)
                .map { "<p>\(inline(joinLines(Array($0))))</p>" }
            output.append("<blockquote>\(blocks.joined())</blockquote>")
            quote.removeAll()
        }
        func flushList() {
            guard !list.isEmpty else { return }
            let tag = listOrdered ? "ol" : "ul"
            output.append("<\(tag)>" + list.map { "<li>\(inline($0))</li>" }.joined() + "</\(tag)>")
            list.removeAll()
        }
        func flushAll() {
            flushParagraph()
            flushQuote()
            flushList()
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                if let code = fence {
                    output.append("<pre><code>\(escape(code.joined(separator: "\n")))</code></pre>")
                    fence = nil
                } else {
                    flushAll()
                    fence = []
                }
                continue
            }
            if fence != nil {
                fence?.append(line)
                continue
            }
            if trimmed.isEmpty {
                flushParagraph()
                flushList()
                if !quote.isEmpty { quote.append("") }
                continue
            }
            if let level = headingLevel(trimmed) {
                flushAll()
                output.append("<h\(level)>\(inline(headingText(trimmed)))</h\(level)>")
                continue
            }
            if isRule(trimmed) {
                flushAll()
                output.append("<hr/>")
                continue
            }
            if trimmed.hasPrefix(">") {
                flushParagraph()
                flushList()
                var content = String(trimmed.dropFirst())
                if content.hasPrefix(" ") { content.removeFirst() }
                quote.append(content)
                continue
            }
            if let item = listMarker(line) {
                flushParagraph()
                flushQuote()
                if !list.isEmpty && listOrdered != item.ordered { flushList() }
                listOrdered = item.ordered
                list.append(item.content)
                continue
            }
            if trimmed.hasPrefix("|") {
                flushAll()
                // 表格：去掉分隔行，每行单元格用竖线隔开显示
                let cells = trimmed.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                if cells.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } }) { continue }
                output.append("<p class=\"table\">\(cells.map { inline($0) }.joined(separator: "　│　"))</p>")
                continue
            }
            if !list.isEmpty, line.hasPrefix("  ") {
                list[list.count - 1] += " " + trimmed
                continue
            }
            flushQuote()
            flushList()
            paragraph.append(trimmed)
        }
        if let code = fence { output.append("<pre><code>\(escape(code.joined(separator: "\n")))</code></pre>") }
        flushAll()
        return output.joined(separator: "\n")
    }
}
