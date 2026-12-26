import Foundation

/// 书脊视图里一本书的摆法（v0.68.5）
enum SpinePose: String, CaseIterable, Identifiable {
    case upright, leanLeft, leanRight, flat
    var id: String { rawValue }

    var name: String {
        switch self {
        case .upright: return "竖立"
        case .leanLeft: return "向左斜靠"
        case .leanRight: return "向右斜靠"
        case .flat: return "平躺"
        }
    }

    var icon: String {
        switch self {
        case .upright: return "book.closed"
        case .leanLeft: return "arrow.up.left"
        case .leanRight: return "arrow.up.right"
        case .flat: return "arrow.right"
        }
    }
}

/// 书架排序方式
enum ShelfSort: String, CaseIterable, Identifiable {
    case recent, added, title, progress, wordCount, author, fileSize, rating, manual
    var id: String { rawValue }
    var name: String {
        switch self {
        case .recent: return "最近阅读"
        case .added: return "导入时间"
        case .title: return "书名"
        case .progress: return "阅读进度"
        case .wordCount: return "字数"
        case .author: return "作者"
        case .fileSize: return "文件大小"
        case .rating: return "评分"
        case .manual: return "自定义"
        }
    }

    var icon: String {
        switch self {
        case .recent: return "clock"
        case .added: return "tray.and.arrow.down"
        case .title: return "textformat"
        case .progress: return "chart.bar"
        case .wordCount: return "character.book.closed"
        case .author: return "person"
        case .fileSize: return "doc"
        case .rating: return "star"
        case .manual: return "hand.draw"
        }
    }

    /// 默认方向（v0.62.0 写死）：书名、作者从 A 到 Z（升序）；其余从大到小、从新到旧（降序）。
    /// 再点一次同一项切换成相反方向
    var defaultAscending: Bool { self == .title || self == .author || self == .manual }
}

/// 书架分组、标签、系列与置顶（存 Documents/shelf.json，不改书籍数据库）。
/// v0.62.0 加了标签和系列：新字段都按「有就读、没有就空」解码，旧版本写的 shelf.json 照常读出；
/// 旧版本读新文件时会忽略不认识的字段（它的解码只要求 groups / membership / pinned 三项，这三项一直都写）
@MainActor
final class ShelfStore: ObservableObject {
    static let shared = ShelfStore()

    struct Group: Codable, Identifiable, Hashable {
        var id = UUID()
        var name: String
    }

    /// 标签（v0.62.0）：一本书可以有多个标签
    struct Tag: Codable, Identifiable, Hashable {
        var id = UUID()
        var name: String
        /// 预留的标签颜色（十六进制，可选）
        var colorHex: String? = nil
    }

    /// 系列（v0.62.0）：同一系列的几本书在书架上叠成一格
    struct Series: Codable, Identifiable, Hashable {
        var id = UUID()
        var name: String
        var createdAt = Date()
        /// 系列封面用哪一卷的封面（nil = 当前在读的那一卷）
        var coverBookID: UUID? = nil

        init(name: String) { self.name = name }

        private enum CodingKeys: String, CodingKey { case id, name, createdAt, coverBookID }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(UUID.self, forKey: .id)
            name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "系列"
            createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date()
            coverBookID = (try? c.decodeIfPresent(UUID.self, forKey: .coverBookID)) ?? nil
        }
    }

    private struct Snapshot: Codable {
        var groups: [Group] = []
        var membership: [String: UUID] = [:]
        var pinned: [String] = []
        var tags: [Tag] = []
        var tagMembership: [String: [UUID]] = [:]
        var series: [Series] = []
        var seriesMembership: [String: UUID] = [:]
        var seriesOrder: [String: Int] = [:]
        /// 私密书（v0.63.0）：只存 id，不进书籍数据库
        var privateIDs: [String] = []
        /// 私密名单的校验码（v0.63.1，HMAC-SHA256，密钥在钥匙串里）。旧文件没有，读出来是 nil
        var privateCheck: String? = nil
        /// 自定义排序（v0.68.4）：书和系列的 id，从前到后
        var manualOrder: [String] = []
        /// 书脊视图里每本书的摆法（v0.68.5）：书 id → SpinePose 原始值；没写的是「跟随书架」
        var poses: [String: String] = [:]

        init() {}

        private enum CodingKeys: String, CodingKey {
            case groups, membership, pinned, tags, tagMembership, series, seriesMembership, seriesOrder, privateIDs, privateCheck
            case manualOrder, poses
        }

        /// 每一项单独解码、坏一项不影响其他项（以前任何一项读不出来整个文件就读不出来）
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            groups = (try? c.decodeIfPresent([Group].self, forKey: .groups)) ?? []
            membership = (try? c.decodeIfPresent([String: UUID].self, forKey: .membership)) ?? [:]
            pinned = (try? c.decodeIfPresent([String].self, forKey: .pinned)) ?? []
            tags = (try? c.decodeIfPresent([Tag].self, forKey: .tags)) ?? []
            tagMembership = (try? c.decodeIfPresent([String: [UUID]].self, forKey: .tagMembership)) ?? [:]
            series = (try? c.decodeIfPresent([Series].self, forKey: .series)) ?? []
            seriesMembership = (try? c.decodeIfPresent([String: UUID].self, forKey: .seriesMembership)) ?? [:]
            seriesOrder = (try? c.decodeIfPresent([String: Int].self, forKey: .seriesOrder)) ?? [:]
            privateIDs = (try? c.decodeIfPresent([String].self, forKey: .privateIDs)) ?? []
            privateCheck = (try? c.decodeIfPresent(String.self, forKey: .privateCheck)) ?? nil
            manualOrder = (try? c.decodeIfPresent([String].self, forKey: .manualOrder)) ?? []
            poses = (try? c.decodeIfPresent([String: String].self, forKey: .poses)) ?? [:]
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(groups, forKey: .groups)
            try c.encode(membership, forKey: .membership)
            try c.encode(pinned, forKey: .pinned)
            try c.encode(tags, forKey: .tags)
            try c.encode(tagMembership, forKey: .tagMembership)
            try c.encode(series, forKey: .series)
            try c.encode(seriesMembership, forKey: .seriesMembership)
            try c.encode(seriesOrder, forKey: .seriesOrder)
            try c.encode(privateIDs, forKey: .privateIDs)
            try c.encodeIfPresent(privateCheck, forKey: .privateCheck)
            try c.encode(manualOrder, forKey: .manualOrder)
            try c.encode(poses, forKey: .poses)
        }
    }

    @Published private(set) var groups: [Group] = []
    @Published private(set) var membership: [UUID: UUID] = [:]
    /// 置顶的书和系列（系列 id 和书 id 都是 UUID，不会撞）
    @Published private(set) var pinned: Set<UUID> = []
    @Published private(set) var tags: [Tag] = []
    @Published private(set) var tagMembership: [UUID: Set<UUID>] = [:]
    @Published private(set) var series: [Series] = []
    @Published private(set) var seriesMembership: [UUID: UUID] = [:]
    @Published private(set) var seriesOrder: [UUID: Int] = [:]
    /// 私密书的 id（v0.63.0，见 PrivateShelf）。书进回收站时保留，彻底删除时去掉
    @Published private(set) var privateIDs: Set<UUID> = []
    /// 自定义排序（v0.68.4）：书和系列的 id，从前到后；不在里面的（新导入的）排在最前
    @Published private(set) var manualOrder: [UUID] = []
    /// 书脊视图里单独设过摆法的书（v0.68.5）
    @Published private(set) var poses: [UUID: SpinePose] = [:]
    /// 最近一次读 shelf.json 时私密名单的校验没通过（旧版本文件、别的设备的备份、被改过）。恢复备份后用来提示一句
    private(set) var privateCheckFailed = false

    private let fileURL = URL.documentsDirectory.appending(path: "shelf.json")

    private init() { reload() }

    func reload() {
        // v0.63.1（A2）：私密名单在钥匙串里另有一份。shelf.json 被删、被改、被一份旧备份盖掉，都不会让私密书露出来：
        // 名单 = 文件里的 ∪ 钥匙串里的；只有在 App 里「取消私密」（或书被彻底删除）才会把书从名单里去掉
        let kept = PrivateListGuard.storedIDs()
        privateCheckFailed = false
        guard let data = try? Data(contentsOf: fileURL) else {
            if !kept.isEmpty { privateIDs = kept }
            return
        }
        guard let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            // 整个文件都读不出来（损坏）：先留一份副本，免得下一次保存把它盖掉
            let backup = URL.documentsDirectory.appending(path: "shelf.unreadable.json")
            if !FileManager.default.fileExists(atPath: backup.path) { try? data.write(to: backup, options: .atomic) }
            if !kept.isEmpty { privateIDs = privateIDs.union(kept) }
            return
        }
        func keyed<T>(_ dict: [String: T]) -> [UUID: T] {
            Dictionary(dict.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } },
                       uniquingKeysWith: { first, _ in first })
        }
        groups = snapshot.groups
        var seenOrder = Set<UUID>()
        manualOrder = snapshot.manualOrder.compactMap(UUID.init(uuidString:)).filter { seenOrder.insert($0).inserted }
        poses = keyed(snapshot.poses).compactMapValues { SpinePose(rawValue: $0) }
        membership = keyed(snapshot.membership)
        pinned = Set(snapshot.pinned.compactMap(UUID.init(uuidString:)))
        // 标签重名的（手改文件、两份数据合并）合成一个
        var seenTags: [String: UUID] = [:]
        var tagAlias: [UUID: UUID] = [:]
        var cleanTags: [Tag] = []
        for tag in snapshot.tags {
            let name = tag.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            if let existing = seenTags[name] { tagAlias[tag.id] = existing; continue }
            seenTags[name] = tag.id
            var copy = tag
            copy.name = name
            cleanTags.append(copy)
        }
        tags = cleanTags
        let validTags = Set(cleanTags.map(\.id))
        tagMembership = keyed(snapshot.tagMembership).compactMapValues { ids in
            let set = Set(ids.map { tagAlias[$0] ?? $0 }.filter { validTags.contains($0) })
            return set.isEmpty ? nil : set
        }
        series = snapshot.series
        let validSeries = Set(snapshot.series.map(\.id))
        seriesMembership = keyed(snapshot.seriesMembership).filter { validSeries.contains($0.value) }
        seriesOrder = keyed(snapshot.seriesOrder).filter { seriesMembership[$0.key] != nil }
        let fileIDs = Set(snapshot.privateIDs.compactMap(UUID.init(uuidString:)))
        let checked = PrivateListGuard.isValid(snapshot.privateIDs, check: snapshot.privateCheck)
        privateCheckFailed = !checked && (!snapshot.privateIDs.isEmpty || snapshot.privateCheck != nil)
        privateIDs = fileIDs.union(kept)
        // 文件里的名单不完整或没有校验码（旧版本、恢复了旧备份、被改过）：按合并后的名单重新写一遍
        if privateIDs != fileIDs || !checked || kept != privateIDs { persist() }
    }

    private func persist() {
        var snapshot = Snapshot()
        snapshot.groups = groups
        snapshot.membership = Dictionary(membership.map { ($0.key.uuidString, $0.value) }, uniquingKeysWith: { first, _ in first })
        snapshot.pinned = pinned.map(\.uuidString).sorted()
        snapshot.tags = tags
        let tagPairs: [(String, [UUID])] = tagMembership.compactMap { key, value -> (String, [UUID])? in
            value.isEmpty ? nil : (key.uuidString, value.sorted { $0.uuidString < $1.uuidString })
        }
        snapshot.tagMembership = Dictionary(tagPairs, uniquingKeysWith: { first, _ in first })
        snapshot.series = series
        snapshot.seriesMembership = Dictionary(seriesMembership.map { ($0.key.uuidString, $0.value) }, uniquingKeysWith: { first, _ in first })
        snapshot.seriesOrder = Dictionary(seriesOrder.map { ($0.key.uuidString, $0.value) }, uniquingKeysWith: { first, _ in first })
        snapshot.privateIDs = privateIDs.map(\.uuidString).sorted()
        snapshot.manualOrder = manualOrder.map(\.uuidString)
        snapshot.poses = Dictionary(poses.map { ($0.key.uuidString, $0.value.rawValue) }, uniquingKeysWith: { first, _ in first })
        snapshot.privateCheck = PrivateListGuard.check(snapshot.privateIDs)
        PrivateListGuard.store(privateIDs)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    private static func clean(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: 自定义排序（v0.68.4）

    func setManualOrder(_ ids: [UUID]) {
        var seen = Set<UUID>()
        let clean = ids.filter { seen.insert($0).inserted }
        guard clean != manualOrder else { return }
        manualOrder = clean
        persist()
    }

    /// 设一本书的摆法；nil = 跟随书架（错落摆放开着时按书名自动摆，关着时竖立）
    func setPose(_ pose: SpinePose?, for book: UUID) {
        guard poses[book] != pose else { return }
        poses[book] = pose
        persist()
    }

    // MARK: 分组

    @discardableResult
    func addGroup(_ name: String) -> Group? {
        let clean = Self.clean(name)
        guard !clean.isEmpty else { return nil }
        if let existing = groups.first(where: { $0.name == clean }) { return existing }
        let group = Group(name: clean)
        groups.append(group)
        persist()
        return group
    }

    func rename(_ id: UUID, to name: String) {
        let clean = Self.clean(name)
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

    // MARK: 置顶

    func togglePin(_ id: UUID) {
        if pinned.contains(id) { pinned.remove(id) } else { pinned.insert(id) }
        persist()
    }

    func setPinned(_ on: Bool, for ids: [UUID]) {
        for id in ids {
            if on { pinned.insert(id) } else { pinned.remove(id) }
        }
        persist()
    }

    // MARK: 标签

    /// 新建标签；同名的已经有了就返回已有的那个（重名合并）
    @discardableResult
    func addTag(_ name: String) -> Tag? {
        let clean = Self.clean(name)
        guard !clean.isEmpty else { return nil }
        if let existing = tags.first(where: { $0.name == clean }) { return existing }
        let tag = Tag(name: clean)
        tags.append(tag)
        persist()
        return tag
    }

    /// 改名；改成另一个已有标签的名字时两个标签合并（书都归到已有的那个）
    func renameTag(_ id: UUID, to name: String) {
        let clean = Self.clean(name)
        guard !clean.isEmpty, let index = tags.firstIndex(where: { $0.id == id }) else { return }
        if let other = tags.first(where: { $0.name == clean && $0.id != id }) {
            for (book, set) in tagMembership where set.contains(id) {
                var next = set
                next.remove(id)
                next.insert(other.id)
                tagMembership[book] = next
            }
            tags.remove(at: index)
        } else {
            tags[index].name = clean
        }
        persist()
    }

    /// 删除标签：只去掉标签，书不动
    func deleteTag(_ id: UUID) {
        tags.removeAll { $0.id == id }
        tagMembership = tagMembership.compactMapValues { set in
            let next = set.subtracting([id])
            return next.isEmpty ? nil : next
        }
        persist()
    }

    func moveTags(from source: IndexSet, to destination: Int) {
        tags.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    /// 这本书的标签 id（只算还存在的标签）
    func tagIDs(of book: UUID) -> Set<UUID> {
        guard let set = tagMembership[book], !set.isEmpty else { return [] }
        return set.filter { id in tags.contains { $0.id == id } }
    }

    /// 这本书的标签，按标签列表的顺序
    func tagList(of book: UUID) -> [Tag] {
        let ids = tagMembership[book] ?? []
        guard !ids.isEmpty else { return [] }
        return tags.filter { ids.contains($0.id) }
    }

    /// 批量覆盖：这些书的标签都换成 tagIDs
    func setTags(_ tagIDs: Set<UUID>, for books: [UUID]) {
        let valid = tagIDs.filter { id in tags.contains { $0.id == id } }
        for book in books {
            if valid.isEmpty { tagMembership.removeValue(forKey: book) } else { tagMembership[book] = valid }
        }
        persist()
    }

    /// 批量增减：给这些书都加上 add、都去掉 remove（多选列表里的半选项两边都不在，保持各书原样）
    func updateTags(adding add: Set<UUID>, removing remove: Set<UUID>, for books: [UUID]) {
        let validAdd = add.filter { id in tags.contains { $0.id == id } }
        for book in books {
            let next = (tagMembership[book] ?? []).union(validAdd).subtracting(remove)
            if next.isEmpty { tagMembership.removeValue(forKey: book) } else { tagMembership[book] = next }
        }
        persist()
    }

    func toggleTag(_ tag: UUID, for book: UUID) {
        var set = tagMembership[book] ?? []
        if set.contains(tag) { set.remove(tag) } else { set.insert(tag) }
        if set.isEmpty { tagMembership.removeValue(forKey: book) } else { tagMembership[book] = set }
        persist()
    }

    // MARK: 系列

    func seriesInfo(_ id: UUID) -> Series? { series.first { $0.id == id } }

    /// 这本书所在的系列（系列已删除时为 nil）
    func seriesID(of book: UUID) -> UUID? {
        guard let id = seriesMembership[book], series.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    /// 系列里全部成员的 id（含回收站里的卷）
    func memberIDs(of seriesID: UUID) -> [UUID] {
        seriesMembership.filter { $0.value == seriesID }.map(\.key)
    }

    /// 按卷序排好的这个系列的书（books 里有的）
    func volumes(of seriesID: UUID, in books: [Book]) -> [Book] {
        let members = books.filter { seriesMembership[$0.id] == seriesID }
        return members.sorted { a, b in
            let oa = seriesOrder[a.id] ?? Int.max, ob = seriesOrder[b.id] ?? Int.max
            if oa != ob { return oa < ob }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }

    /// 新建系列并把这些书按给出的顺序放进去（书原来在别的系列里的会移过来）。同名系列已有时并进那个系列
    @discardableResult
    func createSeries(named name: String, books ids: [UUID]) -> Series? {
        let clean = Self.clean(name)
        guard !clean.isEmpty, !ids.isEmpty else { return nil }
        let target: Series
        if let existing = series.first(where: { $0.name == clean }) {
            target = existing
        } else {
            target = Series(name: clean)
            series.append(target)
        }
        assign(ids, to: target.id)
        return series.first { $0.id == target.id }
    }

    /// 把书加到已有系列的最后
    func addToSeries(_ seriesID: UUID, books ids: [UUID]) {
        guard series.contains(where: { $0.id == seriesID }) else { return }
        assign(ids, to: seriesID)
    }

    private func assign(_ ids: [UUID], to seriesID: UUID) {
        let previous = Set(ids.compactMap { seriesMembership[$0] }).subtracting([seriesID])
        var next = (memberIDs(of: seriesID).compactMap { id in seriesOrder[id] }.max() ?? -1) + 1
        for id in ids where seriesMembership[id] != seriesID {
            seriesMembership[id] = seriesID
            seriesOrder[id] = next
            next += 1
        }
        // 书从别的系列移过来后，那个系列只剩一本（或没有）就解散
        for old in previous { dissolveIfTooSmall(old, save: false) }
        persist()
    }

    /// 移出系列；系列剩不到两本时自动解散
    func removeFromSeries(_ ids: [UUID]) {
        let affected = Set(ids.compactMap { seriesMembership[$0] })
        for id in ids {
            seriesMembership.removeValue(forKey: id)
            seriesOrder.removeValue(forKey: id)
        }
        for seriesID in affected { dissolveIfTooSmall(seriesID, save: false) }
        persist()
    }

    /// 解散系列：只拆开，书都还在书架上
    func dissolveSeries(_ id: UUID) {
        dissolve(id)
        persist()
    }

    private func dissolve(_ id: UUID) {
        series.removeAll { $0.id == id }
        for book in memberIDs(of: id) {
            seriesMembership.removeValue(forKey: book)
            seriesOrder.removeValue(forKey: book)
        }
        pinned.remove(id)
    }

    private func dissolveIfTooSmall(_ id: UUID, save: Bool) {
        if memberIDs(of: id).count < 2 { dissolve(id) }
        if save { persist() }
    }

    func renameSeries(_ id: UUID, to name: String) {
        let clean = Self.clean(name)
        guard !clean.isEmpty, let index = series.firstIndex(where: { $0.id == id }) else { return }
        series[index].name = clean
        persist()
    }

    func setSeriesCover(_ id: UUID, book: UUID?) {
        guard let index = series.firstIndex(where: { $0.id == id }) else { return }
        series[index].coverBookID = book
        persist()
    }

    /// 系列页拖动排序后：按新顺序重排卷序（只排给出的这些卷，回收站里的卷接在后面）
    func reorderVolumes(_ seriesID: UUID, ordered ids: [UUID]) {
        var index = 0
        for id in ids where seriesMembership[id] == seriesID {
            seriesOrder[id] = index
            index += 1
        }
        let rest = memberIDs(of: seriesID).filter { !ids.contains($0) }
            .sorted { (seriesOrder[$0] ?? Int.max) < (seriesOrder[$1] ?? Int.max) }
        for id in rest {
            seriesOrder[id] = index
            index += 1
        }
        persist()
    }

    // MARK: 私密

    func isPrivate(_ book: UUID) -> Bool { privateIDs.contains(book) }

    func setPrivate(_ on: Bool, for books: [UUID]) {
        var next = privateIDs
        for book in books {
            if on { next.insert(book) } else { next.remove(book) }
        }
        guard next != privateIDs else { return }
        privateIDs = next
        persist()
    }

    // MARK: 彻底删除

    /// 书被彻底删除（回收站清除）：去掉它的分组、置顶、标签、系列关系；系列剩不到两本时解散
    func forget(_ book: UUID) {
        forget([book])
    }

    func forget(_ books: [UUID]) {
        var affected = Set<UUID>()
        for book in books {
            membership.removeValue(forKey: book)
            pinned.remove(book)
            tagMembership.removeValue(forKey: book)
            if let seriesID = seriesMembership.removeValue(forKey: book) { affected.insert(seriesID) }
            seriesOrder.removeValue(forKey: book)
            privateIDs.remove(book)
        }
        for seriesID in affected { dissolveIfTooSmall(seriesID, save: false) }
        persist()
    }
}
