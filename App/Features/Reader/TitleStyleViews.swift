import SwiftUI
import PhotosUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 预览（和阅读页同一套排版引擎）

/// 标题预览：用阅读页的排版引擎把标题画出来（含头图、贴顶出血）
struct TitleStylePreview: UIViewRepresentable {
    let style: TitleStyleV2
    let layout: LayoutStyle
    let regex: String
    var title = "第十二章 灯塔来信"
    var horizontalPadding: CGFloat = 16

    func makeUIView(context: Context) -> TitlePreviewHost { TitlePreviewHost() }

    func updateUIView(_ view: TitlePreviewHost, context: Context) {
        view.update(style: style, layout: layout, regex: regex, title: title, padding: horizontalPadding)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: TitlePreviewHost, context: Context) -> CGSize? {
        let width = proposal.width ?? 320
        return CGSize(width: width, height: uiView.height(for: width))
    }
}

final class TitlePreviewHost: UIView {
    private let page = CoreTextPageView()
    private var bleedViews: [UIImageView] = []
    private var text = NSAttributedString()
    private var padding: CGFloat = 16
    private var key = ""
    private var builtWidth: CGFloat = 0
    private var style: TitleStyleV2?
    private var layoutStyle: LayoutStyle?
    private var regex = ""
    private var title = ""

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        addSubview(page)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(style: TitleStyleV2, layout: LayoutStyle, regex: String, title: String, padding: CGFloat) {
        self.style = style
        self.layoutStyle = layout
        self.regex = regex
        self.title = title
        self.padding = padding
        backgroundColor = layout.palette.backgroundColor
        builtWidth = 0
        setNeedsLayout()
        invalidateIntrinsicContentSize()
    }

    private func build(width: CGFloat) {
        guard let style, let layoutStyle, width > 0, builtWidth != width else { return }
        builtWidth = width
        text = TitleStyleRenderer.block(title: title, style: style, layout: layoutStyle, width: width - padding * 2,
                                        regex: regex, chapterIndex: 0)
    }

    func height(for width: CGFloat) -> CGFloat {
        build(width: width)
        guard text.length > 0 else { return 60 }
        let framesetter = CTFramesetterCreateWithAttributedString(text)
        let size = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRange(location: 0, length: text.length), nil,
                                                                CGSize(width: width - padding * 2, height: 4000), nil)
        return ceil(size.height) + 24
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        build(width: bounds.width)
        let framesetter = CTFramesetterCreateWithAttributedString(text)
        page.framesetter = framesetter
        page.range = NSRange(location: 0, length: text.length)
        page.frame = CGRect(x: padding, y: 12, width: max(bounds.width - padding * 2, 10), height: max(bounds.height - 24, 10))
        page.setNeedsDisplay()
        bleedViews.forEach { $0.removeFromSuperview() }
        bleedViews = []
        for item in page.bleedImages() {
            guard let image = ReaderImageCache.image(at: item.path) else { continue }
            let imageView = UIImageView(image: image)
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            let top: CGFloat = item.rect.minY < 2 ? 0 : 12 + item.rect.minY
            imageView.frame = CGRect(x: 0, y: top, width: bounds.width, height: max(12 + item.rect.maxY - top, 1))
            insertSubview(imageView, belowSubview: page)
            bleedViews.append(imageView)
        }
    }
}

extension ReaderSettings {
    /// 预览标题样式用的排版参数
    func titlePreviewLayout(systemDark: Bool, style: TitleStyleV2?) -> LayoutStyle {
        var config = ReaderTitleStyleStore.shared.config.forLayout
        config.advanced = style != nil
        config.v2 = style
        return layoutStyle(systemDark: systemDark, titleStyle: config)
    }
}

// MARK: - 标题样式列表

struct TitleStyleListPage: View {
    @ObservedObject var settings: ReaderSettings
    let systemDark: Bool
    var sampleTitle: String? = nil
    /// 从阅读页进来时是当前书（「单独设置」用）
    var bookID: String? = nil

    @ObservedObject private var library = TitleStyleLibrary.shared
    @State private var search = ""
    @State private var selecting = false
    @State private var selection = Set<String>()
    @State private var editing: TitleStyleV2?
    @State private var creating: TitleStyleV2?
    @State private var showsPresets = false
    @State private var sheet: ListSheet?
    @State private var importing = false
    @State private var message: String?
    @State private var movingToGroup = false

    enum ListSheet: String, Identifiable {
        case override, regex, bookType, groups
        var id: String { rawValue }
    }

    private var regex: String { ReaderTitleStyleStore.shared.config.numberRegex }
    private var previewTitle: String { "第十二章 灯塔来信" }

    /// 当前这一层（本书 / 主题 / 全局）用的样式 id；nil 表示「不使用」
    private var layer: (name: String, id: String?) {
        if let bookID, let id = library.data.bookStyles[bookID] { return ("本书", id.isEmpty ? nil : id) }
        if let id = library.data.themeStyles[settings.theme.id] { return ("主题", id.isEmpty ? nil : id) }
        return ("全局", library.data.selectedID)
    }

    private var layerHint: String {
        switch layer.name {
        case "本书": return "点选样式只应用到本书"
        case "主题": return "点选样式应用到当前主题（使用这个主题的书）"
        default: return "点选样式应用到全局（所有书）"
        }
    }

    private var filtered: [TitleStyleV2] {
        let key = search.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return library.styles }
        return library.styles.filter { $0.name.localizedCaseInsensitiveContains(key) }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            MinePage(title: "标题样式") {
                VStack(alignment: .leading, spacing: 12) {
                    Text("管理章节标题的样式").font(.footnote).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索标题样式", text: $search)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                    if !selecting {
                        Text(layerHint).font(.caption).foregroundStyle(.secondary)
                        noneCard
                    }
                    ForEach(groupNames, id: \.self) { group in
                        let items = filtered.filter { $0.group == group }
                        if !items.isEmpty {
                            if !group.isEmpty {
                                Text(group).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4)
                            }
                            ForEach(items) { item in styleCard(item) }
                        }
                    }
                    if filtered.isEmpty {
                        Text(search.isEmpty ? "还没有标题样式，点右上角 ＋ 新建或从预置样式创建" : "没有找到")
                            .font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity).padding(.vertical, 30)
                    }
                }
            }
            if selecting {
                BatchSelectionBar(selection: $selection, all: filtered.map(\.id), unit: "项", hint: "点样式选择", actions: [
                    BatchAction(title: "移动到分组", icon: "folder") { movingToGroup = true },
                    BatchAction(title: "分享选中", icon: "square.and.arrow.up") {
                        if let url = library.exportFile(selection) { ShareSheet.present(url) }
                    },
                    BatchAction(title: "删除", icon: "trash", destructive: true) {
                        library.delete(selection)
                        selection = []
                    },
                ])
            }
        }
        .navigationTitle(selecting ? "已选择 \(selection.count) 项" : "标题样式")
        .toolbar {
            if selecting {
                ToolbarItem(placement: .topBarLeading) {
                    Button { withAnimation { selecting = false; selection = [] } } label: { Image(systemName: "xmark") }
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { creating = newStyle() } label: { Label("新建标题样式", systemImage: "plus") }
                        Button { showsPresets = true } label: { Label("预置样式", systemImage: "square.stack") }
                        Button { importing = true } label: { Label("导入规则", systemImage: "square.and.arrow.down") }
                    } label: { Image(systemName: "plus") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { sheet = .override } label: { Label("单独设置（\(layer.name)）", systemImage: "slider.horizontal.3") }
                        Button { withAnimation { selecting = true } } label: { Label("选择", systemImage: "checklist") }
                        Divider()
                        Button { sheet = .regex } label: { Label("标题拆分规则", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
                        Button { sheet = .bookType } label: { Label("生效书籍类型", systemImage: "square.stack.3d.up") }
                        Divider()
                        Button { sheet = .groups } label: { Label("分组管理", systemImage: "folder.badge.gearshape") }
                        Button {
                            if let url = library.exportFile() { ShareSheet.present(url) } else { message = "没有可以分享的标题样式" }
                        } label: { Label("分享规则", systemImage: "square.and.arrow.up") }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
        }
        .navigationDestination(item: $editing) { item in
            TitleStyleEditor(style: item, isNew: false, settings: settings, systemDark: systemDark, sampleTitle: sampleTitle)
        }
        .navigationDestination(item: $creating) { item in
            TitleStyleEditor(style: item, isNew: true, settings: settings, systemDark: systemDark, sampleTitle: sampleTitle)
        }
        .navigationDestination(isPresented: $showsPresets) {
            TitlePresetsPage(settings: settings, systemDark: systemDark)
        }
        .sheet(item: $sheet) { kind in
            NavigationStack {
                switch kind {
                case .override: TitleOverrideSheet(bookID: bookID, themeID: settings.theme.id, themeName: settings.theme.name)
                case .regex: TitleRegexSheet(bookID: bookID)
                case .bookType: TitleBookTypeSheet()
                case .groups: TitleGroupsSheet()
                }
            }
            .presentationDetents([.medium, .large])
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .json]) { result in
            guard case .success(let url) = result else { return }
            let count = library.importFile(url)
            message = count > 0 ? "已导入 \(count) 个标题样式" : "这个文件不是标题样式"
        }
        .confirmationDialog("移动到分组", isPresented: $movingToGroup, titleVisibility: .visible) {
            Button("默认") { library.move(selection, toGroup: ""); selection = [] }
            ForEach(library.groups, id: \.self) { group in
                Button(group) { library.move(selection, toGroup: group); selection = [] }
            }
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        }
    }

    private var groupNames: [String] { [""] + library.groups }

    private func newStyle() -> TitleStyleV2 {
        var style = TitleStyleV2()
        style.name = ""
        return style
    }

    private func choose(_ id: String?) {
        if let bookID, library.data.bookStyles[bookID] != nil {
            library.update { $0.bookStyles[bookID] = id ?? "" }
        } else if library.data.themeStyles[settings.theme.id] != nil {
            let theme = settings.theme.id
            library.update { $0.themeStyles[theme] = id ?? "" }
        } else {
            library.select(id)
        }
    }

    private var noneCard: some View {
        Button { choose(nil) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("不使用标题样式").font(.subheadline.weight(.semibold))
                    Text("保留书籍原有标题排版").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if layer.id == nil { badge("当前 · \(layer.name)") }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassPanel(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Color(uiColor: .systemBackground))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.primary, in: RoundedRectangle(cornerRadius: 5))
    }

    private func styleCard(_ item: TitleStyleV2) -> some View {
        let current = layer.id == item.id
        return Button {
            if selecting {
                if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
            } else {
                choose(item.id)
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(item.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    if item.hasHeader {
                        Text("头图").font(.caption2).foregroundStyle(.secondary)
                    }
                    if current { badge("当前 · \(layer.name)") }
                    if selecting {
                        SelectionCircle(selected: selection.contains(item.id))
                    } else {
                        Button { editing = item } label: {
                            Image(systemName: "square.and.pencil").font(.system(size: 15))
                        }
                        .buttonStyle(.plain)
                    }
                }
                TitleStylePreview(style: item, layout: settings.titlePreviewLayout(systemDark: systemDark, style: item),
                                  regex: regex, title: previewTitle)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .allowsHitTesting(false)
            }
            .padding(12)
            .glassPanel(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                if current {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.primary.opacity(0.6), lineWidth: 1.2)
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { editing = item } label: { Label("编辑", systemImage: "square.and.pencil") }
            Button {
                var copy = item
                copy.id = UUID().uuidString
                copy.name = item.displayName + " 副本"
                library.save(copy)
            } label: { Label("复制", systemImage: "plus.square.on.square") }
            Button {
                if let url = library.exportFile([item.id]) { ShareSheet.present(url) }
            } label: { Label("分享", systemImage: "square.and.arrow.up") }
            Button(role: .destructive) { library.delete([item.id]) } label: { Label("删除", systemImage: "trash") }
        }
    }
}

// MARK: - 预置样式

struct TitlePresetsPage: View {
    @ObservedObject var settings: ReaderSettings
    let systemDark: Bool
    @ObservedObject private var library = TitleStyleLibrary.shared
    @State private var toast: String?

    var body: some View {
        MinePage(title: "预置样式") {
            Text("预置仅用于创建，可重复创建，创建后不会自动应用").font(.footnote).foregroundStyle(.secondary)
            ForEach(TitleStylePresets.all) { preset in
                let style = preset.make()
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(preset.name).font(.subheadline.weight(.semibold))
                            Text(preset.summary).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            var created = preset.make()
                            created.id = UUID().uuidString
                            library.save(created)
                            withAnimation { toast = "已创建「\(preset.name)」" }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { withAnimation { toast = nil } }
                        } label: {
                            Image(systemName: "plus").font(.system(size: 16, weight: .medium)).frame(width: 32, height: 32)
                        }
                        .buttonStyle(.plain)
                    }
                    TitleStylePreview(style: style, layout: settings.titlePreviewLayout(systemDark: systemDark, style: style),
                                      regex: ReaderTitleStyleStore.shared.config.numberRegex)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .padding(12)
                .glassPanel(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.footnote)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .glassPanel(in: Capsule())
                    .padding(.bottom, 30)
                    .transition(.opacity)
            }
        }
    }
}

// MARK: - 编辑页

struct TitleStyleEditor: View {
    @State var style: TitleStyleV2
    let isNew: Bool
    @ObservedObject var settings: ReaderSettings
    let systemDark: Bool
    var sampleTitle: String? = nil

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var library = TitleStyleLibrary.shared
    @State private var original: TitleStyleV2?
    @State private var part = 0
    @State private var section = 0
    @State private var headerSection = 0
    @State private var previewOpen = true
    @State private var confirmsLeave = false
    @State private var colorTarget: ColorTarget?
    @State private var showsCSSReference = false
    @State private var fontTarget = false
    @State private var galleryTarget: GalleryTarget?
    @State private var showsNineSlice = false
    @StateObject private var cssController = CSSEditorController()

    enum ColorTarget: Identifiable, Hashable {
        case text, background, stroke, shadow, border, cssInsert
        /// 点 CSS 里的颜色色块：替换这一段（位置、长度）
        case cssReplace(Int, Int)
        var id: Self { self }
        var title: String {
            switch self {
            case .text: return "文字颜色"
            case .background: return "背景颜色"
            case .stroke: return "描边颜色"
            case .shadow: return "阴影颜色"
            case .border: return "边框颜色"
            case .cssInsert, .cssReplace: return "颜色"
            }
        }
    }

    enum GalleryTarget: Identifiable, Hashable {
        case background, header, cssInsert
        var id: Self { self }
    }

    private var regex: String { ReaderTitleStyleStore.shared.config.numberRegex }
    private var palette: TitleColorPalette { TitleColorPalette(style: settings.layoutStyle(systemDark: systemDark)) }
    private var parts: [(value: Int, title: String, dot: Bool)] {
        var list: [(value: Int, title: String, dot: Bool)] = [(0, "整体", false)]
        if style.type != 0 { list.append((1, "序号", false)) }
        list.append((2, "章名", false))
        list.append((3, "头图", style.header.enabled))
        return list
    }

    /// 当前编辑的部分
    private var box: Binding<TitleBox> {
        Binding(get: {
            switch part {
            case 1: return style.number
            case 2: return style.title
            default: return style.box
            }
        }, set: { value in
            switch part {
            case 1: style.number = value
            case 2: style.title = value
            default: style.box = value
            }
        })
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("分别编辑整体容器、章节序号、章名和头图").font(.footnote).foregroundStyle(.secondary)
                    MinePageSection(title: "样式名称") {
                        TextField("规则名称（可选）", text: $style.name)
                    }
                    MinePageSection(title: nil) {
                        PopoverPickerRow(title: "标题类型", options: TitleStyleV2.types.enumerated().map { ($0.offset, $0.element) },
                                         selection: Binding(get: { style.type }, set: { value in
                                             style.type = value
                                             if value == 0, part == 1 { part = 2 }
                                         }))
                        MinePageDivider()
                        PopoverPickerRow(title: "所属分组", options: [("", "默认")] + library.groups.map { ($0, $0) },
                                         selection: $style.group)
                    }
                    TitleMiniSegmented(options: parts, selection: $part, fill: true, height: 42)
                    if part == 3 {
                        headerEditor
                    } else {
                        TitleChipTabs(options: [(0, "常规"), (1, "边框"), (2, "边距"), (3, "CSS")], selection: $section)
                        switch section {
                        case 0: generalSection
                        case 1: borderSection
                        case 2: spacingSection
                        default: cssSection
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            previewPanel
        }
        .themePage(.settings)
        .navigationTitle(isNew ? "新建标题样式" : "编辑「\(style.displayName)」")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    if hasChanges { confirmsLeave = true } else { dismiss() }
                } label: { Image(systemName: "chevron.left") }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("保存") { save(); dismiss() }.fontWeight(.semibold)
            }
        }
        .onAppear { if original == nil { original = isNew ? nil : style } }
        .alert("未保存的修改", isPresented: $confirmsLeave) {
            Button("保存") { save(); dismiss() }
            Button("不保存", role: .destructive) { dismiss() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("当前有未保存的修改，是否先保存再返回？")
        }
        .fullScreenCover(item: $colorTarget) { target in
            TitleCardDialog {
                TitleColorSheet(title: target.title, initial: currentColor(target), palette: palette,
                                alphaPresets: target == .border ? [100, 80, 60, 45] : [100, 50, 25, 12, 8],
                                sample: { value in
                                    let sample = colorSample(target, value)
                                    return AnyView(TitleStylePreview(style: sample, layout: settings.titlePreviewLayout(systemDark: systemDark, style: sample),
                                                                     regex: regex, title: "命中示例文本", horizontalPadding: 8)
                                        .allowsHitTesting(false))
                                }) { value in
                    applyColor(value, to: target)
                }
            } footer: {
                EmptyView()
            }
            .presentationBackground(.clear)
        }
        .fullScreenCover(isPresented: $showsCSSReference) {
            TitleCSSReference().presentationBackground(.clear)
        }
        .fullScreenCover(isPresented: $showsNineSlice) {
            nineSliceCover.presentationBackground(.clear)
        }
        .sheet(isPresented: $fontTarget) {
            NavigationStack {
                TitleFontPicker(selection: fontPickerSelection) { name in
                    let family = TitleCSS.fontFamily(name)
                    if section == 3 {
                        if let family { insertCSS("font-family: \"\(family)\";") }
                    } else {
                        edit { $0["font-family"] = family.map { "\"\($0)\"" } }
                    }
                }
            }
        }
        .sheet(item: $galleryTarget) { target in
            NavigationStack {
                TitleGallerySheet { name in
                    switch target {
                    case .background:
                        edit { d in
                            if let name {
                                d["background-image"] = "url(\"../\(name)\")"
                                if d["background-size"] == nil { TitleCSS.setImageFit(&d, 2) }
                            } else {
                                for key in ["background-image", "background-origin", "background-clip", "background-position",
                                            "background-size", "background-repeat", "-zj-image-fit"] { d[key] = nil }
                            }
                        }
                    case .header:
                        if let name, !style.header.images.contains(name) {
                            style.header.images.append(name)
                            style.header.selected = style.header.images.count - 1
                            style.header.enabled = true
                        }
                    case .cssInsert:
                        if let name { insertCSS("background-image: url(\"../\(name)\");") }
                    }
                }
            }
        }
    }

    private var fontPickerSelection: String {
        let family = decls["font-family"]?.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")) ?? ""
        return family == "STSongti-SC-Regular" ? "serif" : family
    }

    private var hasChanges: Bool {
        if isNew { return style.name != "" || style != freshComparable }
        return style != original
    }

    private var freshComparable: TitleStyleV2 {
        var fresh = TitleStyleV2()
        fresh.id = style.id
        return fresh
    }

    private func save() {
        library.save(style)
        original = style
    }

    // MARK: 常规（直接读写这一部分的 CSS）

    private var decls: CSSDecls { CSSDecls(box.wrappedValue.css) }

    private func edit(_ change: (inout CSSDecls) -> Void) {
        var d = CSSDecls(box.wrappedValue.css)
        change(&d)
        box.wrappedValue.css = d.text
    }

    /// 默认字号（px，未写 font-size 时显示）
    private var defaultFontPx: Double {
        let layout = settings.layoutStyle(systemDark: systemDark)
        let base = max(layout.fontSize, 1)
        return part == 1 ? 13 : ((base + layout.titleSizeDelta) / base * 16).rounded()
    }

    private func numberBinding(_ name: String, fallback: Double, read: @escaping (String) -> Double?,
                               write: @escaping (Double) -> String?) -> Binding<Double> {
        Binding(get: { decls[name].flatMap(read) ?? fallback },
                set: { value in edit { $0[name] = write(value) } })
    }

    private var fontSizeBinding: Binding<Double> {
        numberBinding("font-size", fallback: defaultFontPx, read: { value in
            let v = value.lowercased()
            if v.hasSuffix("em"), !v.hasSuffix("rem"), let n = Double(v.dropLast(2)) { return (n * 16).rounded() }
            return TitleCSS.pxValue(v)
        }, write: { TitleCSS.px($0) })
    }

    private var weightBinding: Binding<Double> {
        let fallback: Double = part == 2 && settings.titleBold ? 7 : 4
        return numberBinding("font-weight", fallback: fallback, read: { value in
            switch value.lowercased() {
            case "normal": return 4
            case "bold": return 7
            default: return Double(value).map { ($0 / 100).rounded() }
            }
        }, write: { String(Int($0) * 100) })
    }

    private var boldBinding: Binding<Double> {
        Binding(get: { (decls["font-bold"] ?? decls["reeden-font-bold"]).flatMap(Double.init) ?? 1 },
                set: { value in edit { d in
                    d["reeden-font-bold"] = nil
                    d["font-bold"] = value <= 1 ? nil : String(Int(value))
                } })
    }

    private var letterSpacingBinding: Binding<Double> {
        numberBinding("letter-spacing", fallback: 0, read: { TitleCSS.pxValue($0) }, write: { $0 == 0 ? nil : TitleCSS.px($0) })
    }

    /// 描边：-webkit-text-stroke: 宽 颜色
    private var stroke: (width: Double, color: String?) {
        guard let value = decls["-webkit-text-stroke"] else {
            return (TitleCSS.pxValue(decls["-webkit-text-stroke-width"]) ?? 0, decls["-webkit-text-stroke-color"])
        }
        let tokens = TitleCSS.tokens(value)
        let width = tokens.compactMap { TitleCSS.pxValue($0) }.first ?? 0
        let color = tokens.first { TitleCSS.titleColor($0) != nil }
        return (width, color)
    }

    private func setStroke(width: Double, color: String?) {
        edit { d in
            d["-webkit-text-stroke-width"] = nil
            d["-webkit-text-stroke-color"] = nil
            d["-webkit-text-stroke"] = width <= 0 && color == nil ? nil : "\(TitleCSS.px(width)) \(color ?? "{textColor}")"
        }
    }

    /// 阴影：text-shadow: 0 1px 强度px 颜色
    private var shadow: (strength: Double, color: String?) {
        guard let value = decls["text-shadow"], value.lowercased() != "none" else { return (0, nil) }
        let first = TitleStyleRenderer.commaList(value).first ?? value
        let tokens = TitleCSS.tokens(first)
        let numbers = tokens.compactMap { TitleCSS.pxValue($0) }
        let color = tokens.first { TitleCSS.titleColor($0) != nil }
        return (numbers.count > 2 ? numbers[2] : 0, color)
    }

    private func setShadow(strength: Double, color: String?) {
        edit { d in
            d["text-shadow"] = strength <= 0 && color == nil ? nil : "0 1px \(TitleCSS.px(strength)) \(color ?? "rgba(0,0,0,0.35)")"
        }
    }

    private var borderWidth: Double {
        if let value = decls["border-width"] { return TitleCSS.pxValue(TitleCSS.tokens(value).first) ?? 0 }
        if let value = decls["border"] { return TitleCSS.tokens(value).compactMap { TitleCSS.pxValue($0) }.first ?? 0 }
        return 0
    }

    private var borderColor: String? {
        if let value = decls["border-color"] { return value }
        if let value = decls["border"] { return TitleCSS.tokens(value).first { TitleCSS.titleColor($0) != nil } }
        return nil
    }

    private var imageName: String? { TitleCSS.backgroundImage(decls) }

    private func imageThumbnail(_ name: String) -> UIImage? {
        if name == "@head" {
            guard let head = TitleStyleRenderer.headerImageName(style, chapterIndex: 0) else { return nil }
            return ReaderTitleStyleStore.assetImage(head)
        }
        return ReaderTitleStyleStore.assetImage(name)
    }

    @ViewBuilder private var generalSection: some View {
        let isBox = part == 0
        MinePageSection(title: nil) {
            if !isBox {
                colorRow("文字颜色", decls["color"], target: .text)
                MinePageDivider()
            }
            colorRow("背景颜色", decls["background-color"], target: .background)
            MinePageDivider()
            Button { galleryTarget = .background } label: {
                HStack(spacing: 6) {
                    Text("背景图片")
                    if imageName != nil {
                        Button {
                            edit { d in
                                for key in ["background-image", "background-origin", "background-clip", "background-position",
                                            "background-size", "background-repeat", "-zj-image-fit"] { d[key] = nil }
                            }
                            box.wrappedValue.imageUsage = 0
                        } label: {
                            Image(systemName: "arrow.counterclockwise").font(.system(size: 13))
                        }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let name = imageName, let image = imageThumbnail(name) {
                        Image(uiImage: image).resizable().scaledToFill().frame(width: 26, height: 26)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    } else {
                        Text("无").foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if imageName != nil {
                MinePageDivider()
                PopoverPickerRow(title: "图片用法", options: [(0, "作为背景"), (1, "显示成图片（隐藏文字）")],
                                 selection: box.imageUsage)
                MinePageDivider()
                PopoverPickerRow(title: "背景图片适配", options: TitleBox.imageFits.enumerated().map { ($0.offset, $0.element) },
                                 selection: Binding(get: { TitleCSS.imageFit(decls) },
                                                    set: { value in
                                                        edit { TitleCSS.setImageFit(&$0, value) }
                                                        // 选 9-Slice 拉伸：打开切图设置
                                                        if value == 4 { showsNineSlice = true }
                                                    }))
                if TitleCSS.imageFit(decls) == 4 {
                    MinePageDivider()
                    Button { showsNineSlice = true } label: {
                        HStack {
                            Text("9-Slice 设置")
                            Spacer()
                            Text(nineSliceSummary).foregroundStyle(.secondary).lineLimit(1)
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                MinePageDivider()
                HStack {
                    Text("图片位置")
                    Spacer()
                    Text("在 CSS 里自定义").foregroundStyle(.secondary)
                }
                .frame(minHeight: 44)
            }
            if !isBox {
                MinePageDivider()
                PopoverPickerRow(title: "装饰样式", options: TitleBox.decorations.enumerated().map { ($0.offset, $0.element) },
                                 selection: Binding(get: {
                                     let value = (decls["text-decoration"] ?? decls["text-decoration-line"] ?? "").lowercased()
                                     if value.contains("line-through") { return 6 }
                                     guard value.contains("underline") else { return 0 }
                                     if value.contains("double") { return 2 }
                                     if value.contains("dashed") { return 3 }
                                     if value.contains("dotted") { return 4 }
                                     if value.contains("wavy") { return 5 }
                                     return 1
                                 }, set: { value in
                                     edit { d in
                                         d["text-decoration-line"] = nil
                                         d["text-decoration"] = value == 0 ? nil : TitleBox.decorationValues[value]
                                     }
                                 }))
                MinePageDivider()
                Button { fontTarget = true } label: {
                    HStack {
                        Text("字体")
                        Spacer()
                        Text(fontName(decls["font-family"])).foregroundStyle(.secondary).lineLimit(1)
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                MinePageDivider()
                PopoverPickerRow(title: "对齐", options: TitleBox.aligns.enumerated().map { ($0.offset, $0.element) },
                                 selection: Binding(get: { TitleCSS.alignValues.firstIndex(of: decls["text-align"]?.lowercased() ?? "") ?? 0 },
                                                    set: { value in edit { $0["text-align"] = value == 0 ? nil : TitleCSS.alignValues[value] } }))
                MinePageDivider()
                Toggle("斜体", isOn: Binding(get: { decls["font-style"]?.lowercased() == "italic" },
                                            set: { on in edit { $0["font-style"] = on ? "italic" : nil } }))
                MinePageDivider()
                ValueSlider(title: "字号", value: fontSizeBinding, range: 8...72, step: 1, format: { ValueSlider.integer($0) })
                MinePageDivider()
                ValueSlider(title: "字重", value: weightBinding, range: 1...9, step: 1, format: { ValueSlider.integer($0) })
                MinePageDivider()
                ValueSlider(title: "加粗", value: boldBinding, range: 1...9, step: 1, format: { ValueSlider.integer($0) })
                MinePageDivider()
                ValueSlider(title: "字间距", value: letterSpacingBinding, range: -4...20, step: 0.5, format: { ValueSlider.integer($0) })
            }
        }
        if !isBox {
            MinePageSection(title: "文字效果") {
                ValueSlider(title: "描边宽度", value: Binding(get: { stroke.width }, set: { setStroke(width: $0, color: stroke.color) }),
                            range: 0...6, step: 0.5, format: { ValueSlider.integer($0) })
                MinePageDivider()
                colorRow("描边颜色", stroke.color, target: .stroke)
                MinePageDivider()
                ValueSlider(title: "阴影强度", value: Binding(get: { shadow.strength }, set: { setShadow(strength: $0, color: shadow.color) }),
                            range: 0...12, step: 1, format: { ValueSlider.integer($0) })
                MinePageDivider()
                colorRow("阴影颜色", shadow.color, target: .shadow)
            }
        }
    }

    private func fontName(_ value: String?) -> String {
        guard let raw = value?.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")), !raw.isEmpty else { return "未设置" }
        let family = raw.components(separatedBy: ",").first?.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")) ?? raw
        if family == "STSongti-SC-Regular" { return "宋体" }
        return FontStore.list().first { $0.postScriptName == family }?.displayName ?? family
    }

    private func colorRow(_ title: String, _ value: String?, target: ColorTarget) -> some View {
        let color = TitleCSS.titleColor(value)
        return Button { colorTarget = target } label: {
            HStack {
                Text(title)
                Spacer()
                if let color {
                    Circle().fill(Color(uiColor: color.resolve(palette))).frame(width: 12, height: 12)
                        .overlay(Circle().stroke(Color.primary.opacity(0.2), lineWidth: 0.5))
                    Text(color.label(palette)).foregroundStyle(.secondary).font(.subheadline.monospacedDigit())
                } else {
                    Text("未设置").foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func currentColor(_ target: ColorTarget) -> TitleColor? {
        switch target {
        case .text: return TitleCSS.titleColor(decls["color"])
        case .background: return TitleCSS.titleColor(decls["background-color"])
        case .stroke: return TitleCSS.titleColor(stroke.color)
        case .shadow: return TitleCSS.titleColor(shadow.color)
        case .border: return TitleCSS.titleColor(borderColor)
        case .cssInsert: return nil
        case .cssReplace(let location, let length):
            let text = box.wrappedValue.css as NSString
            guard location >= 0, location + length <= text.length else { return nil }
            return TitleCSS.titleColor(text.substring(with: NSRange(location: location, length: length)))
        }
    }

    private func applyColor(_ value: TitleColor?, to target: ColorTarget) {
        let css = value.flatMap(TitleCSS.cssColor)
        switch target {
        case .text: edit { $0["color"] = css }
        case .background: edit { $0["background-color"] = css }
        case .stroke: setStroke(width: max(stroke.width, css == nil ? 0 : 1), color: css)
        case .shadow: setShadow(strength: max(shadow.strength, css == nil ? 0 : 3), color: css)
        case .border:
            edit { d in
                if d["border"] != nil, d["border-color"] == nil {
                    d["border"] = "\(TitleCSS.px(borderWidth)) solid \(css ?? "currentColor")"
                } else {
                    d["border-color"] = css
                }
            }
        case .cssInsert:
            guard let css else { return }
            if section == 3, cssController.textView != nil, !cssController.atLineStart {
                cssController.insert(css)
            } else {
                insertCSS("color: \(css);")
            }
        case .cssReplace(let location, let length):
            guard let css else { return }
            let text = box.wrappedValue.css as NSString
            guard location >= 0, location + length <= text.length else { return }
            box.wrappedValue.css = text.replacingCharacters(in: NSRange(location: location, length: length), with: css)
        }
    }

    /// 颜色选择里的示例：用当前样式把「命中示例文本」排出来，选的颜色马上看得到
    private func colorSample(_ target: ColorTarget, _ value: TitleColor?) -> TitleStyleV2 {
        var copy = style
        copy.header.enabled = false
        copy.type = 0
        var b: TitleBox
        switch part {
        case 1: b = copy.number
        case 2: b = copy.title
        default: b = copy.box
        }
        var d = CSSDecls(b.css)
        let css = value.flatMap(TitleCSS.cssColor)
        switch target {
        case .text: d["color"] = css
        case .background: d["background-color"] = css
        case .border:
            d["border-color"] = css
            if borderWidth == 0 { d["border-width"] = "1px"; d["border-style"] = "solid" }
        case .stroke: d["-webkit-text-stroke"] = "\(TitleCSS.px(max(stroke.width, 1))) \(css ?? "transparent")"
        case .shadow: d["text-shadow"] = "0 1px \(TitleCSS.px(max(shadow.strength, 3))) \(css ?? "transparent")"
        case .cssInsert: d["color"] = css
        case .cssReplace(let location, let length):
            let text = b.css as NSString
            if location >= 0, location + length <= text.length {
                d = CSSDecls(text.replacingCharacters(in: NSRange(location: location, length: length), with: css ?? "transparent"))
            }
        }
        b.css = d.text
        switch part {
        case 1: copy.number = b; copy.type = 1
        case 2: copy.title = b
        default: copy.box = b
        }
        return copy
    }

    // MARK: 9-Slice

    private var nineSliceImage: UIImage? { imageName.flatMap { imageThumbnail($0) } }

    private var nineSliceSummary: String {
        guard let image = nineSliceImage else { return "" }
        let size = NineSlice.pixelSize(image)
        let slice = NineSlice.read(decls, size: size)
        return (slice.bubble ? "气泡" : "卡片") + " · " + slice.stretchLabel(size)
    }

    @ViewBuilder private var nineSliceCover: some View {
        if let image = nineSliceImage {
            NineSliceSheet(image: image, initial: NineSlice.read(decls, size: NineSlice.pixelSize(image)), sample: { slice in
                let sample = nineSliceSample(slice)
                let layout = settings.titlePreviewLayout(systemDark: systemDark, style: sample)
                return AnyView(VStack(spacing: 0) {
                    TitleStylePreview(style: sample, layout: layout, regex: regex, title: "命中示例文本", horizontalPadding: 8)
                    TitleStylePreview(style: sample, layout: layout, regex: regex, title: "命中示例文本较长时会折成多行", horizontalPadding: 8)
                })
            }) { slice in
                edit { d in
                    TitleCSS.setImageFit(&d, 4)
                    slice.write(&d)
                }
            }
        } else {
            TitleCardDialog(title: "9-Slice 拉伸", onClose: { showsNineSlice = false }) {
                Text("先在「背景图片」里选一张图片").foregroundStyle(.secondary).padding(30)
            } footer: {
                EmptyView()
            }
        }
    }

    /// 9-Slice 效果预览：这一部分换成当前的切图设置
    private func nineSliceSample(_ slice: NineSlice) -> TitleStyleV2 {
        var copy = style
        copy.header.enabled = false
        copy.type = 0
        var b: TitleBox
        switch part {
        case 1: b = copy.number
        case 2: b = copy.title
        default: b = copy.box
        }
        var d = CSSDecls(b.css)
        TitleCSS.setImageFit(&d, 4)
        slice.write(&d)
        b.css = d.text
        switch part {
        case 1: copy.number = b; copy.type = 1
        case 2: copy.title = b
        default: copy.box = b
        }
        return copy
    }

    // MARK: 边框、边距

    @ViewBuilder private var borderSection: some View {
        MinePageSection(title: nil) {
            ValueSlider(title: "边框宽度", value: Binding(get: { borderWidth }, set: { value in
                edit { d in
                    if let border = d["border"] {
                        let rest = TitleCSS.tokens(border).filter { TitleCSS.pxValue($0) == nil }
                        d["border"] = value <= 0 ? nil : ([TitleCSS.px(value)] + (rest.isEmpty ? ["solid"] : rest)).joined(separator: " ")
                    } else {
                        d["border-width"] = value <= 0 ? nil : TitleCSS.px(value)
                        if value > 0, d["border-style"] == nil { d["border-style"] = "solid" }
                        if value <= 0 { d["border-style"] = nil }
                    }
                }
            }), range: 0...10, step: 0.5, format: { ValueSlider.integer($0) }, compact: true)
            MinePageDivider()
            ValueSlider(title: "圆角", value: numberBinding("border-radius", fallback: 0, read: { TitleCSS.pxValue(TitleCSS.tokens($0).first) },
                                                           write: { $0 <= 0 ? nil : TitleCSS.px($0) }),
                        range: 0...40, step: 1, format: { ValueSlider.integer($0) }, compact: true)
            MinePageDivider()
            colorRow("边框颜色", borderColor, target: .border)
        }
    }

    @ViewBuilder private var spacingSection: some View {
        if part != 0 {
            MinePageSection(title: nil) {
                PopoverPickerRow(title: "段落缩进", options: [(-1, "默认"), (0, "不缩进"), (1, "1 字"), (2, "2 字"), (3, "3 字"), (4, "4 字")],
                                 selection: Binding(get: {
                                     guard let value = decls["text-indent"]?.lowercased() else { return -1 }
                                     if value == "0" { return 0 }
                                     return Int(Double(value.replacingOccurrences(of: "em", with: "")) ?? -1)
                                 }, set: { value in edit { $0["text-indent"] = value < 0 ? nil : (value == 0 ? "0" : "\(value)em") } }))
            }
        }
        MinePageSection(title: "内边距") {
            edgeSlider("左内边距", "padding", 3)
            MinePageDivider()
            edgeSlider("右内边距", "padding", 1)
            MinePageDivider()
            edgeSlider("上内边距", "padding", 0)
            MinePageDivider()
            edgeSlider("下内边距", "padding", 2)
        }
        MinePageSection(title: "外边距") {
            edgeSlider("左外边距", "margin", 3)
            MinePageDivider()
            edgeSlider("右外边距", "margin", 1)
            MinePageDivider()
            edgeSlider("上外边距", "margin", 0)
            MinePageDivider()
            edgeSlider("下外边距", "margin", 2)
        }
    }

    private func edgeSlider(_ title: String, _ property: String, _ index: Int) -> some View {
        ValueSlider(title: title, value: Binding(get: { (TitleCSS.pxValue(TitleCSS.sides(decls, property)[index]) ?? 0).rounded() },
                                                 set: { value in edit { TitleCSS.setSide(&$0, property, index, value) } }),
                    range: 0...100, step: 1, format: { ValueSlider.integer($0) }, compact: true)
    }

    // MARK: CSS

    @ViewBuilder private var cssSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("自定义 CSS").font(.headline)
                Spacer()
                Button { showsCSSReference = true } label: { Image(systemName: "questionmark.circle").font(.system(size: 19)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel("CSS 文本参考")
            }
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    CSSCodeEditor(text: box.css, controller: cssController, palette: palette) { range, _ in
                        colorTarget = .cssReplace(range.location, range.length)
                    }
                    .frame(height: 300)
                    if box.wrappedValue.css.isEmpty {
                        Text("例如：display: inline; background-color: #FFF3C4; padding: 0.1em 0.5em; border-radius: 999px;")
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 11).padding(.vertical, 10)
                            .allowsHitTesting(false)
                    }
                }
                Divider()
                HStack(spacing: 18) {
                    Button { fontTarget = true } label: { Label("字体", systemImage: "textformat") }
                    Button { colorTarget = .cssInsert } label: { Label("颜色", systemImage: "paintpalette") }
                    Button { galleryTarget = .cssInsert } label: { Label("图片", systemImage: "photo") }
                    Button { box.wrappedValue.css = beautify(box.wrappedValue.css) } label: { Label("美化", systemImage: "curlybraces") }
                    Spacer()
                    Text("\(max(box.wrappedValue.css.components(separatedBy: "\n").count, 1)) 行")
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline)
                .buttonStyle(.plain)
                .padding(.horizontal, 6)
                .padding(.vertical, 10)
            }
            .padding(6)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text("目前仅支持部分 CSS 属性与语法，未支持的内容会自动忽略").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func insertCSS(_ snippet: String) {
        // CSS 页开着时插到光标处
        if part != 3, section == 3, cssController.textView != nil {
            let lead = cssController.atLineStart ? "" : "\n"
            if cssController.insert(lead + snippet) { return }
        }
        var css = box.wrappedValue.css
        if !css.isEmpty, !css.hasSuffix("\n") { css += "\n" }
        css += snippet
        box.wrappedValue.css = css
        if part == 3 { part = 2 }
        section = 3
    }

    private func beautify(_ css: String) -> String {
        css.split(separator: ";").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { declaration -> String in
                guard let colon = declaration.firstIndex(of: ":") else { return declaration + ";" }
                let key = declaration[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let value = declaration[declaration.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                return "\(key): \(value);"
            }
            .joined(separator: "\n")
    }

    // MARK: 头图

    @ViewBuilder private var headerEditor: some View {
        MinePageSection(title: nil) {
            Toggle(isOn: $style.header.enabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("显示头图")
                    Text("章首插入一张图，不改动书籍内容").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        if style.header.enabled {
            GlassSegmented(options: [(0, "图组"), (1, "蒙版"), (2, "调整")], selection: $headerSection)
            switch headerSection {
            case 0: headerImages
            case 1: headerMasks
            default: headerAdjust
            }
        }
    }

    @ViewBuilder private var headerImages: some View {
        MinePageSection(title: nil, footer: "打勾的是每章用的图，点别的图换成它") {
            PopoverPickerRow(title: "取图方式", options: TitleHeader.modes.enumerated().map { ($0.offset, $0.element) },
                             selection: $style.header.mode)
            Text(TitleHeader.modeHints[min(max(style.header.mode, 0), 2)]).font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            MinePageDivider()
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 10)], spacing: 10) {
                ForEach(Array(style.header.images.enumerated()), id: \.offset) { index, name in
                    Button { style.header.selected = index } label: {
                        ZStack(alignment: .topTrailing) {
                            if let image = ReaderTitleStyleStore.assetImage(name) {
                                Image(uiImage: image).resizable().scaledToFill().frame(height: 60).clipped()
                            } else {
                                Color.secondary.opacity(0.2).frame(height: 60)
                            }
                            if index == style.header.selected {
                                Image(systemName: "checkmark.circle.fill").font(.system(size: 17))
                                    .symbolRenderingMode(.palette).foregroundStyle(.white, .tint).padding(4)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) {
                            style.header.images.remove(at: index)
                            style.header.selected = min(style.header.selected, max(style.header.images.count - 1, 0))
                        } label: { Label("移除", systemImage: "trash") }
                    }
                }
                Button { galleryTarget = .header } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "plus")
                        Text("从图库选择").font(.caption2)
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background(RoundedRectangle(cornerRadius: 8).stroke(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(.secondary.opacity(0.5)))
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 8)
            MinePageDivider()
            Toggle(isOn: $style.header.skipExisting) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("跳过已有头图的章节")
                    Text("章首本来就有图时，不再加头图").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var headerMasks: some View {
        MinePageSection(title: "蒙版", footer: "透明贴图默认不使用蒙版，效果不理想时选「无」") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 10)], spacing: 10) {
                ForEach(TitleHeader.masks.indices, id: \.self) { index in
                    Button { style.header.mask = index } label: {
                        VStack(spacing: 4) {
                            Image(uiImage: HeaderMasks.thumbnail(index)).resizable().scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6)
                                    .stroke(index == style.header.mask ? Color.accentColor : Color.clear, lineWidth: 2))
                            Text(TitleHeader.masks[index]).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder private var headerAdjust: some View {
        MinePageSection(title: nil) {
            PopoverPickerRow(title: "图片比例", options: TitleHeader.ratios.enumerated().map { ($0.offset, $0.element) },
                             selection: $style.header.ratio)
            MinePageDivider()
            PopoverPickerRow(title: "裁切位置", options: TitleHeader.crops.enumerated().map { ($0.offset, $0.element) },
                             selection: $style.header.crop)
            MinePageDivider()
            PopoverPickerRow(title: "标题位置", options: TitleHeader.titlePositions.enumerated().map { ($0.offset, $0.element) },
                             selection: $style.header.titlePosition)
            MinePageDivider()
            Toggle(isOn: $style.header.bleed) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("贴顶出血")
                    Text("头图贴到屏幕顶边和左右两边，这一页不显示页眉").font(.caption).foregroundStyle(.secondary)
                }
            }
            MinePageDivider()
            ValueSlider(title: "宽度", value: $style.header.width, range: 20...100, step: 1, format: { ValueSlider.integer($0) })
            MinePageDivider()
            ValueSlider(title: "最大高度", value: $style.header.maxHeight, range: 10...100, step: 1, format: { ValueSlider.integer($0) },
                        note: "头图高度最多占页面高度的百分之几，超出时按裁切位置截取图片，大屏上头图不会占满一页")
            MinePageDivider()
            ValueSlider(title: "压图", value: $style.header.overlap, range: 0...120, step: 1, format: { ValueSlider.integer($0) })
            MinePageDivider()
            ValueSlider(title: "图片亮度", value: $style.header.brightness, range: -50...50, step: 1, format: { ValueSlider.integer($0) })
        }
    }

    // MARK: 预览

    private var previewPanel: some View {
        VStack(spacing: 0) {
            Button { withAnimation(.snappy) { previewOpen.toggle() } } label: {
                HStack {
                    Text("预览").font(.footnote.weight(.semibold))
                    Spacer()
                    Image(systemName: previewOpen ? "chevron.down" : "chevron.up").font(.system(size: 12, weight: .semibold))
                }
                .padding(.horizontal, 16)
                .frame(height: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if previewOpen {
                ScrollView {
                    TitleStylePreview(style: style, layout: settings.titlePreviewLayout(systemDark: systemDark, style: style),
                                      regex: regex, title: previewTitleText)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                }
                .frame(maxHeight: 240)
            }
        }
        .glassPanel(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
    }

    private var previewTitleText: String {
        let value = sampleTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? "第十二章 灯塔来信" : value
    }
}

// MARK: - 颜色选择

struct TitleColorSheet: View {
    let title: String
    let initial: TitleColor?
    let palette: TitleColorPalette
    var alphaPresets: [Double] = [100, 50, 25, 12, 8]
    /// 示例：用当前样式排「命中示例文本」
    var sample: ((TitleColor?) -> AnyView)? = nil
    let onDone: (TitleColor?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var value: TitleColor?
    @State private var alpha = 100.0
    @State private var picking = false
    @AppStorage("titleStyle.myColors") private var myColorsRaw = ""

    private static let common = ["000000", "FFFFFF", "E53935", "2BD15E", "3B7BF0", "9B3BF0", "F06A1D", "E02D8F", "21C4A0", "7A3E1A"]

    private var myColors: [String] { myColorsRaw.split(separator: ",").map(String.init).filter { $0.count == 6 } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(value.map { label($0) } ?? "未设置").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                if let sample {
                    sample(value)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text("主题色").font(.subheadline.weight(.semibold))
                        Text("跟随阅读主题变化").font(.caption).foregroundStyle(.secondary)
                    }
                    FlowLayout(spacing: 8) {
                        tokenButton(nil, "未设置")
                        ForEach(TitleColor.tokens, id: \.id) { token in tokenButton(token.id, token.name) }
                    }
                }
                ValueSlider(title: "透明度", value: Binding(get: { alpha }, set: { newValue in
                    alpha = newValue
                    if value != nil { value?.alpha = newValue / 100 }
                }), range: 0...100, step: 1, format: { ValueSlider.integer($0) }, compact: true)
                .disabled(alphaLocked)
                .opacity(alphaLocked ? 0.4 : 1)
                HStack(spacing: 8) {
                    ForEach(alphaPresets, id: \.self) { preset in
                        Button {
                            alpha = preset
                            if value != nil { value?.alpha = preset / 100 }
                        } label: {
                            Text("\(Int(preset))")
                                .font(.subheadline.monospacedDigit())
                                .padding(.horizontal, 14).padding(.vertical, 6)
                                .foregroundStyle(alpha == preset ? Color(uiColor: .systemBackground) : Color.primary)
                                .background(Capsule().fill(alpha == preset ? Color.primary : Color.clear))
                                .overlay(Capsule().stroke(Color.primary.opacity(alpha == preset ? 0 : 0.15), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .disabled(alphaLocked)
                .opacity(alphaLocked ? 0.4 : 1)
                Text("常用颜色").font(.subheadline.weight(.semibold))
                swatches(Self.common)
                Text("我的颜色").font(.subheadline.weight(.semibold))
                HStack(spacing: 10) {
                    if !myColors.isEmpty { swatches(myColors) }
                    Button { picking = true } label: {
                        Image(systemName: "plus").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                            .frame(width: 30, height: 30)
                            .overlay(Circle().stroke(Color.primary.opacity(0.15), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                }
            }
            .padding(20)
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 12) {
                Spacer()
                Button { dismiss() } label: {
                    Text("取消").font(.body.weight(.medium)).padding(.horizontal, 22).padding(.vertical, 10)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.15), lineWidth: 1))
                }
                .buttonStyle(.plain)
                Button { onDone(value); dismiss() } label: {
                    Text("确定").font(.body.weight(.semibold)).foregroundStyle(Color(uiColor: .systemBackground))
                        .padding(.horizontal, 22).padding(.vertical, 10)
                        .background(Color.primary, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
        }
        .sheet(isPresented: $picking) {
            SystemColorPicker { color in
                let hex = color.readerHex
                var list = myColors.filter { $0 != hex }
                list.insert(hex, at: 0)
                myColorsRaw = list.prefix(24).joined(separator: ",")
                value = .fixed(hex, alpha / 100)
            }
        }
        .onAppear {
            value = initial
            alpha = ((initial?.alpha ?? 1) * 100).rounded()
        }
    }

    /// 未设置、透明时不能调透明度
    private var alphaLocked: Bool { value == nil || value?.token == "transparent" }

    private func label(_ color: TitleColor) -> String {
        if color.token == nil { return color.label(palette) }
        return color.label(palette)
    }

    private func tokenButton(_ token: String?, _ name: String) -> some View {
        let selected = token == nil ? value == nil : value?.token == token
        return Button {
            if let token { value = .theme(token, alpha / 100) } else { value = nil }
        } label: {
            HStack(spacing: 6) {
                if let token, token != "transparent" {
                    Circle().fill(Color(uiColor: TitleColor.theme(token).resolve(palette))).frame(width: 14, height: 14)
                        .overlay(Circle().stroke(Color.primary.opacity(0.15), lineWidth: 0.5))
                }
                Text(name).font(.subheadline)
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Color.primary.opacity(0.06) : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Color.primary : Color.primary.opacity(0.15),
                                                             lineWidth: selected ? 1.5 : 1))
        }
        .buttonStyle(.plain)
    }

    private func swatches(_ list: [String]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 30), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(list, id: \.self) { hex in
                let chosen = value?.token == nil && value?.hex.uppercased() == hex.uppercased()
                Button { value = .fixed(hex, alpha / 100) } label: {
                    Circle().fill(Color(uiColor: UIColor(readerHex: hex) ?? .black)).frame(width: 30, height: 30)
                        .overlay(Circle().stroke(chosen ? Color.primary : Color.primary.opacity(0.15), lineWidth: chosen ? 2 : 0.5))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
        }
        return CGSize(width: width, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}

/// 系统取色器（「我的颜色」的 ＋）
struct SystemColorPicker: UIViewControllerRepresentable {
    let onPick: (UIColor) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIColorPickerViewController {
        let controller = UIColorPickerViewController()
        controller.supportsAlpha = false
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: UIColorPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIColorPickerViewControllerDelegate {
        let parent: SystemColorPicker
        init(_ parent: SystemColorPicker) { self.parent = parent }

        func colorPickerViewControllerDidFinish(_ controller: UIColorPickerViewController) {
            parent.onPick(controller.selectedColor)
            parent.dismiss()
        }
    }
}

// MARK: - 字体选择

struct TitleFontPicker: View {
    let selection: String
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0
    @State private var fonts: [ImportedFont] = []
    @State private var importing = false
    @State private var search = ""

    private let systemFonts: [(String, String)] = [
        ("system", "系统字体（苹方）"), ("serif", "宋体"), ("STKaitiSC-Regular", "楷体"),
        ("STHeitiSC-Medium", "黑体"), ("HiraMinProN-W3", "明朝"), ("Georgia", "Georgia"), ("Avenir-Medium", "Avenir"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索 \(fonts.count) 个字体", text: $search)
            }
            .padding(.horizontal, 12).frame(height: 38)
            .background(Color.primary.opacity(0.06), in: Capsule())
            GlassSegmented(options: [(0, "默认"), (1, "系统"), (2, "推荐")], selection: $tab)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch tab {
                    case 0:
                        row("", "未设置（跟随默认）")
                        if fonts.isEmpty {
                            emptyState
                        } else {
                            ForEach(fonts.filter { search.isEmpty || $0.displayName.localizedCaseInsensitiveContains(search) }) { font in
                                row(font.postScriptName, font.displayName)
                            }
                        }
                    case 1:
                        ForEach(systemFonts, id: \.0) { item in row(item.0, item.1) }
                    default:
                        emptyState
                    }
                }
            }
        }
        .padding(16)
        .themePage(.settings)
        .navigationTitle("字体选择")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { importing = true } label: { Image(systemName: "plus") }
            }
        }
        .onAppear { fonts = FontStore.list() }
        .fileImporter(isPresented: $importing, allowedContentTypes: FontStore.fontTypes) { result in
            guard case .success(let url) = result else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            _ = try? FontStore.importFont(from: url)
            fonts = FontStore.list()
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "textformat").font(.system(size: 28)).foregroundStyle(.secondary)
            Text("还没有自定义字体").font(.subheadline)
            Text("导入自己的字体文件，支持 ttf、otf、ttc 格式").font(.caption).foregroundStyle(.secondary)
            Button { importing = true } label: { Label("导入字体", systemImage: "plus") }.buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private func row(_ value: String, _ title: String) -> some View {
        Button {
            onPick(value)
            dismiss()
        } label: {
            HStack {
                Text(title)
                    .font(value.isEmpty || value == "system" || value == "serif" ? .body : .custom(value, size: 17))
                Spacer()
                RadioMark(selected: selection == value)
            }
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 图库（标题资源）

struct TitleGallerySheet: View {
    let onPick: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var names: [String] = []
    @State private var picks: [PhotosPickerItem] = []
    @State private var search = ""
    @State private var showsInfo = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索 \(names.count) 张图片", text: $search)
                }
                .padding(.horizontal, 12).frame(height: 38)
                .background(Color.primary.opacity(0.06), in: Capsule())
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                    PhotosPicker(selection: $picks, maxSelectionCount: 20, matching: .images) {
                        Image(systemName: "plus").font(.title3).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 100)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    }
                    Button { onPick(nil); dismiss() } label: {
                        Text("无").foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 100)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    ForEach(names.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }, id: \.self) { name in
                        Button { onPick(name); dismiss() } label: {
                            Group {
                                if let image = ReaderTitleStyleStore.assetImage(name) {
                                    Image(uiImage: image).resizable().scaledToFill()
                                } else {
                                    Color.secondary.opacity(0.2)
                                }
                            }
                            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 100, maxHeight: 100)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(role: .destructive) {
                                try? FileManager.default.removeItem(at: ReaderTitleStyleStore.assetDirectory.appendingPathComponent(name))
                                reload()
                            } label: { Label("删除", systemImage: "trash") }
                        }
                    }
                }
            }
            .padding(16)
        }
        .themePage(.settings)
        .navigationTitle("我的图库")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showsInfo = true } label: { Image(systemName: "questionmark.circle") }
            }
        }
        .alert("我的图库", isPresented: $showsInfo) {
            Button("好", role: .cancel) {}
        } message: {
            Text("这里的图片用于标题背景和头图。点 ＋ 从相册导入，长按图片可以删除。")
        }
        .onAppear(perform: reload)
        .onChange(of: picks) { _, items in
            guard !items.isEmpty else { return }
            Task {
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        _ = ReaderTitleStyleStore.saveAsset(data)
                    }
                }
                picks = []
                reload()
            }
        }
    }

    private func reload() {
        let directory = ReaderTitleStyleStore.assetDirectory
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey])) ?? []
        names = files.filter { ["png", "jpg", "jpeg", "webp", "heic"].contains($0.pathExtension.lowercased()) }
            .sorted {
                let a = (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                return a > b
            }
            .map(\.lastPathComponent)
    }
}

// MARK: - CSS 参考

struct TitleCSSReference: View {
    @Environment(\.dismiss) private var dismiss
    @State private var open: Set<String> = ["文字"]
    @State private var copied: String?

    /// (属性, 说明, 是否「属性: 值」的写法)
    private static let groups: [(String, [(String, String, Bool)])] = [
        ("文字", [
            ("color", "#FFB800 | rgba(255,184,0,.8) | {primaryColor}", true),
            ("font-weight", "normal | 400 | 700 | bold", true),
            ("reeden-font-bold", "1–9，阅读页的描边加粗等级", true),
            ("font-style", "normal | italic", true),
            ("font-size", "14px | 1em | 1.1rem", true),
            ("font-family", "\"Source Han Serif SC\", serif", true),
            ("font-variant", "normal | small-caps", true),
            ("line-height", "1.5 | 24px", true),
            ("letter-spacing", "0.3em | 1px | -0.5px", true),
            ("text-align", "left | center | right | justify", true),
            ("text-indent", "0 | 2em", true),
            ("text-transform", "none | uppercase | lowercase | capitalize", true),
            ("white-space", "normal | nowrap", true),
            ("text-shadow", "0 1px 2px rgba(0,0,0,.18)，可写多层", true),
            ("-webkit-text-stroke", "1px #000000，文字描边", true),
            ("-webkit-text-stroke-width", "1px | 0.06em", true),
            ("-webkit-text-stroke-color", "#000000 | {primaryColor}", true),
        ]),
        ("下划线与着重号", [
            ("text-decoration", "underline | line-through，可连写样式和颜色，如 underline wavy {primaryColor}", true),
            ("text-decoration-line", "underline | line-through", true),
            ("text-decoration-style", "solid | wavy | dashed | dotted | double", true),
            ("text-decoration-color", "#22C55E | {primaryColor} | {roleColor}", true),
            ("text-decoration-thickness", "2px | 0.1em，线的粗细", true),
            ("text-underline-offset", "0.2em，下划线离文字的距离", true),
            ("text-emphasis", "filled dot {accentColor}，着重号，也可加 -webkit- 前缀", true),
            ("text-emphasis-style", "filled dot | open circle | sesame", true),
            ("text-emphasis-color", "{accentColor}", true),
            ("text-emphasis-position", "over | under", true),
        ]),
        ("背景与图片", [
            ("background-color", "#FFF3C4 | {primaryColor|a:0.15}", true),
            ("background", "简写：图片 位置 / 尺寸 平铺 颜色，多层用逗号隔开，颜色写在最后一层", true),
            ("background-image", "url(\"reeden://bg/xxx\")，图库图片", true),
            ("background-image", "url(builtin:gem)，内置装饰素材", true),
            ("builtin:名字", "内置装饰素材，CSS 写 url(builtin:名字)，「替换为」写 <img src=\"名字\">：bubble-pink、bubble-white、tag、scroll、torn、banner、note-card、avatar、gem、bell、pin、sakura、boom、quote-left、quote-right、pencil、ornament、flourish、cap-frame、emoji-smile、emoji-cry、emoji-wow、comment-bubble", false),
            ("var(--reeden-head-image)", "本章的章节头图（标题样式开了头图时），逗号后写没插头图的章用的图，如 var(--reeden-head-image, none)", false),
            ("background-position", "left top | center | right center", true),
            ("background-repeat", "no-repeat | repeat", true),
            ("background-size", "cover | contain | auto | 100% 100% | 1em", true),
            ("reeden-background-height", "half | 50% | full | 100%，半高荧光笔 half", true),
            ("reeden-background-nine-slice", "10 20 30 40，背景图 9-Slice 拉伸区域", true),
            ("reeden-background-nine-slice-scale", "100%，9-Slice 边框画多粗", true),
            ("reeden-background-nine-slice-basis", "bubble（跟字缩放）| card（铺满整块）", true),
        ]),
        ("渐变与阴影", [
            ("background-image", "linear-gradient(...) | radial-gradient(...)", true),
            ("background-clip", "text，文字渐变用；普通背景渐变不要加", true),
            ("-webkit-background-clip", "text，文字渐变兼容写法", true),
            ("-webkit-text-fill-color", "transparent，配合文字渐变", true),
            ("box-shadow", "0 2px 8px rgba(15, 23, 42, .20)", true),
            ("color + background-image + background-clip", "文字渐变组合", false),
            ("display:inline + background-image", "行内背景渐变，不要加 background-clip:text", false),
            ("display:inline + box-shadow", "行内阴影", false),
            ("display:block + box-shadow", "块级阴影", false),
            ("display:block + background-image", "块级背景渐变", false),
        ]),
        ("边框、圆角与轮廓线", [
            ("border", "1px solid #22C55E", true),
            ("border-left / right / top / bottom", "4px solid #94A3B8，单边边框", false),
            ("border-width", "1px | 1px 1px 3px", true),
            ("border-style", "solid | dashed | dotted | double", true),
            ("border-color", "{mutedColor}", true),
            ("border-bottom-width", "3px，单边的 -width / -style / -color 都能写", true),
            ("border-radius", "12px | 0.3em | 999px", true),
            ("border-top-left-radius", "0.2em，四个角可单独写", true),
            ("box-decoration-break", "clone | slice，行内跨行时每行是否各画完整边框", true),
            ("outline", "1.5px solid {primaryColor}，不占位置", true),
            ("outline-width / style / color", "轮廓线长写", false),
            ("outline-offset", "2px", true),
        ]),
        ("内边距与外边距", [
            ("padding", "4px 10px", true),
            ("padding-left / right / top / bottom", "8px", false),
            ("margin", "4px 8px", true),
            ("margin-left / right", "8px | auto", false),
            ("margin-top / bottom", "8px，行内块和块级生效，行内不生效", false),
        ]),
        ("展示与尺寸", [
            ("display", "inline | inline-block | block，留空时自动判断，其他值按 inline", true),
            ("float", "left | right，用于首字下沉等环绕效果", true),
            ("opacity", "0–1", true),
            ("width / min-width / max-width", "fit-content | 78% | 6em", false),
            ("height / min-height / max-height", "2em", false),
            ("vertical-align", "middle | top | -0.1em，行内块的上下位置", true),
            ("宽高、垂直对齐", "只对行内块和块级生效", false),
        ]),
        ("变换与动画", [
            ("transform", "rotate(-8deg) | scale(1.2) | translateY(-0.1em)，只画不排，要配 inline-block", true),
            ("transform-origin", "center | left bottom", true),
            ("animation", "reeden-breathe 2.4s ease-in-out infinite", true),
            ("animation-name / duration / timing-function / delay", "动画长写", false),
            ("animation-iteration-count / direction / fill-mode / play-state", "动画长写", false),
            ("内置动画", "reeden-breathe | blink | shake | float | rainbow | pop | spin | fade-in | sweep", false),
            ("@keyframes 名字 { … }", "自定义动画，只播透明度、颜色、背景色和变换", false),
        ]),
        ("分块样式", [
            (".名字 { … }", "只作用于正则命名分组 (?<名字>…) 或「替换为」里 class 同名的部分", false),
            ("img / ruby / rt { … }", "「替换为」换出来的图片、注音，注音小字是 rt", false),
            ("<img src=\"…\" size=\"text\">", "「替换为」里插图：src 写图库图片或内置素材名；size 是 text（一个字高）、line（占满一行宽）、original（原图大小）；alt 是图片在正文里算作的文字", false),
            (".first-para / .last-para { … }", "命中跨多段时的第一段、最后一段", false),
        ]),
        ("动态颜色占位符", [
            ("{textColor}", "当前主题文字色", false),
            ("{backgroundColor}", "当前主题背景色", false),
            ("{primaryColor}", "当前主题强调色", false),
            ("{accentColor}", "同 {primaryColor}", false),
            ("{mutedColor}", "次要文字色，介于文字色和背景色之间", false),
            ("{roleColor}", "命中角色的颜色，没有角色颜色时回退到文字色或强调色", false),
            ("{primaryColor|a:0.15}", "任一占位符加 |a:不透明度，做浅色底", false),
        ]),
    ]

    /// 复制的内容：属性写成「属性: 第一个示例值;」，其余复制原文
    private static func snippet(_ item: (String, String, Bool)) -> String {
        guard item.2 else { return item.0 }
        let name = item.0.components(separatedBy: " / ").first ?? item.0
        var value = item.1.components(separatedBy: "，").first ?? item.1
        value = value.components(separatedBy: "；").first ?? value
        if name != "background-image" || !value.contains("gradient") {
            value = value.components(separatedBy: " | ").first ?? value
        }
        return "\(name): \(value.trimmingCharacters(in: .whitespaces));"
    }

    var body: some View {
        TitleCardDialog(title: "CSS 文本") {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Self.groups, id: \.0) { group in
                        VStack(alignment: .leading, spacing: 0) {
                            Button {
                                withAnimation(.snappy) {
                                    if open.contains(group.0) { open.remove(group.0) } else { open.insert(group.0) }
                                }
                            } label: {
                                HStack {
                                    Text(group.0).font(.headline)
                                    Spacer()
                                    Image(systemName: open.contains(group.0) ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                                }
                                .frame(minHeight: 50)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if open.contains(group.0) {
                                ForEach(Array(group.1.enumerated()), id: \.offset) { _, item in
                                    HStack(alignment: .top, spacing: 12) {
                                        (Text(item.0).fontWeight(.semibold).foregroundColor(.primary)
                                         + Text(item.2 ? ": " : "  ").foregroundColor(.secondary)
                                         + Text(item.1).foregroundColor(.secondary))
                                            .font(.subheadline)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: 0)
                                        Button {
                                            let text = Self.snippet(item)
                                            UIPasteboard.general.string = text
                                            withAnimation { copied = text }
                                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                                                withAnimation { if copied == text { copied = nil } }
                                            }
                                        } label: {
                                            Image(systemName: "doc.on.doc").font(.system(size: 15)).foregroundStyle(.primary)
                                                .frame(width: 30, height: 30)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("复制 \(item.0)")
                                    }
                                    .padding(.vertical, 7)
                                }
                                .padding(.bottom, 8)
                            }
                        }
                        .padding(.horizontal, 16)
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.primary.opacity(0.1), lineWidth: 1))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }
            .overlay(alignment: .bottom) {
                if let copied {
                    Text("已复制 \(copied)").font(.footnote).lineLimit(1)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 8)
                        .transition(.opacity)
                }
            }
        } footer: {
            HStack {
                Spacer()
                Button { dismiss() } label: {
                    Text("确定").font(.body.weight(.semibold)).foregroundStyle(Color(uiColor: .systemBackground))
                        .padding(.horizontal, 22).padding(.vertical, 11)
                        .background(Color.primary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
    }
}

// MARK: - ⋯ 菜单里的弹窗

struct TitleOverrideSheet: View {
    let bookID: String?
    let themeID: String
    let themeName: String
    @ObservedObject private var library = TitleStyleLibrary.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        MinePage(title: "单独设置") {
            Text("打开后这一层用自己的标题样式，不跟随下一层").font(.footnote).foregroundStyle(.secondary)
            MinePageSection(title: nil) {
                if let bookID {
                    Toggle(isOn: Binding(get: { library.data.bookStyles[bookID] != nil }, set: { on in
                        library.update { data in
                            if on { data.bookStyles[bookID] = data.selectedID ?? "" } else { data.bookStyles.removeValue(forKey: bookID) }
                        }
                    })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("本书单独设置")
                            Text("关闭时跟随当前主题").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    MinePageDivider()
                }
                Toggle(isOn: Binding(get: { library.data.themeStyles[themeID] != nil }, set: { on in
                    library.update { data in
                        if on { data.themeStyles[themeID] = data.selectedID ?? "" } else { data.themeStyles.removeValue(forKey: themeID) }
                    }
                })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("当前主题单独设置（\(themeName)）")
                        Text("关闭时跟随全局").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if bookID == nil {
                Text("从阅读页打开标题样式时，还可以给本书单独设置").font(.caption).foregroundStyle(.secondary)
            }
        }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
    }
}

struct TitleRegexSheet: View {
    let bookID: String?
    @ObservedObject private var library = TitleStyleLibrary.shared
    @ObservedObject private var store = ReaderTitleStyleStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var bookRule = ""
    @State private var globalRule = ""
    @State private var sample = ""

    var body: some View {
        MinePage(title: "标题拆分规则") {
            Text("使用同一套规则把章节标题拆分为章节序号和标题文本").font(.footnote).foregroundStyle(.secondary)
            if bookID != nil {
                MinePageSection(title: "本书规则", footer: "留空时继承全局规则") {
                    TextField("输入正则表达式", text: $bookRule, axis: .vertical)
                        .font(.system(size: 13, design: .monospaced))
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .lineLimit(2...6)
                }
            }
            MinePageSection(title: "全局规则", footer: "所有未单独配置的书籍共用此规则。捕获组 1 为章节序号，捕获组 2 为标题文本") {
                HStack(alignment: .top) {
                    TextField("输入正则表达式", text: $globalRule, axis: .vertical)
                        .font(.system(size: 13, design: .monospaced))
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .lineLimit(2...8)
                    Button { globalRule = ReaderTitleStyleConfig.defaultRegex } label: {
                        Image(systemName: "arrow.counterclockwise")
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            MinePageSection(title: "测试拆分") {
                TextField("输入完整章节标题，例如：第十二章 灯塔来信", text: $sample)
                if !sample.isEmpty {
                    MinePageDivider()
                    let rule = bookRule.isEmpty ? globalRule : bookRule
                    let parts = ReaderTitleRenderer.split(sample, regex: rule)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("章节序号：\(parts.number.isEmpty ? "（无）" : parts.number)")
                        Text("标题文本：\(parts.name.isEmpty ? "（无）" : parts.name)")
                    }
                    .font(.footnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                }
            }
        }
        .onAppear {
            globalRule = store.config.numberRegex
            if let bookID { bookRule = library.data.bookRegex[bookID] ?? "" }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .topBarTrailing) {
                Button("保存") {
                    let rule = globalRule.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !rule.isEmpty, (try? NSRegularExpression(pattern: rule)) != nil {
                        store.update { $0.numberRegex = rule }
                    }
                    if let bookID {
                        let value = bookRule.trimmingCharacters(in: .whitespacesAndNewlines)
                        library.update { data in
                            if value.isEmpty || (try? NSRegularExpression(pattern: value)) == nil {
                                data.bookRegex.removeValue(forKey: bookID)
                            } else {
                                data.bookRegex[bookID] = value
                            }
                        }
                    }
                    dismiss()
                }
                .fontWeight(.semibold)
            }
        }
    }
}

struct TitleBookTypeSheet: View {
    @ObservedObject private var library = TitleStyleLibrary.shared
    @Environment(\.dismiss) private var dismiss
    private let options = ["全部书籍", "精排书籍（EPUB 等）", "纯文本书籍（TXT 等）"]

    var body: some View {
        MinePage(title: "生效书籍类型") {
            Text("全局和主题的标题样式只用在哪类书上，本书单独设置的不受限制").font(.footnote).foregroundStyle(.secondary)
            MinePageSection(title: nil) {
                ForEach(options.indices, id: \.self) { index in
                    if index > 0 { MinePageDivider() }
                    Button { library.update { $0.bookType = index } } label: {
                        HStack {
                            Text(options[index])
                            Spacer()
                            RadioMark(selected: library.data.bookType == index)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
    }
}

struct TitleGroupsSheet: View {
    @ObservedObject private var library = TitleStyleLibrary.shared
    @Environment(\.dismiss) private var dismiss
    @State private var naming = false
    @State private var newName = ""

    var body: some View {
        List {
            if library.groups.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray").font(.title2).foregroundStyle(.secondary)
                    Text("还没有分组").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
                .listRowBackground(Color.clear)
            }
            ForEach(library.groups, id: \.self) { group in
                Text(group)
            }
            .onMove { from, to in library.update { $0.groups.move(fromOffsets: from, toOffset: to) } }
            .onDelete { offsets in
                library.update { data in
                    let removed = offsets.map { data.groups[$0] }
                    data.groups.remove(atOffsets: offsets)
                    for index in data.styles.indices where removed.contains(data.styles[index].group) { data.styles[index].group = "" }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .themePage(.settings)
        .navigationTitle("分组管理")
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.editMode, .constant(.active))
        .safeAreaInset(edge: .top) {
            Text("长按以拖拽排序").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { Button("完成") { dismiss() } }
            ToolbarItem(placement: .topBarTrailing) {
                Button { newName = ""; naming = true } label: { Image(systemName: "plus") }
            }
        }
        .alert("新建分组", isPresented: $naming) {
            TextField("分组名称", text: $newName)
            Button("取消", role: .cancel) {}
            Button("创建") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { return }
                library.update { if !$0.groups.contains(name) { $0.groups.append(name) } }
            }
        }
    }
}
