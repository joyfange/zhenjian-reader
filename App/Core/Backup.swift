import Foundation
import SwiftData
import Security

// MARK: - ZIP 写入（仅存储，不压缩）

/// 备份用的 ZIP：文件逐个写入（不压缩，书籍和图片本身压缩率低），App 自带的 ZipArchive 可读
final class ZipWriter {
    private let handle: FileHandle
    private var offset: UInt32 = 0
    private var central = Data()
    private var count: UInt16 = 0

    init(url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
    }

    func add(name: String, data: Data) throws {
        let nameData = Data(name.utf8)
        let crc = CRC32.checksum(data)
        let size = UInt32(clamping: data.count)
        var local = Data()
        local.append(le32: 0x04034b50)
        local.append(le16: 20)          // 需要的版本
        local.append(le16: 0x0800)      // 文件名 UTF-8
        local.append(le16: 0)           // 存储
        local.append(le16: 0)
        local.append(le16: 0x21)        // 1980-01-01
        local.append(le32: crc)
        local.append(le32: size)
        local.append(le32: size)
        local.append(le16: UInt16(nameData.count))
        local.append(le16: 0)
        local.append(nameData)
        try handle.write(contentsOf: local)
        try handle.write(contentsOf: data)

        var entry = Data()
        entry.append(le32: 0x02014b50)
        entry.append(le16: 20)
        entry.append(le16: 20)
        entry.append(le16: 0x0800)
        entry.append(le16: 0)
        entry.append(le16: 0)
        entry.append(le16: 0x21)
        entry.append(le32: crc)
        entry.append(le32: size)
        entry.append(le32: size)
        entry.append(le16: UInt16(nameData.count))
        entry.append(le16: 0)
        entry.append(le16: 0)
        entry.append(le16: 0)
        entry.append(le16: 0)
        entry.append(le32: 0)
        entry.append(le32: offset)
        entry.append(nameData)
        central.append(entry)

        offset &+= UInt32(local.count) &+ size
        count &+= 1
    }

    func finish() throws {
        var end = Data()
        end.append(le32: 0x06054b50)
        end.append(le16: 0)
        end.append(le16: 0)
        end.append(le16: count)
        end.append(le16: count)
        end.append(le32: UInt32(central.count))
        end.append(le32: offset)
        end.append(le16: 0)
        try handle.write(contentsOf: central)
        try handle.write(contentsOf: end)
        try handle.close()
    }
}

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 { value = value & 1 == 1 ? 0xEDB88320 ^ (value >> 1) : value >> 1 }
        return value
    }

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        data.withUnsafeBytes { buffer in
            for byte in buffer { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        }
        return crc ^ 0xFFFFFFFF
    }
}

private extension Data {
    mutating func append(le16 value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8(value >> 8))
    }

    mutating func append(le32 value: UInt32) {
        for shift in stride(from: 0, to: 32, by: 8) { append(UInt8((value >> UInt32(shift)) & 0xFF)) }
    }
}

// MARK: - 备份内容

struct BackupManifest: Codable {
    struct BookRecord: Codable {
        var id: UUID
        var title: String
        var author: String
        var format: String
        var addedAt: Date
        var lastReadAt: Date?
        var chapterIndex: Int
        var chapterOffset: Int
        var progress: Double
        var chapterCount: Int
        var currentChapterTitle: String
        var fileSize: Int
        var coverPath: String?
        /// v0.62.0 起：手动阅读状态、正文字数（旧备份没有这两项，读出来是 nil）
        var statusRaw: String? = nil
        var wordCount: Int? = nil
        /// v0.63.0 起：评分、短评（旧备份没有，读出来是 nil）
        var rating: Int? = nil
        var review: String? = nil
    }

    struct AnnotationRecord: Codable {
        var id: UUID
        var bookID: UUID
        var kind: String
        var chapterIndex: Int
        var offset: Int
        var length: Int
        var text: String
        var note: String
        var colorIndex: Int
        var chapterTitle: String
        var createdAt: Date
        /// v0.60.5 起：划线样式、修改时间（旧备份没有这两项，读出来是 nil）
        var styleRaw: String? = nil
        var updatedAt: Date? = nil
        /// v0.64.0 起：收藏（置顶）时间（旧备份没有，读出来是 nil）
        var favoritedAt: Date? = nil
    }

    var version = 1
    var app = "枕间阅读"
    var createdAt = Date()
    var books: [BookRecord] = []
    var annotations: [AnnotationRecord] = []
}

extension BackupManifest.BookRecord {
    @MainActor
    init(_ book: Book) {
        self.init(id: book.id, title: book.title, author: book.author, format: book.format, addedAt: book.addedAt,
                  lastReadAt: book.lastReadAt, chapterIndex: book.chapterIndex, chapterOffset: book.chapterOffset,
                  progress: book.progress, chapterCount: book.chapterCount, currentChapterTitle: book.currentChapterTitle,
                  fileSize: book.fileSize, coverPath: book.coverPath, statusRaw: book.statusRaw, wordCount: book.wordCount,
                  rating: book.rating, review: book.review)
    }

    @MainActor
    func makeBook() -> Book {
        Book(id: id, title: title, author: author, format: format, chapterCount: chapterCount, fileSize: fileSize)
    }

    /// 把记录写回书（备份恢复、回收站恢复共用）
    @MainActor
    func apply(to book: Book) {
        book.title = title
        book.author = author
        book.format = format
        book.addedAt = addedAt
        book.lastReadAt = lastReadAt
        book.chapterIndex = chapterIndex
        book.chapterOffset = chapterOffset
        book.progress = progress
        book.chapterCount = chapterCount
        book.currentChapterTitle = currentChapterTitle
        book.fileSize = fileSize
        book.coverPath = coverPath
        book.statusRaw = statusRaw
        // 旧备份没有字数：保留本机已有的（没有就是 0，之后后台补算）
        if let wordCount { book.wordCount = wordCount }
        // 旧备份没有评分、短评：保留本机已有的
        if let rating { book.rating = min(max(rating, 0), 5) }
        if let review { book.review = review }
    }
}

extension BackupManifest.AnnotationRecord {
    @MainActor
    init(_ note: Annotation) {
        self.init(id: note.id, bookID: note.bookID, kind: note.kind, chapterIndex: note.chapterIndex, offset: note.offset,
                  length: note.length, text: note.text, note: note.note, colorIndex: note.colorIndex,
                  chapterTitle: note.chapterTitle, createdAt: note.createdAt, styleRaw: note.styleRaw, updatedAt: note.updatedAt,
                  favoritedAt: note.favoritedAt)
    }

    @MainActor
    func makeAnnotation() -> Annotation {
        let note = Annotation(bookID: bookID, kind: kind, chapterIndex: chapterIndex, offset: offset, length: length,
                              text: text, chapterTitle: chapterTitle)
        note.id = id
        return note
    }

    @MainActor
    func apply(to note: Annotation) {
        note.bookID = bookID
        note.kind = kind
        note.chapterIndex = chapterIndex
        note.offset = offset
        note.length = length
        note.text = text
        note.note = self.note
        note.colorIndex = colorIndex
        note.chapterTitle = chapterTitle
        note.createdAt = createdAt
        note.styleRaw = styleRaw
        note.updatedAt = updatedAt
        note.favoritedAt = favoritedAt
    }
}

enum BackupError: LocalizedError {
    case notBackup
    case webdav(String)

    var errorDescription: String? {
        switch self {
        case .notBackup: return "这不是枕简的备份文件"
        case .webdav(let message): return message
        }
    }
}

/// 备份与恢复：书籍文件、字体、主题图片、替换规则、阅读统计（Documents 下全部）+ 书架与笔记 + 设置
@MainActor
enum BackupManager {
    private static let defaultsPrefixes = ["reader.", "tts.", "replace.", "shelf.", "app.", "toc.", "search.",
                                           "cover.original."]

    /// 决定「凭据发往哪里」的设置（v0.61.1）：既不写进备份，也不从备份里恢复。
    /// 密码、密钥本身在钥匙串里，从来不进备份；但以前 WebDAV 地址 / 账号 / 自动备份开关、在线语音和 AI 接口的地址
    /// 会随备份导出、导入。一份被改过的备份恢复后，就能把这些地址换成别人的服务器：下次自动备份时整个书库连同钥匙串里的
    /// WebDAV 密码（Basic 认证头）发过去，朗读时把在线语音的密钥发过去。现在恢复备份不会改动这些设置，本机原来的保留
    static func isCredentialRouting(_ key: String) -> Bool {
        if key.hasPrefix("webdav.") { return true }
        let exact: Set<String> = ["tts.openai.baseURL", "tts.azure.region", "tts.httpSources",
                                  "tts.ai.baseURL", "tts.ai.endpoints", "tts.ai.currentEndpoint"]
        return exact.contains(key)
    }

    /// 私密书架开关（v0.63.1，A2）：不写进备份，也不从备份恢复——恢复一份旧备份不能把私密书架关掉，关掉仍然要在设置里验证
    static func isPrivacySetting(_ key: String) -> Bool {
        key == PrivateShelf.enabledKey
    }

    private static func shouldBackUp(_ key: String) -> Bool {
        defaultsPrefixes.contains { key.hasPrefix($0) } && !isCredentialRouting(key) && !isPrivacySetting(key)
    }

    /// 上一次恢复备份时要提醒的一句（私密名单校验没通过时）
    private(set) static var lastRestoreNote: String?

    /// 备份里会不会有私密书（私密书架开着、书库里有设为私密的书）：导出前要验证
    static func needsPrivateAuth(context: ModelContext) -> Bool {
        guard PrivateShelf.shared.enabled else { return false }
        let ids = ShelfStore.shared.privateIDs
        guard !ids.isEmpty else { return false }
        let books = (try? context.fetch(FetchDescriptor<Book>())) ?? []
        return books.contains { ids.contains($0.id) }
    }

    static func makeFileName(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "zhenjian-backup-\(formatter.string(from: date)).zip"
    }

    /// 生成备份文件（临时目录），返回文件地址
    static func createBackup(context: ModelContext) async throws -> URL {
        ReadingStatsStore.shared.save()
        var manifest = BackupManifest()
        let books = (try? context.fetch(FetchDescriptor<Book>())) ?? []
        manifest.books = books.map { BackupManifest.BookRecord($0) }
        let annotations = (try? context.fetch(FetchDescriptor<Annotation>())) ?? []
        manifest.annotations = annotations.map { BackupManifest.AnnotationRecord($0) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let manifestData = try encoder.encode(manifest)
        let defaults = UserDefaults.standard.dictionaryRepresentation()
            .filter { key, _ in shouldBackUp(key) }
        let defaultsData = try PropertyListSerialization.data(fromPropertyList: defaults, format: .binary, options: 0)
        let output = FileManager.default.temporaryDirectory.appending(path: makeFileName())

        try await Task.detached(priority: .userInitiated) {
            let writer = try ZipWriter(url: output)
            try writer.add(name: "manifest.json", data: manifestData)
            try writer.add(name: "defaults.plist", data: defaultsData)
            let documents = URL.documentsDirectory.standardizedFileURL
            let manager = FileManager.default
            if let enumerator = manager.enumerator(at: documents, includingPropertiesForKeys: [.isRegularFileKey]) {
                for case let url as URL in enumerator {
                    guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                    let path = url.standardizedFileURL.path
                    guard path.hasPrefix(documents.path + "/") else { continue }
                    let relative = String(path.dropFirst(documents.path.count + 1))
                    // 系统收件箱（其他 App 打开的文件）不备份
                    if relative.hasPrefix("Inbox/") { continue }
                    let data = try Data(contentsOf: url, options: .mappedIfSafe)
                    try writer.add(name: "Documents/" + relative, data: data)
                }
            }
            try writer.finish()
        }.value
        return output
    }

    /// 从备份恢复：同 id 的书和笔记覆盖，其余保留；返回恢复的书本数
    static func restore(from url: URL, context: ModelContext) async throws -> Int {
        lastRestoreNote = nil
        let manifest: BackupManifest
        let defaultsData: Data?
        do {
            let result = try await Task.detached(priority: .userInitiated) { () throws -> (BackupManifest, Data?) in
                let archive = try ZipArchive(url: url)
                guard let entry = archive.entry(named: "manifest.json") else { throw BackupError.notBackup }
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                let manifest = try decoder.decode(BackupManifest.self, from: archive.extract(entry))
                let documents = URL.documentsDirectory
                // 压缩过的条目累计解压大小设上限（v0.61.1，防压缩炸弹）；按原样存储的条目大小不会超过备份文件本身
                var inflated = 0
                for item in archive.entries where !item.isDirectory && item.name.hasPrefix("Documents/") {
                    let name = String(item.name.dropFirst("Documents/".count))
                    guard let safe = ZipArchive.safeRelativePath(name) else { continue }
                    if item.method != 0 {
                        inflated += max(item.uncompressedSize, 0)
                        guard inflated <= ZipArchive.maxTotalSize else { throw ZipError.tooLarge(item.name) }
                    }
                    let target = documents.appending(path: safe)
                    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try archive.extract(item).write(to: target, options: .atomic)
                }
                let defaults = try archive.entry(named: "defaults.plist").map { try archive.extract($0) }
                return (manifest, defaults)
            }.value
            manifest = result.0
            defaultsData = result.1
        } catch let error as BackupError {
            throw error
        } catch let error as ZipError {
            if case .tooLarge = error { throw error }
            throw BackupError.notBackup
        } catch {
            throw BackupError.notBackup
        }

        let existingBooks = (try? context.fetch(FetchDescriptor<Book>())) ?? []
        var bookMap = Dictionary(existingBooks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for record in manifest.books {
            let book: Book
            if let found = bookMap[record.id] {
                book = found
            } else {
                book = Book(id: record.id, title: record.title, author: record.author, format: record.format,
                            chapterCount: record.chapterCount, fileSize: record.fileSize)
                context.insert(book)
                bookMap[record.id] = book
            }
            record.apply(to: book)
            ShelfInfoCache.forget(record.id)
        }
        let existingNotes = (try? context.fetch(FetchDescriptor<Annotation>())) ?? []
        var noteMap = Dictionary(existingNotes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for record in manifest.annotations {
            let note: Annotation
            if let found = noteMap[record.id] {
                note = found
            } else {
                note = record.makeAnnotation()
                context.insert(note)
                noteMap[record.id] = note
            }
            record.apply(to: note)
        }
        try? context.save()

        if let defaultsData,
           let values = try? PropertyListSerialization.propertyList(from: defaultsData, format: nil) as? [String: Any] {
            for (key, value) in values where shouldBackUp(key) {
                UserDefaults.standard.set(value, forKey: key)
            }
        }
        ReplaceRuleStore.shared.reload()
        HighlightColors.invalidate()
        ShelfStore.shared.reload()
        if ShelfStore.shared.privateCheckFailed {
            lastRestoreNote = "备份里的私密书名单无法校验（旧版本或别的设备的备份，或文件被改过），没有用它取消任何私密书；本机原来的私密书仍然隐藏。"
        }
        PrivateShelf.shared.reloadSettings()
        ReadingStatsStore.shared.reload()
        // 回收站（v0.62.0）：备份里的 Documents/Trash 已经解出来了，重新读一遍；
        // 备份里这本书还在书架上、本机却已经进了回收站的，以书架上的为准，回收站里那条去掉（文件不删，书在用）
        BookTrash.shared.reload()
        let liveIDs = Set(((try? context.fetch(FetchDescriptor<Book>())) ?? []).map(\.id))
        BookTrash.shared.dropEntries(alreadyOnShelf: liveIDs)
        FontStore.registerAll()
        ReaderImageCache.removeAll()
        return manifest.books.count
    }
}

// MARK: - WebDAV

/// WebDAV 设置（地址、账号存 UserDefaults，密码存钥匙串）
struct WebDAVConfig {
    static let urlKey = "webdav.url"
    static let userKey = "webdav.user"
    static let autoKey = "webdav.auto"
    static let lastKey = "webdav.lastBackup"
    private static let keychainService = "com.joyfange.zhenjianreader.webdav"

    var url: String
    var user: String
    var password: String

    static func load() -> WebDAVConfig {
        let defaults = UserDefaults.standard
        return WebDAVConfig(url: defaults.string(forKey: urlKey) ?? "", user: defaults.string(forKey: userKey) ?? "",
                            password: Keychain.read(service: keychainService) ?? "")
    }

    func save() {
        UserDefaults.standard.set(url.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.urlKey)
        UserDefaults.standard.set(user.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.userKey)
        Keychain.write(password, service: Self.keychainService)
    }

    var isComplete: Bool { !url.isEmpty && !user.isEmpty && !password.isEmpty }
}

enum Keychain {
    static func read(service: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String, service: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return }
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// 极简 WebDAV 客户端：备份放在「地址/zhenjian/」目录，最多保留 10 份
struct WebDAVClient {
    let config: WebDAVConfig
    static let folder = "zhenjian/"
    static let keep = 10

    private var base: URL? {
        var text = config.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.hasSuffix("/") { text += "/" }
        return URL(string: text)
    }

    private var folderURL: URL? { base?.appending(path: Self.folder) }

    private func request(_ url: URL, method: String) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = method
        let token = Data("\(config.user):\(config.password)".utf8).base64EncodedString()
        request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func check(_ response: URLResponse, allowed: Set<Int> = []) throws {
        guard let http = response as? HTTPURLResponse else { throw BackupError.webdav("服务器没有响应") }
        if (200..<300).contains(http.statusCode) || allowed.contains(http.statusCode) { return }
        switch http.statusCode {
        case 401, 403: throw BackupError.webdav("账号或密码不对（\(http.statusCode)）")
        case 404: throw BackupError.webdav("地址不存在（404），请检查 WebDAV 地址")
        default: throw BackupError.webdav("服务器返回错误 \(http.statusCode)")
        }
    }

    /// 测试连接并确保备份目录存在
    func prepare() async throws {
        guard let base, let folderURL else { throw BackupError.webdav("WebDAV 地址写法有误") }
        var probe = request(base, method: "PROPFIND")
        probe.setValue("0", forHTTPHeaderField: "Depth")
        let (_, response) = try await URLSession.shared.data(for: probe)
        try check(response, allowed: [207])
        let (_, made) = try await URLSession.shared.data(for: request(folderURL, method: "MKCOL"))
        // 405：目录已存在
        try check(made, allowed: [405, 301])
    }

    func upload(_ file: URL) async throws {
        guard let folderURL else { throw BackupError.webdav("WebDAV 地址写法有误") }
        try await prepare()
        var put = request(folderURL.appending(path: file.lastPathComponent), method: "PUT")
        put.setValue("application/zip", forHTTPHeaderField: "Content-Type")
        put.timeoutInterval = 600
        let (_, response) = try await URLSession.shared.upload(for: put, fromFile: file)
        try check(response)
        // 只留最近 10 份
        let names = try await list()
        for name in names.dropFirst(Self.keep) {
            _ = try? await URLSession.shared.data(for: request(folderURL.appending(path: name), method: "DELETE"))
        }
    }

    /// 备份文件名，从新到旧
    func list() async throws -> [String] {
        guard let folderURL else { throw BackupError.webdav("WebDAV 地址写法有误") }
        var find = request(folderURL, method: "PROPFIND")
        find.setValue("1", forHTTPHeaderField: "Depth")
        let (data, response) = try await URLSession.shared.data(for: find)
        try check(response, allowed: [207])
        let xml = String(decoding: data, as: UTF8.self)
        let regex = try NSRegularExpression(pattern: "<(?:[A-Za-z0-9]+:)?href>([^<]+)</(?:[A-Za-z0-9]+:)?href>", options: [.caseInsensitive])
        let names = regex.matches(in: xml, range: NSRange(location: 0, length: (xml as NSString).length)).compactMap { match -> String? in
            let href = (xml as NSString).substring(with: match.range(at: 1))
            let decoded = href.removingPercentEncoding ?? href
            let name = (decoded as NSString).lastPathComponent
            return name.hasPrefix("zhenjian-backup-") && name.hasSuffix(".zip") ? name : nil
        }
        return Array(Set(names)).sorted(by: >)
    }

    func download(_ name: String) async throws -> URL {
        guard let folderURL else { throw BackupError.webdav("WebDAV 地址写法有误") }
        var get = request(folderURL.appending(path: name), method: "GET")
        get.timeoutInterval = 600
        let (temp, response) = try await URLSession.shared.download(for: get)
        try check(response)
        let target = FileManager.default.temporaryDirectory.appending(path: name)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: temp, to: target)
        return target
    }
}

extension BackupManager {
    /// 打开 App 时：开了自动备份且距上次超过一天，就悄悄备份到 WebDAV
    static func autoBackupIfNeeded(context: ModelContext) {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: WebDAVConfig.autoKey) else { return }
        let config = WebDAVConfig.load()
        guard config.isComplete else { return }
        let last = defaults.double(forKey: WebDAVConfig.lastKey)
        guard Date().timeIntervalSince1970 - last > 24 * 3600 else { return }
        defaults.set(Date().timeIntervalSince1970, forKey: WebDAVConfig.lastKey)
        Task { @MainActor in
            do {
                let file = try await createBackup(context: context)
                try await WebDAVClient(config: config).upload(file)
                try? FileManager.default.removeItem(at: file)
            } catch {
                // 失败下次打开再试
                defaults.set(last, forKey: WebDAVConfig.lastKey)
            }
        }
    }
}
