import Foundation
import UIKit

enum BookStorage {
    static var booksDirectory: URL {
        let url = URL.documentsDirectory.appending(path: "Books", directoryHint: .isDirectory)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    static func textURL(for id: UUID) -> URL {
        booksDirectory.appending(path: "\(id.uuidString).txt")
    }

    static func tocURL(for id: UUID) -> URL {
        booksDirectory.appending(path: "\(id.uuidString).toc.json")
    }

    /// EPUB 解压目录
    static func contentDirectory(for id: UUID) -> URL {
        booksDirectory.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    static func coverURL(relativePath: String?) -> URL? {
        guard let relativePath, !relativePath.isEmpty else { return nil }
        return booksDirectory.appending(path: relativePath)
    }

    static func saveChapters(_ chapters: [Chapter], for id: UUID) throws {
        let data = try JSONEncoder().encode(chapters)
        try data.write(to: tocURL(for: id), options: .atomic)
    }

    static func loadText(for id: UUID) -> String {
        (try? String(contentsOf: textURL(for: id), encoding: .utf8)) ?? ""
    }

    static func loadChapters(for id: UUID) -> [Chapter] {
        guard let data = try? Data(contentsOf: tocURL(for: id)) else { return [] }
        return (try? JSONDecoder().decode([Chapter].self, from: data)) ?? []
    }

    static func save(text: String, chapters: [Chapter], for id: UUID) throws {
        try text.write(to: textURL(for: id), atomically: true, encoding: .utf8)
        try saveChapters(chapters, for: id)
    }

    static func delete(id: UUID) {
        try? FileManager.default.removeItem(at: textURL(for: id))
        try? FileManager.default.removeItem(at: tocURL(for: id))
        try? FileManager.default.removeItem(at: contentDirectory(for: id))
        removeCustomCovers(for: id)
    }

    /// 自定义封面：Books/<id>.cover-<时间>.jpg，换封面时文件名变化，避免图片缓存显示旧图
    static func saveCustomCover(_ data: Data, for id: UUID) -> String? {
        guard let image = UIImage(data: data) else { return nil }
        let maxSide: CGFloat = 900
        let scale = min(1, maxSide / max(image.size.width, image.size.height, 1))
        let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let jpeg = resized.jpegData(compressionQuality: 0.85) else { return nil }
        removeCustomCovers(for: id)
        let name = "\(id.uuidString).cover-\(Int(Date().timeIntervalSince1970)).jpg"
        do {
            try jpeg.write(to: booksDirectory.appending(path: name), options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    static func removeCustomCovers(for id: UUID) {
        let prefix = "\(id.uuidString).cover-"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: booksDirectory.path)) ?? []
        for name in names where name.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: booksDirectory.appending(path: name))
        }
    }

    /// 书占用的空间（字节）
    static func size(of id: UUID) -> Int {
        var total = 0
        let manager = FileManager.default
        for url in [textURL(for: id), tocURL(for: id)] {
            total += (try? manager.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        }
        if let enumerator = manager.enumerator(at: contentDirectory(for: id), includingPropertiesForKeys: [.fileSizeKey]) {
            for case let url as URL in enumerator {
                total += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            }
        }
        return total
    }

    /// 全部书籍占用的空间（字节）
    static func totalSize() -> Int {
        var total = 0
        if let enumerator = FileManager.default.enumerator(at: booksDirectory, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let url as URL in enumerator {
                total += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            }
        }
        return total
    }
}
