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

    enum ColorTarget: Identifiable, Hashable {
        case text, background, stroke, shadow, border, cssInsert
        var id: Self { self }
        var title: String {
            switch self {
            case .text: return "文字颜色"
            case .background: return "背景颜色"
            case .stroke: return "描边颜色"
            case .shadow: return "阴影颜色"
            case .border: return "边框颜色"
            case .cssInsert: return "颜色"
            }
        }
    }

    enum GalleryTarget: Identifiable, Hashable {
        case background, header, cssInsert
        var id: Self { self }
    }

    private var regex: String { ReaderTitleStyleStore.shared.config.numberRegex }
    private var palette: TitleColorPalette { TitleColorPalette(style: settings.layoutStyle(systemDark: systemDark)) }
    private var parts: [(value: Int, title: String)] {
        var list: [(value: Int, title: String)] = [(0, "整体")]
        if style.type != 0 { list.append((1, "序号")) }
        list.append((2, "章名"))
        list.append((3, style.header.enabled ? "头图 ●" : "头图"))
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
                    GlassSegmented(options: parts, selection: $part)
                    if part == 3 {
                        headerEditor
                    } else {
                        GlassSegmented(options: [(0, "常规"), (1, "边框"), (2, "边距"), (3, "CSS")], selection: $section)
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
        .sheet(item: $colorTarget) { target in
            TitleColorSheet(title: target.title, initial: currentColor(target), palette: palette) { value in
                applyColor(value, to: target)
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showsCSSReference) {
            NavigationStack { TitleCSSReference { snippet in insertCSS(snippet) } }
        }
        .sheet(isPresented: $fontTarget) {
            NavigationStack {
                TitleFontPicker(selection: box.wrappedValue.font) { name in
                    if section == 3 {
                        if let family = TitleCSS.fontFamily(name) { insertCSS("font-family: \"\(family)\";") }
                    } else {
                        box.wrappedValue.font = name
                    }
                }
            }
        }
        .sheet(item: $galleryTarget) { target in
            NavigationStack {
                TitleGallerySheet { name in
                    switch target {
                    case .background: box.wrappedValue.backgroundImage = name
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

    // MARK: 常规

    @ViewBuilder private var generalSection: some View {
        let isBox = part == 0
        MinePageSection(title: nil) {
            if !isBox {
                colorRow("文字颜色", box.wrappedValue.textColor, target: .text)
                MinePageDivider()
            }
            colorRow("背景颜色", box.wrappedValue.backgroundColor, target: .background)
            MinePageDivider()
            Button { galleryTarget = .background } label: {
                HStack {
                    Text("背景图片")
                    if box.wrappedValue.backgroundImage != nil {
                        Button { box.wrappedValue.backgroundImage = nil } label: {
                            Image(systemName: "arrow.counterclockwise").font(.system(size: 13))
                        }.buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let name = box.wrappedValue.backgroundImage, let image = ReaderTitleStyleStore.assetImage(name) {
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
            if box.wrappedValue.backgroundImage != nil {
                MinePageDivider()
                PopoverPickerRow(title: "图片用法", options: [(0, "作为背景"), (1, "显示成图片（隐藏文字，原文不变）")],
                                 selection: box.imageUsage)
                MinePageDivider()
                PopoverPickerRow(title: "背景图片适配", options: TitleBox.imageFits.enumerated().map { ($0.offset, $0.element) },
                                 selection: box.imageFit)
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
                                 selection: box.decoration)
                MinePageDivider()
                Button { fontTarget = true } label: {
                    HStack {
                        Text("字体")
                        Spacer()
                        Text(fontName(box.wrappedValue.font)).foregroundStyle(.secondary).lineLimit(1)
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            MinePageDivider()
            PopoverPickerRow(title: "对齐", options: TitleBox.aligns.enumerated().map { ($0.offset, $0.element) }, selection: box.align)
            if !isBox {
                MinePageDivider()
                Toggle("斜体", isOn: box.italic)
                MinePageDivider()
                ValueSlider(title: "字号", value: box.fontSize, range: 0...72, step: 1, format: { $0 == 0 ? "默认" : ValueSlider.integer($0) })
                MinePageDivider()
                ValueSlider(title: "字重", value: box.weight, range: 0...9, step: 1, format: { $0 == 0 ? "默认" : ValueSlider.integer($0) })
                MinePageDivider()
                ValueSlider(title: "加粗", value: box.bold, range: 0...9, step: 1, format: { ValueSlider.integer($0) })
                MinePageDivider()
                ValueSlider(title: "字间距", value: box.letterSpacing, range: -4...20, step: 0.5, format: ValueSlider.decimals(1))
            }
        }
        if !isBox {
            MinePageSection(title: "文字效果") {
                ValueSlider(title: "描边宽度", value: box.strokeWidth, range: 0...6, step: 0.5, format: ValueSlider.decimals(1))
                MinePageDivider()
                colorRow("描边颜色", box.wrappedValue.strokeColor, target: .stroke)
                MinePageDivider()
                ValueSlider(title: "阴影强度", value: box.shadowStrength, range: 0...12, step: 1, format: { ValueSlider.integer($0) })
                MinePageDivider()
                colorRow("阴影颜色", box.wrappedValue.shadowColor, target: .shadow)
            }
        }
    }

    private func fontName(_ value: String) -> String {
        switch value {
        case "": return "未设置"
        case "system": return "系统字体"
        case "serif": return "宋体"
        default: return FontStore.list().first { $0.postScriptName == value }?.displayName ?? value
        }
    }

    private func colorRow(_ title: String, _ value: TitleColor?, target: ColorTarget) -> some View {
        Button { colorTarget = target } label: {
            HStack {
                Text(title)
                Spacer()
                if let value {
                    Circle().fill(Color(uiColor: value.resolve(palette))).frame(width: 14, height: 14)
                        .overlay(Circle().stroke(Color.primary.opacity(0.2), lineWidth: 0.5))
                    Text(value.label(palette)).foregroundStyle(.secondary).font(.subheadline.monospacedDigit())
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
        case .text: return box.wrappedValue.textColor
        case .background: return box.wrappedValue.backgroundColor
        case .stroke: return box.wrappedValue.strokeColor
        case .shadow: return box.wrappedValue.shadowColor
        case .border: return box.wrappedValue.borderColor
        case .cssInsert: return nil
        }
    }

    private func applyColor(_ value: TitleColor?, to target: ColorTarget) {
        switch target {
        case .text: box.wrappedValue.textColor = value
        case .background: box.wrappedValue.backgroundColor = value
        case .stroke: box.wrappedValue.strokeColor = value
        case .shadow: box.wrappedValue.shadowColor = value
        case .border: box.wrappedValue.borderColor = value
        case .cssInsert:
            if let value { insertCSS("color: \(TitleCSS.hex(value.resolve(palette)));") }
        }
    }

    // MARK: 边框、边距

    @ViewBuilder private var borderSection: some View {
        MinePageSection(title: nil) {
            ValueSlider(title: "边框宽度", value: box.borderWidth, range: 0...10, step: 0.5, format: ValueSlider.decimals(1))
            MinePageDivider()
            ValueSlider(title: "圆角", value: box.borderRadius, range: 0...40, step: 1, format: { ValueSlider.integer($0) })
            MinePageDivider()
            colorRow("边框颜色", box.wrappedValue.borderColor, target: .border)
        }
    }

    @ViewBuilder private var spacingSection: some View {
        if part != 0 {
            MinePageSection(title: nil) {
                PopoverPickerRow(title: "段落缩进", options: [(-1, "默认"), (0, "不缩进"), (1, "1 字"), (2, "2 字"), (3, "3 字"), (4, "4 字")],
                                 selection: box.indent)
            }
        }
        MinePageSection(title: "内边距") {
            edgeSlider("左内边距", \.padding, 0)
            MinePageDivider()
            edgeSlider("右内边距", \.padding, 1)
            MinePageDivider()
            edgeSlider("上内边距", \.padding, 2)
            MinePageDivider()
            edgeSlider("下内边距", \.padding, 3)
        }
        MinePageSection(title: "外边距") {
            edgeSlider("左外边距", \.margin, 0)
            MinePageDivider()
            edgeSlider("右外边距", \.margin, 1)
            MinePageDivider()
            edgeSlider("上外边距", \.margin, 2)
            MinePageDivider()
            edgeSlider("下外边距", \.margin, 3)
        }
    }

    private func edgeSlider(_ title: String, _ path: WritableKeyPath<TitleBox, [Double]>, _ index: Int) -> some View {
        ValueSlider(title: title, value: Binding(get: { box.wrappedValue[keyPath: path][index] },
                                                 set: { box.wrappedValue[keyPath: path][index] = $0 }),
                    range: 0...80, step: 1, format: { ValueSlider.integer($0) })
    }

    // MARK: CSS

    @ViewBuilder private var cssSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("自定义 CSS").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button { showsCSSReference = true } label: { Image(systemName: "questionmark.circle") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    if box.wrappedValue.css.isEmpty {
                        Text("例如：display: inline; background-color: #FFF3C4; padding: 0.1em 0.5em; border-radius: 999px;")
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 5).padding(.vertical, 8)
                    }
                    TextEditor(text: box.css)
                        .font(.system(size: 13, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 180)
                }
                Divider()
                HStack(spacing: 16) {
                    Button { fontTarget = true } label: { Label("字体", systemImage: "textformat") }
                    Button { colorTarget = .cssInsert } label: { Label("颜色", systemImage: "paintpalette") }
                    Button { galleryTarget = .cssInsert } label: { Label("图片", systemImage: "photo") }
                    Button { box.wrappedValue.css = beautify(box.wrappedValue.css) } label: { Label("美化", systemImage: "curlybraces") }
                    Spacer()
                    Text("\(max(box.wrappedValue.css.components(separatedBy: "\n").count, 1)) 行")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .font(.caption)
                .buttonStyle(.plain)
                .padding(.vertical, 8)
            }
            .padding(10)
            .glassPanel(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text("目前仅支持部分 CSS 属性与语法，未支持的内容会自动忽略").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func insertCSS(_ snippet: String) {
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
    let onDone: (TitleColor?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var value: TitleColor?
    @State private var alpha = 100.0
    @State private var custom = Color.red
    @AppStorage("titleStyle.myColors") private var myColorsRaw = ""

    private static let common = ["000000", "FFFFFF", "E53935", "43A047", "1E88E5", "8E24AA", "F4511E", "D81B60", "00ACC1", "6D4C41", "FDD835"]

    private var myColors: [String] { myColorsRaw.split(separator: ",").map(String.init).filter { $0.count == 6 } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.headline)
                        Text(value?.label(palette) ?? "未设置").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                Text("命中示例文本")
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .foregroundStyle(Color(uiColor: palette.text))
                    .background(Color(uiColor: value?.resolve(palette) ?? .clear), in: Capsule())
                    .overlay(Capsule().stroke(Color(uiColor: value?.resolve(palette) ?? palette.muted), lineWidth: 1))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Color(uiColor: palette.background), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text("主题色").font(.footnote.weight(.semibold))
                        Text("跟随阅读主题变化").font(.caption).foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 8)], spacing: 8) {
                        tokenButton(nil, "未设置")
                        ForEach(TitleColor.tokens, id: \.id) { token in tokenButton(token.id, token.name) }
                    }
                }
                ValueSlider(title: "透明度", value: Binding(get: { alpha }, set: { newValue in
                    alpha = newValue
                    if value != nil { value?.alpha = newValue / 100 }
                }), range: 0...100, step: 1, format: { ValueSlider.integer($0) })
                HStack(spacing: 8) {
                    ForEach([100.0, 50, 25, 12, 8], id: \.self) { preset in
                        Button("\(Int(preset))") {
                            alpha = preset
                            if value != nil { value?.alpha = preset / 100 }
                        }
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(alpha == preset ? Color.primary : Color.primary.opacity(0.08), in: Capsule())
                        .foregroundStyle(alpha == preset ? Color(uiColor: .systemBackground) : Color.primary)
                        .buttonStyle(.plain)
                    }
                }
                Text("常用颜色").font(.footnote.weight(.semibold))
                swatches(Self.common)
                HStack {
                    Text("我的颜色").font(.footnote.weight(.semibold))
                    Spacer()
                    ColorPicker("", selection: $custom, supportsOpacity: false).labelsHidden()
                    Button("添加") {
                        let hex = UIColor(custom).readerHex
                        var list = myColors.filter { $0 != hex }
                        list.insert(hex, at: 0)
                        myColorsRaw = list.prefix(24).joined(separator: ",")
                        value = .fixed(hex, alpha / 100)
                    }
                    .font(.footnote)
                }
                if !myColors.isEmpty { swatches(myColors) }
            }
            .padding(20)
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Spacer()
                Button("取消") { dismiss() }.buttonStyle(.bordered)
                Button("确定") { onDone(value); dismiss() }.buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
        }
        .onAppear {
            value = initial
            alpha = (initial?.alpha ?? 1) * 100
        }
    }

    private func tokenButton(_ token: String?, _ name: String) -> some View {
        let selected = token == nil ? value == nil : value?.token == token
        return Button {
            if let token {
                value = .theme(token, alpha / 100)
            } else {
                value = nil
            }
        } label: {
            HStack(spacing: 5) {
                if let token {
                    Circle().fill(Color(uiColor: TitleColor.theme(token).resolve(palette))).frame(width: 10, height: 10)
                        .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 0.5))
                }
                Text(name).font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: 30)
            .background(RoundedRectangle(cornerRadius: 8).stroke(selected ? Color.primary : Color.primary.opacity(0.15),
                                                                 lineWidth: selected ? 1.5 : 1))
        }
        .buttonStyle(.plain)
    }

    private func swatches(_ list: [String]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 28), spacing: 10)], spacing: 10) {
            ForEach(list, id: \.self) { hex in
                Button { value = .fixed(hex, alpha / 100) } label: {
                    Circle().fill(Color(uiColor: UIColor(readerHex: hex) ?? .black)).frame(width: 26, height: 26)
                        .overlay(Circle().stroke(value?.token == nil && value?.hex == hex ? Color.primary : Color.primary.opacity(0.15),
                                                 lineWidth: value?.token == nil && value?.hex == hex ? 2 : 0.5))
                }
                .buttonStyle(.plain)
            }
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
    let onInsert: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var open: Set<String> = ["文字"]

    private static let groups: [(String, [(String, String)])] = [
        ("文字", [
            ("color: #FFB800;", "文字颜色，可写 #RRGGBB、#RRGGBBAA、rgba(255,184,0,.8) 或 {primaryColor}"),
            ("font-weight: 700;", "normal | 400 | 700 | bold"),
            ("-zj-font-bold: 3;", "1–9，阅读页的描边加粗等级"),
            ("font-style: italic;", "normal | italic"),
            ("font-size: 1.2em;", "14px | 1em | 1.1rem"),
            ("font-family: \"STSongti-SC-Regular\";", "已安装或导入字体的名称"),
            ("line-height: 1.5;", "1.5 | 24px"),
            ("letter-spacing: 0.3em;", "0.3em | 1px | -0.5px"),
            ("text-align: center;", "left | center | right | justify"),
            ("text-indent: 2em;", "0 | 2em"),
            ("text-shadow: 0 1px 2px #0000002E;", "可写多层，只用第一层"),
            ("-webkit-text-stroke: 1px #000000;", "文字描边"),
        ]),
        ("下划线与着重号", [
            ("text-decoration: underline;", "underline | line-through"),
            ("text-decoration: underline wavy {primaryColor};", "样式：solid | double | dashed | dotted | wavy"),
        ]),
        ("背景与图片", [
            ("background-color: {primaryColor|a:0.15};", "背景色"),
            ("background-image: url(\"../图片名.png\");", "从「图片」按钮插入图库里的图片"),
            ("background-size: cover;", "cover | contain | 100% 100%"),
        ]),
        ("边框、圆角与轮廓线", [
            ("border: 1px solid #22C55E;", "四边边框"),
            ("border-left: 4px solid {primaryColor};", "单边：border-left / right / top / bottom"),
            ("border-radius: 12px;", "圆角"),
        ]),
        ("内边距与外边距", [
            ("padding: 4px 10px;", "上下 左右"),
            ("padding-left: 8px;", "padding-left / right / top / bottom"),
            ("margin: 8px 0;", "上下 左右"),
            ("margin-top: 8px;", "margin-left / right / top / bottom"),
        ]),
        ("展示与尺寸", [
            ("width: fit-content;", "盒子只包住文字（左右自动留白）"),
            ("width: 78%;", "按正文宽度的百分比"),
            ("display: none;", "隐藏这一部分"),
        ]),
        ("动态颜色占位符", [
            ("{textColor}", "当前主题文字色"),
            ("{backgroundColor}", "当前主题背景色"),
            ("{primaryColor}", "当前主题强调色"),
            ("{accentColor}", "同 {primaryColor}"),
            ("{mutedColor}", "次要文字色，介于文字色和背景色之间"),
            ("{roleColor}", "角色颜色"),
            ("{primaryColor|a:0.15}", "任一占位符加 |a: 可调透明度"),
        ]),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Self.groups, id: \.0) { group in
                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                            if open.contains(group.0) { open.remove(group.0) } else { open.insert(group.0) }
                        } label: {
                            HStack {
                                Text(group.0).font(.subheadline.weight(.semibold))
                                Spacer()
                                Image(systemName: open.contains(group.0) ? "chevron.up" : "chevron.down").font(.system(size: 12))
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if open.contains(group.0) {
                            ForEach(group.1, id: \.0) { item in
                                HStack(alignment: .top) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.0).font(.system(size: 12, design: .monospaced))
                                        Text(item.1).font(.caption2).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button {
                                        UIPasteboard.general.string = item.0
                                        onInsert(item.0)
                                        dismiss()
                                    } label: { Image(systemName: "doc.on.doc").font(.system(size: 13)) }
                                    .buttonStyle(.plain)
                                }
                                .padding(.vertical, 6)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .glassPanel(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            .padding(16)
        }
        .themePage(.settings)
        .navigationTitle("CSS 文本")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("确定") { dismiss() } }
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
