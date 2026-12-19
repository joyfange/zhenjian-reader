import Foundation
import SwiftUI

// MARK: - AI 多角色朗读
//
// 参照 legado：用大模型（OpenAI 兼容接口，自己填地址、模型和密钥）判断每句对白是谁说的、说话人性别，
// 朗读时按角色换语音：先看本书里给这个角色单独指定的语音，再按性别用男声 / 女声，都没有就用对白语音。
// 分析结果按「书 + 章」缓存在本机，同一章不会重复花费；读到某章时顺带预先分析下一章。

struct AIRoleAttribution: Codable, Hashable {
    var speaker: String
    var gender: String   // male / female / unknown
}

@MainActor
final class AIRoleStore: ObservableObject {
    static let shared = AIRoleStore()

    private enum Keys {
        static let enabled = "tts.ai.enabled"
        static let baseURL = "tts.ai.baseURL"
        static let model = "tts.ai.model"
        static let male = "tts.ai.maleVoice"
        static let female = "tts.ai.femaleVoice"
        static let unknown = "tts.ai.unknownVoice"
        static let bindings = "tts.ai.bindings"
        static let keychain = "com.joyfange.zhenjian.ai-key"
    }

    static let defaultBaseURL = "https://api.openai.com/v1"
    static let defaultModel = "gpt-4o-mini"

    @Published var enabled: Bool { didSet { save(enabled, Keys.enabled); ReadAloudController.shared.voiceSettingsChanged() } }
    @Published var baseURL: String { didSet { save(baseURL, Keys.baseURL) } }
    @Published var model: String { didSet { save(model, Keys.model) } }
    @Published var maleVoice: String { didSet { save(maleVoice, Keys.male); ReadAloudController.shared.voiceSettingsChanged() } }
    @Published var femaleVoice: String { didSet { save(femaleVoice, Keys.female); ReadAloudController.shared.voiceSettingsChanged() } }
    @Published var unknownVoice: String { didSet { save(unknownVoice, Keys.unknown); ReadAloudController.shared.voiceSettingsChanged() } }
    /// 书 ID → 角色名 → 语音
    @Published private(set) var bindings: [String: [String: String]]
    @Published private(set) var hasKey: Bool
    /// 最近一次分析的状态（显示在设置页）
    @Published private(set) var status: String?
    @Published private(set) var analyzing: Set<String> = []

    private var memory: [String: [Int: AIRoleAttribution]] = [:]

    private init() {
        let defaults = UserDefaults.standard
        enabled = defaults.bool(forKey: Keys.enabled)
        baseURL = defaults.string(forKey: Keys.baseURL) ?? Self.defaultBaseURL
        model = defaults.string(forKey: Keys.model) ?? Self.defaultModel
        maleVoice = defaults.string(forKey: Keys.male) ?? ""
        femaleVoice = defaults.string(forKey: Keys.female) ?? ""
        unknownVoice = defaults.string(forKey: Keys.unknown) ?? ""
        bindings = defaults.data(forKey: Keys.bindings)
            .flatMap { try? JSONDecoder().decode([String: [String: String]].self, from: $0) } ?? [:]
        hasKey = !(Keychain.read(service: Keys.keychain) ?? "").isEmpty
    }

    private func save(_ value: Any, _ key: String) { UserDefaults.standard.set(value, forKey: key) }

    var allVoices: [String] {
        var voices = [maleVoice, femaleVoice, unknownVoice]
        bindings.values.forEach { voices.append(contentsOf: $0.values) }
        return voices
    }

    // MARK: 密钥

    func setKey(_ key: String) {
        Keychain.write(key.trimmingCharacters(in: .whitespacesAndNewlines), service: Keys.keychain)
        hasKey = !(Keychain.read(service: Keys.keychain) ?? "").isEmpty
    }

    private var apiKey: String { Keychain.read(service: Keys.keychain) ?? "" }

    // MARK: 角色语音

    func bindings(for book: UUID) -> [String: String] { bindings[book.uuidString] ?? [:] }

    func bind(_ speaker: String, voice: String, book: UUID) {
        var map = bindings[book.uuidString] ?? [:]
        map[speaker] = voice.isEmpty ? nil : voice
        bindings[book.uuidString] = map.isEmpty ? nil : map
        if let data = try? JSONEncoder().encode(bindings) { UserDefaults.standard.set(data, forKey: Keys.bindings) }
        ReadAloudController.shared.voiceSettingsChanged()
    }

    /// 这一句对白用哪个语音；nil 表示照常用对白语音
    func voice(book: UUID, chapter: Int, location: Int) -> String? {
        guard enabled, let attribution = attributions(book: book, chapter: chapter)?[location] else { return nil }
        if let bound = bindings(for: book)[attribution.speaker] { return bound }
        switch attribution.gender {
        case "male": return maleVoice.isEmpty ? nil : maleVoice
        case "female": return femaleVoice.isEmpty ? nil : femaleVoice
        default: return unknownVoice.isEmpty ? nil : unknownVoice
        }
    }

    /// 本书已分析出的角色（按出现次数排序）
    func characters(book: UUID) -> [(name: String, gender: String, count: Int)] {
        var counts: [String: (String, Int)] = [:]
        for chapter in cachedChapters(book: book) {
            for attribution in (attributions(book: book, chapter: chapter) ?? [:]).values where attribution.speaker != "未知" {
                let old = counts[attribution.speaker] ?? (attribution.gender, 0)
                counts[attribution.speaker] = (old.0 == "unknown" ? attribution.gender : old.0, old.1 + 1)
            }
        }
        return counts.map { (name: $0.key, gender: $0.value.0, count: $0.value.1) }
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
    }

    private func cachedChapters(book: UUID) -> [Int] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: Self.bookDirectory(book).path)) ?? []
        return files.compactMap { Int(($0 as NSString).deletingPathExtension) }.sorted()
    }

    func isAnalyzed(book: UUID, chapter: Int) -> Bool { attributions(book: book, chapter: chapter) != nil }

    func clearBook(_ book: UUID) {
        memory = memory.filter { !$0.key.hasPrefix(book.uuidString) }
        try? FileManager.default.removeItem(at: Self.bookDirectory(book))
        objectWillChange.send()
        ReadAloudController.shared.voiceSettingsChanged()
    }

    // MARK: 分析

    /// 没分析过就在后台分析（已在分析或已有结果时什么都不做）
    func ensureAnalysis(book: UUID, chapter: Int, text: NSString) {
        guard enabled, hasKey, !isAnalyzed(book: book, chapter: chapter) else { return }
        analyze(book: book, chapter: chapter, text: text)
    }

    func analyze(book: UUID, chapter: Int, text: NSString) {
        let key = cacheKey(book, chapter)
        guard !analyzing.contains(key) else { return }
        let lines = Self.dialogueLines(in: text)
        guard !lines.isEmpty else {
            store([:], book: book, chapter: chapter)
            return
        }
        analyzing.insert(key)
        status = "正在分析第 \(chapter + 1) 章的对白…"
        let known = characters(book: book).prefix(30).map(\.name)
        let config = (baseURL, model, apiKey)
        Task {
            do {
                var result: [Int: AIRoleAttribution] = [:]
                var names = Array(known)
                for chunk in stride(from: 0, to: lines.count, by: 80).map({ Array(lines[$0..<min($0 + 80, lines.count)]) }) {
                    let answer = try await Self.request(lines: chunk, known: names, config: config)
                    for (location, attribution) in answer {
                        result[location] = attribution
                        if attribution.speaker != "未知", !names.contains(attribution.speaker) { names.append(attribution.speaker) }
                    }
                }
                self.store(result, book: book, chapter: chapter)
                self.status = "第 \(chapter + 1) 章分析完成：\(Set(result.values.map(\.speaker)).subtracting(["未知"]).count) 个角色"
                self.analyzing.remove(key)
            } catch {
                self.status = "分析失败：\(error.localizedDescription)"
                self.analyzing.remove(key)
            }
        }
    }

    struct DialogueLine {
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
                // 前文：同一段里这句对白之前的叙述（最多 60 字），没有就取上一句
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

    private static func endpoint(_ base: String) -> URL? {
        var text = base.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { text = defaultBaseURL }
        while text.hasSuffix("/") { text.removeLast() }
        if !text.hasSuffix("/chat/completions") { text += "/chat/completions" }
        return URL(string: text)
    }

    private static func request(lines: [DialogueLine], known: [String],
                                config: (String, String, String)) async throws -> [Int: AIRoleAttribution] {
        let numbered = lines.enumerated().map { "\($0.offset)|\($0.element.context)|\($0.element.text)" }.joined(separator: "\n")
        let prompt = """
        已知角色：\(known.isEmpty ? "无" : known.joined(separator: "、"))
        下面是小说里的对白，每行格式「编号|对白前后的叙述|对白」。请根据上下文判断每句对白的说话人和性别。
        只输出 JSON：{"lines":[{"i":编号,"speaker":"角色名","gender":"male 或 female 或 unknown"}]}
        同一角色请始终用同一个名字（优先用已知角色名）；无法判断时 speaker 写「未知」。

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
            result[lines[index].location] = AIRoleAttribution(speaker: speaker.isEmpty ? "未知" : speaker, gender: gender)
        }
        return result
    }

    private static func chat(system: String, user: String, config: (String, String, String),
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
    func testConnection() async -> String {
        do {
            let reply = try await Self.chat(system: "只回复 JSON。", user: #"回复 {"ok":true}"#,
                                            config: (baseURL, model, apiKey))
            return reply.contains("ok") ? "连接成功" : "连接成功，但返回内容异常：\(reply.prefix(60))"
        } catch {
            return "连接失败：\(error.localizedDescription)"
        }
    }
}
