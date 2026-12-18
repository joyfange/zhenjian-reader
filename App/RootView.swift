import SwiftUI
import SwiftData

/// 全局打开书籍：书架、详情、笔记、搜索都从这里开书，阅读页只有一个
@MainActor
final class AppRouter: ObservableObject {
    static let shared = AppRouter()

    enum Jump {
        case annotation(UUID)
        case search(SearchHit, query: String)
    }

    @Published var openBook: Book?
    /// 打开后要跳到的位置（笔记、搜索结果）
    private(set) var pendingJump: (bookID: UUID, jump: Jump)?

    private init() {}

    /// fromCover：从屏幕上这本书的封面翻开（书架、详情页）；其他页面直接打开
    func open(_ book: Book, paperColor: UIColor, jump: Jump? = nil, fromCover: Bool = true) {
        guard openBook == nil else { return }
        if !fromCover { BookTransitionCenter.shared.forget(book.id) }
        pendingJump = jump.map { (book.id, $0) }
        let cover = BookStorage.coverURL(relativePath: book.coverPath).flatMap { ReaderImageCache.image(at: $0.path) }
        BookOpener.open(bookID: book.id, coverImage: cover, paperColor: paperColor) { [weak self] in
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { self?.openBook = book }
        }
    }

    func close() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { openBook = nil }
    }

    /// 阅读页就绪后取走这本书的跳转
    func takeJump(for bookID: UUID) -> Jump? {
        guard let pending = pendingJump, pending.bookID == bookID else { return nil }
        pendingJump = nil
        return pending.jump
    }
}

/// App 外观（我的 › 外观）
enum AppAppearance: Int, CaseIterable, Identifiable {
    case system = 0, light, dark
    static let key = "app.appearance"
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum RootTab: Hashable {
    case bookshelf, notes, stats, mine, search
}

/// 底部玻璃标签栏：书架、笔记、统计、我的 + 搜索
struct RootView: View {
    @EnvironmentObject private var settings: ReaderSettings
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var context
    @ObservedObject private var router = AppRouter.shared
    @ObservedObject private var speech = ReadAloudController.shared
    @AppStorage(AppAppearance.key) private var appearanceRaw = 0
    @Query private var books: [Book]
    @State private var tab: RootTab = .bookshelf
    @AppStorage("app.onboarded") private var onboarded = false

    var body: some View {
        tabs
            .overlay(alignment: .bottom) {
                if speech.isActive, router.openBook == nil {
                    ReadAloudMiniBar(speech: speech) { openSpeakingBook() }
                        .frame(maxWidth: 560)
                        .padding(.bottom, Self.miniBarBottom)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.22), value: speech.isActive)
            .fullScreenCover(item: $router.openBook) { book in
                Group {
                    if book.format == "pdf" {
                        PDFReaderView(book: book, settings: settings) { router.close() }
                    } else {
                        ReaderView(book: book, settings: settings) { router.close() }
                    }
                }
                .preferredColorScheme(AppAppearance(rawValue: appearanceRaw)?.scheme)
            }
            .preferredColorScheme(AppAppearance(rawValue: appearanceRaw)?.scheme)
            .sheet(isPresented: Binding(get: { !onboarded && router.openBook == nil }, set: { if !$0 { onboarded = true } })) {
                OnboardingView { onboarded = true }
                    .interactiveDismissDisabled()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    BackupManager.autoBackupIfNeeded(context: context)
                } else {
                    ReadingStatsStore.shared.save()
                }
            }
            .task { BackupManager.autoBackupIfNeeded(context: context) }
    }

    @ViewBuilder
    private var tabs: some View {
        if #available(iOS 18, *) {
            TabView(selection: $tab) {
                Tab("书架", systemImage: "books.vertical", value: RootTab.bookshelf) { BookshelfView() }
                Tab("笔记", systemImage: "highlighter", value: RootTab.notes) { NotesView() }
                Tab("统计", systemImage: "chart.bar", value: RootTab.stats) { StatsView() }
                Tab("我的", systemImage: "person", value: RootTab.mine) { MineView() }
                Tab("搜索", systemImage: "magnifyingglass", value: RootTab.search, role: .search) { LibrarySearchView() }
            }
        } else {
            TabView(selection: $tab) {
                BookshelfView().tabItem { Label("书架", systemImage: "books.vertical") }.tag(RootTab.bookshelf)
                NotesView().tabItem { Label("笔记", systemImage: "highlighter") }.tag(RootTab.notes)
                StatsView().tabItem { Label("统计", systemImage: "chart.bar") }.tag(RootTab.stats)
                MineView().tabItem { Label("我的", systemImage: "person") }.tag(RootTab.mine)
                LibrarySearchView().tabItem { Label("搜索", systemImage: "magnifyingglass") }.tag(RootTab.search)
            }
        }
    }

    /// 迷你播放条放在标签栏上方
    private static var miniBarBottom: CGFloat {
        if #available(iOS 26, *) { return 66 }
        return 56
    }

    private func openSpeakingBook() {
        guard let id = speech.bookID, let book = books.first(where: { $0.id == id }) else {
            speech.stop()
            return
        }
        router.open(book, paperColor: settings.effectivePalette(systemDark: UITraitCollection.current.userInterfaceStyle == .dark).backgroundColor,
                    fromCover: tab == .bookshelf)
    }
}

/// 打开书籍时用的纸张颜色
extension ReaderSettings {
    func paperColor(for scheme: ColorScheme) -> UIColor {
        effectivePalette(systemDark: scheme == .dark).backgroundColor
    }
}
