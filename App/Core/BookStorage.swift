import Foundation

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

    static func loadText(for id: UUID) -> String {
        (try? String(contentsOf: textURL(for: id), encoding: .utf8)) ?? ""
    }

    static func loadChapters(for id: UUID) -> [Chapter] {
        guard let data = try? Data(contentsOf: tocURL(for: id)) else { return [] }
        return (try? JSONDecoder().decode([Chapter].self, from: data)) ?? []
    }

    static func save(text: String, chapters: [Chapter], for id: UUID) throws {
        try text.write(to: textURL(for: id), atomically: true, encoding: .utf8)
        let data = try JSONEncoder().encode(chapters)
        try data.write(to: tocURL(for: id), options: .atomic)
    }

    static func delete(id: UUID) {
        try? FileManager.default.removeItem(at: textURL(for: id))
        try? FileManager.default.removeItem(at: tocURL(for: id))
    }
}
