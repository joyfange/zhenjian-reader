import Foundation
import Compression

enum ZipError: LocalizedError {
    case notZip
    case corrupted(String)
    case unsupportedMethod(UInt16)

    var errorDescription: String? {
        switch self {
        case .notZip: return "不是有效的压缩文件"
        case .corrupted(let name): return "文件损坏：\(name)"
        case .unsupportedMethod(let method): return "不支持的压缩方式 \(method)"
        }
    }
}

/// 只读 ZIP 解析（EPUB 用）：读取中央目录，支持存储与 Deflate
struct ZipArchive {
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
        guard offset + 30 <= data.count, ZipArchive.u32(data, offset) == 0x04034b50 else {
            throw ZipError.corrupted(entry.name)
        }
        let nameLength = ZipArchive.u16(data, offset + 26)
        let extraLength = ZipArchive.u16(data, offset + 28)
        let start = offset + 30 + nameLength + extraLength
        let end = start + entry.compressedSize
        guard start <= end, end <= data.count else { throw ZipError.corrupted(entry.name) }
        let compressed = data.subdata(in: start..<end)
        switch entry.method {
        case 0:
            return compressed
        case 8:
            guard let output = ZipArchive.inflate(compressed, expectedSize: entry.uncompressedSize) else {
                throw ZipError.corrupted(entry.name)
            }
            return output
        default:
            throw ZipError.unsupportedMethod(entry.method)
        }
    }

    /// 解压全部文件到目录，拒绝越界路径
    func extractAll(to directory: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        for entry in entries where !entry.isDirectory {
            guard let relative = ZipArchive.safeRelativePath(entry.name) else { continue }
            let target = directory.appending(path: relative)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            let content = try extract(entry)
            try content.write(to: target, options: .atomic)
        }
    }

    static func safeRelativePath(_ name: String) -> String? {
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

        let count = u16(data, eocd + 10)
        let directoryOffset = Int(u32(data, eocd + 16))
        guard directoryOffset < data.count else { throw ZipError.notZip }

        var entries: [Entry] = []
        entries.reserveCapacity(count)
        var cursor = directoryOffset
        for _ in 0..<count {
            guard cursor + 46 <= data.count, u32(data, cursor) == 0x02014b50 else { break }
            let flags = u16(data, cursor + 8)
            let method = UInt16(u16(data, cursor + 10))
            let compressedSize = Int(u32(data, cursor + 20))
            let uncompressedSize = Int(u32(data, cursor + 24))
            let nameLength = u16(data, cursor + 28)
            let extraLength = u16(data, cursor + 30)
            let commentLength = u16(data, cursor + 32)
            let localOffset = Int(u32(data, cursor + 42))
            let nameStart = cursor + 46
            guard nameStart + nameLength <= data.count else { break }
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
