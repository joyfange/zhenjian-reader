import Foundation
import SwiftData

/// 阅读与听书时长：按天、按书累计秒数，存成 JSON（Documents/reading_stats.json）
///
/// 计时方式：阅读页在屏幕上时，每次翻页（或进入、离开）把距上次记录的时间记进去，单次最多算 5 分钟，
/// 停在一页太久（走开了）不会虚增；听书在阅读页关掉后按段落计，单次最多 2 分钟。
@MainActor
final class ReadingStatsStore: ObservableObject {
    static let shared = ReadingStatsStore()

    struct Day: Codable {
        var read: [String: Int] = [:]
        var listen: [String: Int] = [:]
        /// 按小时（"0"…"23"）累计的秒数；旧数据没有这一项
        var hours: [String: Int]? = nil
        /// 每本书当天往后翻过的页的字数（v0.64.0 起记录，算阅读速度用；旧数据没有这一项）
        var chars: [String: Int]? = nil

        var readTotal: Int { read.values.reduce(0, +) }
        var listenTotal: Int { listen.values.reduce(0, +) }
        var total: Int { readTotal + listenTotal }
    }

    /// "yyyy-MM-dd" → 当天记录
    @Published private(set) var days: [String: Day] = [:]

    private var readMark: (book: UUID, at: Date)?
    private var listenMark: (book: UUID, at: Date)?
    private var lastSave = Date()
    private var dirty = false

    private static let readCap: TimeInterval = 300
    private static let listenCap: TimeInterval = 120

    private let fileURL = URL.documentsDirectory.appending(path: "reading_stats.json")

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func key(_ date: Date) -> String { formatter.string(from: date) }
    static func date(_ key: String) -> Date? { formatter.date(from: key) }

    private init() {
        if let data = try? Data(contentsOf: fileURL), let decoded = try? JSONDecoder().decode([String: Day].self, from: data) {
            days = decoded
        }
    }

    /// 从备份恢复后重新读取
    func reload() {
        if let data = try? Data(contentsOf: fileURL), let decoded = try? JSONDecoder().decode([String: Day].self, from: data) {
            days = decoded
        }
        dirty = false
    }

    // MARK: 记录

    /// 打开阅读页、回到前台
    func beginReading(_ book: UUID) {
        readMark = (book, Date())
    }

    /// 翻页：把这段时间记进去
    func noteReading(_ book: UUID) {
        let now = Date()
        if let mark = readMark, mark.book == book {
            add(seconds: min(now.timeIntervalSince(mark.at), Self.readCap), book: book, listen: false)
        }
        readMark = (book, now)
    }

    /// 关闭阅读页、切到后台
    func endReading() {
        if let mark = readMark { noteReading(mark.book) }
        readMark = nil
        save()
    }

    /// 听书读完一段（阅读页不在屏幕上时）
    func noteListening(_ book: UUID) {
        let now = Date()
        if let mark = listenMark, mark.book == book {
            add(seconds: min(now.timeIntervalSince(mark.at), Self.listenCap), book: book, listen: true)
        }
        listenMark = (book, now)
    }

    func endListening() {
        if let mark = listenMark { noteListening(mark.book) }
        listenMark = nil
        save()
    }

    /// 往后翻了一页：把刚读完那一页的字数记进今天（v0.64.0，阅读速度用）。跳转、往回翻、听书时不记
    func noteChars(_ book: UUID, count: Int) {
        guard count > 0, count < 20_000 else { return }
        let key = Self.key(Date())
        var day = days[key] ?? Day()
        var chars = day.chars ?? [:]
        chars[book.uuidString, default: 0] += count
        day.chars = chars
        days[key] = day
        dirty = true
    }

    /// 某段日期（含两端）的阅读速度（字 / 分钟）：只算记了字数的书在那几天的阅读时长（不含听书）。
    /// 读的时间不到 5 分钟时为 nil（数据太少，速度没意义）
    func speed(from start: Date, to end: Date) -> Double? {
        let startKey = Self.key(start)
        let endKey = Self.key(end)
        var chars = 0
        var seconds = 0
        for (key, day) in days where key >= startKey && key <= endKey {
            for (id, count) in day.chars ?? [:] where count > 0 {
                guard let read = day.read[id], read > 0 else { continue }
                chars += count
                seconds += read
            }
        }
        guard seconds >= 300, chars > 0 else { return nil }
        let value = Double(chars) / (Double(seconds) / 60)
        return value.isFinite ? value : nil
    }

    /// 阅读页重新出现：听书计时交给阅读计时
    func resetListeningMark() {
        listenMark = nil
    }

    private func add(seconds: TimeInterval, book: UUID, listen: Bool) {
        let value = Int(seconds.rounded())
        guard value > 0 else { return }
        let key = Self.key(Date())
        var day = days[key] ?? Day()
        if listen {
            day.listen[book.uuidString, default: 0] += value
        } else {
            day.read[book.uuidString, default: 0] += value
        }
        var hours = day.hours ?? [:]
        hours[String(Calendar.current.component(.hour, from: Date())), default: 0] += value
        day.hours = hours
        days[key] = day
        dirty = true
        if Date().timeIntervalSince(lastSave) > 60 { save() }
    }

    func save() {
        guard dirty else { return }
        dirty = false
        lastSave = Date()
        guard let data = try? JSONEncoder().encode(days) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: 统计

    func seconds(on date: Date) -> Int { days[Self.key(date)]?.total ?? 0 }

    var todaySeconds: Int { seconds(on: Date()) }

    var totalSeconds: Int { days.values.reduce(0) { $0 + $1.total } }

    var totalListenSeconds: Int { days.values.reduce(0) { $0 + $1.listenTotal } }

    /// 读过（≥1 分钟）的天数
    var activeDays: Int { days.values.filter { $0.total >= 60 }.count }

    /// 连续阅读天数：今天没读就从昨天往前数
    var streak: Int {
        let calendar = Calendar.current
        var day = calendar.startOfDay(for: Date())
        if seconds(on: day) < 60 { day = calendar.date(byAdding: .day, value: -1, to: day) ?? day }
        var count = 0
        while seconds(on: day) >= 60 {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return count
    }

    /// 最近 n 天（含今天），从早到晚
    func recentDays(_ count: Int) -> [(date: Date, read: Int, listen: Int)] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return (0..<count).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let day = days[Self.key(date)]
            return (date, day?.readTotal ?? 0, day?.listenTotal ?? 0)
        }
    }

    /// 每本书累计秒数
    func perBook() -> [UUID: (read: Int, listen: Int)] {
        var result: [UUID: (read: Int, listen: Int)] = [:]
        for day in days.values {
            for (id, value) in day.read {
                guard let uuid = UUID(uuidString: id) else { continue }
                result[uuid, default: (0, 0)].read += value
            }
            for (id, value) in day.listen {
                guard let uuid = UUID(uuidString: id) else { continue }
                result[uuid, default: (0, 0)].listen += value
            }
        }
        return result
    }

    func seconds(for book: UUID) -> Int {
        let key = book.uuidString
        return days.values.reduce(0) { $0 + ($1.read[key] ?? 0) + ($1.listen[key] ?? 0) }
    }

    /// 删除书时一并删掉它的时长记录（总时长会随之减少）
    func forget(_ book: UUID) {
        let key = book.uuidString
        for (date, var day) in days where day.read[key] != nil || day.listen[key] != nil || day.chars?[key] != nil {
            day.read.removeValue(forKey: key)
            day.listen.removeValue(forKey: key)
            day.chars?.removeValue(forKey: key)
            days[date] = day
        }
        dirty = true
        save()
    }

    /// 每本书的阅读记录（参照 主流阅读软件「阅读记录」）：阅读、听书秒数，读过几天，最后一次阅读的日期
    struct BookRecord {
        var read = 0
        var listen = 0
        var days = 0
        var last: Date?
        var total: Int { read + listen }
    }

    func bookRecords() -> [UUID: BookRecord] {
        var result: [UUID: BookRecord] = [:]
        for (key, day) in days {
            let date = Self.date(key)
            var touched = Set<UUID>()
            for (id, value) in day.read {
                guard let uuid = UUID(uuidString: id) else { continue }
                result[uuid, default: BookRecord()].read += value
                touched.insert(uuid)
            }
            for (id, value) in day.listen {
                guard let uuid = UUID(uuidString: id) else { continue }
                result[uuid, default: BookRecord()].listen += value
                touched.insert(uuid)
            }
            for uuid in touched {
                result[uuid]?.days += 1
                if let date, (result[uuid]?.last).map({ date > $0 }) ?? true { result[uuid]?.last = date }
            }
        }
        return result
    }

    /// 清空全部阅读记录
    func clearAll() {
        days = [:]
        readMark = nil
        listenMark = nil
        dirty = true
        save()
    }

    /// 最长连续阅读天数
    var longestStreak: Int {
        let calendar = Calendar.current
        let dates = days.filter { $0.value.total >= 60 }.keys.compactMap(Self.date).map { calendar.startOfDay(for: $0) }.sorted()
        var best = 0
        var current = 0
        var previous: Date?
        for date in dates {
            if let previous, let next = calendar.date(byAdding: .day, value: 1, to: previous), calendar.isDate(next, inSameDayAs: date) {
                current += 1
            } else {
                current = 1
            }
            best = max(best, current)
            previous = date
        }
        return best
    }

    /// 某段日期（含两端）的汇总
    struct Summary {
        var read = 0
        var listen = 0
        var activeDays = 0
        var books: [UUID: Int] = [:]
        var hours = [Int](repeating: 0, count: 24)
        var total: Int { read + listen }
    }

    func summary(from start: Date, to end: Date) -> Summary {
        var result = Summary()
        let startKey = Self.key(start)
        let endKey = Self.key(end)
        for (key, day) in days where key >= startKey && key <= endKey {
            result.read += day.readTotal
            result.listen += day.listenTotal
            if day.total >= 60 { result.activeDays += 1 }
            for (id, value) in day.read { if let uuid = UUID(uuidString: id) { result.books[uuid, default: 0] += value } }
            for (id, value) in day.listen { if let uuid = UUID(uuidString: id) { result.books[uuid, default: 0] += value } }
            for (hour, value) in day.hours ?? [:] {
                if let index = Int(hour), (0..<24).contains(index) { result.hours[index] += value }
            }
        }
        return result
    }

    /// 某天读了哪些书
    func books(on date: Date) -> [UUID: Int] {
        guard let day = days[Self.key(date)] else { return [:] }
        var result: [UUID: Int] = [:]
        for (id, value) in day.read { if let uuid = UUID(uuidString: id) { result[uuid, default: 0] += value } }
        for (id, value) in day.listen { if let uuid = UUID(uuidString: id) { result[uuid, default: 0] += value } }
        return result
    }

    /// 最早有记录的日期
    var firstDate: Date? { days.keys.min().flatMap(Self.date) }

    static func format(_ seconds: Int) -> String {
        if seconds > 0 && seconds < 60 { return "不到 1 分钟" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes) 分钟" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rest) 分"
    }
}

/// 书籍的通用操作（书架、详情页共用）
@MainActor
enum BookActions {
    /// 删除 = 放进回收站（v0.62.0）：30 天内可以在 我的 › 回收站 恢复，过期后启动时彻底清除
    @discardableResult
    static func delete(_ book: Book, context: ModelContext) -> Bool {
        BookTrash.shared.moveToTrash(book, context: context)
    }

    /// 标为已读完 / 标为在读（v0.62.0：只改手动状态，不再改进度；以前改过的进度不回滚）
    static func setFinished(_ book: Book, _ finished: Bool) {
        setStatus(book, finished ? .finished : .reading)
    }

    /// 手动设置阅读状态；nil = 回到自动（按进度推算）
    static func setStatus(_ book: Book, _ status: BookStatus?) {
        book.manualStatus = status
    }

    /// 重置进度：回到第一页、没打开过，状态回到自动
    static func resetProgress(_ book: Book) {
        book.chapterIndex = 0
        book.chapterOffset = 0
        book.progress = 0
        book.lastReadAt = nil
        book.currentChapterTitle = ""
        book.statusRaw = nil
    }

    /// 阅读页记进度时（v0.62.0）：
    /// · 想读、弃置的书打开读了，就回到自动状态（读过就是正在读，读到最后就是已读完）。不在开书那一刻改：
    ///   开书动画进行中书架换分类会让封面格子挪位置；阅读页记进度时书架已经被盖住了
    /// · 手动标成「正在读」的书这次读到了最后，也交回自动（就会显示已读完）
    static func noteProgress(_ book: Book, from old: Double, to new: Double) {
        switch book.manualStatus {
        case .want?, .abandoned?: book.statusRaw = nil
        case .reading?: if old < 0.995, new >= 0.995 { book.statusRaw = nil }
        default: break
        }
    }

    /// 换封面（相册图片）：保存成自定义封面，第一次换时记下原封面，详情页可以恢复
    @discardableResult
    static func setCustomCover(_ book: Book, data: Data) -> Bool {
        guard let name = BookStorage.saveCustomCover(data, for: book.id) else { return false }
        let key = "cover.original.\(book.id.uuidString)"
        if UserDefaults.standard.string(forKey: key) == nil { UserDefaults.standard.set(book.coverPath ?? "", forKey: key) }
        book.coverPath = name
        return true
    }
}
