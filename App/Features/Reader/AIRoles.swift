import Foundation
import SwiftUI

// MARK: - AI 多角色朗读
//
// 合并 主流阅读软件 与 主流阅读软件：
// - 用大模型（OpenAI 兼容接口，可以存多个接口配置，点选一个使用）判断每句对白的说话人、性别、年龄段和语气；
// - 朗读时按角色换语音：本书里给角色单独指定的语音 → 按性别 / 年龄的语音 → 对白语音；
// - 同性别角色共用一个语音时自动区分音调（主流阅读软件），Azure / OpenAI 兼容语音按语气朗读（主流阅读软件）；
// - 人物别名可以合并到同一个角色、可以改性别（主流阅读软件 的人物卡）；可以预先分析接下来 5 / 20 章；
// - 分析结果按「书 + 章」保存在本机，同一章不会重复花费。

struct AIRoleAttribution: Codable, Hashable, Sendable {
    var speaker: String
    var gender: String   // male / female / unknown
    var age: String? = nil      // child / young / adult / elder
    var emotion: String? = nil  // 见 AIEmotion
}

struct AIEndpoint: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var baseURL: String
    var model: String

    var keyService: String { "com.joyfange.zhenjian.ai-key.\(id.uuidString)" }
}

@MainActor
final class AIRoleStore: ObservableObject {
    static let shared = AIRoleStore()

    private enum Keys {
        static let enabled = "tts.ai.enabled"
        static let baseURL = "tts.ai.baseURL"
        static let model = "tts.ai.model"
        static let endpoints = "tts.ai.endpoints"
        static let currentEndpoint = "tts.ai.currentEndpoint"
        static let male = "tts.ai.maleVoice"
        static let female = "tts.ai.femaleVoice"
        static let unknown = "tts.ai.unknownVoice"
        static let child = "tts.ai.childVoice"
        static let elder = "tts.ai.elderVoice"
        static let autoPitch = "tts.ai.autoPitch"
        static let emotion = "tts.ai.emotion"
        static let batchSize = "tts.ai.batchSize"
        static let concurrency = "tts.ai.concurrency"
        static let bindings = "tts.ai.bindings"
        static let aliases = "tts.ai.aliases"
        static let genders = "tts.ai.genders"
        static let legacyKeychain = "com.joyfange.zhenjian.ai-key"
    }

    nonisolated static let defaultBaseURL = "https://api.openai.com/v1"
    nonisolated static let defaultModel = "gpt-4o-mini"

    @Published var enabled: Bool { didSet { save(enabled, Keys.enabled); voicesChanged() } }
    @Published private(set) var endpoints: [AIEndpoint]
    @Published var currentEndpointID: UUID? {
        didSet {
            UserDefaults.standard.set(currentEndpointID?.uuidString, forKey: Keys.currentEndpoint)
            refreshKeyState()
        }
    }
    @Published var maleVoice: String { didSet { save(maleVoice, Keys.male); voicesChanged() } }
    @Published var femaleVoice: String { didSet { save(femaleVoice, Keys.female); voicesChanged() } }
    @Published var unknownVoice: String { didSet { save(unknownVoice, Keys.unknown); voicesChanged() } }
    @Published var childVoice: String { didSet { save(childVoice, Keys.child); voicesChanged() } }
    @Published var elderVoice: String { didSet { save(elderVoice, Keys.elder); voicesChanged() } }
    /// 同性别角色共用一个语音时，按角色名自动区分音调（主流阅读软件）
    @Published var autoPitch: Bool { didSet { save(autoPitch, Keys.autoPitch); voicesChanged() } }
    /// 按 AI 判断的语气朗读（Azure、OpenAI 兼容语音支持，主流阅读软件）
    @Published var emotionEnabled: Bool { didSet { save(emotionEnabled, Keys.emotion); voicesChanged() } }
    /// 每次请求发送的对白句数（主流阅读软件 的上下文窗口）
    @Published var batchSize: Int { didSet { save(batchSize, Keys.batchSize) } }
    /// 同时发送的请求数（主流阅读软件 的并发批数）
    @Published var concurrency: Int { didSet { save(concurrency, Keys.concurrency) } }
    /// 书 ID → 角色名 → 语音
    @Published private(set) var bindings: [String: [String: String]]
    /// 书 ID → 别名 → 角色名（人物卡）
    @Published private(set) var aliases: [String: [String: String]]
    /// 书 ID → 角色名 → 性别（手动修改）
    @Published private(set) var genderOverrides: [String: [String: String]]
    @Published private(set) var hasKey = false
    /// 最近一次分析的状态
    @Published private(set) var status: String?
    @Published private(set) var analyzing: Set<String> = []
    /// 预先分析进度
    @Published private(set) var prefetchProgress: (done: Int, total: Int)?

    private var memory: [String: [Int: AIRoleAttribution]] = [:]
    private var prefetchTask: Task<Void, Never>?

    private init() {
        let defaults = UserDefaults.standard
        enabled = defaults.bool(forKey: Keys.enabled)
        var list = defaults.data(forKey: Keys.endpoints).flatMap { SafeDecode.array(AIEndpoint.self, from: $0, name: "ai_endpoints") } ?? []
        var current = defaults.string(forKey: Keys.currentEndpoint).flatMap(UUID.init(uuidString:))
        if list.isEmpty, defaults.object(forKey: Keys.endpoints) == nil {
            // 旧版只有一个接口：迁移成第一个接口配置，密钥一起搬过去
            let legacyKey = Keychain.read(service: Keys.legacyKeychain) ?? ""
            let base = defaults.string(forKey: Keys.baseURL)
            if !legacyKey.isEmpty || base != nil {
                let endpoint = AIEndpoint(name: "默认接口", baseURL: base ?? Self.defaultBaseURL,
                                          model: defaults.string(forKey: Keys.model) ?? Self.defaultModel)
                if !legacyKey.isEmpty { Keychain.write(legacyKey, service: endpoint.keyService) }
                list = [endpoint]
                current = endpoint.id
            }
            if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: Keys.endpoints) }
            defaults.set(current?.uuidString, forKey: Keys.currentEndpoint)
        }
        endpoints = list
        currentEndpointID = current ?? list.first?.id
        maleVoice = defaults.string(forKey: Keys.male) ?? ""
        femaleVoice = defaults.string(forKey: Keys.female) ?? ""
        unknownVoice = defaults.string(forKey: Keys.unknown) ?? ""
        childVoice = defaults.string(forKey: Keys.child) ?? ""
        elderVoice = defaults.string(forKey: Keys.elder) ?? ""
        autoPitch = defaults.object(forKey: Keys.autoPitch) as? Bool ?? true
        emotionEnabled = defaults.object(forKey: Keys.emotion) as? Bool ?? true
        let storedBatch = defaults.integer(forKey: Keys.batchSize)
        batchSize = storedBatch > 0 ? min(max(storedBatch, 20), 200) : 80
        let storedConcurrency = defaults.integer(forKey: Keys.concurrency)
        concurrency = storedConcurrency > 0 ? min(storedConcurrency, 4) : 1
        bindings = Self.loadMap(Keys.bindings)
        aliases = Self.loadMap(Keys.aliases)
        genderOverrides = Self.loadMap(Keys.genders)
        refreshKeyState()
    }

    private static func loadMap(_ key: String) -> [String: [String: String]] {
        UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode([String: [String: String]].self, from: $0) } ?? [:]
    }

    private func saveMap(_ map: [String: [String: String]], _ key: String) {
        if let data = try? JSONEncoder().encode(map) { UserDefaults.standard.set(data, forKey: key) }
    }

    private func save(_ value: Any, _ key: String) { UserDefaults.standard.set(value, forKey: key) }

    private func voicesChanged() { ReadAloudController.shared.voiceSettingsChanged() }

    var allVoices: [String] {
        var voices = [maleVoice, femaleVoice, unknownVoice, childVoice, elderVoice]
        bindings.values.forEach { voices.append(contentsOf: $0.values) }
        return voices
    }

    // MARK: 接口配置

    var currentEndpoint: AIEndpoint? { endpoints.first { $0.id == currentEndpointID } ?? endpoints.first }

    func key(for endpoint: AIEndpoint) -> String { Keychain.read(service: endpoint.keyService) ?? "" }

    func hasKey(_ endpoint: AIEndpoint) -> Bool { !key(for: endpoint).isEmpty }

    private func refreshKeyState() {
        hasKey = currentEndpoint.map { hasKey($0) } ?? false
    }

    func upsertEndpoint(_ endpoint: AIEndpoint, key: String?) {
        if let index = endpoints.firstIndex(where: { $0.id == endpoint.id }) {
            endpoints[index] = endpoint
        } else {
            endpoints.append(endpoint)
        }
        if let key, !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Keychain.write(key.trimmingCharacters(in: .whitespacesAndNewlines), service: endpoint.keyService)
        }
        if currentEndpointID == nil || !endpoints.contains(where: { $0.id == currentEndpointID }) { currentEndpointID = endpoint.id }
        saveEndpoints()
    }

    func deleteEndpoint(_ id: UUID) {
        if let endpoint = endpoints.first(where: { $0.id == id }) { Keychain.write("", service: endpoint.keyService) }
        endpoints.removeAll { $0.id == id }
        if currentEndpointID == id { currentEndpointID = endpoints.first?.id }
        saveEndpoints()
    }

    private func saveEndpoints() {
        if let data = try? JSONEncoder().encode(endpoints) { UserDefaults.standard.set(data, forKey: Keys.endpoints) }
        refreshKeyState()
    }

    private var config: (String, String, String)? {
        guard let endpoint = currentEndpoint else { return nil }
        return (endpoint.baseURL, endpoint.model, key(for: endpoint))
    }

    // MARK: 角色语音

    func bindings(for book: UUID) -> [String: String] { bindings[book.uuidString] ?? [:] }
    func aliases(for book: UUID) -> [String: String] { aliases[book.uuidString] ?? [:] }

    func bind(_ speaker: String, voice: String, book: UUID) {
        var map = bindings[book.uuidString] ?? [:]
        map[speaker] = voice.isEmpty ? nil : voice
        bindings[book.uuidString] = map.isEmpty ? nil : map
        saveMap(bindings, Keys.bindings)
        voicesChanged()
    }

    /// 把一个称呼合并到另一个角色（共用语音）；target 为空表示取消合并
    func setAlias(_ alias: String, to target: String?, book: UUID) {
        var map = aliases[book.uuidString] ?? [:]
        if let target, target != alias {
            map[alias] = canonical(target, book: book)
            // 原来合并到 alias 的也改到新角色
            for (key, value) in map where value == alias { map[key] = map[alias] }
        } else {
            map[alias] = nil
        }
        aliases[book.uuidString] = map.isEmpty ? nil : map
        saveMap(aliases, Keys.aliases)
        objectWillChange.send()
        voicesChanged()
    }

    func setGender(_ gender: String?, for speaker: String, book: UUID) {
        var map = genderOverrides[book.uuidString] ?? [:]
        map[speaker] = gender
        genderOverrides[book.uuidString] = map.isEmpty ? nil : map
        saveMap(genderOverrides, Keys.genders)
        voicesChanged()
    }

    /// 别名换成角色名
    func canonical(_ speaker: String, book: UUID) -> String {
        var name = speaker
        var seen: Set<String> = []
        while let next = aliases[book.uuidString]?[name], !seen.contains(next) {
            seen.insert(name)
            name = next
        }
        return name
    }

    private func resolved(book: UUID, chapter: Int, location: Int) -> (name: String, gender: String, attribution: AIRoleAttribution)? {
        guard enabled, let attribution = attributions(book: book, chapter: chapter)?[location] else { return nil }
        let name = canonical(attribution.speaker, book: book)
        let gender = genderOverrides[book.uuidString]?[name] ?? attribution.gender
        return (name, gender, attribution)
    }

    /// 这一句对白用哪个语音；nil 表示照常用对白语音
    func voice(book: UUID, chapter: Int, location: Int) -> String? {
        guard let role = resolved(book: book, chapter: chapter, location: location) else { return nil }
        if let bound = bindings(for: book)[role.name] { return bound }
        return genderVoice(gender: role.gender, age: role.attribution.age)
    }

    private func genderVoice(gender: String, age: String?) -> String? {
        if age == "child", !childVoice.isEmpty { return childVoice }
        if age == "elder", !elderVoice.isEmpty { return elderVoice }
        switch gender {
        case "male": return maleVoice.isEmpty ? nil : maleVoice
        case "female": return femaleVoice.isEmpty ? nil : femaleVoice
        default: return unknownVoice.isEmpty ? nil : unknownVoice
        }
    }

    /// 音调系数：没单独指定语音、和别的同性别角色共用一个语音时，按角色名稳定地错开一点音调
    func pitchFactor(book: UUID, chapter: Int, location: Int) -> Double {
        guard autoPitch, let role = resolved(book: book, chapter: chapter, location: location),
              role.name != "未知", bindings(for: book)[role.name] == nil else { return 1 }
        let factors: [Double] = [1.0, 0.92, 1.08, 0.86, 1.14]
        var hash: UInt32 = 5381
        for scalar in role.name.unicodeScalars { hash = (hash &* 33) &+ scalar.value }
        return factors[Int(hash % UInt32(factors.count))]
    }

    /// 这一句的语气
    func emotion(book: UUID, chapter: Int, location: Int) -> String? {
        guard emotionEnabled, let role = resolved(book: book, chapter: chapter, location: location),
              let emotion = role.attribution.emotion, AIEmotion.title(emotion) != nil else { return nil }
        return emotion
    }

    struct Character: Identifiable {
        let name: String
        let gender: String
        let age: String?
        let count: Int
        let aliases: [String]
        var id: String { name }
    }

    /// 本书已分析出的角色（别名合并后按出现次数排序）
    func characters(book: UUID) -> [Character] {
        var counts: [String: (gender: String, age: String?, count: Int, aliases: Set<String>)] = [:]
        for chapter in cachedChapters(book: book) {
            for attribution in (attributions(book: book, chapter: chapter) ?? [:]).values where attribution.speaker != "未知" {
                let name = canonical(attribution.speaker, book: book)
                var entry = counts[name] ?? (attribution.gender, attribution.age, 0, [])
                if entry.gender == "unknown" { entry.gender = attribution.gender }
                if entry.age == nil { entry.age = attribution.age }
                entry.count += 1
                if attribution.speaker != name { entry.aliases.insert(attribution.speaker) }
                counts[name] = entry
            }
        }
        let overrides = genderOverrides[book.uuidString] ?? [:]
        return counts.map { name, value in
            Character(name: name, gender: overrides[name] ?? value.gender, age: value.age, count: value.count,
                      aliases: value.aliases.sorted())
        }
        .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
    }

    // MARK: 缓存

    private static var directory: URL {
        let url = URL.documentsDirectory.appending(path: "AIRoles", directoryHint: .isDirectory)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    private static func bookDirectory(_ book: UUID) -> URL {
        let url = directory.appending(path: book.uuidString, directoryHint: .isDirectory)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    private func cacheKey(_ book: UUID, _ chapter: Int) -> String { "\(book.uuidString)#\(chapter)" }

    private func attributions(book: UUID, chapter: Int) -> [Int: AIRoleAttribution]? {
        let key = cacheKey(book, chapter)
        if let cached = memory[key] { return cached }
        let url = Self.bookDirectory(book).appending(path: "\(chapter).json")
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([Int: AIRoleAttribution].self, from: data) else { return nil }
        memory[key] = decoded
        return decoded
    }

    private func store(_ value: [Int: AIRoleAttribution], book: UUID, chapter: Int) {
        memory[cacheKey(book, chapter)] = value
        if let data = try? JSONEncoder().encode(value) {
            try? data.write(to: Self.bookDirectory(book).appending(path: "\(chapter).json"), options: .atomic)
        }
        objectWillChange.send()
    }

    private func cachedChapters(book: UUID) -> [Int] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: Self.bookDirectory(book).path)) ?? []
        return files.compactMap { Int(($0 as NSString).deletingPathExtension) }.sorted()
    }

    func isAnalyzed(book: UUID, chapter: Int) -> Bool { attributions(book: book, chapter: chapter) != nil }

    /// 这一章的对白句数和角色数（没分析过为 nil）
    func summary(book: UUID, chapter: Int) -> (lines: Int, roles: Int)? {
        guard let value = attributions(book: book, chapter: chapter) else { return nil }
        let roles = Set(value.values.map { canonical($0.speaker, book: book) }).subtracting(["未知"])
        return (value.count, roles.count)
    }

    func analyzedChapterCount(book: UUID) -> Int { cachedChapters(book: book).count }

    /// 清除本书的分析结果、角色语音、别名和性别修改（主流阅读软件 的重设）
    func clearBook(_ book: UUID) {
        memory = memory.filter { !$0.key.hasPrefix(book.uuidString) }
        try? FileManager.default.removeItem(at: Self.bookDirectory(book))
        bindings[book.uuidString] = nil
        aliases[book.uuidString] = nil
        genderOverrides[book.uuidString] = nil
        saveMap(bindings, Keys.bindings)
        saveMap(aliases, Keys.aliases)
        saveMap(genderOverrides, Keys.genders)
        objectWillChange.send()
        voicesChanged()
    }

    // MARK: 分析

    /// 没分析过就在后台分析（已在分析或已有结果时什么都不做）
    func ensureAnalysis(book: UUID, chapter: Int, text: NSString) {
        guard enabled, hasKey, !isAnalyzed(book: book, chapter: chapter) else { return }
        analyze(book: book, chapter: chapter, text: text)
    }

    func analyze(book: UUID, chapter: Int, text: NSString) {
        Task { _ = await analyzeNow(book: book, chapter: chapter, text: text) }
    }

    /// 分析一章；返回是否成功
    @discardableResult
    func analyzeNow(book: UUID, chapter: Int, text: NSString) async -> Bool {
        let key = cacheKey(book, chapter)
        guard !analyzing.contains(key) else { return false }
        guard let config, !config.2.isEmpty else {
            status = "还没有填写接口密钥"
            return false
        }
        let lines = Self.dialogueLines(in: text)
        guard !lines.isEmpty else {
            store([:], book: book, chapter: chapter)
            return true
        }
        analyzing.insert(key)
        defer { analyzing.remove(key) }
        status = "正在分析第 \(chapter + 1) 章的对白…"
        var names = characters(book: book).prefix(30).map { character -> String in
            character.aliases.isEmpty ? character.name : "\(character.name)（又称\(character.aliases.prefix(3).joined(separator: "、"))）"
        }
        let size = batchSize
        let parallel = max(concurrency, 1)
        let batches = stride(from: 0, to: lines.count, by: size).map { Array(lines[$0..<min($0 + size, lines.count)]) }
        do {
            var result: [Int: AIRoleAttribution] = [:]
            var index = 0
            while index < batches.count {
                let group = Array(batches[index..<min(index + parallel, batches.count)])
                let known = names
                let answers = try await withThrowingTaskGroup(of: [Int: AIRoleAttribution].self) { tasks in
                    for batch in group {
                        tasks.addTask { try await Self.request(lines: batch, known: known, config: config) }
                    }
                    var merged: [[Int: AIRoleAttribution]] = []
                    for try await answer in tasks { merged.append(answer) }
                    return merged
                }
                for answer in answers {
                    for (location, attribution) in answer {
                        result[location] = attribution
                        if attribution.speaker != "未知", !names.contains(where: { $0.hasPrefix(attribution.speaker) }) {
                            names.append(attribution.speaker)
                        }
                    }
                }
                index += parallel
            }
            store(result, book: book, chapter: chapter)
            let roles = Set(result.values.map { canonical($0.speaker, book: book) }).subtracting(["未知"]).count
            status = "第 \(chapter + 1) 章分析完成：\(result.count) 句对白、\(roles) 个角色"
            return true
        } catch {
            status = "分析失败：\(error.localizedDescription)"
            return false
        }
    }

    /// 预先分析接下来几章（主流阅读软件）
    func prefetch(book: UUID, chapters: [Int], text: @escaping (Int) -> NSString) {
        prefetchTask?.cancel()
        let pending = chapters.filter { !isAnalyzed(book: book, chapter: $0) }
        guard !pending.isEmpty else {
            status = "这些章节都已分析过"
            return
        }
        prefetchProgress = (0, pending.count)
        prefetchTask = Task {
            var done = 0
            for chapter in pending {
                if Task.isCancelled { break }
                let ok = await analyzeNow(book: book, chapter: chapter, text: text(chapter))
                if !ok, !isAnalyzed(book: book, chapter: chapter) { break }
                done += 1
                prefetchProgress = (done, pending.count)
            }
            if !Task.isCancelled, done == pending.count { status = "已预先分析 \(done) 章" }
            prefetchProgress = nil
            prefetchTask = nil
        }
    }

    func stopPrefetch() {
        prefetchTask?.cancel()
        prefetchTask = nil
        prefetchProgress = nil
        status = "已停止预先分析"
    }

    struct DialogueLine: Sendable {
        let location: Int
        let context: String
        let text: String
    }

    /// 本章所有对白（位置与朗读时切出的对白片段一致）
    static func dialogueLines(in text: NSString) -> [DialogueLine] {
        var lines: [DialogueLine] = []
        for segment in ReadAloudController.segments(in: text) {
            let parts = ReadAloudController.dialogueParts(in: text, range: segment)
            for (index, part) in parts.enumerated() where part.1 {
                // 前文：同一段里这句对白之前的叙述（最多 60 字），没有就取后一句
                var context = ""
                if index > 0 {
                    let previous = text.substring(with: parts[index - 1].0)
                    context = String(previous.suffix(60))
                } else if index + 1 < parts.count {
                    context = String(text.substring(with: parts[index + 1].0).prefix(40))
                }
                let line = text.substring(with: part.0).replacingOccurrences(of: "\n", with: " ")
                lines.append(DialogueLine(location: part.0.location,
                                          context: context.replacingOccurrences(of: "\n", with: " "),
                                          text: String(line.prefix(120))))
            }
        }
        return lines
    }

    nonisolated private static func endpoint(_ base: String) -> URL? {
        var text = base.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { text = defaultBaseURL }
        while text.hasSuffix("/") { text.removeLast() }
        if !text.hasSuffix("/chat/completions") { text += "/chat/completions" }
        return URL(string: text)
    }

    nonisolated private static func request(lines: [DialogueLine], known: [String],
                                            config: (String, String, String)) async throws -> [Int: AIRoleAttribution] {
        let numbered = lines.enumerated().map { "\($0.offset)|\($0.element.context)|\($0.element.text)" }.joined(separator: "\n")
        let emotions = AIEmotion.all.map(\.key).joined(separator: "、")
        let prompt = """
        已知角色：\(known.isEmpty ? "无" : known.joined(separator: "、"))
        下面是小说里的对白，每行格式「编号|对白前后的叙述|对白」。请根据上下文判断每句对白的说话人、性别、年龄段和语气。
        只输出 JSON：{"lines":[{"i":编号,"speaker":"角色名","gender":"male/female/unknown","age":"child/young/adult/elder","emotion":"语气"}]}
        语气从这些里选：neutral、\(emotions)。
        同一角色请始终用同一个名字（优先用已知角色名，别称归到本名）；无法判断时 speaker 写「未知」。

        \(numbered)
        """
        let content = try await chat(system: "你是小说对白归属分析助手，只输出 JSON。", user: prompt, config: config)
        guard let start = content.firstIndex(of: "{"), let end = content.lastIndex(of: "}"),
              let data = String(content[start...end]).data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = object["lines"] as? [[String: Any]] else {
            throw OnlineTTSError.message("模型返回的内容无法识别")
        }
        var result: [Int: AIRoleAttribution] = [:]
        for item in items {
            let index = (item["i"] as? Int) ?? Int("\(item["i"] ?? "")") ?? -1
            guard lines.indices.contains(index) else { continue }
            let speaker = ((item["speaker"] as? String) ?? "未知").trimmingCharacters(in: .whitespaces)
            var gender = ((item["gender"] as? String) ?? "unknown").lowercased()
            if !["male", "female"].contains(gender) { gender = "unknown" }
            var age = (item["age"] as? String)?.lowercased()
            if let value = age, !["child", "young", "adult", "elder"].contains(value) { age = nil }
            var emotion = (item["emotion"] as? String)?.lowercased()
            if let value = emotion, AIEmotion.title(value) == nil { emotion = nil }
            result[lines[index].location] = AIRoleAttribution(speaker: speaker.isEmpty ? "未知" : speaker,
                                                              gender: gender, age: age, emotion: emotion)
        }
        return result
    }

    nonisolated private static func chat(system: String, user: String, config: (String, String, String),
                                         jsonMode: Bool = true) async throws -> String {
        guard let url = endpoint(config.0) else { throw OnlineTTSError.message("接口地址无效") }
        guard !config.2.isEmpty else { throw OnlineTTSError.message("还没有填写 API 密钥") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(config.2)", forHTTPHeaderField: "Authorization")
        var body: [String: Any] = [
            "model": config.1.isEmpty ? defaultModel : config.1,
            "temperature": 0.2,
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]]
        ]
        if jsonMode { body["response_format"] = ["type": "json_object"] }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 400, jsonMode {
            // 有的服务不支持 JSON 模式，去掉再试一次
            return try await chat(system: system, user: user, config: config, jsonMode: false)
        }
        guard (200..<300).contains(status) else {
            let detail = String(decoding: data.prefix(160), as: UTF8.self)
            throw OnlineTTSError.message("接口返回 \(status)：\(detail)")
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw OnlineTTSError.message("接口返回格式不对")
        }
        return content
    }

    /// 测试连接：发一句很短的请求
    func testConnection(_ endpoint: AIEndpoint, key: String) async -> String {
        do {
            let reply = try await Self.chat(system: "只回复 JSON。", user: #"回复 {"ok":true}"#,
                                            config: (endpoint.baseURL, endpoint.model, key))
            return reply.contains("ok") ? "连接成功" : "连接成功，但返回内容异常：\(reply.prefix(60))"
        } catch {
            return "连接失败：\(error.localizedDescription)"
        }
    }
}
