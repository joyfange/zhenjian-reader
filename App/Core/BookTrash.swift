import Foundation
import SwiftData

/// 回收站（v0.62.0）：书架上删除的书先放这里 30 天，可以恢复；过期的在启动时彻底清除。
///
/// 放进回收站时：书和它的书签、划线、想法从数据库里拿出来，写成一个记录文件 Documents/Trash/<书 id>.json
/// （和备份用的是同一种记录格式）；书籍文件（Books/ 下的正文、目录、解压目录、封面）、想法图片、
/// 分组 / 标签 / 系列 / 置顶关系都原地不动。恢复就是把记录写回数据库。
/// 整个 Documents 都进备份，回收站跟着备份走；恢复备份后重新读一遍（见 BackupManager.restore）。
@MainActor
final class BookTrash: ObservableObject {
    static let shared = BookTrash()
    static let retentionDays = 30

    struct Entry: Codable, Identifiable {
        var book: BackupManifest.BookRecord
        var annotations: [BackupManifest.AnnotationRecord]
        var deletedAt: Date
        var id: UUID { book.id }
    }

    @Published private(set) var entries: [Entry] = []

    private var directory: URL {
        let url = URL.documentsDirectory.appending(path: "Trash", directoryHint: .isDirectory)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    private func fileURL(for id: UUID) -> URL { directory.appending(path: "\(id.uuidString).json") }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private init() { reload() }

    func reload() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        var loaded: [Entry] = []
        for name in names where name.hasSuffix(".json") {
            guard let data = try? Data(contentsOf: directory.appending(path: name)),
                  let entry = try? Self.decoder.decode(Entry.self, from: data) else { continue }
            loaded.append(entry)
        }
        entries = loaded.sorted { $0.deletedAt > $1.deletedAt }
    }

    /// 回收站里书的 id（存储清理不能把它们的文件当成残留删掉）
    var ids: Set<UUID> { Set(entries.map(\.id)) }

    func daysLeft(_ entry: Entry) -> Int {
        let expiry = entry.deletedAt.addingTimeInterval(TimeInterval(Self.retentionDays * 86_400))
        return max(Int(ceil(expiry.timeIntervalSinceNow / 86_400)), 0)
    }

    // MARK: 放进回收站

    /// 把书放进回收站。记录文件写不进去时什么都不动，返回 false
    @discardableResult
    func moveToTrash(_ book: Book, context: ModelContext) -> Bool {
        let id = book.id
        let notes = (try? context.fetch(FetchDescriptor<Annotation>(predicate: #Predicate<Annotation> { $0.bookID == id }))) ?? []
        let entry = Entry(book: BackupManifest.BookRecord(book), annotations: notes.map { BackupManifest.AnnotationRecord($0) },
                          deletedAt: Date())
        guard let data = try? Self.encoder.encode(entry), (try? data.write(to: fileURL(for: id), options: .atomic)) != nil else {
            return false
        }
        let speech = ReadAloudController.shared
        if speech.bookID == id { speech.stop() }
        BookTransitionCenter.shared.forget(id)
        ShelfInfoCache.forget(id)
        for note in notes { context.delete(note) }
        context.delete(book)
        try? context.save()
        entries.removeAll { $0.id == id }
        entries.insert(entry, at: 0)
        return true
    }

    // MARK: 恢复

    /// 恢复到书架（书签、笔记一起回来）。书架上已经有这本书（比如恢复过备份）时只去掉回收站里这一条
    func restore(_ entry: Entry, context: ModelContext) {
        let id = entry.id
        let existing = (try? context.fetch(FetchDescriptor<Book>(predicate: #Predicate<Book> { $0.id == id }))) ?? []
        if existing.isEmpty {
            let book = entry.book.makeBook()
            entry.book.apply(to: book)
            context.insert(book)
            let current = (try? context.fetch(FetchDescriptor<Annotation>(predicate: #Predicate<Annotation> { $0.bookID == id }))) ?? []
            var known = Set(current.map(\.id))
            for record in entry.annotations where !known.contains(record.id) {
                let note = record.makeAnnotation()
                record.apply(to: note)
                context.insert(note)
                known.insert(record.id)
            }
            try? context.save()
        }
        ShelfInfoCache.forget(id)
        removeRecord(id)
    }

    // MARK: 彻底删除

    /// 彻底删除：书籍文件、想法图片、分组标签系列关系、原封面记录都清掉
    func purge(_ entry: Entry) {
        let id = entry.id
        BookStorage.delete(id: id)
        for note in entry.annotations { NoteAttachments.removeAll(for: note.id) }
        ShelfStore.shared.forget(id)
        BookTransitionCenter.shared.forget(id)
        ShelfInfoCache.forget(id)
        UserDefaults.standard.removeObject(forKey: "cover.original.\(id.uuidString)")
        removeRecord(id)
    }

    func purgeAll() {
        for entry in entries { purge(entry) }
    }

    /// 启动时：超过 30 天的彻底删除
    func purgeExpired() {
        reload()
        let cutoff = Date().addingTimeInterval(-TimeInterval(Self.retentionDays * 86_400))
        for entry in entries where entry.deletedAt < cutoff { purge(entry) }
    }

    /// 恢复备份后：书架上已经有的书，回收站里对应的那条去掉（只删记录，不删文件）
    func dropEntries(alreadyOnShelf liveIDs: Set<UUID>) {
        for entry in entries where liveIDs.contains(entry.id) { removeRecord(entry.id) }
    }

    private func removeRecord(_ id: UUID) {
        try? FileManager.default.removeItem(at: fileURL(for: id))
        entries.removeAll { $0.id == id }
    }
}
