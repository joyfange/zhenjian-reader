import SwiftUI
import UIKit
import SwiftData
import Combine

struct ReaderView: View {
    @ObservedObject var settings: ReaderSettings
    @StateObject private var vm: ReaderViewModel
    @ObservedObject private var replaceRules = ReplaceRuleStore.shared
    @ObservedObject private var titleLibrary = ChapterTitleLibrary.shared
    @ObservedObject private var titleFonts = TitleFontDownloader.shared
    @AppStorage(ReaderOrientation.key) private var orientationRaw = 0
    @ObservedObject private var highlightRules = ReaderHighlightStore.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var originalBrightness: CGFloat?
    /// 合书时提前把状态栏淡入：书合上露出书架时状态栏已经在，不会晚半秒才「跳」出来
    @State private var closingStatusBar = false
    /// 休息提醒：这一段连续阅读从什么时候开始、上次翻页是什么时候
    @State private var restAnchor = Date()
    @State private var lastTurnAt = Date()
    @ObservedObject private var reminders = ReadingReminderStore.shared
    private let onClose: () -> Void

    init(book: Book, settings: ReaderSettings, onClose: @escaping () -> Void) {
        self.settings = settings
        self.onClose = onClose
        // 这本书正在后台朗读：沿用那个模型，打开就停在读到的位置
        // 开书动画里已经排好第一页的模型（v0.61.2）：直接用，打开就是排好的那一页
        _vm = StateObject(wrappedValue: ReadAloudController.shared.readerModel(for: book)
                          ?? ReaderPreload.take(for: book) ?? ReaderViewModel(book: book))
    }

    private var systemDark: Bool { colorScheme == .dark }
    private var palette: ReaderPalette { settings.effectivePalette(systemDark: systemDark) }

    private func close() {
        if !BookCloser.close() { onClose() }
    }

    /// 从笔记页、搜索页打开时跳到对应位置
    private func consumeJump() {
        guard vm.isConfigured, let jump = AppRouter.shared.takeJump(for: vm.book.id) else { return }
        vm.attach(modelContext)
        switch jump {
        case .annotation(let id):
            if let annotation = vm.annotations.first(where: { $0.id == id }) { vm.open(annotation) }
        case .search(let hit, let query):
            vm.open(hit, query: query)
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let geometry = PageGeometry(
                size: CGSize(width: proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing,
                             height: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom),
                insets: UIEdgeInsets(top: proxy.safeAreaInsets.top, left: proxy.safeAreaInsets.leading,
                                     bottom: proxy.safeAreaInsets.bottom, right: proxy.safeAreaInsets.trailing),
                margin: CGFloat(settings.margin),
                verticalMargin: CGFloat(settings.verticalMargin),
                showHeader: settings.showHeader,
                showFooter: settings.showFooter,
                tips: settings.tipConfig)
            let style = settings.layoutStyle(systemDark: systemDark, replaceRevision: replaceRules.revision,
                                             chapterTitle: titleLibrary.effectiveStyle(bookID: vm.book.id.uuidString, format: vm.book.format),
                                             highlightRules: highlightRules.activeRules(bookID: vm.book.id.uuidString))
            ZStack {
                Color(uiColor: palette.backgroundColor).ignoresSafeArea()
                if vm.isConfigured {
                    PagedReaderView(vm: vm, style: settings.pageTurn)
                        .id("\(settings.pageTurn.rawValue)-\(vm.isVertical)")
                        .ignoresSafeArea()
                        .onAppear {
                            DispatchQueue.main.async { BookTransitionCenter.shared.readerReady = true }
                        }
                }
                ReaderMenu(vm: vm, settings: settings, systemDark: systemDark) { close() }
                    .allowsHitTesting(vm.showMenu)
                ReadAloudCapsule(vm: vm, speech: vm.speech, barsVisible: vm.showMenu)
                    .readerChrome(dark: palette.isDark)
                AutoPageBar(vm: vm)
                    .readerChrome(dark: palette.isDark)
                ReadAloudFollowPrompt(vm: vm, speech: vm.speech)
                    .readerChrome(dark: palette.isDark)
                if vm.showReadAloud {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture { vm.showReadAloud = false }
                    VStack {
                        Spacer()
                        ReadAloudPanel(vm: vm, speech: vm.speech) { vm.showReadAloud = false }
                            .readerOverlayFrame(vm, ReaderViewModel.OverlayKey.readAloud)
                    }
                    // 只滑入、不叠透明度渐变（v0.64.3）：整块玻璃面板边滑边淡入时和后面的正文叠成重影；面板本来就从底边出来
                    .transition(.move(edge: .bottom))
                    .readerChrome(dark: palette.isDark)
                }
                if let toast = vm.bookmarkToast {
                    VStack {
                        BookmarkToastView(added: toast.added)
                            .padding(.top, 8)
                            .transition(.move(edge: .top).combined(with: .opacity))
                        Spacer()
                    }
                    .readerChrome(dark: palette.isDark)
                    .allowsHitTesting(false)
                    .task(id: toast.id) {
                        try? await Task.sleep(nanoseconds: 1_400_000_000)
                        if vm.bookmarkToast?.id == toast.id { vm.bookmarkToast = nil }
                    }
                }
                if let toast = vm.toast {
                    VStack {
                        ReaderToastView(toast: toast)
                            .padding(.top, 8)
                            .transition(.move(edge: .top).combined(with: .opacity))
                        Spacer()
                    }
                    .readerChrome(dark: palette.isDark)
                    .allowsHitTesting(false)
                    .task(id: toast.id) {
                        try? await Task.sleep(nanoseconds: UInt64(toast.seconds * 1_000_000_000))
                        if vm.toast?.id == toast.id { vm.toast = nil }
                    }
                }
                JumpBackPill(vm: vm, speech: vm.speech)
                    .readerChrome(dark: palette.isDark)
                if vm.selection != nil {
                    SelectionBarHost(vm: vm)
                        .transition(.opacity)
                        .readerChrome(dark: palette.isDark)
                }
                if let peek = vm.notePeek {
                    NotePeekBubble(vm: vm, peek: peek)
                        .readerChrome(dark: palette.isDark)
                        .transition(.opacity)
                }
                // 排版浮窗（v0.61.0）：浮在真实页面上改正文、页边距、页眉页脚
                if let section = vm.layoutPanel {
                    ReaderLayoutPanel(vm: vm, settings: settings, systemDark: systemDark, initial: section)
                        .readerChrome(dark: palette.isDark)
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                }
            }
            .animation(.spring(response: 0.34, dampingFraction: 0.9), value: vm.layoutPanel != nil)
            .animation(.easeOut(duration: 0.2), value: vm.selection)
            .animation(.easeOut(duration: 0.16), value: vm.notePeek)
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: vm.bookmarkToast?.id)
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: vm.toast?.id)
            .animation(.easeOut(duration: 0.22), value: vm.showMenu)
            .animation(.spring(response: 0.34, dampingFraction: 0.88), value: vm.showReadAloud)
            .onAppear { vm.configure(geometry: geometry, style: style) }
            // 排版参数变化（拖滑杆时每一格都会变）：合并成最多约每 0.1 秒重排一次，最后一次一定会排（v0.60.9）
            .onChange(of: geometry) { _, newValue in
                vm.requestConfigure(geometry: newValue, style: style)
            }
            .onChange(of: style) { _, newValue in
                vm.requestConfigure(geometry: geometry, style: newValue)
            }
        }
        .background {
            ReaderCloseGesture(bookID: vm.book.id, paperColor: palette.backgroundColor, onClose: onClose)
                .frame(width: 0, height: 0)
        }
        .statusBarHidden(!closingStatusBar)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            vm.attach(modelContext)
            vm.prepareForDisplay()
            // 后台在读另一本书：打开这本时停掉，免得两本书的朗读控制混在一起
            if vm.speech.isActive, vm.speech.vm !== vm { vm.speech.stop() }
            vm.speech.screenBaseline = { [settings] in settings.keepScreenOn }
            vm.speech.setReaderVisible(true)
            ReadingStatsStore.shared.resetListeningMark()
            ReadingStatsStore.shared.beginReading(vm.book.id)
            vm.dismissJumpOrigin()
            restAnchor = Date()
            lastTurnAt = Date()
            if let before = BookTransitionCenter.shared.takeBrightnessBeforeOpen() {
                // 翻书动画的后半段已经把亮度调到阅读亮度（v0.61.2）：记下原来的亮度，合书时调回去；这里不再调，正文出现后不会再暗一下
                originalBrightness = before
                UIApplication.shared.isIdleTimerDisabled = settings.keepScreenOn || (vm.speech.isActive && vm.speech.wakeLock)
            } else if !BookOpener.isAnimating {
                applyScreenSettings(duration: 0.3)
            }
            OrientationLock.apply(ReaderOrientation.current.mask)
            consumeJump()
        }
        .onDisappear {
            // 退出阅读页不停止朗读（书架底部有迷你播放条，锁屏也能控制）
            vm.speech.setReaderVisible(false)
            vm.stopAutoPage()
            ReadingStatsStore.shared.endReading()
            ReadingReminderStore.shared.noteLastBook(vm.book.title, id: vm.book.id)
            ReadingReminderStore.shared.reschedule()
            restoreScreenSettings()
            OrientationLock.apply(.portrait)
            // 退出阅读页时立刻存下阅读进度（不等 SwiftData 自动保存）
            try? modelContext.save()
        }
        .onChange(of: orientationRaw) { _, _ in OrientationLock.apply(ReaderOrientation.current.mask) }
        .onChange(of: vm.position) { _, _ in
            // 停在一页超过 10 分钟（走开了）再翻页：重新计连续阅读时间
            if Date().timeIntervalSince(lastTurnAt) > 600 { restAnchor = Date() }
            lastTurnAt = Date()
        }
        .task(id: reminders.restOn) {
            guard reminders.restOn else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard !Task.isCancelled, UIApplication.shared.applicationState == .active else { continue }
                let now = Date()
                if now.timeIntervalSince(lastTurnAt) > 600 {
                    restAnchor = now
                    continue
                }
                let minutes = reminders.restMinutes
                if now.timeIntervalSince(restAnchor) >= Double(minutes * 60) {
                    restAnchor = now
                    vm.showToast("已经连续读了 \(minutes) 分钟，看看远处、休息一下眼睛吧", icon: "eye", seconds: 5)
                }
            }
        }
        .onChange(of: vm.isConfigured) { _, configured in
            if configured { consumeJump() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                ReadingStatsStore.shared.beginReading(vm.book.id)
                restAnchor = Date()
                lastTurnAt = Date()
            } else {
                ReadingStatsStore.shared.endReading()
                // 切到后台：立刻存下阅读进度，之后被系统结束或划掉也不会回到旧位置
                if phase == .background { try? modelContext.save() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: BookCloser.willClose)) { _ in
            // 合书动画一开始就把亮度慢慢调回系统值，免得回到书架后才突然变亮
            // 和合书动画同步把亮度调回去：书合上、书架露出来时正好是原来的亮度
            restoreScreenSettings(duration: BookFlipCurve.closeDuration)
            // 只在刘海 / 灵动岛机型上提前显示：那里状态栏显隐不改变安全区，阅读页不会因此重新排版；
            // 没有刘海的机型（状态栏隐藏时顶部安全区为 0）保持原样
            if (BookOpener.keyWindow()?.safeAreaInsets.top ?? 0) > 1 {
                withAnimation(.easeOut(duration: BookFlipCurve.closeDuration * 0.6)) { closingStatusBar = true }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: BookOpener.willPlayOpen)) { _ in
            // 和翻书动画同步调亮度：书翻开到满屏时正好到阅读亮度，不会先出现再「由暗变亮」
            applyScreenSettings(duration: BookFlipCurve.openDuration)
        }
        .onReceive(NotificationCenter.default.publisher(for: BookOpener.didFinishOpen)) { _ in
            if originalBrightness == nil { applyScreenSettings(duration: 0.2) }
            // 开书动画结束后再预热朗读（不和开书抢时间）
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { vm.speech.prewarm(with: vm) }
        }
        // 呼出菜单时预热朗读：点「听书」时语音引擎已经载入（v0.61.1）
        .onChange(of: vm.showMenu) { _, shown in
            if shown { vm.speech.prewarm(with: vm) }
        }
        .onChange(of: settings.keepScreenOn) { _, _ in applyScreenSettings() }
        .onChange(of: settings.useSystemBrightness) { _, _ in applyScreenSettings() }
        .onChange(of: settings.brightness) { _, _ in applyScreenSettings() }
        .sheet(isPresented: $vm.showSearch) {
            BookSearchView(vm: vm)
                .readerHalfSheet()
        }
        .sheet(isPresented: $vm.showReplaceRules) {
            NavigationStack {
                ReplaceRulesView(bookTitle: vm.book.title)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("完成") { vm.showReplaceRules = false }.fontWeight(.semibold)
                        }
                    }
            }
            .readerHalfSheet()
        }
        .sheet(item: $vm.replaceDraft) { rule in
            ReplaceRuleEditor(rule: rule, groups: ReplaceRuleStore.shared.groups, bookTitle: vm.book.title) {
                ReplaceRuleStore.shared.save($0)
            }
            .glassSheetBackground()
        }
        .sheet(item: $vm.noteEditing) { annotation in
            NoteEditor(annotation: annotation, knownTags: vm.knownTags) { note, color, style in
                vm.update(annotation, note: note, color: color, style: style)
            }
                .presentationDetents([.medium, .large])
                .glassSheetBackground()
        }
        .sheet(isPresented: $vm.showNoteSettings) {
            NoteStyleSettingsView(layout: vm.style) { vm.refreshDecorations() }
                .presentationDetents([.medium, .large])
                // 半屏时背景不压暗：改划线颜色、粗细时能直接看到页面上的划线
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .glassSheetBackground()
        }
        .sheet(isPresented: $vm.showTOC) {
            TOCView(vm: vm)
                .readerHalfSheet()
        }
        .sheet(isPresented: $vm.showSettings) {
            ReaderSettingsSheet(settings: settings, isEPUB: ["epub", "mobi"].contains(vm.book.format), systemDark: systemDark,
                                focus: vm.settingsFocus, sampleTitle: vm.currentChapterTitle, bookID: vm.book.id.uuidString,
                                bookTitle: vm.book.title,
                                sampleBody: vm.currentChapterSample, bookChapters: vm.chapterTitles,
                                chapterSource: vm.titleChapterSource)
                .readerSettingsSheet(detent: $vm.settingsDetent)
        }
    }

    private var screen: UIScreen? { BookOpener.keyWindow()?.windowScene?.screen }

    /// 阅读亮度直接调屏幕亮度（和以前一样能调到最亮）；只在阅读页露出来以后调，合书一开始就调回去，
    /// 所以书架在开书、合书时都保持原来的亮度
    private func applyScreenSettings(duration: TimeInterval = 0) {
        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenOn || (vm.speech.isActive && vm.speech.wakeLock)
        guard let screen else { return }
        if settings.useSystemBrightness {
            if let original = originalBrightness {
                BrightnessRamp.set(original, on: screen, duration: 0.3)
                originalBrightness = nil
            }
        } else {
            if originalBrightness == nil { originalBrightness = screen.brightness }
            BrightnessRamp.set(CGFloat(min(max(settings.brightness, 0.02), 1)), on: screen, duration: duration)
        }
    }

    private func restoreScreenSettings(duration: TimeInterval = 0.3) {
        UIApplication.shared.isIdleTimerDisabled = false
        if let original = originalBrightness, let screen {
            BrightnessRamp.set(original, on: screen, duration: duration)
        }
        originalBrightness = nil
    }
}

/// 开书时预先排好的阅读模型（v0.61.2）：翻书途中在主线程上排好第一页（翻书的关键帧在渲染进程里播，不受影响），
/// 第一页贴在纸面上，书翻开时落在正文上；阅读页出现时直接用这个已经排好的模型，不再先出现一整屏空白纸再排版
@MainActor
enum ReaderPreload {
    private static var prepared: ReaderViewModel?
    /// 纸面上那一页的控制器（保持到动画结束）
    private static var pageController: UIViewController?

    static func clear() {
        prepared = nil
        pageController = nil
    }

    /// 阅读页创建模型时取走（只取一次，书对不上就丢掉）
    static func take(for book: Book) -> ReaderViewModel? {
        defer { prepared = nil; pageController = nil }
        guard let vm = prepared, vm.book.id == book.id else { return nil }
        return vm
    }

    /// 按阅读页同样的尺寸和排版排好这本书当前这一页，返回铺满屏幕的页面视图；对不上（横屏、主题颜色不同）时返回 nil，
    /// 这时照旧只显示纸色，阅读页自己排版
    static func preparePage(for book: Book, settings: ReaderSettings, paperColor: UIColor) -> UIView? {
        guard let window = BookOpener.appWindow(), window.bounds.width > 1,
              ReaderOrientation.current != .landscape, window.bounds.height > window.bounds.width else { return nil }
        // 系统深浅色：哪个算出来的纸色和开书时传进来的一样就用哪个（和阅读页的 colorScheme 一致）
        let paper = RGBAColor(paperColor)
        func matches(_ dark: Bool) -> Bool {
            let color = RGBAColor(settings.effectivePalette(systemDark: dark).backgroundColor)
            return abs(color.red - paper.red) < 0.004 && abs(color.green - paper.green) < 0.004
                && abs(color.blue - paper.blue) < 0.004
        }
        let traitDark = window.traitCollection.userInterfaceStyle == .dark
        let systemDark: Bool
        if matches(traitDark) { systemDark = traitDark } else if matches(!traitDark) { systemDark = !traitDark } else { return nil }

        // 和 ReaderView 的 GeometryReader 一样：整屏尺寸 + 安全区。阅读页隐藏状态栏：有刘海 / 灵动岛的机型顶部安全区不变，
        // 没有刘海的机型（顶部只有状态栏那 20pt）变成 0。对不上也没关系：阅读页出现时按真实尺寸重排，阅读位置保持不变
        var insets = window.safeAreaInsets
        if insets.top <= 24 { insets.top = 0 }
        let geometry = PageGeometry(size: window.bounds.size, insets: insets,
                                    margin: CGFloat(settings.margin),
                                    verticalMargin: CGFloat(settings.verticalMargin),
                                    showHeader: settings.showHeader,
                                    showFooter: settings.showFooter,
                                    tips: settings.tipConfig)
        let style = settings.layoutStyle(systemDark: systemDark, replaceRevision: ReplaceRuleStore.shared.revision,
                                         chapterTitle: ChapterTitleLibrary.shared.effectiveStyle(bookID: book.id.uuidString, format: book.format),
                                         highlightRules: ReaderHighlightStore.shared.activeRules(bookID: book.id.uuidString))
        let speaking = ReadAloudController.shared.readerModel(for: book)
        let vm = speaking ?? ReaderViewModel(book: book)
        if let context = book.modelContext { vm.attach(context) }
        vm.configure(geometry: geometry, style: style)
        guard vm.isConfigured else { return nil }
        if speaking == nil { prepared = vm }
        let controller = PageContentViewController(content: vm.content(for: vm.position), geometry: vm.geometry,
                                                   palette: vm.style.palette)
        controller.view.frame = CGRect(origin: .zero, size: geometry.size)
        controller.view.layoutIfNeeded()
        pageController = controller
        return controller.view
    }
}

/// 屏幕亮度渐变（系统亮度没有动画，直接赋值会一下跳亮）
@MainActor
enum BrightnessRamp {
    private static var timer: Timer?

    static func set(_ target: CGFloat, on screen: UIScreen, duration: TimeInterval = 0.4) {
        timer?.invalidate()
        timer = nil
        let start = screen.brightness
        guard duration > 0, abs(start - target) > 0.01 else {
            screen.brightness = target
            return
        }
        let began = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { timer in
            MainActor.assumeIsolated {
                let t = min(Date().timeIntervalSince(began) / duration, 1)
                let eased = t * t * (3 - 2 * t)
                screen.brightness = start + (target - start) * CGFloat(eased)
                if t >= 1 {
                    timer.invalidate()
                    if BrightnessRamp.timer === timer { BrightnessRamp.timer = nil }
                }
            }
        }
    }
}

// MARK: - 菜单

struct ReaderMenu: View {
    @ObservedObject var vm: ReaderViewModel
    @ObservedObject var settings: ReaderSettings
    let systemDark: Bool
    var onClose: () -> Void
    @Environment(\.appTheme) private var appTheme
    /// 轻点右上角封面 / 书名胶囊展开的书籍卡片
    @State private var showsBookCard = false
    /// 底栏「设置」：在底部卡片里换成样式面板（参照 主流阅读软件 的「大小」面板）
    @State private var showsStylePanel = false
    @State private var showsSpacing = false
    @State private var fonts: [ImportedFont] = []
    /// 正在拖的滑杆（字号、亮度、章节进度、间距）：只用来让「菜单自动隐藏」在拖动时不计时。
    /// v0.64.3 起拖动时面板不再淡出（见 DragFocusModifier）
    @State private var draggingRow: String?
    /// 菜单自动隐藏：每次在菜单上操作都会重新计时
    @State private var menuActivity = 0
    @AppStorage(ReaderMenuAutoHide.key) private var menuAutoHide = false
    /// 正在从底栏换到样式面板（底栏用快速淡出，不和样式面板叠成重影）
    @State private var swappingPanel = false
    /// 正在从菜单交给别的浮层（朗读设置、排版浮窗）：菜单很快淡掉，不和新浮层一个滑下一个滑上叠成重影（v0.64.3）
    @State private var handingOff = false

    private var isDark: Bool { settings.effectivePalette(systemDark: systemDark).isDark }

    /// 外观主题 › 界面效果 › 进度条跟随外观：滑杆用主题强调色
    /// 关着时滑杆保持系统蓝（阅读页现在整体跟随主题强调色，这里要明确写出来，否则关掉也会跟着主题变）
    private var sliderTint: Color? {
        guard !appTheme.isStandard else { return nil }
        guard appTheme.customization.progressBarFollowsTheme else { return Color(uiColor: .systemBlue) }
        return AppThemeColor.color(appTheme.swatches(dark: isDark).accent)
    }

    var body: some View {
        VStack(spacing: 0) {
            if vm.showMenu {
                VStack(spacing: 0) {
                    topBar
                    if showsBookCard {
                        bookCard
                            .compositingGroup()
                            .transition(.scale(scale: 0.72, anchor: .topTrailing).combined(with: .opacity))
                            .zIndex(1)
                    }
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    if showsBookCard {
                        showsBookCard = false
                    } else {
                        vm.showMenu = false
                    }
                }
            if vm.showMenu {
                Group {
                    if showsStylePanel {
                        stylePanel
                            .transition(stylePanelTransition)
                    } else {
                        // 换成样式面板时底栏很快淡掉、不往下滑（v0.60.9）：以前两块半透明的玻璃面板同时一个滑下一个滑上，
                        // 叠在一起像重影；收起菜单时照旧滑下去
                        bottomPanel
                            .transition(bottomPanelTransition)
                    }
                }
                // 「进度条跟随外观」只管滑杆（见各 Slider 的 .tint(sliderTint)）；其余图标、开关跟随主题强调色
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: showsBookCard)
        .animation(.easeOut(duration: 0.22), value: showsStylePanel)
        .readerChrome(dark: isDark)
        .onChange(of: vm.showMenu) { _, shown in
            // 菜单收起后下次打开回到普通底栏
            if !shown {
                showsBookCard = false
                showsStylePanel = false
                showsSpacing = false
            }
            swappingPanel = false
            handingOff = false
            draggingRow = nil
        }
        .onChange(of: showsStylePanel) { _, _ in draggingRow = nil }
        .onChange(of: showsSpacing) { _, _ in draggingRow = nil }
        // 菜单自动隐藏（我的 › 阅读设置，默认关）：5 秒没碰菜单就收起；打开样式面板、书籍卡片、正在拖滑杆时不收
        .task(id: AutoHideKey(shown: vm.showMenu, activity: menuActivity, busy: showsStylePanel || showsBookCard || draggingRow != nil,
                              enabled: menuAutoHide)) {
            guard menuAutoHide, vm.showMenu, !showsStylePanel, !showsBookCard, draggingRow == nil,
                  !UIAccessibility.isVoiceOverRunning else { return }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled, vm.showMenu, !showsStylePanel, !showsBookCard, draggingRow == nil else { return }
            vm.showMenu = false
        }
        .onAppear { fonts = FontStore.list() }
    }

    private var topBar: some View {
        // 不放进 GlassGroup：玻璃容器会把书名胶囊的玻璃合并到文字上面，书名被盖住只剩一条空玻璃
        Group {
            HStack(spacing: 10) {
                Button(action: onClose) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassPanel(in: Circle(), interactive: true)

                // 书名居中；轻点展开书籍卡片（参照 主流阅读软件）
                VStack(alignment: .center, spacing: 1) {
                    Text(vm.book.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(vm.currentChapterTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .contentShape(Capsule())
                .onTapGesture { showsBookCard.toggle() }
                .glassPanel(in: Capsule())
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("轻点打开书籍卡片")

                // 右上角圆形封面（书签已改为下拉添加，书签按钮收进书籍卡片）
                Button {
                    showsBookCard.toggle()
                } label: {
                    BookCoverView(title: vm.book.title, author: vm.book.author, coverPath: vm.book.coverPath)
                        .frame(width: 40, height: 56)
                        .frame(width: 36, height: 36)
                        .clipShape(Circle())
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassPanel(in: Circle(), interactive: true)
                .accessibilityLabel("书籍卡片")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .simultaneousGesture(TapGesture().onEnded { menuActivity += 1 }, including: menuAutoHide ? .all : .subviews)
    }

    private var brightnessBinding: Binding<Double> {
        Binding(
            get: { settings.brightness },
            set: { value in
                settings.useSystemBrightness = false
                settings.brightness = value
            })
    }

    /// 外观主题 › 阅读界面 › 底栏样式
    @ViewBuilder
    private var bottomPanel: some View {
        if !appTheme.isStandard, appTheme.customization.readerBarStyle == .chat {
            chatBottomPanel
        } else {
            classicBottomPanel
        }
    }

    private var toolbarIconSize: CGFloat {
        appTheme.isStandard ? 19 : CGFloat(appTheme.customization.readerToolbarIconSize)
    }

    /// 工具栏图标：外观主题里为亮色 / 深色选了图片就用图片，否则用系统图标
    @ViewBuilder
    private func toolbarIcon(_ item: ThemeReaderToolbarItem?, symbol: String) -> some View {
        let size = toolbarIconSize
        if !appTheme.isStandard, let item, let id = appTheme.customization.readerToolbarIcon(item, dark: isDark),
           let image = ThemeAssetStore.shared.image(for: id) {
            Image(uiImage: image).resizable().scaledToFit().frame(width: size + 4, height: size + 4)
        } else {
            Image(systemName: symbol).font(.system(size: size))
        }
    }

    /// 聊天输入框式底栏：进度卡片 + 一条胶囊（目录 · 搜索框 · 朗读 · 设置 · 更多）
    private var chatBottomPanel: some View {
        VStack(spacing: 8) {
            VStack(spacing: 12) {
                chapterControls
                brightnessRow
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .collapsibleGlass(collapsed: draggingRow != nil, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            HStack(spacing: 8) {
                chatButton(.toc, symbol: "list.bullet", label: "目录") {
                    vm.showMenu = false
                    vm.showTOC = true
                }
                if isComic { Spacer(minLength: 0) } else {
                Button {
                    vm.showMenu = false
                    vm.showSearch = true
                } label: {
                    HStack(spacing: 8) {
                        toolbarIcon(.search, symbol: "magnifyingglass").foregroundStyle(.secondary)
                        Text("搜索全书").font(.subheadline).foregroundStyle(.tertiary).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .contentShape(Capsule())
                    .glassPanel(in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("搜索正文")
                chatButton(vm.speech.isActive ? nil : .tts, symbol: vm.speech.isActive ? "waveform" : "speaker.wave.2",
                           label: "听书") {
                    if vm.speech.isActive {
                        handOff {
                            vm.showMenu = false
                            vm.showReadAloud = true
                        }
                    } else {
                        vm.showMenu = false
                        vm.speech.start(with: vm)
                    }
                }
                }
                chatButton(.style, symbol: "textformat.size", label: "设置") {
                    openStylePanel()
                }
                Menu {
                    Button {
                        if vm.autoPaging { vm.stopAutoPage() } else { vm.startAutoPage() }
                    } label: {
                        Label(vm.autoPaging ? "停止自动翻页" : "自动翻页", systemImage: vm.autoPaging ? "stop.circle" : "play.circle")
                    }
                    Button {
                        settings.toggleNight(systemDark: systemDark)
                    } label: {
                        Label(isDark ? "日间模式" : "夜间模式", systemImage: isDark ? "sun.max" : "moon")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 46, height: 46)
                        .contentShape(Circle())
                        .glassPanel(in: Circle(), interactive: true)
                }
                .accessibilityLabel("更多")
            }
            .dragFocus("-", dragging: draggingRow)
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .simultaneousGesture(TapGesture().onEnded { menuActivity += 1 }, including: menuAutoHide ? .all : .subviews)
    }

    private func chatButton(_ item: ThemeReaderToolbarItem?, symbol: String, label: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            toolbarIcon(item, symbol: symbol)
                .frame(width: 46, height: 46)
                .contentShape(Circle())
                .glassPanel(in: Circle(), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var classicBottomPanel: some View {
        VStack(spacing: 14) {
            chapterControls
            brightnessRow
            HStack {
                menuButton("目录", item: .toc, icon: "list.bullet") {
                    vm.showMenu = false
                    vm.showTOC = true
                }
                if !isComic {
                    menuButton("搜索", item: .search, icon: "magnifyingglass") {
                        vm.showMenu = false
                        vm.showSearch = true
                    }
                    ReadAloudMenuButton(vm: vm, speech: vm.speech, iconSize: toolbarIconSize,
                                        customIcon: appTheme.isStandard ? nil
                                            : ThemeAssetStore.shared.image(for: appTheme.customization.readerToolbarIcon(.tts, dark: isDark)),
                                        handOff: { open in handOff(open) })
                }
                menuButton(vm.autoPaging ? "停止" : "自动", item: nil, icon: vm.autoPaging ? "stop.circle" : "play.circle") {
                    if vm.autoPaging { vm.stopAutoPage() } else { vm.startAutoPage() }
                }
                menuButton(isDark ? "日间" : "夜间", item: nil, icon: isDark ? "sun.max" : "moon") {
                    settings.toggleNight(systemDark: systemDark)
                }
                menuButton("设置", item: .style, icon: "textformat.size") {
                    openStylePanel()
                }
            }
            .dragFocus("-", dragging: draggingRow)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .collapsibleGlass(collapsed: draggingRow != nil, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .simultaneousGesture(TapGesture().onEnded { menuActivity += 1 }, including: menuAutoHide ? .all : .subviews)
    }

    // MARK: 书籍卡片

    /// 漫画（CBZ）：只有图片，没有文字，文字相关的工具都不显示
    private var isComic: Bool { vm.book.format == "cbz" }

    private var bookCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                BookCoverView(title: vm.book.title, author: vm.book.author, coverPath: vm.book.coverPath)
                    .frame(width: 52, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 5) {
                    Text(vm.book.title).font(.headline).lineLimit(2)
                    if !vm.book.author.isEmpty {
                        Text(vm.book.author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    infoTag("进度", "\(vm.position.chapter + 1) / \(vm.chapters.count) 章 · "
                            + String(format: "%.1f%%", vm.progress(of: vm.position) * 100))
                    infoTag("格式", vm.book.format.uppercased())
                }
                Spacer(minLength: 0)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                // 加书签改为下拉页面；这里放正则高亮
                if !isComic {
                    bookAction("正则高亮", icon: "highlighter",
                               tint: ReaderHighlightStore.shared.enabled ? Color.accentColor : nil) {
                        openSettings(.highlight)
                    }
                }
                bookAction("书签列表", icon: "list.star") {
                    vm.tocTab = 1
                    vm.showMenu = false
                    vm.showTOC = true
                }
                bookAction("笔记", icon: "note.text") {
                    vm.tocTab = 2
                    vm.showMenu = false
                    vm.showTOC = true
                }
                if !isComic {
                    bookAction("替换净化", icon: "wand.and.stars") {
                        vm.showMenu = false
                        vm.showReplaceRules = true
                    }
                }
                bookAction("本章开头", icon: "arrow.up.to.line") {
                    showsBookCard = false
                    vm.jump(toChapter: vm.position.chapter, remember: true)
                }
                bookAction("回到书首", icon: "book.closed") {
                    showsBookCard = false
                    vm.jump(toChapter: 0, remember: true)
                }
                bookAction("复制章节名", icon: "text.quote") {
                    UIPasteboard.general.string = vm.currentChapterTitle
                    showsBookCard = false
                }
                bookAction("复制书名", icon: "doc.on.doc") {
                    UIPasteboard.general.string = vm.book.title
                    showsBookCard = false
                }
            }
        }
        .padding(14)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 560)
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .onTapGesture {}
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .frame(maxWidth: .infinity)
    }

    private func infoTag(_ label: String, _ value: String) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                .foregroundStyle(Color.accentColor)
            Text(value).font(.caption.weight(.medium).monospacedDigit()).lineLimit(1)
        }
    }

    private func bookAction(_ title: String, icon: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 17))
                    .foregroundStyle(tint ?? Color.primary)
                    .frame(height: 22)
                Text(title).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func openLayoutPanel(_ section: ReaderLayoutSection) {
        handOff {
            vm.showMenu = false
            vm.layoutPanel = section
        }
    }

    /// 从菜单打开另一块浮层（朗读设置、排版浮窗）：先把菜单的退场换成快速淡出，下一轮再收菜单、开浮层。
    /// 以前两块大玻璃面板同时一个滑下、一个滑上（或淡入），中间叠在一起，看起来一卡一卡、有重影（v0.64.3）
    private func handOff(_ open: @escaping () -> Void) {
        handingOff = true
        DispatchQueue.main.async { open() }
    }

    private func openSettings(_ focus: ReaderSettingsSheet.Focus) {
        vm.settingsFocus = focus
        vm.showMenu = false
        vm.showSettings = true
    }

    // MARK: 样式面板（参照 主流阅读软件「大小」：字号字体、亮度、浅色 / 深色主题、跟随系统、翻页方式、2×4 入口）

    private var stylePanel: some View {
        Group {
            if showsSpacing {
                spacingPage
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                styleMainPage
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: showsSpacing)
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .frame(maxWidth: 560)
        .collapsibleGlass(collapsed: draggingRow != nil, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .onTapGesture {}
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
    }

    private var styleMainPage: some View {
        let _ = settings.themeRevision
        return VStack(spacing: 12) {
            if !isComic { fontRow }
            brightnessRow
            // 浅色、深色主题合成一行，「自动」（跟随系统深浅色）放在行首：面板矮两行，少挡正文
            themeRow.dragFocus("-", dragging: draggingRow)
            pageModeRow.dragFocus("-", dragging: draggingRow)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                if !isComic {
                    // 间距、页眉页脚改成浮在真实页面上的排版浮窗（v0.61.0），边改边看整页
                    styleTile("间距设置", icon: "text.alignleft") { openLayoutPanel(.body) }
                    styleTile("标题样式", icon: "textformat") { openSettings(.titleStyle) }
                    styleTile("朗读设置", icon: "speaker.wave.2") {
                        handOff {
                            vm.showMenu = false
                            vm.showReadAloud = true
                        }
                    }
                    PopoverMenu(items: ChineseConversion.allCases.map { mode in
                        PopoverMenuItem(title: mode.title, checked: settings.chineseConversion == mode) {
                            settings.chineseConversion = mode
                        }
                    }) {
                        tileLabel(settings.chineseConversion == .off ? "繁简转换" : settings.chineseConversion.title,
                                  icon: "character.book.closed.zh", active: settings.chineseConversion != .off)
                    }
                    .accessibilityLabel("繁简转换")
                    styleTile("文字加粗", icon: "bold", active: settings.boldText) { settings.boldText.toggle() }
                }
                styleTile("页眉页脚", icon: "doc.text") { openLayoutPanel(.header) }
                styleTile("主题背景", icon: "paintpalette") { openSettings(.theme) }
                styleTile("更多设置", icon: "ellipsis.circle") { openSettings(.all) }
            }
            .dragFocus("-", dragging: draggingRow)
        }
    }

    private var fontTitle: String {
        if let name = settings.customFontName {
            return fonts.first(where: { $0.postScriptName == name })?.displayName ?? "导入字体"
        }
        return settings.fontDesign == .system ? "系统字体" : settings.fontDesign.name
    }

    private var fontRow: some View {
        HStack(spacing: 10) {
            Button {
                settings.fontSize = max(12, settings.fontSize - 1)
            } label: {
                Text("小").font(.system(size: 12, weight: .medium)).frame(width: 30, height: 30)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
                    .expandedHitArea(horizontal: 4, vertical: 5)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("字号减小")
            Slider(value: $settings.fontSize, in: 12...40, step: 1, onEditingChanged: dragChanged("font"))
                .tint(sliderTint)
                .accessibilityLabel("字号")
                .accessibilityValue("\(Int(settings.fontSize))")
            Button {
                settings.fontSize = min(40, settings.fontSize + 1)
            } label: {
                Text("大").font(.system(size: 16, weight: .semibold)).frame(width: 30, height: 30)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
                    .expandedHitArea(horizontal: 4, vertical: 5)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("字号增大")
            PopoverMenu(items: fontMenuItems) {
                HStack(spacing: 3) {
                    Text(fontTitle).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                }
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 10)
                .frame(height: 30)
                .frame(maxWidth: 104)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
                .expandedHitArea(vertical: 5)
            }
            .accessibilityLabel("字体")
        }
        .dragFocus("font", dragging: draggingRow)
    }

    private var fontMenuItems: [PopoverMenuItem] {
        var items = ReaderFontDesign.allCases.map { design in
            PopoverMenuItem(title: design == .system ? "系统字体" : design.name,
                            checked: settings.customFontName == nil && settings.fontDesign == design) {
                settings.customFontName = nil
                settings.fontDesign = design
            }
        }
        items += fonts.map { font in
            PopoverMenuItem(title: font.displayName, checked: settings.customFontName == font.postScriptName) {
                settings.customFontName = font.postScriptName
            }
        }
        items.append(PopoverMenuItem(title: "导入字体…", icon: "plus", afterDismiss: true) {
            DocumentPicker.shared.present(types: FontStore.fontTypes, allowsMultiple: false) { urls in
                guard let url = urls.first, let font = try? FontStore.importFont(from: url) else { return }
                fonts = FontStore.list()
                settings.customFontName = font.postScriptName
            }
        })
        return items
    }

    private func isSwatchSelected(_ theme: ReaderTheme, dark: Bool) -> Bool {
        if settings.followSystemAppearance { return dark ? settings.nightTheme == theme : settings.dayTheme == theme }
        return settings.theme == theme
    }

    /// 浅色、深色阅读主题一行排开（中间用太阳 / 月亮分开），行首是「自动」：跟随系统深浅色
    private var themeRow: some View {
        HStack(spacing: 10) {
            let follows = settings.followSystemAppearance
            Button {
                UISelectionFeedbackGenerator().selectionChanged()
                settings.followSystemAppearance.toggle()
            } label: {
                VStack(spacing: 1) {
                    Image(systemName: "circle.lefthalf.filled").font(.system(size: 13, weight: .medium))
                    Text("自动").font(.system(size: 9, weight: .medium))
                }
                .foregroundStyle(follows ? Color.accentColor : Color.primary)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(follows ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(follows ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1))
                .expandedHitArea(horizontal: 5, vertical: 5)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("跟随系统深浅色")
            .accessibilityValue(follows ? "已打开" : "已关闭")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    Image(systemName: "sun.max").font(.system(size: 12)).foregroundStyle(.secondary)
                        .accessibilityLabel("浅色主题")
                    ForEach(ReaderThemeLibrary.themes(dark: false), id: \.id) { theme in
                        swatchButton(theme, dark: false)
                    }
                    Image(systemName: "moon").font(.system(size: 12)).foregroundStyle(.secondary)
                        .padding(.leading, 4)
                        .accessibilityLabel("深色主题")
                    ForEach(ReaderThemeLibrary.themes(dark: true), id: \.id) { theme in
                        swatchButton(theme, dark: true)
                    }
                }
                .padding(.vertical, 5)
            }
        }
    }

    private func swatchButton(_ theme: ReaderTheme, dark: Bool) -> some View {
        let palette = settings.palette(for: theme)
        let selected = isSwatchSelected(theme, dark: dark)
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            settings.select(theme)
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.background.color)
                if let path = palette.backgroundImagePath, let image = ReaderImageCache.image(at: path) {
                    Image(uiImage: image).resizable().scaledToFill()
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                Text("文").font(.system(size: 13, weight: .medium)).foregroundStyle(palette.text.color)
            }
            .frame(width: 34, height: 34)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.15),
                                  lineWidth: selected ? 2 : 0.75)
            )
            .expandedHitArea(horizontal: 5, vertical: 5)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var pageModeRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "book").font(.system(size: 14)).frame(width: 20)
            HStack(spacing: 2) {
                ForEach(PageTurnStyle.allCases) { style in
                    let selected = settings.pageTurn == style
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        settings.pageTurn = style
                    } label: {
                        Text(style.name)
                            .font(.system(size: 13, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .background { if selected { Capsule().fill(Color.accentColor) } }
                            .contentShape(Capsule())
                            .expandedHitArea(vertical: 7)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(2)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
        }
    }

    private func styleTile(_ title: String, icon: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            tileLabel(title, icon: icon, active: active)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// 入口方块；active（开关类已打开）时用强调色
    private func tileLabel(_ title: String, icon: String, active: Bool = false) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .foregroundStyle(active ? Color.accentColor : Color.primary)
                .frame(height: 22)
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(active ? Color.accentColor : Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 54)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(active ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06)))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var spacingPage: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                Text("间距设置").font(.system(size: 15, weight: .semibold))
                HStack {
                    Button { showsSpacing = false } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(Color.primary.opacity(0.08)))
                            .expandedHitArea(horizontal: 6, vertical: 6)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回")
                    Spacer()
                    Button("恢复") {
                        settings.lineSpacing = 9
                        settings.paragraphSpacing = 10
                        settings.letterSpacing = 0
                        settings.margin = 24
                        settings.verticalMargin = 8
                        settings.indent = 2
                        settings.justified = true
                    }
                    .font(.footnote)
                }
            }
            .dragFocus("-", dragging: draggingRow)
            spacingSlider("行距", value: $settings.lineSpacing, range: 0...40, step: 1)
            spacingSlider("段距", value: $settings.paragraphSpacing, range: 0...60, step: 1)
            spacingSlider("字距", value: $settings.letterSpacing, range: 0...0.5, step: 0.01, digits: 2)
            spacingSlider("首行缩进", value: Binding(get: { Double(settings.indent) },
                                                 set: { settings.indent = Int($0.rounded()) }),
                          range: 0...4, step: 1)
            spacingSlider("左右边距", value: $settings.margin, range: 4...64, step: 1)
            spacingSlider("上下边距", value: $settings.verticalMargin, range: 0...60, step: 1)
            HStack {
                Text("两端对齐").font(.subheadline)
                Spacer()
                Toggle("两端对齐", isOn: $settings.justified).labelsHidden()
            }
            .dragFocus("-", dragging: draggingRow)
        }
    }

    private func spacingSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double,
                               digits: Int = 0) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text(digits > 0 ? String(format: "%.\(digits)f", value.wrappedValue) : "\(Int(value.wrappedValue.rounded()))")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: step, onEditingChanged: dragChanged("spacing." + title))
                .tint(sliderTint)
                .accessibilityLabel(title)
        }
        .dragFocus("spacing." + title, dragging: draggingRow)
    }

    private var bottomPanelTransition: AnyTransition {
        let slide = AnyTransition.move(edge: .bottom).combined(with: .opacity)
        guard swappingPanel || handingOff else { return slide }
        return AnyTransition.asymmetric(insertion: slide,
                                        removal: AnyTransition.opacity.animation(.easeOut(duration: 0.08)))
    }

    /// 样式面板：平时滑上滑下；交给朗读设置 / 排版浮窗时快速淡出（v0.64.3）
    private var stylePanelTransition: AnyTransition {
        let slide = AnyTransition.move(edge: .bottom).combined(with: .opacity)
        guard handingOff else { return slide }
        return AnyTransition.asymmetric(insertion: slide,
                                        removal: AnyTransition.opacity.animation(.easeOut(duration: 0.1)))
    }

    /// 底栏「设置」→ 样式面板：先让底栏换成「快速淡出」的退场，下一轮再切换（退场用的是它上一次画出来时的设置）
    private func openStylePanel() {
        showsBookCard = false
        swappingPanel = true
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.22)) { showsStylePanel = true }
        }
    }

    /// 滑杆开始 / 结束拖动：拖动时面板只留这一行
    private func dragChanged(_ id: String) -> (Bool) -> Void {
        { editing in
            withAnimation(.easeOut(duration: 0.18)) {
                if editing {
                    draggingRow = id
                } else if draggingRow == id {
                    draggingRow = nil
                }
            }
            if !editing { menuActivity += 1 }
        }
    }

    private var chapterControls: some View {
        ChapterProgressRow(vm: vm, sliderTint: sliderTint, onDragging: dragChanged("chapter"))
            .dragFocus("chapter", dragging: draggingRow)
    }

    private var oldChapterControls: some View {
            HStack(spacing: 12) {
                Button {
                    vm.jump(toChapter: vm.position.chapter - 1)
                } label: {
                    Image(systemName: "backward.end.fill").frame(width: 36, height: 30)
                }
                .disabled(vm.position.chapter == 0)

                VStack(spacing: 2) {
                    Text("\(vm.position.chapter + 1) / \(vm.chapters.count) 章")
                        .font(.footnote.weight(.medium).monospacedDigit())
                    Text(String(format: "全书 %.1f%%", vm.progress(of: vm.position) * 100))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)

                Button {
                    vm.jump(toChapter: vm.position.chapter + 1)
                } label: {
                    Image(systemName: "forward.end.fill").frame(width: 36, height: 30)
                }
                .disabled(vm.position.chapter >= vm.chapters.count - 1)
            }
            .buttonStyle(.plain)
    }

    private var brightnessRow: some View {
            HStack(spacing: 10) {
                Image(systemName: "sun.min").font(.footnote).foregroundStyle(.secondary)
                Slider(value: brightnessBinding, in: 0.02...1, onEditingChanged: dragChanged("brightness"))
                    .tint(sliderTint)
                    .opacity(settings.useSystemBrightness ? 0.45 : 1)
                Image(systemName: "sun.max").font(.footnote).foregroundStyle(.secondary)
                Button {
                    settings.useSystemBrightness.toggle()
                } label: {
                    Text("系统")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .foregroundStyle(settings.useSystemBrightness ? Color.white : Color.primary)
                        .background(settings.useSystemBrightness ? Color.accentColor : Color.primary.opacity(0.08), in: Capsule())
                        // 上下外扩 5（v0.60.9，原来 9）：和上一行的「下一章」/ 字体按钮各扩 5，加起来不超过两行间距 12，点按区不重叠
                        .expandedHitArea(horizontal: 2, vertical: 5)
                }
                .buttonStyle(.plain)
            }
            .dragFocus("brightness", dragging: draggingRow)
    }

    private func menuButton(_ title: String, item: ThemeReaderToolbarItem?, icon: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                toolbarIcon(item, symbol: icon).frame(height: max(26, toolbarIconSize + 4))
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 目录

struct TOCView: View {
    @ObservedObject var vm: ReaderViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0
    @State private var showRules = false
    @State private var isSelecting = false
    @State private var selection = Set<UUID>()
    @State private var confirmDelete = false
    @State private var noteFilter = NoteFilter()
    @AppStorage(NoteSort.key) private var noteSortRaw = NoteSort.position.rawValue
    @State private var excerpt: ExcerptCardRequest?
    @State private var exportURL: ExportedFile?
    @State private var editingNote: Annotation?
    /// 左滑 / 长按菜单删除的书签、笔记（先确认，v0.61.1）
    @State private var pendingDelete: [Annotation] = []
    /// 笔记范围：0 全书 · 1 本章 · 2 本页
    @State private var noteScope = 0
    @State private var pageIDs = Set<UUID>()

    private var bookmarks: [Annotation] { vm.annotations.filter(\.isBookmark) }
    private var highlights: [Annotation] { vm.annotations.filter { !$0.isBookmark } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GlassSegmented(options: [(value: 0, title: "目录"), (value: 1, title: "书签 \(bookmarks.count)"),
                                         (value: 2, title: "笔记 \(highlights.count)")],
                               selection: $tab)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .onChange(of: tab) {
                    isSelecting = false
                    selection.removeAll()
                }
                .onAppear {
                    // 从书籍卡片的「书签列表」「笔记高亮」打开时直接停在对应分页
                    if vm.tocTab != 0 {
                        tab = vm.tocTab
                        vm.tocTab = 0
                    }
                }
                switch tab {
                case 1: bookmarkList
                case 2: highlightList
                default: chapterList
                }
            }
            .navigationTitle(vm.book.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
                if tab != 0 {
                    ToolbarItem(placement: .topBarLeading) {
                        SelectModeButton(isSelecting: $isSelecting, disabled: (tab == 1 ? bookmarks : highlights).isEmpty) {
                            selection.removeAll()
                        }
                    }
                }
                if vm.isTXT && tab == 0 {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("目录规则") { showRules = true }
                    }
                }
                if tab != 0, !vm.annotations.isEmpty, !isSelecting {
                    ToolbarItem(placement: .topBarTrailing) {
                        PopoverMenu(items: NotesExporter.Format.allCases.map { format in
                            PopoverMenuItem(title: "导出本书笔记（\(format.rawValue)）", icon: "square.and.arrow.up", afterDismiss: true) {
                                exportThisBook(format)
                            }
                        }) {
                            Image(systemName: "square.and.arrow.up").foregroundStyle(.tint)
                        }
                        .accessibilityLabel("导出本书笔记")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if isSelecting, tab != 0 {
                    let items = tab == 1 ? bookmarks : highlights
                    BatchSelectionBar(selection: $selection, all: items.map(\.id), unit: "条", actions: [
                        BatchAction(title: "复制", icon: "doc.on.doc") {
                            UIPasteboard.general.string = items.filter { selection.contains($0.id) }
                                .map { $0.citation(bookTitle: vm.book.title, author: vm.book.author) }
                                .joined(separator: "\n\n")
                        },
                        BatchAction(title: "删除", icon: "trash", destructive: true) { confirmDelete = true }
                    ])
                }
            }
            .confirmationDialog("删除选中的 \(selection.count) 条？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    for item in vm.annotations where selection.contains(item.id) { vm.delete(item) }
                    selection.removeAll()
                    isSelecting = false
                }
                Button("取消", role: .cancel) {}
            }
            .confirmationDialog(pendingDeleteTitle, isPresented: Binding(get: { !pendingDelete.isEmpty },
                                                                       set: { if !$0 { pendingDelete = [] } }),
                                titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    for item in pendingDelete { vm.delete(item) }
                    pendingDelete = []
                }
                Button("取消", role: .cancel) { pendingDelete = [] }
            } message: {
                Text("删除后无法恢复。")
            }
            .sheet(item: $exportURL) { file in
                ActivitySheet(items: [file.url]).presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showRules) {
                TOCRulePicker(vm: vm) { dismiss() }
                    .presentationDetents([.large])
                    .glassSheetBackground()
            }
        }
    }

    @ViewBuilder
    private var chapterList: some View {
        if vm.navEntries.isEmpty {
            spineList
        } else {
            navList
        }
    }

    private var navList: some View {
        ScrollViewReader { proxy in
            let currentID = vm.currentNavID
            List(vm.navEntries) { entry in
                Button {
                    vm.jump(to: entry)
                    dismiss()
                } label: {
                    HStack {
                        Text(entry.title)
                            .font(entry.level == 0 ? .body : .subheadline)
                            .foregroundStyle(entry.id == currentID ? Color.accentColor : (entry.level == 0 ? Color.primary : Color.secondary))
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.leading, CGFloat(entry.level) * 16)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .id(entry.id)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .onAppear { if let currentID { proxy.scrollTo(currentID, anchor: .center) } }
        }
    }

    private var spineList: some View {
        ScrollViewReader { proxy in
            List(vm.chapters.indices, id: \.self) { index in
                Button {
                    vm.jump(toChapter: index, remember: true)
                    dismiss()
                } label: {
                    HStack {
                        Text(vm.chapters[index].title)
                            .foregroundStyle(index == vm.position.chapter ? Color.accentColor : Color.primary)
                            .lineLimit(1)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .id(index)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .onAppear { proxy.scrollTo(vm.position.chapter, anchor: .center) }
        }
    }

    /// 书签按章分组：章名只出现一次，点章名跳到这一章开头；章内按书中位置排列
    private var bookmarkGroups: [(chapter: Int, items: [Annotation])] {
        Dictionary(grouping: bookmarks, by: \.chapterIndex)
            .map { (chapter: $0.key, items: $0.value.sorted { $0.offset < $1.offset }) }
            .sorted { $0.chapter < $1.chapter }
    }

    private static let bookmarkDateFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = .full
        return formatter
    }()

    private var bookmarkList: some View {
        List {
            if bookmarks.isEmpty {
                emptyRow("没有书签", detail: "在想记住的那一页向下拉，或点右上角封面，在书籍卡片里点「加书签」。")
            }
            ForEach(bookmarkGroups, id: \.chapter) { group in
                Section {
                    ForEach(group.items) { bookmark in
                        SelectableRow(id: bookmark.id, isSelecting: isSelecting, selection: $selection) {
                            Button {
                                vm.open(bookmark)
                                dismiss()
                            } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: "bookmark.fill")
                                        .font(.footnote)
                                        .foregroundStyle(.orange)
                                        .padding(.top, 2)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(bookmark.text.isEmpty ? bookmark.chapterTitle : bookmark.text)
                                            .font(.subheadline)
                                            .lineLimit(3)
                                        Text(Self.bookmarkDateFormatter.localizedString(for: bookmark.createdAt, relativeTo: Date()))
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        .listRowBackground(Color.clear)
                    }
                    .onDelete { offsets in
                        pendingDelete = offsets.map { group.items[$0] }
                    }
                } header: {
                    Button {
                        vm.jump(toChapter: group.chapter, remember: true)
                        dismiss()
                    } label: {
                        HStack(spacing: 6) {
                            Text(vm.chapters.indices.contains(group.chapter) ? vm.chapters[group.chapter].title
                                 : (group.items.first?.chapterTitle ?? ""))
                                .font(.footnote.weight(.semibold))
                                .lineLimit(1)
                            Spacer()
                            Text("\(group.items.count)")
                                .font(.caption.monospacedDigit())
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isSelecting)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    /// 笔记：可按位置 / 时间排，按颜色、样式、想法、#标签筛选；按位置排时按章分组
    private var shownHighlights: [Annotation] {
        let chapter = vm.position.chapter
        let scoped = highlights.filter { item in
            switch noteScope {
            case 1: return item.chapterIndex == chapter
            case 2: return pageIDs.contains(item.id)
            default: return true
            }
        }
        return (NoteSort(rawValue: noteSortRaw) ?? .position).sorted(scoped.filter { noteFilter.matches($0) })
    }

    /// 全书 / 本章 / 本页
    private var scopeBar: some View {
        HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { value in
                let title = ["全书", "本章", "本页"][value]
                let isOn = noteScope == value
                Button {
                    if value == 2 { pageIDs = vm.annotationIDsOnCurrentPage() }
                    noteScope = value
                } label: {
                    Text(title)
                        .font(.caption.weight(isOn ? .semibold : .regular))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .foregroundStyle(isOn ? Color.white : Color.primary)
                        .background(isOn ? Color.accentColor : Color.primary.opacity(0.07), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
            Spacer()
        }
    }

    private var highlightGroups: [(chapter: Int, items: [Annotation])] {
        var order: [Int] = []
        var grouped: [Int: [Annotation]] = [:]
        for item in shownHighlights {
            if grouped[item.chapterIndex] == nil { order.append(item.chapterIndex) }
            grouped[item.chapterIndex, default: []].append(item)
        }
        return order.map { (chapter: $0, items: grouped[$0] ?? []) }
    }

    private func chapterName(_ index: Int, fallback: String) -> String {
        vm.chapters.indices.contains(index) ? vm.chapters[index].title : fallback
    }

    private var highlightList: some View {
        let byPosition = (NoteSort(rawValue: noteSortRaw) ?? .position) == .position
        return List {
            if highlights.isEmpty {
                emptyRow("还没有划线和想法", detail: "长按正文选中一句，选一支笔（荧光笔、直线、波浪线、虚线、删除线、字色）和颜色就划上了；点「写想法」可以写批注、附图。")
            } else {
                scopeBar
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 0, trailing: 16))
                NoteFilterBar(filter: $noteFilter, sortRaw: $noteSortRaw, tags: noteTagList(highlights),
                              count: noteFilter.isActive || noteScope != 0 ? shownHighlights.count : nil)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                if shownHighlights.isEmpty {
                    emptyRow(noteScope == 2 ? "这一页没有划线" : (noteScope == 1 ? "这一章没有划线" : "没有符合条件的笔记"),
                             detail: noteScope != 0 ? "切到「全书」看全部" : "换个筛选条件试试")
                }
            }
            if byPosition {
                ForEach(highlightGroups, id: \.chapter) { group in
                    Section {
                        ForEach(group.items) { item in highlightRow(item, showsChapter: false) }
                    } header: {
                        HStack(spacing: 6) {
                            Text(chapterName(group.chapter, fallback: group.items.first?.chapterTitle ?? ""))
                                .font(.footnote.weight(.semibold))
                                .lineLimit(1)
                            Spacer()
                            Text("\(group.items.count)").font(.caption.monospacedDigit())
                        }
                        .foregroundStyle(.secondary)
                    }
                }
            } else {
                ForEach(shownHighlights) { item in highlightRow(item, showsChapter: true) }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .sheet(item: $excerpt) { item in ExcerptCardSheet(request: item) }
        .sheet(item: $editingNote) { item in
            NoteEditor(annotation: item, knownTags: vm.knownTags) { note, color, style in
                vm.update(item, note: note, color: color, style: style)
            }
        }
    }

    private func highlightRow(_ item: Annotation, showsChapter: Bool) -> some View {
        SelectableRow(id: item.id, isSelecting: isSelecting, selection: $selection) {
            Button {
                vm.open(item)
                dismiss()
            } label: {
                NoteItemRow(annotation: item, showsChapter: showsChapter)
            }
            .buttonStyle(.plain)
        }
        .listRowBackground(Color.clear)
        .swipeActions {
            Button(role: .destructive) { pendingDelete = [item] } label: { Label("删除", systemImage: "trash") }
            Button { editingNote = item } label: { Label("想法", systemImage: "square.and.pencil") }
                .tint(Color.accentColor)
        }
        .contextMenu {
            Button { editingNote = item } label: {
                Label(item.hasNote ? "编辑想法、颜色和样式" : "写想法、改颜色和样式", systemImage: "square.and.pencil")
            }
            Button { UIPasteboard.general.string = item.displayText } label: { Label("复制原文", systemImage: "doc.on.doc") }
            Button {
                UIPasteboard.general.string = item.citation(bookTitle: vm.book.title, author: vm.book.author)
            } label: { Label("复制（带出处）", systemImage: "quote.opening") }
            Button {
                excerpt = ExcerptCardRequest(text: String(item.displayText.prefix(600)), bookTitle: vm.book.title, author: vm.book.author,
                                             chapter: item.chapterTitle, note: item.note, coverPath: vm.book.coverPath)
            } label: { Label("书摘卡片", systemImage: "photo.artframe") }
            Divider()
            Button(role: .destructive) { pendingDelete = [item] } label: { Label("删除", systemImage: "trash") }
        }
    }

    private var pendingDeleteTitle: String {
        guard let first = pendingDelete.first else { return "删除？" }
        if pendingDelete.count > 1 { return "删除这 \(pendingDelete.count) 条？" }
        return first.isBookmark ? "删除这个书签？" : "删除这条笔记（划线、想法和图片）？"
    }

    /// 导出这本书的划线、想法、书签
    private func exportThisBook(_ format: NotesExporter.Format) {
        let text = NotesExporter.export([(title: vm.book.title, author: vm.book.author, items: vm.annotations)], format: format)
        if let url = NotesExporter.file(text, name: "《\(vm.book.title)》笔记", format: format) { exportURL = ExportedFile(url: url) }
    }

    private func emptyRow(_ title: String, detail: String) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.subheadline.weight(.medium))
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}

// MARK: - 选中文字后的操作条

/// 选中条的位置：默认在底部；选区在下半屏会被挡住时改到顶部（两边都会挡时放在挡得少的一边）。
/// 只在挡住时才换边，拖手柄时不会来回跳；始终在安全区内，横屏也不出屏
struct SelectionBarHost: View {
    @ObservedObject var vm: ReaderViewModel
    @State private var barHeight: CGFloat = 230
    @State private var atTop = false

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .global)
            // 选中条始终是同一个视图（只换上下的留白），换边时它的状态（选好的笔、查词弹窗）不会丢
            VStack(spacing: 0) {
                if !atTop { Spacer(minLength: 0) }
                bar.padding(.top, atTop ? 6 : 0)
                if atTop { Spacer(minLength: 0) }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .onAppear { place(in: frame) }
            .onChange(of: vm.selectionScreenRect) { _, _ in place(in: frame) }
            .onChange(of: barHeight) { _, _ in place(in: frame) }
            .onChange(of: frame) { _, newValue in place(in: newValue) }
        }
    }

    private var bar: some View {
        SelectionBar(vm: vm)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
            .background {
                GeometryReader { barProxy in
                    Color.clear
                        .onAppear { barHeight = barProxy.size.height }
                        .onChange(of: barProxy.size.height) { _, newValue in barHeight = newValue }
                }
            }
    }

    private func place(in frame: CGRect) {
        guard let selection = vm.selectionScreenRect, frame.height > 0 else {
            if atTop { atTop = false }
            return
        }
        let gap: CGFloat = 6
        // 底部放置时选中条的上沿、顶部放置时的下沿
        let bottomBarTop = frame.maxY - barHeight
        let topBarBottom = frame.minY + barHeight + 6
        let overlapBottom = max(0, selection.maxY + gap - bottomBarTop)
        let overlapTop = max(0, topBarBottom - (selection.minY - gap))
        let wantsTop: Bool
        if atTop {
            wantsTop = overlapTop == 0 || overlapTop <= overlapBottom
        } else {
            wantsTop = overlapBottom > 0 && overlapTop < overlapBottom
        }
        // 换边不做滑动动画（v0.60.9）：以前选中条会从底部滑过整段正文到顶部（刚选中时也会先出现在底部再滑上去），
        // 看起来像在乱跑；现在直接出现在该在的一边
        if wantsTop != atTop {
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) { atTop = wantsTop }
        }
    }
}

struct SelectionBar: View {
    @ObservedObject var vm: ReaderViewModel
    @State private var lookup: DictionaryLookup?
    @State private var excerpt: ExcerptCardRequest?
    /// 全书高亮这个词（v0.67.0）
    @State private var wordRule: ReaderWordHighlightRequest?
    /// 新选区要用的笔（记住上次选的）
    @State private var pendingStyle = HighlightStyle.last

    var body: some View {
        if let selection = vm.selection {
            let existing = vm.selectionAnnotation
            VStack(alignment: .leading, spacing: 10) {
                Text(Annotation.clean(selection.text))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                // 划线（v0.60.9）：点笔马上用上次的颜色划上（选中条留着，可以接着换颜色、换笔）；
                // 直接点颜色也能划（用上次的笔）。和已有划线重叠时自动合并 / 拆开。
                // 笔、颜色两行的点按区都是真实排版高度（不再用负边距外扩），两行之间没有重叠
                let shownStyle = existing?.style ?? pendingStyle
                // 只剩想法、线已擦掉的（v0.61.1）：笔和颜色都不显示为选中，点一下就把线画回来
                let lineShown = existing?.hasLine ?? false
                VStack(spacing: 0) {
                    HighlightStylePicker(selected: lineShown ? shownStyle : nil,
                                         color: HighlightColors.color(existing?.colorIndex ?? HighlightStyle.lastColor),
                                         compact: true) { style in
                        pendingStyle = style
                        vm.applySelectionStyle(style)
                    }
                    HighlightColorPicker(selected: lineShown ? existing?.colorIndex : nil, hitPadding: 3, onPick: { index in
                        vm.highlightSelection(color: index, style: existing == nil ? pendingStyle : nil)
                    }, onEdit: { vm.showNoteSettings = true })
                }
                // 写想法：像一个输入框，点一下弹出想法编辑（可附图、加 #标签，上拉全屏）；已有想法时显示开头
                Button {
                    if existing == nil { HighlightStyle.last = pendingStyle }
                    vm.noteForSelection()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: existing?.hasNote == true ? "text.bubble.fill" : "square.and.pencil")
                            .font(.footnote)
                            .foregroundStyle(.tint)
                        Text(existing?.hasNote == true ? (existing?.note ?? "") : "写下想法…  #标签、图片")
                            .font(.footnote)
                            .foregroundStyle(existing?.hasNote == true ? .primary : .tertiary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let existing, NoteAttachments.count(for: existing.id) > 0 {
                            Label("\(NoteAttachments.count(for: existing.id))", systemImage: "photo")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(existing?.hasNote == true ? "编辑想法" : "写想法")
                // 操作按钮单独一行，按钮多了也不挤
                HStack(spacing: 0) {
                    barButton("复制", icon: "doc.on.doc") { vm.copySelection() }
                    ShareLink(item: shareText(selection)) {
                        VStack(spacing: 3) {
                            Image(systemName: "square.and.arrow.up").font(.system(size: 16))
                            Text("分享").font(.caption2)
                        }
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .expandedHitArea(vertical: 2)
                    }
                    .buttonStyle(.plain)
                    barButton("查词", icon: "character.book.closed") {
                        let term = Annotation.clean(selection.text).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !term.isEmpty { lookup = DictionaryLookup(term: String(term.prefix(40))) }
                    }
                    barButton("卡片", icon: "photo.artframe") {
                        let text = Annotation.clean(selection.text).trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty else { return }
                        excerpt = ExcerptCardRequest(text: String(text.prefix(600)), bookTitle: vm.book.title,
                                                     author: vm.book.author,
                                                     chapter: vm.chapters.indices.contains(selection.chapter) ? vm.chapters[selection.chapter].title : vm.currentChapterTitle,
                                                     note: vm.selectionAnnotation?.note ?? "", coverPath: vm.book.coverPath)
                    }
                    // 全书高亮（v0.67.0）：这个词在书里每次出现都按规则变色（不是划线，不进笔记）
                    barButton("全书高亮", icon: "highlighter") {
                        let word = Annotation.clean(selection.text).trimmingCharacters(in: .whitespacesAndNewlines)
                        let firstLine = word.components(separatedBy: .newlines).first ?? word
                        guard !firstLine.isEmpty else { return }
                        wordRule = ReaderWordHighlightRequest(term: String(firstLine.prefix(40)),
                                                              book: ReaderHighlightBookRef(id: vm.book.id.uuidString, title: vm.book.title))
                    }
                    barButton("净化", icon: "wand.and.stars") { vm.replaceSelection() }
                    // 擦除只擦线（写过的想法留着，从想法气泡里单独删）
                    if selection.annotationID != nil, lineShown {
                        barButton("擦除", icon: "eraser") { vm.deleteSelectionAnnotation() }
                    }
                }
            }
            .padding(16)
            .glassPanel(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            // 选中条自己吃掉点按：点按钮之间的空白不会落到正文上把选区收掉
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .onTapGesture {}
            .readerOverlayFrame(vm, ReaderViewModel.OverlayKey.selection)
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
            .sheet(item: $lookup) { item in
                // 查词半屏就够：上面还能看到选中的那句
                DictionaryView(term: item.term).ignoresSafeArea()
                    .presentationDetents([.medium, .large])
            }
            .sheet(item: $excerpt) { item in
                ExcerptCardSheet(request: item)
            }
            .sheet(item: $wordRule) { item in
                ReaderWordHighlightSheet(request: item) { message in
                    vm.selection = nil
                    vm.showToast(message)
                }
                .readerHalfSheet()
            }
        }
    }

    /// 分享：带出处的引用（有想法时附上想法）
    private func shareText(_ selection: TextSelection) -> String {
        if let existing = vm.selectionAnnotation {
            return existing.citation(bookTitle: vm.book.title, author: vm.book.author)
        }
        var lines = ["「\(Annotation.clean(selection.text).trimmingCharacters(in: .whitespacesAndNewlines))」"]
        var source = "—— 《\(vm.book.title)》"
        if !vm.book.author.isEmpty { source += " \(vm.book.author)" }
        if vm.chapters.indices.contains(selection.chapter) { source += " · \(vm.chapters[selection.chapter].title)" }
        lines.append(source)
        return lines.joined(separator: "\n")
    }

    private func barButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 16))
                Text(title).font(.caption2).lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .expandedHitArea(vertical: 2)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 想法气泡（点划线末尾的想法标记弹出）

/// 点划线末尾的「…」标记弹出的想法气泡。
/// 气泡是一张实底卡片（日间、夜间都用阅读背景调出来的不透明底色，正文不会透上来），
/// 卡片本身吃掉点按：点卡片空白处不翻页、不收起；点卡片外收起。按钮都有 44pt 宽的点按区。
struct NotePeekBubble: View {
    @ObservedObject var vm: ReaderViewModel
    let peek: ReaderViewModel.NotePeek

    private static let relative: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter
    }()

    private func timeText(_ date: Date) -> String {
        Date().timeIntervalSince(date) < 60 ? "刚刚" : Self.relative.localizedString(for: date, relativeTo: Date())
    }

    /// 卡片高度（量出来后用来决定放在标记上面还是下面）
    @State private var cardHeight: CGFloat = 150
    /// 量到真实高度之前先不显示，免得第一帧放错位置再跳一下
    @State private var measured = false
    /// 「删除想法」确认（v0.61.1）
    @State private var confirmDelete = false

    var body: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            let anchor = peek.anchor.offsetBy(dx: -origin.x, dy: -origin.y)
            // 这里忽略了安全区（proxy 的 insets 为 0）：按窗口真实的安全区留边（横屏时左右是刘海、iPad 没有刘海）
            let insets = BookOpener.keyWindow()?.safeAreaInsets ?? UIEdgeInsets(top: 47, left: 0, bottom: 34, right: 0)
            let sideLeft = max(insets.left, 0) + 16
            let sideRight = max(insets.right, 0) + 16
            let width = max(min(proxy.size.width - sideLeft - sideRight, 340), 120)
            let height = proxy.size.height
            let safeTop: CGFloat = max(insets.top, 20) + 8
            let safeBottom: CGFloat = max(insets.bottom, 0) + 10
            // 标记在屏幕下半部分、或下面放不下时放在标记上面
            let roomBelow = height - safeBottom - (anchor.maxY + 10)
            let above = anchor.midY > height * 0.55 || roomBelow < cardHeight
            let rawY = above ? anchor.minY - 10 - cardHeight : anchor.maxY + 10
            let y = min(max(rawY, safeTop), max(height - safeBottom - cardHeight, safeTop))
            let x = min(max(anchor.midX - width / 2, sideLeft), max(proxy.size.width - width - sideRight, sideLeft))
            ZStack(alignment: .topLeading) {
                // 点卡片外：收起
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { vm.notePeek = nil }
                if let annotation = vm.annotations.first(where: { $0.id == peek.id }) {
                    card(annotation)
                        .frame(width: width)
                        .fixedSize(horizontal: false, vertical: true)
                        .background {
                            GeometryReader { cardProxy in
                                Color.clear
                                    .onAppear {
                                        cardHeight = cardProxy.size.height
                                        measured = true
                                    }
                                    .onChange(of: cardProxy.size.height) { _, newValue in cardHeight = newValue }
                            }
                        }
                        .opacity(measured ? 1 : 0)
                        .readerOverlayFrame(vm, ReaderViewModel.OverlayKey.notePeek)
                        // 普通布局偏移（不用 offset / 对齐线），点按区域和画出来的位置完全一致
                        .padding(.leading, x)
                        .padding(.top, y)
                }
            }
            .frame(width: proxy.size.width, height: height, alignment: .topLeading)
        }
        .ignoresSafeArea()
        .confirmationDialog("删除这条想法？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除想法", role: .destructive) { vm.deleteNote(id: peek.id) }
            Button("取消", role: .cancel) {}
        } message: {
            Text(deleteMessage)
        }
    }

    private var deleteMessage: String {
        guard let annotation = vm.annotations.first(where: { $0.id == peek.id }) else { return "删除后无法恢复。" }
        return annotation.hasLine ? "想法文字和图片会删除，划线保留。删除后无法恢复。"
                                  : "这条划线已经擦掉，删除想法后这条笔记就没有了。删除后无法恢复。"
    }

    private func card(_ annotation: Annotation) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color(uiColor: HighlightColors.color(annotation.colorIndex)))
                    .frame(width: 3, height: 14)
                Text(annotation.displayText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            ScrollView {
                Text(annotation.note)
                    .font(.themed(.subheadline))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 180)
            .fixedSize(horizontal: false, vertical: true)
            NoteImageStrip(id: annotation.id, side: 48)
            HStack(spacing: 10) {
                Text(timeText(annotation.updatedAt ?? annotation.createdAt))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                ForEach(annotation.tags.prefix(2), id: \.self) { tag in
                    Text("#" + tag).font(.caption2).foregroundStyle(.tint).lineLimit(1)
                }
                Spacer(minLength: 4)
                bubbleButton("doc.on.doc", label: "复制（带出处）") {
                    UIPasteboard.general.string = annotation.citation(bookTitle: vm.book.title, author: vm.book.author)
                    vm.notePeek = nil
                    vm.showToast("已复制（带出处）")
                }
                bubbleButton("highlighter", label: annotation.hasLine ? "改笔、改颜色或擦除划线" : "重新划线") {
                    vm.selectAnnotation(id: annotation.id)
                }
                bubbleButton("square.and.pencil", label: "编辑想法") { vm.editNote(id: annotation.id) }
                // 想法单独删除（v0.61.1）：和选中条的「擦除」分开，先确认
                bubbleButton("trash", label: "删除想法") { confirmDelete = true }
            }
            .padding(.trailing, -10)
            .padding(.bottom, -6)
        }
        .padding(14)
        .background {
            shape.fill(bubbleFill)
                .overlay(shape.strokeBorder(Color.primary.opacity(vm.style.palette.isDark ? 0.14 : 0.08), lineWidth: 0.5))
        }
        .clipShape(shape)
        .shadow(color: .black.opacity(vm.style.palette.isDark ? 0.4 : 0.16), radius: 14, y: 4)
        // 卡片自己吃掉点按：点空白处不翻页、不收起、不传到正文
        .contentShape(shape)
        .onTapGesture {}
    }

    /// 气泡底色：用阅读背景调出来的实色（日间提亮、夜间略提亮），不透明，正文不会透上来
    private var bubbleFill: Color {
        let palette = vm.style.palette
        let base = palette.backgroundColor
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard base.getRed(&r, green: &g, blue: &b, alpha: &a) else {
            return Color(uiColor: palette.isDark ? UIColor(white: 0.16, alpha: 1) : .white)
        }
        let t: CGFloat = palette.isDark ? 0.1 : 0.55
        return Color(red: Double(r + (1 - r) * t), green: Double(g + (1 - g) * t), blue: Double(b + (1 - b) * t))
    }

    private func bubbleButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 36)
                .expandedHitArea(vertical: 4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// 把阅读页上浮着的面板在窗口里的位置告诉翻页手势（见 ReaderViewModel.overlayRects）
struct ReaderOverlayFrame: ViewModifier {
    let vm: ReaderViewModel
    let key: String

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { proxy in
                    let frame = proxy.frame(in: .global)
                    Color.clear
                        .onAppear { vm.overlayRects[key] = frame }
                        .onChange(of: frame) { _, newValue in vm.overlayRects[key] = newValue }
                }
            }
            .onDisappear { vm.overlayRects[key] = nil }
    }
}

extension View {
    func readerOverlayFrame(_ vm: ReaderViewModel, _ key: String) -> some View {
        modifier(ReaderOverlayFrame(vm: vm, key: key))
    }
}

// MARK: - 全文搜索

struct BookSearchView: View {
    @ObservedObject var vm: ReaderViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [SearchHit] = []
    @State private var searching = false
    @State private var searchedQuery = ""
    @State private var task: Task<Void, Never>?
    /// 上次点开的那一条（再打开搜索时标出来，接着往下看）
    @State private var openedID: UUID?
    @State private var restored = false
    @AppStorage("reader.searchHistory") private var historyRaw = ""

    private var history: [String] {
        historyRaw.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    if searching {
                        HStack {
                            Spacer()
                            ProgressView("正在搜索全书…")
                            Spacer()
                        }
                        .listRowBackground(Color.clear)
                    } else if !searchedQuery.isEmpty && results.isEmpty {
                        Text("没有找到「\(searchedQuery)」")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 30)
                            .listRowBackground(Color.clear)
                    } else if searchedQuery.isEmpty && results.isEmpty && !history.isEmpty {
                        Section {
                            ForEach(history, id: \.self) { term in
                                Button {
                                    query = term
                                    runSearch()
                                } label: {
                                    Label(term, systemImage: "clock.arrow.circlepath")
                                        .font(.subheadline)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .listRowBackground(Color.clear)
                            }
                        } header: {
                            HStack {
                                Text("最近搜索")
                                Spacer()
                                Button("清除") { historyRaw = "" }.font(.caption)
                            }
                        }
                    }
                    if !results.isEmpty {
                        Section {
                            ForEach(results) { hit in
                                Button {
                                    openedID = hit.id
                                    vm.lastSearch = ReaderViewModel.LastSearch(query: searchedQuery, results: results, openedID: hit.id)
                                    vm.open(hit, query: searchedQuery)
                                    dismiss()
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Text(hit.chapterTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                            if hit.id == openedID {
                                                Text("上次看到这里").font(.caption2.weight(.semibold)).foregroundStyle(.tint)
                                            }
                                        }
                                        highlighted(hit.snippet).font(.subheadline).lineLimit(2)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .listRowBackground(hit.id == openedID ? Color.accentColor.opacity(0.1) : Color.clear)
                                .id(hit.id)
                            }
                        } header: {
                            Text(results.count >= 500 ? "前 500 条结果" : "共 \(results.count) 条结果")
                        }
                    }
                }
                .onAppear {
                    // 再打开搜索：还是上次的关键词和结果，停在上次点开的那一条
                    guard !restored else { return }
                    restored = true
                    if let last = vm.lastSearch, query.isEmpty {
                        query = last.query
                        searchedQuery = last.query
                        results = last.results
                        openedID = last.openedID
                        if let id = last.openedID {
                            DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center) }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .navigationTitle("全文搜索")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "输入要查找的文字")
            .onSubmit(of: .search) { runSearch() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .onDisappear { task?.cancel() }
        }
    }

    private func remember(_ term: String) {
        var items = history.filter { $0 != term }
        items.insert(term, at: 0)
        historyRaw = items.prefix(8).joined(separator: "\n")
    }

    private func runSearch() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        task?.cancel()
        searching = true
        searchedQuery = text
        openedID = nil
        remember(text)
        task = Task {
            let hits = await vm.search(text)
            guard !Task.isCancelled else { return }
            results = hits
            searching = false
            vm.lastSearch = ReaderViewModel.LastSearch(query: text, results: hits, openedID: nil)
        }
    }

    /// 结果里把关键词标成强调色
    private func highlighted(_ snippet: String) -> Text {
        guard !searchedQuery.isEmpty, let range = snippet.range(of: searchedQuery, options: .caseInsensitive) else {
            return Text(snippet)
        }
        return Text(snippet[..<range.lowerBound])
            + Text(snippet[range]).foregroundColor(.orange).bold()
            + Text(snippet[range.upperBound...])
    }
}

/// 自动翻页时底部的小胶囊：每页秒数调节、停止。
/// 按钮点按区 44pt；整颗胶囊吃掉点按并登记到 overlayRects（点胶囊空白处不会翻页）；放在页脚文字上方，不压页脚
struct AutoPageBar: View {
    @ObservedObject var vm: ReaderViewModel

    var body: some View {
        VStack {
            Spacer()
            if vm.autoPaging && !vm.showMenu && vm.selection == nil {
                HStack(spacing: 18) {
                    Image(systemName: "book.pages").font(.footnote)
                    Button {
                        vm.autoPageSeconds = max(3, vm.autoPageSeconds - (vm.autoPageSeconds > 20 ? 5 : 1))
                    } label: {
                        Image(systemName: "minus").frame(width: 26, height: 26)
                            .expandedHitArea(horizontal: 9, vertical: 9)
                    }
                    .accessibilityLabel("每屏少停一会")
                    Text("每屏 \(Int(vm.autoPageSeconds)) 秒")
                        .font(.footnote.monospacedDigit())
                        .frame(minWidth: 70)
                    Button {
                        vm.autoPageSeconds = min(120, vm.autoPageSeconds + (vm.autoPageSeconds >= 20 ? 5 : 1))
                    } label: {
                        Image(systemName: "plus").frame(width: 26, height: 26)
                            .expandedHitArea(horizontal: 9, vertical: 9)
                    }
                    .accessibilityLabel("每屏多停一会")
                    Button {
                        vm.stopAutoPage()
                    } label: {
                        Image(systemName: "xmark").font(.footnote.weight(.semibold)).frame(width: 26, height: 26)
                            .expandedHitArea(horizontal: 9, vertical: 9)
                    }
                    .accessibilityLabel("停止自动翻页")
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassPanel(in: Capsule(), interactive: true)
                .contentShape(Capsule())
                .onTapGesture {}
                .readerOverlayFrame(vm, ReaderViewModel.OverlayKey.autoPage)
                .padding(.bottom, vm.bottomChromeClearance)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.2), value: vm.autoPaging)
    }
}


/// 一次性提示（复制成功、休息提醒）：和书签提示一样的顶部胶囊
struct ReaderToastView: View {
    let toast: ReaderViewModel.ReaderToast

    var body: some View {
        Label {
            Text(toast.text).foregroundStyle(.primary).multilineTextAlignment(.leading)
        } icon: {
            Image(systemName: toast.icon).foregroundStyle(.tint)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        .padding(.horizontal, 24)
        .accessibilityElement(children: .combine)
    }
}

/// 目录、搜索、笔记、进度条跳走以后，底部出现「返回」胶囊：一键回到跳之前读到的地方。
/// 往下读几页、打开菜单或点 × 就收起
struct JumpBackPill: View {
    @ObservedObject var vm: ReaderViewModel
    @ObservedObject var speech: ReadAloudController

    private var visible: Bool {
        vm.jumpOrigin != nil && !vm.showMenu && vm.selection == nil && vm.notePeek == nil
            && !vm.autoPaging && !vm.showReadAloud && !(vm.speechFollowSuspended && speech.isActive)
    }

    var body: some View {
        VStack {
            Spacer()
            if visible, let origin = vm.jumpOrigin {
                HStack(spacing: 0) {
                    Button {
                        vm.returnFromJump()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tint)
                            Text("返回 " + (origin.title.count > 14 ? String(origin.title.prefix(13)) + "…" : origin.title))
                                .font(.footnote.weight(.semibold))
                                .lineLimit(1)
                            Text(String(format: "%.1f%%", origin.progress * 100))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.leading, 14)
                        .padding(.trailing, 8)
                        .frame(height: 40)
                        .expandedHitArea(vertical: 2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回跳转前的位置：\(origin.title)")
                    Button {
                        vm.dismissJumpOrigin()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 36, height: 40)
                            .expandedHitArea(horizontal: 4, vertical: 2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("不用返回")
                }
                .glassPanel(in: Capsule())
                .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                .contentShape(Capsule())
                .onTapGesture {}
                .readerOverlayFrame(vm, ReaderViewModel.OverlayKey.jumpBack)
                .padding(.bottom, vm.bottomChromeClearance)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.2), value: visible)
        .animation(.easeOut(duration: 0.2), value: vm.jumpOrigin?.id)
    }
}

/// 书签加入 / 移除后的提示（参照 主流阅读软件：顶部一颗不挡手的胶囊，1.4 秒后消失）
struct BookmarkToastView: View {
    let added: Bool

    var body: some View {
        Label {
            Text(added ? "已加入书签" : "已移除书签").foregroundStyle(.primary)
        } icon: {
            Image(systemName: added ? "bookmark.fill" : "bookmark.slash")
                .foregroundStyle(added ? Color.orange : Color.secondary)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        .accessibilityHidden(true)
    }
}


// MARK: - 章节进度（参照 主流阅读软件 / 主流阅读软件：上一章 · 拖动跳章 · 下一章）

struct ChapterProgressRow: View {
    @ObservedObject var vm: ReaderViewModel
    /// 外观主题 › 进度条跟随外观（nil：滑杆不跟随）
    var sliderTint: Color? = nil
    /// 开始 / 结束拖动（菜单拖动时只留这一行）
    var onDragging: ((Bool) -> Void)? = nil
    /// 拖动中的目标章节；松手才跳转
    @State private var dragging: Double?

    private var count: Int { vm.chapters.count }
    private var current: Int { vm.position.chapter }
    private var shownIndex: Int {
        let value = dragging.map { Int($0.rounded()) } ?? current
        return min(max(value, 0), max(count - 1, 0))
    }

    private var title: String {
        guard vm.chapters.indices.contains(shownIndex) else { return vm.currentChapterTitle }
        return dragging == nil ? vm.currentChapterTitle : vm.chapters[shownIndex].title
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(count == 0 ? "暂无章节" : (title.isEmpty ? "第 \(shownIndex + 1) 章" : title))
                    .font(.footnote.weight(.medium))
                    .lineLimit(1)
                    .foregroundStyle(dragging == nil ? Color.primary : Color.accentColor)
                Spacer(minLength: 8)
                Text(count == 0 ? "—"
                     : (dragging == nil
                        ? "\(current + 1)/\(count) · " + String(format: "%.1f%%", vm.progress(of: vm.position) * 100)
                        : "\(shownIndex + 1)/\(count)"))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                stepButton("上一章", enabled: current > 0) { vm.jump(toChapter: current - 1) }
                if count > 1 {
                    Slider(value: Binding(get: { dragging ?? Double(current) },
                                          set: { dragging = $0 }),
                           in: 0...Double(count - 1), step: 1) { editing in
                        onDragging?(editing)
                        if !editing, let target = dragging {
                            let index = Int(target.rounded())
                            dragging = nil
                            if index != current { vm.jump(toChapter: index, remember: true) }
                        }
                    }
                    .tint(sliderTint)
                    .accessibilityLabel("章节进度")
                    .accessibilityValue("第 \(shownIndex + 1) 章，共 \(count) 章")
                } else {
                    Capsule().fill(Color.primary.opacity(0.1)).frame(height: 4).frame(maxWidth: .infinity)
                }
                stepButton("下一章", enabled: current < count - 1) { vm.jump(toChapter: current + 1) }
            }
        }
    }

    private func stepButton(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
                .expandedHitArea(vertical: 5)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
    }
}

// MARK: - 菜单：拖滑杆时只留一行、自动隐藏（v0.60.8）

/// 菜单 5 秒无操作自动隐藏（我的 › 阅读设置 › 翻页与显示）；默认关
enum ReaderMenuAutoHide {
    static let key = "reader.menuAutoHide"
}

/// 自动隐藏计时的依据：这些有变化就重新计时
struct AutoHideKey: Hashable {
    let shown: Bool
    let activity: Int
    let busy: Bool
    let enabled: Bool
}

/// 拖动滑杆时的面板（v0.64.3）：什么都不变。
/// v0.60.8–v0.64.2：一按住滑杆，顶栏、面板的玻璃底和其余各行在 0.18 秒里淡出，只留正在拖的那一行（垫一块白底）。
/// 用户录屏（2026-12-25 22:32）：每点一下亮度 / 章节滑杆，整块菜单就淡成半透明，正文从按钮和图标中间透出来，
/// 松手又淡回来，像视频的叠化转场；白底也和阅读主题的纸色不一样。用户认为是 bug——面板改为拖动时保持原样，
/// 滑杆上方的正文本来就露在外面，字号、亮度、间距的效果照样实时看得到。
private struct DragFocusModifier: ViewModifier {
    let id: String
    let dragging: String?

    func body(content: Content) -> some View {
        content
    }
}

/// 面板的玻璃底：一直显示（v0.64.3 起拖滑杆时不再淡出，见 DragFocusModifier）
private struct CollapsibleGlassModifier<S: Shape>: ViewModifier {
    let collapsed: Bool
    let shape: S

    func body(content: Content) -> some View {
        content.background {
            Color.clear.glassPanel(in: shape)
        }
    }
}

extension View {
    fileprivate func dragFocus(_ id: String, dragging: String?) -> some View {
        modifier(DragFocusModifier(id: id, dragging: dragging))
    }

    fileprivate func collapsibleGlass<S: Shape>(collapsed: Bool, in shape: S) -> some View {
        modifier(CollapsibleGlassModifier(collapsed: collapsed, shape: shape))
    }
}
