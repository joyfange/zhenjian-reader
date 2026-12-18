import Foundation

/// 识别 TXT 编码：BOM → UTF-8 → GB18030 → Big5 → Latin-1
enum TextEncodingDetector {
    static let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
        CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
    static let big5 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
        CFStringEncoding(CFStringEncodings.big5_HKSCS_1999.rawValue)))

    /// 网上下载的小说常有个别坏字节（截断、拼接）：严格解码失败时按「坏字节很少」容错，而不是直接报无法识别
    static func decode(_ data: Data) -> String? {
        guard !data.isEmpty else { return "" }
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            return String(decoding: data.dropFirst(3), as: UTF8.self)
        }
        if data.starts(with: [0xFF, 0xFE]) {
            return String(data: data.dropFirst(2), encoding: .utf16LittleEndian) ?? String(decoding: data, as: UTF8.self)
        }
        if data.starts(with: [0xFE, 0xFF]) {
            return String(data: data.dropFirst(2), encoding: .utf16BigEndian) ?? String(decoding: data, as: UTF8.self)
        }
        if let utf16 = utf16WithoutBOM(data) { return utf16 }
        if let text = String(data: data, encoding: .utf8) { return text }
        // 绝大部分是合法 UTF-8，只有零星坏字节：替换掉坏字节照常导入
        let lossy = String(decoding: data, as: UTF8.self)
        let bad = lossy.unicodeScalars.reduce(0) { $0 + ($1 == "\u{FFFD}" ? 1 : 0) }
        let total = max(lossy.unicodeScalars.count, 1)
        if bad * 1000 <= total { return lossy }
        if let text = String(data: data, encoding: gb18030) { return text }
        // GB18030 里零星坏字节：跳过坏字节解码
        let gb = lenientGB18030(data)
        if gb.bad * 1000 <= max(data.count, 1) { return gb.text }
        if let text = String(data: data, encoding: big5) { return text }
        return gb.bad * 20 <= max(data.count, 1) ? gb.text : lossy
    }

    /// 没有 BOM 的 UTF-16：偶数或奇数位置大量是 0
    private static func utf16WithoutBOM(_ data: Data) -> String? {
        let sample = data.prefix(4096)
        guard sample.count >= 64 else { return nil }
        var evenZero = 0
        var oddZero = 0
        for (index, byte) in sample.enumerated() where byte == 0 {
            if index % 2 == 0 { evenZero += 1 } else { oddZero += 1 }
        }
        let half = sample.count / 2
        if oddZero * 10 > half * 3, evenZero * 10 < half { return String(data: data, encoding: .utf16LittleEndian) }
        if evenZero * 10 > half * 3, oddZero * 10 < half { return String(data: data, encoding: .utf16BigEndian) }
        return nil
    }

    /// 按 GB18030 的字节结构逐个切分：合法的字照常解码，坏字节换成 U+FFFD 并计数
    private static func lenientGB18030(_ data: Data) -> (text: String, bad: Int) {
        let bytes = [UInt8](data)
        var good = [UInt8]()
        good.reserveCapacity(bytes.count)
        var bad = 0
        var index = 0
        let replacement: [UInt8] = [0x84, 0x31, 0xA4, 0x37] // U+FFFD 的 GB18030 编码
        while index < bytes.count {
            let b0 = bytes[index]
            if b0 < 0x80 {
                good.append(b0)
                index += 1
                continue
            }
            if (0x81...0xFE).contains(b0), index + 1 < bytes.count {
                let b1 = bytes[index + 1]
                if (0x40...0xFE).contains(b1), b1 != 0x7F {
                    good.append(b0); good.append(b1)
                    index += 2
                    continue
                }
                if (0x30...0x39).contains(b1), index + 3 < bytes.count,
                   (0x81...0xFE).contains(bytes[index + 2]), (0x30...0x39).contains(bytes[index + 3]) {
                    good.append(contentsOf: bytes[index...(index + 3)])
                    index += 4
                    continue
                }
            }
            good.append(contentsOf: replacement)
            bad += 1
            index += 1
        }
        let text = String(data: Data(good), encoding: gb18030) ?? String(decoding: good.filter { $0 < 0x80 }, as: UTF8.self)
        return (text, bad)
    }
}

enum TextNormalizer {
    static func normalize(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
    }
}
