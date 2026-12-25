import Foundation
import SwiftData

// v0.62.0 书架改版用到的计算：字数统计与后台补算、个人阅读速度与预计剩余时间、导入时的系列检测

// MARK: - 字数

/// 正文字数：不算空白和换行。TXT 数整个正文；EPUB / MOBI / Markdown 数每个章节文件去掉标签后的文字；PDF、漫画没有字数
enum BookWordCounter {
    static func count(id: UUID, format: String) -> Int {
        if format == "pdf" || format == "cbz" { return -1 }
        let manager = FileManager.default
        let textURL = BookStorage.textURL(for: id)
        if manager.fileExists(atPath: textURL.path) {
            guard let text = try? String(contentsOf: textURL, encoding: .utf8) else { return -1 }
            let total = visibleCount(text)
            return total > 0 ? total : -1
        }
        let root = BookStorage.contentDirectory(for: id)
        guard manager.fileExists(atPath: root.path) else { return -1 }
        var seen = Set<String>()
        var total = 0
        for chapter in BookStorage.loadChapters(for: id) {
            guard let href = chapter.href else { continue }
            let path = String(href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
            guard !path.isEmpty, seen.insert(path).inserted else { continue }
            var url = root.appending(path: path)
            if !manager.fileExists(atPath: url.path), let decoded = path.removingPercentEncoding {
                url = root.appending(path: decoded)
            }
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { continue }
            total += visibleCount(stripMarkup(String(decoding: data, as: UTF8.self)))
        }
        return total > 0 ? total : -1
    }

    static func visibleCount(_ text: String) -> Int {
        var count = 0
        let blanks = CharacterSet.whitespacesAndNewlines
        for scalar in text.unicodeScalars where !blanks.contains(scalar) { count += 1 }
        return count
    }

    private static func stripMarkup(_ html: String) -> String {
        var text = html
        for pattern in ["(?is)<head\\b.*?</head>", "(?is)<script\\b.*?</script>", "(?is)<style\\b.*?</style>",
                        "(?s)<!--.*?-->", "<[^>]*>", "&[A-Za-z]+;|&#[0-9]+;|&#x[0-9A-Fa-f]+;"] {
            // 实体（&amp; &#20013; 等）算一个字，标签不算
            let replacement = pattern.hasPrefix("&") ? "x" : " "
            text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return text
    }

    /// 字数显示：12.3 万字 / 8,500 字
    static func label(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        if count >= 10_000 { return String(format: "%.1f 万字", Double(count) / 10_000) }
        return "\(count) 字"
    }
}

/// 存量书的字数在后台一本一本补算（不卡界面：计算在后台线程，攒 20 本回主线程写一次）
@MainActor
enum WordCountBackfill {
    private static var running = false

    static func run(context: ModelContext) {
        guard !running else { return }
        let descriptor = FetchDescriptor<Book>(predicate: #Predicate<Book> { $0.wordCount == 0 })
        let pending = ((try? context.fetch(descriptor)) ?? []).map { ($0.id, $0.format) }
        guard !pending.isEmpty else { return }
        running = true
        Task { @MainActor in
            var changed = 0
            var results: [UUID: Int] = [:]
            // 算好的字数攒一批再写（每写一次书架都会重排一次，一本一本写会让滚动时频繁重画）
            func flush() {
                guard !results.isEmpty else { return }
                for (id, count) in results {
                    // 算的时候书可能已经删掉：按 id 重新取，取不到就跳过
                    let lookup = FetchDescriptor<Book>(predicate: #Predicate<Book> { $0.id == id })
                    if let book = try? context.fetch(lookup).first, book.wordCount == 0 {
                        book.wordCount = count
                        changed += 1
                    }
                }
                results.removeAll()
                try? context.save()
            }
            for (id, format) in pending {
                let count = await Task.detached(priority: .utility) { BookWordCounter.count(id: id, format: format) }.value
                results[id] = count
                if results.count >= 20 { flush() }
                await Task.yield()
            }
            flush()
            running = false
            // 补算期间又导入了书：再跑一轮
            let again = FetchDescriptor<Book>(predicate: #Predicate<Book> { $0.wordCount == 0 })
            if changed > 0, let rest = try? context.fetchCount(again), rest > 0 { run(context: context) }
        }
    }
}

// MARK: - 预计剩余

/// 个人阅读速度：用读过的书「读到的字数 ÷ 阅读时长」估算；样本不足（累计不到 30 分钟）时按每分钟 400 字
@MainActor
enum ReadingPace {
    static let defaultCharsPerMinute = 400.0

    static func charsPerMinute(books: [Book], stats: ReadingStatsStore = .shared) -> Double {
        let perBook = stats.perBook()
        var chars = 0.0
        var seconds = 0.0
        for book in books where book.wordCount > 0 && book.progress > 0.01 {
            guard let read = perBook[book.id]?.read, read >= 300 else { continue }
            chars += Double(book.wordCount) * min(book.progress, 1)
            seconds += Double(read)
        }
        guard seconds >= 1800, chars > 0 else { return defaultCharsPerMinute }
        let value = chars / (seconds / 60)
        return value.isFinite ? min(max(value, 100), 3000) : defaultCharsPerMinute
    }

    /// 这本书还要读多少分钟；没有字数或已读完时为 nil
    static func remainingMinutes(for book: Book, charsPerMinute: Double) -> Double? {
        guard book.wordCount > 0, book.effectiveStatus != .finished, charsPerMinute > 0 else { return nil }
        let left = Double(book.wordCount) * (1 - min(max(book.progress, 0), 1))
        guard left > 0 else { return nil }
        return left / charsPerMinute
    }

    /// 「还需约 3.5 小时」；没有字数或已读完时为 nil
    static func remaining(for book: Book, charsPerMinute: Double) -> String? {
        remainingMinutes(for: book, charsPerMinute: charsPerMinute).map { label(minutes: $0) }
    }

    static func label(minutes: Double) -> String {
        if minutes < 1 { return "还需不到 1 分钟" }
        if minutes < 60 { return "还需约 \(Int(minutes.rounded())) 分钟" }
        let hours = minutes / 60
        if hours < 10 { return String(format: "还需约 %.1f 小时", hours) }
        return "还需约 \(Int(hours.rounded())) 小时"
    }
}

// MARK: - 系列检测

/// 按书名找同一系列：「斗破苍穹 第三卷」「三体2：黑暗森林」「某书（上）」「Book 3」……
/// 去掉卷号后的书名相同、作者相同的算一组。只用来提示，不自动合并
enum SeriesDetector {
    struct Parsed {
        let base: String
        let volume: Int?
    }

    /// v0.64.0：卷号前面加了两种「章」的写法——章节区间（「第1-100章」「1-50章」「第一百零一章-第二百章」）和单章（「第3章」）。
    /// 以前没有这两种：「某书第1-100章」被拆成「某书第」+ 卷 1，「某书 第1章」整个书名当系列名，
    /// 合并后书架系列格的标题就成了「…第1章」这样的章节号（规格第 4 条说的「系列格显示第几章」）。
    /// 区间按起始章号排序；数字最多 5 位，中文数字到千
    private static let chapterNumber = "[0-9０-９]{1,5}|[零〇一二两三四五六七八九十百千]+"
    private static let regex: NSRegularExpression? = try? NSRegularExpression(pattern:
        "^(.+?)[\\s_\\-·:：,，]*[（(\\[【〔]?\\s*(?:"
        + "第?\\s*(" + chapterNumber + ")\\s*[章回节话]?\\s*[-－~～至到—]+\\s*第?\\s*(?:" + chapterNumber + ")\\s*[章回节话]"
        + "|第\\s*(" + chapterNumber + ")\\s*[章回节话]"
        + "|第\\s*([0-9０-９零〇一二两三四五六七八九十百]+)\\s*[卷部册集季篇辑]"
        + "|(?:vol|Vol|VOL|Volume|volume)\\.?\\s*([0-9]{1,3})|([0-9０-９]{1,3})|([上中下])\\s*[卷部册]?)\\s*[)）\\]】〕]?"
        + "(?:\\s*[:：·\\-—_ ，,]\\s*.*)?$")

    /// v0.63.x 及以前的写法（只用来认出旧版自动起的系列名，见 legacyDefaultBase）
    private static let legacyRegex: NSRegularExpression? = try? NSRegularExpression(pattern:
        "^(.+?)[\\s_\\-·:：,，]*[（(\\[【〔]?\\s*(?:第\\s*([0-9０-９零〇一二两三四五六七八九十百]+)\\s*[卷部册集季篇辑]"
        + "|(?:vol|Vol|VOL|Volume|volume)\\.?\\s*([0-9]{1,3})|([0-9０-９]{1,3})|([上中下])\\s*[卷部册]?)\\s*[)）\\]】〕]?"
        + "(?:\\s*[:：·\\-—_ ，,]\\s*.*)?$")

    static func parse(_ title: String) -> Parsed {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let ns = clean as NSString
        guard let regex, let match = regex.firstMatch(in: clean, range: NSRange(location: 0, length: ns.length)) else {
            return Parsed(base: clean, volume: nil)
        }
        func group(_ index: Int) -> String? {
            let range = match.range(at: index)
            return range.location == NSNotFound ? nil : ns.substring(with: range)
        }
        let base = (group(1) ?? "").trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        // 卷号前面只剩一个字（「1984」会被拆成「1」+「984」）或什么都没有：不当作系列
        guard base.count >= 2 else { return Parsed(base: clean, volume: nil) }
        var volume: Int?
        if let start = group(2) { volume = number(start) }
        else if let chapter = group(3) { volume = number(chapter) }
        else if let chinese = group(4) { volume = number(chinese) }
        else if let latin = group(5) { volume = Int(latin) }
        else if let digits = group(6) { volume = number(digits) }
        else if let part = group(7) { volume = ["上": 1, "中": 2, "下": 3][part] }
        return Parsed(base: base, volume: volume)
    }

    /// 旧版（v0.64.0 以前）合并时默认起的系列名：用来判断一个系列名是不是当年自动起的（见书架的 fixLegacySeriesNames）
    static func legacyDefaultBase(_ title: String) -> String {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let ns = clean as NSString
        guard let regex = legacyRegex,
              let match = regex.firstMatch(in: clean, range: NSRange(location: 0, length: ns.length)) else { return clean }
        let range = match.range(at: 1)
        guard range.location != NSNotFound else { return clean }
        let base = ns.substring(with: range).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        return base.count >= 2 ? base : clean
    }

    /// 合并成系列时默认的名字：第一本去掉卷号后的书名
    static func defaultName(for titles: [String]) -> String {
        guard let first = titles.first else { return "" }
        return parse(first).base
    }

    /// 阿拉伯数字（含全角）或一百以内的中文数字
    static func number(_ text: String) -> Int? {
        let halfWidth = String(text.unicodeScalars.map { scalar -> Character in
            if (0xFF10...0xFF19).contains(scalar.value), let ascii = Unicode.Scalar(scalar.value - 0xFF10 + 0x30) {
                return Character(ascii)
            }
            return Character(scalar)
        })
        if let value = Int(halfWidth) { return value }
        let digits: [Character: Int] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5,
                                        "六": 6, "七": 7, "八": 8, "九": 9]
        var total = 0
        var current = 0
        for char in halfWidth {
            if let digit = digits[char] {
                current = digit
            } else if char == "十" {
                total += (current == 0 ? 1 : current) * 10
                current = 0
            } else if char == "百" {
                total += (current == 0 ? 1 : current) * 100
                current = 0
            } else if char == "千" {
                total += (current == 0 ? 1 : current) * 1000
                current = 0
            } else {
                return nil
            }
        }
        return total + current
    }

    struct Suggestion: Identifiable {
        let id = UUID()
        let name: String
        let bookIDs: [UUID]
    }

    /// 刚导入的书（newIDs）里有没有和书架上的书（含同一批导入的）成系列的。已经在系列里的书不参与
    @MainActor
    static func suggestions(newIDs: Set<UUID>, books: [Book], store: ShelfStore = .shared) -> [Suggestion] {
        guard !newIDs.isEmpty else { return [] }
        var groups: [String: [(book: Book, parsed: Parsed)]] = [:]
        var order: [String] = []
        for book in books where store.seriesID(of: book.id) == nil {
            let parsed = parse(book.title)
            let key = parsed.base.lowercased() + "|" + book.author.trimmingCharacters(in: .whitespacesAndNewlines)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append((book, parsed))
        }
        var result: [Suggestion] = []
        for key in order {
            guard let items = groups[key], items.count >= 2,
                  items.contains(where: { newIDs.contains($0.book.id) }),
                  // 至少有一本带卷号，免得把两本同名不同版本的书当成系列
                  items.contains(where: { $0.parsed.volume != nil }) else { continue }
            let sorted = items.sorted { a, b in
                let va = a.parsed.volume ?? 0, vb = b.parsed.volume ?? 0
                if va != vb { return va < vb }
                return a.book.title.localizedStandardCompare(b.book.title) == .orderedAscending
            }
            result.append(Suggestion(name: sorted[0].parsed.base, bookIDs: sorted.map(\.book.id)))
        }
        return result
    }

    /// 合并时的卷序：有卷号的按卷号，没有的按书名
    static func ordered(_ books: [Book]) -> [Book] {
        books.sorted { a, b in
            let va = parse(a.title).volume ?? 0, vb = parse(b.title).volume ?? 0
            if va != vb { return va < vb }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }
}
