import Foundation
import Compression

enum ZipError: LocalizedError {
    case notZip
    case corrupted(String)
    case unsupportedMethod(UInt16)
    case tooLarge(String)

    var errorDescription: String? {
        switch self {
        case .notZip: return "不是有效的压缩文件"
        case .corrupted(let name): return "文件损坏：\(name)"
        case .unsupportedMethod(let method): return "不支持的压缩方式 \(method)"
        case .tooLarge(let name): return "压缩包里的文件过大、过多或压缩比异常，已停止解压：\(name)"
        }
    }
}

/// 只读 ZIP 解析（EPUB 用）：读取中央目录，支持存储与 Deflate
///
/// v0.61.1 防护（压缩炸弹、路径穿越）：
/// · 条目数上限 maxEntries；
/// · 单个 Deflate 条目解压后上限 maxEntrySize，且压缩比（解压后 / 压缩后）超过 maxRatio 的大文件拒绝——
///   以前按条目头里写的「解压后大小」直接分配内存，一个写着几 GB 的条目就能让 App 内存耗尽闪退；
/// · 全部解压（extractAll）时累计大小上限 maxTotalSize；
/// · 路径里有 ..、NUL 的条目跳过（safeRelativePath），绝对路径按相对路径放进目标目录。
struct ZipArchive {
    static let maxEntries = 50_000
    static let maxEntrySize = 512 * 1024 * 1024
    static let maxRatio = 200
    static let maxTotalSize = 4 * 1024 * 1024 * 1024

    struct Entry {
        let name: String
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
        var isDirectory: Bool { name.hasSuffix("/") }
    }

    private let data: Data
    let entries: [Entry]

    init(url: URL) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        self.data = data
        self.entries = try ZipArchive.readCentralDirectory(data)
    }

    func entry(named name: String) -> Entry? {
        if let exact = entries.first(where: { $0.name == name }) { return exact }
        let lower = name.lowercased()
        return entries.first(where: { $0.name.lowercased() == lower })
    }

    func extract(_ entry: Entry) throws -> Data {
        let offset = entry.localHeaderOffset
        // 偏移、大小都来自文件里写的数，先比较再相加，防止被改大的数相加溢出闪退（v0.61.1）
        guard offset >= 0, data.count >= 30, offset <= data.count - 30, ZipArchive.u32(data, offset) == 0x04034b50 else {
            throw ZipError.corrupted(entry.name)
        }
        let nameLength = ZipArchive.u16(data, offset + 26)
        let extraLength = ZipArchive.u16(data, offset + 28)
        let start = offset + 30 + nameLength + extraLength
        guard entry.compressedSize >= 0, start <= data.count, entry.compressedSize <= data.count - start else {
            throw ZipError.corrupted(entry.name)
        }
        let end = start + entry.compressedSize
        switch entry.method {
        case 0:
            return data.subdata(in: start..<end)
        case 8:
            try ZipArchive.checkInflateLimits(entry)
            let compressed = data.subdata(in: start..<end)
            guard let output = ZipArchive.inflate(compressed, expectedSize: entry.uncompressedSize) else {
                throw ZipError.corrupted(entry.name)
            }
            return output
        default:
            throw ZipError.unsupportedMethod(entry.method)
        }
    }

    /// 这个条目解压后占多大（存储方式按实际数据长度）
    static func outputSize(_ entry: Entry) -> Int {
        entry.method == 0 ? entry.compressedSize : entry.uncompressedSize
    }

    /// Deflate 条目解压前的检查：大小、压缩比
    static func checkInflateLimits(_ entry: Entry) throws {
        let size = entry.uncompressedSize
        guard size >= 0, size <= maxEntrySize else { throw ZipError.tooLarge(entry.name) }
        // 1 MB 以下的小文件不看压缩比（空白很多的小 XML 压缩比本来就高）
        if size > 1024 * 1024 {
            guard entry.compressedSize > 0, size / entry.compressedSize <= maxRatio else { throw ZipError.tooLarge(entry.name) }
        }
    }

    /// 解压全部文件到目录，拒绝越界路径；累计大小超过上限时停止
    func extractAll(to directory: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        var total = 0
        for entry in entries where !entry.isDirectory {
            guard let relative = ZipArchive.safeRelativePath(entry.name) else { continue }
            total += max(ZipArchive.outputSize(entry), 0)
            guard total <= ZipArchive.maxTotalSize else { throw ZipError.tooLarge(entry.name) }
            let target = directory.appending(path: relative)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            let content = try extract(entry)
            try content.write(to: target, options: .atomic)
        }
    }

    static func safeRelativePath(_ name: String) -> String? {
        guard !name.contains("\u{0}") else { return nil }
        var parts: [String] = []
        for component in name.replacingOccurrences(of: "\\", with: "/").split(separator: "/") {
            if component == "." || component.isEmpty { continue }
            if component == ".." { return nil }
            parts.append(String(component))
        }
        return parts.isEmpty ? nil : parts.joined(separator: "/")
    }

    // MARK: - Parsing

    private static func readCentralDirectory(_ data: Data) throws -> [Entry] {
        guard data.count >= 22 else { throw ZipError.notZip }
        var eocd = -1
        let lowerBound = max(0, data.count - 65_557)
        var index = data.count - 22
        while index >= lowerBound {
            if u32(data, index) == 0x06054b50 { eocd = index; break }
            index -= 1
        }
        guard eocd >= 0 else { throw ZipError.notZip }

        var count = u16(data, eocd + 10)
        var directoryOffset = Int(u32(data, eocd + 16))
        // ZIP64：条目数或目录偏移溢出时读取 ZIP64 结束记录
        if (count == 0xFFFF || directoryOffset == 0xFFFF_FFFF), eocd >= 20, u32(data, eocd - 20) == 0x07064b50 {
            let zip64Offset = Int(clamping: u64(data, eocd - 20 + 8))
            if zip64Offset >= 0, data.count >= 56, zip64Offset <= data.count - 56, u32(data, zip64Offset) == 0x06064b50 {
                count = Int(clamping: u64(data, zip64Offset + 32))
                directoryOffset = Int(clamping: u64(data, zip64Offset + 48))
            }
        }
        guard directoryOffset >= 0, directoryOffset < data.count, count > 0 else { throw ZipError.notZip }
        guard count <= maxEntries else { throw ZipError.tooLarge("\(count) 个文件") }

        var entries: [Entry] = []
        entries.reserveCapacity(min(count, 20_000))
        var cursor = directoryOffset
        for _ in 0..<count {
            guard cursor + 46 <= data.count, u32(data, cursor) == 0x02014b50 else { break }
            let flags = u16(data, cursor + 8)
            let method = UInt16(u16(data, cursor + 10))
            var compressedSize = Int(u32(data, cursor + 20))
            var uncompressedSize = Int(u32(data, cursor + 24))
            let nameLength = u16(data, cursor + 28)
            let extraLength = u16(data, cursor + 30)
            let commentLength = u16(data, cursor + 32)
            var localOffset = Int(u32(data, cursor + 42))
            let nameStart = cursor + 46
            guard nameStart + nameLength + extraLength <= data.count else { break }
            if uncompressedSize == 0xFFFF_FFFF || compressedSize == 0xFFFF_FFFF || localOffset == 0xFFFF_FFFF {
                var extra = nameStart + nameLength
                let extraEnd = extra + extraLength
                while extra + 4 <= extraEnd {
                    let headerID = u16(data, extra)
                    let size = u16(data, extra + 2)
                    if headerID == 0x0001 {
                        var field = extra + 4
                        let fieldEnd = min(field + size, extraEnd)
                        if uncompressedSize == 0xFFFF_FFFF, field + 8 <= fieldEnd {
                            uncompressedSize = Int(clamping: u64(data, field)); field += 8
                        }
                        if compressedSize == 0xFFFF_FFFF, field + 8 <= fieldEnd {
                            compressedSize = Int(clamping: u64(data, field)); field += 8
                        }
                        if localOffset == 0xFFFF_FFFF, field + 8 <= fieldEnd {
                            localOffset = Int(clamping: u64(data, field))
                        }
                        break
                    }
                    extra += 4 + size
                }
            }
            let nameData = data.subdata(in: nameStart..<(nameStart + nameLength))
            let name: String
            if flags & 0x0800 != 0 {
                name = String(decoding: nameData, as: UTF8.self)
            } else {
                name = String(data: nameData, encoding: .utf8)
                    ?? String(data: nameData, encoding: TextEncodingDetector.gb18030)
                    ?? String(decoding: nameData, as: UTF8.self)
            }
            entries.append(Entry(name: name, method: method, compressedSize: compressedSize,
                                 uncompressedSize: uncompressedSize, localHeaderOffset: localOffset))
            cursor = nameStart + nameLength + extraLength + commentLength
        }
        guard !entries.isEmpty else { throw ZipError.notZip }
        return entries
    }

    static func u16(_ data: Data, _ offset: Int) -> Int {
        let base = data.startIndex + offset
        return Int(data[base]) | (Int(data[base + 1]) << 8)
    }

    static func u32(_ data: Data, _ offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        return UInt32(data[base]) | (UInt32(data[base + 1]) << 8) | (UInt32(data[base + 2]) << 16) | (UInt32(data[base + 3]) << 24)
    }

    static func u64(_ data: Data, _ offset: Int) -> UInt64 {
        UInt64(u32(data, offset)) | (UInt64(u32(data, offset + 4)) << 32)
    }

    static func inflate(_ input: Data, expectedSize: Int) -> Data? {
        if expectedSize == 0 { return Data() }
        guard !input.isEmpty else { return nil }
        var output = Data(count: expectedSize)
        let written: Int = output.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            input.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                guard let dstBase = dst.bindMemory(to: UInt8.self).baseAddress,
                      let srcBase = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(dstBase, expectedSize, srcBase, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        return written == expectedSize ? output : output.prefix(written)
    }
}
