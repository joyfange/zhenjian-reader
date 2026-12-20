import SwiftUI
import UIKit
import SwiftData

struct ReaderView: View {
    @ObservedObject var settings: ReaderSettings
    @StateObject private var vm: ReaderViewModel
    @ObservedObject private var replaceRules = ReplaceRuleStore.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var originalBrightness: CGFloat?
    private let onClose: () -> Void

    init(book: Book, settings: ReaderSettings, onClose: @escaping () -> Void) {
        self.settings = settings
        self.onClose = onClose
        // 这本书正在后台朗读：沿用那个模型，打开就停在读到的位置
        _vm = StateObject(wrappedValue: ReadAloudController.shared.readerModel(for: book) ?? ReaderViewModel(book: book))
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
            let style = settings.layoutStyle(systemDark: systemDark, replaceRevision: replaceRules.revision)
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
                AutoPageBar(vm: vm)
                    .environment(\.colorScheme, palette.isDark ? .dark : .light)
                ReadAloudFollowPrompt(vm: vm, speech: vm.speech)
                    .environment(\.colorScheme, palette.isDark ? .dark : .light)
                if vm.showReadAloud {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture { vm.showReadAloud = false }
                    VStack {
                        Spacer()
                        ReadAloudPanel(vm: vm, speech: vm.speech) { vm.showReadAloud = false }
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .environment(\.colorScheme, palette.isDark ? .dark : .light)
                }
                if let toast = vm.bookmarkToast {
                    VStack {
                        BookmarkToastView(added: toast.added)
                            .padding(.top, 8)
                            .transition(.move(edge: .top).combined(with: .opacity))
                        Spacer()
                    }
                    .environment(\.colorScheme, palette.isDark ? .dark : .light)
                    .allowsHitTesting(false)
                    .task(id: toast.id) {
                        try? await Task.sleep(nanoseconds: 1_400_000_000)
                        if vm.bookmarkToast?.id == toast.id { vm.bookmarkToast = nil }
                    }
                }
                if vm.selection != nil {
                    VStack {
                        Spacer()
                        SelectionBar(vm: vm)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    .environment(\.colorScheme, palette.isDark ? .dark : .light)
                }
            }
            .animation(.easeOut(duration: 0.2), value: vm.selection)
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: vm.bookmarkToast?.id)
            .animation(.easeOut(duration: 0.22), value: vm.showMenu)
            .animation(.spring(response: 0.34, dampingFraction: 0.88), value: vm.showReadAloud)
            .onAppear { vm.configure(geometry: geometry, style: style) }
            .onChange(of: geometry) { _, newValue in
                vm.configure(geometry: newValue, style: style)
            }
            .onChange(of: style) { _, newValue in
                vm.configure(geometry: geometry, style: newValue)
            }
        }
        .background {
            ReaderCloseGesture(bookID: vm.book.id, paperColor: palette.backgroundColor, onClose: onClose)
                .frame(width: 0, height: 0)
        }
        .statusBarHidden(true)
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
            applyScreenSettings()
            consumeJump()
        }
        .onDisappear {
            // 退出阅读页不停止朗读（书架底部有迷你播放条，锁屏也能控制）
            vm.speech.setReaderVisible(false)
            vm.stopAutoPage()
            ReadingStatsStore.shared.endReading()
            restoreScreenSettings()
        }
        .onChange(of: vm.isConfigured) { _, configured in
            if configured { consumeJump() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                ReadingStatsStore.shared.beginReading(vm.book.id)
            } else {
                ReadingStatsStore.shared.endReading()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: BookCloser.willClose)) { _ in
            // 合书动画一开始就把亮度慢慢调回系统值，免得回到书架后才突然变亮
            restoreScreenSettings()
        }
        .onChange(of: settings.keepScreenOn) { _, _ in applyScreenSettings() }
        .onChange(of: settings.useSystemBrightness) { _, _ in applyScreenSettings() }
        .onChange(of: settings.brightness) { _, _ in applyScreenSettings() }
        .sheet(isPresented: $vm.showSearch) {
            BookSearchView(vm: vm)
                .presentationDetents([.medium, .large])
                .glassSheetBackground()
        }
        .sheet(item: $vm.replaceDraft) { rule in
            ReplaceRuleEditor(rule: rule, groups: ReplaceRuleStore.shared.groups, bookTitle: vm.book.title) {
                ReplaceRuleStore.shared.save($0)
            }
            .glassSheetBackground()
        }
        .sheet(item: $vm.noteEditing) { annotation in
            NoteEditor(annotation: annotation) { text in vm.saveNote(annotation, text: text) }
                .presentationDetents([.medium])
                .glassSheetBackground()
        }
        .sheet(isPresented: $vm.showTOC) {
            TOCView(vm: vm)
                .presentationDetents([.medium, .large])
                .glassSheetBackground()
        }
        .sheet(isPresented: $vm.showSettings) {
            ReaderSettingsSheet(settings: settings, isEPUB: ["epub", "mobi"].contains(vm.book.format), systemDark: systemDark)
                .presentationDetents([.medium, .large])
                .glassSheetBackground()
        }
    }

    private var screen: UIScreen? { BookOpener.keyWindow()?.windowScene?.screen }

    private func applyScreenSettings() {
        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenOn || (vm.speech.isActive && vm.speech.wakeLock)
        guard let screen else { return }
        if settings.useSystemBrightness {
            if let original = originalBrightness {
                BrightnessRamp.set(original, on: screen)
                originalBrightness = nil
            }
        } else {
            if originalBrightness == nil { originalBrightness = screen.brightness }
            BrightnessRamp.set(CGFloat(min(max(settings.brightness, 0.02), 1)), on: screen, duration: 0)
        }
    }

    private func restoreScreenSettings() {
        UIApplication.shared.isIdleTimerDisabled = false
        if let original = originalBrightness, let screen {
            BrightnessRamp.set(original, on: screen)
        }
        originalBrightness = nil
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

    private var isDark: Bool { settings.effectivePalette(systemDark: systemDark).isDark }

    /// 外观主题 › 界面效果 › 进度条跟随外观：滑杆用主题强调色
    private var sliderTint: Color? {
        guard !appTheme.isStandard, appTheme.customization.progressBarFollowsTheme else { return nil }
        return AppThemeColor.color(appTheme.swatches(dark: isDark).accent)
    }

    var body: some View {
        VStack(spacing: 0) {
            if vm.showMenu {
                topBar
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { vm.showMenu = false }
            if vm.showMenu {
                bottomPanel
                    .tint(sliderTint)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .environment(\.colorScheme, isDark ? .dark : .light)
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

                VStack(alignment: .leading, spacing: 1) {
                    Text(vm.book.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(vm.currentChapterTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.horizontal, 16)
                .frame(height: 44)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassPanel(in: Capsule())

                Button {
                    vm.toggleBookmark()
                } label: {
                    Image(systemName: vm.currentPageBookmark == nil ? "bookmark" : "bookmark.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(vm.currentPageBookmark == nil ? Color.primary : Color.orange)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassPanel(in: Circle(), interactive: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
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
            .glassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            HStack(spacing: 8) {
                chatButton(.toc, symbol: "list.bullet", label: "目录") {
                    vm.showMenu = false
                    vm.showTOC = true
                }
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
                    vm.showMenu = false
                    if vm.speech.isActive { vm.showReadAloud = true } else { vm.speech.start(with: vm) }
                }
                chatButton(.style, symbol: "textformat.size", label: "设置") {
                    vm.showMenu = false
                    vm.showSettings = true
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
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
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
                menuButton("搜索", item: .search, icon: "magnifyingglass") {
                    vm.showMenu = false
                    vm.showSearch = true
                }
                ReadAloudMenuButton(vm: vm, speech: vm.speech, iconSize: toolbarIconSize,
                                    customIcon: appTheme.isStandard ? nil
                                        : ThemeAssetStore.shared.image(for: appTheme.customization.readerToolbarIcon(.tts, dark: isDark)))
                menuButton(vm.autoPaging ? "停止" : "自动", item: nil, icon: vm.autoPaging ? "stop.circle" : "play.circle") {
                    if vm.autoPaging { vm.stopAutoPage() } else { vm.startAutoPage() }
                }
                menuButton(isDark ? "日间" : "夜间", item: nil, icon: isDark ? "sun.max" : "moon") {
                    settings.toggleNight(systemDark: systemDark)
                }
                menuButton("设置", item: .style, icon: "textformat.size") {
                    vm.showMenu = false
                    vm.showSettings = true
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .glassPanel(in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private var chapterControls: some View {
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
                Slider(value: brightnessBinding, in: 0.02...1)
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
                }
                .buttonStyle(.plain)
            }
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
            }
            .safeAreaInset(edge: .bottom) {
                if isSelecting, tab != 0 {
                    let items = tab == 1 ? bookmarks : highlights
                    BatchSelectionBar(selection: $selection, all: items.map(\.id), unit: "条", actions: [
                        BatchAction(title: "复制", icon: "doc.on.doc") {
                            UIPasteboard.general.string = items.filter { selection.contains($0.id) }
                                .map { $0.note.isEmpty ? $0.text : "\($0.text)\n\($0.note)" }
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
                    vm.jump(toChapter: index)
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

    /// 书签按章分组（参照 Yuedu）：章名只出现一次，点章名跳到这一章开头；章内按书中位置排列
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
                emptyRow("没有书签", detail: "在想记住的那一页向下拉，或点一下右上角的书签按钮。")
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
                        let targets = offsets.map { group.items[$0] }
                        for target in targets { vm.delete(target) }
                    }
                } header: {
                    Button {
                        vm.jump(toChapter: group.chapter)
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

    private var highlightList: some View {
        List {
            if highlights.isEmpty {
                emptyRow("还没有高亮和笔记", detail: "长按正文选中一句，再选颜色或写笔记")
            }
            ForEach(highlights) { item in
                SelectableRow(id: item.id, isSelecting: isSelecting, selection: $selection) {
                Button {
                    vm.open(item)
                    dismiss()
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color(uiColor: HighlightColors.color(item.colorIndex)))
                            .frame(width: 4)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.text).font(.subheadline).lineLimit(3)
                            if !item.note.isEmpty {
                                Text(item.note).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                            }
                            Text(item.chapterTitle).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                }
                .listRowBackground(Color.clear)
                .swipeActions {
                    Button(role: .destructive) { vm.delete(item) } label: { Label("删除", systemImage: "trash") }
                    Button { vm.noteEditing = item } label: { Label("笔记", systemImage: "square.and.pencil") }
                        .tint(Color.accentColor)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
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

struct SelectionBar: View {
    @ObservedObject var vm: ReaderViewModel

    var body: some View {
        if let selection = vm.selection {
            VStack(alignment: .leading, spacing: 12) {
                Text(selection.text)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                HStack(spacing: 12) {
                    ForEach(HighlightColors.all.indices, id: \.self) { index in
                        Button {
                            vm.highlightSelection(color: index)
                        } label: {
                            Circle()
                                .fill(Color(uiColor: HighlightColors.color(index)))
                                .frame(width: 26, height: 26)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 4)
                    barButton("笔记", icon: "square.and.pencil") { vm.noteForSelection() }
                    barButton("复制", icon: "doc.on.doc") { vm.copySelection() }
                    barButton("净化", icon: "wand.and.stars") { vm.replaceSelection() }
                    if selection.annotationID != nil {
                        barButton("删除", icon: "trash") { vm.deleteSelectionAnnotation() }
                    }
                }
            }
            .padding(16)
            .glassPanel(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
    }

    private func barButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 16))
                Text(title).font(.caption2)
            }
            .frame(minWidth: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 笔记编辑

struct NoteEditor: View {
    let annotation: Annotation
    let onSave: (String) -> Void
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text(annotation.text)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassPanel(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                TextEditor(text: $text)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .glassPanel(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .padding(16)
            .navigationTitle("笔记")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        onSave(text)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear { text = annotation.note }
        }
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

    var body: some View {
        NavigationStack {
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
                }
                if !results.isEmpty {
                    Section {
                        ForEach(results) { hit in
                            Button {
                                vm.open(hit, query: searchedQuery)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(hit.chapterTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    highlighted(hit.snippet).font(.subheadline).lineLimit(2)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.clear)
                        }
                    } header: {
                        Text(results.count >= 500 ? "前 500 条结果" : "共 \(results.count) 条结果")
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

    private func runSearch() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        task?.cancel()
        searching = true
        searchedQuery = text
        task = Task {
            let hits = await vm.search(text)
            guard !Task.isCancelled else { return }
            results = hits
            searching = false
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

/// 自动翻页时底部的小胶囊：每页秒数调节、停止
struct AutoPageBar: View {
    @ObservedObject var vm: ReaderViewModel

    var body: some View {
        VStack {
            Spacer()
            if vm.autoPaging && !vm.showMenu && vm.selection == nil {
                HStack(spacing: 14) {
                    Image(systemName: "book.pages").font(.footnote)
                    Button {
                        vm.autoPageSeconds = max(3, vm.autoPageSeconds - (vm.autoPageSeconds > 20 ? 5 : 1))
                    } label: {
                        Image(systemName: "minus").frame(width: 26, height: 26).contentShape(Rectangle())
                    }
                    Text("每屏 \(Int(vm.autoPageSeconds)) 秒")
                        .font(.footnote.monospacedDigit())
                        .frame(minWidth: 70)
                    Button {
                        vm.autoPageSeconds = min(120, vm.autoPageSeconds + (vm.autoPageSeconds >= 20 ? 5 : 1))
                    } label: {
                        Image(systemName: "plus").frame(width: 26, height: 26).contentShape(Rectangle())
                    }
                    Button {
                        vm.stopAutoPage()
                    } label: {
                        Image(systemName: "xmark").font(.footnote.weight(.semibold)).frame(width: 26, height: 26).contentShape(Rectangle())
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassPanel(in: Capsule(), interactive: true)
                .padding(.bottom, 26)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.2), value: vm.autoPaging)
    }
}


/// 书签加入 / 移除后的提示（参照 Yuedu：顶部一颗不挡手的胶囊，1.4 秒后消失）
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
