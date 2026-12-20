import SwiftUI
import SwiftData

@main
struct ZhenjianReaderApp: App {
    @StateObject private var settings = ReaderSettings()

    init() {
        FontStore.registerAll()
        if ProcessInfo.processInfo.arguments.contains("-zjSelfTest") {
            TitleLayoutSelfTest.run()
            exit(0)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
        }
        .modelContainer(for: [Book.self, Annotation.self])
    }
}
