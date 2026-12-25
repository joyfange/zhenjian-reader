import SwiftUI
import UIKit
import PhotosUI

// MARK: - 编辑会话：草稿和预览设置放在一个对象里，编辑页和点进去的子页（颜色、图片、蒙版）共用同一个实时预览

@MainActor
final class TitlePreviewSession: ObservableObject {
    /// 当前打开的编辑会话（子页面借它显示同一个预览；编辑页关闭后自动释放）
    static weak var current: TitlePreviewSession?

    @Published var style: ChapterTitleStyle
    @Published var night: Bool
    /// 示例标题：-1 当前章节 · -2 本书里挑的一章（chosenTitle）· 0… 内置示例
    @Published var sampleIndex = -1
    @Published var chosenTitle: String?
    /// 按住「对比」时预览显示打开编辑器时的样子
    @Published var comparing = false
    let settings: ReaderSettings
    let systemDark: Bool
    let sampleTitle: String?
    let sampleBody: String?
    /// 打开编辑器时的样式（对比用）
    let original: ChapterTitleStyle
    /// 当前书的章节名（预览可以换成本书任意一章）
    let bookChapters: [String]
    /// 真实章节排版：当前章 / 从目录挑的章用阅读页同一套排版预览
    let chapterSource: TitleChapterSource?

    init(style: ChapterTitleStyle, settings: ReaderSettings, systemDark: Bool, sampleTitle: String?, sampleBody: String?,
         bookChapters: [String] = [], chapterSource: TitleChapterSource? = nil) {
        self.chapterSource = chapterSource
        self.style = style
        self.original = style
        self.settings = settings
        self.systemDark = systemDark
        self.sampleTitle = sampleTitle
        self.sampleBody = sampleBody
        var seen = Set<String>()
        self.bookChapters = bookChapters
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        night = settings.effectivePalette(systemDark: systemDark).isDark
    }

    /// 预览实际画的样式：按住对比时是打开时的样子
    var shownStyle: ChapterTitleStyle { comparing ? original : style }

    var palette: ReaderPalette {
        settings.palette(for: night ? settings.nightTheme : settings.dayTheme)
    }

    var layout: LayoutStyle {
        var value = settings.layoutStyle(systemDark: systemDark)
        value.palette = palette
        return value
    }

    var theme: TitleThemeColors { TitleThemeColors(palette: palette) }

    var margin: CGFloat { CGFloat(settings.margin) }

    /// 预览里模拟的页眉（阅读设置关了页眉就不画）
    var tips: ReaderTipConfig? { settings.showHeader ? settings.tipConfig : nil }

    var previewTitle: String {
        if sampleIndex == -2, let chosenTitle { return chosenTitle }
        if sampleIndex >= 0, sampleIndex < TitleSamples.titles.count { return TitleSamples.titles[sampleIndex].0 }
        let title = sampleTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? TitleSamples.titles[0].0 : title
    }

    var previewBody: String {
        let body = sampleBody?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return sampleIndex == -1 && !body.isEmpty ? body : TitleSamples.body
    }

    /// 预览排的真实章节：当前章（-1）或从目录挑的章（-2）；内置示例标题时为 nil（用示例正文）
    var previewChapter: TitleChapterPick? {
        guard let chapterSource else { return nil }
        if sampleIndex == -1 { return chapterSource.pick(chapterSource.currentIndex) }
        if sampleIndex == -2, let chosenTitle { return chapterSource.pick(chapterSource.index(ofTitle: chosenTitle)) }
        return nil
    }

    /// 阅读页的页面几何（按当前窗口和阅读设置算，和阅读页一样）：编辑页算头图实际大小、取景框比例用
    var readerGeometry: PageGeometry { TitlePreviewGeometry.reader(settings: settings) }

    /// 头图在阅读页上实际排出来的大小
    func headerMetrics(_ header: TitleHeader, fullPage: Bool = false) -> TitleHeaderMetrics {
        let geometry = readerGeometry
        let frame = geometry.textFrame
        return header.metrics(pageWidth: geometry.size.width, textWidth: frame.width, pageHeight: frame.height,
                              topInset: frame.minY, fullPage: fullPage)
    }
}

/// 预览浮窗的大小：收起 / 标准 / 加高
enum TitlePreviewSize: Int {
    case collapsed = 0, regular, tall
    static let key = "titleEditor.previewSize"
}

/// 钉在页面底部的预览浮窗：控件在它后面滚动，调哪个参数都能看见效果；可收起成一条、可加高
struct TitlePreviewDock: View {
    @ObservedObject var session: TitlePreviewSession
    /// 可用高度（按页面高度限制浮窗，不把控件区挤没）
    var available: CGFloat
    /// 是否显示示例标题、日夜切换（子页面只看效果，也保留切换）
    var showsControls = true
    @AppStorage(TitlePreviewSize.key) private var sizeRaw = TitlePreviewSize.regular.rawValue
    /// 键盘弹出时暂时收起（不改记住的大小），输入框不会被挤到看不见
    @State private var keyboardShown = false
    @State private var pickingChapter = false

    private var size: TitlePreviewSize {
        keyboardShown ? .collapsed : (TitlePreviewSize(rawValue: sizeRaw) ?? .regular)
    }

    private var previewHeight: CGFloat {
        let wanted: CGFloat = size == .tall ? 360 : 200
        let cap = available * (size == .tall ? 0.55 : 0.36)
        return max(min(wanted, cap), 110)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let collapsed = size == .collapsed
        VStack(spacing: 0) {
            header
            // v0.60.9：预览图一直留着（收起时只是高度变成 0、裁掉、淡出），不再插入 / 移除。
            // 以前展开时预览从下面「滑进来」又不裁切，和标题行叠在一起像残影；每次展开还要新建预览、重新排版画图，
            // 先空白一下再出现。收起时预览图本身的大小不变，展开后直接显示，不用重画
            TitlePagePreview(style: session.shownStyle, layout: session.layout, title: session.previewTitle,
                             body: session.previewBody, margin: session.margin, tips: session.tips,
                             reader: session.readerGeometry, chapter: session.previewChapter)
                .frame(height: previewHeight)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.08)))
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
                .frame(height: collapsed ? 0 : previewHeight + 8, alignment: .top)
                .clipped()
                .opacity(collapsed ? 0 : 1)
                .allowsHitTesting(!collapsed)
                .accessibilityHidden(collapsed)
        }
        .clipShape(shape)
        .background {
            shape
                .fill(.regularMaterial)
                .shadow(color: .black.opacity(0.14), radius: 14, y: 4)
        }
        .overlay(shape.stroke(Color.primary.opacity(0.06)))
        .frame(maxWidth: 720)
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 6)
        .animation(.spring(response: 0.32, dampingFraction: 0.88), value: sizeRaw)
        .animation(.easeOut(duration: 0.2), value: keyboardShown)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardShown = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardShown = false }
        .sheet(isPresented: $pickingChapter) {
            TitleChapterPickerSheet(chapters: session.bookChapters, current: session.sampleIndex == -2 ? session.chosenTitle : nil) { title in
                session.chosenTitle = title
                session.sampleIndex = -2
            }
        }
    }

    /// 示例标题：当前章节 + 几种典型写法
    private var sampleItems: [PopoverMenuItem] {
        let session = self.session
        var items = [PopoverMenuItem(title: "当前章节", subtitle: session.sampleTitle, checked: session.sampleIndex == -1) {
            session.sampleIndex = -1
        }]
        if !session.bookChapters.isEmpty {
            items.append(PopoverMenuItem(title: "本书的其他章节…", subtitle: session.sampleIndex == -2 ? session.chosenTitle : "从目录里挑一章看效果",
                                         checked: session.sampleIndex == -2, afterDismiss: true) {
                pickingChapter = true
            })
        }
        for index in TitleSamples.titles.indices {
            let sample = TitleSamples.titles[index]
            items.append(PopoverMenuItem(title: sample.1, subtitle: sample.0, checked: session.sampleIndex == index) {
                session.sampleIndex = index
            })
        }
        return items
    }

    private var header: some View {
        HStack(spacing: 14) {
            Button {
                if keyboardShown {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    sizeRaw = TitlePreviewSize.regular.rawValue
                } else {
                    sizeRaw = (size == .collapsed ? TitlePreviewSize.regular : .collapsed).rawValue
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "eye").font(.footnote)
                    Text(session.comparing ? "修改前" : "预览").font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.up")
                        .font(.caption.weight(.bold))
                        .rotationEffect(.degrees(size == .collapsed ? 0 : 180))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
            if showsControls {
                PopoverMenu(items: sampleItems) {
                    Image(systemName: "text.badge.checkmark").font(.subheadline).foregroundStyle(.tint)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("示例标题")
            }
            if session.style != session.original {
                // 按住看打开编辑器时的样子，松手回到现在的
                Image(systemName: session.comparing ? "square.split.2x1.fill" : "square.split.2x1")
                    .font(.subheadline)
                    .foregroundStyle(.tint)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
                    .onLongPressGesture(minimumDuration: 0.05, maximumDistance: 40, perform: {}, onPressingChanged: { pressing in
                        session.comparing = pressing
                        if pressing { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                    })
                    .accessibilityLabel("按住对比修改前")
                    .accessibilityAddTraits(.isButton)
            }
            Button { session.night.toggle() } label: {
                Image(systemName: session.night ? "moon.fill" : "sun.max").font(.subheadline)
            }
            .accessibilityLabel(session.night ? "夜间预览" : "日间预览")
            if size != .collapsed {
                Button {
                    sizeRaw = (size == .tall ? TitlePreviewSize.regular : .tall).rawValue
                } label: {
                    Image(systemName: size == .tall ? "rectangle.compress.vertical" : "rectangle.expand.vertical").font(.subheadline)
                }
                .accessibilityLabel(size == .tall ? "缩小预览" : "放大预览")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 42)
    }
}

/// 子页面（颜色、图片、字体、蒙版图）也钉上同一个预览：在编辑页里点进去时才有
struct TitleLivePreviewHost<Content: View>: View {
    let content: Content
    @State private var session = TitlePreviewSession.current

    var body: some View {
        if let session {
            GeometryReader { proxy in
                content
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        TitlePreviewDock(session: session, available: proxy.size.height)
                    }
            }
        } else {
            content
        }
    }
}

extension View {
    func titleLivePreview() -> some View { TitleLivePreviewHost(content: self) }
}

// MARK: - 标题样式编辑器：分页签调参数，底部钉着实时预览，可撤销 / 重做 / 还原

struct ChapterTitleEditorPage: View {
    let original: ChapterTitleStyle
    let isNew: Bool
    @ObservedObject var settings: ReaderSettings
    let systemDark: Bool
    var sampleTitle: String? = nil
    var sampleBody: String? = nil
    /// 保存后只应用到这本书（nil = 应用到全局）
    var applyBookID: String? = nil

    init(original: ChapterTitleStyle, isNew: Bool, settings: ReaderSettings, systemDark: Bool,
         sampleTitle: String? = nil, sampleBody: String? = nil, applyBookID: String? = nil, bookChapters: [String] = [],
         chapterSource: TitleChapterSource? = nil) {
        self.original = original
        self.isNew = isNew
        self.settings = settings
        self.systemDark = systemDark
        self.sampleTitle = sampleTitle
        self.sampleBody = sampleBody
        self.applyBookID = applyBookID
        _session = StateObject(wrappedValue: TitlePreviewSession(style: original, settings: settings, systemDark: systemDark,
                                                                 sampleTitle: sampleTitle, sampleBody: sampleBody,
                                                                 bookChapters: bookChapters, chapterSource: chapterSource))
    }

    enum Tab: String, CaseIterable, Identifiable {
        case structure, text, box, decor, header, layout, cleanup
        var id: String { rawValue }
        var name: String {
            switch self {
            case .structure: return "结构"
            case .text: return "文字"
            case .box: return "卡片"
            case .decor: return "装饰"
            case .header: return "头图"
            case .layout: return "版式"
            case .cleanup: return "清洗"
            }
        }
        var icon: String {
            switch self {
            case .structure: return "square.split.1x2"
            case .text: return "textformat"
            case .box: return "rectangle.roundedtop"
            case .decor: return "sparkles"
            case .header: return "photo"
            case .layout: return "arrow.up.and.down.text.horizontal"
            case .cleanup: return "wand.and.stars"
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var library = ChapterTitleLibrary.shared
    @StateObject private var session: TitlePreviewSession
    @State private var loaded = false
    @State private var history: [ChapterTitleStyle] = []
    @State private var future: [ChapterTitleStyle] = []
    /// 撤销 / 还原造成的修改不记入历史
    @State private var ignoreValue: ChapterTitleStyle?
    @State private var lastPush = Date.distantPast
    @State private var tab: Tab = .structure
    @State private var message: String?
    @State private var confirmsDiscard = false

    /// 草稿就是会话里的样式：子页面改的也是它
    private var draft: ChapterTitleStyle {
        get { session.style }
        nonmutating set { session.style = newValue }
    }

    private var theme: TitleThemeColors { session.theme }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    tabContent
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 24)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .top, spacing: 0) {
                tabs.background(.bar)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                TitlePreviewDock(session: session, available: proxy.size.height)
            }
        }
        .themePage(.settings)
        .navigationTitle(draft.name)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .hidesRootTabBar()
        .toolbar { toolbar }
        .onAppear {
            TitlePreviewSession.current = session
            guard !loaded else { return }
            loaded = true
        }
        .onChange(of: session.style) { old, new in
            if let ignored = ignoreValue, ignored == new {
                ignoreValue = nil
                return
            }
            guard loaded else { return }
            let now = Date()
            // 拖滑块时连续的修改合成一步
            if history.last != old, now.timeIntervalSince(lastPush) > 0.7 || history.isEmpty {
                history.append(old)
                if history.count > 80 { history.removeFirst() }
            }
            lastPush = now
            future.removeAll()
        }
        .confirmationDialog("放弃未保存的修改？", isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button("放弃修改", role: .destructive) { dismiss() }
            Button("保存") { save() }
        }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(message ?? "") }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                if draft != original || isNew { confirmsDiscard = true } else { dismiss() }
            } label: { Image(systemName: "chevron.left") }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(history.isEmpty)
            Button { redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(future.isEmpty)
            Menu {
                Button { restore(original) } label: { Label("还原到打开时", systemImage: "arrow.counterclockwise") }
                Menu("套用内置样式的参数") {
                    ForEach(TitlePresets.all) { preset in
                        Button(preset.name) {
                            var value = preset
                            value.id = draft.id
                            value.name = draft.name
                            value.group = draft.group
                            draft = value
                        }
                    }
                }
                Button {
                    var copy = draft
                    copy.id = UUID().uuidString
                    copy.name = library.uniqueName(draft.name + " 副本")
                    library.save(copy)
                    message = "已另存为「\(copy.name)」"
                } label: { Label("另存为新样式", systemImage: "plus.square.on.square") }
                Button {
                    if let code = library.shareCode(for: [draft]) {
                        UIPasteboard.general.string = code
                        message = "分享码已复制"
                    }
                } label: { Label("复制分享码", systemImage: "doc.on.doc") }
            } label: { Image(systemName: "ellipsis.circle") }
            Button("保存") { save() }.fontWeight(.semibold)
        }
    }

    private func undo() {
        guard let last = history.popLast() else { return }
        future.append(draft)
        restore(last, record: false)
    }

    private func redo() {
        guard let next = future.popLast() else { return }
        history.append(draft)
        restore(next, record: false)
    }

    private func restore(_ value: ChapterTitleStyle, record: Bool = true) {
        if record {
            history.append(draft)
            future.removeAll()
        }
        guard value != draft else { return }
        ignoreValue = value
        draft = value
    }

    private func save() {
        let saved = library.save(draft)
        if let applyBookID {
            library.selectForBook(applyBookID, saved.id)
        } else if isNew || library.data.globalID == original.id {
            library.selectGlobal(saved.id)
        }
        dismiss()
    }

    /// 这个页签里有没有改过（和打开时比）：页签上标一个小圆点，改了哪些地方一眼看出来
    private func changed(_ item: Tab) -> Bool {
        let a = draft, b = original
        switch item {
        case .structure:
            return a.name != b.name || a.group != b.group || a.summary != b.summary || a.numbering != b.numbering
                || a.layout.arrangement != b.layout.arrangement || a.layout.align != b.layout.align
                || a.layout.gap != b.layout.gap || a.layout.separator != b.layout.separator
                || a.volume.mode != b.volume.mode || a.volume.numeral != b.volume.numeral
                || a.volume.template != b.volume.template || a.volume.fullPage != b.volume.fullPage
        case .text:
            return a.nameText != b.nameText || a.numberText != b.numberText || a.subtitleText != b.subtitleText
                || a.volume.text != b.volume.text
        case .box: return a.box != b.box
        case .decor: return a.ornament != b.ornament || a.corners != b.corners || a.watermark != b.watermark
        case .header: return a.header != b.header
        case .layout:
            var x = a.layout, y = b.layout
            x.arrangement = y.arrangement; x.align = y.align; x.gap = y.gap; x.separator = y.separator
            return x != y || a.dropCap != b.dropCap || a.autoDark != b.autoDark
        case .cleanup: return a.cleanup != b.cleanup
        }
    }

    private var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Tab.allCases) { item in
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { tab = item }
                    } label: {
                        Label(item.name, systemImage: item.icon)
                            .font(.subheadline.weight(tab == item ? .semibold : .regular))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .foregroundStyle(tab == item ? Color.white : Color.primary)
                            .background(tab == item ? Color.accentColor : Color.primary.opacity(0.07), in: Capsule())
                            .overlay(alignment: .topTrailing) {
                                if changed(item) {
                                    Circle()
                                        .fill(Color.orange)
                                        .overlay(Circle().stroke(Color(uiColor: .systemBackground), lineWidth: 1.5))
                                        .frame(width: 8, height: 8)
                                        .offset(x: -2, y: 1)
                                        .accessibilityHidden(true)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(changed(item) ? "已修改" : "")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case .structure: TitleStructureTab(style: $session.style, library: library)
        case .text: TitleTextTab(style: $session.style, theme: theme)
        case .box: TitleBoxTab(style: $session.style, theme: theme)
        case .decor: TitleDecorTab(style: $session.style, theme: theme)
        case .header:
            TitleHeaderTab(style: $session.style, theme: theme,
                           metricsFor: { [session] header in session.headerMetrics(header, fullPage: session.style.layout.fullPage) })
        case .layout: TitleLayoutTab(style: $session.style, theme: theme)
        case .cleanup: TitleCleanupTab(style: $session.style, conversion: settings.chineseConversion)
        }
    }
}

// MARK: - 预览：从本书目录里挑一章

struct TitleChapterPickerSheet: View {
    let chapters: [String]
    let current: String?
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var shown: [String] {
        let words = query.lowercased().split(whereSeparator: { $0 == " " || $0 == "\u{3000}" }).map(String.init)
        guard !words.isEmpty else { return chapters }
        return chapters.filter { title in words.allSatisfy { title.lowercased().contains($0) } }
    }

    var body: some View {
        NavigationStack {
            List(shown, id: \.self) { title in
                Button {
                    onPick(title)
                    dismiss()
                } label: {
                    HStack {
                        Text(title).foregroundStyle(.primary).lineLimit(2)
                        Spacer()
                        if title == current { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索章节名")
            .navigationTitle("用哪一章预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } }
            }
            .overlay {
                if shown.isEmpty { ContentUnavailableView.search(text: query) }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - 通用控件

/// 菜单式选择。
/// 不用 SwiftUI 的 Menu：iOS 26 的 Menu 会把右边的「当前值」拎起来变形成菜单，关掉后这段文字留在自己的图层里，
/// 页面一滚动（或内容高度变了）它就和所在的行错开、上下乱跳（v0.60.3 选「隐藏页眉」后看到的就是这个）。
/// 改用 App 自己的弹出卡片（PopoverMenu）：弹出时页面不能滚，关掉后文字原样留在行里。
struct TitleMenuPicker<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]

    private var current: String { options.first { $0.0 == selection }?.1 ?? "" }

    var body: some View {
        PopoverMenu(items: options.map { option in
            PopoverMenuItem(title: option.1, checked: option.0 == selection) { selection = option.0 }
        }) {
            HStack(spacing: 6) {
                Text(title).foregroundStyle(.primary)
                Spacer(minLength: 8)
                Text(current).foregroundStyle(.secondary).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel("\(title)：\(current)")
    }
}

/// 一个 Double 参数的滑块（单行，带加减和数字输入）。
/// callout：拖动时在手指上方浮出的示意图（九宫格分割线、取景框、实际大小…），正在调的东西就在手边，
/// 不会被底部预览挡住，也不用往上找
struct TitleSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    /// 默认值（双击名称恢复）。和各分区「恢复默认」一样取模型的默认值
    var reset: Double? = nil
    var step: Double = 1
    var digits = 0
    var unit: String? = nil
    var callout: (() -> AnyView)? = nil
    @State private var dragging = false

    var body: some View {
        ValueSlider(title: title, value: $value, range: range, step: step,
                    format: ValueSlider.decimals(digits), unit: unit, compact: true,
                    onEditingChanged: { editing in
                        guard callout != nil else { return }
                        withAnimation(.easeOut(duration: 0.15)) { dragging = editing }
                    },
                    defaultValue: reset)
        .overlay(alignment: .top) {
            if dragging, let callout {
                callout()
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.primary.opacity(0.08)))
                    .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
                    // 浮在这一行的正上方（底边离行顶 6pt），手指按着滑块也看得见
                    .alignmentGuide(.top) { $0[.bottom] + 6 }
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .bottom)))
            }
        }
        .zIndex(dragging ? 10 : 0)
    }
}

/// 颜色行：色块 + 名称，点进去改
struct TitleColorRow: View {
    let title: String
    @Binding var color: TitleColor
    let theme: TitleThemeColors
    var role: TitleColorRole = .ink

    var body: some View {
        NavigationLink {
            TitleColorEditor(title: title, color: $color, theme: theme, role: role)
        } label: {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                Text(color.source == .custom ? color.color.hexString : color.source.name)
                    .font(.footnote).foregroundStyle(.secondary)
                TitleSwatch(color: color.resolve(theme, role: role))
            }
        }
    }
}

struct TitleSwatch: View {
    let color: UIColor
    var size: CGFloat = 24

    var body: some View {
        ZStack {
            // 棋盘格衬底：看得出透明度
            Canvas { context, canvasSize in
                let cell = canvasSize.width / 4
                for row in 0..<4 {
                    for column in 0..<4 where (row + column) % 2 == 0 {
                        context.fill(Path(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell)),
                                     with: .color(Color.gray.opacity(0.25)))
                    }
                }
            }
            Color(uiColor: color)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.primary.opacity(0.15)))
    }
}

/// 颜色编辑：跟随主题 / 自定义（系统取色器、十六进制、常用色、最近用过）、透明度、夜间单独设色
struct TitleColorEditor: View {
    let title: String
    @Binding var color: TitleColor
    let theme: TitleThemeColors
    var role: TitleColorRole = .ink
    @ObservedObject private var library = ChapterTitleLibrary.shared
    @State private var hex = ""

    private let swatches = ["#1F1F1F", "#4A4A4A", "#8C8C8C", "#FFFFFF", "#C0392B", "#B5523B", "#E8B44C", "#C9A227",
                            "#2E7D5B", "#3B6EA8", "#5B4A7A", "#26304A", "#F3E9DA", "#FF5E9C", "#4FA8FF", "#7A5C2E"]
    private let grid = Array(repeating: GridItem(.flexible(), spacing: 8), count: 8)

    var body: some View {
        MinePage(title: title) {
            HStack(spacing: 16) {
                VStack(spacing: 4) {
                    TitleSwatch(color: color.resolve(TitleThemeColors(palette: dayPalette), role: role), size: 44)
                    Text("日间").font(.caption2).foregroundStyle(.secondary)
                }
                VStack(spacing: 4) {
                    TitleSwatch(color: color.resolve(TitleThemeColors(palette: nightPalette), role: role), size: 44)
                    Text("夜间").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 6)
            SettingsCard(title: "颜色来源") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(TitleColor.Source.allCases) { source in
                        Button { color.source = source } label: {
                            HStack(spacing: 5) {
                                if source != .custom {
                                    // 跟随主题的色块：当前预览主题下的实际颜色
                                    TitleSwatch(color: TitleColor(source: source).resolve(theme, role: role), size: 14)
                                }
                                Text(source.name).font(.subheadline)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .foregroundStyle(color.source == source ? Color.white : Color.primary)
                            .background(color.source == source ? Color.accentColor : Color.primary.opacity(0.07), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text("跟随主题的颜色会随阅读主题、日夜间自动变化").font(.caption).foregroundStyle(.secondary).cardFootnote()
            }
            if color.source == .custom { customSection }
            SettingsCard(title: "透明度") {
                HStack(spacing: 6) {
                    ForEach([100, 80, 60, 45, 20, 0], id: \.self) { value in
                        let selected = Int((color.opacity * 100).rounded()) == value
                        Button { color.opacity = Double(value) / 100 } label: {
                            Text(value == 0 ? "透明" : "\(value)")
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .foregroundStyle(selected ? Color.white : Color.primary)
                                .background(selected ? Color.accentColor : Color.primary.opacity(0.07), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                TitleSlider(title: "不透明度", value: Binding(get: { color.opacity * 100 }, set: { color.opacity = $0 / 100 }),
                            range: 0...100, reset: 100, step: 1, unit: "%")
            }
        }
        .onAppear { hex = color.color.hexString }
        .onDisappear { if color.source == .custom { library.rememberColor(color.color) } }
        .titleLivePreview()
    }

    private var dayPalette: ReaderPalette {
        ReaderPalette(background: RGBAColor(theme.isDark ? UIColor(white: 0.96, alpha: 1) : theme.background),
                      text: RGBAColor(theme.isDark ? UIColor(white: 0.15, alpha: 1) : theme.text))
    }

    private var nightPalette: ReaderPalette {
        ReaderPalette(background: RGBAColor(theme.isDark ? theme.background : UIColor(white: 0.1, alpha: 1)),
                      text: RGBAColor(theme.isDark ? theme.text : UIColor(white: 0.82, alpha: 1)))
    }

    private func applyHex() {
        let cleaned = hex.trimmingCharacters(in: .whitespaces)
        let digits = cleaned.replacingOccurrences(of: "#", with: "")
        guard digits.count == 6, UInt64(digits, radix: 16) != nil else { return }
        let parsed = RGBAColor.hex(digits)
        if parsed.hexString != color.color.hexString { color.color = parsed }
    }

    private var customSection: some View {
        SettingsCard(title: "自定义颜色") {
            ColorPicker("取色器", selection: Binding(get: { color.color.color }, set: {
                color.color = RGBAColor(UIColor($0))
                color.color.alpha = 1
                hex = color.color.hexString
            }), supportsOpacity: false)
            HStack {
                Text("十六进制")
                Spacer()
                TextField("#RRGGBB", text: $hex)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .onSubmit { applyHex() }
                    // 输入满 6 位就生效，不必按回车（以前只在按回车时生效，直接返回就丢了）
                    .onChange(of: hex) { _, _ in applyHex() }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("常用").font(.caption).foregroundStyle(.secondary)
                LazyVGrid(columns: grid, spacing: 8) {
                    ForEach(swatches, id: \.self) { value in
                        Button {
                            color.color = RGBAColor.hex(value)
                            hex = value
                        } label: { TitleSwatch(color: RGBAColor.hex(value).uiColor, size: 30) }
                        .buttonStyle(.plain)
                    }
                }
                HStack {
                    Text("我的颜色").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        library.saveColor(color.color)
                    } label: {
                        Label("收藏当前颜色", systemImage: "plus.circle").font(.caption)
                    }
                    .buttonStyle(.borderless)
                }
                if library.data.savedColors.isEmpty {
                    Text("点「收藏当前颜色」把常用的颜色存起来，所有标题样式都能用。长按可删除。")
                        .font(.caption2).foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: grid, spacing: 8) {
                        ForEach(library.data.savedColors, id: \.self) { value in
                            Button {
                                color.color = value
                                hex = value.hexString
                            } label: { TitleSwatch(color: value.uiColor, size: 30) }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button(role: .destructive) { library.removeSavedColor(value) } label: {
                                    Label("从我的颜色删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
                if !library.data.recentColors.isEmpty {
                    Text("最近使用").font(.caption).foregroundStyle(.secondary)
                    LazyVGrid(columns: grid, spacing: 8) {
                        ForEach(library.data.recentColors, id: \.self) { value in
                            Button {
                                color.color = value
                                hex = value.hexString
                            } label: { TitleSwatch(color: value.uiColor, size: 30) }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            Toggle("夜间单独设色", isOn: Binding(get: { color.nightColor != nil }, set: { on in
                color.nightColor = on ? (color.nightColor ?? RGBAColor(TitleColor.adaptForDark(color.color.uiColor, role: role,
                                                                                               background: UIColor(white: 0.1, alpha: 1)))) : nil
            }))
            if let night = color.nightColor {
                ColorPicker("夜间颜色", selection: Binding(get: { night.color }, set: {
                    color.nightColor = RGBAColor(UIColor($0))
                }), supportsOpacity: false)
            } else {
                Text("不单独设色时，深色主题下会按「卡片 / 版式」里的自动适配调整明暗").font(.caption).foregroundStyle(.secondary).cardFootnote()
            }
        }
    }
}

/// 填充：无 / 纯色 / 线性渐变 / 径向渐变
struct TitleFillEditor: View {
    let title: String
    @Binding var fill: TitleFill
    let theme: TitleThemeColors
    var allowNone = true
    var role: TitleColorRole = .ink

    var body: some View {
        TitleMenuPicker(title: title, selection: $fill.kind,
                        options: TitleFill.Kind.allCases.filter { allowNone || $0 != .none }.map { ($0, $0.name) })
        if fill.kind != .none {
            TitleColorRow(title: fill.kind == .solid ? "颜色" : "起始色", color: $fill.color, theme: theme, role: role)
        }
        if fill.kind == .linear || fill.kind == .radial {
            TitleColorRow(title: "结束色", color: $fill.color2, theme: theme, role: role)
        }
        if fill.kind == .linear {
            TitleSlider(title: "渐变角度", value: $fill.angle, range: 0...360, reset: TitleFill().angle, step: 15, unit: "°")
        }
    }
}

/// 字体行
struct TitleFontRow: View {
    let title: String
    @Binding var font: String
    var allowFollowName = false
    @ObservedObject private var downloader = TitleFontDownloader.shared

    var body: some View {
        NavigationLink {
            TitleFontPickerPage(selection: $font, allowFollowName: allowFollowName)
        } label: {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                Text(TitleFonts.displayName(font)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

// MARK: - 字体选择

struct TitleFontPickerPage: View {
    @Binding var selection: String
    var allowFollowName = false
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var downloader = TitleFontDownloader.shared
    @State private var imported: [ImportedFont] = []
    @State private var importing = false
    private let sample = "第十二章 灯塔来信"

    var body: some View {
        List {
            Section("基础") {
                if allowFollowName { row(TitleFonts.followName, "跟随章名") }
                ForEach(TitleFonts.basics) { entry in row(entry.id, entry.name) }
            }
            Section("系统内置") {
                ForEach(TitleFonts.builtIn) { entry in row(entry.id, entry.name) }
            }
            Section {
                ForEach(TitleFonts.downloadable) { entry in downloadRow(entry) }
            } header: { Text("苹果中文字体（首次使用需下载）") }
            Section {
                ForEach(imported) { font in row(font.postScriptName, font.displayName) }
                Button { importing = true } label: { Label("导入字体文件（ttf / otf / ttc）", systemImage: "plus") }
            } header: { Text("我导入的字体") }
        }
        .scrollContentBackground(.hidden)
        .themePage(.settings)
        .navigationTitle("标题字体")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { imported = FontStore.list() }
        .titleLivePreview()
        .fileImporter(isPresented: $importing, allowedContentTypes: FontStore.fontTypes) { result in
            guard case .success(let url) = result else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            if let font = try? FontStore.importFont(from: url) { selection = font.postScriptName }
            imported = FontStore.list()
        }
    }

    private func previewFont(_ key: String) -> Font {
        let ui = TitleFonts.font(key == TitleFonts.followName ? TitleFonts.reading : key, size: 17, weight: 400) { size, weight in
            UIFont.systemFont(ofSize: size, weight: weight)
        }
        return Font(ui as CTFont)
    }

    private func row(_ key: String, _ name: String) -> some View {
        Button {
            selection = key
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.footnote).foregroundStyle(.secondary)
                    Text(sample).font(previewFont(key)).foregroundStyle(.primary)
                }
                Spacer()
                if selection == key { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func downloadRow(_ entry: TitleFonts.Entry) -> some View {
        let _ = downloader.revision
        if TitleFonts.isAvailable(entry.id) {
            row(entry.id, entry.name)
        } else {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name)
                    if downloader.failed.contains(entry.id) {
                        Text("下载失败，请检查网络后重试").font(.caption).foregroundStyle(.red)
                    }
                }
                Spacer()
                if let progress = downloader.progress[entry.id] {
                    ProgressView(value: progress).frame(width: 80)
                } else {
                    Button("下载") { downloader.download(entry.id) }.buttonStyle(.bordered)
                }
            }
        }
    }
}

// MARK: - 图片选择与设置

struct TitleImageLibraryPage: View {
    @Binding var selection: [String]
    var note = "可多选：多张图按「轮换方式」每章换一张。"
    @State private var assets: [String] = []
    @State private var item: PhotosPickerItem?
    @State private var importing = false
    /// 长按图片点了删除（先确认，v0.61.1）
    @State private var pendingDelete: String?
    private let grid = [GridItem(.adaptive(minimum: 96), spacing: 10)]

    var body: some View {
        MinePage(title: "选择图片") {
            Text(note).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 6)
            SettingsCard(title: "内置插画") {
                LazyVGrid(columns: grid, spacing: 10) {
                    ForEach(0..<TitleAssets.builtIns.count, id: \.self) { index in tile(TitleAssets.builtIns[index].id) }
                }
            }
            SettingsCard(title: "我的图片") {
                PhotosPicker(selection: $item, matching: .images) {
                    Label(importing ? "正在导入…" : "从相册导入", systemImage: "photo.badge.plus")
                }
                if !assets.isEmpty {
                    LazyVGrid(columns: grid, spacing: 10) {
                        ForEach(assets, id: \.self) { name in
                            tile(name)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { pendingDelete = name }
                                    } label: { Label("删除图片", systemImage: "trash") }
                                }
                        }
                    }
                }
                Text("长按图片可删除。导入的图片会随分享码一起分享。").font(.caption).foregroundStyle(.secondary).cardFootnote()
            }
        }
        .onAppear { assets = TitleAssets.userAssets() }
        .confirmationDialog("删除这张图片？",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("删除图片", role: .destructive) {
                if let name = pendingDelete {
                    TitleAssets.delete(name)
                    selection.removeAll { $0 == name }
                    assets = TitleAssets.userAssets()
                }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("图片会从「我的图片」里删除，无法恢复。")
        }
        .titleLivePreview()
        .onChange(of: item) { _, newItem in
            guard let newItem else { return }
            importing = true
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self), let name = TitleAssets.save(data) {
                    assets = TitleAssets.userAssets()
                    if !selection.contains(name) { selection.append(name) }
                }
                importing = false
                item = nil
            }
        }
    }

    private func tile(_ source: String) -> some View {
        let index = selection.firstIndex(of: source)
        return Button {
            if let index { selection.remove(at: index) } else { selection.append(source) }
        } label: {
            ZStack(alignment: .topTrailing) {
                if let image = TitleAssets.image(source) {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(height: 80)
                        .frame(maxWidth: .infinity)
                        .clipped()
                } else {
                    Color.gray.opacity(0.2).frame(height: 80)
                }
                if let index {
                    Text("\(index + 1)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(Color.accentColor, in: Circle())
                        .padding(4)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(index != nil ? Color.accentColor : Color.clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
    }
}

/// 图片参数：选图、轮换、适配方式（含九宫格）、取景、透明度、模糊、亮度、着色、夜间压暗
struct TitleImageEditor: View {
    @Binding var image: TitleImage
    let theme: TitleThemeColors
    /// 图片要铺进的框的宽高比（头图知道实际大小；卡片纹理图不知道时为 nil，取景只设焦点）
    var frameAspect: CGFloat? = nil

    var body: some View {
        NavigationLink {
            TitleImageLibraryPage(selection: sourcesBinding)
        } label: {
            HStack {
                Text("图片").foregroundStyle(.primary)
                Spacer()
                if image.sources.isEmpty {
                    Text("未选择").foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 4) {
                        ForEach(image.sources.prefix(4), id: \.self) { source in
                            if let ui = TitleAssets.image(source) {
                                Image(uiImage: ui).resizable().scaledToFill().frame(width: 34, height: 24).clipShape(RoundedRectangle(cornerRadius: 4))
                            }
                        }
                        if image.sources.count > 4 { Text("+\(image.sources.count - 4)").font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
        }
        if image.sources.count > 1 {
            TitleMenuPicker(title: "多张图", selection: $image.rotation, options: TitleImage.Rotation.allCases.map { ($0, $0.name) })
        }
        TitleMenuPicker(title: "显示方式", selection: $image.fit, options: TitleImage.Fit.allCases.map { ($0, $0.name) })
        Text(Self.fitNote(image.fit)).font(.caption).foregroundStyle(.secondary).cardFootnote()
        if image.fit == .fill {
            TitleMenuPicker(title: "取景", selection: framingBinding, options: TitleImage.Framing.allCases.map { ($0, $0.name) })
            if image.framing == .anchor {
                TitleMenuPicker(title: "对齐", selection: $image.anchor, options: TitleImage.Anchor.allCases.map { ($0, $0.name) })
            }
            if !image.sources.isEmpty {
                TitleFramingEditor(image: $image, frameAspect: frameAspect)
            }
            TitleSlider(title: "放大", value: $image.zoom, range: 1...3, reset: TitleImage().zoom, step: 0.05, digits: 2, unit: "×",
                        callout: cropCallout)
        }
        if image.fit == .fit || image.fit == .original {
            TitleMenuPicker(title: "对齐", selection: $image.anchor, options: TitleImage.Anchor.allCases.map { ($0, $0.name) })
        }
        if image.fit == .nineSlice || image.fit == .nineSliceTile {
            NineSliceGuide(image: $image)
            TitleSlider(title: "上边", value: percent($image.sliceTop), range: 0...49, reset: TitleImage().sliceTop * 100, step: 1, unit: "%", callout: sliceCallout(.top))
            TitleSlider(title: "下边", value: percent($image.sliceBottom), range: 0...49, reset: TitleImage().sliceBottom * 100, step: 1, unit: "%", callout: sliceCallout(.bottom))
            TitleSlider(title: "左边", value: percent($image.sliceLeft), range: 0...49, reset: TitleImage().sliceLeft * 100, step: 1, unit: "%", callout: sliceCallout(.left))
            TitleSlider(title: "右边", value: percent($image.sliceRight), range: 0...49, reset: TitleImage().sliceRight * 100, step: 1, unit: "%", callout: sliceCallout(.right))
        }
        if image.fit == .nineSlice || image.fit == .nineSliceTile || image.fit == .tile || image.fit == .original {
            TitleSlider(title: "缩放", value: $image.scale, range: 0.1...4, reset: TitleImage().scale, step: 0.05, digits: 2, unit: "×",
                        callout: image.fit == .nineSlice || image.fit == .nineSliceTile ? sliceCallout(nil) : nil)
        }
        TitleSlider(title: "不透明度", value: percent($image.opacity), range: 0...100, reset: TitleImage().opacity * 100, step: 1, unit: "%")
        TitleSlider(title: "模糊", value: $image.blur, range: 0...30, reset: TitleImage().blur, step: 0.5, digits: 1, unit: "pt")
        TitleSlider(title: "亮度", value: percent($image.brightness), range: 30...150, reset: TitleImage().brightness * 100, step: 1, unit: "%")
        TitleColorRow(title: "着色", color: $image.tint, theme: theme, role: .fill)
        TitleSlider(title: "着色强度", value: percent($image.tintStrength), range: 0...100, reset: TitleImage().tintStrength * 100, step: 1, unit: "%")
        TitleSlider(title: "夜间压暗", value: percent($image.nightDim), range: 0...80, reset: TitleImage().nightDim * 100, step: 1, unit: "%")
    }

    static func fitNote(_ fit: TitleImage.Fit) -> String {
        switch fit {
        case .fill: return "铺满整个框，多出来的部分裁掉；用「取景」决定保留哪一块（可自动对准人脸）。"
        case .fit: return "整张图都显示，框里空出来的地方透出纸色。"
        case .stretch: return "把图拉伸到和框一样大，比例会变形。"
        case .tile: return "按原图大小（可缩放）从左上角起重复铺满。"
        case .nineSlice: return "四角保持原样，四边和中间拉伸，适合边框、卷轴、对话框类的图。"
        case .nineSliceTile: return "四角保持原样，四边和中间重复平铺（花边不会被拉长）。"
        case .original: return "按原图大小（可缩放）放在框里，不跟着框缩放，超出部分裁掉。"
        }
    }

    /// 换了图：新加了照片、还是默认的「居中」时，自动改成对准人脸（多数照片用户想看到的是脸）
    private var sourcesBinding: Binding<[String]> {
        Binding(get: { image.sources }, set: { picked in
            var copy = image
            let added = picked.filter { !image.sources.contains($0) && !$0.hasPrefix("builtin:") }
            copy.sources = picked
            if !added.isEmpty, copy.fit == .fill, copy.framing == .anchor, copy.anchor == .center, copy.zoom <= 1.001 {
                copy.framing = .auto
            }
            image = copy
        })
    }

    /// 切到「手动取景」时从当前看到的位置开始，画面不跳
    private var framingBinding: Binding<TitleImage.Framing> {
        Binding(get: { image.framing }, set: { framing in
            guard framing != image.framing else { return }
            var copy = image
            if framing == .manual, let source = image.sources.first, let ui = TitleAssets.image(source) {
                let subject = image.framing == .auto ? TitleSubjectFinder.cached(source) : nil
                let point: CGPoint
                if let frameAspect {
                    let window = TitleCropMath.window(natural: ui.size, frameAspect: frameAspect, spec: image, subject: subject)
                    point = CGPoint(x: window.midX, y: window.midY)
                } else if let subject {
                    point = subject.focus
                } else {
                    point = CGPoint(x: 0.5, y: image.anchor == .top ? 0 : (image.anchor == .bottom ? 1 : 0.5))
                }
                copy.focusX = Double(min(max(point.x, 0), 1))
                copy.focusY = Double(min(max(point.y, 0), 1))
            }
            copy.framing = framing
            image = copy
        })
    }

    private var cropCallout: (() -> AnyView)? {
        guard let source = image.sources.first, TitleAssets.image(source) != nil else { return nil }
        let spec = image
        let aspect = frameAspect
        return { AnyView(TitleCropPreview(image: spec, aspect: aspect ?? 2.4)) }
    }

    private func sliceCallout(_ edge: NineSliceGuide.Edge?) -> (() -> AnyView)? {
        guard let source = image.sources.first, let ui = TitleAssets.image(source) else { return nil }
        let spec = image
        return { AnyView(NineSliceGuideImage(ui: ui, image: spec, highlight: edge).frame(height: 120)) }
    }

    private func percent(_ binding: Binding<Double>) -> Binding<Double> {
        Binding(get: { (binding.wrappedValue * 100).rounded() }, set: { binding.wrappedValue = $0 / 100 })
    }
}

/// 拖滑块时浮出的取景小样：按和阅读页一样的取景算法画出头图会露出的那一块
struct TitleCropPreview: View {
    let image: TitleImage
    let aspect: CGFloat

    var body: some View {
        let width: CGFloat = 200
        let height = min(max(width / max(aspect, 0.2), 44), 160)
        if let source = image.sources.first, let ui = TitleAssets.image(source) {
            let rect = TitleCropMath.fillRect(natural: ui.size, in: CGRect(x: 0, y: 0, width: width, height: height), spec: image,
                                              subject: image.framing == .auto ? TitleSubjectFinder.cached(source) : nil)
            Image(uiImage: ui)
                .resizable()
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
                .frame(width: width, height: height, alignment: .topLeading)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

/// 取景：在原图上画出头图会露出的那一块（取景框），拖动取景框就是手动取景。
/// 自动取景时标出找到的人脸 / 主体；纹理图不知道框的比例时画一个焦点十字
struct TitleFramingEditor: View {
    @Binding var image: TitleImage
    let frameAspect: CGFloat?
    @State private var subject: TitleSubject? = nil
    @State private var subjectKey = ""
    @State private var dragStart: CGPoint? = nil

    var body: some View {
        if let source = image.sources.first, let ui = TitleAssets.image(source) {
            VStack(alignment: .leading, spacing: 6) {
                GeometryReader { proxy in
                    canvas(ui: ui, size: proxy.size)
                }
                .aspectRatio(ui.size.width / max(ui.size.height, 1), contentMode: .fit)
                .frame(maxHeight: 200)
                .frame(maxWidth: .infinity)
                Text(status(source)).font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            .onAppear { load(ui, source) }
            .onChange(of: source) { _, newSource in
                if let newImage = TitleAssets.image(newSource) { load(newImage, newSource) }
            }
        }
    }

    private func load(_ ui: UIImage, _ source: String) {
        guard subjectKey != source else { return }
        subjectKey = source
        subject = TitleSubjectFinder.cached(source)
        if subject == nil {
            TitleSubjectFinder.load(ui, key: source) { found in
                if subjectKey == source { subject = found }
            }
        }
    }

    private func status(_ source: String) -> String {
        var text: String
        switch image.framing {
        case .anchor: text = "框里是头图会露出的部分。拖动取景框可以手动取景。"
        case .auto: text = (subject?.summary ?? "正在找人脸…") + "。拖动取景框可以改成手动。"
        case .manual: text = frameAspect == nil ? "拖动十字选要保留的地方。" : "拖动取景框选要露出的部分。"
        }
        if image.sources.count > 1 {
            text += image.framing == .manual ? "多张图共用这个位置。" : "这里显示第一张，其余每张各自取景。"
        }
        return text
    }

    @ViewBuilder
    private func canvas(ui: UIImage, size: CGSize) -> some View {
        let window = frameAspect.map {
            TitleCropMath.window(natural: ui.size, frameAspect: $0, spec: image, subject: image.framing == .auto ? subject : nil)
        }
        let focus = currentFocus(window)
        ZStack(alignment: .topLeading) {
            Image(uiImage: ui).resizable().frame(width: size.width, height: size.height)
            if let window {
                let rect = CGRect(x: window.minX * size.width, y: window.minY * size.height,
                                  width: window.width * size.width, height: window.height * size.height)
                // 框外压暗
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: size))
                    path.addRect(rect)
                }
                .fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))
                RoundedRectangle(cornerRadius: 3)
                    .stroke(Color.white, lineWidth: 2)
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
                    .shadow(color: .black.opacity(0.4), radius: 2)
            } else {
                Image(systemName: "plus.viewfinder")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 2)
                    .position(x: focus.x * size.width, y: focus.y * size.height)
            }
            if image.framing == .auto, let subject, subject.kind != .none {
                let box = subject.bounds
                RoundedRectangle(cornerRadius: 4)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    .frame(width: box.width * size.width, height: box.height * size.height)
                    .offset(x: box.minX * size.width, y: box.minY * size.height)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .highPriorityGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard size.width > 1, size.height > 1 else { return }
                    if dragStart == nil {
                        dragStart = window.map { CGPoint(x: $0.midX, y: $0.midY) }
                            ?? CGPoint(x: value.startLocation.x / size.width, y: value.startLocation.y / size.height)
                        UISelectionFeedbackGenerator().selectionChanged()
                    }
                    guard let start = dragStart else { return }
                    var center: CGPoint
                    if let window {
                        center = CGPoint(x: start.x + value.translation.width / size.width,
                                         y: start.y + value.translation.height / size.height)
                        // 取景框不能出图：中心限制在半个框以内
                        center.x = min(max(center.x, window.width / 2), 1 - window.width / 2)
                        center.y = min(max(center.y, window.height / 2), 1 - window.height / 2)
                    } else {
                        center = CGPoint(x: value.location.x / size.width, y: value.location.y / size.height)
                    }
                    var copy = image
                    copy.framing = .manual
                    copy.focusX = (Double(min(max(center.x, 0), 1)) * 1000).rounded() / 1000
                    copy.focusY = (Double(min(max(center.y, 0), 1)) * 1000).rounded() / 1000
                    if copy != image { image = copy }
                }
                .onEnded { _ in dragStart = nil }
        )
        .accessibilityLabel("取景框")
        .accessibilityHint("拖动选择头图露出的部分")
    }

    private func currentFocus(_ window: CGRect?) -> CGPoint {
        if let window { return CGPoint(x: window.midX, y: window.midY) }
        switch image.framing {
        case .manual: return CGPoint(x: image.focusX, y: image.focusY)
        case .auto: return subject?.focus ?? CGPoint(x: 0.5, y: 0.5)
        case .anchor:
            switch image.anchor {
            case .top: return CGPoint(x: 0.5, y: 0)
            case .center: return CGPoint(x: 0.5, y: 0.5)
            case .bottom: return CGPoint(x: 0.5, y: 1)
            }
        }
    }
}

/// 九宫格示意：原图上画出四条分割线（可直接拖动），边角不拉伸、中间拉伸
struct NineSliceGuide: View {
    enum Edge { case top, bottom, left, right }

    @Binding var image: TitleImage
    @State private var grabbed: Edge? = nil

    var body: some View {
        if let source = image.sources.first, let ui = TitleAssets.image(source) {
            VStack(alignment: .leading, spacing: 6) {
                GeometryReader { proxy in
                    NineSliceGuideImage(ui: ui, image: image, highlight: grabbed, handles: true)
                        .contentShape(Rectangle())
                        .highPriorityGesture(drag(size: proxy.size))
                }
                .aspectRatio(ui.size.width / max(ui.size.height, 1), contentMode: .fit)
                .frame(maxHeight: 160)
                .frame(maxWidth: .infinity)
                Text("直接拖动虚线，或用下面的滑块。虚线外的四角保持原样，四边单向拉伸（或平铺），中间区域铺满。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }

    private func drag(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard size.width > 1, size.height > 1 else { return }
                if grabbed == nil {
                    // 按下的地方离哪条线最近就拖哪条（28pt 以内）
                    let p = value.startLocation
                    let candidates: [(Edge, CGFloat)] = [
                        (.left, abs(p.x - size.width * image.sliceLeft)),
                        (.right, abs(p.x - size.width * (1 - image.sliceRight))),
                        (.top, abs(p.y - size.height * image.sliceTop)),
                        (.bottom, abs(p.y - size.height * (1 - image.sliceBottom))),
                    ]
                    guard let nearest = candidates.min(by: { $0.1 < $1.1 }), nearest.1 < 28 else { return }
                    grabbed = nearest.0
                    UISelectionFeedbackGenerator().selectionChanged()
                }
                guard let grabbed else { return }
                let x = min(max(value.location.x / size.width, 0), 1)
                let y = min(max(value.location.y / size.height, 0), 1)
                func clamp(_ v: Double) -> Double { (min(max(v, 0), 0.49) * 100).rounded() / 100 }
                var copy = image
                switch grabbed {
                case .left: copy.sliceLeft = clamp(Double(x))
                case .right: copy.sliceRight = clamp(Double(1 - x))
                case .top: copy.sliceTop = clamp(Double(y))
                case .bottom: copy.sliceBottom = clamp(Double(1 - y))
                }
                if copy != image { image = copy }
            }
            .onEnded { _ in grabbed = nil }
    }
}

/// 九宫格分割线画在原图上（编辑区和拖滑块时浮出的小样共用）
struct NineSliceGuideImage: View {
    let ui: UIImage
    let image: TitleImage
    var highlight: NineSliceGuide.Edge? = nil
    var handles = false

    var body: some View {
        Image(uiImage: ui)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .overlay {
                GeometryReader { proxy in
                    let w = proxy.size.width, h = proxy.size.height
                    let lines: [(NineSliceGuide.Edge, CGPoint, CGPoint)] = [
                        (.left, CGPoint(x: w * image.sliceLeft, y: 0), CGPoint(x: w * image.sliceLeft, y: h)),
                        (.right, CGPoint(x: w * (1 - image.sliceRight), y: 0), CGPoint(x: w * (1 - image.sliceRight), y: h)),
                        (.top, CGPoint(x: 0, y: h * image.sliceTop), CGPoint(x: w, y: h * image.sliceTop)),
                        (.bottom, CGPoint(x: 0, y: h * (1 - image.sliceBottom)), CGPoint(x: w, y: h * (1 - image.sliceBottom))),
                    ]
                    ForEach(lines.indices, id: \.self) { index in
                        let line = lines[index]
                        let active = highlight == line.0
                        Path { path in
                            path.move(to: line.1)
                            path.addLine(to: line.2)
                        }
                        .stroke(active ? Color.orange : Color.accentColor,
                                style: StrokeStyle(lineWidth: active ? 2.5 : 1.5, dash: active ? [] : [5, 3]))
                        if handles {
                            Circle()
                                .fill(active ? Color.orange : Color.accentColor)
                                .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                                .frame(width: 12, height: 12)
                                .position(x: (line.1.x + line.2.x) / 2, y: (line.1.y + line.2.y) / 2)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// 一段文字的样式
struct TitleTextStyleEditor: View {
    let title: String
    @Binding var style: TitleTextStyle
    let theme: TitleThemeColors
    /// 这一段文字的默认样式（双击滑块名称恢复用）：章名、序号、卷名、副标题各不相同
    var defaults = TitleTextStyle()

    var body: some View {
        SettingsCard(title: "\(title) · 字体") {
            TitleFontRow(title: "字体", font: $style.font)
            Toggle("跟随正文字号（按倍数）", isOn: Binding(get: { style.relativeSize }, set: { relative in
                guard relative != style.relativeSize else { return }
                // 换算：按 19pt 正文估算，切换时大小基本不变
                style.size = relative ? max(style.size / 19, 0.3) : (style.size * 19).rounded()
                style.relativeSize = relative
            }))
            if style.relativeSize {
                TitleSlider(title: "字号", value: $style.size, range: 0.4...4, reset: defaults.relativeSize ? defaults.size : max(defaults.size / 19, 0.4), step: 0.05, digits: 2, unit: "×")
            } else {
                TitleSlider(title: "字号", value: $style.size, range: 8...80, reset: defaults.relativeSize ? (defaults.size * 19).rounded() : defaults.size, step: 1, unit: "pt")
            }
            TitleSlider(title: "字重", value: Binding(get: { Double(style.weight) }, set: { style.weight = Int($0) }),
                        range: 100...900, reset: Double(defaults.weight), step: 100)
            Toggle("斜体", isOn: $style.italic)
            Toggle("英文大写", isOn: $style.uppercase)
            TitleSlider(title: "字距", value: $style.letterSpacing, range: -0.1...1, reset: defaults.letterSpacing, step: 0.01, digits: 2, unit: "em")
            TitleSlider(title: "行高", value: $style.lineHeight, range: 0.7...2.5, reset: defaults.lineHeight, step: 0.05, digits: 2, unit: "×")
            TitleMenuPicker(title: "段落缩进", selection: Binding(get: { Int(style.indent.rounded()) }, set: { style.indent = Double($0) }),
                            options: [(0, "无"), (1, "一字"), (2, "两字"), (3, "三字"), (4, "四字")])
            if style.indent > 0.01 {
                Text("缩进只在左对齐时生效").font(.caption).foregroundStyle(.secondary).cardFootnote()
            }
        }
        SettingsCard(title: "\(title) · 颜色") {
            TitleFillEditor(title: "填充", fill: $style.fill, theme: theme)
            TitleSlider(title: "描边", value: $style.stroke.width, range: 0...4, reset: defaults.stroke.width, step: 0.1, digits: 1, unit: "pt")
            if style.stroke.width > 0.01 {
                TitleColorRow(title: "描边颜色", color: $style.stroke.color, theme: theme)
            }
        }
        SettingsCard(title: "\(title) · 阴影与发光") {
            Toggle("文字阴影", isOn: $style.shadow.enabled)
            if style.shadow.enabled {
                TitleColorRow(title: "阴影颜色", color: $style.shadow.color, theme: theme)
                TitleSlider(title: "横向", value: $style.shadow.x, range: -10...10, reset: defaults.shadow.x, step: 0.5, digits: 1, unit: "pt")
                TitleSlider(title: "纵向", value: $style.shadow.y, range: -10...10, reset: defaults.shadow.y, step: 0.5, digits: 1, unit: "pt")
                TitleSlider(title: "模糊", value: $style.shadow.blur, range: 0...20, reset: defaults.shadow.blur, step: 0.5, digits: 1, unit: "pt")
                Text("横纵都为 0、模糊调大就是发光效果").font(.caption).foregroundStyle(.secondary).cardFootnote()
            }
        }
        SettingsCard(title: "\(title) · 底纹标记") {
            TitleMenuPicker(title: "标记", selection: $style.marker.kind, options: TitleMarker.Kind.allCases.map { ($0, $0.name) })
            if style.marker.kind != .none {
                TitleColorRow(title: "标记颜色", color: $style.marker.color, theme: theme, role: .fill)
                TitleSlider(title: "左右留白", value: $style.marker.paddingX, range: 0...30, reset: defaults.marker.paddingX, step: 1, unit: "pt")
                TitleSlider(title: "上下留白", value: $style.marker.paddingY, range: -4...20, reset: defaults.marker.paddingY, step: 1, unit: "pt")
                if style.marker.kind == .box || style.marker.kind == .highlight {
                    TitleSlider(title: "圆角", value: $style.marker.radius, range: 0...20, reset: defaults.marker.radius, step: 1, unit: "pt")
                }
                if [.underline, .doubleUnderline, .wavy].contains(style.marker.kind) {
                    TitleSlider(title: "线粗", value: $style.marker.thickness, range: 0.5...6, reset: defaults.marker.thickness, step: 0.5, digits: 1, unit: "pt")
                }
            }
        }
    }
}

// MARK: - 页签：结构

struct TitleStructureTab: View {
    @Binding var style: ChapterTitleStyle
    @ObservedObject var library: ChapterTitleLibrary

    private let templates = ["第{n}{u}", "{n}", "第{n}章", "Chapter {n}", "CHAPTER {n}", "No.{n}", "— {n} —", "{n}.", "卷{n}", "第{n}回"]

    /// 分组选项：导入的样式带着库里还没有的分组时也列出来（以前显示成空白）
    private var groupOptions: [(String, String)] {
        var names = library.groups
        if !style.group.isEmpty, !names.contains(style.group) { names.append(style.group) }
        return [("", "不分组")] + names.map { ($0, $0) }
    }

    var body: some View {
        SettingsCard(title: "名称") {
            HStack {
                Text("样式名")
                TextField("样式名", text: $style.name).multilineTextAlignment(.trailing)
            }
            TitleMenuPicker(title: "分组", selection: $style.group, options: groupOptions)
            HStack {
                Text("说明")
                TextField("一句话介绍（可选）", text: $style.summary).multilineTextAlignment(.trailing)
            }
        }
        SettingsCard(title: "排列") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(TitleArrangement.allCases) { item in
                    Button { style.layout.arrangement = item } label: {
                        Text(item.name)
                            .font(.subheadline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .foregroundStyle(style.layout.arrangement == item ? Color.white : Color.primary)
                            .background(style.layout.arrangement == item ? Color.accentColor : Color.primary.opacity(0.07),
                                        in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }
            GlassSegmented(options: TitleAlign.allCases.map { (value: $0, title: $0.name + "对齐") }, selection: $style.layout.align)
            if style.layout.arrangement == .inline {
                HStack {
                    Text("序号与章名之间")
                    TextField("分隔", text: $style.layout.separator).multilineTextAlignment(.trailing)
                }
            }
            TitleSlider(title: "行间距", value: $style.layout.gap, range: 0...40, reset: TitleLayout().gap, step: 1, unit: "pt")
        }
        SettingsCard(title: "章节序号") {
            TitleMenuPicker(title: "数字写法", selection: $style.numbering.numeral, options: TitleNumeral.allCases.map { ($0, $0.name) })
            if style.numbering.numeral != .original {
                HStack {
                    Text("格式")
                    TextField("第{n}{u}", text: $style.numbering.template)
                        .multilineTextAlignment(.trailing).autocorrectionDisabled().textInputAutocapitalization(.never)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(templates, id: \.self) { template in
                            Button(template) { style.numbering.template = template }
                                .font(.caption)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Color.primary.opacity(0.07), in: Capsule())
                                .buttonStyle(.plain)
                        }
                    }
                }
                Text("{n} 是数字，{u} 是原来的单位（章、回、节…）。例：第{n}{u} → 第十二章，Chapter {n} → Chapter 12")
                    .font(.caption).foregroundStyle(.secondary).cardFootnote()
                if style.numbering.numeral == .arabic {
                    TitleSlider(title: "补零到几位", value: Binding(get: { Double(style.numbering.padDigits) }, set: { style.numbering.padDigits = Int($0) }),
                                range: 0...4, reset: Double(TitleNumbering().padDigits), step: 1)
                }
            }
            Toggle("序章、楔子、番外当作序号显示", isOn: $style.numbering.specialAsNumber)
        }
        SettingsCard(title: "卷名（第一卷 风起 第三章 …）") {
            TitleMenuPicker(title: "卷名显示", selection: $style.volume.mode, options: TitleVolume.Mode.allCases.map { ($0, $0.name) })
            if style.volume.mode != .hide {
                TitleMenuPicker(title: "卷序号写法", selection: $style.volume.numeral, options: TitleNumeral.allCases.map { ($0, $0.name) })
                if style.volume.numeral != .original {
                    HStack {
                        Text("卷序号格式")
                        TextField("第{n}{u}", text: $style.volume.template)
                            .multilineTextAlignment(.trailing).autocorrectionDisabled().textInputAutocapitalization(.never)
                    }
                }
            }
            Toggle("只有卷名的标题独占一页（卷首页）", isOn: $style.volume.fullPage)
        }
        SettingsCard(title: "副标题") {
            TitleMenuPicker(title: "副标题来源", selection: $style.cleanup.subtitle, options: TitleSubtitleMode.allCases.map { ($0, $0.name) })
            Text("拆分章名：「章名——副题」「章名：副题」拆成两行；正文首行题记：TXT 正文第一行是以破折号或引号开头的短句时，移到标题里当副标题（EPUB 不拆正文）。")
                .font(.caption).foregroundStyle(.secondary).cardFootnote()
        }
        SettingsCard(title: "没有标题的章节") {
            Toggle("EPUB 正文里没有标题时按目录补上", isOn: $style.cleanup.insertMissing)
            Text("有的 EPUB 章节不用 h1–h3 写标题：开启后，正文第一段就是章名时把它换成标题样式，否则在章首按目录里的章名补一个标题。只有图片的章节（封面、插画页）不补。")
                .font(.caption).foregroundStyle(.secondary).cardFootnote()
        }
        TitleSectionResetButton {
            let fresh = ChapterTitleStyle()
            style.layout.arrangement = fresh.layout.arrangement
            style.layout.align = fresh.layout.align
            style.layout.separator = fresh.layout.separator
            style.layout.gap = fresh.layout.gap
            style.numbering = fresh.numbering
            style.volume.mode = fresh.volume.mode
            style.volume.numeral = fresh.volume.numeral
            style.volume.template = fresh.volume.template
            style.volume.fullPage = fresh.volume.fullPage
            style.cleanup.subtitle = fresh.cleanup.subtitle
            style.cleanup.insertMissing = fresh.cleanup.insertMissing
        }
    }
}

// MARK: - 页签：文字

struct TitleTextTab: View {
    @Binding var style: ChapterTitleStyle
    let theme: TitleThemeColors
    @State private var target = 0

    var body: some View {
        GlassSegmented(options: [(value: 0, title: "章名"), (value: 1, title: "序号"), (value: 2, title: "卷名"), (value: 3, title: "副标题")],
                       selection: $target)
        if let note {
            Label(note, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 6)
        }
        switch target {
        case 1: TitleTextStyleEditor(title: "序号", style: $style.numberText, theme: theme, defaults: ChapterTitleStyle().numberText)
        case 2: TitleTextStyleEditor(title: "卷名", style: $style.volume.text, theme: theme, defaults: TitleVolume().text)
        case 3: TitleTextStyleEditor(title: "副标题", style: $style.subtitleText, theme: theme, defaults: ChapterTitleStyle().subtitleText)
        default: TitleTextStyleEditor(title: "章名", style: $style.nameText, theme: theme)
        }
        TitleSectionResetButton(title: "恢复这段文字的默认样式") {
            let fresh = ChapterTitleStyle()
            switch target {
            case 1: style.numberText = fresh.numberText
            case 2: style.volume.text = fresh.volume.text
            case 3: style.subtitleText = fresh.subtitleText
            default: style.nameText = fresh.nameText
            }
        }
    }

    /// 当前结构下这段文字不显示时说明原因（参数照样可以改，换结构后生效）
    private var note: String? {
        switch target {
        case 1 where style.layout.arrangement == .nameOnly:
            return "排列是「只显示章名」，序号不显示（章名为空时用章名的样式显示序号）。"
        case 1 where style.layout.arrangement == .inline:
            return "排列是「同一行」：序号用这里的字体、字号和颜色，行高跟随章名。"
        case 2 where style.volume.mode == .hide:
            return "「结构 › 卷名显示」是隐藏，卷名不显示。"
        case 2 where style.volume.mode == .inline:
            return "卷名「并入标题」时跟随序号（或章名）的样式；这里的样式只在「单独一行」或竖排时使用。"
        case 3 where style.cleanup.subtitle == .none:
            return "「结构 › 副标题来源」是不显示，副标题不显示。"
        case 3 where style.layout.arrangement == .vertical:
            return "竖排标题不显示副标题。"
        default:
            return nil
        }
    }
}

// MARK: - 页签：卡片

struct TitleBoxTab: View {
    @Binding var style: ChapterTitleStyle
    let theme: TitleThemeColors

    var body: some View {
        SettingsCard(title: "卡片") {
            Toggle("标题卡片（底色、边框、内边距）", isOn: $style.box.enabled)
            if style.box.enabled {
                TitleMenuPicker(title: "宽度", selection: $style.box.width, options: TitleBox.Width.allCases.map { ($0, $0.name) })
                if style.box.width == .percent {
                    TitleSlider(title: "宽度比例", value: Binding(get: { style.box.widthPercent * 100 }, set: { style.box.widthPercent = $0 / 100 }),
                                range: 20...100, reset: TitleBox().widthPercent * 100, step: 1, unit: "%")
                }
                TitleSlider(title: "圆角", value: $style.box.radius, range: 0...40, reset: TitleBox().radius, step: 1, unit: "pt")
                Toggle("左侧圆形头像（取头图主体）", isOn: $style.box.avatar)
                if style.box.avatar, !style.header.image.enabled || style.header.image.sources.isEmpty,
                   !style.box.texture.enabled || style.box.texture.sources.isEmpty {
                    Text("头像取自头图（没有头图时取纹理图）。现在两者都没有图，头像不会显示。")
                        .font(.caption).foregroundStyle(.secondary).cardFootnote()
                }
            }
        }
        if style.box.enabled {
            SettingsCard(title: "底色") {
                TitleFillEditor(title: "填充", fill: $style.box.fill, theme: theme, role: .fill)
            }
            SettingsCard(title: "内边距") {
                TitleSlider(title: "上", value: $style.box.paddingTop, range: 0...80, reset: TitleBox().paddingTop, step: 1, unit: "pt")
                TitleSlider(title: "下", value: $style.box.paddingBottom, range: 0...80, reset: TitleBox().paddingBottom, step: 1, unit: "pt")
                TitleSlider(title: "左", value: $style.box.paddingLeft, range: 0...80, reset: TitleBox().paddingLeft, step: 1, unit: "pt")
                TitleSlider(title: "右", value: $style.box.paddingRight, range: 0...80, reset: TitleBox().paddingRight, step: 1, unit: "pt")
            }
            SettingsCard(title: "外边距") {
                TitleSlider(title: "上", value: $style.box.marginTop, range: 0...120, reset: TitleBox().marginTop, step: 1, unit: "pt")
                TitleSlider(title: "下", value: $style.box.marginBottom, range: 0...120, reset: TitleBox().marginBottom, step: 1, unit: "pt")
                TitleSlider(title: "左", value: $style.box.marginLeft, range: 0...80, reset: TitleBox().marginLeft, step: 1, unit: "pt")
                TitleSlider(title: "右", value: $style.box.marginRight, range: 0...80, reset: TitleBox().marginRight, step: 1, unit: "pt")
                Text("卡片和标题区四周的距离；内边距是卡片边框到文字的距离").font(.caption).foregroundStyle(.secondary).cardFootnote()
            }
            SettingsCard(title: "边框") {
                TitleSlider(title: "四边", value: Binding(get: { max(style.box.borderTop, style.box.borderRight, style.box.borderBottom, style.box.borderLeft) },
                                                       set: { value in
                                                           style.box.borderTop = value; style.box.borderRight = value
                                                           style.box.borderBottom = value; style.box.borderLeft = value
                                                       }), range: 0...8, reset: 0, step: 0.5, digits: 1, unit: "pt")
                TitleSlider(title: "上边", value: $style.box.borderTop, range: 0...12, reset: TitleBox().borderTop, step: 0.5, digits: 1, unit: "pt")
                TitleSlider(title: "右边", value: $style.box.borderRight, range: 0...12, reset: TitleBox().borderRight, step: 0.5, digits: 1, unit: "pt")
                TitleSlider(title: "下边", value: $style.box.borderBottom, range: 0...12, reset: TitleBox().borderBottom, step: 0.5, digits: 1, unit: "pt")
                TitleSlider(title: "左边", value: $style.box.borderLeft, range: 0...12, reset: TitleBox().borderLeft, step: 0.5, digits: 1, unit: "pt")
                TitleMenuPicker(title: "线型", selection: $style.box.borderStyle, options: TitleBox.BorderStyle.allCases.map { ($0, $0.name) })
                TitleColorRow(title: "边框颜色", color: $style.box.borderColor, theme: theme)
            }
            SettingsCard(title: "卡片阴影") {
                Toggle("阴影", isOn: $style.box.shadow.enabled)
                if style.box.shadow.enabled {
                    TitleColorRow(title: "阴影颜色", color: $style.box.shadow.color, theme: theme)
                    TitleSlider(title: "横向", value: $style.box.shadow.x, range: -12...12, reset: TitleShadow().x, step: 0.5, digits: 1, unit: "pt")
                    TitleSlider(title: "纵向", value: $style.box.shadow.y, range: -12...12, reset: TitleShadow().y, step: 0.5, digits: 1, unit: "pt")
                    TitleSlider(title: "模糊", value: $style.box.shadow.blur, range: 0...30, reset: TitleShadow().blur, step: 0.5, digits: 1, unit: "pt")
                    Text("模糊为 0 就是硬朗的错位投影").font(.caption).foregroundStyle(.secondary).cardFootnote()
                }
            }
            SettingsCard(title: "纹理图（支持九宫格）") {
                Toggle("卡片纹理图", isOn: $style.box.texture.enabled)
                if style.box.texture.enabled {
                    TitleImageEditor(image: $style.box.texture, theme: theme)
                }
            }
            TitleSectionResetButton {
                var fresh = TitleBox()
                fresh.enabled = style.box.enabled
                fresh.texture.sources = style.box.texture.sources
                style.box = fresh
            }
        }
    }
}

// MARK: - 页签：装饰

struct TitleDecorTab: View {
    @Binding var style: ChapterTitleStyle
    let theme: TitleThemeColors

    var body: some View {
        SettingsCard(title: "分隔花饰") {
            TitleMenuPicker(title: "样式", selection: $style.ornament.kind, options: TitleOrnament.Kind.allCases.map { ($0, $0.name) })
            if style.ornament.kind != .none {
                TitleMenuPicker(title: "位置", selection: $style.ornament.position, options: TitleOrnament.Position.allCases.map { ($0, $0.name) })
                if style.ornament.kind == .custom {
                    HStack {
                        Text("符号")
                        TextField("❖", text: $style.ornament.customText).multilineTextAlignment(.trailing)
                    }
                }
                TitleSlider(title: "长度", value: Binding(get: { style.ornament.width * 100 }, set: { style.ornament.width = $0 / 100 }),
                            range: 5...100, reset: TitleOrnament().width * 100, step: 1, unit: "%")
                // 只显示当前花饰真正用到的参数：线条类不用「符号大小」，纯符号类不用「线粗」
                if ![.stars, .custom].contains(style.ornament.kind) {
                    TitleSlider(title: "线粗", value: $style.ornament.thickness, range: 0.3...6, reset: TitleOrnament().thickness, step: 0.1, digits: 1, unit: "pt")
                }
                if ![.line, .doubleLine, .dashed, .dotted].contains(style.ornament.kind) {
                    TitleSlider(title: style.ornament.kind == .dots ? "点间距" : "符号大小", value: $style.ornament.size,
                                range: 6...40, reset: TitleOrnament().size, step: 1, unit: "pt")
                }
                TitleSlider(title: "与文字距离", value: $style.ornament.spacing, range: 0...40, reset: TitleOrnament().spacing, step: 1, unit: "pt")
                TitleColorRow(title: "颜色", color: $style.ornament.color, theme: theme)
            }
        }
        SettingsCard(title: "角花") {
            TitleMenuPicker(title: "样式", selection: $style.corners.kind, options: TitleCorners.Kind.allCases.map { ($0, $0.name) })
            if style.corners.kind != .none {
                if style.corners.kind != .dots {
                    TitleSlider(title: "大小", value: $style.corners.size, range: 4...40, reset: TitleCorners().size, step: 1, unit: "pt")
                }
                if style.corners.kind != .floral {
                    TitleSlider(title: style.corners.kind == .dots ? "圆点大小" : "线粗", value: $style.corners.thickness,
                                range: 0.3...5, reset: TitleCorners().thickness, step: 0.1, digits: 1, unit: "pt")
                }
                TitleSlider(title: "内缩", value: $style.corners.inset, range: -6...30, reset: TitleCorners().inset, step: 1, unit: "pt")
                TitleColorRow(title: "颜色", color: $style.corners.color, theme: theme)
                Text("有卡片时画在卡片四角，没有卡片时画在文字四周").font(.caption).foregroundStyle(.secondary).cardFootnote()
            }
        }
        SettingsCard(title: "水印大字") {
            Toggle("在标题后面衬一个淡色大字", isOn: $style.watermark.enabled)
            if style.watermark.enabled {
                TitleMenuPicker(title: "内容", selection: $style.watermark.source, options: TitleWatermark.Source.allCases.map { ($0, $0.name) })
                if style.watermark.source == .custom {
                    HStack {
                        Text("文字")
                        TextField("章", text: $style.watermark.customText).multilineTextAlignment(.trailing)
                    }
                }
                TitleFontRow(title: "字体", font: $style.watermark.font)
                TitleSlider(title: "大小", value: $style.watermark.size, range: 1...12, reset: TitleWatermark().size, step: 0.1, digits: 1, unit: "×")
                TitleColorRow(title: "颜色", color: $style.watermark.color, theme: theme)
                GlassSegmented(options: TitleAlign.allCases.map { (value: $0, title: $0.name) }, selection: $style.watermark.align)
                TitleSlider(title: "横向偏移", value: $style.watermark.offsetX, range: -120...120, reset: TitleWatermark().offsetX, step: 1, unit: "pt")
                TitleSlider(title: "纵向偏移", value: $style.watermark.offsetY, range: -80...80, reset: TitleWatermark().offsetY, step: 1, unit: "pt")
                Toggle("斜体", isOn: $style.watermark.italic)
            }
        }
        TitleSectionResetButton {
            style.ornament = TitleOrnament()
            style.corners = TitleCorners()
            style.watermark = TitleWatermark()
        }
    }
}

// MARK: - 页签：头图（图片 / 蒙版 / 调整）

struct TitleHeaderTab: View {
    @Binding var style: ChapterTitleStyle
    let theme: TitleThemeColors
    /// 头图在阅读页上实际排出来的大小（按当前屏幕和阅读设置）
    var metricsFor: @MainActor (TitleHeader) -> TitleHeaderMetrics
    @State private var section = 0
    /// 点比例时顺手放宽了「最高占页面」：提示一下
    @State private var raisedNote: String? = nil
    /// 「比例与大小」的 (i) 说明
    @State private var showsSizeHelp = false

    private var metrics: TitleHeaderMetrics { metricsFor(style.header) }

    private let aspects: [(String, Double)] = [("1:1", 1), ("4:3", 4.0 / 3), ("3:2", 1.5), ("16:9", 16.0 / 9), ("2:1", 2), ("2.4:1", 2.4), ("3:1", 3)]

    var body: some View {
        SettingsCard(title: "头图") {
            Toggle("章首头图", isOn: $style.header.image.enabled)
            Text("在每章标题上方（或标题下面）放一张图，不改动书籍内容。").font(.caption).foregroundStyle(.secondary).cardFootnote()
        }
        if style.header.image.enabled {
            GlassSegmented(options: [(value: 0, title: "图片"), (value: 1, title: "蒙版"), (value: 2, title: "调整")], selection: $section)
            switch section {
            case 1: maskSection
            case 2: adjustSection
            default: imageSection
            }
        }
    }

    // MARK: 图片

    @ViewBuilder
    private var imageSection: some View {
        SettingsCard(title: "图片") {
            TitleImageEditor(image: $style.header.image, theme: theme, frameAspect: CGFloat(metrics.visibleAspect))
        }
        TitleSectionResetButton(title: "恢复图片参数默认（保留选的图）") {
            var fresh = TitleImage()
            fresh.enabled = style.header.image.enabled
            fresh.sources = style.header.image.sources
            fresh.rotation = style.header.image.rotation
            style.header.image = fresh
        }
    }

    // MARK: 蒙版

    @ViewBuilder
    private var maskSection: some View {
        SettingsCard(title: "边缘形状") {
            TitleMaskPicker(mask: $style.header.mask, theme: theme)
            if style.header.mask.shape != .none {
                GlassSegmented(options: TitleHeaderMask.Edge.allCases.map { (value: $0, title: $0.name) }, selection: $style.header.mask.edge)
                if style.header.mask.shape != .custom {
                    TitleSlider(title: "深度", value: Binding(get: { style.header.mask.depth * 100 }, set: { style.header.mask.depth = $0 / 100 }),
                                range: 3...70, reset: TitleHeaderMask().depth * 100, step: 1, unit: "%")
                    if ![.soft].contains(style.header.mask.shape) {
                        Button {
                            style.header.mask.seed = (style.header.mask.seed % 9973) + 1
                        } label: {
                            Label("换一个形状", systemImage: "shuffle")
                        }
                    }
                } else {
                    Toggle("反转明暗", isOn: $style.header.mask.invert)
                }
                Text("形状以外的部分透明，露出纸张底色，日夜间都能自然融进页面。").font(.caption).foregroundStyle(.secondary).cardFootnote()
            }
        }
        SettingsCard(title: "渐隐") {
            TitleMenuPicker(title: "边缘渐隐", selection: $style.header.fade, options: TitleHeader.Fade.allCases.map { ($0, $0.name) })
            if style.header.fade != .none {
                TitleSlider(title: "渐隐范围", value: Binding(get: { style.header.fadeSize * 100 }, set: { style.header.fadeSize = $0 / 100 }),
                            range: 5...90, reset: TitleHeader().fadeSize * 100, step: 1, unit: "%")
            }
        }
        SettingsCard(title: "叠色") {
            TitleFillEditor(title: "叠加", fill: $style.header.overlay, theme: theme, role: .fill)
            HStack(spacing: 8) {
                presetButton("压暗") {
                    style.header.overlay = TitleFill(kind: .solid, color: .hex("#000000", 0.3))
                }
                presetButton("融进纸色") {
                    style.header.overlay = .gradient(.theme(.background, 0), .theme(.background, 1), angle: 90)
                }
                presetButton("强调色") {
                    style.header.overlay = TitleFill(kind: .solid, color: .theme(.accent, 0.25))
                }
            }
            Text("颜色选「背景色」等跟随主题的颜色，切换日夜间时自动跟着变。").font(.caption).foregroundStyle(.secondary).cardFootnote()
        }
        if style.header.bleedsToTop, style.header.mask.shape != .none || style.header.fade == .topBottom || style.header.fade == .edges {
            Text("头图顶到屏幕顶边时，顶边的形状和渐隐不画（屏幕顶边不需要融进纸色），只保留底边和左右。")
                .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 6)
        }
        TitleSectionResetButton(title: "恢复蒙版默认") {
            let fresh = TitleHeader()
            style.header.mask = fresh.mask
            style.header.fade = fresh.fade
            style.header.fadeSize = fresh.fadeSize
            style.header.overlay = fresh.overlay
        }
    }

    private func presetButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.07), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: 比例与实际大小

    private func ratio(_ value: Double) -> String {
        String(format: value >= 10 ? "%.0f" : "%.2f", value).replacingOccurrences(of: ".00", with: "") + ":1"
    }

    /// 点常用比例：用户明确要这个比例，「最高占页面」不够时顺手放宽（最多 80%），一次修改、可撤销
    private func choose(aspect: Double, name: String) {
        var header = style.header
        header.aspect = aspect
        let result = metricsFor(header)
        raisedNote = nil
        if result.capped {
            let needed = (result.neededMaxHeight * 100).rounded(.up) / 100
            if needed <= 0.8 {
                header.maxHeight = max(header.maxHeight, needed)
                raisedNote = "为了保持 \(name)，「最高占页面」放宽到了 \(Int((header.maxHeight * 100).rounded()))%。"
            } else {
                header.maxHeight = 0.8
                raisedNote = "\(name) 在这个屏幕上需要占页面 \(Int((result.neededMaxHeight * 100).rounded()))%，超过上限 80%，已放到最大。"
            }
        }
        style.header = header
    }

    /// 实际大小：一行读数「实际 宽 × 高（比例）」+ 一行说明上限有没有起作用；被上限截矮时才变橙色并给一键放宽。
    /// 原理放在 (i) 里，不常驻占地方
    @ViewBuilder
    private var sizeStatus: some View {
        let m = metrics
        let w = Int(m.size.width.rounded()), h = Int(m.size.height.rounded())
        let cap = Int(m.capHeight.rounded())
        let percent = Int((style.header.maxHeight * 100).rounded())
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("实际").foregroundStyle(.secondary)
                Text("宽 \(w) × 高 \(h) pt（\(ratio(m.effectiveAspect))）")
                    .monospacedDigit()
                    .fontWeight(.medium)
                    .foregroundStyle(m.capped ? Color.orange : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                Button { showsSizeHelp = true } label: {
                    Image(systemName: "info.circle").font(.subheadline)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("比例与大小怎么算")
                // v0.64.2：说明气泡也换成无箭头的弹出卡片（和其他卡片一致），优先放在按钮上方
                .anchoredCard(isPresented: $showsSizeHelp, prefersAbove: true) {
                    sizeHelp
                }
            }
            .font(.caption)
            if m.capped {
                Text("按 \(ratio(style.header.aspect)) 应高 \(Int(m.wantedHeight.rounded())) pt，超过上限 \(cap) pt（页面高的 \(percent)%），被截矮了，图上下会多裁掉一些。")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                let needed = (m.neededMaxHeight * 100).rounded(.up)
                if needed <= 80 {
                    Button("放宽到 \(Int(needed))%，保持 \(ratio(style.header.aspect))") {
                        style.header.maxHeight = needed / 100
                        raisedNote = nil
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderless)
                } else {
                    Text("这个比例在本机要占页面 \(Int(needed))%，超过最大 80%；换个更宽的比例就不会被截。")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("上限 \(cap) pt（页面高的 \(percent)%）没碰到，比例保持不变。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if m.topExtra > 0.5 {
                Text("顶到屏幕顶边后，连同上方一共露出 宽 \(w) × 高 \(Int(m.visibleSize.height.rounded())) pt（\(ratio(m.visibleAspect))），取景按这个算。")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .cardFootnote()
        if let raisedNote {
            Text(raisedNote).font(.caption).foregroundStyle(.secondary).cardFootnote()
        }
    }

    /// (i) 里的说明
    private var sizeHelp: some View {
        let m = metrics
        return VStack(alignment: .leading, spacing: 8) {
            Text("头图大小怎么算").font(.subheadline.weight(.semibold))
            Text("宽：跟着屏幕（铺满）或「宽度」走，本机是 \(Int(m.size.width.rounded())) pt。")
            Text("高：宽 ÷ 宽高比，\(Int(m.size.width.rounded())) ÷ \(ratio(style.header.aspect)) ≈ \(Int(m.wantedHeight.rounded())) pt。")
            Text("「最高占页面」是高度的上限：头图最多占页面（正文区）高度的这个百分比，本机 \(Int(m.pageHeight.rounded())) pt × \(Int((style.header.maxHeight * 100).rounded()))% = \(Int(m.capHeight.rounded())) pt。")
            Text("算出来的高度没超过上限，上限就不起作用；超过了，高度按上限截，图比选的比例更扁（上下多裁掉一些）。想保持比例：调高上限，或选更宽的比例。")
        }
        .font(.footnote)
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(width: 300, alignment: .leading)
    }

    /// 拖比例 / 上限时浮出：实际大小 + 头图会露出的那一块
    private var sizeCallout: (() -> AnyView)? {
        let m = metrics
        let image = style.header.image
        // 取景小样只对「填充裁切」准确
        let hasImage = image.fit == .fill && image.sources.first.flatMap { TitleAssets.image($0) } != nil
        return {
            AnyView(VStack(spacing: 6) {
                if hasImage {
                    TitleCropPreview(image: image, aspect: CGFloat(m.visibleAspect))
                }
                Text("\(Int(m.size.width.rounded()))×\(Int(m.size.height.rounded())) pt · \(ratio(m.effectiveAspect))"
                     + (m.capped ? " · 受上限限制" : ""))
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(m.capped ? Color.orange : Color.primary)
            })
        }
    }

    // MARK: 调整

    @ViewBuilder
    private var adjustSection: some View {
        SettingsCard(title: "与标题的位置") {
            TitleMenuPicker(title: "与标题的关系", selection: $style.header.placement, options: TitleHeader.Placement.allCases.map { ($0, $0.name) })
            if style.header.placement == .overlap {
                TitleSlider(title: "压图深度", value: $style.header.overlap, range: 0...120, reset: TitleHeader().overlap, step: 1, unit: "pt")
            }
            if style.header.placement == .above {
                TitleSlider(title: "与标题间距", value: $style.header.gap, range: 0...60, reset: TitleHeader().gap, step: 1, unit: "pt")
            }
        }
        SettingsCard(title: "比例与大小") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(aspects.indices, id: \.self) { index in
                        let item = aspects[index]
                        let selected = abs(style.header.aspect - item.1) < 0.01
                        Button { choose(aspect: item.1, name: item.0) } label: {
                            Text(item.0)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .foregroundStyle(selected ? Color.white : Color.primary)
                                .background(selected ? Color.accentColor : Color.primary.opacity(0.07), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            TitleSlider(title: "宽高比", value: Binding(get: { style.header.aspect }, set: {
                style.header.aspect = $0
                raisedNote = nil
            }), range: 0.8...5, reset: TitleHeader().aspect, step: 0.05, digits: 2, unit: ": 1", callout: sizeCallout)
            TitleSlider(title: "最高占页面", value: Binding(get: { style.header.maxHeight * 100 }, set: {
                style.header.maxHeight = $0 / 100
                raisedNote = nil
            }), range: 10...80, reset: TitleHeader().maxHeight * 100, step: 1, unit: "%", callout: sizeCallout)
            sizeStatus
        }
        SettingsCard(title: "铺满与顶边") {
            Toggle("铺满屏幕宽（左右出血）", isOn: $style.header.bleed)
            if style.header.bleed {
                Toggle("顶到屏幕顶边", isOn: $style.header.bleedTop)
                if style.header.bleedTop {
                    TitleMenuPicker(title: "这一页的页眉", selection: $style.header.runningHeader,
                                    options: TitleRunningHeader.allCases.map { ($0, $0.name) })
                    Text("章首页的头图从屏幕最上边开始，铺到刘海 / 灵动岛、页眉和上边距下面；正文位置不变。「页眉压在图上」会在页眉后面垫一层纸色渐变，保证看得清。上下滚动模式里头图只铺到本章开头。")
                        .font(.caption).foregroundStyle(.secondary).cardFootnote()
                } else {
                    Text("只铺满左右，上方照常按「版式 › 上方留白」留白，页眉照常显示。").font(.caption).foregroundStyle(.secondary).cardFootnote()
                }
            } else {
                TitleSlider(title: "宽度", value: Binding(get: { style.header.widthPercent * 100 }, set: { style.header.widthPercent = $0 / 100 }),
                            range: 20...100, reset: TitleHeader().widthPercent * 100, step: 1, unit: "%")
                TitleSlider(title: "圆角", value: $style.header.radius, range: 0...40, reset: TitleHeader().radius, step: 1, unit: "pt")
            }
        }
        SettingsCard(title: "其他") {
            Toggle("EPUB 章首已有插图时不加头图", isOn: $style.header.skipWhenChapterHasImage)
            Text("「每章用哪张」「对齐」在「图片」里设置。").font(.caption).foregroundStyle(.secondary).cardFootnote()
        }
        TitleSectionResetButton(title: "恢复调整默认") {
            let fresh = TitleHeader()
            style.header.placement = fresh.placement
            style.header.overlap = fresh.overlap
            style.header.gap = fresh.gap
            style.header.aspect = fresh.aspect
            style.header.maxHeight = fresh.maxHeight
            style.header.bleed = fresh.bleed
            style.header.bleedTop = fresh.bleedTop
            style.header.runningHeader = fresh.runningHeader
            style.header.widthPercent = fresh.widthPercent
            style.header.radius = fresh.radius
            style.header.skipWhenChapterHasImage = fresh.skipWhenChapterHasImage
        }
    }
}

/// 每个页签 / 分区底部的「恢复默认」：只恢复这一部分（可以撤销）
struct TitleSectionResetButton: View {
    var title = "恢复本页默认"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "arrow.counterclockwise")
                .font(.footnote)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderless)
        .padding(.top, 2)
        .accessibilityHint("只恢复这一部分的参数，可以用左上角的撤销恢复")
    }
}

/// 蒙版形状：一排小样，点选；最后一格从图库选灰度图
struct TitleMaskPicker: View {
    @Binding var mask: TitleHeaderMask
    let theme: TitleThemeColors
    private let grid = [GridItem(.adaptive(minimum: 78), spacing: 8)]

    var body: some View {
        LazyVGrid(columns: grid, spacing: 8) {
            ForEach(TitleHeaderMask.Shape.allCases.filter { $0 != .custom }) { shape in
                tile(shape)
            }
            NavigationLink {
                TitleImageLibraryPage(selection: Binding(get: { mask.source.isEmpty ? [] : [mask.source] },
                                                         set: { picked in
                                                             mask.source = picked.last ?? ""
                                                             mask.shape = mask.source.isEmpty ? .none : .custom
                                                         }),
                                      note: "选一张灰度图当蒙版：白色的地方保留，黑色的地方透出纸色（透明的地方也透出纸色）。")
            } label: {
                VStack(spacing: 4) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06))
                        if mask.shape == .custom, !mask.source.isEmpty {
                            Image(uiImage: TitleMaskPainter.preview(mask, size: CGSize(width: 78, height: 48),
                                                                    ink: theme.text.withAlphaComponent(0.75), paper: theme.background))
                                .resizable()
                        } else {
                            Image(systemName: "photo.badge.plus").foregroundStyle(.secondary)
                        }
                    }
                    .frame(height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(mask.shape == .custom ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: mask.shape == .custom ? 2 : 1))
                    Text("从图库选").font(.caption2).foregroundStyle(.primary)
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func tile(_ shape: TitleHeaderMask.Shape) -> some View {
        var sample = mask
        sample.shape = shape
        let selected = mask.shape == shape
        return Button {
            mask.shape = shape
        } label: {
            VStack(spacing: 4) {
                Group {
                    if shape == .none {
                        ZStack {
                            Color(uiColor: theme.text.withAlphaComponent(0.6))
                            Image(systemName: "nosign").foregroundStyle(Color(uiColor: theme.background))
                        }
                    } else {
                        Image(uiImage: TitleMaskPainter.preview(sample, size: CGSize(width: 78, height: 48),
                                                                ink: theme.text.withAlphaComponent(0.75), paper: theme.background))
                            .resizable()
                    }
                }
                .frame(height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(selected ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: selected ? 2 : 1))
                Text(shape.name).font(.caption2).foregroundStyle(.primary)
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 页签：版式

struct TitleLayoutTab: View {
    @Binding var style: ChapterTitleStyle
    let theme: TitleThemeColors

    var body: some View {
        SettingsCard(title: "间距") {
            if style.header.image.enabled, style.header.bleedsToTop {
                Text("头图顶到屏幕顶边：标题从正文区顶边开始，「上方留白」不生效。").font(.caption).foregroundStyle(.secondary)
            } else {
                TitleSlider(title: "上方留白", value: $style.layout.topMargin, range: 0...200, reset: TitleLayout().topMargin, step: 2, unit: "pt")
            }
            TitleSlider(title: "标题下方间距", value: $style.layout.bottomSpacing, range: 0...120, reset: TitleLayout().bottomSpacing, step: 2, unit: "pt")
            TitleMenuPicker(title: "书中标题自带的留白", selection: $style.layout.bookSpacing,
                            options: TitleBookSpacing.allCases.map { ($0, $0.name) })
            Text(bookSpacingNote).font(.caption).foregroundStyle(.secondary).cardFootnote()
        }
        SettingsCard(title: "标题区") {
            TitleSlider(title: "标题区高度", value: $style.layout.minHeight, range: 0...500, reset: TitleLayout().minHeight, step: 5, unit: "pt")
            if style.layout.minHeight > 0 {
                GlassSegmented(options: TitleVAlign.allCases.map { (value: $0, title: $0.name) }, selection: $style.layout.verticalAlign)
            }
            TitleSlider(title: "左右缩进", value: $style.layout.sideInset, range: 0...80, reset: TitleLayout().sideInset, step: 1, unit: "pt")
            Toggle("每章标题独占一页（扉页）", isOn: $style.layout.fullPage)
            Text("标题区高度为 0 时按内容自动；独占一页时标题在整页上下居中，正文从下一页开始（头图不顶到屏幕顶边）。每章本来就从新的一页开始。")
                .font(.caption).foregroundStyle(.secondary).cardFootnote()
        }
        SettingsCard(title: "长章名") {
            TitleMenuPicker(title: "自动缩小", selection: $style.layout.fitLines,
                            options: [(0, "不缩小"), (1, "排进一行"), (2, "排进两行"), (3, "排进三行")])
            Text("章名超过设定的行数时自动缩小字号（最小到 70%），放不下时照常换行。").font(.caption).foregroundStyle(.secondary).cardFootnote()
        }
        SettingsCard(title: "首字下沉") {
            Toggle("正文第一段首字下沉", isOn: $style.dropCap.enabled)
            if style.dropCap.enabled {
                TitleSlider(title: "下沉行数", value: Binding(get: { Double(style.dropCap.lines) }, set: { style.dropCap.lines = Int($0) }),
                            range: 2...4, reset: Double(TitleDropCap().lines), step: 1)
                TitleFontRow(title: "字体", font: $style.dropCap.font, allowFollowName: true)
                TitleSlider(title: "字重", value: Binding(get: { Double(style.dropCap.weight) }, set: { style.dropCap.weight = Int($0) }),
                            range: 100...900, reset: Double(TitleDropCap().weight), step: 100)
                TitleMenuPicker(title: "样式", selection: $style.dropCap.style, options: TitleDropCap.Style.allCases.map { ($0, $0.name) })
                TitleColorRow(title: "颜色", color: $style.dropCap.color, theme: theme)
                if style.dropCap.style == .filled {
                    TitleColorRow(title: "色块颜色", color: $style.dropCap.boxColor, theme: theme, role: .fill)
                }
                Text("横排时生效（TXT 和 EPUB 都支持）；段首是引号时连同后面一个字一起下沉。").font(.caption).foregroundStyle(.secondary).cardFootnote()
            }
        }
        SettingsCard(title: "深色适配") {
            Toggle("深色主题下自动调整自定义颜色", isOn: $style.autoDark)
            Text("开启后：没有单独设夜间色的自定义颜色，在深色主题里文字和背景太接近时自动翻转明暗，浅色卡片自动压暗；头图按「夜间压暗」变暗。跟随主题的颜色总是自动适配。")
                .font(.caption).foregroundStyle(.secondary).cardFootnote()
        }
        TitleSectionResetButton {
            let fresh = ChapterTitleStyle()
            style.layout.topMargin = fresh.layout.topMargin
            style.layout.bottomSpacing = fresh.layout.bottomSpacing
            style.layout.bookSpacing = fresh.layout.bookSpacing
            style.layout.minHeight = fresh.layout.minHeight
            style.layout.verticalAlign = fresh.layout.verticalAlign
            style.layout.sideInset = fresh.layout.sideInset
            style.layout.fullPage = fresh.layout.fullPage
            style.layout.fitLines = fresh.layout.fitLines
            style.dropCap = fresh.dropCap
            style.autoDark = fresh.autoDark
        }
    }

    private var bookSpacingNote: String {
        switch style.layout.bookSpacing {
        case .keep:
            return "EPUB：书里标题原来的上下边距、内边距照原样保留（和标题样式的留白叠加，可能空得较多）。"
        case .collapse:
            return "EPUB：书里标题前的空白去掉；标题后面（书里的分隔线等）的上下边距和「标题下方间距」按网页规则合并，不再层层叠加。书里的分隔线、边框照常显示。"
        case .remove:
            return "EPUB：书里标题前后的边距都去掉，标题和正文之间只留「标题下方间距」（书里有分隔线时线的上下各一份）。"
        }
    }
}

// MARK: - 页签：清洗

struct TitleCleanupTab: View {
    @Binding var style: ChapterTitleStyle
    let conversion: ChineseConversion
    @State private var test = "第一卷 风起 第105章 长风破浪——直挂云帆【求月票】"

    private var parsed: TitleDisplayParts {
        TitleDisplayParts.make(title: test, subtitle: nil, style: style, readerConversion: conversion)
    }

    private func regexValid(_ pattern: String) -> Bool {
        pattern.isEmpty || (try? NSRegularExpression(pattern: pattern)) != nil
    }

    var body: some View {
        SettingsCard(title: "试一试") {
            TextField("输入一个章节标题", text: $test)
            resultRow("类型", kindName(parsed.kind))
            resultRow("卷名", parsed.volume ?? "—")
            resultRow("序号", parsed.number ?? "—")
            resultRow("章名", parsed.name.isEmpty ? "—" : parsed.name)
            resultRow("副标题", parsed.subtitle ?? "—")
        }
        SettingsCard(title: "去掉杂字") {
            Toggle("去掉末尾括号里的求票、加更说明", isOn: $style.cleanup.removeNotes)
            VStack(alignment: .leading, spacing: 6) {
                Text("要删掉的词（空格分隔）")
                TextField("求月票 加更", text: $style.cleanup.junkWords, axis: .vertical)
                    .font(.footnote).lineLimit(2...4)
            }
            Toggle("合并多余空格", isOn: $style.cleanup.collapseSpaces)
            Toggle("去掉末尾的逗号、句号、顿号", isOn: $style.cleanup.trimPunctuation)
            VStack(alignment: .leading, spacing: 6) {
                Text("自定义删除（正则）")
                TextField("例：\\(\\d+/\\d+\\)", text: $style.cleanup.removeRegex)
                    .font(.system(.footnote, design: .monospaced)).autocorrectionDisabled().textInputAutocapitalization(.never)
                if !regexValid(style.cleanup.removeRegex) { Text("正则写法有误，暂不生效").font(.caption).foregroundStyle(.red) }
            }
        }
        SettingsCard(title: "识别与改写") {
            VStack(alignment: .leading, spacing: 6) {
                Text("自定义拆分（正则，留空用内置识别）")
                TextField("^(第.+?章)\\s*(.*)$", text: $style.cleanup.splitRegex)
                    .font(.system(.footnote, design: .monospaced)).autocorrectionDisabled().textInputAutocapitalization(.never)
                if !regexValid(style.cleanup.splitRegex) { Text("正则写法有误，暂不生效").font(.caption).foregroundStyle(.red) }
                Text("第一个括号是序号，第二个是章名").font(.caption).foregroundStyle(.secondary)
            }
            GlassSegmented(options: [(value: 0, title: "繁简跟随阅读"), (value: 1, title: "转简体"), (value: 2, title: "转繁体")],
                           selection: $style.cleanup.conversion)
            HStack {
                Text("章名前缀")
                TextField("如「", text: $style.cleanup.namePrefix).multilineTextAlignment(.trailing)
            }
            HStack {
                Text("章名后缀")
                TextField("如」", text: $style.cleanup.nameSuffix).multilineTextAlignment(.trailing)
            }
        }
        TitleSectionResetButton {
            var fresh = TitleCleanup()
            fresh.subtitle = style.cleanup.subtitle
            fresh.insertMissing = style.cleanup.insertMissing
            style.cleanup = fresh
        }
    }

    private func kindName(_ kind: ParsedTitle.Kind) -> String {
        switch kind {
        case .chapter: return "章节"
        case .volume: return "卷首"
        case .special: return "特殊章节"
        case .plain: return "无序号"
        }
    }

    private func resultRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}
