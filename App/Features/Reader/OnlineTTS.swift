import AVFoundation
import CryptoKit
import Foundation
import JavaScriptCore

// MARK: - 语音引用
//
// 朗读里所有「选语音」的地方都存一个字符串：
//   ""                    系统默认中文语音
//   系统语音标识符         iOS 自带语音（旧版本存的就是这个，保持兼容）
//   "edge:<发言人>"        微软在线语音（Edge 大声朗读，免费）
//   "http:<朗读源 ID>"     主流阅读软件 格式的在线朗读源
//   "azure:<发言人>"       Azure 语音（自己的密钥，能演出语气）
//   "openai:<音色>"        OpenAI 兼容的语音接口（自己的密钥）

enum VoiceRef: Equatable {
    case system(String)
    case edge(String)
    case http(UUID)
    case azure(String)
    case openai(String)

    init(_ raw: String) {
        if raw.hasPrefix("edge:") {
            self = .edge(String(raw.dropFirst(5)))
        } else if raw.hasPrefix("http:"), let id = UUID(uuidString: String(raw.dropFirst(5))) {
            self = .http(id)
        } else if raw.hasPrefix("azure:") {
            self = .azure(String(raw.dropFirst(6)))
        } else if raw.hasPrefix("openai:") {
            self = .openai(String(raw.dropFirst(7)))
        } else {
            self = .system(raw)
        }
    }

    var isOnline: Bool {
        if case .system = self { return false }
        return true
    }

    var raw: String {
        switch self {
        case .system(let id): return id
        case .edge(let name): return Self.edgeID(name)
        case .http(let id): return Self.httpID(id)
        case .azure(let name): return "azure:" + name
        case .openai(let voice): return "openai:" + voice
        }
    }

    static func edgeID(_ name: String) -> String { "edge:" + name }
    static func httpID(_ id: UUID) -> String { "http:" + id.uuidString }
    static func azureID(_ name: String) -> String { "azure:" + name }
    static func openAIID(_ voice: String) -> String { "openai:" + voice }
}

enum OnlineTTSError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

// MARK: - 微软在线语音

struct EdgeVoice: Identifiable, Hashable, Codable {
    let name: String
    let title: String
    let group: String
    var gender: String = ""
    var id: String { VoiceRef.edgeID(name) }

    /// 常用中文语音（不用联网也能选）
    static let builtIn: [EdgeVoice] = [
        EdgeVoice(name: "zh-CN-XiaoxiaoNeural", title: "晓晓（女声，温暖）", group: "普通话", gender: "Female"),
        EdgeVoice(name: "zh-CN-XiaoyiNeural", title: "晓伊（女声，活泼）", group: "普通话", gender: "Female"),
        EdgeVoice(name: "zh-CN-YunxiNeural", title: "云希（男声，阳光）", group: "普通话", gender: "Male"),
        EdgeVoice(name: "zh-CN-YunjianNeural", title: "云健（男声，激情）", group: "普通话", gender: "Male"),
        EdgeVoice(name: "zh-CN-YunyangNeural", title: "云扬（男声，播音）", group: "普通话", gender: "Male"),
        EdgeVoice(name: "zh-CN-YunxiaNeural", title: "云夏（男童声）", group: "普通话", gender: "Male"),
        EdgeVoice(name: "zh-CN-liaoning-XiaobeiNeural", title: "晓北（东北话，女声）", group: "方言", gender: "Female"),
        EdgeVoice(name: "zh-CN-shaanxi-XiaoniNeural", title: "晓妮（陕西话，女声）", group: "方言", gender: "Female"),
        EdgeVoice(name: "zh-HK-HiuGaaiNeural", title: "曉佳（粤语，女声）", group: "方言", gender: "Female"),
        EdgeVoice(name: "zh-HK-HiuMaanNeural", title: "曉曼（粤语，女声）", group: "方言", gender: "Female"),
        EdgeVoice(name: "zh-HK-WanLungNeural", title: "雲龍（粤语，男声）", group: "方言", gender: "Male"),
        EdgeVoice(name: "zh-TW-HsiaoChenNeural", title: "曉臻（台湾国语，女声）", group: "方言", gender: "Female"),
        EdgeVoice(name: "zh-TW-HsiaoYuNeural", title: "曉雨（台湾国语，女声）", group: "方言", gender: "Female"),
        EdgeVoice(name: "zh-TW-YunJheNeural", title: "雲哲（台湾国语，男声）", group: "方言", gender: "Male")
    ]

    /// 兼容旧代码
    static var all: [EdgeVoice] { builtIn }

    static func title(for name: String) -> String {
        if let voice = builtIn.first(where: { $0.name == name }) { return voice.title }
        if let voice = EdgeVoiceCatalog.cached.first(where: { $0.name == name }) { return voice.title }
        return name
    }
}

/// 在「微软在线语音」页里收藏的音色（出现在各处的语音选择里）
enum EdgeVoiceFavorites {
    private static let key = "tts.edge.favorites"

    static var names: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    static func contains(_ name: String) -> Bool { names.contains(name) }

    static func toggle(_ name: String) {
        var list = names
        if let index = list.firstIndex(of: name) { list.remove(at: index) } else { list.append(name) }
        UserDefaults.standard.set(list, forKey: key)
    }
}

/// 微软全部在线语音（联网获取一次，保存在本机）
enum EdgeVoiceCatalog {
    private static let key = "tts.edge.voiceCatalog"

    static var cached: [EdgeVoice] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([EdgeVoice].self, from: $0) } ?? []
    }

    static func fetch() async throws -> [EdgeVoice] {
        let token = EdgeTTSToken.generate(unixTime: Date().timeIntervalSince1970 + EdgeTTSClient.clockSkew)
        let address = "https://speech.platform.bing.com/consumer/speech/synthesize/readaloud/voices/list"
            + "?trustedclienttoken=\(EdgeTTSToken.trustedClientToken)&Sec-MS-GEC=\(token)&Sec-MS-GEC-Version=\(EdgeTTSToken.version)"
        guard let url = URL(string: address) else { throw OnlineTTSError.message("地址无效") }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        EdgeTTSClient.applyBrowserHeaders(&request)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw OnlineTTSError.message("获取语音列表失败（\(status)）")
        }
        let voices: [EdgeVoice] = list.compactMap { item in
            guard let name = item["ShortName"] as? String else { return nil }
            let locale = item["Locale"] as? String ?? ""
            let gender = item["Gender"] as? String ?? ""
            let short = name.split(separator: "-").last.map { String($0).replacingOccurrences(of: "Neural", with: "") } ?? name
            let genderTitle = gender == "Female" ? "女声" : (gender == "Male" ? "男声" : "")
            let language = Locale(identifier: "zh-Hans").localizedString(forIdentifier: locale) ?? locale
            return EdgeVoice(name: name, title: "\(short)（\(genderTitle)）", group: language, gender: gender)
        }
        .sorted { lhs, rhs in
            let l = lhs.name.hasPrefix("zh-") ? 0 : 1
            let r = rhs.name.hasPrefix("zh-") ? 0 : 1
            return (l, lhs.group, lhs.name) < (r, rhs.group, rhs.name)
        }
        if let encoded = try? JSONEncoder().encode(voices) { UserDefaults.standard.set(encoded, forKey: key) }
        return voices
    }
}

/// 微软 Edge「大声朗读」接口的 Sec-MS-GEC 令牌（v2）。
/// 2025 年起微软不再接受旧版（直接 SHA-256）的令牌，会以 403 拒绝连接——这正是之前「试听失败」的原因。
/// v2 令牌 = CS64 校验值 + "-" + 加盐 SHA-256，两者都按 5 分钟取整的 Windows 文件时间计算；
/// 算法与开源项目 edge-tts 的公开实现一致（已用它的输出逐字核对）。
enum EdgeTTSToken {
    static let trustedClientToken = "6A5AA1D4EAFF4E9FB37E23D68491D6F4"
    static let chromiumFullVersion = "143.0.3650.75"
    static var chromiumMajor: String { String(chromiumFullVersion.split(separator: ".").first ?? "143") }
    static var version: String { "2-" + chromiumFullVersion }

    static func generate(unixTime: TimeInterval) -> String {
        var seconds = Int64(unixTime.rounded(.down)) + 11_644_473_600
        seconds -= seconds % 300
        let data = Array("\(seconds * 10_000_000)\(trustedClientToken)".utf8)
        let digest = saltedSHA256(data)
        let (low, high) = cs64(data, digest: digest)
        var check: [UInt8] = []
        for word in [low, high] {
            check += [UInt8(word & 0xFF), UInt8((word >> 8) & 0xFF), UInt8((word >> 16) & 0xFF), UInt8((word >> 24) & 0xFF)]
        }
        return hex(check) + "-" + hex(digest)
    }

    private static func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02X", $0) }.joined() }

    // MARK: 加盐 SHA-256（盐不公开，只给出处理完盐之后的中间状态）

    private static let initialHash: [UInt32] = [
        0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A, 0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19
    ]
    private static let saltState: [UInt32] = [
        0xFD9FBEA2, 0x91243CE7, 0xBE499094, 0xCD2E1E0A, 0x6C006F49, 0x04BD35AB, 0xFEB0A7E4, 0x03EFFBD2
    ]
    private static let saltSchedule: [UInt32] = [
        0xEB24BF9E, 0x1558691F, 0xA0C09EE2, 0x0CFA32BA, 0xA622EE8C, 0xD1DD9491, 0xC0DD25A0,
        0xF9E70AB6, 0xF0C31573, 0x7058CE4E, 0x7188E606, 0x00E5AB33, 0xD258B060, 0x72766564
    ]
    private static let k: [UInt32] = [
        0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5, 0x3956C25B, 0x59F111F1, 0x923F82A4, 0xAB1C5ED5,
        0xD807AA98, 0x12835B01, 0x243185BE, 0x550C7DC3, 0x72BE5D74, 0x80DEB1FE, 0x9BDC06A7, 0xC19BF174,
        0xE49B69C1, 0xEFBE4786, 0x0FC19DC6, 0x240CA1CC, 0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC, 0x76F988DA,
        0x983E5152, 0xA831C66D, 0xB00327C8, 0xBF597FC7, 0xC6E00BF3, 0xD5A79147, 0x06CA6351, 0x14292967,
        0x27B70A85, 0x2E1B2138, 0x4D2C6DFC, 0x53380D13, 0x650A7354, 0x766A0ABB, 0x81C2C92E, 0x92722C85,
        0xA2BFE8A1, 0xA81A664B, 0xC24B8B70, 0xC76C51A3, 0xD192E819, 0xD6990624, 0xF40E3585, 0x106AA070,
        0x19A4C116, 0x1E376C08, 0x2748774C, 0x34B0BCB5, 0x391C0CB3, 0x4ED8AA4A, 0x5B9CCA4F, 0x682E6FF3,
        0x748F82EE, 0x78A5636F, 0x84C87814, 0x8CC70208, 0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7, 0xC67178F2
    ]
    private static let roundAdjust: UInt32 = 0xC9DC06A7
    private static let sigma0Adjust: UInt32 = 0x059C0B80
    private static let sigma1Adjust: UInt32 = 0x000B92C0

    private static func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }
    private static func sigma0(_ x: UInt32) -> UInt32 { rotr(x, 7) ^ rotr(x, 18) ^ (x >> 3) }
    private static func sigma1(_ x: UInt32) -> UInt32 { rotr(x, 17) ^ rotr(x, 19) ^ (x >> 10) }

    private static func bigEndian(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        var value: UInt32 = 0
        for byte in bytes { value = (value << 8) | UInt32(byte) }
        return value
    }

    private static func expand(_ w: inout [UInt32], from first: Int) {
        for i in first..<64 {
            let s1 = sigma1(w[i - 2])
            let s0 = sigma0(w[i - 15])
            w.append(s1 &+ w[i - 7] &+ s0 &+ w[i - 16])
        }
    }

    private static func compress(_ state: [UInt32], _ w: [UInt32], firstRound: Int) -> [UInt32] {
        var a = state[0], b = state[1], c = state[2], d = state[3]
        var e = state[4], f = state[5], g = state[6], h = state[7]
        for i in firstRound..<64 {
            let constant = (firstRound == 14 && i == 14) ? roundAdjust : k[i]
            let bigSigma1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
            let choice = g ^ (e & (f ^ g))
            let t1 = h &+ bigSigma1 &+ choice &+ constant &+ w[i]
            let bigSigma0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
            let majority = (a & b) | (c & (a | b))
            let t2 = bigSigma0 &+ majority
            h = g
            g = f
            f = e
            e = d &+ t1
            d = c
            c = b
            b = a
            a = t1 &+ t2
        }
        return [a, b, c, d, e, f, g, h]
    }

    /// 第一个数据块里盐后面跟着数据的前 7 个字节
    private static func firstBlockState(_ prefix: [UInt8]) -> [UInt32] {
        var w = [UInt32](repeating: 0, count: 14)
        w.append(bigEndian(prefix[0..<3]))
        w.append(bigEndian(prefix[3..<7]))
        for i in 16..<30 {
            var value = saltSchedule[i - 16]
            if i - 2 >= 14 {
                let s = sigma1(w[i - 2])
                value = value &+ (i == 16 ? (s ^ sigma1Adjust) : s)
            }
            if i - 7 >= 14 { value = value &+ w[i - 7] }
            if i - 15 >= 14 {
                let s = sigma0(w[i - 15])
                value = value &+ (i == 29 ? (s ^ sigma0Adjust) : s)
            }
            w.append(value)
        }
        let s1 = sigma1(w[28])
        let s0 = sigma0(w[15])
        w.append(s1 &+ w[23] &+ s0 &+ w[14] &+ roundAdjust &- k[14])
        expand(&w, from: 31)
        let working = compress(saltState, w, firstRound: 14)
        return zip(initialHash, working).map { $0 &+ $1 }
    }

    static func saltedSHA256(_ data: [UInt8]) -> [UInt8] {
        guard data.count >= 7 else { return [] }
        let length = 57 + data.count
        var padded = Array(data[7...])
        padded.append(0x80)
        let zeros = ((55 - length) % 64 + 64) % 64
        padded += [UInt8](repeating: 0, count: zeros)
        let bits = UInt64(length) * 8
        for shift in stride(from: 56, through: 0, by: -8) { padded.append(UInt8((bits >> UInt64(shift)) & 0xFF)) }
        var state = firstBlockState(Array(data[0..<7]))
        var offset = 0
        while offset + 64 <= padded.count {
            var w: [UInt32] = []
            for j in 0..<16 { w.append(bigEndian(padded[(offset + j * 4)..<(offset + j * 4 + 4)])) }
            expand(&w, from: 16)
            let working = compress(state, w, firstRound: 0)
            state = zip(state, working).map { $0 &+ $1 }
            offset += 64
        }
        var output: [UInt8] = []
        for word in state {
            output += [UInt8((word >> 24) & 0xFF), UInt8((word >> 16) & 0xFF), UInt8((word >> 8) & 0xFF), UInt8(word & 0xFF)]
        }
        return output
    }

    // MARK: CS64

    private static let csCoefficients: [UInt32] = [
        0xE82E91B1, 0x44DE24C6, 0x3BEB65BC, 0xC89C5933, 0x8D1EC211, 0x314EF5D5, 0xE92491B1,
        0xF0A5B9D5, 0x06064CF3, 0xDA79FA60, 0xBED20560, 0x89F9C9F8, 0x35FA38C6, 0xCB49E3C6
    ]
    private static let csOffsets: [UInt32] = [
        0xB32700D0, 0x88DFF51D, 0x29514038, 0xB328CBDF, 0xD405B4D5, 0x26E55F3C, 0x607801C6,
        0x82B2C1FB, 0xFA51A3DA, 0x207CC464, 0x3C3C74F3, 0xD2D14B61, 0xBB04A2C1, 0xC5626167
    ]

    private static func rol16(_ x: UInt32) -> UInt32 { (x << 16) | (x >> 16) }

    private static func littleEndian(_ bytes: [UInt8], _ at: Int) -> UInt32 {
        UInt32(bytes[at]) | (UInt32(bytes[at + 1]) << 8) | (UInt32(bytes[at + 2]) << 16) | (UInt32(bytes[at + 3]) << 24)
    }

    static func cs64(_ data: [UInt8], digest: [UInt8]) -> (UInt32, UInt32) {
        let keyA = littleEndian(digest, 0) | 1
        let keyB = littleEndian(digest, 4) | 1
        let factors: [UInt32] = [keyA &* 0x82893933, keyB &* 0x82893933]
        var terms: [UInt32] = []
        for (index, coefficient) in csCoefficients.enumerated() { terms.append(coefficient &* factors[index % 2]) }
        var offsets = csOffsets
        var bytes: [UInt8] = [0] + data
        while bytes.count % 4 != 0 { bytes.append(0) }
        var words: [UInt32] = []
        var position = 0
        while position < bytes.count {
            words.append(littleEndian(bytes, position))
            position += 4
        }
        if words.count % 2 == 1 { words.append(0) }
        for (index, word) in words.enumerated() {
            let even = index % 2 == 0
            var term = word &* (even ? keyA : keyB)
            var offset = rol16(word) &* (even ? 0xEF0569FB : 0xC31713DB)
            if index == 0 {
                term = term &+ (0xF2F90B1A &* factors[0])
                offset = offset &+ 0x0B1A0000
            }
            terms.append(term)
            offsets.append(offset)
        }
        var swapSum: UInt32 = 0
        var swapLast: UInt32 = 0
        var state: UInt32 = 0
        var sum: UInt32 = 0
        var index = 0
        while index + 1 < terms.count {
            let x = terms[index]
            let y = terms[index + 1]
            var t = rol16(offsets[index] &+ x)
            var q = t &* 0x76F50F34
            swapSum = swapSum &+ ((rol16(q) &* 0xC3EFEA97) &+ q)
            t = rol16(offsets[index + 1] &+ y)
            q = t &* 0x1881CE3C
            swapLast = (rol16(q) &* 0x35BD1EC9) &+ q
            swapSum = swapSum &+ swapLast

            state = (state &* keyA) &+ x
            state = rol16(state) &* 0xCF98B111
            state = rol16(state) &* 0x87085B9F
            state = rol16(state) &* 0x12CEB96D
            state = rol16(state) &* 0x257E1D83
            sum = sum &+ state
            t = (state &* keyB) &+ y
            t = rol16(t) &* 0xA27416F5
            t = rol16(t) &* 0xD38396FF
            state = rol16(rol16(t) &* 0x7C932B89) &* 0xBFA49F69
            sum = sum &+ state
            index += 2
        }
        return (swapLast ^ state, swapSum ^ sum)
    }
}

/// 微软 Edge「大声朗读」接口（WebSocket），返回 MP3 音频
enum EdgeTTSClient {
    /// 本机时间与微软服务器的偏差（令牌按时间计算，手机时间不准会被拒绝；被拒后按服务器时间校正再试）
    nonisolated(unsafe) static var clockSkew: TimeInterval = 0

    static func applyBrowserHeaders(_ request: inout URLRequest) {
        let major = EdgeTTSToken.chromiumMajor
        request.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) "
                         + "Chrome/\(major).0.0.0 Safari/537.36 Edg/\(major).0.0.0", forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.setValue("muid=\(randomHex().uppercased());", forHTTPHeaderField: "Cookie")
    }

    private static func randomHex() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEE MMM dd yyyy HH:mm:ss 'GMT+0000 (Coordinated Universal Time)'"
        return formatter.string(from: Date())
    }

    /// XML 转义，并去掉 SSML 不允许的控制字符
    static func escapeXML(_ text: String) -> String {
        var output = ""
        output.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": output += "&amp;"
            case "<": output += "&lt;"
            case ">": output += "&gt;"
            case "\"": output += "&quot;"
            case "'": output += "&apos;"
            default:
                let value = scalar.value
                if (value < 0x20 && value != 0x09 && value != 0x0A && value != 0x0D) || value == 0xFFFE || value == 0xFFFF {
                    output += " "
                } else {
                    output.unicodeScalars.append(scalar)
                }
            }
        }
        return output
    }

    /// 单次请求不能太长（接口上限约 4 KB），按字节切成几段依次合成再拼接
    static func chunks(_ text: String, maxBytes: Int = 3000) -> [String] {
        var result: [String] = []
        var current = ""
        var bytes = 0
        for character in text {
            let size = String(character).utf8.count
            if bytes + size > maxBytes, !current.isEmpty {
                result.append(current)
                current = ""
                bytes = 0
            }
            current.append(character)
            bytes += size
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.append(current) }
        return result
    }

    /// speed：1.0 为正常（微软最快约 3 倍）；pitch：1.0 为正常
    static func synthesize(text: String, voice: String, speed: Double, pitch: Double) async throws -> Data {
        let ratePercent = min(max(Int(((speed - 1) * 100).rounded()), -50), 200)
        let pitchHz = min(max(Int(((pitch - 1) * 50).rounded()), -50), 50)
        let ssmlVoice = escapeXML(voice.isEmpty ? "zh-CN-XiaoxiaoNeural" : voice)
        var audio = Data()
        for part in chunks(text) {
            try Task.checkCancellation()
            let ssml = "<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xml:lang='en-US'>"
                + "<voice name='\(ssmlVoice)'><prosody pitch='\(pitchHz >= 0 ? "+" : "")\(pitchHz)Hz' "
                + "rate='\(ratePercent >= 0 ? "+" : "")\(ratePercent)%' volume='+0%'>\(escapeXML(part))</prosody></voice></speak>"
            do {
                audio.append(try await synthesizeOnce(ssml: ssml))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // 第一次失败：多半是令牌时间对不上（手机时间不准），按服务器时间校正后重试一次
                await adjustClockSkew()
                do {
                    audio.append(try await synthesizeOnce(ssml: ssml))
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    throw OnlineTTSError.message("微软语音连接失败，请检查网络能否访问微软服务（\(error.localizedDescription)）")
                }
            }
        }
        guard !audio.isEmpty else { throw OnlineTTSError.message("微软语音没有返回音频") }
        return audio
    }

    private static func adjustClockSkew() async {
        guard let url = URL(string: "https://speech.platform.bing.com/") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 10
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let date = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Date") else { return }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let server = formatter.date(from: date) {
            clockSkew = server.timeIntervalSince1970 - Date().timeIntervalSince1970
        }
    }

    private static func synthesizeOnce(ssml: String) async throws -> Data {
        let token = EdgeTTSToken.generate(unixTime: Date().timeIntervalSince1970 + clockSkew)
        let address = "wss://speech.platform.bing.com/consumer/speech/synthesize/readaloud/edge/v1"
            + "?TrustedClientToken=\(EdgeTTSToken.trustedClientToken)"
            + "&ConnectionId=\(randomHex())"
            + "&Sec-MS-GEC=\(token)"
            + "&Sec-MS-GEC-Version=\(EdgeTTSToken.version)"
        guard let url = URL(string: address) else { throw OnlineTTSError.message("微软语音地址无效") }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("chrome-extension://jdiccldimpdaibmpdkjnbmckianbfold", forHTTPHeaderField: "Origin")
        applyBrowserHeaders(&request)

        let task = URLSession.shared.webSocketTask(with: request)
        task.resume()
        defer { task.cancel(with: .normalClosure, reason: nil) }

        let now = timestamp()
        let config = "X-Timestamp:\(now)\r\nContent-Type:application/json; charset=utf-8\r\nPath:speech.config\r\n\r\n"
            + #"{"context":{"synthesis":{"audio":{"metadataoptions":{"sentenceBoundaryEnabled":"false","wordBoundaryEnabled":"false"},"outputFormat":"audio-24khz-48kbitrate-mono-mp3"}}}}"#
            + "\r\n"
        try await task.send(.string(config))
        let message = "X-RequestId:\(randomHex())\r\nContent-Type:application/ssml+xml\r\nX-Timestamp:\(now)Z\r\nPath:ssml\r\n\r\n" + ssml
        try await task.send(.string(message))

        var audio = Data()
        let deadline = Date().addingTimeInterval(60)
        while true {
            try Task.checkCancellation()
            if Date() > deadline { throw OnlineTTSError.message("微软语音超时") }
            let received: URLSessionWebSocketTask.Message
            do {
                received = try await task.receive()
            } catch {
                if audio.isEmpty { throw error }
                return audio
            }
            switch received {
            case .string(let text):
                if text.contains("Path:turn.end") {
                    guard !audio.isEmpty else { throw OnlineTTSError.message("微软语音没有返回音频") }
                    return audio
                }
            case .data(let data):
                let bytes = [UInt8](data)
                guard bytes.count > 2 else { continue }
                let headerLength = Int(bytes[0]) << 8 | Int(bytes[1])
                let start = 2 + headerLength
                guard start <= bytes.count else { continue }
                let header = String(decoding: bytes[2..<start], as: UTF8.self)
                if header.contains("Path:audio"), start < bytes.count { audio.append(contentsOf: bytes[start...]) }
            @unknown default:
                continue
            }
        }
    }
}

// MARK: - 主流阅读软件 格式的在线朗读源

struct HTTPTTSSource: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    /// 和 主流阅读软件 一样：可含 {{speakText}}、{{speakSpeed}}、{{js 表达式}}，可用 @js: / <js></js>，
    /// 也可在后面加 ,{"method":"POST","body":"..."} 发 POST
    var url: String
    /// 请求头 JSON
    var header: String = ""
    /// 返回内容类型校验（可写正则），空表示不校验
    var contentType: String = ""
    /// 请求时带上网站 Cookie（主流阅读软件 的 enabledCookieJar）
    var enabledCookieJar = false
    /// 登录网址：http(s) 网址会在内置浏览器里打开登录，登录后 Cookie 自动带进朗读请求
    var loginUrl: String = ""
    /// 账号设置的字段（主流阅读软件 的 loginUi，JSON 数组，例如 [{"name":"AppKey","type":"text"}]）
    var loginUi: String = ""
    /// 内置朗读源的标识
    var builtin: String? = nil

    init(id: UUID = UUID(), name: String, url: String, header: String = "", contentType: String = "",
         enabledCookieJar: Bool = false, loginUrl: String = "", loginUi: String = "", builtin: String? = nil) {
        self.id = id
        self.name = name
        self.url = url
        self.header = header
        self.contentType = contentType
        self.enabledCookieJar = enabledCookieJar
        self.loginUrl = loginUrl
        self.loginUi = loginUi
        self.builtin = builtin
    }

    private enum CodingKeys: String, CodingKey { case id, name, url, header, contentType, enabledCookieJar, loginUrl, loginUi, builtin }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // 主流阅读软件 导出的 id 是数字时间戳，这里换成自己的 UUID
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        url = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? ""
        header = (try? c.decodeIfPresent(String.self, forKey: .header)) ?? ""
        contentType = (try? c.decodeIfPresent(String.self, forKey: .contentType)) ?? ""
        enabledCookieJar = (try? c.decodeIfPresent(Bool.self, forKey: .enabledCookieJar)) ?? false
        loginUrl = (try? c.decodeIfPresent(String.self, forKey: .loginUrl)) ?? ""
        // 主流阅读软件 的 loginUi 是数组，也可能是字符串
        if let text = try? c.decodeIfPresent(String.self, forKey: .loginUi) {
            loginUi = text
        } else if let items = try? c.decodeIfPresent([LoginField].self, forKey: .loginUi),
                  let data = try? JSONEncoder().encode(items), let text = String(data: data, encoding: .utf8) {
            loginUi = text
        } else {
            loginUi = ""
        }
        builtin = try? c.decodeIfPresent(String.self, forKey: .builtin)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(url, forKey: .url)
        try c.encode(header, forKey: .header)
        try c.encode(contentType, forKey: .contentType)
        try c.encode(enabledCookieJar, forKey: .enabledCookieJar)
        try c.encode(loginUrl, forKey: .loginUrl)
        try c.encode(loginUi, forKey: .loginUi)
        try c.encodeIfPresent(builtin, forKey: .builtin)
    }

    struct LoginField: Codable, Hashable {
        var name: String
        var type: String?
    }

    /// 账号设置里要填的字段
    var loginFields: [LoginField] {
        guard let data = loginUi.data(using: .utf8),
              let items = try? JSONDecoder().decode([LoginField].self, from: data) else { return [] }
        return items.filter { !$0.name.isEmpty && ($0.type ?? "text") != "button" }
    }

    /// 登录网址是不是可以直接打开的网页
    var webLoginURL: URL? {
        let text = loginUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("http://") || text.hasPrefix("https://") else { return nil }
        return URL(string: text)
    }

    /// 主流阅读软件 格式的 JSON（导出、复制用）
    var legadoJSON: [String: Any] {
        var object: [String: Any] = ["name": name, "url": url, "header": header, "contentType": contentType,
                                     "enabledCookieJar": enabledCookieJar, "loginUrl": loginUrl]
        if let data = loginUi.data(using: .utf8), let array = try? JSONSerialization.jsonObject(with: data) {
            object["loginUi"] = array
        }
        return object
    }
}

@MainActor
final class HTTPTTSStore: ObservableObject {
    static let shared = HTTPTTSStore()
    nonisolated static let key = "tts.httpSources"

    @Published private(set) var sources: [HTTPTTSSource]

    /// 内置朗读源（参照 主流阅读软件 的默认朗读源，只保留不需要额外脚本的）
    static let builtIns: [HTTPTTSSource] = [
        HTTPTTSSource(name: "百度语音",
                      url: "https://tts.baidu.com/text2audio,{\"method\":\"POST\",\"body\":\"tex={{java.encodeURI(java.encodeURI(speakText))}}&spd={{Math.round((speakSpeed + 5) / 10 + 4)}}&per=0&cuid=baidu_speech_demo&idx=1&cod=2&lan=zh&ctp=1&pdt=301&vol=5&aue=3&pit=5&_res_tag_=audio\"}",
                      contentType: "audio/(mpeg|mp3)", builtin: "legado.baidu")
    ]

    private init() {
        sources = UserDefaults.standard.data(forKey: Self.key)
            .flatMap { SafeDecode.array(HTTPTTSSource.self, from: $0, name: "tts_sources") } ?? []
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

    func delete(_ id: UUID) { delete([id]) }

    func delete(_ ids: Set<UUID>) {
        sources.removeAll { ids.contains($0.id) }
        for id in ids {
            Keychain.write("", service: Self.loginInfoService(id))
            UserDefaults.standard.removeObject(forKey: Self.loginHeaderKey(id))
        }
        save()
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        sources.move(fromOffsets: source, toOffset: destination)
        save()
    }

    @discardableResult
    func duplicate(_ id: UUID) -> HTTPTTSSource? {
        guard let index = sources.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = sources[index]
        copy.id = UUID()
        copy.builtin = nil
        copy.name += " 副本"
        sources.insert(copy, at: index + 1)
        save()
        return copy
    }

    /// 恢复内置朗读源；返回加回来的个数
    func restoreBuiltIns() -> Int {
        var added = 0
        for builtIn in Self.builtIns where !sources.contains(where: { $0.builtin == builtIn.builtin }) {
            var value = builtIn
            value.id = UUID()
            sources.append(value)
            added += 1
        }
        if added > 0 { save() }
        return added
    }

    /// 导入 主流阅读软件 的朗读源 JSON（数组或单个）；同名同网址的会覆盖；返回导入个数
    func importSources(from data: Data) -> Int {
        var incoming: [HTTPTTSSource] = []
        if let list = try? JSONDecoder().decode([HTTPTTSSource].self, from: data) {
            incoming = list
        } else if let single = try? JSONDecoder().decode(HTTPTTSSource.self, from: data) {
            incoming = [single]
        }
        var count = 0
        for var source in incoming where !source.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if source.name.isEmpty { source.name = "朗读源" }
            source.builtin = nil
            if let index = sources.firstIndex(where: { $0.url == source.url || ($0.name == source.name && !$0.name.isEmpty) }) {
                source.id = sources[index].id
                source.builtin = sources[index].builtin
                sources[index] = source
            } else {
                source.id = UUID()
                sources.append(source)
            }
            count += 1
        }
        if count > 0 { save() }
        return count
    }

    /// 一个朗读源的 主流阅读软件 JSON 文字（复制用）
    func jsonText(_ id: UUID) -> String? {
        guard let source = source(id),
              let data = try? JSONSerialization.data(withJSONObject: source.legadoJSON, options: [.prettyPrinted, .withoutEscapingSlashes]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func exportFile(_ ids: Set<UUID> = []) -> URL? {
        let picked = ids.isEmpty ? sources : sources.filter { ids.contains($0.id) }
        guard let data = try? JSONSerialization.data(withJSONObject: picked.map(\.legadoJSON),
                                                     options: [.prettyPrinted, .withoutEscapingSlashes]) else { return nil }
        let url = FileManager.default.temporaryDirectory.appending(path: "httpTTS.json")
        return (try? data.write(to: url, options: .atomic)) == nil ? nil : url
    }

    // MARK: 账号与登录头（只存本机：账号字段在钥匙串里）

    nonisolated static func loginInfoService(_ id: UUID) -> String { "com.joyfange.zhenjian.tts-login.\(id.uuidString)" }
    nonisolated static func loginHeaderKey(_ id: UUID) -> String { "tts.loginHeader.\(id.uuidString)" }

    nonisolated static func loginInfo(_ id: UUID) -> [String: String] {
        guard let text = Keychain.read(service: loginInfoService(id)), let data = text.data(using: .utf8),
              let map = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return map
    }

    func setLoginInfo(_ info: [String: String], for id: UUID) {
        let cleaned = info.filter { !$0.value.isEmpty }
        let text = (try? JSONEncoder().encode(cleaned)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        Keychain.write(cleaned.isEmpty ? "" : text, service: Self.loginInfoService(id))
        objectWillChange.send()
    }

    nonisolated static func loginHeader(_ id: UUID) -> String {
        UserDefaults.standard.string(forKey: loginHeaderKey(id)) ?? ""
    }

    func setLoginHeader(_ header: String, for id: UUID) {
        let text = header.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.loginHeaderKey(id))
        } else {
            UserDefaults.standard.set(text, forKey: Self.loginHeaderKey(id))
        }
        objectWillChange.send()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(sources) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}

/// 按 主流阅读软件 朗读源规则拼出请求并取回音频
enum HTTPTTSClient {
    /// 主流阅读软件 的语速：正常为 10（范围约 5～50）
    static func speakSpeed(_ speed: Double) -> Int { max(1, Int((speed * 10).rounded())) }

    /// 不带 Cookie 的会话（朗读源没开启 Cookie 时用）
    private static let cookielessSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()

    static func synthesize(source: HTTPTTSSource, text: String, speed: Double) async throws -> Data {
        let request = try makeRequest(source: source, text: text, speed: speakSpeed(speed))
        let session = source.enabledCookieJar ? URLSession.shared : cookielessSession
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw OnlineTTSError.message("朗读源没有响应") }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw OnlineTTSError.message("朗读源返回 \(http.statusCode)，可能需要在「账号设置」或「登录」里填写账号")
            }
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
        let context = makeContext(text: text, speed: speed, source: source)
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
            let json = fill(String(raw[raw.index(after: split)...]), in: context, escapeJSON: true)
            options = (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]) ?? [:]
            if options.isEmpty {
                // 模板替换后不是合法 JSON：先解析原文再逐项替换
                let original = String(raw[raw.index(after: split)...])
                options = (try? JSONSerialization.jsonObject(with: Data(original.utf8)) as? [String: Any]) ?? [:]
                if let body = options["body"] as? String { options["body"] = fill(body, in: context) }
            }
        }
        let finalURL = fill(urlPart, in: context).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: finalURL) ?? URL(string: finalURL.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "") else {
            throw OnlineTTSError.message("朗读源网址无效")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.httpShouldHandleCookies = source.enabledCookieJar
        let method = (options["method"] as? String)?.uppercased() ?? "GET"
        request.httpMethod = method
        if let body = options["body"] {
            if let text = body as? String {
                request.httpBody = Data(text.utf8)
            } else if let data = try? JSONSerialization.data(withJSONObject: body) {
                request.httpBody = data
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
        }
        var headers: [String: String] = [:]
        for (key, value) in parseHeaders(source.header, context: context) { headers[key] = value }
        if let extra = options["headers"] as? [String: Any] {
            for (key, value) in extra { headers[key] = "\(value)" }
        }
        // 登录头（主流阅读软件 的 loginHeader）
        for (key, value) in parseHeaders(HTTPTTSStore.loginHeader(source.id), context: context) { headers[key] = value }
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

    /// 把 {{表达式}} 换成脚本结果；escapeJSON 时按 JSON 字符串转义（模板在 JSON 字符串里时用）
    private static func fill(_ template: String, in context: JSContext, escapeJSON: Bool = false) -> String {
        var result = ""
        var rest = template[...]
        while let open = rest.range(of: "{{") {
            result += rest[..<open.lowerBound]
            guard let close = rest.range(of: "}}", range: open.upperBound..<rest.endIndex) else {
                result += rest[open.lowerBound...]
                return result
            }
            let expression = String(rest[open.upperBound..<close.lowerBound])
            let value = evaluate(expression, in: context)
            result += escapeJSON ? jsonEscaped(value) : value
            rest = rest[close.upperBound...]
        }
        result += rest
        return result
    }

    private static func jsonEscaped(_ text: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [text]),
              let encoded = String(data: data, encoding: .utf8), encoded.count >= 4 else { return text }
        // ["..."] → ...
        return String(encoded.dropFirst(2).dropLast(2))
    }

    private static func evaluate(_ script: String, in context: JSContext) -> String {
        context.exception = nil
        let value = context.evaluateScript(script)
        if context.exception != nil { return "" }
        guard let value, !value.isUndefined, !value.isNull else { return "" }
        return value.toString() ?? ""
    }

    private static func makeContext(text: String, speed: Int, source: HTTPTTSSource) -> JSContext {
        let context: JSContext = JSContext()
        // 每段脚本最多 0.5 秒（v0.61.1）：写错成死循环的朗读源不再卡住朗读
        ScriptSandbox.limit(context)
        context.setObject(text, forKeyedSubscript: "speakText" as NSString)
        context.setObject(speed, forKeyedSubscript: "speakSpeed" as NSString)
        // 主流阅读软件 常用的 java.* 辅助函数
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
        let uuid: @convention(block) () -> String = { UUID().uuidString.lowercased() }
        let log: @convention(block) (JSValue?) -> JSValue? = { $0 }
        java.setObject(unsafeBitCast(encodeURI, to: AnyObject.self), forKeyedSubscript: "encodeURI" as NSString)
        java.setObject(unsafeBitCast(base64, to: AnyObject.self), forKeyedSubscript: "base64Encode" as NSString)
        java.setObject(unsafeBitCast(md5, to: AnyObject.self), forKeyedSubscript: "md5Encode" as NSString)
        java.setObject(unsafeBitCast(uuid, to: AnyObject.self), forKeyedSubscript: "randomUUID" as NSString)
        java.setObject(unsafeBitCast(log, to: AnyObject.self), forKeyedSubscript: "log" as NSString)
        context.setObject(java, forKeyedSubscript: "java" as NSString)
        // 主流阅读软件 的 source 对象：账号字段、登录头
        let info = HTTPTTSStore.loginInfo(source.id)
        let infoJSON = (try? JSONEncoder().encode(info)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        context.setObject(infoJSON, forKeyedSubscript: "__loginInfo" as NSString)
        context.setObject(HTTPTTSStore.loginHeader(source.id), forKeyedSubscript: "__loginHeader" as NSString)
        context.setObject(source.name, forKeyedSubscript: "__sourceName" as NSString)
        context.evaluateScript("""
        var __info = {}; try { __info = JSON.parse(__loginInfo) } catch (e) {}
        var source = {
          getLoginInfoMap: function() { return { get: function(k) { return __info[k] || '' } } },
          getLoginInfo: function() { return __loginInfo },
          getLoginHeader: function() { return __loginHeader },
          getKey: function() { return __sourceName },
          bookSourceName: __sourceName
        };
        """)
        return context
    }
}

// MARK: - 云端语音（自己的密钥，参照 主流阅读软件：Azure 语音能按情绪演出语气，OpenAI 兼容接口可加语气说明）

struct AzureVoice: Codable, Hashable, Identifiable {
    let name: String
    let title: String
    let locale: String
    let gender: String
    let styles: [String]
    var id: String { VoiceRef.azureID(name) }
}

@MainActor
final class CloudTTSStore: ObservableObject {
    static let shared = CloudTTSStore()

    private enum Keys {
        static let azureRegion = "tts.azure.region"
        static let azureVoices = "tts.azure.voices"
        static let openAIBase = "tts.openai.baseURL"
        static let openAIModel = "tts.openai.model"
        static let azureKey = "com.joyfange.zhenjian.azure-tts-key"
        static let openAIKey = "com.joyfange.zhenjian.openai-tts-key"
    }

    static let openAIVoices = ["alloy", "ash", "ballad", "coral", "echo", "fable", "nova", "onyx", "sage", "shimmer", "verse"]
    static let defaultOpenAIBase = "https://api.openai.com/v1"
    static let defaultOpenAIModel = "gpt-4o-mini-tts"

    @Published var azureRegion: String { didSet { UserDefaults.standard.set(azureRegion, forKey: Keys.azureRegion) } }
    @Published private(set) var azureVoices: [AzureVoice]
    @Published private(set) var hasAzureKey: Bool
    @Published var openAIBaseURL: String { didSet { UserDefaults.standard.set(openAIBaseURL, forKey: Keys.openAIBase) } }
    @Published var openAIModel: String { didSet { UserDefaults.standard.set(openAIModel, forKey: Keys.openAIModel) } }
    @Published private(set) var hasOpenAIKey: Bool

    private init() {
        let defaults = UserDefaults.standard
        azureRegion = defaults.string(forKey: Keys.azureRegion) ?? "eastasia"
        azureVoices = defaults.data(forKey: Keys.azureVoices).flatMap { try? JSONDecoder().decode([AzureVoice].self, from: $0) } ?? []
        hasAzureKey = !(Keychain.read(service: Keys.azureKey) ?? "").isEmpty
        openAIBaseURL = defaults.string(forKey: Keys.openAIBase) ?? Self.defaultOpenAIBase
        openAIModel = defaults.string(forKey: Keys.openAIModel) ?? Self.defaultOpenAIModel
        hasOpenAIKey = !(Keychain.read(service: Keys.openAIKey) ?? "").isEmpty
    }

    var azureKey: String { Keychain.read(service: Keys.azureKey) ?? "" }
    var openAIKey: String { Keychain.read(service: Keys.openAIKey) ?? "" }

    func setAzureKey(_ key: String) {
        Keychain.write(key.trimmingCharacters(in: .whitespacesAndNewlines), service: Keys.azureKey)
        hasAzureKey = !azureKey.isEmpty
        if !hasAzureKey { setAzureVoices([]) }
    }

    func setOpenAIKey(_ key: String) {
        Keychain.write(key.trimmingCharacters(in: .whitespacesAndNewlines), service: Keys.openAIKey)
        hasOpenAIKey = !openAIKey.isEmpty
    }

    private func setAzureVoices(_ voices: [AzureVoice]) {
        azureVoices = voices
        if let data = try? JSONEncoder().encode(voices) { UserDefaults.standard.set(data, forKey: Keys.azureVoices) }
    }

    func azureVoice(_ name: String) -> AzureVoice? { azureVoices.first { $0.name == name } }

    /// 用密钥取 Azure 的声音清单（中文在前）
    func refreshAzureVoices() async throws -> Int {
        let region = azureRegion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !region.isEmpty, let url = URL(string: "https://\(region).tts.speech.microsoft.com/cognitiveservices/voices/list") else {
            throw OnlineTTSError.message("区域无效")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue(azureKey, forHTTPHeaderField: "Ocp-Apim-Subscription-Key")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw OnlineTTSError.message(status == 401 ? "密钥或区域不对（401）" : "获取声音清单失败（\(status)）")
        }
        let voices: [AzureVoice] = list.compactMap { item in
            guard let name = item["ShortName"] as? String else { return nil }
            let locale = item["Locale"] as? String ?? ""
            let local = item["LocalName"] as? String ?? name
            let gender = item["Gender"] as? String ?? ""
            let styles = item["StyleList"] as? [String] ?? []
            let genderTitle = gender == "Female" ? "女声" : (gender == "Male" ? "男声" : "")
            return AzureVoice(name: name, title: "\(local)（\(genderTitle)）", locale: locale, gender: gender, styles: styles)
        }
        .sorted { lhs, rhs in
            let l = lhs.locale.hasPrefix("zh") ? 0 : 1
            let r = rhs.locale.hasPrefix("zh") ? 0 : 1
            return (l, lhs.locale, lhs.name) < (r, rhs.locale, rhs.name)
        }
        setAzureVoices(voices)
        return voices.count
    }
}

enum CloudTTSClient {
    /// Azure 语音：style 为 AI 判断的语气（声音支持时才用）
    static func azure(text: String, voice: String, speed: Double, pitch: Double, style: String?,
                      region: String, key: String, styles: [String]) async throws -> Data {
        guard !key.isEmpty else { throw OnlineTTSError.message("还没有填写 Azure 密钥") }
        guard let url = URL(string: "https://\(region.trimmingCharacters(in: .whitespacesAndNewlines)).tts.speech.microsoft.com/cognitiveservices/v1") else {
            throw OnlineTTSError.message("Azure 区域无效")
        }
        let ratePercent = min(max(Int(((speed - 1) * 100).rounded()), -50), 200)
        let pitchPercent = min(max(Int(((pitch - 1) * 50).rounded()), -50), 50)
        var inner = "<prosody rate='\(ratePercent >= 0 ? "+" : "")\(ratePercent)%' pitch='\(pitchPercent >= 0 ? "+" : "")\(pitchPercent)%'>"
            + EdgeTTSClient.escapeXML(text) + "</prosody>"
        if let style, styles.contains(style) {
            inner = "<mstts:express-as style='\(style)'>" + inner + "</mstts:express-as>"
        }
        let ssml = "<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xmlns:mstts='https://www.w3.org/2001/mstts' xml:lang='zh-CN'>"
            + "<voice name='\(EdgeTTSClient.escapeXML(voice))'>" + inner + "</voice></speak>"
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue(key, forHTTPHeaderField: "Ocp-Apim-Subscription-Key")
        request.setValue("application/ssml+xml", forHTTPHeaderField: "Content-Type")
        request.setValue("audio-24khz-48kbitrate-mono-mp3", forHTTPHeaderField: "X-Microsoft-OutputFormat")
        request.setValue("ZhenjianReader", forHTTPHeaderField: "User-Agent")
        request.httpBody = Data(ssml.utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, data.count > 100 else {
            throw OnlineTTSError.message(status == 401 ? "Azure 密钥或区域不对（401）" : "Azure 语音返回 \(status)")
        }
        return data
    }

    /// OpenAI 兼容的 /audio/speech；instructions 为语气说明（gpt-4o-mini-tts 等模型支持）
    static func openAI(text: String, voice: String, speed: Double, instructions: String?,
                       baseURL: String, model: String, key: String) async throws -> Data {
        guard !key.isEmpty else { throw OnlineTTSError.message("还没有填写语音接口密钥") }
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty { base = CloudTTSStore.defaultOpenAIBase }
        while base.hasSuffix("/") { base.removeLast() }
        if !base.hasSuffix("/audio/speech") { base += "/audio/speech" }
        guard let url = URL(string: base) else { throw OnlineTTSError.message("语音接口地址无效") }
        var body: [String: Any] = [
            "model": model.isEmpty ? CloudTTSStore.defaultOpenAIModel : model,
            "input": text,
            "voice": voice,
            "response_format": "mp3",
            "speed": min(max(speed, 0.25), 4.0)
        ]
        if let instructions, !instructions.isEmpty { body["instructions"] = instructions }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status), data.count > 100 else {
            let detail = String(decoding: data.prefix(120), as: UTF8.self)
            throw OnlineTTSError.message("语音接口返回 \(status)：\(detail)")
        }
        return data
    }
}

// MARK: - TTS 缓存（参照 主流阅读软件：在线语音保存在本机，重读同一段不再下载）

enum TTSDiskCache {
    static var directory: URL {
        let url = URL.cachesDirectory.appending(path: "TTSAudio", directoryHint: .isDirectory)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    static let limit = 200 * 1024 * 1024

    static func fileURL(_ key: String) -> URL {
        let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appending(path: name + ".mp3")
    }

    static func read(_ key: String) -> Data? {
        let url = fileURL(key)
        guard let data = try? Data(contentsOf: url) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return data
    }

    static func write(_ data: Data, key: String) {
        try? data.write(to: fileURL(key), options: .atomic)
    }

    static func size() -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    static func clear() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// 超过上限时删掉最久没用的
    static func trim() {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        var files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        var total = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        guard total > limit else { return }
        files.sort {
            let l = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let r = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return l < r
        }
        for file in files where total > limit * 8 / 10 {
            total -= (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            try? FileManager.default.removeItem(at: file)
        }
    }
}

// MARK: - 在线语音取音频（内存 + 本机缓存）

@MainActor
enum OnlineAudioFetcher {
    private static var cache: [String: Data] = [:]
    private static var order: [String] = []
    private static var writes = 0

    /// style：AI 判断的语气（只有 Azure、OpenAI 兼容语音会用到）
    static func audio(voice: VoiceRef, text: String, speed: Double, pitch: Double, style: String? = nil) async throws -> Data {
        let roundedSpeed = (speed * 100).rounded() / 100
        let roundedPitch = (pitch * 100).rounded() / 100
        let key = "\(voice.raw)|\(roundedSpeed)|\(roundedPitch)|\(style ?? "")|\(text)"
        if let data = cache[key] { return data }
        if let data = TTSDiskCache.read(key) {
            remember(data, key: key)
            return data
        }
        let data: Data
        switch voice {
        case .edge(let name):
            data = try await EdgeTTSClient.synthesize(text: text, voice: name, speed: speed, pitch: pitch)
        case .http(let id):
            guard let source = HTTPTTSStore.shared.source(id) else { throw OnlineTTSError.message("朗读源已被删除") }
            data = try await HTTPTTSClient.synthesize(source: source, text: text, speed: speed)
        case .azure(let name):
            let store = CloudTTSStore.shared
            data = try await CloudTTSClient.azure(text: text, voice: name, speed: speed, pitch: pitch, style: style,
                                                  region: store.azureRegion, key: store.azureKey,
                                                  styles: store.azureVoice(name)?.styles ?? [])
        case .openai(let name):
            let store = CloudTTSStore.shared
            data = try await CloudTTSClient.openAI(text: text, voice: name, speed: speed,
                                                   instructions: style.flatMap(AIEmotion.instruction),
                                                   baseURL: store.openAIBaseURL, model: store.openAIModel, key: store.openAIKey)
        case .system:
            throw OnlineTTSError.message("不是在线语音")
        }
        remember(data, key: key)
        TTSDiskCache.write(data, key: key)
        writes += 1
        if writes % 50 == 0 { Task.detached(priority: .utility) { TTSDiskCache.trim() } }
        return data
    }

    private static func remember(_ data: Data, key: String) {
        if cache[key] == nil { order.append(key) }
        cache[key] = data
        if order.count > 40 { cache[order.removeFirst()] = nil }
    }

    static func clearMemory() {
        cache.removeAll()
        order.removeAll()
    }
}

/// AI 判断的语气（参照 主流阅读软件 的朗读语气）
enum AIEmotion {
    static let all: [(key: String, title: String)] = [
        ("cheerful", "开心"), ("sad", "悲伤"), ("angry", "生气"), ("fearful", "害怕"),
        ("whispering", "耳语"), ("excited", "激动"), ("gentle", "温柔"), ("serious", "严肃")
    ]

    static func title(_ key: String) -> String? { all.first { $0.key == key }?.title }

    static func instruction(_ key: String) -> String? {
        title(key).map { "用\($0)的语气朗读" }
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
        /// AI 判断的语气（Azure、OpenAI 兼容语音用）
        var style: String? = nil
    }

    var onStart: ((Int) -> Void)?
    var onFinish: ((Int) -> Void)?
    var onError: ((String) -> Void)?
    var preload = 3
    /// 同时合成的段数（主流阅读软件 的预合成并行数）
    var concurrency = 2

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
            guard tasks.count < max(concurrency, 1) else { return }
            let ref = VoiceRef(job.voice)
            guard ref.isOnline, audio[job.token] == nil, !failed.contains(job.token), tasks[job.token] == nil else { continue }
            let token = job.token
            tasks[token] = Task { [weak self] in
                do {
                    let data = try await OnlineAudioFetcher.audio(voice: ref, text: job.text, speed: job.speed,
                                                                  pitch: Double(job.pitch), style: job.style)
                    guard !Task.isCancelled, let self else { return }
                    self.tasks[token] = nil
                    self.audio[token] = data
                    self.prefetch()
                    self.startNextIfIdle()
                } catch {
                    guard !Task.isCancelled, let self else { return }
                    self.tasks[token] = nil
                    self.failed.insert(token)
                    self.report(error.localizedDescription)
                    self.prefetch()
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
