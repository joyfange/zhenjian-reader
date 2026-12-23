import SwiftUI
import SwiftData

@main
struct ZhenjianReaderApp: App {
    @StateObject private var settings = ReaderSettings.shared
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        FontStore.registerAll()
        AppLock.shared.start()
        // 标题样式库：启动时载入（第一次会从旧版标题样式迁移），并重新激活下载过的标题字体
        _ = ChapterTitleLibrary.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
        }
        .modelContainer(for: [Book.self, Annotation.self])
    }
}
