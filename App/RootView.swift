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
    /// slot：点的是哪一个封面（书架格子 cell、系列页格子 series、详情页 detail）
    func open(_ book: Book, paperColor: UIColor, jump: Jump? = nil, fromCover: Bool = true, slot: String? = nil) {
        // 开书动画还在播（连点两本书、点了书又马上点另一本）：不再开第二本
        guard openBook == nil, !BookOpener.isAnimating else { return }
        pendingJump = jump.map { (book.id, $0) }
        let cover = BookStorage.coverURL(relativePath: book.coverPath).flatMap { ReaderImageCache.image(at: $0.path) }
        let settings = ReaderSettings.shared
        // 阅读亮度在翻书途中调好（PDF 阅读页不调亮度，不传）
        let brightness: CGFloat? = (settings.useSystemBrightness || book.format == "pdf") ? nil : CGFloat(settings.brightness)
        ReaderPreload.clear()
        // 要跳到笔记、搜索结果的不预排第一页（打开后会跳走，纸面上就不贴排好的页）
        let preparePage: (() -> UIView?)? = (jump == nil && book.format != "pdf")
            ? { ReaderPreload.preparePage(for: book, settings: settings, paperColor: paperColor) }
            : nil
        BookOpener.open(bookID: book.id, slot: slot, fromCover: fromCover, coverImage: cover, paperColor: paperColor,
                        brightness: brightness, preparePage: preparePage) { [weak self] in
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

enum RootTab: Hashable, CaseIterable {
    case bookshelf, notes, stats, mine, search

    var title: String {
        switch self {
        case .bookshelf: return "书架"
        case .notes: return "笔记"
        case .stats: return "统计"
        case .mine: return "我的"
        case .search: return "搜索"
        }
    }

    var symbol: String {
        switch self {
        case .bookshelf: return "books.vertical.fill"
        case .notes: return "bookmark.fill"
        case .stats: return "chart.bar.fill"
        case .mine: return "person.fill"
        case .search: return "magnifyingglass"
        }
    }

    /// 外观主题里 Tab 图标的键
    var key: String {
        switch self {
        case .bookshelf: return "shelf"
        case .notes: return "notes"
        case .stats: return "stats"
        case .mine: return "mine"
        case .search: return "search"
        }
    }
}

/// 底部玻璃标签栏：书架、笔记、统计、我的 + 搜索
struct RootView: View {
    /// 只在点按时读（开书取纸色等），不订阅变化（见 ReaderSettings.shared）
    private var settings: ReaderSettings { .shared }
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var context
    @ObservedObject private var router = AppRouter.shared
    @ObservedObject private var speech = ReadAloudController.shared
    @AppStorage(AppAppearance.key) private var appearanceRaw = 0
    @Query private var books: [Book]
    @State private var tab: RootTab = .bookshelf
    @AppStorage("app.onboarded") private var onboarded = false
    @AppStorage(LaunchPreferences.tabKey) private var launchTab = 0
    @AppStorage(LaunchPreferences.resumeKey) private var resumeLastBook = false
    @State private var launched = false

    @ObservedObject private var themeStore = AppThemeStore.shared
    @Environment(\.colorScheme) private var colorScheme

    private var appTheme: AppTheme { themeStore.theme }
    private var classicBar: Bool { !appTheme.isStandard && appTheme.customization.classicTabBar }
    private var showsSearch: Bool { appTheme.isStandard || appTheme.customization.showsSearchTab }
    @ObservedObject private var tabBarVisibility = RootTabBarVisibility.shared
    /// 界面字体：已应用到各页面的字体。换字体后在切换标签或回到前台时重建一次页面（不在设置页里重建，免得退回上一级）
    @State private var appliedFont: String? = ThemeFontRuntime.name

    var body: some View {
        content
            .environment(\.appTheme, appTheme)
    }

    private var content: some View {
        tabs
            .id(appliedFont ?? "")
            .onChange(of: tab) { _, _ in applyFontIfNeeded() }
            .onChange(of: showsSearch) { _, shows in
                if !shows, tab == .search { tab = .bookshelf }
            }
            .overlay(alignment: .bottom) {
                if classicBar, tabBarVisibility.hiddenCount == 0 {
                    ClassicTabBar(selection: $tab, tabs: visibleTabs) { item in tabIcon(item, baked: false) }
                }
            }
            .modifier(AppThemeChrome(foreground: false))
            .modifier(ThemeLaunchHost())
            .fullScreenCover(item: $router.openBook) { book in
                Group {
                    if book.format == "pdf" {
                        PDFReaderView(book: book, settings: settings) { router.close() }
                    } else {
                        ReaderView(book: book, settings: settings) { router.close() }
                    }
                }
                .environment(\.themeInReader, true)
                .modifier(AppThemeForeground())
                // 阅读页（以及从它弹出的目录、设置等）挂在 AppThemeChrome 外面，拿不到主题强调色：在这里补上
                .modifier(ThemeTintModifier())
                .preferredColorScheme(AppAppearance(rawValue: appearanceRaw)?.scheme)
            }
            .preferredColorScheme(AppAppearance(rawValue: appearanceRaw)?.scheme)
            .sheet(isPresented: Binding(get: { !onboarded && router.openBook == nil }, set: { if !$0 { onboarded = true } })) {
                OnboardingView { onboarded = true }
                    .modifier(AppThemeForeground())
                    .modifier(ThemeTintModifier())
                    .interactiveDismissDisabled()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    applyFontIfNeeded()
                    BackupManager.autoBackupIfNeeded(context: context)
                    ReadingReminderStore.shared.reschedule()
                } else {
                    ReadingStatsStore.shared.save()
                    if phase == .background { ReadingReminderStore.shared.reschedule() }
                }
            }
            .task { BackupManager.autoBackupIfNeeded(context: context) }
            .task { await handleLaunch() }
    }

    private func applyFontIfNeeded() {
        let name = ThemeFontRuntime.name
        if name != appliedFont { appliedFont = name }
    }

    private var visibleTabs: [RootTab] {
        showsSearch ? RootTab.allCases : RootTab.allCases.filter { $0 != .search }
    }

    @ViewBuilder
    private var tabs: some View {
        if #available(iOS 18, *) {
            TabView(selection: $tab) {
                Tab(value: RootTab.bookshelf) { BookshelfView().modifier(ClassicTabContent(classic: classicBar, openSpeaking: { openSpeakingBook() })) } label: { tabLabel(.bookshelf) }
                Tab(value: RootTab.notes) { NotesView().modifier(ClassicTabContent(classic: classicBar, openSpeaking: { openSpeakingBook() })) } label: { tabLabel(.notes) }
                Tab(value: RootTab.stats) { StatsView().modifier(ClassicTabContent(classic: classicBar, openSpeaking: { openSpeakingBook() })) } label: { tabLabel(.stats) }
                Tab(value: RootTab.mine) { MineView().modifier(ClassicTabContent(classic: classicBar, openSpeaking: { openSpeakingBook() })) } label: { tabLabel(.mine) }
                // 用 hidden 而不是 if 增删：标签栏结构不变，开关「显示搜索按钮」立即生效且不重置各页面
                Tab(value: RootTab.search, role: .search) {
                    LibrarySearchView().modifier(ClassicTabContent(classic: classicBar, openSpeaking: { openSpeakingBook() }))
                } label: { tabLabel(.search) }
                .hidden(!showsSearch)
            }
            .modifier(TabBarMinimizeModifier(enabled: !appTheme.isStandard && appTheme.customization.tabBarMinimizesOnScroll))
        } else {
            TabView(selection: $tab) {
                BookshelfView().modifier(ClassicTabContent(classic: classicBar, openSpeaking: { openSpeakingBook() })).tabItem { tabLabel(.bookshelf) }.tag(RootTab.bookshelf)
                NotesView().modifier(ClassicTabContent(classic: classicBar, openSpeaking: { openSpeakingBook() })).tabItem { tabLabel(.notes) }.tag(RootTab.notes)
                StatsView().modifier(ClassicTabContent(classic: classicBar, openSpeaking: { openSpeakingBook() })).tabItem { tabLabel(.stats) }.tag(RootTab.stats)
                MineView().modifier(ClassicTabContent(classic: classicBar, openSpeaking: { openSpeakingBook() })).tabItem { tabLabel(.mine) }.tag(RootTab.mine)
                if showsSearch {
                    LibrarySearchView().modifier(ClassicTabContent(classic: classicBar, openSpeaking: { openSpeakingBook() })).tabItem { tabLabel(.search) }.tag(RootTab.search)
                }
            }
        }
    }

    /// 标签：经典主题或没改 Tab 栏设置时用系统图标；改了图标、大小或隐藏文字时按外观主题绘制
    @ViewBuilder
    private func tabLabel(_ item: RootTab) -> some View {
        let custom = appTheme.customization
        // 经典主题用系统图标；外观主题一律用下面画好颜色的图标（选中 = 强调色），不依赖标签栏着色
        let plain = appTheme.isStandard
        if plain {
            Label(item.title, systemImage: item.symbol)
        } else if custom.showTabLabels {
            Label { Text(item.title) } icon: { tabIcon(item) }
        } else {
            tabIcon(item)
        }
    }

    /// baked：系统标签栏里直接把颜色画进图标（iOS 26 的标签栏不给自定义图片上色，模板图也会画成黑色）；
    /// 经典底栏自己用 foregroundStyle 上色，保持模板图
    private func tabIcon(_ item: RootTab, baked: Bool = true) -> Image {
        let custom = appTheme.customization
        let state = ThemeTabIconState.state(selected: tab == item, dark: colorScheme == .dark)
        let size = appTheme.isStandard ? 24 : CGFloat(custom.tabIconSize)
        if !appTheme.isStandard, let id = custom.tabIcon(item.key, state: state),
           let image = ThemeAssetStore.shared.image(for: id) {
            return Image(uiImage: TabIconRenderer.fit(image, side: size))
        }
        let symbol = TabIconRenderer.symbol(item.symbol, size: size)
        guard baked, !appTheme.isStandard else { return Image(uiImage: symbol).renderingMode(.template) }
        let palette = ResolvedAppPalette(theme: appTheme, dark: colorScheme == .dark)
        let color = UIColor(tab == item ? palette.accent : palette.primary)
        return Image(uiImage: symbol.withTintColor(color, renderingMode: .alwaysOriginal)).renderingMode(.original)
    }

    /// 启动页面、启动时继续阅读（其他设置），只在冷启动时执行一次
    private func handleLaunch() async {
        guard !launched else { return }
        launched = true
        switch launchTab {
        case 1: tab = .notes
        case 2: tab = .stats
        default: tab = .bookshelf
        }
        // 回收站：超过 30 天的书启动时彻底删除（v0.62.0）
        BookTrash.shared.purgeExpired()
        // 启动时继续阅读：打开最近读的那本「正在读」的书（读完、弃置、想读的书不会被自动打开；v0.63.0 起私密书架隐藏着的书也不会）
        guard resumeLastBook, onboarded, router.openBook == nil,
              let book = PrivateShelf.shared.visible(books).filter({ $0.lastReadAt != nil && $0.effectiveStatus == .reading })
                .max(by: { ($0.lastReadAt ?? .distantPast) < ($1.lastReadAt ?? .distantPast) }) else { return }
        // 等界面先出来再开书
        try? await Task.sleep(nanoseconds: 450_000_000)
        guard router.openBook == nil else { return }
        let dark = UITraitCollection.current.userInterfaceStyle == .dark
        router.open(book, paperColor: settings.effectivePalette(systemDark: dark).backgroundColor, fromCover: false)
    }

    private func openSpeakingBook() {
        guard let id = speech.bookID, let book = books.first(where: { $0.id == id }) else {
            speech.stop()
            return
        }
        let open = {
            router.open(book, paperColor: settings.effectivePalette(systemDark: UITraitCollection.current.userInterfaceStyle == .dark).backgroundColor,
                        fromCover: tab == .bookshelf)
        }
        // v0.63.1（A3）：私密书架藏着这本书时，先验证解锁再打开
        let privacy = PrivateShelf.shared
        guard privacy.isHidden(book.id) else {
            open()
            return
        }
        privacy.unlock { ok, _ in
            if ok { open() }
        }
    }
}

/// 每个标签页的外壳：经典底栏（隐藏系统标签栏，底部留出自绘底栏的位置）+ 听书迷你播放条。
/// 底部避让收归这一处：迷你播放条是底部安全区的一层，叠在标签栏 / 经典底栏之上；
/// 页面自己的批量操作条（safeAreaInset）再叠在它上面，列表底部也自动让出位置，三者不再互相压住，
/// 各页面不用再写死底部留白。
struct ClassicTabContent: ViewModifier {
    let classic: Bool
    /// 点迷你播放条：回到正在朗读的书
    var openSpeaking: () -> Void = {}
    @ObservedObject private var visibility = RootTabBarVisibility.shared
    @ObservedObject private var speech = ReadAloudController.shared
    @ObservedObject private var router = AppRouter.shared

    func body(content: Content) -> some View {
        // 非经典底栏时不写 toolbar(.automatic)：写在页面栈外层会压过二级页面的 .hidden，二级页面底栏藏不掉
        content
            // 文字颜色只给页面内容，不给标签栏（见 AppThemeChrome.foreground）
            .modifier(AppThemeForeground())
            .modifier(ClassicSystemBarHidden(hidden: classic))
            // 内层：迷你播放条（在经典底栏之上）
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if speech.isActive, router.openBook == nil {
                    ReadAloudMiniBar(speech: speech, onOpen: openSpeaking)
                        .modifier(AppThemeForeground())
                        .frame(maxWidth: 560)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 8)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            // 外层：经典底栏占的位置（贴着屏幕底）
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if classic, visibility.hiddenCount == 0 { Color.clear.frame(height: ClassicTabBar.height) }
            }
            .animation(.easeOut(duration: 0.22), value: speech.isActive)
    }
}

private struct ClassicSystemBarHidden: ViewModifier {
    let hidden: Bool
    func body(content: Content) -> some View {
        if hidden { content.toolbar(.hidden, for: .tabBar) } else { content }
    }
}

/// App 内所有 NavigationLink 推入的页面都隐藏底栏（参照 主流阅读软件 的同名包装）
struct NavigationLink<Label: View, Destination: View>: View {
    private let destination: Destination
    private let label: Label

    init(@ViewBuilder destination: () -> Destination, @ViewBuilder label: () -> Label) {
        self.destination = destination()
        self.label = label()
    }

    var body: some View {
        SwiftUI.NavigationLink {
            destination.hidesRootTabBar()
        } label: {
            label
        }
    }
}

/// 二级页面不显示底栏（参照 主流阅读软件：推入设置、详情等页面时隐藏底栏，内容不被悬浮底栏挡住）
@MainActor
final class RootTabBarVisibility: ObservableObject {
    static let shared = RootTabBarVisibility()
    @Published private(set) var hiddenCount = 0

    func push() { hiddenCount += 1 }
    func pop() { hiddenCount = max(0, hiddenCount - 1) }
}

private struct HidesRootTabBarModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .toolbar(.hidden, for: .tabBar)
            .onAppear { RootTabBarVisibility.shared.push() }
            .onDisappear { RootTabBarVisibility.shared.pop() }
    }
}

extension View {
    func hidesRootTabBar() -> some View {
        modifier(HidesRootTabBarModifier())
    }
}

/// 经典底栏（外观主题 › Tab 栏 › 经典底栏）：不透明材质、顶部细线、图标在上文字在下
struct ClassicTabBar: View {
    static let height: CGFloat = 50
    @Binding var selection: RootTab
    let tabs: [RootTab]
    let icon: (RootTab) -> Image
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs, id: \.self) { item in
                Button {
                    selection = item
                } label: {
                    VStack(spacing: 2) {
                        icon(item)
                        if theme.customization.showTabLabels {
                            Text(item.title).font(.system(size: 10, weight: .medium))
                        }
                    }
                    .foregroundStyle(selection == item ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
            }
        }
        .frame(height: Self.height)
        .background(.bar, ignoresSafeAreaEdges: .bottom)
        .overlay(alignment: .top) {
            Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 0.5)
        }
    }
}

/// Tab 图标：SF 符号按大小渲染（跟随强调色），自定义图片缩放后按原色显示
enum TabIconRenderer {
    static func symbol(_ name: String, size: CGFloat) -> UIImage {
        let config = UIImage.SymbolConfiguration(pointSize: size * 0.78, weight: .semibold)
        return (UIImage(systemName: name, withConfiguration: config) ?? UIImage()).withRenderingMode(.alwaysTemplate)
    }

    static func fit(_ image: UIImage, side: CGFloat) -> UIImage {
        let scale = min(side / max(image.size.width, 1), side / max(image.size.height, 1))
        let target = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        let rendered = UIGraphicsImageRenderer(size: target).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return rendered.withRenderingMode(.alwaysOriginal)
    }
}

/// 底栏下滑收起（iOS 26，外观主题 › Tab 栏）
struct TabBarMinimizeModifier: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.tabBarMinimizeBehavior(enabled ? .onScrollDown : .never)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// 打开书籍时用的纸张颜色
extension ReaderSettings {
    func paperColor(for scheme: ColorScheme) -> UIColor {
        effectivePalette(systemDark: scheme == .dark).backgroundColor
    }
}
