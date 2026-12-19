import AVFoundation
import CryptoKit
import Foundation
import JavaScriptCore

// MARK: - 语音引用
//
// 朗读里所有「选语音」的地方都存一个字符串：
//   ""                    系统默认中文语音
//   系统语音标识符         iOS 自带语音（旧版本存的就是这个，保持兼容）
//   "edge:<发言人>"        微软在线语音（Edge 大声朗读）
//   "http:<朗读源 ID>"     legado 格式的在线朗读源

enum VoiceRef: Equatable {
    case system(String)
    case edge(String)
    case http(UUID)

    init(_ raw: String) {
        if raw.hasPrefix("edge:") {
            self = .edge(String(raw.dropFirst(5)))
        } else if raw.hasPrefix("http:"), let id = UUID(uuidString: String(raw.dropFirst(5))) {
            self = .http(id)
        } else {
            self = .system(raw)
        }
    }

    var isOnline: Bool {
        if case .system = self { return false }
        return true
    }

    static func edgeID(_ name: String) -> String { "edge:" + name }
    static func httpID(_ id: UUID) -> String { "http:" + id.uuidString }
}

// MARK: - 微软在线语音

struct EdgeVoice: Identifiable, Hashable {
    let name: String
    let title: String
    let group: String
    var id: String { VoiceRef.edgeID(name) }

    static let all: [EdgeVoice] = [
        EdgeVoice(name: "zh-CN-XiaoxiaoNeural", title: "晓晓（女声，温暖）", group: "普通话"),
        EdgeVoice(name: "zh-CN-XiaoyiNeural", title: "晓伊（女声，活泼）", group: "普通话"),
        EdgeVoice(name: "zh-CN-YunxiNeural", title: "云希（男声，阳光）", group: "普通话"),
        EdgeVoice(name: "zh-CN-YunjianNeural", title: "云健（男声，激情）", group: "普通话"),
        EdgeVoice(name: "zh-CN-YunyangNeural", title: "云扬（男声，播音）", group: "普通话"),
        EdgeVoice(name: "zh-CN-YunxiaNeural", title: "云夏（男童声）", group: "普通话"),
        EdgeVoice(name: "zh-CN-liaoning-XiaobeiNeural", title: "晓北（东北话，女声）", group: "方言"),
        EdgeVoice(name: "zh-CN-shaanxi-XiaoniNeural", title: "晓妮（陕西话，女声）", group: "方言"),
        EdgeVoice(name: "zh-HK-HiuGaaiNeural", title: "曉佳（粤语，女声）", group: "方言"),
        EdgeVoice(name: "zh-HK-WanLungNeural", title: "雲龍（粤语，男声）", group: "方言"),
        EdgeVoice(name: "zh-TW-HsiaoChenNeural", title: "曉臻（台湾国语，女声）", group: "方言"),
        EdgeVoice(name: "zh-TW-YunJheNeural", title: "雲哲（台湾国语，男声）", group: "方言")
    ]

    static func title(for name: String) -> String {
        all.first { $0.name == name }?.title ?? name
    }
}

enum OnlineTTSError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

/// 微软 Edge「大声朗读」接口（WebSocket），返回 MP3 音频
enum EdgeTTSClient {
    private static let trustedToken = "6A5AA1D4EAFF4E9FB37E23D68491D6F4"
    private static let chromiumVersion = "143.0.3650.75"

    /// 接口要求的时间令牌：Windows 文件时间（取整到 5 分钟）+ 固定令牌，做 SHA-256
    private static func secMSGEC() -> String {
        var seconds = Int64(Date().timeIntervalSince1970) + 11_644_473_600
        seconds -= seconds % 300
        let ticks = seconds * 10_000_000
        let digest = SHA256.hash(data: Data("\(ticks)\(trustedToken)".utf8))
        return digest.map { String(format: "%02X", $0) }.joined()
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEE MMM dd yyyy HH:mm:ss 'GMT+0000 (Coordinated Universal Time)'"
        return formatter.string(from: Date())
    }

    private static func escapeXML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    /// speed：1.0 为正常；pitch：1.0 为正常
    static func synthesize(text: String, voice: String, speed: Double, pitch: Double) async throws -> Data {
        let connection = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let urlString = "wss://speech.platform.bing.com/consumer/speech/synthesize/readaloud/edge/v1"
            + "?TrustedClientToken=\(trustedToken)&Sec-MS-GEC=\(secMSGEC())&Sec-MS-GEC-Version=1-\(chromiumVersion)"
            + "&ConnectionId=\(connection)"
        guard let url = URL(string: urlString) else { throw OnlineTTSError.message("微软语音地址无效") }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("chrome-extension://jdiccldimpdaibmpdkjnbmckianbfold", forHTTPHeaderField: "Origin")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) "
                         + "Chrome/143.0.0.0 Safari/537.36 Edg/143.0.0.0", forHTTPHeaderField: "User-Agent")

        let task = URLSession.shared.webSocketTask(with: request)
        task.resume()
        defer { task.cancel(with: .normalClosure, reason: nil) }

        let config = "X-Timestamp:\(timestamp())\r\nContent-Type:application/json; charset=utf-8\r\nPath:speech.config\r\n\r\n"
            + #"{"context":{"synthesis":{"audio":{"metadataoptions":{"sentenceBoundaryEnabled":"false","wordBoundaryEnabled":"false"},"outputFormat":"audio-24khz-48kbitrate-mono-mp3"}}}}"#
        try await task.send(.string(config))

        let ratePercent = Int(((speed - 1) * 100).rounded())
        let pitchHz = Int(((pitch - 1) * 50).rounded())
        let ssml = "<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xml:lang='zh-CN'>"
            + "<voice name='\(voice)'><prosody pitch='\(pitchHz >= 0 ? "+" : "")\(pitchHz)Hz' "
            + "rate='\(ratePercent >= 0 ? "+" : "")\(ratePercent)%' volume='+0%'>\(escapeXML(text))</prosody></voice></speak>"
        let requestID = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let message = "X-RequestId:\(requestID)\r\nContent-Type:application/ssml+xml\r\nX-Timestamp:\(timestamp())Z\r\nPath:ssml\r\n\r\n" + ssml
        try await task.send(.string(message))

        var audio = Data()
        while true {
            let received = try await task.receive()
            switch received {
            case .string(let text):
                if text.contains("Path:turn.end") {
                    guard !audio.isEmpty else { throw OnlineTTSError.message("微软语音没有返回音频") }
                    return audio
                }
            case .data(let data):
                guard data.count > 2 else { continue }
                let headerLength = Int(data[data.startIndex]) << 8 | Int(data[data.startIndex + 1])
                let start = data.startIndex + 2 + headerLength
                guard start <= data.endIndex else { continue }
                let header = String(decoding: data[(data.startIndex + 2)..<start], as: UTF8.self)
                if header.contains("Path:audio") { audio.append(data[start...]) }
            @unknown default:
                continue
            }
        }
    }
}

// MARK: - legado 格式的在线朗读源

struct HTTPTTSSource: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    /// 和 legado 一样：可含 {{speakText}}、{{speakSpeed}}、{{js 表达式}}，可用 @js: / <js></js>，
    /// 也可在后面加 ,{"method":"POST","body":"..."} 发 POST
    var url: String
    /// 请求头 JSON
    var header: String = ""
    /// 返回内容类型校验（可写正则），空表示不校验
    var contentType: String = ""

    init(id: UUID = UUID(), name: String, url: String, header: String = "", contentType: String = "") {
        self.id = id
        self.name = name
        self.url = url
        self.header = header
        self.contentType = contentType
    }

    private enum CodingKeys: String, CodingKey { case id, name, url, header, contentType }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // legado 导出的 id 是数字时间戳，这里换成自己的 UUID
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        url = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? ""
        header = (try? c.decodeIfPresent(String.self, forKey: .header)) ?? ""
        contentType = (try? c.decodeIfPresent(String.self, forKey: .contentType)) ?? ""
    }
}

@MainActor
final class HTTPTTSStore: ObservableObject {
    static let shared = HTTPTTSStore()
    nonisolated static let key = "tts.httpSources"

    @Published private(set) var sources: [HTTPTTSSource]

    private init() {
        sources = UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([HTTPTTSSource].self, from: $0) } ?? []
    }

    func source(_ id: UUID) -> HTTPTTSSource? { sources.first { $0.id == id } }

    func upsert(_ source: HTTPTTSSource) {
        if let index = sources.firstIndex(where: { $0.id == source.id }) {
            sources[index] = source
        } else {
            sources.append(source)
        }
        save()
    }

    func delete(_ id: UUID) {
        sources.removeAll { $0.id == id }
        save()
    }

    /// 导入 legado 的朗读源 JSON（数组或单个）；返回导入个数
    func importSources(from data: Data) -> Int {
        var incoming: [HTTPTTSSource] = []
        if let list = try? JSONDecoder().decode([HTTPTTSSource].self, from: data) {
            incoming = list
        } else if let single = try? JSONDecoder().decode(HTTPTTSSource.self, from: data) {
            incoming = [single]
        }
        var added = 0
        for var source in incoming where !source.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard !sources.contains(where: { $0.url == source.url }) else { continue }
            source.id = UUID()
            if source.name.isEmpty { source.name = "朗读源" }
            sources.append(source)
            added += 1
        }
        if added > 0 { save() }
        return added
    }

    func exportFile() -> URL? {
        struct Item: Encodable { let name: String; let url: String; let header: String; let contentType: String }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        let items = sources.map { Item(name: $0.name, url: $0.url, header: $0.header, contentType: $0.contentType) }
        guard let data = try? encoder.encode(items) else { return nil }
        let url = FileManager.default.temporaryDirectory.appending(path: "朗读源.json")
        return (try? data.write(to: url, options: .atomic)) == nil ? nil : url
    }

    private func save() {
        if let data = try? JSONEncoder().encode(sources) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}

/// 按 legado 朗读源规则拼出请求并取回音频
enum HTTPTTSClient {
    /// legado 的语速：正常为 10（范围约 5～50）
    static func speakSpeed(_ speed: Double) -> Int { max(1, Int((speed * 10).rounded())) }

    static func synthesize(source: HTTPTTSSource, text: String, speed: Double) async throws -> Data {
        let request = try makeRequest(source: source, text: text, speed: speakSpeed(speed))
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw OnlineTTSError.message("朗读源没有响应") }
        guard (200..<300).contains(http.statusCode) else {
            throw OnlineTTSError.message("朗读源返回错误 \(http.statusCode)")
        }
        let type = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let pattern = source.contentType.trimmingCharacters(in: .whitespaces)
        if !pattern.isEmpty, !type.isEmpty,
           type.range(of: pattern, options: [.regularExpression, .caseInsensitive]) == nil {
            throw OnlineTTSError.message("朗读源返回的不是音频（\(type)）")
        }
        if type.hasPrefix("text/") || type.contains("json") || type.contains("html") {
            let snippet = String(decoding: data.prefix(120), as: UTF8.self)
            throw OnlineTTSError.message("朗读源返回的不是音频：\(snippet)")
        }
        guard data.count > 100 else { throw OnlineTTSError.message("朗读源返回的音频为空") }
        return data
    }

    static func makeRequest(source: HTTPTTSSource, text: String, speed: Int) throws -> URLRequest {
        let context = makeContext(text: text, speed: speed)
        var raw = source.url.trimmingCharacters(in: .whitespacesAndNewlines)
        // 整段脚本：@js: 开头，或 <js>…</js>
        if raw.hasPrefix("@js:") {
            raw = evaluate(String(raw.dropFirst(4)), in: context)
        } else if let start = raw.range(of: "<js>"), let end = raw.range(of: "</js>", range: start.upperBound..<raw.endIndex) {
            let script = String(raw[start.upperBound..<end.lowerBound])
            let prefix = String(raw[..<start.lowerBound])
            context.setObject(prefix, forKeyedSubscript: "result" as NSString)
            raw = evaluate(script, in: context)
        }
        // 拆出「,{选项}」
        var urlPart = raw
        var options: [String: Any] = [:]
        if let split = optionsSplit(raw) {
            urlPart = String(raw[..<split])
            let json = String(raw[raw.index(after: split)...])
            options = (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]) ?? [:]
        }
        let finalURL = fill(urlPart, in: context).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: finalURL) ?? URL(string: finalURL.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "") else {
            throw OnlineTTSError.message("朗读源网址无效")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let method = (options["method"] as? String)?.uppercased() ?? "GET"
        request.httpMethod = method
        if let body = options["body"] {
            let bodyString: String
            if let text = body as? String {
                bodyString = fill(text, in: context)
            } else if let data = try? JSONSerialization.data(withJSONObject: body),
                      let text = String(data: data, encoding: .utf8) {
                bodyString = fill(text, in: context)
            } else {
                bodyString = ""
            }
            request.httpBody = Data(bodyString.utf8)
        }
        var headers: [String: String] = [:]
        for (key, value) in parseHeaders(source.header, context: context) { headers[key] = value }
        if let extra = options["headers"] as? [String: Any] {
            for (key, value) in extra { headers[key] = fill("\(value)", in: context) }
        }
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        if method == "POST", request.value(forHTTPHeaderField: "Content-Type") == nil {
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    /// 网址和选项之间的逗号：网址部分之后第一个「,{」
    private static func optionsSplit(_ raw: String) -> String.Index? {
        guard let range = raw.range(of: ",{") else { return nil }
        let tail = raw[range.upperBound...]
        guard tail.hasSuffix("}") else { return nil }
        return range.lowerBound
    }

    private static func parseHeaders(_ raw: String, context: JSContext) -> [String: String] {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [:] }
        if text.hasPrefix("@js:") { text = evaluate(String(text.dropFirst(4)), in: context) }
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return [:] }
        return object.mapValues { fill("\($0)", in: context) }
    }

    /// 把 {{表达式}} 换成脚本结果
    private static func fill(_ template: String, in context: JSContext) -> String {
        var result = ""
        var rest = template[...]
        while let open = rest.range(of: "{{") {
            result += rest[..<open.lowerBound]
            guard let close = rest.range(of: "}}", range: open.upperBound..<rest.endIndex) else {
                result += rest[open.lowerBound...]
                return result
            }
            let expression = String(rest[open.upperBound..<close.lowerBound])
            result += evaluate(expression, in: context)
            rest = rest[close.upperBound...]
        }
        result += rest
        return result
    }

    private static func evaluate(_ script: String, in context: JSContext) -> String {
        context.exception = nil
        let value = context.evaluateScript(script)
        if context.exception != nil { return "" }
        guard let value, !value.isUndefined, !value.isNull else { return "" }
        return value.toString() ?? ""
    }

    private static func makeContext(text: String, speed: Int) -> JSContext {
        let context: JSContext = JSContext()
        context.setObject(text, forKeyedSubscript: "speakText" as NSString)
        context.setObject(speed, forKeyedSubscript: "speakSpeed" as NSString)
        // legado 常用的 java.* 辅助函数
        let java = JSValue(newObjectIn: context)!
        let encodeURI: @convention(block) (String, JSValue?) -> String = { value, _ in
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-_.!~*'()")
            return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
        }
        let base64: @convention(block) (String) -> String = { Data($0.utf8).base64EncodedString() }
        let md5: @convention(block) (String) -> String = { value in
            Insecure.MD5.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        let log: @convention(block) (JSValue?) -> JSValue? = { $0 }
        java.setObject(unsafeBitCast(encodeURI, to: AnyObject.self), forKeyedSubscript: "encodeURI" as NSString)
        java.setObject(unsafeBitCast(base64, to: AnyObject.self), forKeyedSubscript: "base64Encode" as NSString)
        java.setObject(unsafeBitCast(md5, to: AnyObject.self), forKeyedSubscript: "md5Encode" as NSString)
        java.setObject(unsafeBitCast(log, to: AnyObject.self), forKeyedSubscript: "log" as NSString)
        context.setObject(java, forKeyedSubscript: "java" as NSString)
        return context
    }
}

// MARK: - 在线语音取音频（带小缓存）

@MainActor
enum OnlineAudioFetcher {
    private static var cache: [String: Data] = [:]
    private static var order: [String] = []

    static func audio(voice: VoiceRef, text: String, speed: Double, pitch: Double) async throws -> Data {
        let key = "\(voice)|\(speed)|\(pitch)|\(text)"
        if let data = cache[key] { return data }
        let data: Data
        switch voice {
        case .edge(let name):
            data = try await EdgeTTSClient.synthesize(text: text, voice: name, speed: speed, pitch: pitch)
        case .http(let id):
            guard let source = HTTPTTSStore.shared.source(id) else { throw OnlineTTSError.message("朗读源已被删除") }
            data = try await HTTPTTSClient.synthesize(source: source, text: text, speed: speed)
        case .system:
            throw OnlineTTSError.message("不是在线语音")
        }
        cache[key] = data
        order.append(key)
        if order.count > 40 { cache[order.removeFirst()] = nil }
        return data
    }
}

// MARK: - 混合播放器
//
// 只要用到在线语音，朗读就交给它：一句一句按顺序播放，系统语音用 AVSpeechSynthesizer，
// 在线语音提前下载后面几句（预加载）再用 AVAudioPlayer 播放；某句在线语音失败时改用系统语音读，朗读不中断。

@MainActor
final class MixedSpeechPlayer: NSObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    struct Job {
        let token: Int
        let text: String
        let voice: String
        let rate: Float
        let pitch: Float
        let speed: Double
        let postDelay: TimeInterval
    }

    var onStart: ((Int) -> Void)?
    var onFinish: ((Int) -> Void)?
    var onError: ((String) -> Void)?
    var preload = 3

    private var jobs: [Job] = []
    private var audio: [Int: Data] = [:]
    private var failed: Set<Int> = []
    private var tasks: [Int: Task<Void, Never>] = [:]
    private var playing: Int?
    private var paused = false
    private var player: AVAudioPlayer?
    private let synthesizer = AVSpeechSynthesizer()
    private var utterance: AVSpeechUtterance?
    private var waitingDelay: DispatchWorkItem?
    private var lastErrorAt = Date.distantPast

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    var isEmpty: Bool { jobs.isEmpty }

    func enqueue(_ job: Job) {
        jobs.append(job)
        prefetch()
        startNextIfIdle()
    }

    func pause() {
        paused = true
        player?.pause()
        if synthesizer.isSpeaking { synthesizer.pauseSpeaking(at: .word) }
    }

    func resume() {
        paused = false
        if let player, playing != nil {
            player.play()
        } else if synthesizer.isPaused {
            synthesizer.continueSpeaking()
        } else {
            startNextIfIdle()
        }
    }

    /// 清空队列，不再回调
    func cancelAll() {
        waitingDelay?.cancel()
        waitingDelay = nil
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
        jobs.removeAll()
        audio.removeAll()
        failed.removeAll()
        playing = nil
        paused = false
        player?.stop()
        player = nil
        utterance = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    private func prefetch() {
        for job in jobs.prefix(max(preload, 1)) {
            let ref = VoiceRef(job.voice)
            guard ref.isOnline, audio[job.token] == nil, !failed.contains(job.token), tasks[job.token] == nil else { continue }
            let token = job.token
            tasks[token] = Task { [weak self] in
                do {
                    let data = try await OnlineAudioFetcher.audio(voice: ref, text: job.text, speed: job.speed,
                                                                  pitch: Double(job.pitch))
                    guard !Task.isCancelled, let self else { return }
                    self.tasks[token] = nil
                    self.audio[token] = data
                    self.startNextIfIdle()
                } catch {
                    guard !Task.isCancelled, let self else { return }
                    self.tasks[token] = nil
                    self.failed.insert(token)
                    self.report(error.localizedDescription)
                    self.startNextIfIdle()
                }
            }
        }
    }

    private func report(_ message: String) {
        // 连续失败时不要每句都提示
        guard Date().timeIntervalSince(lastErrorAt) > 20 else { return }
        lastErrorAt = Date()
        onError?(message)
    }

    private func startNextIfIdle() {
        guard playing == nil, !paused, waitingDelay == nil, let job = jobs.first else { return }
        let ref = VoiceRef(job.voice)
        if ref.isOnline, !failed.contains(job.token) {
            guard let data = audio[job.token] else { return }   // 还在下载，下载完会再叫这里
            do {
                let player = try AVAudioPlayer(data: data)
                player.delegate = self
                self.player = player
                playing = job.token
                onStart?(job.token)
                if !player.play() { finishCurrent() }
            } catch {
                failed.insert(job.token)
                report("在线音频无法播放")
                startNextIfIdle()
            }
            return
        }
        // 系统语音（或在线失败后的替补）
        let utterance = AVSpeechUtterance(string: job.text)
        if case .system(let id) = ref, !id.isEmpty, let voice = AVSpeechSynthesisVoice(identifier: id) {
            utterance.voice = voice
        } else {
            utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        }
        utterance.rate = job.rate
        utterance.pitchMultiplier = job.pitch
        self.utterance = utterance
        playing = job.token
        onStart?(job.token)
        synthesizer.speak(utterance)
    }

    private func finishCurrent() {
        guard let token = playing, let job = jobs.first, job.token == token else { return }
        jobs.removeFirst()
        audio[token] = nil
        failed.remove(token)
        playing = nil
        player = nil
        utterance = nil
        onFinish?(token)
        prefetch()
        if job.postDelay > 0 {
            let work = DispatchWorkItem { [weak self] in
                self?.waitingDelay = nil
                self?.startNextIfIdle()
            }
            waitingDelay = work
            DispatchQueue.main.asyncAfter(deadline: .now() + job.postDelay, execute: work)
        } else {
            startNextIfIdle()
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard player === self.player else { return }
            self.finishCurrent()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor in
            guard player === self.player else { return }
            self.finishCurrent()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard utterance === self.utterance else { return }
            self.finishCurrent()
        }
    }
}

// MARK: - 试听（在线语音）

@MainActor
final class OnlineVoicePreview: NSObject, AVAudioPlayerDelegate {
    static let shared = OnlineVoicePreview()
    private var player: AVAudioPlayer?
    private var task: Task<Void, Never>?

    func play(voice: String, text: String, speed: Double, pitch: Double, onError: @escaping (String) -> Void) {
        stop()
        let ref = VoiceRef(voice)
        task = Task {
            do {
                let data = try await OnlineAudioFetcher.audio(voice: ref, text: text, speed: speed, pitch: pitch)
                guard !Task.isCancelled else { return }
                let session = AVAudioSession.sharedInstance()
                try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
                try? session.setActive(true)
                let player = try AVAudioPlayer(data: data)
                self.player = player
                player.play()
            } catch {
                guard !Task.isCancelled else { return }
                onError(error.localizedDescription)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        player?.stop()
        player = nil
    }

    var isPlaying: Bool { player?.isPlaying == true || task != nil }
}
