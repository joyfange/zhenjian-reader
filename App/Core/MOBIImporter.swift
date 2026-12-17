import Foundation

/// MOBI / AZW / AZW3（KF8）导入：读 PalmDB 记录，解压 PalmDOC 正文，
/// KF8 按骨架与片段索引拼回每个 HTML 文件，旧版 MOBI 按分页标记切章；
/// 输出 XHTML 章节与图片，交给 EPUB 排版引擎显示。不支持 DRM 与 HUFF/CDIC 压缩。
enum MOBIImportError: LocalizedError {
    case notMOBI
    case encrypted
    case compression
    case corrupt

    var errorDescription: String? {
        switch self {
        case .notMOBI: return "不是有效的 MOBI / AZW3 文件"
        case .encrypted: return "这本书有 DRM 加密，无法打开"
        case .compression: return "这本书使用了暂不支持的压缩方式（HUFF/CDIC）"
        case .corrupt: return "MOBI 文件已损坏"
        }
    }
}

// MARK: - 字节读取

private struct Bytes {
    let data: [UInt8]

    init(_ data: Data) { self.data = [UInt8](data) }
    init(_ array: [UInt8]) { data = array }

    var count: Int { data.count }

    func u8(_ offset: Int) throws -> Int {
        guard offset >= 0, offset < data.count else { throw MOBIImportError.corrupt }
        return Int(data[offset])
    }

    func u16(_ offset: Int) throws -> Int {
        guard offset >= 0, offset + 2 <= data.count else { throw MOBIImportError.corrupt }
        return Int(data[offset]) << 8 | Int(data[offset + 1])
    }

    func u32(_ offset: Int) throws -> Int {
        guard offset >= 0, offset + 4 <= data.count else { throw MOBIImportError.corrupt }
        return Int(data[offset]) << 24 | Int(data[offset + 1]) << 16 | Int(data[offset + 2]) << 8 | Int(data[offset + 3])
    }

    func slice(_ offset: Int, _ length: Int) throws -> [UInt8] {
        guard offset >= 0, length >= 0, offset + length <= data.count else { throw MOBIImportError.corrupt }
        return Array(data[offset..<(offset + length)])
    }

    func magic(_ offset: Int) -> String {
        guard offset >= 0, offset + 4 <= data.count else { return "" }
        return String(decoding: data[offset..<(offset + 4)], as: UTF8.self)
    }
}

private enum TextCoding {
    case utf8
    case cp1252

    func decode(_ bytes: [UInt8]) -> String {
        switch self {
        case .utf8:
            return String(decoding: bytes, as: UTF8.self)
        case .cp1252:
            return String(data: Data(bytes), encoding: .windowsCP1252) ?? String(decoding: bytes, as: UTF8.self)
        }
    }
}

// MARK: - 文件结构

private struct MOBIHeader {
    let compression: Int
    let textRecordCount: Int
    let encryption: Int
    let headerLength: Int
    let coding: TextCoding
    let version: Int
    let fullName: String
    let resourceStart: Int
    let extraFlags: Int
    let ncxIndex: Int
    let fdstIndex: Int
    let fdstCount: Int
    let fragmentIndex: Int
    let skeletonIndex: Int
    let exth: [Int: [[UInt8]]]

    static let null = 0xFFFF_FFFF

    init(_ record: Bytes) throws {
        compression = try record.u16(0)
        textRecordCount = try record.u16(8)
        encryption = try record.u16(12)
        guard record.magic(16) == "MOBI" else { throw MOBIImportError.notMOBI }
        headerLength = try record.u32(20)
        coding = try record.u32(28) == 65001 ? .utf8 : .cp1252
        version = try record.u32(36)
        let titleOffset = try record.u32(0x54)
        let titleLength = try record.u32(0x58)
        if let bytes = try? record.slice(titleOffset, titleLength) {
            fullName = coding.decode(bytes)
        } else {
            fullName = ""
        }
        resourceStart = try record.u32(0x6C)
        extraFlags = (0xE4...500).contains(headerLength) ? try record.u16(0xF2) : 0
        ncxIndex = headerLength >= 0xE8 ? try record.u32(0xF4) : Self.null
        if version == 8, headerLength >= 0xF8 {
            let count = try record.u32(0xC4)
            fdstCount = count
            fdstIndex = count > 1 ? try record.u32(0xC0) : Self.null
            fragmentIndex = try record.u32(0xF8)
            skeletonIndex = try record.u32(0xFC)
        } else {
            fdstCount = 0
            fdstIndex = Self.null
            fragmentIndex = Self.null
            skeletonIndex = Self.null
        }
        var values: [Int: [[UInt8]]] = [:]
        if try record.u32(0x80) & 0x40 != 0 {
            let start = 16 + headerLength
            if record.magic(start) == "EXTH" {
                let count = try record.u32(start + 8)
                var position = start + 12
                for _ in 0..<count {
                    let type = try record.u32(position)
                    let length = try record.u32(position + 4)
                    guard length >= 8 else { break }
                    values[type, default: []].append(try record.slice(position + 8, length - 8))
                    position += length
                }
            }
        }
        exth = values
    }

    var isKF8: Bool { version == 8 && skeletonIndex != Self.null && fragmentIndex != Self.null }

    func string(_ type: Int) -> String? {
        exth[type]?.first.map { coding.decode($0) }?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func number(_ type: Int) -> Int? {
        guard let bytes = exth[type]?.first, bytes.count == 4 else { return nil }
        let value = bytes.reduce(0) { $0 << 8 | Int($1) }
        return value == Self.null ? nil : value
    }
}

private struct PalmFile {
    let data: Bytes
    let starts: [Int]
    /// 正在读的那一部分的第一个记录（KF8 合体文件是边界之后那部分）
    let partStart: Int
    let header: MOBIHeader
    /// 图片等资源的第一个记录（取记录 0 的值，合体文件两部分共用）
    let resourceStart: Int
    let firstHeader: MOBIHeader

    init(_ raw: Data) throws {
        let data = Bytes(raw)
        guard data.count > 78, String(decoding: data.data[60..<68], as: UTF8.self).uppercased() == "BOOKMOBI" else {
            throw MOBIImportError.notMOBI
        }
        let count = try data.u16(76)
        var starts: [Int] = []
        for index in 0..<count { starts.append(try data.u32(78 + index * 8)) }
        self.data = data
        self.starts = starts
        let first = try MOBIHeader(Bytes(Self.record(0, data: data, starts: starts)))
        guard first.encryption == 0 else { throw MOBIImportError.encrypted }
        firstHeader = first
        resourceStart = first.resourceStart
        if first.isKF8 {
            partStart = 0
            header = first
        } else if let boundary = first.number(121), boundary > 0, boundary < starts.count,
                  let marker = try? Self.record(boundary - 1, data: data, starts: starts),
                  marker.count >= 8, String(decoding: marker[0..<8], as: UTF8.self) == "BOUNDARY",
                  let part = try? MOBIHeader(Bytes(Self.record(boundary, data: data, starts: starts))), part.isKF8 {
            guard part.encryption == 0 else { throw MOBIImportError.encrypted }
            partStart = boundary
            header = part
        } else {
            partStart = 0
            header = first
        }
        guard header.compression == 1 || header.compression == 2 else { throw MOBIImportError.compression }
    }

    private static func record(_ index: Int, data: Bytes, starts: [Int]) throws -> [UInt8] {
        guard index >= 0, index < starts.count else { throw MOBIImportError.corrupt }
        let start = starts[index]
        let end = index + 1 < starts.count ? starts[index + 1] : data.count
        guard start <= end, end <= data.count else { throw MOBIImportError.corrupt }
        return Array(data.data[start..<end])
    }

    func record(_ index: Int) throws -> [UInt8] { try Self.record(index, data: data, starts: starts) }
    func partRecord(_ index: Int) throws -> [UInt8] { try record(partStart + index) }
    var recordCount: Int { starts.count }

    /// 全部正文（解压、去掉记录尾部附加数据后拼接）
    func text() throws -> [UInt8] {
        var output: [UInt8] = []
        for index in 0..<header.textRecordCount {
            let raw = try record(partStart + 1 + index)
            let stripped = try Self.stripTrailing(raw, flags: header.extraFlags)
            output.append(contentsOf: header.compression == 2 ? try Self.palmDOC(stripped) : stripped)
        }
        return output
    }

    /// 资源记录（kindle:embed 与 recindex 都从 1 开始）
    func resource(_ number: Int) -> [UInt8]? {
        let index = resourceStart + number - 1
        guard number >= 1, index < recordCount else { return nil }
        return try? record(index)
    }

    private static func stripTrailing(_ record: [UInt8], flags: Int) throws -> [UInt8] {
        guard flags != 0 else { return record }
        var trailing = 0
        var remaining = flags >> 1
        while remaining != 0 {
            if remaining & 1 == 1 {
                // 从末尾往前读的变长整数，最高位置 1 的字节是开头
                var value = 0
                var shift = 0
                var position = record.count - trailing
                while true {
                    guard position > 0 else { throw MOBIImportError.corrupt }
                    position -= 1
                    let byte = Int(record[position])
                    value |= (byte & 0x7F) << shift
                    shift += 7
                    if byte & 0x80 != 0 || shift >= 28 { break }
                }
                trailing += value
            }
            remaining >>= 1
        }
        if flags & 1 == 1 {
            guard trailing < record.count else { throw MOBIImportError.corrupt }
            trailing += Int(record[record.count - trailing - 1] & 0x03) + 1
        }
        guard trailing <= record.count else { throw MOBIImportError.corrupt }
        return Array(record[0..<(record.count - trailing)])
    }

    /// PalmDOC（LZ77 变体）解压
    private static func palmDOC(_ input: [UInt8]) throws -> [UInt8] {
        var output: [UInt8] = []
        output.reserveCapacity(input.count * 2)
        var index = 0
        while index < input.count {
            let byte = input[index]
            index += 1
            switch byte {
            case 0x01...0x08:
                let end = index + Int(byte)
                guard end <= input.count else { throw MOBIImportError.corrupt }
                output.append(contentsOf: input[index..<end])
                index = end
            case 0x80...0xBF:
                guard index < input.count else { throw MOBIImportError.corrupt }
                let pair = Int(byte) << 8 | Int(input[index])
                index += 1
                let distance = (pair & 0x3FFF) >> 3
                let length = (pair & 0x07) + 3
                guard distance > 0, distance <= output.count else { throw MOBIImportError.corrupt }
                for _ in 0..<length { output.append(output[output.count - distance]) }
            case 0xC0...0xFF:
                output.append(0x20)
                output.append(byte ^ 0x80)
            default:
                output.append(byte)
            }
        }
        return output
    }
}

// MARK: - INDX 索引

private struct IndexTable {
    struct Entry {
        var name: String
        var tags: [Int: [Int]]
    }

    var entries: [Entry] = []
    var strings: [Int: String] = [:]

    init(_ file: PalmFile, record index: Int) throws {
        let header = Bytes(try file.partRecord(index))
        guard header.magic(0) == "INDX" else { throw MOBIImportError.corrupt }
        let headerLength = try header.u32(4)
        let recordCount = try header.u32(24)
        let coding: TextCoding = try header.u32(28) == 65001 ? .utf8 : .cp1252
        let stringRecords = try header.u32(52)
        guard header.magic(headerLength) == "TAGX" else { throw MOBIImportError.corrupt }
        let tagxLength = try header.u32(headerLength + 4)
        let controlBytes = try header.u32(headerLength + 8)
        guard tagxLength >= 12 else { throw MOBIImportError.corrupt }
        var table: [(tag: Int, perEntry: Int, mask: Int, end: Bool)] = []
        var offset = headerLength + 12
        while offset < headerLength + tagxLength {
            table.append((try header.u8(offset), try header.u8(offset + 1), try header.u8(offset + 2),
                          try header.u8(offset + 3) & 1 == 1))
            offset += 4
        }

        for number in 0..<stringRecords {
            let record = Bytes(try file.partRecord(index + recordCount + 1 + number))
            let end = (record.data.lastIndex { $0 != 0 } ?? -1) + 1
            var position = 0
            while position < end {
                let start = position
                let length = try Self.varLength(record, &position)
                strings[number * 0x10000 + start] = coding.decode(try record.slice(position, length))
                position += length
            }
        }

        for number in 0..<recordCount {
            let record = Bytes(try file.partRecord(index + 1 + number))
            guard record.magic(0) == "INDX" else { throw MOBIImportError.corrupt }
            let idxt = try record.u32(20)
            let count = try record.u32(24)
            for entryNumber in 0..<count {
                let entryOffset = try record.u16(idxt + 4 + 2 * entryNumber)
                entries.append(try Self.entry(record, at: entryOffset, table: table, controlBytes: controlBytes))
            }
        }
    }

    private static func entry(_ record: Bytes, at offset: Int, table: [(tag: Int, perEntry: Int, mask: Int, end: Bool)],
                              controlBytes: Int) throws -> Entry {
        let nameLength = try record.u8(offset)
        let name = String(decoding: try record.slice(offset + 1, nameLength), as: UTF8.self)
        let controlStart = offset + 1 + nameLength
        var position = controlStart + controlBytes
        var counts: [(tag: Int, perEntry: Int, values: Int?, bytes: Int?)] = []
        var control = 0
        for definition in table {
            if definition.end {
                control += 1
                continue
            }
            let value = try record.u8(controlStart + control) & definition.mask
            if value == definition.mask {
                if definition.mask.nonzeroBitCount > 1 {
                    counts.append((definition.tag, definition.perEntry, nil, try varLength(record, &position)))
                } else {
                    counts.append((definition.tag, definition.perEntry, 1, nil))
                }
            } else {
                counts.append((definition.tag, definition.perEntry, value >> definition.mask.trailingZeroBitCount, nil))
            }
        }
        var tags: [Int: [Int]] = [:]
        for item in counts {
            var values: [Int] = []
            if let count = item.values {
                for _ in 0..<(count * item.perEntry) { values.append(try varLength(record, &position)) }
            } else if let byteCount = item.bytes {
                let end = position + byteCount
                while position < end { values.append(try varLength(record, &position)) }
            }
            if !values.isEmpty { tags[item.tag] = values }
        }
        return Entry(name: name, tags: tags)
    }

    private static func varLength(_ record: Bytes, _ position: inout Int) throws -> Int {
        var value = 0
        for _ in 0..<4 {
            let byte = try record.u8(position)
            position += 1
            value = value << 7 | (byte & 0x7F)
            if byte & 0x80 != 0 { break }
        }
        return value
    }
}

// MARK: - 导入

enum MOBIImporter {
    static let extensions: Set<String> = ["mobi", "azw", "azw3", "prc", "kf8"]

    static func prepare(at url: URL, fileTitle: String, fileAuthor: String) throws -> PreparedBook {
        let raw = try Data(contentsOf: url)
        let file = try PalmFile(raw)
        let id = UUID()
        let directory = BookStorage.contentDirectory(for: id)
        do {
            try FileManager.default.createDirectory(at: directory.appending(path: "images"), withIntermediateDirectories: true)
            let writer = ResourceWriter(file: file, directory: directory)
            let sections: [(title: String?, xhtml: String)]
            if file.header.isKF8 {
                sections = try kf8Sections(file, writer: writer, directory: directory)
            } else {
                sections = try mobi6Sections(file, writer: writer)
            }
            guard !sections.isEmpty else { throw BookImportError.empty }

            var chapters: [Chapter] = []
            for (index, section) in sections.enumerated() {
                let name = String(format: "mobi-%04d.xhtml", index + 1)
                try section.xhtml.write(to: directory.appending(path: name), atomically: true, encoding: .utf8)
                let title = section.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                chapters.append(Chapter(title: title.isEmpty ? "第 \(index + 1) 节" : title, start: 0, length: 0, href: name))
            }
            try BookStorage.saveChapters(chapters, for: id)

            var coverPath: String?
            if let offset = file.header.number(201) ?? file.firstHeader.number(201),
               let path = writer.image(offset + 1) {
                coverPath = id.uuidString + "/" + path
            }
            let header = file.header
            let title = header.string(503) ?? file.firstHeader.string(503) ?? header.fullName
            let author = (header.exth[100] ?? file.firstHeader.exth[100] ?? [])
                .map { header.coding.decode($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "、")
            return PreparedBook(id: id, title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fileTitle : title,
                                author: author.isEmpty ? fileAuthor : author, format: "mobi",
                                chapterCount: chapters.count, fileSize: raw.count, coverPath: coverPath)
        } catch {
            BookStorage.delete(id: id)
            throw error
        }
    }

    // MARK: 旧版 MOBI

    private static func mobi6Sections(_ file: PalmFile, writer: ResourceWriter) throws -> [(title: String?, xhtml: String)] {
        var html = file.header.coding.decode(try file.text())
        if let body = html.range(of: #"<body[^>]*>"#, options: [.regularExpression, .caseInsensitive]) {
            html = String(html[body.upperBound...])
        }
        if let end = html.range(of: "</body>", options: [.caseInsensitive, .backwards]) {
            html = String(html[..<end.lowerBound])
        }
        // 图片：recindex 是资源序号
        html = replace(#"<img\b([^>]*?)\brecindex\s*=\s*["']?0*(\d+)["']?([^>]*)>"#, in: html) { groups in
            guard let number = Int(groups[2]), let path = writer.image(number) else { return "" }
            return "<img src=\"\(path)\"\(groups[1])\(groups[3])>"
        }
        var chunks = html.components(separatedBy: "<mbp:pagebreak")
            .enumerated()
            .map { index, chunk -> String in
                // 第一段之后的每段开头是分页标记剩下的属性与 />，去掉
                guard index > 0, let close = chunk.firstIndex(of: ">") else { return chunk }
                return String(chunk[chunk.index(after: close)...])
            }
        chunks = chunks.filter { !plainText($0).isEmpty || $0.range(of: "<img", options: .caseInsensitive) != nil }
        if chunks.count <= 1, let only = chunks.first {
            chunks = splitAtHeadings(only)
        }
        return chunks.map { chunk in
            (firstHeading(chunk), wrap(body: HTMLToXHTML.convert(chunk), head: ""))
        }
    }

    // MARK: KF8（AZW3）

    private static func kf8Sections(_ file: PalmFile, writer: ResourceWriter,
                                    directory: URL) throws -> [(title: String?, xhtml: String)] {
        let header = file.header
        let text = try file.text()
        var flows: [Range<Int>] = [0..<text.count]
        if header.fdstIndex != MOBIHeader.null {
            let fdst = Bytes(try file.partRecord(header.fdstIndex))
            if fdst.magic(0) == "FDST" {
                var parsed: [Range<Int>] = []
                for index in 0..<(try fdst.u32(8)) {
                    let start = try fdst.u32(12 + index * 8)
                    let end = try fdst.u32(16 + index * 8)
                    guard start <= end, end <= text.count else { throw MOBIImportError.corrupt }
                    parsed.append(start..<end)
                }
                if !parsed.isEmpty { flows = parsed }
            }
        }

        struct Fragment { let insert: Int; let id: Int; let offset: Int; let length: Int }
        let fragments: [Fragment] = try IndexTable(file, record: header.fragmentIndex).entries.compactMap { entry in
            guard let insert = Int(entry.name), let id = entry.tags[4]?.first, let place = entry.tags[6], place.count >= 2 else {
                return nil
            }
            return Fragment(insert: insert, id: id, offset: place[0], length: place[1])
        }
        var next = 0
        var sections: [(bytes: [UInt8], fragmentIDs: [Int])] = []
        for entry in try IndexTable(file, record: header.skeletonIndex).entries {
            guard let count = entry.tags[1]?.first, let place = entry.tags[6], place.count >= 2,
                  next + count <= fragments.count else { throw MOBIImportError.corrupt }
            let parts = Array(fragments[next..<(next + count)])
            next += count
            guard !parts.isEmpty else { continue }
            let offset = place[0]
            let skeletonLength = place[1]
            let total = skeletonLength + parts.reduce(0) { $0 + $1.length }
            guard offset >= 0, offset + total <= flows[0].upperBound else { throw MOBIImportError.corrupt }
            var bytes = Array(text[offset..<(offset + skeletonLength)])
            for part in parts {
                let at = part.insert - offset
                let start = offset + skeletonLength + part.offset
                guard at >= 0, at <= bytes.count, start + part.length <= offset + total else { throw MOBIImportError.corrupt }
                bytes.insert(contentsOf: text[start..<(start + part.length)], at: at)
            }
            sections.append((bytes, parts.map(\.id)))
        }

        // 目录（NCX）：每个文件取指向它的第一条作为章名
        var titles: [Int: String] = [:]
        if header.ncxIndex != MOBIHeader.null, let ncx = try? IndexTable(file, record: header.ncxIndex) {
            var sectionOfFragment: [Int: Int] = [:]
            for (number, section) in sections.enumerated() {
                for id in section.fragmentIDs { sectionOfFragment[id] = number }
            }
            for entry in ncx.entries {
                guard let position = entry.tags[6], let fragment = position.first,
                      let number = sectionOfFragment[fragment], titles[number] == nil,
                      let stringOffset = entry.tags[3]?.first, let title = ncx.strings[stringOffset] else { continue }
                let clean = decodeEntities(title).trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { titles[number] = clean }
            }
        }

        // 样式流（kindle:flow:N?mime=text/css）写成文件
        var flowFiles: [Int: String] = [:]
        func flowFile(_ number: Int) -> String? {
            if let name = flowFiles[number] { return name }
            guard number >= 1, number < flows.count else { return nil }
            let name = String(format: "mobi-flow-%04d.css", number)
            var css = header.coding.decode(Array(text[flows[number]]))
            css = replace(#"kindle:embed:(\w+)(?:\?mime=[\w/+.-]+)?"#, in: css) { groups in
                Int(groups[1], radix: 32).flatMap { writer.image($0) } ?? ""
            }
            try? css.write(to: directory.appending(path: name), atomically: true, encoding: .utf8)
            flowFiles[number] = name
            return name
        }

        return sections.enumerated().map { number, section in
            var markup = header.coding.decode(section.bytes)
            markup = replace(#"kindle:flow:(\w+)\?mime=text/css"#, in: markup) { groups in
                Int(groups[1], radix: 32).flatMap(flowFile) ?? ""
            }
            markup = replace(#"kindle:embed:(\w+)(?:\?mime=[\w/+.-]+)?"#, in: markup) { groups in
                Int(groups[1], radix: 32).flatMap { writer.image($0) } ?? ""
            }
            // 书内跳转链接先去掉（章节由目录跳转）
            markup = replace(#"\s(?:xlink:)?href\s*=\s*(["'])kindle:pos:[^"']*\1"#, in: markup) { _ in "" }
            let head = HTMLToXHTML.headLinks(markup)
            var body = markup
            if let open = body.range(of: #"<body[^>]*>"#, options: [.regularExpression, .caseInsensitive]) {
                body = String(body[open.upperBound...])
            }
            if let close = body.range(of: "</body>", options: [.caseInsensitive, .backwards]) {
                body = String(body[..<close.lowerBound])
            }
            return (titles[number] ?? firstHeading(body), wrap(body: HTMLToXHTML.convert(body), head: head))
        }
    }

    // MARK: 工具

    private static func wrap(body: String, head: String) -> String {
        """
        <?xml version="1.0" encoding="utf-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml">
        <head><title></title>\(head)</head>
        <body>
        \(body)
        </body>
        </html>
        """
    }

    private static func splitAtHeadings(_ html: String) -> [String] {
        for tag in ["h1", "h2", "h3"] {
            let pattern = "<\(tag)\\b"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { continue }
            let ns = html as NSString
            let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
            guard matches.count >= 2 else { continue }
            var result: [String] = []
            var cursor = 0
            for match in matches {
                if match.range.location > cursor {
                    let piece = ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                    if !plainText(piece).isEmpty || piece.range(of: "<img", options: .caseInsensitive) != nil {
                        result.append(piece)
                    }
                }
                cursor = match.range.location
            }
            result.append(ns.substring(from: cursor))
            return result
        }
        return [html]
    }

    private static func firstHeading(_ html: String) -> String? {
        guard let range = html.range(of: #"<h[1-4]\b[^>]*>([\s\S]*?)</h[1-4]>"#, options: [.regularExpression, .caseInsensitive]) else {
            return nil
        }
        let text = plainText(String(html[range]))
        return text.isEmpty ? nil : String(text.prefix(40))
    }

    static func plainText(_ html: String) -> String {
        decodeEntities(html.replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression))
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}\u{A0}")))
    }

    static func decodeEntities(_ text: String) -> String {
        var result = text
        for (entity, value) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'")] {
            result = result.replacingOccurrences(of: entity, with: value)
        }
        result = replace(#"&#(x?)([0-9a-fA-F]+);"#, in: result) { groups in
            let value = groups[1].isEmpty ? Int(groups[2]) : Int(groups[2], radix: 16)
            return value.flatMap { UnicodeScalar($0) }.map { String(Character($0)) } ?? ""
        }
        return result.replacingOccurrences(of: "&amp;", with: "&")
    }

    /// 正则替换：闭包拿到各分组文字（0 为整个匹配），返回替换内容
    static func replace(_ pattern: String, in text: String, _ transform: ([String]) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        let ns = text as NSString
        var result = ""
        var cursor = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let groups = (0..<match.numberOfRanges).map { index -> String in
                let range = match.range(at: index)
                return range.location == NSNotFound ? "" : ns.substring(with: range)
            }
            result += transform(groups)
            cursor = NSMaxRange(match.range)
        }
        return result + ns.substring(from: cursor)
    }
}

/// 把用到的图片资源写进 images 目录（只写一次）
private final class ResourceWriter {
    let file: PalmFile
    let directory: URL
    private var written: [Int: String?] = [:]

    init(file: PalmFile, directory: URL) {
        self.file = file
        self.directory = directory
    }

    /// 返回相对书目录的路径；不是图片返回 nil
    func image(_ number: Int) -> String? {
        if let cached = written[number] { return cached }
        var path: String?
        if let data = file.resource(number), let ext = Self.imageExtension(data) {
            let name = String(format: "images/res%05d.%@", number, ext)
            if (try? Data(data).write(to: directory.appending(path: name))) != nil { path = name }
        }
        written[number] = path
        return path
    }

    private static func imageExtension(_ data: [UInt8]) -> String? {
        guard data.count > 8 else { return nil }
        if data[0] == 0xFF, data[1] == 0xD8 { return "jpg" }
        if data[0] == 0x89, data[1] == 0x50, data[2] == 0x4E, data[3] == 0x47 { return "png" }
        if data[0] == 0x47, data[1] == 0x49, data[2] == 0x46 { return "gif" }
        if data[0] == 0x42, data[1] == 0x4D { return "bmp" }
        if data.count > 12, data[8] == 0x57, data[9] == 0x45, data[10] == 0x42, data[11] == 0x50 { return "webp" }
        return nil
    }
}

// MARK: - HTML 转成合法 XHTML

/// MOBI 里的 HTML 常常不闭合标签、属性不加引号、混着 mbp: 私有标签。
/// 这里按 HTML 习惯补全：空元素自闭合、段落遇到块级元素自动结束、错配的结束标签忽略、结尾补齐，
/// 属性加引号，裸露的 & 和 < 转义。
enum HTMLToXHTML {
    private static let voids: Set<String> = ["br", "hr", "img", "meta", "link", "input", "area", "base", "col",
                                             "param", "source", "wbr", "basefont", "frame"]
    private static let blocks: Set<String> = ["p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "table",
                                              "blockquote", "pre", "section", "article", "figure", "dl", "hr"]
    private static let dropped: Set<String> = ["html", "head", "body", "script", "font", "o:p", "title"]

    private static let token = try? NSRegularExpression(
        pattern: #"<!--[\s\S]*?-->|<!\[CDATA\[[\s\S]*?\]\]>|<![^>]*>|<\?[^>]*>|<(/?)([A-Za-z][\w:.-]*)((?:\s+[^\s=/>]+(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+))?)*)\s*(/?)>"#)
    private static let attribute = try? NSRegularExpression(
        pattern: #"([^\s=/>]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?"#)
    private static let entity = try? NSRegularExpression(pattern: #"&(?!(?:[A-Za-z][A-Za-z0-9]*|#[0-9]+|#x[0-9A-Fa-f]+);)"#)

    /// head 里的样式表链接与 style 块，原样保留到新文件里
    static func headLinks(_ markup: String) -> String {
        guard let close = markup.range(of: "</head>", options: .caseInsensitive) else { return "" }
        let head = String(markup[..<close.lowerBound])
        var result = ""
        if let regex = try? NSRegularExpression(pattern: #"<link\b[^>]*>|<style\b[^>]*>[\s\S]*?</style>"#, options: .caseInsensitive) {
            let ns = head as NSString
            for match in regex.matches(in: head, range: NSRange(location: 0, length: ns.length)) {
                var piece = ns.substring(with: match.range)
                if piece.lowercased().hasPrefix("<link"), !piece.hasSuffix("/>") {
                    piece = String(piece.dropLast()) + "/>"
                }
                result += piece
            }
        }
        return result
    }

    static func convert(_ source: String) -> String {
        let html = source.replacingOccurrences(of: #"<(script|style)\b[^>]*>[\s\S]*?</\1>"#, with: "",
                                               options: [.regularExpression, .caseInsensitive])
        guard let token, let attribute else { return escapeText(html) }
        let ns = html as NSString
        var output = ""
        var stack: [String] = []
        var cursor = 0

        func closeUntil(_ name: String) {
            while let last = stack.popLast() {
                output += "</\(last)>"
                if last == name { break }
            }
        }

        for match in token.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            if match.range.location > cursor {
                output += escapeText(ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            }
            cursor = NSMaxRange(match.range)
            let nameRange = match.range(at: 2)
            // 注释、DOCTYPE、处理指令：丢掉；CDATA 保留
            guard nameRange.location != NSNotFound else {
                let raw = ns.substring(with: match.range)
                if raw.hasPrefix("<![CDATA[") { output += raw }
                continue
            }
            var name = ns.substring(with: nameRange).lowercased()
            let closing = match.range(at: 1).length > 0
            // 旧式 <center> 换成居中的 div
            var extra = ""
            if name == "center" {
                name = "div"
                extra = " style=\"text-align:center\""
            }
            if name.contains(":") && !name.hasPrefix("svg:") { continue }
            if dropped.contains(name) { continue }

            if closing {
                if stack.contains(name) { closeUntil(name) }
                continue
            }

            var attributes = extra
            var seen = Set<String>(extra.isEmpty ? [] : ["style"])
            let attributeRange = match.range(at: 3)
            if attributeRange.length > 0 {
                let source = ns.substring(with: attributeRange)
                let sourceNS = source as NSString
                for item in attribute.matches(in: source, range: NSRange(location: 0, length: sourceNS.length)) {
                    let key = sourceNS.substring(with: item.range(at: 1)).lowercased()
                    guard key.range(of: #"^[a-z_][\w.-]*(:[a-z_][\w.-]*)?$"#, options: .regularExpression) != nil,
                          !key.contains(":") || key == "xlink:href" || key == "xml:lang",
                          !key.hasPrefix("on"), seen.insert(key).inserted else { continue }
                    var value = key
                    for group in 2...4 where item.range(at: group).location != NSNotFound {
                        value = sourceNS.substring(with: item.range(at: group))
                        break
                    }
                    attributes += " \(key)=\"\(escapeAttribute(value))\""
                }
            }

            if blocks.contains(name), stack.contains("p") { closeUntil("p") }
            if name == "li", let last = stack.last, last == "li" { closeUntil("li") }

            let selfClosing = match.range(at: 4).length > 0
            if voids.contains(name) {
                output += "<\(name)\(attributes)/>"
            } else if selfClosing {
                output += "<\(name)\(attributes)></\(name)>"
            } else {
                output += "<\(name)\(attributes)>"
                stack.append(name)
            }
        }
        if cursor < ns.length { output += escapeText(ns.substring(from: cursor)) }
        while let last = stack.popLast() { output += "</\(last)>" }
        return output
    }

    private static func escapeText(_ text: String) -> String {
        var result = text.replacingOccurrences(of: "<", with: "&lt;")
        if let entity {
            result = entity.stringByReplacingMatches(in: result, range: NSRange(location: 0, length: (result as NSString).length),
                                                     withTemplate: "&amp;")
        }
        return result
    }

    private static func escapeAttribute(_ value: String) -> String {
        escapeText(value).replacingOccurrences(of: "\"", with: "&quot;")
    }
}
