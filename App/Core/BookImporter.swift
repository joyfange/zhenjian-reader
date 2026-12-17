import Foundation
import SwiftData

enum BookImportError: LocalizedError {
    case unsupported(String)
    case unreadable
    case empty
    case locked

    var errorDescription: String? {
        switch self {
        case .unsupported(let ext): return "暂不支持 .\(ext) 格式"
        case .unreadable: return "无法识别文件编码"
        case .empty: return "文件内容为空"
        case .locked: return "PDF 有密码保护，暂时无法打开"
        }
    }
}

/// 已完成解析、尚未写入书架的书
struct PreparedBook: Sendable {
    let id: UUID
    let title: String
    let author: String
    let format: String
    let chapterCount: Int
    let fileSize: Int
    let coverPath: String?
}

enum BookImporter {
    static let textExtensions: Set<String> = ["txt", "text", ""]
    static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd"]
    static let comicExtensions: Set<String> = ["cbz", "zip"]
    static let supportedExtensions: Set<String> = textExtensions.union(markdownExtensions).union(comicExtensions)
        .union(["epub", "pdf"]).union(MOBIImporter.extensions)

    /// 在后台读取并解析文件（拷贝、解压、分章），不碰数据库
    static func prepare(_ url: URL) async throws -> PreparedBook {
        try await Task.detached(priority: .userInitiated) {
            try prepareSync(url)
        }.value
    }

    /// 写入书架（主线程）
    @MainActor
    @discardableResult
    static func insert(_ prepared: PreparedBook, into context: ModelContext) -> Book {
        let book = Book(id: prepared.id, title: prepared.title, author: prepared.author, format: prepared.format,
                        chapterCount: prepared.chapterCount, fileSize: prepared.fileSize)
        book.coverPath = prepared.coverPath
        context.insert(book)
        return book
    }

    private static func prepareSync(_ url: URL) throws -> PreparedBook {
        let ext = url.pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else { throw BookImportError.unsupported(ext) }
        let local = try copyToTemporary(url)
        defer { try? FileManager.default.removeItem(at: local) }
        let (fileTitle, fileAuthor) = parseName(url.deletingPathExtension().lastPathComponent)
        if ext == "epub" {
            return try prepareEPUB(at: local, fileTitle: fileTitle, fileAuthor: fileAuthor)
        }
        if MOBIImporter.extensions.contains(ext) {
            return try MOBIImporter.prepare(at: local, fileTitle: fileTitle, fileAuthor: fileAuthor)
        }
        if ext == "pdf" {
            return try ExtraFormatImporter.preparePDF(at: local, fileTitle: fileTitle, fileAuthor: fileAuthor)
        }
        if comicExtensions.contains(ext) {
            return try ExtraFormatImporter.prepareComic(at: local, fileTitle: fileTitle, fileAuthor: fileAuthor)
        }
        if markdownExtensions.contains(ext) {
            return try ExtraFormatImporter.prepareMarkdown(data: try Data(contentsOf: local), fileTitle: fileTitle,
                                                           fileAuthor: fileAuthor)
        }

        let data = try Data(contentsOf: local)
        guard let raw = TextEncodingDetector.decode(data) else { throw BookImportError.unreadable }
        let text = TextNormalizer.normalize(raw)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw BookImportError.empty }

        let chapters = TXTChapterParser.parse(text)
        let id = UUID()
        try BookStorage.save(text: text, chapters: chapters, for: id)
        return PreparedBook(id: id, title: fileTitle, author: fileAuthor, format: "txt",
                            chapterCount: chapters.count, fileSize: data.count, coverPath: nil)
    }

    private static func prepareEPUB(at url: URL, fileTitle: String, fileAuthor: String) throws -> PreparedBook {
        let id = UUID()
        let directory = BookStorage.contentDirectory(for: id)
        do {
            let archive = try ZipArchive(url: url)
            try archive.extractAll(to: directory)
            let package = try EPUBParser.parse(root: directory)
            let chapters = EPUBParser.chapters(for: package, root: directory)
            try BookStorage.saveChapters(chapters, for: id)

            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            var coverPath: String?
            if let cover = package.coverHref,
               FileManager.default.fileExists(atPath: directory.appending(path: cover).path) {
                coverPath = id.uuidString + "/" + cover
            }
            return PreparedBook(id: id, title: package.title.isEmpty ? fileTitle : package.title,
                                author: package.author.isEmpty ? fileAuthor : package.author,
                                format: "epub", chapterCount: chapters.count, fileSize: size, coverPath: coverPath)
        } catch {
            BookStorage.delete(id: id)
            throw error
        }
    }

    /// 通过文件协调拷贝到临时目录：iCloud 中尚未下载的文件会先下载，其他 App 共享来的文件也能读
    private static func copyToTemporary(_ url: URL) throws -> URL {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let target = FileManager.default.temporaryDirectory
            .appending(path: "import-\(UUID().uuidString)")
            .appendingPathExtension(url.pathExtension)
        var coordinatorError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [.withoutChanges], error: &coordinatorError) { readURL in
            do {
                try FileManager.default.copyItem(at: readURL, to: target)
            } catch {
                copyError = error
            }
        }
        if copyError != nil || coordinatorError != nil {
            // 协调失败时直接读取一次
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.copyItem(at: url, to: target)
        }
        return target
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
