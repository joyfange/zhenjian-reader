import SwiftUI
import UserNotifications

/// 阅读提醒：每天定时提醒读书（读够每日目标就不提醒）、连续阅读太久提醒休息。
/// 每日提醒用本地通知，不联网；提前排好之后 14 天，每次打开 / 离开枕简、读完一段都会重新排一次，
/// 这样当天读够目标后能取消当天的提醒，提醒里的「还差几分钟」也是新的。
@MainActor
final class ReadingReminderStore: ObservableObject {
    static let shared = ReadingReminderStore()

    private enum Keys {
        static let daily = "reminder.daily"
        static let hour = "reminder.hour"
        static let minute = "reminder.minute"
        static let skipWhenDone = "reminder.skipWhenDone"
        static let rest = "reminder.rest"
        static let restMinutes = "reminder.restMinutes"
        static let lastBook = "reminder.lastBook"
        static let lastBookID = "reminder.lastBookID"
        static let review = "reminder.review"
        static let reviewHour = "reminder.reviewHour"
        static let reviewMinute = "reminder.reviewMinute"
    }

    /// 统计页「每日目标」用的键（分钟，没改过时是 30）
    static let goalKey = "stats.dailyGoal"
    static let restOptions = [20, 30, 45, 60, 90]
    private static let idPrefix = "zj.reading.reminder."
    private static let reviewPrefix = "zj.notes.review."
    private static let daysAhead = 14

    @Published var dailyOn: Bool {
        didSet {
            guard dailyOn != oldValue else { return }
            UserDefaults.standard.set(dailyOn, forKey: Keys.daily)
            if dailyOn { requestPermissionThenSchedule() } else { reschedule() }
        }
    }
    @Published var hour: Int {
        didSet { UserDefaults.standard.set(hour, forKey: Keys.hour); reschedule() }
    }
    @Published var minute: Int {
        didSet { UserDefaults.standard.set(minute, forKey: Keys.minute); reschedule() }
    }
    @Published var skipWhenDone: Bool {
        didSet { UserDefaults.standard.set(skipWhenDone, forKey: Keys.skipWhenDone); reschedule() }
    }
    @Published var restOn: Bool {
        didSet { UserDefaults.standard.set(restOn, forKey: Keys.rest) }
    }
    @Published var restMinutes: Int {
        didSet { UserDefaults.standard.set(restMinutes, forKey: Keys.restMinutes) }
    }
    /// 笔记回顾提醒（v0.64.0）：每天一条通知，提醒去笔记页看「今日回顾」。通知里不写书名、不写摘句
    @Published var reviewOn: Bool {
        didSet {
            guard reviewOn != oldValue else { return }
            UserDefaults.standard.set(reviewOn, forKey: Keys.review)
            if reviewOn { requestPermissionThenSchedule() } else { reschedule() }
        }
    }
    @Published var reviewHour: Int {
        didSet { UserDefaults.standard.set(reviewHour, forKey: Keys.reviewHour); reschedule() }
    }
    @Published var reviewMinute: Int {
        didSet { UserDefaults.standard.set(reviewMinute, forKey: Keys.reviewMinute); reschedule() }
    }
    /// 系统设置里关掉了通知
    @Published private(set) var permissionDenied = false

    private init() {
        let defaults = UserDefaults.standard
        dailyOn = defaults.bool(forKey: Keys.daily)
        hour = defaults.object(forKey: Keys.hour) as? Int ?? 21
        minute = defaults.object(forKey: Keys.minute) as? Int ?? 0
        skipWhenDone = defaults.object(forKey: Keys.skipWhenDone) as? Bool ?? true
        restOn = defaults.bool(forKey: Keys.rest)
        let rest = defaults.integer(forKey: Keys.restMinutes)
        restMinutes = rest > 0 ? rest : 45
        reviewOn = defaults.bool(forKey: Keys.review)
        reviewHour = defaults.object(forKey: Keys.reviewHour) as? Int ?? 8
        reviewMinute = defaults.object(forKey: Keys.reviewMinute) as? Int ?? 30
    }

    var goalMinutes: Int {
        let value = UserDefaults.standard.integer(forKey: Self.goalKey)
        return value > 0 ? value : 30
    }

    /// 提醒时间（DatePicker 用）
    var time: Date {
        get { Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date() }
        set {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            let newHour = parts.hour ?? 21
            let newMinute = parts.minute ?? 0
            if newHour != hour { hour = newHour }
            if newMinute != minute { minute = newMinute }
        }
    }

    var timeText: String { String(format: "%02d:%02d", hour, minute) }

    /// 笔记回顾提醒时间（DatePicker 用）
    var reviewTime: Date {
        get { Calendar.current.date(bySettingHour: reviewHour, minute: reviewMinute, second: 0, of: Date()) ?? Date() }
        set {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            let newHour = parts.hour ?? 8
            let newMinute = parts.minute ?? 30
            if newHour != reviewHour { reviewHour = newHour }
            if newMinute != reviewMinute { reviewMinute = newMinute }
        }
    }

    /// 我的 › 阅读提醒 那一行右边的小字
    var summary: String? {
        var parts: [String] = []
        if dailyOn { parts.append("每天 \(timeText)") }
        if restOn { parts.append("\(restMinutes) 分钟休息") }
        if reviewOn { parts.append("笔记回顾") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// 离开阅读页时记下书名，提醒里写「继续读《…》」
    /// v0.63.1（A3）：私密书不记书名（只记 id），提醒里换成通用文案
    func noteLastBook(_ title: String, id: UUID) {
        let masked = PrivateShelf.shared.masks(id)
        UserDefaults.standard.set(masked ? "" : title, forKey: Keys.lastBook)
        UserDefaults.standard.set(id.uuidString, forKey: Keys.lastBookID)
    }

    /// 提醒里能写的书名：记下的那本后来被设为私密了也不写
    private var reminderBookTitle: String {
        let title = (UserDefaults.standard.string(forKey: Keys.lastBook) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return "" }
        if let raw = UserDefaults.standard.string(forKey: Keys.lastBookID), let id = UUID(uuidString: raw),
           PrivateShelf.shared.masks(id) {
            return ""
        }
        return title
    }

    private func requestPermissionThenSchedule() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            Task { @MainActor in
                let store = ReadingReminderStore.shared
                store.permissionDenied = !granted
                if !granted {
                    if store.dailyOn { store.dailyOn = false }
                    if store.reviewOn { store.reviewOn = false }
                } else {
                    store.reschedule()
                }
            }
        }
    }

    /// 打开设置页时看看通知权限还在不在
    func refreshPermission() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let denied = settings.authorizationStatus == .denied
            Task { @MainActor in ReadingReminderStore.shared.permissionDenied = denied }
        }
    }

    /// 重新排之后 14 天的提醒（先全部撤掉再排；关掉时只撤）
    func reschedule() {
        scheduleReviews()
        let center = UNUserNotificationCenter.current()
        let ids = (0..<Self.daysAhead).map { Self.idPrefix + String($0) }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        guard dailyOn else { return }
        let calendar = Calendar.current
        let now = Date()
        let goal = goalMinutes
        let readToday = ReadingStatsStore.shared.todaySeconds / 60
        let book = reminderBookTitle
        let startOfToday = calendar.startOfDay(for: now)
        for day in 0..<Self.daysAhead {
            guard let base = calendar.date(byAdding: .day, value: day, to: startOfToday),
                  let fire = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base),
                  fire > now.addingTimeInterval(20) else { continue }
            if day == 0, skipWhenDone, readToday >= goal { continue }
            let content = UNMutableNotificationContent()
            content.title = "读书时间到了"
            var body: String
            if day == 0, readToday > 0, readToday < goal {
                body = "今天已读 \(readToday) 分钟，离 \(goal) 分钟的目标还差 \(goal - readToday) 分钟。"
            } else {
                body = "今天的目标是读 \(goal) 分钟。"
            }
            if !book.isEmpty { body += "继续读《\(book)》吧。" }
            content.body = body
            content.sound = .default
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            center.add(UNNotificationRequest(identifier: ids[day], content: content, trigger: trigger))
        }
    }
}

extension ReadingReminderStore {
    /// 笔记回顾提醒：之后 14 天每天一条（和每日提醒一起重排）。内容是固定的一句话，
    /// 不带书名、不带摘句——锁屏上谁都看得到通知，私密书和划线内容都不会露出来
    fileprivate func scheduleReviews() {
        let center = UNUserNotificationCenter.current()
        let ids = (0..<Self.daysAhead).map { Self.reviewPrefix + String($0) }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        guard reviewOn else { return }
        let calendar = Calendar.current
        let now = Date()
        let startOfToday = calendar.startOfDay(for: now)
        for day in 0..<Self.daysAhead {
            guard let base = calendar.date(byAdding: .day, value: day, to: startOfToday),
                  let fire = calendar.date(bySettingHour: reviewHour, minute: reviewMinute, second: 0, of: base),
                  fire > now.addingTimeInterval(20) else { continue }
            let content = UNMutableNotificationContent()
            content.title = "今日回顾"
            content.body = "笔记页里有一条以前划过的句子，花一分钟再读一遍吧。"
            content.sound = .default
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            center.add(UNNotificationRequest(identifier: ids[day], content: content, trigger: trigger))
        }
    }
}

/// 我的 › 阅读提醒
struct ReadingRemindersView: View {
    @ObservedObject private var store = ReadingReminderStore.shared

    var body: some View {
        MinePage(title: "阅读提醒") {
            MinePageSection(title: "每日提醒",
                            footer: "每天到这个时间发一条通知，提醒你读一会儿书。开启「读够目标就不提醒」后，当天读够统计页设的每日目标（现在是 \(store.goalMinutes) 分钟）就不再打扰。提醒会提前排好两周，打开枕简时自动续上。") {
                Toggle("每天提醒我读书", isOn: $store.dailyOn).frame(minHeight: 50)
                if store.dailyOn {
                    MinePageDivider()
                    DatePicker("提醒时间", selection: Binding(get: { store.time }, set: { store.time = $0 }),
                               displayedComponents: .hourAndMinute)
                        .frame(minHeight: 50)
                    MinePageDivider()
                    Toggle("读够目标就不提醒", isOn: $store.skipWhenDone).frame(minHeight: 50)
                }
                if store.permissionDenied {
                    MinePageDivider()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("通知已在系统设置里关闭，提醒发不出来。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Button("打开系统设置") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                        .font(.footnote.weight(.semibold))
                    }
                    .padding(.vertical, 10)
                }
            }
            MinePageSection(title: "笔记回顾",
                            footer: "每天到这个时间提醒你去「笔记」页看看今日回顾（每天换一条以前划过的句子）。通知里只有一句固定的话，不写书名、不写划线内容。") {
                Toggle("每天提醒我回顾笔记", isOn: $store.reviewOn).frame(minHeight: 50)
                if store.reviewOn {
                    MinePageDivider()
                    DatePicker("提醒时间", selection: Binding(get: { store.reviewTime }, set: { store.reviewTime = $0 }),
                               displayedComponents: .hourAndMinute)
                        .frame(minHeight: 50)
                }
            }
            MinePageSection(title: "休息提醒",
                            footer: "在阅读页连续读了设定的时间，顶部会出现一条提示，提醒你休息一下眼睛。离开阅读页、切到后台，或停在一页超过 10 分钟，都会重新计时。") {
                Toggle("连续阅读提醒休息", isOn: $store.restOn).frame(minHeight: 50)
                if store.restOn {
                    MinePageDivider()
                    PopoverPickerRow(title: "连续读多久",
                                     options: ReadingReminderStore.restOptions.map { (value: $0, title: "\($0) 分钟") },
                                     selection: $store.restMinutes)
                }
            }
        }
        .onAppear { store.refreshPermission() }
    }
}
