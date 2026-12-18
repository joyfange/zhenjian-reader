import SwiftUI
import SwiftData

@main
struct ZhenjianReaderApp: App {
    @StateObject private var settings = ReaderSettings()
    @ObservedObject private var themeStore = AppThemeStore.shared

    init() {
        FontStore.registerAll()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .environment(\.appTheme, themeStore.theme)
        }
        .modelContainer(for: [Book.self, Annotation.self])
    }
}
