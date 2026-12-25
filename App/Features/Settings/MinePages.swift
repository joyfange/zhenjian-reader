import SwiftUI
import SwiftData
import AVFoundation

// 「我的」里的二级页面（参照 主流阅读软件 / 主流阅读软件 的设置分区，代码自写）：
// 单选列表、字体管理、朗读设置、TXT 目录规则、存储空间、其他设置、隐私说明

// MARK: - 通用：玻璃分组

struct MinePageSection<Content: View>: View {
    let title: String?
    var footer: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.themed(.footnote).weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 6)
            }
            // 每一项一条独立的玻璃长条（MinePageDivider 表示换下一条）
            CardStack(minHeight: 52) { content }
            if let footer {
                Text(footer)
                    .font(.themed(.caption))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            }
        }
    }
}

/// 分组里「换下一条长条」的标记（不画分隔线）
struct MinePageDivider: View {
    var body: some View { CardBreak() }
}

/// 页面骨架：滚动 + 统一边距 + 行内标题。
/// pinned：钉在顶部、不随页面滚走的预览（v0.60.8：页眉页脚、标题样式等「边调边看」的页面）
struct MinePage<Content: View, Pinned: View>: View {
    let title: String
    private let pinned: Pinned
    private let hasPinned: Bool
    private let content: Content

    init(title: String, @ViewBuilder content: () -> Content) where Pinned == EmptyView {
        self.title = title
        self.pinned = EmptyView()
        self.hasPinned = false
        self.content = content()
    }

    init(title: String, @ViewBuilder pinned: () -> Pinned, @ViewBuilder content: () -> Content) {
        self.title = title
        self.pinned = pinned()
        self.hasPinned = true
        self.content = content()
    }

    var body: some View {
        page
            .themePage(.settings)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .hidesRootTabBar()
    }

    @ViewBuilder
    private var page: some View {
        if hasPinned {
            // 有钉住的预览时：预览在上、列表在下（v0.60.9）。以前预览放在滚动视图的顶部安全区里，
            // 列表会从预览后面滚过去，透过预览四周的空隙和半透明底看到一层层文字，像重影；现在列表在预览下沿被裁掉
            VStack(spacing: 0) {
                pinned
                scroll
            }
        } else {
            scroll
        }
    }

    private var scroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) { content }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 100)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
        }
        .scrollContentBackground(.hidden)
    }
}

/// 钉住的预览浮窗（通用版，样子和标题编辑器的预览浮窗一致）：标题行可收起 / 展开（按页面分别记住），
/// 键盘弹出时暂时收起。内容由页面自己给（要按真实参数画）。
///
/// v0.60.9 收起 / 展开重写：以前展开时内容从上方「滑进来」（move(edge: .top)），又没有裁切，
/// 滑动中的内容压在「预览」标题行和页面标题上面，和淡入淡出叠在一起像残影；收起时也一样。
/// 现在内容一直留在原位，只把卡片的高度在 0 和内容高度之间做动画，卡片外的部分裁掉，同时淡入淡出——
/// 内容不移动、不重建（标题样式的预览图也不用重画）。
/// 拖滑杆时（SliderDragState）卡片高度锁住：内容变高变矮时按比例缩放，不会把下面的列表顶得上下跳
struct PinnedPreviewDock<Content: View>: View {
    let title: String
    /// 记住收起状态用的键
    let storageKey: String
    let content: Content
    @AppStorage private var collapsed: Bool
    @State private var keyboardShown = false
    /// 内容的自然高度
    @State private var contentHeight: CGFloat = 0
    /// 拖滑杆时锁住的高度
    @State private var lockedHeight: CGFloat?
    @ObservedObject private var drag = SliderDragState.shared

    init(title: String = "预览", storageKey: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.storageKey = storageKey
        self.content = content()
        _collapsed = AppStorage(wrappedValue: false, storageKey)
    }

    private var isCollapsed: Bool { collapsed || keyboardShown }

    /// 内容区在排版里占的高度：收起 0；拖动中锁住；其余跟内容走
    private var shownHeight: CGFloat? {
        if isCollapsed { return 0 }
        return lockedHeight
    }

    /// 拖动中内容比锁住的高度高时，按比例缩小到放得下
    private var fitScale: CGFloat {
        guard let lockedHeight, contentHeight > lockedHeight, contentHeight > 0 else { return 1 }
        return max(lockedHeight / contentHeight, 0.3)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.25)) {
                    if keyboardShown {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        collapsed = false
                    } else {
                        collapsed.toggle()
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "eye").font(.footnote)
                    Text(title).font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up")
                        .font(.caption.weight(.bold))
                        .rotationEffect(.degrees(isCollapsed ? 180 : 0))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isCollapsed ? "展开\(title)" : "收起\(title)")
            content
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
                .fixedSize(horizontal: false, vertical: true)
                .background {
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { contentHeight = proxy.size.height }
                            .onChange(of: proxy.size.height) { _, newValue in contentHeight = newValue }
                    }
                }
                .scaleEffect(fitScale, anchor: .top)
                .frame(height: shownHeight, alignment: .top)
                .clipped()
                .opacity(isCollapsed ? 0 : 1)
                .allowsHitTesting(!isCollapsed)
                .accessibilityHidden(isCollapsed)
        }
        // 卡片外的部分一律裁掉：动画中途内容也不会画到标题行、页面标题上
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
        .frame(maxWidth: .infinity)
        .onChange(of: drag.isDragging) { _, dragging in
            if dragging {
                if !isCollapsed, contentHeight > 0 { lockedHeight = contentHeight }
            } else if lockedHeight != nil {
                withAnimation(.easeOut(duration: 0.2)) { lockedHeight = nil }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            withAnimation(.easeOut(duration: 0.2)) { keyboardShown = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.easeOut(duration: 0.2)) { keyboardShown = false }
        }
    }
}

// MARK: - 单选列表（界面外观、繁简转换、启动页面）

struct OptionListPage<Value: Hashable>: View {
    let title: String
    let options: [(value: Value, title: String, detail: String?)]
    @Binding var selection: Value
    var footer: String? = nil

    var body: some View {
        MinePage(title: title) {
            MinePageSection(title: nil, footer: footer) {
                ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                    if index > 0 { MinePageDivider() }
                    Button {
                        selection = option.value
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.title).foregroundStyle(.primary)
                                if let detail = option.detail {
                                    Text(detail).font(.themed(.caption)).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            RadioMark(selected: selection == option.value)
                        }
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - 字体管理

/// 字体管理（参照 主流阅读软件：书籍字体 + 界面字体；结合 主流阅读软件：一次导入多个、预览、正在使用的字体删除后回到系统默认）
/// 导入的字体文件放在同一个字体库里，书籍正文和应用界面都能用。
struct FontManagerView: View {
    enum Part: String, CaseIterable, Identifiable {
        case book, interface
        var id: String { rawValue }
        var title: String { self == .book ? "书籍字体" : "界面字体" }
    }

    /// 系统自带、可以直接用的字体（设备上没有的不显示）
    struct Preset: Identifiable {
        let id: String
        let name: String
        let latinOnly: Bool
    }

    static let presetCandidates: [Preset] = [
        Preset(id: "PingFangSC-Regular", name: "苹方", latinOnly: false),
        Preset(id: "STSongti-SC-Regular", name: "宋体", latinOnly: false),
        Preset(id: "STKaitiSC-Regular", name: "楷体", latinOnly: false),
        Preset(id: "STHeitiSC-Light", name: "黑体", latinOnly: false),
        Preset(id: "Georgia", name: "Georgia", latinOnly: true),
        Preset(id: "Palatino-Roman", name: "Palatino", latinOnly: true),
        Preset(id: "TimesNewRomanPSMT", name: "Times New Roman", latinOnly: true),
        Preset(id: "Baskerville", name: "Baskerville", latinOnly: true),
        Preset(id: "AvenirNext-Regular", name: "Avenir Next", latinOnly: true)
    ]

    static let hiddenPresetsKey = "font.hiddenPresets"

    @ObservedObject var settings: ReaderSettings
    @ObservedObject private var appearance = AppearanceLiveModel.shared
    @AppStorage(FontManagerView.hiddenPresetsKey) private var hiddenPresetsRaw = ""
    @State private var part: Part = .book
    @State private var fonts: [ImportedFont] = []
    @State private var pendingDelete: ImportedFont?
    @State private var message: String?
    @State private var isSelecting = false
    /// 多选：预设字体和导入字体的 PostScript 名
    @State private var selection = Set<String>()
    @State private var confirmBatchDelete = false

    private var selectedFonts: [ImportedFont] { fonts.filter { selection.contains($0.postScriptName) } }
    private var selectedPresets: [Preset] { presets.filter { selection.contains($0.id) } }

    private var hiddenPresets: Set<String> { Set(hiddenPresetsRaw.split(separator: ",").map(String.init)) }
    private var presets: [Preset] {
        Self.presetCandidates.filter { UIFont(name: $0.id, size: 12) != nil && !hiddenPresets.contains($0.id) }
    }

    /// 界面字体：外观主题里的字体（与「外观主题 › 颜色与字体」是同一个设置）
    private var interfaceFont: String? {
        appearance.draft.customization.fontPostScriptName.flatMap { $0.isEmpty ? nil : $0 }
    }

    private var currentName: String {
        let name: String?
        if part == .book {
            if let custom = settings.customFontName { name = custom } else { return settings.fontDesign == .system ? "系统默认" : settings.fontDesign.name }
        } else {
            name = interfaceFont
        }
        guard let name else { return "系统默认" }
        return Self.presetCandidates.first { $0.id == name }?.name
            ?? fonts.first { $0.postScriptName == name }?.displayName ?? name
    }

    private var currentPostScript: String? { part == .book ? settings.customFontName : interfaceFont }

    var body: some View {
        MinePage(title: "字体管理") {
            GlassSegmented(options: Part.allCases.map { (value: $0, title: $0.title) }, selection: $part,
                           icons: ["book", "rectangle.3.group"])

            if !isSelecting { previewCard }

            MinePageSection(title: part == .book ? "阅读正文使用的字体" : "应用界面使用的字体",
                            footer: part == .book
                            ? "用于 TXT 正文；EPUB 在关闭「使用书内样式」后也会使用。"
                            : "书架、笔记、统计、我的等页面的文字都用这个字体，大小仍随系统字号缩放；回到主页面切换一次标签后生效。") {
                if isSelecting {
                    Text("系统默认、衬线、圆体不能隐藏或删除")
                        .font(.themed(.caption))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                } else if part == .book {
                    optionRow("系统默认", detail: "系统内置", fontName: nil,
                              selected: settings.customFontName == nil && settings.fontDesign == .system) {
                        settings.customFontName = nil
                        settings.fontDesign = .system
                    }
                    MinePageDivider()
                    optionRow("衬线", detail: "系统内置", fontName: nil, design: .serif,
                              selected: settings.customFontName == nil && settings.fontDesign == .serif) {
                        settings.customFontName = nil
                        settings.fontDesign = .serif
                    }
                    MinePageDivider()
                    optionRow("圆体", detail: "系统内置", fontName: nil, design: .rounded,
                              selected: settings.customFontName == nil && settings.fontDesign == .rounded) {
                        settings.customFontName = nil
                        settings.fontDesign = .rounded
                    }
                } else {
                    optionRow("系统默认", detail: "跟随系统", fontName: nil, selected: interfaceFont == nil) {
                        setInterfaceFont(nil)
                    }
                }
                ForEach(presets) { preset in
                    MinePageDivider()
                    SelectableRow(id: preset.id, isSelecting: isSelecting, selection: $selection) {
                        optionRow(preset.name, detail: preset.latinOnly ? "系统内置 · 仅英文和数字生效" : "系统内置",
                                  fontName: preset.id, selected: currentPostScript == preset.id) {
                            select(preset.id)
                        }
                    }
                }
                ForEach(fonts) { font in
                    MinePageDivider()
                    SelectableRow(id: font.postScriptName, isSelecting: isSelecting, selection: $selection) {
                        optionRow(font.displayName, detail: "已导入 · \(font.fileName)", fontName: font.postScriptName,
                                  selected: currentPostScript == font.postScriptName) {
                            select(font.postScriptName)
                        }
                    }
                }
            }

            if !hiddenPresets.isEmpty, !isSelecting {
                MinePageSection(title: "已隐藏的预设字体", footer: "点「显示」放回上面的列表。") {
                    let hidden = Self.presetCandidates.filter { hiddenPresets.contains($0.id) }
                    ForEach(Array(hidden.enumerated()), id: \.element.id) { index, preset in
                        if index > 0 { MinePageDivider() }
                        HStack {
                            Text(preset.name).foregroundStyle(.secondary)
                            Spacer()
                            Button("显示") { showPresets([preset.id]) }
                        }
                        .frame(minHeight: 46)
                    }
                    MinePageDivider()
                    Button { hiddenPresetsRaw = "" } label: {
                        Label("全部显示（\(hidden.count) 个）", systemImage: "eye")
                            .foregroundStyle(Color.accentColor)
                            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            if !isSelecting {
                Text("点右上角 + 导入字体（TTF、OTF、TTC，可以一次选多个），字体文件只保存在本机，书籍字体和界面字体共用；点「选择」可以多选隐藏预设字体、删除导入的字体。")
                    .font(.themed(.caption))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                SelectModeButton(isSelecting: $isSelecting, disabled: presets.isEmpty && fonts.isEmpty) { selection.removeAll() }
            }
            if !isSelecting {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { importFonts() } label: {
                        Image(systemName: "plus").font(.system(size: 17, weight: .semibold)).frame(width: 34, height: 34)
                    }
                    .accessibilityLabel("导入字体")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isSelecting {
                BatchSelectionBar(selection: $selection, all: presets.map(\.id) + fonts.map(\.postScriptName), unit: "个",
                                  hint: "选择预设字体或导入的字体", actions: [
                    BatchAction(title: "隐藏预设", icon: "eye.slash") {
                        let ids = selectedPresets.map(\.id)
                        if ids.isEmpty { message = "选中的里面没有预设字体" } else { hidePresets(ids) }
                        selection.subtract(ids)
                    },
                    BatchAction(title: "删除导入", icon: "trash", destructive: true) {
                        if selectedFonts.isEmpty { message = "选中的里面没有导入的字体" } else { confirmBatchDelete = true }
                    }
                ])
            }
        }
        .confirmationDialog("删除选中的 \(Set(selectedFonts.map(\.fileName)).count) 个字体文件？", isPresented: $confirmBatchDelete,
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                for font in selectedFonts { delete(font) }
                selection.removeAll()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("同一个文件里的字体会一起删除；书籍和界面里正在使用的会恢复为系统默认。")
        }
        .onAppear { fonts = FontStore.list() }
        .confirmationDialog("删除字体「\(pendingDelete?.displayName ?? "")」？",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let font = pendingDelete { delete(font) }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("书籍和界面里正在使用这个字体时会恢复为系统默认。")
        }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    // MARK: 预览

    private var previewCard: some View {
        let size = part == .book ? CGFloat(settings.fontSize) : 17
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(part == .book ? "当前书籍字体" : "当前界面字体")
                    .font(.themed(.footnote))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(currentName).font(.themed(.footnote).weight(.semibold))
            }
            Text("天朗气清，惠风和畅。仰观宇宙之大，俯察品类之盛。")
                .font(previewFont(currentPostScript, design: part == .book && settings.customFontName == nil ? settings.fontDesign : .system, size: size))
                .lineSpacing(4)
            Text("永和九年，岁在癸丑 Aa 123")
                .font(previewFont(currentPostScript, design: part == .book && settings.customFontName == nil ? settings.fontDesign : .system, size: size * 0.8))
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func previewFont(_ name: String?, design: ReaderFontDesign = .system, size: CGFloat) -> Font {
        if let name, UIFont(name: name, size: size) != nil { return .custom(name, fixedSize: size) }
        switch design {
        case .system: return .system(size: size)
        case .serif: return .system(size: size, design: .serif)
        case .rounded: return .system(size: size, design: .rounded)
        }
    }

    // MARK: 行

    private func optionRow(_ title: String, detail: String?, fontName: String?, design: ReaderFontDesign = .system,
                           selected: Bool, menu: [PopoverMenuItem] = [], action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Button(action: action) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).foregroundStyle(.primary)
                        Text("枕上诗书闲处好 Aa")
                            .font(previewFont(fontName, design: design, size: 15))
                            .foregroundStyle(.secondary)
                        if let detail {
                            Text(detail).font(.themed(.caption2)).foregroundStyle(.tertiary)
                        }
                    }
                    Spacer()
                    RadioMark(selected: selected)
                }
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !menu.isEmpty {
                PopoverMenu(items: menu) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 40)
                        .contentShape(Rectangle())
                }
            }
        }
    }

    // MARK: 动作

    private func select(_ postScript: String) {
        if part == .book {
            settings.customFontName = postScript
        } else {
            setInterfaceFont(postScript)
        }
    }

    private func setInterfaceFont(_ name: String?) {
        appearance.custom { $0.fontPostScriptName = name }
        appearance.commit()
    }

    private func hidePresets(_ list: [String]) {
        var ids = hiddenPresets
        ids.formUnion(list)
        hiddenPresetsRaw = ids.sorted().joined(separator: ",")
        if let current = settings.customFontName, list.contains(current) { settings.customFontName = nil }
        if let current = interfaceFont, list.contains(current) { setInterfaceFont(nil) }
    }

    private func showPresets(_ list: [String]) {
        hiddenPresetsRaw = hiddenPresets.subtracting(list).sorted().joined(separator: ",")
    }

    private func importFonts() {
        DocumentPicker.shared.present(types: FontStore.fontTypes, allowsMultiple: true) { urls in
            guard !urls.isEmpty else { return }
            var installed: [ImportedFont] = []
            var failed = 0
            for url in urls {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                if let font = try? FontStore.importFont(from: url) { installed.append(font) } else { failed += 1 }
            }
            fonts = FontStore.list()
            if let first = installed.first, installed.count == 1, failed == 0 {
                select(first.postScriptName)
                message = "已导入「\(first.displayName)」并设为\(part.title)"
            } else if failed == 0 {
                message = "已导入 \(installed.count) 个字体"
            } else if installed.isEmpty {
                message = "无法识别这个字体文件"
            } else {
                message = "已导入 \(installed.count) 个字体，\(failed) 个文件无法识别"
            }
        }
    }

    private func delete(_ font: ImportedFont) {
        // 同一个文件里的字体会一起删掉；书籍或界面正在用的就退回系统字体
        let removed = Set(fonts.filter { $0.fileName == font.fileName }.map(\.postScriptName))
        if let current = settings.customFontName, removed.contains(current) { settings.customFontName = nil }
        if let current = interfaceFont, removed.contains(current) { setInterfaceFont(nil) }
        FontStore.delete(font)
        fonts = FontStore.list()
    }
}

// MARK: - 朗读设置

struct ReadAloudSettingsView: View {
    @ObservedObject var speech: ReadAloudController
    @ObservedObject private var sources = HTTPTTSStore.shared
    @ObservedObject private var cloud = CloudTTSStore.shared
    @ObservedObject private var ai = AIRoleStore.shared
    @State private var confirmReset = false
    @State private var cacheSize: Int?
    @State private var confirmClearCache = false

    private static let sleepOptions: [(value: Int, title: String, detail: String?)] = [
        (0, "不定时", nil), (-1, "读完本章停止", nil), (15, "15 分钟", nil), (30, "30 分钟", nil),
        (45, "45 分钟", nil), (60, "60 分钟", nil), (90, "90 分钟", nil)
    ]

    private var cloudSummary: String {
        var parts: [String] = []
        if cloud.hasAzureKey { parts.append("Azure") }
        if cloud.hasOpenAIKey { parts.append("语音接口") }
        return parts.isEmpty ? "未设置" : parts.joined(separator: "、")
    }

    var body: some View {
        MinePage(title: "朗读设置") {
            if let error = speech.onlineError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.themed(.footnote))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 6)
            }
            // 1. 默认怎么读
            MinePageSection(title: "默认朗读",
                            footer: "单本书可以在朗读面板的「本书语音」里单独指定语音。") {
                NavigationLink {
                    VoicePickerPage(title: "默认语音", noneTitle: "系统默认", selection: $speech.voiceID)
                } label: {
                    valueRow("默认语音", ReadAloudController.voiceTitle(speech.voiceID))
                }
                .buttonStyle(.plain)
                MinePageDivider()
                ValueSlider(title: "语速", value: $speech.speed, range: ReadAloudController.speedRange, step: 0.05,
                            format: ValueSlider.decimals(2), unit: "×",
                            note: "范围 0.5 - 5.0。系统语音最快 2×（iOS 限制），微软在线最快 3×，更快只对朗读源和云端语音有效")
                MinePageDivider()
                ValueSlider(title: "音调", value: $speech.pitch, range: 0.5...2.0, step: 0.05,
                            format: ValueSlider.decimals(2), note: "范围 0.5 - 2.0（0.5 低沉、1.0 正常、2.0 高亮）")
                MinePageDivider()
                Button {
                    speech.previewVoice()
                } label: {
                    HStack {
                        Label(speech.isActive ? "朗读中不能试听（先停止朗读）" : "试听", systemImage: "play.circle")
                            .foregroundStyle(speech.isActive ? Color.secondary : Color.accentColor)
                        Spacer()
                    }
                    .frame(minHeight: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(speech.isActive)
            }
            // 2. 声音从哪里来
            MinePageSection(title: "语音来源",
                            footer: "系统语音不用联网；微软在线语音免费、声音自然；朗读源使用通用格式，可以导入别人分享的；云端语音用你自己的密钥，能按语气朗读。在线语音某段失败时会自动改用系统语音继续读。") {
                NavigationLink { SystemVoicesPage(speech: speech) } label: {
                    valueRow("系统语音", "\(ReadAloudController.voiceOptions.count) 个")
                }
                .buttonStyle(.plain)
                MinePageDivider()
                NavigationLink { EdgeVoicesPage(speech: speech) } label: {
                    valueRow("微软在线语音", "免费")
                }
                .buttonStyle(.plain)
                MinePageDivider()
                NavigationLink { HTTPSourcesPage(speech: speech) } label: {
                    valueRow("朗读源", sources.sources.isEmpty ? "未添加" : "\(sources.sources.count) 个")
                }
                .buttonStyle(.plain)
                MinePageDivider()
                NavigationLink { CloudVoicesPage(speech: speech) } label: {
                    valueRow("云端语音", cloudSummary)
                }
                .buttonStyle(.plain)
            }
            // 3. 对白与角色
            MinePageSection(title: "对白与角色",
                            footer: "对白换声：引号里的对白换一种声音、音调来读。AI 多角色：用大模型判断每句对白是谁说的，按角色、性别、年龄和语气换声音。") {
                Toggle("对白换声朗读", isOn: $speech.dialogueEnabled).frame(minHeight: 50)
                if speech.dialogueEnabled {
                    MinePageDivider()
                    NavigationLink {
                        VoicePickerPage(title: "对白语音", noneTitle: "与旁白相同", selection: $speech.dialogueVoiceID)
                    } label: {
                        valueRow("对白语音", ReadAloudController.voiceTitle(speech.dialogueVoiceID, fallback: "与旁白相同"))
                    }
                    .buttonStyle(.plain)
                    MinePageDivider()
                    ValueSlider(title: "对白音调", value: $speech.dialoguePitch, range: 0.7...1.5, step: 0.05,
                                format: ValueSlider.decimals(2), note: "范围 0.7 - 1.5，和旁白拉开差别更容易分辨")
                }
                MinePageDivider()
                NavigationLink { AIRoleSettingsPage() } label: {
                    valueRow("AI 多角色朗读", ai.enabled ? "已开启" : "关闭")
                }
                .buttonStyle(.plain)
            }
            // 4. 怎么读
            MinePageSection(title: "朗读方式") {
                ValueSlider(title: "段间停顿", value: $speech.paragraphPause, range: 0...1.5, step: 0.05,
                            format: ValueSlider.decimals(2), unit: "秒", note: "范围 0 - 1.5 秒，每段读完后停顿的时间")
                MinePageDivider()
                Toggle("读完自动读下一章", isOn: $speech.continuesChapters).frame(minHeight: 50)
                MinePageDivider()
                Toggle("翻页跟随朗读", isOn: $speech.followsPage).frame(minHeight: 50)
                MinePageDivider()
                PopoverPickerRow(title: "耳机 / 锁屏上一首、下一首",
                                 options: [(value: false, title: "切换章节"), (value: true, title: "切换段落")],
                                 selection: $speech.remoteSkipsParagraph)
            }
            // 5. 在线朗读
            MinePageSection(title: "在线朗读",
                            footer: "在线语音会缓存在本机，重读同一段不再下载，超过 200 MB 时自动清理最久没用的。") {
                ValueSlider(title: "预下载段数", value: $speech.preloadCount, range: 1...10, unit: "段",
                            note: "范围 1 - 10，提前合成后面几段，减少段落之间的等待")
                MinePageDivider()
                ValueSlider(title: "同时合成", value: $speech.concurrency, range: 1...5, unit: "段",
                            note: "范围 1 - 5，一次并行请求几段，太多可能被限流")
                MinePageDivider()
                Button {
                    confirmClearCache = true
                } label: {
                    HStack {
                        Text("TTS 缓存").foregroundStyle(.primary)
                        Spacer()
                        Text(cacheSize.map { $0 > 0 ? ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) : "无缓存" } ?? "…")
                            .foregroundStyle(.secondary)
                        Text("清除").foregroundStyle((cacheSize ?? 0) > 0 ? Color.red : Color.secondary)
                    }
                    .frame(minHeight: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled((cacheSize ?? 0) == 0)
            }
            // 6. 读什么
            MinePageSection(title: "朗读过滤",
                            footer: "只影响朗读，不改变正文显示。开启「跳过推广语和网址」后会略过「请收藏本站」这类推广短句和网址；屏蔽词所在的句子朗读时直接略过；读音修正把读错的字词换成正确读法再读。") {
                Toggle("跳过推广语和网址", isOn: $speech.skipPromotions).frame(minHeight: 50)
                MinePageDivider()
                NavigationLink {
                    ReadAloudBlockWordsPage(speech: speech)
                } label: {
                    valueRow("朗读屏蔽词", speech.blockWords.isEmpty ? "未设置" : "\(speech.blockWords.count) 条")
                }
                .buttonStyle(.plain)
                MinePageDivider()
                NavigationLink {
                    ReadAloudPronunciationPage(speech: speech)
                } label: {
                    valueRow("读音修正", speech.pronunciations.isEmpty ? "未设置" : "\(speech.pronunciations.count) 条")
                }
                .buttonStyle(.plain)
            }
            // 7. 看起来
            MinePageSection(title: "朗读高亮", footer: "文字变色：正在读的段落改用高亮色文字；底色框：在正在读的段落下面铺一层浅浅的高亮色。翻页和滚动模式都一样。") {
                Toggle("朗读高亮", isOn: $speech.highlightEnabled).frame(minHeight: 50)
                if speech.highlightEnabled {
                    MinePageDivider()
                    PopoverPickerRow(title: "高亮样式",
                                     options: ReadAloudController.HighlightStyle.allCases.map { (value: $0, title: $0.title) },
                                     selection: $speech.highlightStyle)
                    MinePageDivider()
                    ColorPicker("浅色主题高亮色", selection: hexBinding(\.lightHighlightHex), supportsOpacity: false)
                        .frame(minHeight: 50)
                    MinePageDivider()
                    ColorPicker("深色主题高亮色", selection: hexBinding(\.darkHighlightHex), supportsOpacity: false)
                        .frame(minHeight: 50)
                }
            }
            // 8. 定时、屏幕与音频
            MinePageSection(title: "定时、屏幕与音频",
                            footer: "默认定时在每次开始朗读时自动开启，朗读面板的「定时停止」可以临时改。屏幕常亮只防止自动锁屏，按电源键锁屏后朗读在后台继续。开启「与其他应用同时播放」后朗读和音乐一起播放，关闭时朗读独占音频；来电时朗读总会暂停。") {
                PopoverPickerRow(title: "默认定时停止",
                                 options: Self.sleepOptions.map { (value: $0.value, title: $0.title) },
                                 selection: $speech.defaultSleep)
                MinePageDivider()
                Toggle("朗读时保持屏幕常亮", isOn: $speech.wakeLock).frame(minHeight: 50)
                MinePageDivider()
                Toggle("与其他应用同时播放", isOn: $speech.mixWithOthers).frame(minHeight: 50)
            }
            MinePageSection(title: nil) {
                Button(role: .destructive) { confirmReset = true } label: {
                    HStack {
                        Text("恢复默认设置").foregroundStyle(.red)
                        Spacer()
                    }
                    .frame(minHeight: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .task { await refreshCacheSize() }
        .onDisappear { speech.stopPreview() }
        .confirmationDialog("把朗读设置恢复为默认值？", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("恢复默认设置", role: .destructive) { speech.resetSettings() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("语音、语速、音调、对白、高亮、定时、音频和在线朗读设置恢复默认；朗读源、云端语音、AI 设置、屏蔽词和读音修正保留。")
        }
        .confirmationDialog("清除 TTS 缓存？", isPresented: $confirmClearCache, titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                TTSDiskCache.clear()
                OnlineAudioFetcher.clearMemory()
                cacheSize = 0
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("已下载的在线语音会被删除，再读时重新下载。")
        }
    }

    private func refreshCacheSize() async {
        cacheSize = await Task.detached(priority: .utility) { TTSDiskCache.size() }.value
    }

    private func hexBinding(_ keyPath: ReferenceWritableKeyPath<ReadAloudController, String>) -> Binding<Color> {
        Binding(
            get: { Color(uiColor: UIColor(readAloudHex: speech[keyPath: keyPath]) ?? .systemRed) },
            set: { speech[keyPath: keyPath] = UIColor($0).readAloudHex })
    }

    private func valueRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.primary)
            Spacer()
            Text(value).foregroundStyle(.secondary).lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.themed(.caption).weight(.medium))
                .foregroundStyle(Color.secondary.opacity(0.65))
        }
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }
}

/// 朗读屏蔽词：含这些词的句子朗读时略过
struct ReadAloudBlockWordsPage: View {
    @ObservedObject var speech: ReadAloudController
    @State private var input = ""
    @State private var isSelecting = false
    @State private var selection = Set<String>()

    var body: some View {
        MinePage(title: "朗读屏蔽词") {
            if !isSelecting {
                MinePageSection(title: "添加", footer: "可以一次输入多个，用空格或逗号隔开。只影响朗读，不改变正文显示。") {
                    HStack {
                        TextField("例如：本章完", text: $input)
                            .submitLabel(.done)
                            .onSubmit(add)
                        Button("添加", action: add)
                            .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .frame(minHeight: 50)
                }
            }
            if !speech.blockWords.isEmpty {
                MinePageSection(title: "已添加 \(speech.blockWords.count) 条", footer: isSelecting ? nil : "点右侧减号删除一条；点右上角「选择」可以多选删除或复制。") {
                    ForEach(Array(speech.blockWords.enumerated()), id: \.element) { index, word in
                        if index > 0 { MinePageDivider() }
                        SelectableRow(id: word, isSelecting: isSelecting, selection: $selection) {
                            HStack {
                                Text(word)
                                Spacer()
                                if !isSelecting {
                                    Button {
                                        speech.blockWords.removeAll { $0 == word }
                                    } label: {
                                        Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("删除\(word)")
                                }
                            }
                            .frame(minHeight: 46)
                        }
                    }
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                SelectModeButton(isSelecting: $isSelecting, disabled: speech.blockWords.isEmpty) { selection.removeAll() }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isSelecting {
                BatchSelectionBar(selection: $selection, all: speech.blockWords, unit: "条", actions: [
                    BatchAction(title: "复制", icon: "doc.on.doc") {
                        UIPasteboard.general.string = speech.blockWords.filter { selection.contains($0) }.joined(separator: "\n")
                    },
                    BatchAction(title: "删除", icon: "trash", destructive: true) {
                        speech.blockWords.removeAll { selection.contains($0) }
                        selection.removeAll()
                        if speech.blockWords.isEmpty { isSelecting = false }
                    }
                ])
            }
        }
    }

    private func add() {
        let words = input
            .components(separatedBy: CharacterSet(charactersIn: " ,，、\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !speech.blockWords.contains($0) }
        guard !words.isEmpty else { return }
        var seen = Set<String>()
        speech.blockWords += words.filter { seen.insert($0).inserted }
        input = ""
    }
}

/// 读音修正：原文 → 读作
struct ReadAloudPronunciationPage: View {
    @ObservedObject var speech: ReadAloudController
    @State private var from = ""
    @State private var to = ""
    @State private var isSelecting = false
    @State private var selection = Set<UUID>()

    var body: some View {
        MinePage(title: "读音修正") {
            MinePageSection(title: "添加", footer: "朗读时把「原文」换成「读作」再读，例如「长孙」读作「掌孙」。只影响朗读，不改变正文显示。") {
                TextField("原文", text: $from).frame(minHeight: 46)
                MinePageDivider()
                TextField("读作", text: $to).frame(minHeight: 46)
                MinePageDivider()
                Button {
                    let source = from.trimmingCharacters(in: .whitespaces)
                    guard !source.isEmpty else { return }
                    speech.pronunciations.removeAll { $0.from == source }
                    speech.pronunciations.append(.init(from: source, to: to.trimmingCharacters(in: .whitespaces)))
                    from = ""
                    to = ""
                } label: {
                    HStack {
                        Text("添加").foregroundStyle(Color.accentColor)
                        Spacer()
                    }
                    .frame(minHeight: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(from.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !speech.pronunciations.isEmpty {
                MinePageSection(title: "已添加 \(speech.pronunciations.count) 条", footer: isSelecting ? nil : "点右侧减号删除一条；点右上角「选择」可以多选删除。") {
                    ForEach(Array(speech.pronunciations.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { MinePageDivider() }
                        SelectableRow(id: item.id, isSelecting: isSelecting, selection: $selection) {
                            HStack {
                                Text(item.from)
                                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                                Text(item.to.isEmpty ? "（不读）" : item.to).foregroundStyle(.secondary)
                                Spacer()
                                if !isSelecting {
                                    Button {
                                        speech.pronunciations.removeAll { $0.id == item.id }
                                    } label: {
                                        Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("删除\(item.from)")
                                }
                            }
                            .frame(minHeight: 46)
                        }
                    }
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                SelectModeButton(isSelecting: $isSelecting, disabled: speech.pronunciations.isEmpty) { selection.removeAll() }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isSelecting {
                BatchSelectionBar(selection: $selection, all: speech.pronunciations.map(\.id), unit: "条", actions: [
                    BatchAction(title: "删除", icon: "trash", destructive: true) {
                        speech.pronunciations.removeAll { selection.contains($0.id) }
                        selection.removeAll()
                        if speech.pronunciations.isEmpty { isSelecting = false }
                    }
                ])
            }
        }
    }
}

/// 中文语音列表，可试听
struct VoicePickerPage: View {
    let title: String
    let noneTitle: String
    @Binding var selection: String
    @ObservedObject private var speech = ReadAloudController.shared

    var body: some View {
        let groups = ReadAloudController.allVoiceGroups
        MinePage(title: title) {
            if let error = speech.onlineError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.themed(.footnote))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 6)
            }
            MinePageSection(title: nil) {
                row(id: "", title: noneTitle)
            }
            ForEach(groups, id: \.0) { group, voices in
                MinePageSection(title: group) {
                    ForEach(Array(voices.enumerated()), id: \.element.id) { index, voice in
                        if index > 0 { MinePageDivider() }
                        row(id: voice.id, title: voice.title)
                    }
                }
            }
            Text("点一下即选中并试听。想要更自然的系统声音：系统设置 › 辅助功能 › 朗读内容 › 声音 › 中文，下载「增强」或「高级」语音；在线语音需要联网。")
                .font(.themed(.caption))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
        }
        .onDisappear { ReadAloudController.shared.stopPreview() }
    }

    private func row(id: String, title: String) -> some View {
        Button {
            selection = id
            speakSample(id)
        } label: {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                RadioMark(selected: selection == id)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func speakSample(_ id: String) {
        // 正在后台听书时不试听，免得打断
        guard !ReadAloudController.shared.isActive else { return }
        ReadAloudController.shared.previewVoice(id, sample: "枕上诗书闲处好，门前风景雨来佳。")
    }
}

// MARK: - 存储空间

struct StorageView: View {
    @Query(sort: \Book.title) private var books: [Book]
    @State private var sizes: [UUID: Int] = [:]
    @State private var temporary = 0
    @State private var loaded = false
    @State private var message: String?

    private var total: Int { sizes.values.reduce(0, +) }

    var body: some View {
        MinePage(title: "书籍占用") {
            MinePageSection(title: nil) {
                HStack {
                    Text("书籍共占用")
                    Spacer()
                    Text(loaded ? format(total) : "正在统计…").foregroundStyle(.secondary)
                }
                .frame(minHeight: 50)
            }
            if loaded, !books.isEmpty {
                MinePageSection(title: "按书籍", footer: "删除书籍请到书架长按封面。") {
                    // 私密书架锁着时不列出私密书的书名（总占用里照算）
                    let sorted = PrivateShelf.shared.visible(books).sorted { (sizes[$0.id] ?? 0) > (sizes[$1.id] ?? 0) }
                    ForEach(Array(sorted.enumerated()), id: \.element.id) { index, book in
                        if index > 0 { MinePageDivider() }
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(book.title).lineLimit(1)
                                Text(book.format.uppercased()).font(.themed(.caption2)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(format(sizes[book.id] ?? 0))
                                .font(.themed(.callout).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 50)
                    }
                }
            }
        }
        .task { await load() }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func format(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private func load() async {
        let ids = books.map(\.id)
        let result = await Task.detached(priority: .userInitiated) { () -> ([UUID: Int], Int) in
            var map: [UUID: Int] = [:]
            for id in ids { map[id] = BookStorage.size(of: id) }
            return (map, StorageView.temporarySize())
        }.value
        sizes = result.0
        temporary = result.1
        loaded = true
    }

    nonisolated static func temporarySize() -> Int {
        let temp = FileManager.default.temporaryDirectory
        guard let enumerator = FileManager.default.enumerator(at: temp, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total = 0
        for case let url as URL in enumerator {
            total += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return total
    }

    private func clearTemporary() {
        let temp = FileManager.default.temporaryDirectory
        let items = (try? FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)) ?? []
        for url in items { try? FileManager.default.removeItem(at: url) }
        let freed = temporary
        temporary = Self.temporarySize()
        message = freed > 0 ? "已清除 \(format(max(freed - temporary, 0)))" : "没有需要清除的临时文件"
    }
}

// MARK: - 其他设置

enum LaunchPreferences {
    static let tabKey = "app.launchTab"
    static let resumeKey = "app.resumeLastBook"

    static let tabOptions: [(value: Int, title: String, detail: String?)] = [
        (0, "书架", nil),
        (1, "笔记", nil),
        (2, "统计", nil),
    ]

    static func tabTitle(_ value: Int) -> String {
        tabOptions.first { $0.value == value }?.title ?? "书架"
    }
}

struct OtherSettingsView: View {
    @AppStorage(LaunchPreferences.tabKey) private var launchTab = 0
    @AppStorage(LaunchPreferences.resumeKey) private var resumeLastBook = false
    @AppStorage("app.onboarded") private var onboarded = true

    var body: some View {
        MinePage(title: "其他设置") {
            MinePageSection(title: "启动", footer: "开启后，打开 App 时直接回到最近在读的那本「正在读」的书（私密书不会自动打开）；关闭时停在启动页面。") {
                PopoverPickerRow(title: "启动页面",
                                 options: LaunchPreferences.tabOptions.map { (value: $0.value, title: $0.title) },
                                 selection: $launchTab)
                MinePageDivider()
                Toggle("启动时继续阅读", isOn: $resumeLastBook).frame(minHeight: 50)
            }
            MinePageSection(title: "帮助") {
                Button {
                    onboarded = false
                } label: {
                    HStack {
                        Text("再看一次新手引导").foregroundStyle(.primary)
                        Spacer()
                    }
                    .frame(minHeight: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - 隐私说明

struct PrivacyView: View {
    var body: some View {
        MinePage(title: "隐私说明") {
            MinePageSection(title: nil) {
                VStack(alignment: .leading, spacing: 14) {
                    item("不需要账号", "枕简不提供注册登录，也不会要求你提供手机号、邮箱等个人信息。")
                    item("书籍与笔记只在本机", "导入的书、阅读进度、划线笔记、统计数据都保存在这台设备上，不会上传到我们的服务器（我们没有服务器）。")
                    item("联网只用于你主动开启的功能", "局域网传书只在同一 Wi-Fi 内传输；WebDAV 备份只连接你自己填写的地址。")
                    item("朗读", "听书使用系统自带的语音合成，在设备上完成。")
                    item("删除数据", "在书架删除的书先进回收站，30 天后连同文件与笔记一起彻底删除（也可以在回收站里马上删除）；卸载 App 会清除全部数据。")
                }
                .padding(.vertical, 16)
            }
        }
    }

    private func item(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.themed(.subheadline).weight(.semibold))
            Text(detail).font(.themed(.footnote)).foregroundStyle(.secondary)
        }
    }
}
