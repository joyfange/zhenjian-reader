import SwiftUI
import LocalAuthentication

/// 启动密码：打开 App 或从后台回来时，用 Face ID / Touch ID / 设备密码解锁。
/// 锁屏是一个盖在所有内容（包括阅读页）之上的独立窗口；进入后台时就盖上，多任务预览里也看不到书的内容。
@MainActor
final class AppLock {
    static let shared = AppLock()
    static let key = "security.appLock"

    private var window: UIWindow?
    fileprivate var authenticating = false
    /// 每次上锁只自动弹一次验证，用户取消后不再反复弹，点「解锁」再试
    private var autoPrompted = false
    private var started = false

    var enabled: Bool { UserDefaults.standard.bool(forKey: Self.key) }

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppLock.shared.lockIfNeeded() }
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppLock.shared.becameActive() }
        }
        // 冷启动：第一次进入前台时上锁并验证
        if enabled { pendingLaunchLock = true }
    }

    private var pendingLaunchLock = false

    private func becameActive() {
        if pendingLaunchLock {
            pendingLaunchLock = false
            lockIfNeeded()
        }
        guard window != nil, !authenticating, !autoPrompted else { return }
        autoPrompted = true
        authenticate()
    }

    private func lockIfNeeded() {
        guard enabled, window == nil, !authenticating else { return }
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 10
        let host = UIHostingController(rootView: AppLockScreen { AppLock.shared.authenticate() })
        host.view.backgroundColor = .systemBackground
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window
        autoPrompted = false
    }

    func authenticate() {
        guard window != nil, !authenticating else { return }
        authenticating = true
        let context = LAContext()
        context.localizedCancelTitle = "取消"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // 设备没设置密码：无法验证，直接放行，免得被锁在外面
            authenticating = false
            unlock()
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "解锁枕简") { success, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    AppLock.shared.authenticating = false
                    if success { AppLock.shared.unlock() }
                }
            }
        }
    }

    fileprivate func unlock() {
        guard let window else { return }
        UIView.animate(withDuration: 0.2, animations: { window.alpha = 0 }) { _ in
            window.isHidden = true
            window.rootViewController = nil
            if self.window === window { self.window = nil }
        }
    }

    /// 设置页打开开关前先验证一次，确认这台设备能解锁
    static func verify(reason: String, completion: @escaping (Bool, String?) -> Void) {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            completion(false, "这台设备还没有设置锁屏密码，无法开启。")
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
            DispatchQueue.main.async { completion(success, nil) }
        }
    }

    static var biometryName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "面容 ID"
        case .touchID: return "触控 ID"
        default: return "设备密码"
        }
    }
}

private struct AppLockScreen: View {
    let onUnlock: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "lock.fill")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(Color.accentColor)
            Text("枕简已锁定").font(.title3.weight(.semibold))
            Text("用\(AppLock.biometryName)解锁后继续阅读").font(.footnote).foregroundStyle(.secondary)
            Button(action: onUnlock) {
                Text("解锁").font(.body.weight(.semibold)).frame(width: 160, height: 46)
                    .foregroundStyle(.white)
                    .background(Color.accentColor, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 我的 › 隐私锁（v0.63.0 起也管私密书架的开关）
struct AppLockSettingsView: View {
    @AppStorage(AppLock.key) private var enabled = false
    @ObservedObject private var privacy = PrivateShelf.shared
    @State private var message: String?
    @State private var confirmDisablePrivate = false

    private var privateFooter: String {
        var text = "开启时，设为私密的书不出现在书架、书架搜索、全文搜索、笔记、统计的书目和回收站里，也不会在启动时被自动打开。"
            + "长按书架左上角的「书架」（或「…」菜单里的「私密书架」），用\(AppLock.biometryName)验证后在「私密」页签查看；"
            + "退到后台或解锁 5 分钟后自动重新隐藏，正在读的私密书会合上。在书架长按一本书选「设为私密」，或批量选择后在「更多」里设置。"
            + "导出含私密书的备份要先验证；恢复备份不会改变这个开关。"
        if !PrivateShelf.deviceHasPasscode {
            text += "\n这台设备没有设置锁屏密码，查看私密书时无法要求验证。"
        }
        return text
    }

    var body: some View {
        MinePage(title: "隐私锁") {
            MinePageSection(title: nil,
                            footer: "开启后，每次打开枕简或从后台回来，都要用\(AppLock.biometryName)解锁；多任务界面里也不会露出正在读的内容。验证失败时可以改用设备密码。") {
                Toggle("启动时解锁", isOn: Binding(get: { enabled }, set: { newValue in
                    // 开、关都先验证一次，防止别人随手关掉
                    AppLock.verify(reason: newValue ? "开启隐私锁" : "关闭隐私锁") { ok, error in
                        if ok { enabled = newValue } else if let error { message = error }
                    }
                }))
                .frame(minHeight: 50)
            }
            MinePageSection(title: "私密书架", footer: privateFooter) {
                Toggle("私密书架", isOn: Binding(get: { privacy.enabled }, set: { newValue in
                    if newValue {
                        privacy.setEnabled(true) { _, _ in }
                    } else {
                        // 关闭要先确认，再验证一次
                        confirmDisablePrivate = true
                    }
                }))
                .frame(minHeight: 50)
            }
        }
        .confirmationDialog("关闭私密书架？", isPresented: $confirmDisablePrivate, titleVisibility: .visible) {
            Button("关闭私密书架", role: .destructive) {
                privacy.setEnabled(false) { ok, error in
                    if !ok, let error { message = error }
                }
            }
        } message: {
            Text("私密书会在书架、搜索、笔记和统计里照常显示。私密标记保留，重新打开后这些书再次隐藏。")
        }
        .alert("没有完成", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }
}
