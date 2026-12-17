import Foundation
import SwiftData

enum BookImportError: LocalizedError {
    case unsupported(String)
    case unreadable
    case empty

    var errorDescription: String? {
        switch self {
        case .unsupported(let ext): return "暂不支持 .\(ext) 格式"
        case .unreadable: return "无法识别文件编码"
        case .empty: return "文件内容为空"
        }
    }
}

enum BookImporter {
    static let textExtensions: Set<String> = ["txt", "text", ""]
    static let supportedExtensions: Set<String> = ["txt", "text", "", "epub"]

    @discardableResult
    static func importFile(at url: URL, into context: ModelContext) throws -> Book {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.lowercased()
        if ext == "epub" { return try importEPUB(at: url, into: context) }
        guard textExtensions.contains(ext) else { throw BookImportError.unsupported(ext) }

        let data = try Data(contentsOf: url)
        guard let raw = TextEncodingDetector.decode(data) else { throw BookImportError.unreadable }
        let text = TextNormalizer.normalize(raw)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw BookImportError.empty }

        let chapters = TXTChapterParser.parse(text)
        let id = UUID()
        try BookStorage.save(text: text, chapters: chapters, for: id)

        let (title, author) = parseName(url.deletingPathExtension().lastPathComponent)
        let book = Book(id: id, title: title, author: author, format: "txt",
                        chapterCount: chapters.count, fileSize: data.count)
        context.insert(book)
        return book
    }

    private static func importEPUB(at url: URL, into context: ModelContext) throws -> Book {
        let id = UUID()
        let directory = BookStorage.contentDirectory(for: id)
        do {
            let archive = try ZipArchive(url: url)
            try archive.extractAll(to: directory)
            let package = try EPUBParser.parse(root: directory)
            let chapters = EPUBParser.chapters(for: package, root: directory)
            try BookStorage.saveChapters(chapters, for: id)

            let (fileTitle, fileAuthor) = parseName(url.deletingPathExtension().lastPathComponent)
            let title = package.title.isEmpty ? fileTitle : package.title
            let author = package.author.isEmpty ? fileAuthor : package.author
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let book = Book(id: id, title: title, author: author, format: "epub",
                            chapterCount: chapters.count, fileSize: size)
            if let cover = package.coverHref,
               FileManager.default.fileExists(atPath: directory.appending(path: cover).path) {
                book.coverPath = id.uuidString + "/" + cover
            }
            context.insert(book)
            return book
        } catch {
            BookStorage.delete(id: id)
            throw error
        }
    }

    /// 从文件名解析书名与作者，例如「《三体》作者：刘慈欣」
    static func parseName(_ name: String) -> (String, String) {
        var title = name
        var author = ""
        if let range = name.range(of: "作者") {
            title = String(name[..<range.lowerBound])
            author = String(name[range.upperBound...])
                .trimmingCharacters(in: CharacterSet(charactersIn: "：: \u{3000}-_"))
        }
        if let open = title.firstIndex(of: "《"), let close = title.firstIndex(of: "》"), open < close {
            title = String(title[title.index(after: open)..<close])
        }
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: " \u{3000}-_"))
        return (title.isEmpty ? name : title, author)
    }
}
