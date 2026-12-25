import SwiftUI
import Combine
import LocalAuthentication
import CryptoKit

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
            .sink { _ in
                MainActor.assumeIsolated {
                    PrivateShelf.shared.lockIfExpired()
                    PrivacyCurtain.hide()
                }
            }
            .store(in: &cancellables)
        // v0.63.1：要离开前台（上滑进多任务、下拉控制中心、来电）时，私密书正显示着就先盖一层，多任务预览里看不到
        NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
            .sink { _ in MainActor.assumeIsolated { PrivateShelf.shared.coverIfNeeded() } }
            .store(in: &cancellables)
        // 合上书回到书架：满 5 分钟的解锁在读书时是等着的，合书后马上再判断一次（不再等下一轮 20 秒）
        AppRouter.shared.$openBook
            .map { $0 == nil }
            .removeDuplicates()
            .dropFirst()
            .filter { $0 }
            .sink { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    MainActor.assumeIsolated { PrivateShelf.shared.lockIfExpired() }
                }
            }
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
        closePrivateReaderIfNeeded()
    }

    /// v0.63.1（A1）：重新隐藏时正开着（或正在翻开）一本私密书，直接关掉阅读页回到书架（不播合书动画）。
    /// 阅读进度在阅读页消失时照常保存；正在朗读的话朗读继续（锁屏、迷你播放条只显示「私密书籍」，见 PrivateShelf.masks）
    private func closePrivateReaderIfNeeded() {
        guard enabled else { return }
        let store = ShelfStore.shared
        let center = BookTransitionCenter.shared
        if BookOpener.isAnimating, let id = center.openedBookID, store.isPrivate(id) {
            BookOpener.cancel()
            // 还没呈现阅读页：翻书途中调过的亮度在这里调回去（呈现了的话阅读页消失时自己调回）
            if AppRouter.shared.openBook == nil, let before = center.takeBrightnessBeforeOpen(),
               let screen = BookOpener.appWindow()?.windowScene?.screen {
                screen.brightness = before
            }
        }
        if let book = AppRouter.shared.openBook, store.isPrivate(book.id) {
            AppRouter.shared.close()
        }
    }

    /// 锁屏、通知、迷你播放条上要不要把这本书显示成「私密书籍」：私密书架开着、这本是私密书（不管现在解没解锁）
    func masks(_ id: UUID?) -> Bool {
        guard enabled, let id else { return false }
        return ShelfStore.shared.isPrivate(id)
    }

    /// 要离开前台时：私密书正显示着（已解锁，或开着一本私密书）就盖上隐私遮罩；正在验证面容 ID 时不盖
    private func coverIfNeeded() {
        guard enabled, !Self.verifying else { return }
        let openPrivate = AppRouter.shared.openBook.map { ShelfStore.shared.isPrivate($0.id) } ?? false
        guard unlocked || openPrivate || BookOpener.isAnimating && masks(BookTransitionCenter.shared.openedBookID) else { return }
        PrivacyCurtain.show()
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

    /// 正在弹面容 ID（系统验证框会让 App 暂时离开前台，这时不盖隐私遮罩）
    private static var verifying = false

    /// 导出含私密书的备份前验证一次（v0.63.1，A2）。没设锁屏密码的设备无法验证，直接放行
    static func verify(reason: String, completion: @escaping (Bool, String?) -> Void) {
        authenticate(reason: reason) { ok, message in
            completion(ok, ok ? nil : (message == nil ? nil : "验证没有通过。"))
        }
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
        verifying = true
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, failure in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    PrivateShelf.verifying = false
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

/// 隐私遮罩（v0.63.1，A1）：App 要离开前台、私密书正显示着时盖在最上面（隐私锁的锁屏之下），
/// 多任务预览里只看到一块底色和一把锁；回到前台后淡出。和隐私锁开没开无关
@MainActor
enum PrivacyCurtain {
    private static var window: UIWindow?

    static func show() {
        guard window == nil else { return }
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 5
        let controller = UIViewController()
        controller.view.backgroundColor = .systemBackground
        let icon = UIImageView(image: UIImage(systemName: "lock.fill",
                                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 34, weight: .medium)))
        icon.tintColor = .secondaryLabel
        icon.translatesAutoresizingMaskIntoConstraints = false
        controller.view.addSubview(icon)
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: controller.view.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: controller.view.centerYAnchor),
        ])
        window.rootViewController = controller
        // 不抢键盘焦点、不改状态栏：只是盖住画面
        window.isHidden = false
        self.window = window
    }

    static func hide() {
        guard let window else { return }
        self.window = nil
        UIView.animate(withDuration: 0.2, delay: 0.1, options: [.curveEaseOut]) {
            window.alpha = 0
        } completion: { _ in
            window.isHidden = true
            window.rootViewController = nil
        }
    }
}

/// 私密名单的保护（v0.63.1，A2）：
/// · 钥匙串里存一份私密书 id（不在 Documents 里，不进备份，「文件」App 和改备份都碰不到）；
/// · shelf.json 里的名单带一个 HMAC-SHA256 校验码，密钥是随机生成、只存在钥匙串里的 32 字节。
/// 读 shelf.json 时名单 = 文件 ∪ 钥匙串；校验不通过（旧版本、别的设备的备份、被改过）时不拿它去掉任何私密书
enum PrivateListGuard {
    private static let keyService = "com.joyfange.zhenjianreader.private.key"
    private static let listService = "com.joyfange.zhenjianreader.private.ids"

    /// 钥匙串里那份名单
    static func storedIDs() -> Set<UUID> {
        guard let text = Keychain.read(service: listService), !text.isEmpty else { return [] }
        return Set(text.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
    }

    static func store(_ ids: Set<UUID>) {
        let text = ids.map(\.uuidString).sorted().joined(separator: ",")
        guard text != (Keychain.read(service: listService) ?? "") else { return }
        Keychain.write(text, service: listService)
    }

    /// 名单的校验码（id 排好序、逗号连起来再算）
    static func check(_ ids: [String]) -> String? {
        guard let key = key() else { return nil }
        let message = Data(ids.sorted().joined(separator: ",").utf8)
        let code = HMAC<SHA256>.authenticationCode(for: message, using: key)
        return code.map { String(format: "%02x", $0) }.joined()
    }

    /// 名单和校验码对得上。名单是空的、也没有校验码时当作没问题（没什么可校验的）
    static func isValid(_ ids: [String], check value: String?) -> Bool {
        guard let value else { return ids.isEmpty }
        guard let expected = check(ids) else { return false }
        return expected == value
    }

    private static func key() -> SymmetricKey? {
        if let text = Keychain.read(service: keyService), let data = Data(base64Encoded: text), data.count == 32 {
            return SymmetricKey(data: data)
        }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        Keychain.write(data.base64EncodedString(), service: keyService)
        // 钥匙串写不进去时（极少见）不给校验码：校验算作不通过，不会因此取消任何私密书
        guard Keychain.read(service: keyService) == data.base64EncodedString() else { return nil }
        return key
    }
}
