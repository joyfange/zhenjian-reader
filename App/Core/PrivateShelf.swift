import SwiftUI
import Combine
import LocalAuthentication

/// 私密书架（v0.63.0）。
///
/// · 哪些书是私密的存在 shelf.json（ShelfStore.privateIDs），不进书籍数据库；备份时 shelf.json 跟着 Documents 一起走。
/// · 开关「私密书架」默认开。开着、又没解锁时，私密书不出现在书架、书架搜索、全文搜索、笔记、统计的书目、
///   系列页和系列的本数里，启动时继续阅读也不会打开它们，回收站里也先不列出来。
/// · 长按书架左上角「书架」（或「…」菜单里的「私密书架」）验证面容 ID / 触控 ID，验证不了时用设备密码
///   （和隐私锁同一种验证：deviceOwnerAuthentication）。解锁后书架多一个「私密」页签。
/// · 进入后台、或解锁满 5 分钟（正在读书时等合上书），自动重新隐藏。
/// · 关闭开关要先确认、再验证一次；关闭后私密书照常显示，私密标记保留，重新打开时这些书再次隐藏。
@MainActor
final class PrivateShelf: ObservableObject {
    static let shared = PrivateShelf()
    static let enabledKey = "shelf.privateEnabled"
    /// 解锁后多久自动重新隐藏
    static let unlockDuration: TimeInterval = 5 * 60

    @Published private(set) var enabled: Bool
    @Published private(set) var unlocked = false

    private var unlockedAt: Date?
    private var relockWork: DispatchWorkItem?
    private var cancellables: Set<AnyCancellable> = []
    private var authenticating = false

    private init() {
        enabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
        // 私密名单变了：用到它的页面（笔记、统计、搜索……）跟着重画。不在这里读 ShelfStore 的状态，只转发变化
        ShelfStore.shared.$privateIDs
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.objectWillChange.send() } }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { _ in MainActor.assumeIsolated { PrivateShelf.shared.lock() } }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { _ in MainActor.assumeIsolated { PrivateShelf.shared.lockIfExpired() } }
            .store(in: &cancellables)
    }

    /// 现在正在隐藏私密书（开关开着、没解锁）
    var hiding: Bool { enabled && !unlocked }

    /// 这本书现在要不要藏起来
    func isHidden(_ id: UUID) -> Bool {
        hiding && ShelfStore.shared.privateIDs.contains(id)
    }

    /// 去掉现在要藏起来的书
    func visible(_ books: [Book]) -> [Book] {
        guard hiding else { return books }
        let ids = ShelfStore.shared.privateIDs
        guard !ids.isEmpty else { return books }
        return books.filter { !ids.contains($0.id) }
    }

    /// 有没有私密书（不管现在藏没藏）
    var hasPrivateBooks: Bool { !ShelfStore.shared.privateIDs.isEmpty }

    // MARK: 解锁、重新隐藏

    /// 验证后解锁。completion(true) = 已解锁；false 时带一句原因（用户取消时为 nil）
    func unlock(completion: @escaping (Bool, String?) -> Void) {
        guard enabled else { completion(true, nil); return }
        guard !unlocked else { completion(true, nil); return }
        guard !authenticating else { return }
        authenticating = true
        Self.authenticate(reason: "查看私密书") { ok, message in
            PrivateShelf.shared.authenticating = false
            if ok { PrivateShelf.shared.markUnlocked() }
            completion(ok, message)
        }
    }

    func lock() {
        relockWork?.cancel()
        relockWork = nil
        unlockedAt = nil
        if unlocked { unlocked = false }
    }

    private func markUnlocked() {
        unlocked = true
        unlockedAt = Date()
        relockWork?.cancel()
        let work = DispatchWorkItem { MainActor.assumeIsolated { PrivateShelf.shared.lockIfExpired() } }
        relockWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.unlockDuration + 0.5, execute: work)
    }

    private func lockIfExpired() {
        guard unlocked, let unlockedAt else { return }
        guard Date().timeIntervalSince(unlockedAt) >= Self.unlockDuration else { return }
        // 正在读书（可能就是一本私密书）：等合上书回到书架再藏，合书动画还能翻回它的封面
        if AppRouter.shared.openBook != nil {
            relockWork?.cancel()
            let work = DispatchWorkItem { MainActor.assumeIsolated { PrivateShelf.shared.lockIfExpired() } }
            relockWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: work)
            return
        }
        lock()
    }

    // MARK: 开关

    /// 打开不用验证；关闭由设置页先确认，再在这里验证一次（防止别人随手关掉看到私密书）
    func setEnabled(_ on: Bool, completion: @escaping (Bool, String?) -> Void) {
        if on {
            apply(true)
            completion(true, nil)
            return
        }
        Self.authenticate(reason: "关闭私密书架") { ok, message in
            if ok { PrivateShelf.shared.apply(false) }
            completion(ok, message)
        }
    }

    private func apply(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        enabled = on
        lock()
    }

    /// 恢复备份后重新读开关
    func reloadSettings() {
        let value = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
        if value != enabled { enabled = value }
        lock()
    }

    /// 面容 ID / 触控 ID，不行时退回设备密码（deviceOwnerAuthentication 自己会给出「输入密码」）。
    /// 设备根本没设锁屏密码时无法验证：直接放行（否则私密书永远拿不回来），并说明一句
    private static func authenticate(reason: String, completion: @escaping (Bool, String?) -> Void) {
        let context = LAContext()
        context.localizedCancelTitle = "取消"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            completion(true, nil)
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, failure in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if success {
                        completion(true, nil)
                    } else {
                        let code = (failure as? LAError)?.code
                        let cancelled = code == .userCancel || code == .systemCancel || code == .appCancel
                        completion(false, cancelled ? nil : "验证没有通过，私密书仍然隐藏。")
                    }
                }
            }
        }
    }

    /// 设备有没有锁屏密码（没有时私密书架挡不住别人，设置页提示一句）
    static var deviceHasPasscode: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }
}

/// 私密书架重新隐藏时，私密书的详情页自己退出（从书架、系列页、搜索进来的都一样）
struct DismissWhenPrivateHides: ViewModifier {
    let bookID: UUID
    @ObservedObject private var privacy = PrivateShelf.shared
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.onChange(of: privacy.hiding) { _, hiding in
            if hiding, ShelfStore.shared.isPrivate(bookID) { dismiss() }
        }
    }
}
