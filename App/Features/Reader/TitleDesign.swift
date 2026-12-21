import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

// 标题样式（新版）：参照 Reeden 的思路，「选一张样式卡片 → 少量参数微调」。
// 一套样式只有几个直观的参数（布局、对齐、装饰、字号字重、间距），由它生成元素组合交给原来的排版代码，
// 阅读页、预览、TXT、EPUB 用同一份渲染。

// MARK: - 模型

struct TitleDesign: Codable, Hashable, Identifiable {
    enum Layout: Int, Codable, CaseIterable {
        case single, numberAbove, nameAbove

        var title: String {
            switch self {
            case .single: return "单行"
            case .numberAbove: return "序号在上"
            case .nameAbove: return "章名在上"
            }
        }
    }

    enum Decoration: Int, Codable, CaseIterable {
        case none, shortLine, doubleLine, sideBar, diamond, dots, block

        /// 装饰选择里列出的（色块不再提供，旧数据仍能读）
        static let choices: [Decoration] = [.none, .shortLine, .doubleLine, .sideBar, .diamond, .dots]

        var title: String {
            switch self {
            case .none: return "无"
            case .shortLine: return "渐隐线"
            case .doubleLine: return "上下线"
            case .sideBar: return "题签竖条"
            case .diamond: return "章徽"
            case .dots: return "墨点"
            case .block: return "色块"
            }
        }

        var icon: String {
            switch self {
            case .none: return "nosign"
            case .shortLine: return "minus"
            case .doubleLine: return "equal"
            case .sideBar: return "text.quote"
            case .diamond: return "sparkle"
            case .dots: return "ellipsis"
            case .block: return "rectangle.fill"
            }
        }
    }

    var id = "custom"
    var name = "自定义"
    var layout = Layout.numberAbove
    /// 0 左 · 1 中 · 2 右
    var align = 1
    var decoration = Decoration.shortLine
    /// 章节名字号（正文的倍数）、字重、字距
    var nameScale = 1.35
    var nameWeight = 600
    var nameSpacing = 0.0
    /// 章节序号字号、不透明度
    var numberScale = 0.72
    var numberOpacity = 0.5
    /// 标题上方、序号与章名之间、与正文之间（pt）
    var topSpacing = 20.0
    var gap = 6.0
    var bottomSpacing = 26.0
    /// 章节头图：图片资源名、取图方式（0 固定第一张 · 1 每章随机一张，同一章不变）、高度（pt）
    var headerEnabled = false
    var headerImages: [String] = []
    var headerMode = 0
    var headerHeight = 150.0
    /// 裁切位置 0 靠上 · 1 居中 · 2 靠下；亮度；宽度占正文比例；头图与标题的间距；章首已有插图时不加
    var headerCrop = 1
    var headerBrightness = 1.0
    var headerWidth = 1.0
    var headerGap = 18.0
    var headerSkipExisting = true
    /// 渐隐蒙版 0 无 · 1 底部 · 2 上下 · 3 四周
    var headerFade = 0
    /// 贴顶出血：铺满屏幕顶部和两边
    var headerBleed = false
    var headerCorner = 10.0

    private enum CodingKeys: String, CodingKey {
        case id, name, layout, align, decoration, nameScale, nameWeight, nameSpacing, numberScale, numberOpacity,
             topSpacing, gap, bottomSpacing, headerEnabled, headerImages, headerMode, headerHeight,
             headerCrop, headerBrightness, headerWidth, headerGap, headerSkipExisting, headerFade, headerBleed, headerCorner
    }

    init(id: String = "custom", name: String = "自定义", layout: Layout = .numberAbove, align: Int = 1,
         decoration: Decoration = .shortLine, nameScale: Double = 1.35, nameWeight: Int = 600, nameSpacing: Double = 0,
         numberScale: Double = 0.72, numberOpacity: Double = 0.5, topSpacing: Double = 20, gap: Double = 6,
         bottomSpacing: Double = 26) {
        self.id = id; self.name = name; self.layout = layout; self.align = align; self.decoration = decoration
        self.nameScale = nameScale; self.nameWeight = nameWeight; self.nameSpacing = nameSpacing
        self.numberScale = numberScale; self.numberOpacity = numberOpacity
        self.topSpacing = topSpacing; self.gap = gap; self.bottomSpacing = bottomSpacing
    }

    /// 缺字段取默认值（老版本存的样式也能读）
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        id = v(.id, id); name = v(.name, name); layout = v(.layout, layout); align = v(.align, align)
        decoration = v(.decoration, decoration); nameScale = v(.nameScale, nameScale); nameWeight = v(.nameWeight, nameWeight)
        nameSpacing = v(.nameSpacing, nameSpacing); numberScale = v(.numberScale, numberScale)
        numberOpacity = v(.numberOpacity, numberOpacity); topSpacing = v(.topSpacing, topSpacing); gap = v(.gap, gap)
        bottomSpacing = v(.bottomSpacing, bottomSpacing); headerEnabled = v(.headerEnabled, headerEnabled)
        headerImages = v(.headerImages, headerImages); headerMode = v(.headerMode, headerMode)
        headerHeight = v(.headerHeight, headerHeight); headerCrop = v(.headerCrop, headerCrop)
        headerBrightness = v(.headerBrightness, headerBrightness); headerWidth = v(.headerWidth, headerWidth)
        headerGap = v(.headerGap, headerGap); headerSkipExisting = v(.headerSkipExisting, headerSkipExisting)
        headerFade = v(.headerFade, headerFade); headerBleed = v(.headerBleed, headerBleed)
        headerCorner = v(.headerCorner, headerCorner)
    }

    /// 生成排版用的元素组合
    var template: ReaderTitleTemplate {
        func make(_ kind: ReaderTitleElementKind, _ key: String) -> ReaderTitleElement {
            var element = ReaderTitleElement(kind: kind)
            element.id = "td-" + key
            element.align = align
            element.marginTop = 0
            element.marginBottom = 0
            return element
        }
        var name = make(.chapterName, "name")
        name.fontScale = nameScale
        name.weight = nameWeight
        name.letterSpacing = nameSpacing
        name.fullTitle = layout == .single
        name.leadingBar = decoration == .sideBar
        var number = make(.chapterNumber, "number")
        number.fontScale = numberScale
        number.opacity = numberOpacity
        number.letterSpacing = 3
        number.weight = 400

        var texts: [ReaderTitleElement]
        switch layout {
        case .single:
            texts = [name]
        case .numberAbove:
            number.marginBottom = gap
            texts = [number, name]
        case .nameAbove:
            name.marginBottom = gap
            texts = [name, number]
        }

        var elements: [ReaderTitleElement]
        switch decoration {
        case .none, .sideBar:
            elements = texts
        case .shortLine:
            // 标题下一道渐隐细线：居中两端隐去，靠左 / 靠右从一侧隐去
            var line = make(.line, "line")
            line.text = align == 1 ? "fade" : (align == 0 ? "fadeRight" : "fadeLeft")
            line.width = align == 1 ? 64 : 72; line.height = 1; line.opacity = 0.55; line.marginTop = 14
            elements = texts + [line]
        case .doubleLine:
            var top = make(.line, "line-top")
            top.text = "fade"; top.width = 200; top.height = 0.8; top.opacity = 0.4; top.marginBottom = 14
            var bottom = make(.line, "line-bottom")
            bottom.text = "fade"; bottom.width = 200; bottom.height = 0.8; bottom.opacity = 0.4; bottom.marginTop = 14
            elements = [top] + texts + [bottom]
        case .diamond:
            var ornament = make(.ornament, "ornament")
            ornament.text = "star"; ornament.width = 120; ornament.height = 0.8; ornament.opacity = 0.5; ornament.marginBottom = 14
            elements = [ornament] + texts
        case .dots:
            var dots = make(.ornament, "dots")
            dots.text = "dots"; dots.width = 40; dots.opacity = 0.4; dots.marginTop = 14
            elements = texts + [dots]
        case .block:
            var block = make(.block, "block")
            block.width = 28; block.height = 4; block.cornerRadius = 2; block.opacity = 0.6; block.marginBottom = 12
            elements = [block] + texts
        }
        if headerEnabled, !headerImages.isEmpty {
            var header = ReaderTitleElement(kind: .image)
            header.id = "td-header"
            header.imageName = headerImages.joined(separator: "|")
            header.text = HeaderSpec(mode: headerMode == 2 ? "random" : (headerMode == 1 ? "rotate" : "fixed"),
                                     crop: headerCrop, brightness: headerBrightness, widthRatio: headerWidth,
                                     skipExisting: headerSkipExisting, fade: headerFade,
                                     bleed: headerBleed).raw
            header.width = 1000
            header.height = headerHeight
            header.cornerRadius = headerBleed ? 0 : headerCorner
            header.align = 1
            header.marginTop = 0
            header.marginBottom = headerGap
            elements.insert(header, at: 0)
        }
        return ReaderTitleTemplate(elements: elements, topSpacing: topSpacing, bottomSpacing: bottomSpacing)
    }

    /// 内置样式
    static let presets: [TitleDesign] = [
        TitleDesign(id: "r-quiet", name: "静页余白", layout: .numberAbove, align: 1, decoration: .shortLine,
                    nameScale: 1.4, nameWeight: 400, nameSpacing: 2, numberScale: 0.68, numberOpacity: 0.45,
                    topSpacing: 48, gap: 12, bottomSpacing: 40),
        TitleDesign(id: "r-tag", name: "左锋题签", layout: .numberAbove, align: 0, decoration: .sideBar,
                    nameScale: 1.3, nameWeight: 600, nameSpacing: 0.5, numberScale: 0.68, numberOpacity: 0.5,
                    topSpacing: 24, gap: 8, bottomSpacing: 28),
        TitleDesign(id: "r-emblem", name: "中央章徽", layout: .numberAbove, align: 1, decoration: .diamond,
                    nameScale: 1.35, nameWeight: 500, nameSpacing: 1.5, numberScale: 0.68, numberOpacity: 0.5,
                    topSpacing: 32, gap: 8, bottomSpacing: 34),
        TitleDesign(id: "r-scroll", name: "书卷双线", layout: .nameAbove, align: 1, decoration: .doubleLine,
                    nameScale: 1.25, nameWeight: 500, nameSpacing: 3, numberScale: 0.66, numberOpacity: 0.45,
                    topSpacing: 26, gap: 6, bottomSpacing: 30),
        TitleDesign(id: "r-ink", name: "墨点", layout: .numberAbove, align: 1, decoration: .dots,
                    nameScale: 1.3, nameWeight: 600, nameSpacing: 1, numberScale: 0.68, numberOpacity: 0.5,
                    topSpacing: 30, gap: 8, bottomSpacing: 32),
        TitleDesign(id: "r-right", name: "右题留白", layout: .numberAbove, align: 2, decoration: .shortLine,
                    nameScale: 1.35, nameWeight: 600, nameSpacing: 1, numberScale: 0.68, numberOpacity: 0.5,
                    topSpacing: 36, gap: 6, bottomSpacing: 34),
        TitleDesign(id: "r-plain", name: "素雅单行", layout: .single, align: 1, decoration: .none,
                    nameScale: 1.25, nameWeight: 500, nameSpacing: 1, topSpacing: 24, gap: 0, bottomSpacing: 28),
    ]
}

extension ReaderTitleStyleStore {
    /// 用一套样式（同时写入浅色、深色）
    func apply(_ design: TitleDesign) {
        update { config in
            config.advanced = true
            config.design = design
            config.presetID = design.id
            config.light = design.template
            config.dark = design.template
        }
    }
}

// MARK: - 设置页

struct ReaderTitleStylePage: View {
    @ObservedObject var settings: ReaderSettings
    let systemDark: Bool
    /// 预览用的章节名：从阅读页进来时是当前章，否则用示例
    var sampleTitle: String? = nil

    @ObservedObject private var store = ReaderTitleStyleStore.shared
    @State private var fonts: [ImportedFont] = []
    @State private var naming = false
    @State private var newName = ""
    @State private var headerPicks: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var transferMessage: String?

    private var config: ReaderTitleStyleConfig { store.config }
    private var previewTitle: String {
        let value = sampleTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? "第一章 江湖夜雨" : value
    }
    /// 正在用的样式参数（旧版元素组合时按「简约居中」编辑）
    private var design: TitleDesign { config.design ?? TitleDesign.presets[0] }
    private var palette: ReaderPalette { settings.effectivePalette(systemDark: systemDark) }

    var body: some View {
        MinePage(title: "标题样式") {
            preview
            MinePageSection(title: "样式", footer: "点卡片直接用上。长按「我的样式」可以删除；右上角 ⋯ 可以导入、导出。") {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    originalCard
                    ForEach(TitleDesign.presets) { item in card(item, removable: false) }
                    ForEach(config.myDesigns) { item in card(item, removable: true) }
                }
                .padding(.vertical, 8)
            }
            if config.advanced {
                // 用在哪些书、保存：和选样式放在一起，不用滑到最底下找
                MinePageSection(title: nil) {
                    PopoverPickerRow(title: "用于", options: [(value: 0, title: "全部书"), (value: 1, title: "仅 TXT"), (value: 2, title: "仅 EPUB、MOBI")],
                                     selection: Binding(get: { config.scope }, set: { value in store.update { $0.scope = value } }))
                    MinePageDivider()
                    Button {
                        newName = ""
                        naming = true
                    } label: {
                        Label("保存为我的样式", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                }
                adjustSections
            } else {
                simpleSection
            }
        }
        .onAppear { fonts = FontStore.list() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        if let url = store.exportDesignFile() { ShareSheet.present(url) } else { transferMessage = "导出失败" }
                    } label: { Label("导出当前样式", systemImage: "square.and.arrow.up") }
                    Button { importing = true } label: { Label("导入样式文件", systemImage: "square.and.arrow.down") }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .plainText, .data]) { result in
            guard case .success(let url) = result else { return }
            transferMessage = store.importDesign(from: url) ? "已导入并用上，已加到「我的样式」" : "这个文件不是标题样式"
        }
        .alert(transferMessage ?? "", isPresented: Binding(get: { transferMessage != nil }, set: { if !$0 { transferMessage = nil } })) {
            Button("好", role: .cancel) {}
        }
        .alert("保存为我的样式", isPresented: $naming) {
            TextField("样式名称", text: $newName)
            Button("取消", role: .cancel) {}
            Button("保存") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { return }
                var saved = design
                saved.id = "my-" + UUID().uuidString.prefix(8).lowercased()
                saved.name = String(name.prefix(12))
                store.update { $0.myDesigns.append(saved) }
                store.apply(saved)
            }
        }
    }

    // MARK: 预览

    private func rendered(_ title: String, template: ReaderTitleTemplate, fontSize: CGFloat,
                          maxWidth: CGFloat = 300) -> NSAttributedString {
        let style = settings.layoutStyle(systemDark: systemDark)
        let context = ReaderTitleRenderContext(
            config: config, template: template, fontSize: fontSize, foreground: palette.textColor,
            readingFont: { size, weight in style.font(size: Double(size), weight: weight) }, maxWidth: maxWidth)
        return ReaderTitleRenderer.attributedTitle(title, context: context)
    }

    private var preview: some View {
        let style = settings.layoutStyle(systemDark: systemDark)
        let text: NSAttributedString
        if config.advanced {
            text = rendered(previewTitle, template: config.template(dark: palette.isDark), fontSize: CGFloat(settings.fontSize))
        } else {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = settings.titleCentered ? .center : .natural
            text = NSAttributedString(string: previewTitle, attributes: [
                .font: style.font(size: settings.fontSize + settings.titleSizeDelta, weight: settings.titleBold ? .bold : style.bodyWeight),
                .foregroundColor: palette.textColor, .paragraphStyle: paragraph,
            ])
        }
        return VStack(alignment: .leading, spacing: 8) {
            ReaderTitlePreview(text: text, background: .clear)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(0..<3, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color(uiColor: palette.textColor).opacity(0.16))
                        .frame(height: 6)
                        .padding(.trailing, index == 2 ? 80 : 0)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(height: design.headerEnabled && config.advanced ? 300 : 210, alignment: .top)
        .clipped()
        .background(Color(uiColor: palette.backgroundColor), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }

    // MARK: 卡片

    private func cardShell<Content: View>(selected: Bool, @ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(10)
            .frame(maxWidth: .infinity)
            .frame(height: 104, alignment: .top)
            .clipped()
            .background(Color(uiColor: palette.backgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: selected ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var originalCard: some View {
        let selected = !config.advanced
        return Button {
            store.update { $0.advanced = false }
        } label: {
            cardShell(selected: selected) {
                VStack(spacing: 6) {
                    Text("第一章 江湖夜雨")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color(uiColor: palette.textColor))
                        .frame(maxWidth: .infinity, minHeight: 58)
                    cardLabel("原书标题", selected: selected)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func card(_ item: TitleDesign, removable: Bool) -> some View {
        let selected = config.advanced && config.presetID == item.id
        let sample = item.template
        // 卡片窄：装饰线按比例缩短
        let mini = ReaderTitleTemplate(elements: sample.elements.map { element in
            var copy = element
            if !copy.kind.isTextual { copy.width *= 0.6 }
            copy.marginTop *= 0.5
            copy.marginBottom *= 0.5
            return copy
        }, topSpacing: 0, bottomSpacing: 0)
        return Button {
            store.apply(item)
        } label: {
            cardShell(selected: selected) {
                VStack(spacing: 6) {
                    ReaderTitlePreview(text: rendered("第一章 江湖夜雨", template: mini, fontSize: 12, maxWidth: 140),
                                       background: .clear)
                        .frame(height: 58)
                        .allowsHitTesting(false)
                    cardLabel(item.name, selected: selected)
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            if removable {
                Button(role: .destructive) {
                    store.update { config in
                        config.myDesigns.removeAll { $0.id == item.id }
                        if config.presetID == item.id { config.presetID = "custom" }
                    }
                } label: { Label("删除样式", systemImage: "trash") }
            }
        }
    }

    private func cardLabel(_ title: String, selected: Bool) -> some View {
        HStack(spacing: 4) {
            if selected { Image(systemName: "checkmark.circle.fill").font(.caption) }
            Text(title).font(.caption.weight(selected ? .semibold : .regular)).lineLimit(1)
        }
        .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(uiColor: palette.textColor).opacity(0.7)))
    }

    // MARK: 调整

    private func change(_ edit: (inout TitleDesign) -> Void) {
        var value = design
        edit(&value)
        // 改了内置或我的样式：变成「自定义」，原样式不动
        if value != design, !value.id.hasPrefix("custom") {
            value.id = "custom"
            value.name = "自定义"
        }
        store.apply(value)
    }

    private func binding<T>(_ key: WritableKeyPath<TitleDesign, T>) -> Binding<T> {
        Binding(get: { design[keyPath: key] }, set: { value in change { $0[keyPath: key] = value } })
    }

    @ViewBuilder
    private var adjustSections: some View {
        MinePageSection(title: "布局") {
            GlassSegmented(options: TitleDesign.Layout.allCases.map { (value: $0, title: $0.title) }, selection: binding(\.layout))
                .padding(.vertical, 6)
            MinePageDivider()
            GlassSegmented(options: [(value: 0, title: "靠左"), (value: 1, title: "居中"), (value: 2, title: "靠右")],
                           selection: binding(\.align), icons: ["text.alignleft", "text.aligncenter", "text.alignright"])
                .padding(.vertical, 6)
        }
        MinePageSection(title: "装饰") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(TitleDesign.Decoration.choices, id: \.self) { item in
                        let selected = design.decoration == item
                        Button {
                            change { $0.decoration = item }
                        } label: {
                            VStack(spacing: 5) {
                                Image(systemName: item.icon).font(.system(size: 17, weight: .medium))
                                Text(item.title).font(.caption2)
                            }
                            .frame(width: 58, height: 56)
                            .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                            .background(selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05),
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 8)
            }
        }
        MinePageSection(title: "章名") {
            ValueSlider(title: "字号", value: binding(\.nameScale), range: 1...2, step: 0.05,
                        format: { String(format: "%.2f", $0) }, unit: "×")
            MinePageDivider()
            GlassSegmented(options: [(value: 300, title: "细"), (value: 500, title: "常规"), (value: 700, title: "粗")],
                           selection: Binding(get: { design.nameWeight <= 400 ? 300 : (design.nameWeight >= 650 ? 700 : 500) },
                                              set: { value in change { $0.nameWeight = value } }))
                .padding(.vertical, 6)
            MinePageDivider()
            ValueSlider(title: "字距", value: binding(\.nameSpacing), range: 0...10, step: 0.5,
                        format: { String(format: "%.1f", $0) }, unit: "pt")
            MinePageDivider()
            PopoverPickerRow(title: "字体", options: fontOptions,
                             selection: Binding(get: { config.nameFont }, set: { value in store.update { $0.nameFont = value } }))
        }
        if design.layout != .single {
            MinePageSection(title: "章节序号", footer: "「第几章」这部分。标题里没有序号时这一行不显示。") {
                ValueSlider(title: "字号", value: binding(\.numberScale), range: 0.5...1.2, step: 0.02,
                            format: { String(format: "%.2f", $0) }, unit: "×")
                MinePageDivider()
                ValueSlider(title: "不透明度", value: binding(\.numberOpacity), range: 0.2...1, step: 0.05,
                            format: { "\(Int(($0 * 100).rounded()))" }, unit: "%")
                MinePageDivider()
                PopoverPickerRow(title: "字体", options: fontOptions,
                                 selection: Binding(get: { config.numberFont }, set: { value in store.update { $0.numberFont = value } }))
            }
        }
        MinePageSection(title: "间距") {
            ValueSlider(title: "标题上方", value: binding(\.topSpacing), range: 0...120, step: 2,
                        format: { "\(Int($0))" }, unit: "pt")
            if design.layout != .single {
                MinePageDivider()
                ValueSlider(title: "序号与章名", value: binding(\.gap), range: 0...30, step: 1,
                            format: { "\(Int($0))" }, unit: "pt")
            }
            MinePageDivider()
            ValueSlider(title: "与正文", value: binding(\.bottomSpacing), range: 0...120, step: 2,
                        format: { "\(Int($0))" }, unit: "pt")
        }
        MinePageSection(title: "章节头图", footer: "每章开头放一张图，不改动书的内容。选多张时可以固定第一张、按章依次轮换，或每章随机一张（同一章总是同一张）。「贴顶出血」让图片铺满屏幕顶部和左右两边（只在阅读页生效，这一页不显示页眉）；「章首已有插图时不加」只对 EPUB 生效。") {
            Toggle("显示头图", isOn: binding(\.headerEnabled)).frame(minHeight: 50)
            if design.headerEnabled {
                MinePageDivider()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(design.headerImages, id: \.self) { name in
                            ZStack(alignment: .topTrailing) {
                                if let image = ReaderTitleStyleStore.assetImage(name) {
                                    Image(uiImage: image).resizable().scaledToFill()
                                        .frame(width: 84, height: 56)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                                Button {
                                    change { $0.headerImages.removeAll { $0 == name } }
                                } label: {
                                    Image(systemName: "xmark.circle.fill").font(.system(size: 18))
                                        .symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.55))
                                }
                                .buttonStyle(.plain)
                                .padding(3)
                            }
                        }
                        PhotosPicker(selection: $headerPicks, maxSelectionCount: 9, matching: .images) {
                            VStack(spacing: 4) {
                                Image(systemName: "plus").font(.system(size: 18, weight: .medium))
                                Text("添加").font(.caption2)
                            }
                            .frame(width: 84, height: 56)
                            .foregroundStyle(.tint)
                            .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                    .padding(.vertical, 8)
                }
                if design.headerImages.count > 1 {
                    MinePageDivider()
                    GlassSegmented(options: [(value: 0, title: "固定"), (value: 1, title: "按章轮换"), (value: 2, title: "随机")],
                                   selection: binding(\.headerMode))
                        .padding(.vertical, 6)
                }
                MinePageDivider()
                GlassSegmented(options: [(value: 0, title: "靠上"), (value: 1, title: "居中"), (value: 2, title: "靠下")],
                               selection: binding(\.headerCrop), icons: ["arrow.up.to.line", "arrow.up.and.down", "arrow.down.to.line"])
                    .padding(.vertical, 6)
                MinePageDivider()
                GlassSegmented(options: [(value: 0, title: "不渐隐"), (value: 1, title: "底部"), (value: 2, title: "上下"), (value: 3, title: "四周")],
                               selection: binding(\.headerFade))
                    .padding(.vertical, 6)
                MinePageDivider()
                ValueSlider(title: "高度", value: binding(\.headerHeight), range: 60...320, step: 10,
                            format: { "\(Int($0))" }, unit: "pt")
                MinePageDivider()
                Toggle("贴顶出血", isOn: binding(\.headerBleed)).frame(minHeight: 50)
                if !design.headerBleed {
                    MinePageDivider()
                    ValueSlider(title: "宽度", value: binding(\.headerWidth), range: 0.4...1, step: 0.05,
                                format: { "\(Int(($0 * 100).rounded()))" }, unit: "%")
                    MinePageDivider()
                    ValueSlider(title: "圆角", value: binding(\.headerCorner), range: 0...30, step: 1,
                                format: { "\(Int($0))" }, unit: "pt")
                }
                MinePageDivider()
                ValueSlider(title: "亮度", value: binding(\.headerBrightness), range: 0.4...1, step: 0.05,
                            format: { "\(Int(($0 * 100).rounded()))" }, unit: "%")
                MinePageDivider()
                ValueSlider(title: "与标题间距", value: binding(\.headerGap), range: 0...60, step: 2,
                            format: { "\(Int($0))" }, unit: "pt")
                MinePageDivider()
                Toggle("章首已有插图时不加", isOn: binding(\.headerSkipExisting)).frame(minHeight: 50)
            }
        }
        .onChange(of: headerPicks) { _, items in
            guard !items.isEmpty else { return }
            Task { @MainActor in
                var names: [String] = []
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let name = ReaderTitleStyleStore.saveAsset(data) { names.append(name) }
                }
                headerPicks = []
                if !names.isEmpty { change { $0.headerImages = Array(($0.headerImages + names).prefix(9)) } }
            }
        }
        MinePageSection(title: "高级") {
            NavigationLink {
                ReaderTitleRegexEditor(regex: config.numberRegex) { value in store.update { $0.numberRegex = value } }
            } label: {
                HStack {
                    Text("序号识别规则").foregroundStyle(.primary)
                    Spacer()
                    Text(config.numberRegex == ReaderTitleStyleConfig.defaultRegex ? "默认" : "自定义").foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .frame(minHeight: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var fontOptions: [(value: String, title: String)] {
        [("reading", "跟随正文"), ("system", "系统字体"), ("serif", "宋体")] + fonts.map { ($0.postScriptName, $0.displayName) }
    }

    private var simpleSection: some View {
        MinePageSection(title: "原书标题", footer: "EPUB、MOBI 保留书里自带的标题；TXT 按这里的字号、居中、加粗显示。") {
            ValueSlider(title: "TXT 标题字号（比正文大）", value: $settings.titleSizeDelta, range: 0...16, step: 1,
                        format: { "+" + ValueSlider.integer($0) }, unit: "pt")
            MinePageDivider()
            Toggle("标题居中", isOn: $settings.titleCentered).frame(minHeight: 50)
            MinePageDivider()
            Toggle("标题加粗", isOn: $settings.titleBold).frame(minHeight: 50)
        }
    }
}


// MARK: - 导入导出（文件，头图一起打包）

struct TitleDesignExportFile: Codable {
    var format = "zhenjian.titleDesign"
    var version = 1
    var design: TitleDesign
    var assets: [String: String]?
}

extension ReaderTitleStyleStore {
    /// 把当前样式（含头图）写成 JSON 文件，交给系统分享
    func exportDesignFile() -> URL? {
        let design = config.design ?? TitleDesign.presets[0]
        var assets: [String: String] = [:]
        for name in design.headerImages {
            if let data = try? Data(contentsOf: Self.assetDirectory.appendingPathComponent(name)) {
                assets[name] = data.base64EncodedString()
            }
        }
        let file = TitleDesignExportFile(design: design, assets: assets.isEmpty ? nil : assets)
        guard let data = try? JSONEncoder().encode(file) else { return nil }
        let safeName = design.name.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("标题样式-\(safeName).json")
        guard (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        return url
    }

    /// 导入样式文件：新版文件加进「我的样式」并用上；也认旧版导出的文字
    func importDesign(from url: URL) -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return false }
        if let file = try? JSONDecoder().decode(TitleDesignExportFile.self, from: data), file.format == "zhenjian.titleDesign" {
            var design = file.design
            var renamed: [String: String] = [:]
            for (name, base64) in file.assets ?? [:] {
                if let bytes = Data(base64Encoded: base64), let fresh = Self.saveAsset(bytes) { renamed[name] = fresh }
            }
            design.headerImages = design.headerImages.compactMap { renamed[$0] }
            if design.headerImages.isEmpty { design.headerEnabled = false }
            design.id = "my-" + UUID().uuidString.prefix(8).lowercased()
            if design.name.isEmpty { design.name = "导入的样式" }
            update { $0.myDesigns.append(design) }
            apply(design)
            return true
        }
        if let text = String(data: data, encoding: .utf8) { return importText(text) }
        return false
    }
}
