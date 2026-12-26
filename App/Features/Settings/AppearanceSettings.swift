import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

// MARK: - 外观主题（即时生效）
//
// 每一项改完马上在设置页里预览，并在停手约 0.3 秒后保存、应用到整个 App（底栏、书架等立即变化）；
// 拖动滑块时只更新设置页本身，不会每一帧都重建整个界面。

@MainActor
final class AppearanceLiveModel: ObservableObject {
    static let shared = AppearanceLiveModel()
    @Published private(set) var draft: AppTheme
    @Published var message: String?
    @Published var pendingImport: AppTheme?

    private init() {
        draft = AppThemeStore.shared.theme
    }

    var settings: ThemeCustomization { draft.customization }

    func resync() {
        draft = AppThemeStore.shared.theme
    }

    /// 撤销（v0.66.0）：每一段连续修改（停手 0.3 秒内算同一段，拖滑杆算一步）记一个旧版本，最多 30 步
    @Published private(set) var undoStack: [AppTheme] = []
    private static let undoLimit = 30

    private func rememberForUndo() {
        undoStack.append(draft)
        if undoStack.count > Self.undoLimit { undoStack.removeFirst(undoStack.count - Self.undoLimit) }
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        pendingCommit?.cancel()
        pendingCommit = nil
        draft = previous
        commit()
        message = "已撤销上一步"
    }

    func edit(_ change: (inout AppTheme) -> Void) {
        var value = draft
        change(&value)
        guard value != draft else { return }
        if pendingCommit == nil { rememberForUndo() }
        draft = value
        scheduleCommit()
    }

    private var pendingCommit: Task<Void, Never>?

    private func scheduleCommit() {
        pendingCommit?.cancel()
        pendingCommit = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            self?.commit()
        }
    }

    func custom(_ change: (inout ThemeCustomization) -> Void) {
        edit { change(&$0.customization) }
    }

    /// 主题切换：改配色设置，并把配色写进亮 / 深色色板
    func colorTheme(_ change: (inout ThemeCustomization) -> Void) {
        edit { theme in
            change(&theme.customization)
            // 配色被重新写入时，取色前的记录就没用了（v0.66.1）
            if ThemeColorPreset.find(theme.customization.colorThemeID, in: theme.customization) != nil {
                theme.customization.paletteSnapshot = nil
            }
            ThemeColorPreset.apply(theme.customization, to: &theme)
        }
    }

    /// 保存并应用到整个 App
    func commit() {
        pendingCommit?.cancel()
        pendingCommit = nil
        AppThemeStore.shared.save(draft)
    }

    func resetToDefault() {
        if draft != .standard { rememberForUndo() }
        draft = .standard
        commit()
        UserDefaults.standard.set(0, forKey: AppAppearance.key)
        message = "已恢复为默认外观"
    }

    func exportFile() -> URL? {
        commit()
        guard let url = ThemeFileCodec.writeFile(draft) else {
            message = "导出主题失败"
            return nil
        }
        return url
    }

    func copyShareCode() {
        commit()
        guard let code = ThemeFileCodec.shareCode(draft) else {
            message = "生成分享码失败"
            return
        }
        UIPasteboard.general.string = code
        let size = code.utf8.count
        message = size > 1_000_000
            ? "已复制分享码（\(size / 1024) KB，带图片较大，部分聊天软件发不了，建议用「导出主题」发文件）"
            : "已复制分享码，好友在「导入主题 › 从剪贴板导入分享码」即可使用"
    }

    func prepareImport(data: Data) {
        guard let parsed = ThemeFileCodec.parse(data) else {
            message = "无法导入这个主题文件。"
            return
        }
        guard let theme = ThemeFileCodec.materialize(parsed) else {
            message = "主题内容无效，无法导入。"
            return
        }
        pendingImport = theme
    }

    func importShareCode(_ text: String?) {
        guard let text, let data = ThemeFileCodec.data(fromShareCode: text) else {
            message = "剪贴板里没有主题码。请先复制完整的分享码。"
            return
        }
        prepareImport(data: data)
    }

    func confirmImport() {
        guard let theme = pendingImport else { return }
        pendingImport = nil
        rememberForUndo()
        draft = theme
        commit()
        message = "已导入并使用「\(theme.displayName)」"
    }
}

// MARK: - 首页

struct AppearanceSettingsView: View {
    @ObservedObject private var model = AppearanceLiveModel.shared
    @EnvironmentObject private var readerSettings: ReaderSettings
    @Environment(\.colorScheme) private var colorScheme
    @State private var confirmReset = false

    private var settings: ThemeCustomization { model.settings }

    var body: some View {
        AppearancePage(title: "外观主题") {
            AppearanceGroup {
                link("主题切换", icon: "moon.circle", value: model.draft.displayName) { AppearanceThemeSwitchPage() }
            }
            AppearanceGroup {
                link("阅读界面", icon: "doc.text", value: settings.readerBarStyle.title) {
                    AppearanceReaderPage()
                }
                link("Tab 栏", icon: "rectangle.bottomthird.inset.filled",
                     value: settings.showTabLabels ? "图标与文字" : "仅图标") { AppearanceTabBarPage() }
                link("书架", icon: "books.vertical",
                     value: "\(settings.shelfColumns) 列 · \(Int(settings.coverWidth.rounded())) pt") { AppearanceShelfPage() }
                link("默认封面", icon: "book.closed",
                     value: !settings.hasDefaultCover ? "系统默认" : (settings.forceDefaultCover ? "强制使用" : "已设置")) {
                    AppearanceCoverPage()
                }
                link("启动图", icon: "rectangle.portrait.on.rectangle.portrait",
                     value: settings.launchEnabled && (settings.launchImage != nil || settings.darkLaunchImage != nil) ? "开" : "关") {
                    AppearanceLaunchPage()
                }
            }
            AppearanceGroup {
                link("颜色与字体", icon: "paintpalette", value: fontTitle) { AppearanceColorsPage() }
                link("页面背景", icon: "photo.on.rectangle", value: backgroundTitle) { AppearanceBackgroundPage() }
                link("界面效果", icon: "circle.lefthalf.filled", value: effectTitle) { AppearanceEffectPage() }
                link("卡片背景", icon: "rectangle.stack", value: settings.customCard ? "开启" : "关闭") { AppearanceCardPage() }
            }
            AppearanceGroup {
                Button {
                    if let url = model.exportFile() { ShareSheet.present(url) }
                } label: { AppearanceRowLabel(title: "导出主题", icon: "square.and.arrow.up") }
                .buttonStyle(.plain)
                Button { model.copyShareCode() } label: { AppearanceRowLabel(title: "复制分享码", icon: "doc.on.doc") }
                    .buttonStyle(.plain)
                // 不用 Menu：iOS 26 的菜单会把卡片「拎起来」变形，滚动时卡片错位、叠在别的卡片上
                PopoverMenu(items: [
                    PopoverMenuItem(title: "从文件导入", icon: "folder", afterDismiss: true) { importFile() },
                    PopoverMenuItem(title: "从剪贴板导入分享码", icon: "doc.on.clipboard") {
                        model.importShareCode(UIPasteboard.general.string)
                    }
                ]) { AppearanceRowLabel(title: "导入主题", icon: "square.and.arrow.down") }
                Button { model.undo() } label: { AppearanceRowLabel(title: "撤销上一步", icon: "arrow.uturn.backward") }
                    .buttonStyle(.plain)
                    .disabled(model.undoStack.isEmpty)
                    .opacity(model.undoStack.isEmpty ? 0.4 : 1)
                Button { confirmReset = true } label: { AppearanceRowLabel(title: "重置为默认", icon: "arrow.counterclockwise") }
                    .buttonStyle(.plain)
            }
            if let message = model.message {
                Text(message)
                    .font(.themed(.footnote))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            }
        }
        .onAppear { model.message = nil }
        .confirmationDialog("恢复为默认外观？", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("重置为默认", role: .destructive) { model.resetToDefault() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("配色、背景图、界面效果、卡片、书架、封面与启动图都会恢复为默认。")
        }
        .confirmationDialog("导入外观主题", isPresented: Binding(get: { model.pendingImport != nil },
                                                           set: { if !$0 { model.pendingImport = nil } }),
                            titleVisibility: .visible) {
            Button("导入并使用") { model.confirmImport() }
            Button("取消", role: .cancel) { model.pendingImport = nil }
        } message: {
            Text("「\(model.pendingImport?.displayName ?? "")」会替换当前的外观设置。")
        }
    }

    private var fontTitle: String {
        guard let name = settings.fontPostScriptName, !name.isEmpty else { return "系统字体" }
        return FontStore.list().first { $0.postScriptName == name }?.displayName ?? name
    }

    private var backgroundTitle: String {
        let count = ThemePageScope.allCases.filter { settings.pageBackground($0) != nil }.count
        return count == 0 ? "全局默认" : "\(count) 个页面单独设置"
    }

    private var effectTitle: String {
        switch settings.effect {
        case .transparent: return "透明"
        case .frosted: return "毛玻璃"
        case .system: return "系统"
        }
    }

    private func importFile() {
        DocumentPicker.shared.present(types: ThemeFileCodec.importTypes, allowsMultiple: false) { urls in
            guard let url = urls.first else { return }
            guard let data = try? Data(contentsOf: url) else {
                model.message = "无法读取这个文件。"
                return
            }
            model.prepareImport(data: data)
        }
    }

    private func link<D: View>(_ title: String, icon: String, value: String?, @ViewBuilder destination: @escaping () -> D) -> some View {
        NavigationLink {
            destination()
        } label: {
            AppearanceRowLabel(title: title, icon: icon, value: value, chevron: true)
        }
        .buttonStyle(.plain)
    }
}

/// 系统分享面板
enum ShareSheet {
    @MainActor
    static func present(_ url: URL) {
        guard let top = DocumentPicker.topViewController() else { return }
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.popoverPresentationController?.sourceView = top.view
        controller.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
        top.present(controller, animated: true)
    }
}

// MARK: - 通用组件

/// 外观设置页：按草稿实时渲染（背景、卡片、文字颜色），离开时保存
struct AppearancePage<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @ObservedObject private var model = AppearanceLiveModel.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) { content }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 100)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
        }
        .modifier(AppThemeChrome())
        .themePage(.settings)
        .environment(\.appTheme, model.draft)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .hidesRootTabBar()
        .onDisappear { model.commit() }
    }
}

/// 一组设置：每一项是一张独立的小卡片
struct AppearanceGroup<Content: View>: View {
    var title: String? = nil
    @ViewBuilder var content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title).font(.themed(.footnote)).foregroundStyle(.secondary).padding(.leading, 4)
            }
            content
        }
    }
}

struct AppearanceCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .glassPanel(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct AppearanceRowLabel: View {
    let title: String
    var icon: String? = nil
    var value: String? = nil
    var chevron = false

    var body: some View {
        AppearanceCard {
            HStack(spacing: 12) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 19, weight: .regular))
                        .themeIcon()
                        .frame(width: 26)
                }
                Text(title).foregroundStyle(.primary)
                Spacer(minLength: 8)
                if let value {
                    Text(value).font(.themed(.subheadline)).foregroundStyle(.secondary).lineLimit(1)
                }
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }
}

struct AppearanceTextCard: View {
    let text: String
    var icon: String? = nil
    var body: some View {
        AppearanceCard {
            HStack(spacing: 10) {
                if let icon { Image(systemName: icon).font(.system(size: 17)).foregroundStyle(.secondary) }
                Text(text).font(.themed(.subheadline)).foregroundStyle(.secondary)
            }
        }
    }
}

struct AppearanceToggleRow: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        AppearanceCard {
            Toggle(isOn: $isOn) { Text(title).foregroundStyle(.primary) }
        }
    }
}

/// 外观里的数值调节：统一用 ValueSlider（标题 + 数值，下面一整条带加减号的滑块）
struct AppearanceSliderRow: View {
    enum Format {
        case percent
        case points
        case decimal(Int, String)
    }

    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    let format: Format

    static let percent = Format.percent
    static let points = Format.points

    var body: some View {
        AppearanceCard {
            switch format {
            case .percent:
                ValueSlider(title: title, value: $value, range: range, step: step ?? 0.01,
                            format: ValueSlider.percent, unit: "%", inputScale: 100)
            case .points:
                ValueSlider(title: title, value: $value, range: range, step: step ?? 1,
                            format: ValueSlider.integer, unit: "pt")
            case .decimal(let digits, let unit):
                ValueSlider(title: title, value: $value, range: range, step: step ?? 0.1,
                            format: ValueSlider.decimals(digits), unit: unit)
            }
        }
    }
}

struct AppearanceColorRow: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    let hex: String
    let onChange: (String) -> Void

    var body: some View {
        AppearanceCard {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                ColorPicker(title, selection: Binding(
                    get: { AppThemeColor.color(hex) },
                    set: { onChange(AppThemeColor.hex($0, scheme: scheme)) }
                ), supportsOpacity: false)
                .labelsHidden()
            }
        }
    }
}

/// 右侧「值 ⇕」的选择行，点开是系统菜单（当前项打勾）
struct AppearancePickerRow<Value: Hashable>: View {
    let title: String
    let options: [(Value, String)]
    @Binding var selection: Value

    private var currentTitle: String {
        options.first(where: { $0.0 == selection })?.1 ?? ""
    }

    // 点一下从这一行旁边弹出选项卡片（锚定弹窗，不用 Menu：iOS 26 的 Menu 会把卡片拎起变形，滚动时错位乱跳）
    var body: some View {
        PopoverMenu(items: options.indices.map { index in
            PopoverMenuItem(title: options[index].1, checked: options[index].0 == selection) {
                selection = options[index].0
            }
        }) {
            AppearanceCard {
                HStack(spacing: 6) {
                    Text(title).foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    Text(currentTitle).foregroundStyle(.secondary).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.tint)
                }
            }
        }
    }
}

/// 单选列表页：点一项即选中并返回
struct AppearanceChoicePage<Value: Hashable>: View {
    let title: String
    let options: [(Value, String)]
    @Binding var selection: Value
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        AppearancePage(title: title) {
            AppearanceGroup {
                ForEach(options.indices, id: \.self) { index in
                    Button {
                        selection = options[index].0
                        dismiss()
                    } label: {
                        AppearanceCard {
                            HStack {
                                Text(options[index].1).foregroundStyle(.primary)
                                Spacer(minLength: 8)
                                RadioMark(selected: options[index].0 == selection)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// 卡片里的分段控件
struct AppearanceSegmentedCard<Value: Hashable>: View {
    var title: String? = nil
    let options: [(Value, String)]
    @Binding var selection: Value

    var body: some View {
        AppearanceCard {
            VStack(alignment: .leading, spacing: 10) {
                if let title { Text(title).foregroundStyle(.primary) }
                GlassSegmented(options: options.map { (value: $0.0, title: $0.1) }, selection: $selection)
            }
        }
    }
}

/// 「选择图片 ⌄」小胶囊：从相册 / 文件导入，已有图片时可移除
struct AppearanceImageButton: View {
    var title: String = "选择图片"
    let imageID: String?
    let onChange: (String?) -> Void
    @State private var photoItem: PhotosPickerItem?
    @State private var failure: String?
    @State private var showPhotos = false

    private var menuItems: [PopoverMenuItem] {
        var items = [
            PopoverMenuItem(title: "从相册导入", icon: "photo.on.rectangle", afterDismiss: true) { showPhotos = true },
            PopoverMenuItem(title: "从文件导入", icon: "folder", afterDismiss: true) { pickFile() }
        ]
        if imageID != nil {
            items.append(PopoverMenuItem(title: "移除", icon: "trash", destructive: true) { onChange(nil) })
        }
        return items
    }

    // 锚定弹窗：按钮留在原位，弹窗在按钮上方或下方，不会盖住按钮，也不会错位
    var body: some View {
        PopoverMenu(items: menuItems) {
            HStack(spacing: 3) {
                Text(title)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
            .font(.themed(.caption).weight(.medium))
            .foregroundStyle(.tint)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Color.accentColor.opacity(0.12), in: Capsule())
            .contentShape(Capsule())
        }
        .photosPicker(isPresented: $showPhotos, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task { @MainActor in
                if let data = try? await item.loadTransferable(type: Data.self) {
                    store(data)
                } else {
                    failure = "无法读取这张图片。"
                }
                photoItem = nil
            }
        }
        .alert("图片导入失败", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func pickFile() {
        DocumentPicker.shared.present(types: [.image], allowsMultiple: false) { urls in
            guard let url = urls.first, let data = try? Data(contentsOf: url) else {
                if !urls.isEmpty { failure = "无法读取这张图片。" }
                return
            }
            store(data)
        }
    }

    private func store(_ data: Data) {
        do {
            onChange(try ThemeAssetStore.shared.importData(data))
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// 图片项：左侧标题，右侧缩略图 +「选择 ⌄」
struct AppearanceImageRow: View {
    let title: String
    var buttonTitle = "选择"
    let imageID: String?
    var leading: AnyView? = nil
    var dimmed = false
    let onChange: (String?) -> Void

    var body: some View {
        AppearanceCard {
            HStack(spacing: 10) {
                if let leading { leading }
                Text(title).foregroundStyle(dimmed ? .secondary : .primary)
                Spacer()
                if let image = ThemeAssetStore.shared.image(for: imageID) {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: 30, height: 30)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                AppearanceImageButton(title: buttonTitle, imageID: imageID, onChange: onChange)
            }
        }
    }
}

/// 「暂无… / 已设置」说明卡 + 一张放「添加…图 ⌄」按钮的卡片
struct AppearanceImageSlot: View {
    let emptyText: String
    let filledText: String
    let addTitle: String
    let imageID: String?
    let onChange: (String?) -> Void

    var body: some View {
        AppearanceCard {
            HStack(spacing: 12) {
                if let image = ThemeAssetStore.shared.image(for: imageID) {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: 44, height: 62)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    Text(filledText).font(.themed(.subheadline)).foregroundStyle(.primary)
                } else {
                    Text(emptyText).font(.themed(.subheadline)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
        AppearanceCard {
            AppearanceImageButton(title: imageID == nil ? addTitle : addTitle.replacingOccurrences(of: "添加", with: "更换"),
                                  imageID: imageID, onChange: onChange)
        }
    }
}

// MARK: - 主题切换

/// 一张卡片放配色色块（每行 4 个 + 新建），下面是「单独设置深色主题」「绑定阅读主题」；
/// 开启单独设置深色主题后，色块上方出现「亮色主题 / 深色主题」分段，两个开关之间多出「跟随系统」
struct AppearanceThemeSwitchPage: View {
    @ObservedObject private var model = AppearanceLiveModel.shared
    @AppStorage(AppAppearance.key) private var themeMode = 0
    @State private var editingDark = false
    @State private var editor: ThemeColorPresetDraft?
    @State private var isSelecting = false
    @State private var selection = Set<String>()
    @State private var confirmDelete = false
    /// 长按配色点了删除（先确认，v0.61.1）
    @State private var pendingPresetDelete: String?

    private var customIDs: [String] { (settings.customColorThemes ?? []).map(\.id) }

    private var settings: ThemeCustomization { model.settings }
    private var slotIsDark: Bool { settings.separateDarkTheme && editingDark }
    private var selectedID: String? {
        slotIsDark ? (settings.darkColorThemeID ?? settings.colorThemeID) : settings.colorThemeID
    }
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 4)

    var body: some View {
        AppearancePage(title: "主题切换") {
            AppearanceGroup {
                if settings.separateDarkTheme {
                    AppearanceSegmentedCard(options: [(false, "亮色主题"), (true, "深色主题")], selection: Binding(
                        get: { editingDark },
                        set: { dark in
                            editingDark = dark
                            if !settings.darkThemeFollowsSystem { themeMode = dark ? 2 : 1 }
                        }
                    ))
                }
                swatchCard
            }
            AppearanceGroup {
                AppearanceToggleRow(title: "单独设置深色主题", isOn: Binding(
                    get: { settings.separateDarkTheme },
                    set: { on in
                        let forced = !settings.darkThemeFollowsSystem
                        model.colorTheme { value in
                            value.separateDarkTheme = on
                            if on, value.darkColorThemeID == nil { value.darkColorThemeID = value.colorThemeID }
                        }
                        if on {
                            if forced { themeMode = editingDark ? 2 : 1 }
                        } else {
                            editingDark = false
                            if forced, themeMode == 1 || themeMode == 2 { themeMode = 0 }
                        }
                    }
                ))
                if settings.separateDarkTheme {
                    AppearanceToggleRow(title: "跟随系统", isOn: Binding(
                        get: { settings.darkThemeFollowsSystem },
                        set: { on in
                            model.colorTheme { $0.darkThemeFollowsSystem = on }
                            themeMode = on ? 0 : (editingDark ? 2 : 1)
                        }
                    ))
                }
                AppearanceToggleRow(title: "绑定阅读主题", isOn: Binding(
                    get: { settings.bindReaderTheme },
                    set: { on in model.colorTheme { $0.bindReaderTheme = on } }
                ))
            }
        }
        .onAppear {
            // 已经强制深色时，进来直接编辑深色那一套
            if settings.separateDarkTheme, !settings.darkThemeFollowsSystem { editingDark = themeMode == 2 }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                SelectModeButton(isSelecting: $isSelecting, disabled: customIDs.isEmpty) { selection.removeAll() }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isSelecting {
                BatchSelectionBar(selection: $selection, all: customIDs, unit: "个", hint: "选择自己新建的配色（内置配色不能删除）", actions: [
                    BatchAction(title: "删除", icon: "trash", destructive: true) { confirmDelete = true }
                ])
            }
        }
        .confirmationDialog("删除这个配色？",
                            isPresented: Binding(get: { pendingPresetDelete != nil }, set: { if !$0 { pendingPresetDelete = nil } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let id = pendingPresetDelete { delete([id]) }
                pendingPresetDelete = nil
            }
            Button("取消", role: .cancel) { pendingPresetDelete = nil }
        } message: {
            Text("正在使用的配色被删除后会回到默认配色。")
        }
        .confirmationDialog("删除选中的 \(selection.count) 个配色？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                delete(selection)
                selection.removeAll()
                if customIDs.isEmpty { isSelecting = false }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("正在使用的配色被删除后会回到默认配色。")
        }
        .sheet(item: $editor) { draft in
            ThemeColorPresetEditor(draft: draft) { preset in
                save(preset)
                editor = nil
            } onCancel: {
                editor = nil
            }
        }
    }

    private var swatchCard: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
            ForEach(ThemeColorPreset.all(settings)) { preset in
                tile(preset)
            }
            if !isSelecting {
                Button {
                    editor = ThemeColorPresetDraft(preset: nil)
                } label: {
                    ThemeColorPresetNewTile()
                }
                .buttonStyle(.plain)
                .disabled((settings.customColorThemes?.count ?? 0) >= ThemeColorPreset.maximumCustom)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 16)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder
    private func tile(_ preset: ThemeColorPreset) -> some View {
        let selected = selectedID == preset.id
        if isSelecting {
            Button {
                guard preset.isCustom else { return }
                if selection.contains(preset.id) { selection.remove(preset.id) } else { selection.insert(preset.id) }
            } label: {
                ThemeColorPresetTile(preset: preset, selected: false, linked: false, dark: slotIsDark)
                    .opacity(preset.isCustom ? 1 : 0.35)
                    .overlay(alignment: .topTrailing) {
                        if preset.isCustom {
                            SelectionCircle(selected: selection.contains(preset.id))
                                .background(Circle().fill(Color(uiColor: .systemBackground)).padding(3))
                                .offset(x: 4, y: -4)
                        }
                    }
            }
            .buttonStyle(.plain)
            .disabled(!preset.isCustom)
        } else {
            normalTile(preset, selected: selected)
        }
    }

    @ViewBuilder
    private func normalTile(_ preset: ThemeColorPreset, selected: Bool) -> some View {
        let button = Button { select(preset.id) } label: {
            ThemeColorPresetTile(preset: preset, selected: selected, linked: settings.bindReaderTheme && selected, dark: slotIsDark)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preset.name)
        if preset.isCustom {
            button.contextMenu {
                Button { editor = ThemeColorPresetDraft(preset: preset) } label: { Label("编辑", systemImage: "pencil") }
                Button(role: .destructive) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { pendingPresetDelete = preset.id }
                } label: { Label("删除", systemImage: "trash") }
            }
        } else {
            button
        }
    }

    private func select(_ id: String) {
        let dark = slotIsDark
        model.colorTheme { value in
            if dark {
                value.darkColorThemeID = id
            } else {
                value.colorThemeID = id
                if !value.separateDarkTheme { value.darkColorThemeID = nil }
            }
        }
    }

    private func save(_ preset: ThemeColorPreset) {
        let dark = slotIsDark
        model.colorTheme { value in
            var list = value.customColorThemes ?? []
            if let index = list.firstIndex(where: { $0.id == preset.id }) {
                list[index] = preset
            } else {
                guard list.count < ThemeColorPreset.maximumCustom else { return }
                list.append(preset)
                if dark { value.darkColorThemeID = preset.id } else { value.colorThemeID = preset.id }
            }
            value.customColorThemes = list
        }
    }

    private func delete(_ ids: Set<String>) {
        model.colorTheme { value in
            let list = (value.customColorThemes ?? []).filter { !ids.contains($0.id) }
            value.customColorThemes = list.isEmpty ? nil : list
            let fallback = ThemeColorPreset.builtIns.first?.id
            if let current = value.colorThemeID, ids.contains(current) { value.colorThemeID = fallback }
            if let current = value.darkColorThemeID, ids.contains(current) {
                value.darkColorThemeID = value.separateDarkTheme ? fallback : nil
            }
        }
        model.commit()
    }
}

/// 一个配色色块：渐变底、强调色圆点 + 三条「文字」线，下面是名称；选中时强调色描边，绑定阅读主题时右上角链接角标
struct ThemeColorPresetTile: View {
    let preset: ThemeColorPreset
    let selected: Bool
    var linked = false
    var dark = false

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                ThemeColorPresetPreview(preset: preset, dark: dark)
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(AppThemeColor.color(dark ? preset.darkAccent : preset.accent), lineWidth: 2)
                        }
                    }
                if linked {
                    Image(systemName: "link")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 13, height: 13)
                        .background(Circle().fill(AppThemeColor.color(dark ? preset.darkAccent : preset.accent)))
                        .padding(4)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.18), value: linked)
            Text(preset.name)
                .font(.system(size: 11))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
    }
}

struct ThemeColorPresetPreview: View {
    let preset: ThemeColorPreset
    var dark = false

    var body: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(LinearGradient(colors: dark
                                 ? [AppThemeColor.color(preset.darkBackground), AppThemeColor.color(preset.darkBackgroundEnd)]
                                 : [AppThemeColor.color(preset.tileStart), AppThemeColor.color(preset.tileEnd)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                if dark {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
                }
            }
            .overlay(alignment: .leading) {
                HStack(spacing: 6) {
                    Circle().fill(AppThemeColor.color(dark ? preset.darkAccent : preset.accent)).frame(width: 10, height: 10)
                    VStack(alignment: .leading, spacing: 2.6) {
                        Capsule().fill(Color(white: dark ? 0.95 : 0.07)).frame(width: 29, height: 2.6)
                        Capsule().fill(Color(white: dark ? 0.7 : 0.33)).frame(width: 22, height: 2.6)
                        Capsule().fill(Color(white: dark ? 0.5 : 0.55)).frame(width: 14, height: 2.6)
                    }
                }
                .padding(.leading, 7)
            }
            .frame(height: 39)
            .frame(maxWidth: .infinity)
    }
}

struct ThemeColorPresetNewTile: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(scheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.2))
                .overlay {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .regular))
                        .foregroundStyle(.tint)
                }
                .frame(height: 39)
                .frame(maxWidth: .infinity)
            Text("新建")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
    }
}

struct ThemeColorPresetDraft: Identifiable {
    let id = UUID()
    let preset: ThemeColorPreset?
}

/// 新建 / 编辑配色：名称、强调色、背景色，深色版本自动推算
struct ThemeColorPresetEditor: View {
    let draft: ThemeColorPresetDraft
    let onSave: (ThemeColorPreset) -> Void
    let onCancel: () -> Void
    @State private var name: String
    @State private var accent: String
    @State private var background: String

    init(draft: ThemeColorPresetDraft, onSave: @escaping (ThemeColorPreset) -> Void, onCancel: @escaping () -> Void) {
        self.draft = draft
        self.onSave = onSave
        self.onCancel = onCancel
        _name = State(initialValue: draft.preset?.name ?? "我的主题")
        _accent = State(initialValue: draft.preset?.accent ?? "007AFF")
        _background = State(initialValue: draft.preset?.tileStart ?? "DCEBF7")
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var preview: ThemeColorPreset {
        ThemeColorPreset.custom(name: trimmedName.isEmpty ? "我的主题" : String(trimmedName.prefix(20)),
                                accent: accent, background: background, id: draft.preset?.id)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack {
                        Spacer()
                        ThemeColorPresetTile(preset: preview, selected: true).frame(width: 96)
                        Spacer()
                    }
                    .padding(.vertical, 18)
                    .glassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    VStack(spacing: 8) {
                        AppearanceCard {
                            HStack(spacing: 12) {
                                Text("名称")
                                TextField("主题名称", text: $name).multilineTextAlignment(.trailing)
                            }
                        }
                        AppearanceColorRow(title: "强调色", hex: accent) { accent = $0 }
                        AppearanceColorRow(title: "背景色", hex: background) { background = $0 }
                    }
                }
                .padding(16)
            }
            .navigationTitle(draft.preset == nil ? "新建主题" : "编辑主题")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", action: onCancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { onSave(preview) }.disabled(trimmedName.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - 阅读界面

struct AppearanceReaderPage: View {
    @ObservedObject private var model = AppearanceLiveModel.shared
    @EnvironmentObject private var readerSettings: ReaderSettings
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        AppearancePage(title: "阅读界面") {
            AppearanceGroup {
                AppearancePickerRow(title: "底栏样式", options: ThemeReaderBarStyle.allCases.map { ($0, $0.title) },
                                    selection: Binding(
                                        get: { model.settings.readerBarStyle },
                                        set: { value in model.custom { $0.readerBarStyle = value } }
                                    ))
                Text("经典：进度、亮度和一排按钮在一张卡片里；聊天输入框：进度卡片下面是一条像输入框的胶囊（目录、搜索、听书、设置、更多）。")
                    .font(.themed(.footnote)).foregroundStyle(.secondary).padding(.horizontal, 6)
            }
            AppearanceGroup {
                NavigationLink {
                    AppearanceReaderToolbarPage()
                } label: {
                    AppearanceCard {
                        HStack(spacing: 8) {
                            Text("阅读工具栏图标").foregroundStyle(.primary)
                            Spacer(minLength: 8)
                            ForEach(ThemeReaderToolbarItem.allCases) { item in
                                AppearanceToolbarIconPreview(item: item, dark: false, size: 13)
                            }
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.tertiary)
                                .padding(.leading, 4)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            AppearanceGroup("阅读页配色") {
                if model.settings.bindReaderTheme {
                    AppearanceTextCard(text: "已开启「绑定阅读主题」，阅读页底色和文字跟随外观主题。", icon: "link")
                } else {
                    NavigationLink {
                        ReaderSettingsSheet(settings: readerSettings, isEPUB: true, systemDark: colorScheme == .dark,
                                            focus: .readerTheme, embedded: true)
                    } label: {
                        AppearanceRowLabel(title: "阅读主题与背景", icon: "book",
                                           value: readerSettings.effectiveTheme(systemDark: colorScheme == .dark).name, chevron: true)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// 工具栏图标预览：选了图片显示图片，否则系统图标（强调色）
struct AppearanceToolbarIconPreview: View {
    @ObservedObject private var model = AppearanceLiveModel.shared
    let item: ThemeReaderToolbarItem
    let dark: Bool
    var size: CGFloat = 22

    var body: some View {
        if let id = model.settings.readerToolbarIcons?[item.key(dark: dark)], let image = ThemeAssetStore.shared.image(for: id) {
            Image(uiImage: image).resizable().scaledToFit().frame(width: size + 4, height: size + 4)
        } else {
            Image(systemName: item.symbol)
                .font(.system(size: size))
                .foregroundStyle(.tint)
                .frame(minWidth: size + 4)
        }
    }
}

struct AppearanceReaderToolbarPage: View {
    @ObservedObject private var model = AppearanceLiveModel.shared

    var body: some View {
        AppearancePage(title: "阅读工具栏图标") {
            AppearanceGroup {
                AppearanceSliderRow(title: "图标大小", value: Binding(
                    get: { model.settings.readerToolbarIconSize },
                    set: { value in model.custom { $0.readerToolbarIconSize = value.rounded() } }
                ), range: 12...30, step: 1, format: AppearanceSliderRow.points)
                Text("调整阅读工具栏图标的显示大小，默认 19 pt")
                    .font(.themed(.footnote)).foregroundStyle(.secondary).padding(.horizontal, 6)
            }
            ForEach(ThemeReaderToolbarItem.allCases) { item in
                AppearanceGroup(item.title) {
                    iconRow(item, dark: false)
                    iconRow(item, dark: true)
                }
            }
        }
    }

    private func iconRow(_ item: ThemeReaderToolbarItem, dark: Bool) -> some View {
        AppearanceImageRow(title: dark ? "深色" : "亮色", buttonTitle: "选择图片",
                           imageID: model.settings.readerToolbarIcons?[item.key(dark: dark)],
                           leading: AnyView(AppearanceToolbarIconPreview(item: item, dark: dark)), dimmed: dark) { id in
            model.custom { custom in
                var icons = custom.readerToolbarIcons ?? [:]
                icons[item.key(dark: dark)] = id
                custom.readerToolbarIcons = icons.isEmpty ? nil : icons
            }
        }
    }
}

// MARK: - Tab 栏

struct AppearanceTabBarPage: View {
    @ObservedObject private var model = AppearanceLiveModel.shared

    /// 和底栏用同一套图标
    private let tabs: [(key: String, title: String, symbol: String)] = [RootTab.bookshelf, .notes, .stats, .mine]
        .map { ($0.key, $0.title, $0.symbol) }

    var body: some View {
        AppearancePage(title: "Tab 栏") {
            AppearanceGroup {
                AppearanceToggleRow(title: "显示标签文字", isOn: Binding(
                    get: { model.settings.showTabLabels },
                    set: { on in model.custom { $0.showTabLabels = on } }
                ))
                AppearanceToggleRow(title: "经典底栏", isOn: Binding(
                    get: { model.settings.classicTabBar },
                    set: { on in model.custom { $0.classicTabBar = on } }
                ))
            }
            AppearanceGroup {
                AppearanceSliderRow(title: "图标大小", value: Binding(
                    get: { model.settings.tabIconSize },
                    set: { value in model.custom { $0.tabIconSize = value.rounded() } }
                ), range: 16...36, step: 1, format: AppearanceSliderRow.points)
            }
            ForEach(tabs, id: \.key) { tab in
                AppearanceGroup(tab.title) {
                    ForEach(ThemeTabIconState.allCases) { state in
                        iconRow(key: tab.key, symbol: tab.symbol, state: state)
                    }
                }
            }
            AppearanceGroup("全文搜索按钮") {
                AppearanceToggleRow(title: "显示全文搜索按钮", isOn: Binding(
                    get: { model.settings.showsSearchTab },
                    set: { on in model.custom { $0.showsSearchTab = on } }
                ))
                AppearanceToggleRow(title: "下滑时收起底栏", isOn: Binding(
                    get: { model.settings.tabBarMinimizesOnScroll },
                    set: { on in model.custom { $0.tabBarMinimizesOnScroll = on } }
                ))
                if model.settings.showsSearchTab {
                    ForEach(ThemeTabIconState.allCases) { state in
                        iconRow(key: "search", symbol: "magnifyingglass", state: state)
                    }
                }
                Text("底部的搜索按钮是全文搜索：在所有书的正文里找一句话，也能搜书名、作者。书架顶部的搜索框（书架 › 顶部样式）只在书架里按书名、作者、标签筛书。设置页面不显示底栏，返回书架等主页面即可看到变化；下滑收起底栏需要 iOS 26，经典底栏不收起。")
                    .font(.themed(.footnote)).foregroundStyle(.secondary).padding(.horizontal, 6)
            }
        }
    }

    private func iconRow(key: String, symbol: String, state: ThemeTabIconState) -> some View {
        let id = key + "." + state.rawValue
        let custom = model.settings
        let preview: AnyView
        if let image = ThemeAssetStore.shared.image(for: custom.tabIcon(key, state: state)) {
            preview = AnyView(Image(uiImage: image).resizable().scaledToFit().frame(width: 24, height: 24).frame(width: 30))
        } else {
            preview = AnyView(Image(systemName: symbol).font(.system(size: 20))
                .foregroundStyle(state.isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary)).frame(width: 30))
        }
        return AppearanceImageRow(title: state.title, buttonTitle: "选择图片", imageID: custom.tabStateIcons?[id],
                                  leading: preview, dimmed: !state.isSelected) { newID in
            model.custom { value in
                var icons = value.tabStateIcons ?? [:]
                icons[id] = newID
                value.tabStateIcons = icons.isEmpty ? nil : icons
            }
        }
    }
}

// MARK: - 书架

struct AppearanceShelfPage: View {
    @ObservedObject private var model = AppearanceLiveModel.shared

    var body: some View {
        AppearancePage(title: "书架设置") {
            AppearanceGroup {
                AppearancePickerRow(title: "顶部样式", options: ThemeShelfTopStyle.allCases.map { ($0, $0.title) },
                                    selection: Binding(
                                        get: { model.settings.shelfTopStyle },
                                        set: { value in model.custom { $0.shelfTopStyle = value } }
                                    ))
            }
            AppearanceGroup("每行几本（封面模式）") {
                AppearanceSegmentedCard(options: ThemeCustomization.shelfColumnsRange.map { ($0, "\($0) 列") }, selection: Binding(
                    get: { model.settings.shelfColumns },
                    set: { value in model.custom { $0.shelfColumns = value } }
                ))
            }
            AppearanceGroup {
                AppearanceSliderRow(title: "卡片大小", value: Binding(
                    get: { model.settings.coverWidth },
                    set: { value in model.custom { $0.coverWidth = value.rounded() } }
                ), range: ThemeCustomization.coverWidthRange, step: 2, format: AppearanceSliderRow.points)
                Text("屏幕放不下时会自动缩小封面。")
                    .font(.themed(.footnote)).foregroundStyle(.secondary).padding(.horizontal, 6)
            }
            AppearanceGroup {
                AppearanceToggleRow(title: "显示格式标记", isOn: Binding(
                    get: { model.settings.shelfShowTags },
                    set: { on in model.custom { $0.shelfShowTags = on } }
                ))
                AppearanceSegmentedCard(title: "文字颜色", options: ThemeTagColorStyle.allCases.map { ($0, $0.title) },
                                        selection: Binding(
                                            get: { model.settings.shelfTagColor },
                                            set: { value in model.custom { $0.shelfTagColor = value } }
                                        ))
                if model.settings.shelfTagColor == .custom {
                    AppearanceColorRow(title: "自定义颜色", hex: model.settings.shelfTagCustomColor) { hex in
                        model.custom { $0.shelfTagCustomColor = hex }
                    }
                }
                Text("格式标记是列表模式里书名旁的 TXT、EPUB… 小标记（和书架筛选里自己建的标签不是一回事）。")
                    .font(.themed(.footnote)).foregroundStyle(.secondary).padding(.horizontal, 6)
            }
        }
    }
}

// MARK: - 默认封面

struct AppearanceCoverPage: View {
    @ObservedObject private var model = AppearanceLiveModel.shared

    var body: some View {
        AppearancePage(title: "默认封面") {
            AppearanceGroup {
                AppearanceToggleRow(title: "强制使用默认封面", isOn: Binding(
                    get: { model.settings.forceDefaultCover },
                    set: { on in model.custom { $0.forceDefaultCover = on } }
                ))
                AppearanceSliderRow(title: "封面圆角", value: Binding(
                    get: { model.settings.coverCornerRadius },
                    set: { value in model.custom { $0.coverCornerRadius = value.rounded() } }
                ), range: 0...20, step: 1, format: AppearanceSliderRow.points)
            }
            AppearanceGroup {
                AppearanceImageSlot(emptyText: "暂无封面，点击下方按钮添加", filledText: "已设置封面",
                                    addTitle: "添加封面图", imageID: model.settings.defaultCoverImage) { id in
                    model.custom {
                        $0.defaultCoverImage = id
                        if id == nil, $0.darkDefaultCoverImage == nil { $0.forceDefaultCover = false }
                    }
                }
            }
            AppearanceGroup {
                AppearanceImageSlot(emptyText: "暂无深色封面，未设置时使用亮色封面", filledText: "已设置深色封面",
                                    addTitle: "添加深色封面图", imageID: model.settings.darkDefaultCoverImage) { id in
                    model.custom { $0.darkDefaultCoverImage = id }
                }
            }
            Text("没有封面的书使用默认封面；开启「强制使用」后所有书都用默认封面。")
                .font(.themed(.footnote)).foregroundStyle(.secondary).padding(.horizontal, 6)
        }
    }
}

// MARK: - 启动图

struct AppearanceLaunchPage: View {
    @ObservedObject private var model = AppearanceLiveModel.shared

    var body: some View {
        AppearancePage(title: "启动图") {
            AppearanceGroup {
                AppearanceToggleRow(title: "启用启动图", isOn: Binding(
                    get: { model.settings.launchEnabled },
                    set: { on in model.custom { $0.launchEnabled = on } }
                ))
            }
            AppearanceGroup {
                AppearanceImageSlot(emptyText: "暂无启动图，点击下方按钮添加", filledText: "已设置启动图，下次打开应用时显示",
                                    addTitle: "添加启动图", imageID: model.settings.launchImage) { id in
                    model.custom { $0.launchImage = id }
                }
            }
            AppearanceGroup {
                AppearanceImageSlot(emptyText: "暂无深色启动图，未设置时使用浅色启动图", filledText: "已设置深色启动图",
                                    addTitle: "添加深色启动图", imageID: model.settings.darkLaunchImage) { id in
                    model.custom { $0.darkLaunchImage = id }
                }
            }
        }
    }
}

// MARK: - 颜色与字体

struct AppearanceColorsPage: View {
    @ObservedObject private var model = AppearanceLiveModel.shared
    @State private var fonts: [ImportedFont] = []

    private var theme: AppTheme { model.draft }

    var body: some View {
        AppearancePage(title: "颜色与字体") {
            AppearanceGroup {
                AppearanceColorRow(title: "亮色模式", hex: theme.light.accent) { hex in
                    model.edit {
                        let linked = $0.dark.accent == $0.light.accent
                        $0.light.accent = hex
                        if linked { $0.dark.accent = hex }
                    }
                }
                AppearanceToggleRow(title: "单独设置深色强调色", isOn: Binding(
                    get: { theme.dark.accent != theme.light.accent },
                    set: { on in
                        model.edit {
                            if !on {
                                $0.dark.accent = $0.light.accent
                            } else if $0.dark.accent == $0.light.accent {
                                $0.dark.accent = AppThemeColor.mix($0.light.accent, "FFFFFF", fraction: 0.35)
                            }
                        }
                    }
                ))
                if theme.dark.accent != theme.light.accent {
                    AppearanceColorRow(title: "深色模式", hex: theme.dark.accent) { hex in model.edit { $0.dark.accent = hex } }
                }
            }
            AppearanceGroup {
                AppearanceColorRow(title: "亮色主文字", hex: theme.light.resolvedPrimary(style: theme.backgroundStyle)) { hex in
                    model.edit { $0.light.primaryText = hex }
                }
                AppearanceColorRow(title: "亮色次级文字", hex: theme.light.resolvedSecondary(style: theme.backgroundStyle)) { hex in
                    model.edit { $0.light.secondaryText = hex }
                }
                AppearanceColorRow(title: "亮色弱文字", hex: theme.light.resolvedTertiary(style: theme.backgroundStyle)) { hex in
                    model.edit { $0.light.tertiaryText = hex }
                }
                AppearanceColorRow(title: "深色主文字", hex: theme.dark.resolvedPrimary(style: theme.backgroundStyle)) { hex in
                    model.edit { $0.dark.primaryText = hex }
                }
                AppearanceColorRow(title: "深色次级文字", hex: theme.dark.resolvedSecondary(style: theme.backgroundStyle)) { hex in
                    model.edit { $0.dark.secondaryText = hex }
                }
                AppearanceColorRow(title: "深色弱文字", hex: theme.dark.resolvedTertiary(style: theme.backgroundStyle)) { hex in
                    model.edit { $0.dark.tertiaryText = hex }
                }
                contrastWarning(dark: false)
                contrastWarning(dark: true)
            }
            AppearanceGroup {
                AppearancePickerRow(title: "字体",
                                    options: [("", "系统默认")] + fonts.map { ($0.postScriptName, $0.displayName) },
                                    selection: Binding(
                                        get: { model.settings.fontPostScriptName ?? "" },
                                        set: { value in model.custom { $0.fontPostScriptName = value.isEmpty ? nil : value } }
                                    ))
                Text("界面字体用于书架、笔记、统计、我的等页面，回到主页面切换一次标签后生效；字体在「我的 › 字体管理」导入。")
                    .font(.themed(.footnote)).foregroundStyle(.secondary).padding(.horizontal, 6)
            }
        }
        .onAppear { fonts = FontStore.list() }
    }

    /// 对比度提醒（v0.66.0）：主文字和底色 / 卡片色太接近（对比度低于 3:1）时提示，一键改回自动文字颜色
    @ViewBuilder
    private func contrastWarning(dark: Bool) -> some View {
        let swatch = theme.swatches(dark: dark)
        let primary = swatch.resolvedPrimary(style: theme.backgroundStyle)
        let lowest = swatch.readableBackgrounds(style: theme.backgroundStyle).map { AppThemeColor.contrast(primary, $0) }.min() ?? 21
        if lowest < 3 {
            VStack(alignment: .leading, spacing: 8) {
                Label("\(dark ? "深色" : "亮色")模式的主文字和底色太接近（对比度 \(String(format: "%.1f", lowest)):1），可能看不清",
                      systemImage: "exclamationmark.triangle")
                    .font(.themed(.footnote))
                    .foregroundStyle(.orange)
                Button {
                    model.edit { theme in
                        if dark {
                            theme.dark.primaryText = nil; theme.dark.secondaryText = nil; theme.dark.tertiaryText = nil
                        } else {
                            theme.light.primaryText = nil; theme.light.secondaryText = nil; theme.light.tertiaryText = nil
                        }
                    }
                } label: {
                    AppearanceRowLabel(title: "文字颜色改回自动", icon: "wand.and.stars")
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 6)
        }
    }
}

// MARK: - 页面背景

struct AppearanceBackgroundPage: View {
    @ObservedObject private var model = AppearanceLiveModel.shared
    @Environment(\.colorScheme) private var scheme
    @State private var scope: ThemePageScope = .global

    private var theme: AppTheme { model.draft }
    private var page: ThemePageBackground { model.settings.pageBackgrounds?[scope.rawValue] ?? ThemePageBackground() }

    var body: some View {
        AppearancePage(title: "页面背景") {
            AppearanceGroup {
                AppearancePickerRow(title: "编辑范围", options: ThemePageScope.allCases.map { ($0, $0.title) }, selection: $scope)
            }
            AppearanceGroup {
                AppearanceColorRow(title: "亮色主色调", hex: page.lightBackground ?? theme.light.background) { hex in
                    setColor(page: { $0.lightBackground = hex }, global: { $0.light.background = hex })
                }
                AppearanceColorRow(title: "亮色辅色调", hex: page.lightBackgroundEnd ?? theme.light.backgroundEnd) { hex in
                    setColor(page: { $0.lightBackgroundEnd = hex }, global: { $0.light.backgroundEnd = hex })
                }
                AppearanceColorRow(title: "深色主色调", hex: page.darkBackground ?? theme.dark.background) { hex in
                    setColor(page: { $0.darkBackground = hex }, global: { $0.dark.background = hex })
                }
                AppearanceColorRow(title: "深色辅色调", hex: page.darkBackgroundEnd ?? theme.dark.backgroundEnd) { hex in
                    setColor(page: { $0.darkBackgroundEnd = hex }, global: { $0.dark.backgroundEnd = hex })
                }
            }
            AppearanceGroup {
                AppearanceImageRow(title: "亮色背景图", imageID: scope == .global ? model.settings.pageBackgroundImage : page.lightImage) { id in
                    setImage(id, dark: false)
                }
                AppearanceImageRow(title: "深色背景图", imageID: scope == .global ? model.settings.darkPageBackgroundImage : page.darkImage) { id in
                    setImage(id, dark: true)
                }
                if model.settings.hasPageBackground(scope: scope) {
                    AppearanceSliderRow(title: "不透明度", value: Binding(
                        get: { model.settings.backgroundImageOpacity },
                        set: { value in model.custom { $0.backgroundImageOpacity = value } }
                    ), range: 0...1, format: AppearanceSliderRow.percent)
                    // v0.66.0：背景图太花时，模糊或淡化比调高卡片不透明度更有效，透明 0% 也看得清
                    AppearanceSliderRow(title: "模糊", value: Binding(
                        get: { model.settings.backgroundImageBlur },
                        set: { value in model.custom { $0.backgroundImageBlur = value } }
                    ), range: 0...1, format: AppearanceSliderRow.percent)
                    AppearanceSliderRow(title: "淡化", value: Binding(
                        get: { model.settings.backgroundImageDim },
                        set: { value in model.custom { $0.backgroundImageDim = value } }
                    ), range: ThemeCustomization.backgroundDimRange, format: AppearanceSliderRow.percent)
                    Text("背景图太花、文字看不清时，调高模糊或淡化（淡化是在图上盖一层主题底色）。所有页面共用这三项。")
                        .font(.themed(.footnote)).foregroundStyle(.secondary).padding(.horizontal, 6)
                    if let imageID = model.settings.pageBackgroundImage(dark: scheme == .dark, scope: scope),
                       let image = ThemeAssetStore.shared.image(for: imageID) {
                        Button { applyPalette(from: image, imageID: imageID) } label: {
                            AppearanceRowLabel(title: "从背景图取色", icon: "eyedropper")
                        }
                        .buttonStyle(.plain)
                    }
                }
                if model.settings.paletteSnapshot != nil {
                    Button {
                        model.edit { _ = $0.restorePaletteBeforePicking() }
                        model.message = "已恢复取色前的配色"
                    } label: {
                        AppearanceRowLabel(title: "恢复取色前的配色", icon: "arrow.uturn.backward")
                    }
                    .buttonStyle(.plain)
                    Text("配色是从背景图取的。移除或换掉这张背景图时，会自动恢复取色前的配色。")
                        .font(.themed(.footnote)).foregroundStyle(.secondary).padding(.horizontal, 6)
                }
                if scope != .global, !page.isEmpty {
                    Button {
                        model.edit { theme in
                            var pages = theme.customization.pageBackgrounds ?? [:]
                            pages[scope.rawValue] = nil
                            theme.customization.pageBackgrounds = pages.isEmpty ? nil : pages
                            if theme.paletteImageRemoved { _ = theme.restorePaletteBeforePicking() }
                        }
                    } label: {
                        AppearanceRowLabel(title: "恢复为全局默认", icon: "arrow.uturn.backward")
                    }
                    .buttonStyle(.plain)
                }
            }
            preview
        }
    }

    private var preview: some View {
        ZStack {
            AppThemeCanvas()
                .environment(\.themePageScope, scope)
            VStack(spacing: 5) {
                Text("背景预览").font(.themed(.headline)).foregroundStyle(.primary)
                Text("\(scope.title) · \(scheme == .dark ? "深色模式" : "亮色模式")")
                    .font(.themed(.subheadline)).foregroundStyle(.secondary)
                Text("弱文字样例").font(.themed(.caption)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .glassPanel(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .frame(height: 220)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.secondary.opacity(0.25), lineWidth: 0.5))
    }

    private func setColor(page change: @escaping (inout ThemePageBackground) -> Void, global: @escaping (inout AppTheme) -> Void) {
        if scope == .global {
            model.edit { theme in
                global(&theme)
                theme.backgroundStyle = theme.light.background != theme.light.backgroundEnd
                    || theme.dark.background != theme.dark.backgroundEnd ? .gradient : .solid
            }
        } else {
            editPage(change)
        }
    }

    /// 从背景图取色（v0.66.0）：平均色生成亮 / 深色底色，最鲜艳的颜色作强调色，并保证和底色的对比度；
    /// 文字颜色改回自动（按新底色自动选黑 / 白），卡片色不动
    private func applyPalette(from image: UIImage, imageID: String) {
        guard let picked = AppThemeColor.extract(from: image) else {
            model.message = "这张图取不到颜色"
            return
        }
        model.edit { theme in
            theme.rememberPaletteBeforePicking(imageID: imageID)
            let lightBackground = AppThemeColor.mix(picked.average, "FFFFFF", fraction: 0.72)
            let lightBackgroundEnd = AppThemeColor.mix(picked.average, "FFFFFF", fraction: 0.86)
            let darkBackground = AppThemeColor.mix(picked.average, "000000", fraction: 0.82)
            let darkBackgroundEnd = AppThemeColor.mix(picked.average, "000000", fraction: 0.9)
            var lightAccent = picked.accent
            var steps = 0
            while AppThemeColor.contrast(lightAccent, lightBackground) < 3, steps < 8 {
                lightAccent = AppThemeColor.mix(lightAccent, "000000", fraction: 0.15)
                steps += 1
            }
            var darkAccent = picked.accent
            steps = 0
            while AppThemeColor.contrast(darkAccent, darkBackground) < 3, steps < 8 {
                darkAccent = AppThemeColor.mix(darkAccent, "FFFFFF", fraction: 0.15)
                steps += 1
            }
            theme.light.background = lightBackground
            theme.light.backgroundEnd = lightBackgroundEnd
            theme.light.accent = lightAccent
            theme.dark.background = darkBackground
            theme.dark.backgroundEnd = darkBackgroundEnd
            theme.dark.accent = darkAccent
            for dark in [false, true] {
                if dark {
                    theme.dark.primaryText = nil; theme.dark.secondaryText = nil; theme.dark.tertiaryText = nil
                } else {
                    theme.light.primaryText = nil; theme.light.secondaryText = nil; theme.light.tertiaryText = nil
                }
            }
            theme.backgroundStyle = .gradient
        }
        model.message = "已从背景图取色。移除这张背景图会自动恢复原来的配色"
    }

    private func setImage(_ id: String?, dark: Bool) {
        if scope == .global {
            model.custom { if dark { $0.darkPageBackgroundImage = id } else { $0.pageBackgroundImage = id } }
        } else {
            editPage { if dark { $0.darkImage = id } else { $0.lightImage = id } }
        }
        // v0.66.1：取色用的背景图移除 / 换掉后，配色自动恢复（和上面的改动算同一步撤销）
        var restored = false
        model.edit { theme in
            if theme.paletteImageRemoved { restored = theme.restorePaletteBeforePicking() }
        }
        if restored { model.message = "取色用的背景图已移除，配色恢复为取色前" }
    }

    private func editPage(_ change: @escaping (inout ThemePageBackground) -> Void) {
        let key = scope.rawValue
        model.custom { custom in
            var pages = custom.pageBackgrounds ?? [:]
            var value = pages[key] ?? ThemePageBackground()
            change(&value)
            pages[key] = value.isEmpty ? nil : value
            custom.pageBackgrounds = pages.isEmpty ? nil : pages
        }
    }
}

// MARK: - 界面效果

/// v0.64.2：原来是「透明模式」「毛玻璃」两个互斥开关（开一个会关掉另一个），改成三选一（系统 / 毛玻璃 / 透明）；
/// 顶上实时预览（卡片 + 弹出菜单压在彩色封面上）；每种样式一句说明；滑杆范围按样式收窄：
/// 透明最低 10%（0% 时卡片只剩光晕，字压在背景图上看不清），毛玻璃最多 80%（再高就是实色，看不出毛玻璃）；
/// 光晕只对透明有效，只在透明时显示；写明作用到哪些界面、哪些故意不跟随
struct AppearanceEffectPage: View {
    @ObservedObject private var model = AppearanceLiveModel.shared

    private var effect: ThemeInterfaceEffect { model.settings.effect }

    var body: some View {
        AppearancePage(title: "界面效果") {
            AppearanceGroup("预览") { AppearanceEffectPreview() }
            AppearanceGroup("样式") {
                styleCard
                opacityRow
                if model.settings.customCard {
                    AppearanceTextCard(text: "已开启「卡片背景」：卡片和弹出菜单按卡片背景绘制，这里的样式暂不生效。", icon: "info.circle")
                }
            }
            if effect == .transparent { glowGroup }
            AppearanceGroup("作用范围") {
                AppearanceToggleRow(title: "阅读半屏卡片跟随外观", isOn: Binding(
                    get: { model.settings.readerPanelFollowsTheme },
                    set: { on in model.custom { $0.readerPanelFollowsTheme = on } }
                ))
                AppearanceToggleRow(title: "进度条跟随外观", isOn: Binding(
                    get: { model.settings.progressBarFollowsTheme },
                    set: { on in model.custom { $0.progressBarFollowsTheme = on } }
                ))
                Text(Self.coverageNote)
                    .font(.themed(.footnote)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
            }
        }
    }

    private static let coverageNote = "跟随：书架、笔记、统计、我的里的卡片和设置卡片，顶栏圆按钮，长按卡片和选项卡片，批量操作栏，底部继续阅读栏。\n不跟随：系统绘制的部分——标签栏和底部搜索按钮、从底部弹出的页面、右上角「…」「+」等系统菜单；编辑预览区和拖动滑杆时的小浮窗（要保证看得清）。阅读页里的浮层由上面的开关决定，正文永远不受影响。"

    private var styleCard: some View {
        AppearanceCard {
            VStack(alignment: .leading, spacing: 10) {
                GlassSegmented(options: [(value: ThemeInterfaceEffect.system, title: "系统"),
                                         (value: ThemeInterfaceEffect.frosted, title: "毛玻璃"),
                                         (value: ThemeInterfaceEffect.transparent, title: "透明")],
                               selection: Binding(get: { effect }, set: { select($0) }))
                Text(Self.description(effect))
                    .font(.themed(.footnote)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 3)
        }
    }

    @ViewBuilder
    private var opacityRow: some View {
        switch effect {
        case .frosted:
            AppearanceCard {
                ValueSlider(title: "卡片色浓度", value: Binding(
                    get: { model.settings.effectiveFrostedOpacity },
                    set: { value in model.custom { $0.frostedOpacity = value } }
                ), range: ThemeCustomization.frostedOpacityRange, step: 0.01, format: ValueSlider.percent, unit: "%",
                note: "0% 是纯磨砂（一层白雾），越高白雾越淡、主题卡片色越浓，100% 是卡片色实底。", inputScale: 100, defaultValue: 0.1)
            }
        case .transparent:
            AppearanceCard {
                ValueSlider(title: "不透明度", value: Binding(
                    get: { model.settings.effectiveTransparentOpacity },
                    set: { value in model.custom { $0.transparentOpacity = value } }
                ), range: ThemeCustomization.transparentOpacityRange, step: 0.01, format: ValueSlider.percent, unit: "%",
                note: "0% 时卡片什么都不画，完全贴合背景图；弹出菜单和阅读页面板同样是纯色，至少 88% 不透明。", inputScale: 100, defaultValue: 0.3)
            }
        case .system:
            EmptyView()
        }
    }

    private var glowGroup: some View {
        AppearanceGroup {
            AppearanceSliderRow(title: "光晕强度", value: Binding(
                get: { model.settings.glowIntensity },
                set: { value in model.custom { $0.glowIntensity = value } }
            ), range: 0...1, format: AppearanceSliderRow.percent)
            // v0.66.0：光晕颜色可选，默认跟随强调色
            AppearanceColorRow(title: "光晕颜色", hex: model.settings.glowColor ?? model.draft.light.accent) { hex in
                model.custom { $0.glowColor = hex }
            }
            if model.settings.glowColor != nil {
                Button { model.custom { $0.glowColor = nil } } label: {
                    AppearanceRowLabel(title: "光晕跟随强调色", icon: "arrow.uturn.backward")
                }
                .buttonStyle(.plain)
            }
            Text("透明模式下，卡片边缘和背景图后面的柔光（只在卡片底下，不会让文字发虚）。")
                .font(.themed(.footnote)).foregroundStyle(.secondary).padding(.horizontal, 6)
        }
    }

    private func select(_ value: ThemeInterfaceEffect) {
        model.custom { custom in
            custom.effect = value
            // 以前的默认是 0%（卡片几乎看不见）：第一次选透明时给一个看得清的起点
            if value == .transparent, custom.transparentOpacity < ThemeCustomization.transparentOpacityRange.lowerBound {
                custom.transparentOpacity = 0.3
            }
        }
    }

    private static func description(_ effect: ThemeInterfaceEffect) -> String {
        switch effect {
        case .system:
            return "系统：iOS 26 的液态玻璃，淡淡染一层主题底色，按下不会变透明；弹出菜单、长按卡片、半屏弹窗也是同样的玻璃，阅读页面板下面垫薄模糊，正文不会透上来（更早的系统是系统模糊材质）。"
        case .frosted:
            return "毛玻璃：真正的背景模糊 + 一层白雾 + 亮边，背景图在后面是糊的。卡片色浓度越高，白雾越淡、主题色越浓。弹出菜单和面板也是同样的磨砂。"
        case .transparent:
            return "透明：只铺一层主题卡片色，不模糊、没有玻璃、没有描边，0% 时卡片完全贴合背景图。弹出菜单和面板同样是纯色，只是更不透明，保证看得清。"
        }
    }
}

/// 界面效果的实时预览：彩色「封面」上压一张卡片和一张弹出菜单，和书架上真实的样子一样绘制
struct AppearanceEffectPreview: View {
    private static let covers: [Color] = [
        .accentColor,
        Color(red: 0.86, green: 0.56, blue: 0.36),
        Color(red: 0.33, green: 0.58, blue: 0.64),
        Color(red: 0.74, green: 0.44, blue: 0.54)
    ]

    var body: some View {
        ZStack(alignment: .topLeading) {
            AppThemeCanvas()
            HStack(spacing: 10) {
                ForEach(Self.covers.indices, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Self.covers[index])
                        .frame(width: 54, height: 80)
                }
            }
            .padding(.leading, 14)
            .padding(.top, 14)
            // 卡片背后压一段字（v0.64.3）：系统玻璃下看得清、毛玻璃下糊成一片，三种效果的区别一眼能看出来
            Text("枕上诗书闲处好，门前风景雨来佳。")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.primary.opacity(0.75))
                .padding(.leading, 18)
                .padding(.top, 104)
            sampleCard
                .padding(.leading, 26)
                .padding(.top, 64)
            sampleMenu
                .padding(.top, 18)
                .padding(.trailing, 14)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: 168)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("界面效果预览")
    }

    private var sampleCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("卡片").font(.themed(.subheadline).weight(.semibold)).foregroundStyle(.primary)
            Text("压在封面上的文字").font(.themed(.caption)).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(width: 170, alignment: .leading)
        .glassPanel(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var sampleMenu: some View {
        VStack(alignment: .leading, spacing: 0) {
            menuRow("置顶", icon: "pin")
            menuRow("分组", icon: "folder")
        }
        .padding(.vertical, 4)
        .frame(width: 120)
        .popoverCardChrome()
    }

    private func menuRow(_ title: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 13)).frame(width: 18)
            Text(title).font(.themed(.subheadline))
            Spacer(minLength: 0)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

// MARK: - 卡片背景

struct AppearanceCardPage: View {
    @ObservedObject private var model = AppearanceLiveModel.shared
    @State private var dark = false

    private var swatch: AppThemeSwatches { dark ? model.draft.dark : model.draft.light }
    private var imageID: String? { dark ? model.settings.darkCardImage : model.settings.cardImage }

    var body: some View {
        AppearancePage(title: "卡片背景") {
            AppearanceGroup {
                AppearanceToggleRow(title: "启用卡片背景", isOn: Binding(
                    get: { model.settings.customCard },
                    set: { on in model.custom { $0.customCard = on } }
                ))
            }
            AppearanceGroup {
                AppearanceSegmentedCard(options: [(false, "浅色模式"), (true, "深色模式")], selection: $dark)
            }
            AppearanceGroup {
                AppearanceColorRow(title: "背景颜色", hex: swatch.surface) { hex in editSwatch { $0.surface = hex } }
                AppearanceSliderRow(title: "背景透明度", value: Binding(
                    get: { model.settings.cardOpacity },
                    set: { value in model.custom { $0.cardOpacity = value } }
                ), range: 0...1, format: AppearanceSliderRow.percent)
                AppearanceColorRow(title: "边框颜色", hex: swatch.border ?? AppThemeColor.mix(swatch.surface, "000000", fraction: 0.2)) { hex in
                    editSwatch { $0.border = hex }
                }
                AppearanceSliderRow(title: "边框透明度", value: Binding(
                    get: { model.settings.cardBorderOpacity },
                    set: { value in model.custom { $0.cardBorderOpacity = value } }
                ), range: 0...1, format: AppearanceSliderRow.percent)
                AppearanceSliderRow(title: "边框大小", value: Binding(
                    get: { model.settings.cardBorderWidth },
                    set: { value in model.custom { $0.cardBorderWidth = (value * 10).rounded() / 10 } }
                ), range: 0...4, step: 0.1, format: .decimal(1, "pt"))
                AppearanceSliderRow(title: "卡片圆角", value: Binding(
                    get: { swatch.cardRadius ?? 14 },
                    set: { value in editSwatch { $0.cardRadius = value.rounded() } }
                ), range: AppTheme.cardRadiusRange, step: 1, format: AppearanceSliderRow.points)
            }
            AppearanceGroup {
                AppearanceCard {
                    HStack(spacing: 12) {
                        if let image = ThemeAssetStore.shared.image(for: imageID) {
                            Image(uiImage: image).resizable().scaledToFill()
                                .frame(width: 34, height: 34)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        } else {
                            Image(systemName: "photo").font(.system(size: 20)).foregroundStyle(.tint).frame(width: 34)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(dark ? "深色模式" : "浅色模式").foregroundStyle(.primary)
                            Text(imageID == nil ? "未设置" : "已设置").font(.themed(.footnote)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                }
                AppearanceCard {
                    AppearanceImageButton(title: imageID == nil ? "导入图片" : "更换图片", imageID: imageID) { id in
                        let isDark = dark
                        model.custom { if isDark { $0.darkCardImage = id } else { $0.cardImage = id } }
                    }
                }
                if imageID != nil {
                    AppearancePickerRow(title: "显示方式", options: ThemeCardImageMode.allCases.map { ($0, $0.title) },
                                        selection: Binding(
                                            get: { model.settings.cardImageMode },
                                            set: { value in model.custom { $0.cardImageMode = value } }
                                        ))
                } else {
                    AppearanceTextCard(text: "先导入图片后可以设置显示方式", icon: "photo.on.rectangle")
                }
            }
            AppearanceGroup {
                VStack(alignment: .leading, spacing: 10) {
                    Text("卡片预览").font(.themed(.footnote)).foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.accentColor.opacity(0.85))
                            .frame(width: 44, height: 60)
                            .overlay(Image(systemName: "book.closed.fill").foregroundStyle(.white))
                        VStack(alignment: .leading, spacing: 5) {
                            Text("书架列表卡片").font(.themed(.subheadline).weight(.semibold)).foregroundStyle(.primary)
                            Text("最近阅读 · 第十二章 夜雨").font(.themed(.caption)).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .glassPanel(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .padding(14)
                .glassPanel(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    private func editSwatch(_ change: @escaping (inout AppThemeSwatches) -> Void) {
        let isDark = dark
        model.edit { theme in
            if isDark { change(&theme.dark) } else { change(&theme.light) }
        }
    }
}
