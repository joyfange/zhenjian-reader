import SwiftUI
import SwiftData

@main
struct ZhenjianReaderApp: App {
    @StateObject private var settings = ReaderSettings()
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        FontStore.registerAll()
        AppLock.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
        }
        .modelContainer(for: [Book.self, Annotation.self])
    }
}
