import SwiftUI
import SwiftData

@main
struct ZhenjianReaderApp: App {
    @StateObject private var settings = ReaderSettings()

    init() {
        FontStore.registerAll()
    }

    var body: some Scene {
        WindowGroup {
            BookshelfView()
                .environmentObject(settings)
        }
        .modelContainer(for: [Book.self, Annotation.self])
    }
}
