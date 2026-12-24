import SwiftUI
import UIKit

// MARK: - 排版浮窗（v0.61.0）
//
// 交互参照 Reeden 的排版窗口：设置不再放在压住半屏的弹窗里，而是一块浮在真实页面上的小窗，
// 顶部一排分类（正文 · 页面 · 页眉 · 页脚 · 文字 · 方案），点一下滚到那一栏；每一项一行：名称、减号、胶囊滑杆、加号、数值。
// 改什么都直接画在后面真实的页面上（字号、边距、页眉页脚位置），所以不再需要单独的「预览」卡片。
//
// 枕简自己的做法（外观也是自己的）：
// - 改页脚时浮窗自动挪到屏幕上方，改其他时在下方，正在改的那一块总露在外面；右上角也能手动换上 / 下。
// - 朝向页面的那条边可以拖动，调浮窗高度（记住）。
// - 浮窗开着时还能左右翻页看别的页；点浮窗外的正文收起。
// - 章节首页单独设置时，停在章节首页就改章节首页那一套（改的就是眼前这一页）。

enum ReaderLayoutSection: String, CaseIterable, Identifiable, Hashable {
    case body, page, header, footer, tipText, scheme

    var id: String { rawValue }

    var chip: String {
        switch self {
        case .body: return "正文"
        case .page: return "页面"
        case .header: return "页眉"
        case .footer: return "页脚"
        case .tipText: return "文字"
        case .scheme: return "方案"
        }
    }

    var title: String {
        switch self {
        case .body: return "正文"
        case .page: return "页面边距"
        case .header: return "页眉"
        case .footer: return "页脚"
        case .tipText: return "页眉页脚文字"
        case .scheme: return "方案"
        }
    }
}

private struct LayoutSectionOffsetKey: PreferenceKey {
    static var defaultValue: [ReaderLayoutSection: CGFloat] = [:]
    static func reduce(value: inout [ReaderLayoutSection: CGFloat], nextValue: () -> [ReaderLayoutSection: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

struct ReaderLayoutPanel: View {
    @ObservedObject var vm: ReaderViewModel
    @ObservedObject var settings: ReaderSettings
    let systemDark: Bool
    let initial: ReaderLayoutSection

    @State private var active: ReaderLayoutSection = .body
    /// 点分类后要滚到的那一栏
    @State private var scrollRequest: ReaderLayoutSection?
    /// 点分类后的一小段时间里不按滚动位置改选中的分类（免得滚动动画中间闪过别的分类）
    @State private var followScrollAfter = Date.distantPast
    /// 自动位置：改页脚时在上方，其余在下方
    @State private var autoTop = false
    /// 手动换过上 / 下（nil 跟随自动）
    @State private var manualTop: Bool?
    /// 浮窗高度占可用高度的比例（记住）
    @AppStorage("reader.layoutPanel.height") private var storedHeight: Double = 0.42
    @State private var dragHeight: CGFloat?
    @State private var slotEditing: SlotTarget?
    @State private var fonts: [ImportedFont] = []
    @State private var confirmReset = false

    struct SlotTarget: Identifiable {
        let id: String
        let title: String
        let path: WritableKeyPath<ReaderTipConfig, ReaderTipSlot>
    }

    private var isTop: Bool { manualTop ?? autoTop }
    private var palette: ReaderPalette { settings.effectivePalette(systemDark: systemDark) }
    private var config: ReaderTipConfig { settings.tipConfig }

    /// 章节首页单独设置、又停在章节首页：改章节首页那一套（就是眼前这一页用的）
    private var editsStart: Bool { config.separateChapterStart && vm.position.page == 0 }
    private var headerPath: WritableKeyPath<ReaderTipConfig, ReaderTipBar> { editsStart ? \.startHeader : \.header }
    private var footerPath: WritableKeyPath<ReaderTipConfig, ReaderTipBar> { editsStart ? \.startFooter : \.footer }

    private func tip<T>(_ keyPath: WritableKeyPath<ReaderTipConfig, T>) -> Binding<T> {
        Binding(get: { settings.tipConfig[keyPath: keyPath] },
                set: { value in settings.tipConfig[keyPath: keyPath] = value })
    }

    var body: some View {
        GeometryReader { proxy in
            let available = proxy.size.height
            let height = clampedHeight(dragHeight ?? CGFloat(storedHeight) * available, available: available)
            // v0.61.1：换上 / 下时浮窗里不再增删任何视图（以前两头的拖动条一个删一个加、按钮图标换图，
            // 被删掉的那份在原来的位置淡出，就是录屏里那个留在原处的残影）。现在只是整块卡片换对齐方式滑过去
            card(height: height, available: available)
                .padding(.horizontal, 10)
                .padding(.top, 4)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isTop ? .top : .bottom)
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.88), value: isTop)
        .onAppear {
            active = initial
            autoTop = initial == .footer
            scrollRequest = initial
            followScrollAfter = Date().addingTimeInterval(0.6)
            fonts = FontStore.list()
        }
        .confirmationDialog("正文间距和页边距恢复默认？", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("恢复默认", role: .destructive) { resetSpacing() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("行距、段距、字距、首行缩进、两端对齐和左右 / 上下边距回到默认值；字号、字体和页眉页脚不变。")
        }
        .sheet(item: $slotEditing) { target in
            NavigationStack {
                ReaderTipSlotPicker(title: target.title, selection: tip(target.path),
                                    customText: tip(\.customText), customDateFormat: tip(\.customDateFormat))
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("完成") { slotEditing = nil }.fontWeight(.semibold)
                        }
                    }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .glassSheetBackground()
        }
    }

    private func clampedHeight(_ value: CGFloat, available: CGFloat) -> CGFloat {
        let low = min(230, available * 0.6)
        let high = max(available * 0.78, low)
        return min(max(value, low), high)
    }

    // MARK: 卡片

    private func card(height: CGFloat, available: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        // 两头的拖动条一直都在（朝向页面的那条可见可拖，另一条透明且不接触摸），换上 / 下时不增删视图
        return VStack(spacing: 0) {
            grabber(available: available, active: !isTop)
            topRow
            sections
            grabber(available: available, active: isTop)
        }
        .frame(height: height)
        .frame(maxWidth: 560)
        // v0.61.1：和阅读菜单、朗读面板同一套玻璃（glassPanel，跟随外观主题的界面效果）。
        // 玻璃本身不接触摸，下面的 contentShape + onTapGesture 让整块卡片吃掉点按
        .glassPanel(in: shape)
        .clipShape(shape)
        .shadow(color: .black.opacity(palette.isDark ? 0.3 : 0.1), radius: 14, y: 3)
        // 卡片自己吃掉点按：点空白处不翻页、不收起
        .contentShape(shape)
        .onTapGesture {}
        .readerOverlayFrame(vm, ReaderViewModel.OverlayKey.layoutPanel)
    }

    /// 分栏小卡片的底：阅读背景调出来的浅色、半透明，玻璃上的文字和滑杆清楚，后面的正文只隐约透出
    private var sectionFill: Color { cardFill.opacity(palette.isDark ? 0.55 : 0.6) }

    private var cardFill: Color {
        let base = palette.backgroundColor
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard base.getRed(&r, green: &g, blue: &b, alpha: &a) else {
            return Color(uiColor: palette.isDark ? UIColor(white: 0.16, alpha: 1) : .white)
        }
        let t: CGFloat = palette.isDark ? 0.1 : 0.55
        return Color(red: Double(r + (1 - r) * t), green: Double(g + (1 - g) * t), blue: Double(b + (1 - b) * t))
    }

    /// 朝向页面的那条边：拖动调高度
    private func grabber(available: CGFloat, active: Bool) -> some View {
        Capsule()
            .fill(Color.primary.opacity(0.22))
            .frame(width: 38, height: 5)
            .opacity(active ? 1 : 0)
            .frame(maxWidth: .infinity)
            .frame(height: 16)
            .contentShape(Rectangle())
            .allowsHitTesting(active)
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { gesture in
                        // 从现在实际显示的高度开始拖（存的比例可能超出上下限，以前第一下会跳）
                        let base = clampedHeight(CGFloat(storedHeight) * available, available: available)
                        let delta = isTop ? gesture.translation.height : -gesture.translation.height
                        dragHeight = clampedHeight(base + delta, available: available)
                    }
                    .onEnded { _ in
                        if let dragHeight, available > 0 { storedHeight = Double(dragHeight / available) }
                        dragHeight = nil
                    }
            )
            .accessibilityHidden(!active)
            .accessibilityLabel("拖动调整浮窗高度")
    }

    private var topRow: some View {
        HStack(spacing: 6) {
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(visibleSections) { section in
                            chipButton(section)
                                .id(section)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                }
                .onChange(of: active) { _, section in
                    withAnimation(.easeOut(duration: 0.2)) { reader.scrollTo(section, anchor: .center) }
                }
            }
            Button {
                UISelectionFeedbackGenerator().selectionChanged()
                manualTop = !isTop
            } label: {
                // 图标固定不换（换图标时旧图标会在原位置淡出，留下残影）
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.primary.opacity(0.07)))
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isTop ? "浮窗移到下方" : "浮窗移到上方")
            Button {
                vm.layoutPanel = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.primary.opacity(0.07)))
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 6)
            .accessibilityLabel("收起排版")
        }
    }

    private func chipButton(_ section: ReaderLayoutSection) -> some View {
        let selected = active == section
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            active = section
            followScrollAfter = Date().addingTimeInterval(0.6)
            scrollRequest = section
            // 改页脚时浮窗挪到上方，其余回到下方（手动换过的位置作废）
            autoTop = section == .footer
            manualTop = nil
        } label: {
            Text(section.chip)
                .font(.system(size: 14, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.white : Color.primary)
                .padding(.horizontal, 13)
                .frame(height: 30)
                .background(Capsule().fill(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(0.07))))
                .contentShape(Capsule())
                .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var visibleSections: [ReaderLayoutSection] {
        ReaderLayoutSection.allCases.filter { section in
            switch section {
            case .tipText: return settings.showHeader || settings.showFooter
            default: return true
            }
        }
    }

    // MARK: 分栏

    private var sections: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(visibleSections) { section in
                        sectionView(section)
                            .id(section)
                            .background {
                                GeometryReader { proxy in
                                    Color.clear.preference(key: LayoutSectionOffsetKey.self,
                                                           value: [section: proxy.frame(in: .named("layoutPanelScroll")).minY])
                                }
                            }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .coordinateSpace(name: "layoutPanelScroll")
            .scrollDismissesKeyboard(.interactively)
            .onPreferenceChange(LayoutSectionOffsetKey.self) { offsets in
                MainActor.assumeIsolated { followScroll(offsets) }
            }
            .onChange(of: scrollRequest) { _, target in
                guard let target else { return }
                withAnimation(.easeInOut(duration: 0.3)) { reader.scrollTo(target, anchor: .top) }
                DispatchQueue.main.async { scrollRequest = nil }
            }
            .onAppear {
                DispatchQueue.main.async { reader.scrollTo(initial, anchor: .top) }
            }
        }
    }

    /// 滚动时分类跟着变：最后一个顶到浮窗上沿的栏
    private func followScroll(_ offsets: [ReaderLayoutSection: CGFloat]) {
        guard Date() > followScrollAfter else { return }
        let order = ReaderLayoutSection.allCases
        let passed = offsets.filter { $0.value <= 36 }
            .max { (order.firstIndex(of: $0.key) ?? 0) < (order.firstIndex(of: $1.key) ?? 0) }?.key
        let current = passed ?? visibleSections.first ?? .body
        if current != active { active = current }
    }

    @ViewBuilder
    private func sectionView(_ section: ReaderLayoutSection) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Capsule().fill(.tint).frame(width: 3, height: 13)
                Text(section.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                if (section == .header || section == .footer) && editsStart {
                    Text("章节首页")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.tint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                }
            }
            .padding(.leading, 2)
            VStack(spacing: 0) {
                switch section {
                case .body: bodyRows
                case .page: pageRows
                case .header: headerRows
                case .footer: footerRows
                case .tipText: tipTextRows
                case .scheme: schemeRows
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(sectionFill))
        }
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double = 1,
                        digits: Int = 0, unit: String? = "pt", reset: Double? = nil) -> some View {
        ValueSlider(title: title, value: value, range: range, step: step,
                    format: digits > 0 ? ValueSlider.decimals(digits) : ValueSlider.integer,
                    unit: unit, compact: true, defaultValue: reset)
    }

    private func toggleRow(_ title: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .font(.subheadline)
            .frame(minHeight: 44)
    }

    private func rowDivider() -> some View {
        Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 0.5)
    }

    // MARK: 正文

    private var fontTitle: String {
        if let name = settings.customFontName {
            return fonts.first(where: { $0.postScriptName == name })?.displayName ?? "导入字体"
        }
        return settings.fontDesign == .system ? "系统字体" : settings.fontDesign.name
    }

    @ViewBuilder
    private var bodyRows: some View {
        slider("字号", $settings.fontSize, 12...40, reset: 19)
        rowDivider()
        PopoverMenu(items: fontMenuItems) {
            HStack(spacing: 6) {
                Text("字体").font(.subheadline).foregroundStyle(.primary)
                Spacer(minLength: 8)
                Text(fontTitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tint)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        rowDivider()
        slider("行距", $settings.lineSpacing, 0...40, reset: 9)
        rowDivider()
        slider("段距", $settings.paragraphSpacing, 0...60, reset: 10)
        rowDivider()
        slider("字距", $settings.letterSpacing, 0...0.5, step: 0.01, digits: 2, unit: nil, reset: 0)
        rowDivider()
        slider("首行缩进", Binding(get: { Double(settings.indent) }, set: { settings.indent = Int($0.rounded()) }),
               0...4, unit: "字", reset: 2)
        rowDivider()
        toggleRow("两端对齐", $settings.justified)
        rowDivider()
        toggleRow("文字加粗", $settings.boldText)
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
        return items
    }

    // MARK: 页面

    @ViewBuilder
    private var pageRows: some View {
        slider("左右边距", $settings.margin, 4...64, reset: 24)
        rowDivider()
        slider("上下边距", $settings.verticalMargin, 0...60, reset: 8)
    }

    // MARK: 页眉、页脚

    private func slotSummary(_ path: WritableKeyPath<ReaderTipConfig, ReaderTipSlot>) -> String {
        let kinds = settings.tipConfig[keyPath: path]
        guard !kinds.isEmpty else { return "不显示" }
        return kinds.map { kind in
            kind == .customText && !config.customText.isEmpty ? "「\(config.customText)」" : kind.title
        }.joined(separator: " + ")
    }

    private func slotRow(_ title: String, id: String, _ path: WritableKeyPath<ReaderTipConfig, ReaderTipSlot>) -> some View {
        Button {
            slotEditing = SlotTarget(id: id, title: title, path: path)
        } label: {
            HStack(spacing: 8) {
                Text(title).font(.subheadline).foregroundStyle(.primary)
                Spacer(minLength: 12)
                Text(slotSummary(path))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var headerRows: some View {
        toggleRow("显示页眉", $settings.showHeader)
        if settings.showHeader {
            rowDivider()
            slotRow("左侧", id: "header.left", headerPath.appending(path: \.left))
            rowDivider()
            slotRow("中间", id: "header.center", headerPath.appending(path: \.center))
            rowDivider()
            slotRow("右侧", id: "header.right", headerPath.appending(path: \.right))
            rowDivider()
            slider("上边距", tip(\.headerTop), ReaderTipConfig.outerRange, reset: 0)
            rowDivider()
            slider("下边距", tip(\.headerBottom), ReaderTipConfig.innerRange, reset: 0)
            rowDivider()
            slider("左边距", tip(\.headerLeft), ReaderTipConfig.sideRange, reset: 0)
            rowDivider()
            slider("右边距", tip(\.headerRight), ReaderTipConfig.sideRange, reset: 0)
            rowDivider()
            toggleRow("分隔线", tip(\.headerLine))
            if !config.separateChapterStart {
                rowDivider()
                toggleRow("章节首页不显示页眉", tip(\.hideHeaderOnChapterStart))
            }
        }
    }

    @ViewBuilder
    private var footerRows: some View {
        toggleRow("显示页脚", $settings.showFooter)
        if settings.showFooter {
            rowDivider()
            slotRow("左侧", id: "footer.left", footerPath.appending(path: \.left))
            rowDivider()
            slotRow("中间", id: "footer.center", footerPath.appending(path: \.center))
            rowDivider()
            slotRow("右侧", id: "footer.right", footerPath.appending(path: \.right))
            rowDivider()
            slider("上边距", tip(\.footerTop), ReaderTipConfig.innerRange, reset: 0)
            rowDivider()
            slider("下边距", tip(\.footerBottom), ReaderTipConfig.outerRange, reset: 0)
            rowDivider()
            slider("左边距", tip(\.footerLeft), ReaderTipConfig.sideRange, reset: 0)
            rowDivider()
            slider("右边距", tip(\.footerRight), ReaderTipConfig.sideRange, reset: 0)
            rowDivider()
            toggleRow("分隔线", tip(\.footerLine))
            rowDivider()
            toggleRow("全书进度细条", tip(\.footerProgressBar))
        }
    }

    // MARK: 页眉页脚文字

    @ViewBuilder
    private var tipTextRows: some View {
        slider("文字大小", tip(\.fontSize), ReaderTipConfig.fontRange, step: 0.5, digits: 1, reset: 11.5)
        rowDivider()
        PopoverPickerRow(title: "字重", options: ReaderTipWeight.allCases.map { (value: $0, title: $0.title) },
                         selection: tip(\.weight), minHeight: 44)
            .font(.subheadline)
        rowDivider()
        ValueSlider(title: "不透明度", value: tip(\.opacity), range: 0.1...1, step: 0.05,
                    format: ValueSlider.percent, unit: "%", inputScale: 100, compact: true, defaultValue: 0.5)
        rowDivider()
        toggleRow("使用正文字体", tip(\.followsBodyFont))
        rowDivider()
        toggleRow("自定义颜色", tip(\.usesCustomColor))
        if config.usesCustomColor {
            rowDivider()
            ColorPicker("文字颜色", selection: Binding(get: { config.customColor.color },
                                                   set: { settings.tipConfig.customColor = RGBAColor(UIColor($0)) }),
                        supportsOpacity: false)
                .font(.subheadline)
                .frame(minHeight: 44)
        }
        rowDivider()
        PopoverPickerRow(title: "同一格多项之间", options: ReaderTipSeparator.allCases.map { (value: $0, title: $0.title) },
                         selection: tip(\.separator), minHeight: 44)
            .font(.subheadline)
    }

    // MARK: 方案

    private func resetSpacing() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        settings.lineSpacing = 9
        settings.paragraphSpacing = 10
        settings.letterSpacing = 0
        settings.indent = 2
        settings.justified = true
        settings.margin = 24
        settings.verticalMargin = 8
    }

    @ViewBuilder
    private var schemeRows: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("页眉页脚预设")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(ReaderTipConfig.presets) { preset in
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        settings.tipConfig.apply(preset)
                    } label: {
                        Text(preset.name)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 10)
        rowDivider()
        toggleRow("章节首页单独设置", tip(\.separateChapterStart))
        if config.separateChapterStart {
            Text(editsStart ? "现在停在章节首页：上面改的是章节首页的页眉页脚。翻到正文页再改就是正文页的。"
                            : "现在停在正文页：上面改的是正文页的页眉页脚。翻到章节首页再改就是章节首页的。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 8)
        }
        rowDivider()
        Button {
            vm.layoutPanel = nil
            vm.settingsFocus = .headerFooter
            vm.showSettings = true
        } label: {
            HStack {
                Text("导入、导出、恢复默认…").font(.subheadline).foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        rowDivider()
        Button {
            confirmReset = true
        } label: {
            HStack {
                Text("正文间距和页边距恢复默认").font(.subheadline).foregroundStyle(.red)
                Spacer()
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
