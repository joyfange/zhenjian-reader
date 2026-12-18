import Foundation

/// 书架排序方式
enum ShelfSort: String, CaseIterable, Identifiable {
    case recent, added, title, progress
    var id: String { rawValue }
    var name: String {
        switch self {
        case .recent: return "最近阅读"
        case .added: return "导入时间"
        case .title: return "书名"
        case .progress: return "阅读进度"
        }
    }
}

/// 书架分组与置顶（存 JSON，不改书籍数据库）
@MainActor
final class ShelfStore: ObservableObject {
    static let shared = ShelfStore()

    struct Group: Codable, Identifiable, Hashable {
        var id = UUID()
        var name: String
    }

    private struct Snapshot: Codable {
        var groups: [Group] = []
        var membership: [String: UUID] = [:]
        var pinned: [String] = []
    }

    @Published private(set) var groups: [Group] = []
    @Published private(set) var membership: [UUID: UUID] = [:]
    @Published private(set) var pinned: Set<UUID> = []

    private let fileURL = URL.documentsDirectory.appending(path: "shelf.json")

    private init() { reload() }

    func reload() {
        guard let data = try? Data(contentsOf: fileURL), let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        groups = snapshot.groups
        membership = Dictionary(snapshot.membership.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } },
                                uniquingKeysWith: { first, _ in first })
        pinned = Set(snapshot.pinned.compactMap(UUID.init(uuidString:)))
    }

    private func persist() {
        var snapshot = Snapshot()
        snapshot.groups = groups
        snapshot.membership = Dictionary(membership.map { ($0.key.uuidString, $0.value) }, uniquingKeysWith: { first, _ in first })
        snapshot.pinned = pinned.map(\.uuidString)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    @discardableResult
    func addGroup(_ name: String) -> Group? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        if let existing = groups.first(where: { $0.name == clean }) { return existing }
        let group = Group(name: clean)
        groups.append(group)
        persist()
        return group
    }

    func rename(_ id: UUID, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let index = groups.firstIndex(where: { $0.id == id }) else { return }
        groups[index].name = clean
        persist()
    }

    func deleteGroup(_ id: UUID) {
        groups.removeAll { $0.id == id }
        membership = membership.filter { $0.value != id }
        persist()
    }

    func moveGroups(from source: IndexSet, to destination: Int) {
        groups.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    func group(of book: UUID) -> UUID? {
        guard let id = membership[book], groups.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    func setGroup(_ group: UUID?, for books: [UUID]) {
        for book in books {
            if let group { membership[book] = group } else { membership.removeValue(forKey: book) }
        }
        persist()
    }

    func togglePin(_ book: UUID) {
        if pinned.contains(book) { pinned.remove(book) } else { pinned.insert(book) }
        persist()
    }

    func forget(_ book: UUID) {
        membership.removeValue(forKey: book)
        pinned.remove(book)
        persist()
    }
}
