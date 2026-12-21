import SwiftUI
import SwiftData

@main
struct ZhenjianReaderApp: App {
    @StateObject private var settings = ReaderSettings()
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        FontStore.registerAll()
        AppLock.shared.start()
        // 标题样式库：启动时载入并应用到阅读排版
        _ = TitleStyleLibrary.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
        }
        .modelContainer(for: [Book.self, Annotation.self])
    }
}
