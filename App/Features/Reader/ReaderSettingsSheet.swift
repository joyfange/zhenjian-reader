import SwiftUI
import PhotosUI
import UIKit

/// 阅读设置：文字、排版、标题、背景、翻页、显示（玻璃卡片）
struct ReaderSettingsSheet: View {
    @ObservedObject var settings: ReaderSettings
    let isEPUB: Bool
    let systemDark: Bool

    @ObservedObject private var replaceRules = ReplaceRuleStore.shared
    @State private var fonts: [ImportedFont] = []
    @State private var message: String?

    /// 「我的」里按分区单独打开：字体与排版、主题与背景、翻页与显示
    enum Focus: String, Hashable {
        case all, typography, theme, pageTurn, readerTheme

        var title: String {
            switch self {
            case .all: return "阅读设置"
            case .typography: return "字体与排版"
            case .theme: return "主题与背景"
            case .pageTurn: return "翻页与显示"
            case .readerTheme: return "阅读界面"
            }
        }
    }

    var focus: Focus = .all
    /// true：推入现有导航栈（「我的」）；false：作为弹窗自带导航栈（阅读页）
    var embedded = false

    var body: some View {
        Group {
            if embedded {
                content.themePage(.settings).hidesRootTabBar()
            } else if focus == .all {
                // 阅读页「大小」：常用项一屏放下（参照 Yuedu 快捷面板、legado 样式面板），其余收进「更多设置」分类
                NavigationStack { quickPanel }
            } else {
                NavigationStack { content }
            }
        }
        .onAppear { fonts = FontStore.list() }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private var content: some View {
        ScrollView {
            VStack(spacing: 14) {
                if focus == .all || focus == .typography {
                    textCard
                    layoutCard
                    titleCard
                }
                if focus == .all || focus == .theme || focus == .readerTheme {
                    themeCard
                }
                if focus == .all || focus == .pageTurn {
                    pageTurnCard
                }
                if focus == .all || focus == .typography {
                    textProcessingCard
                }
                if focus == .all || focus == .pageTurn {
                    displayCard
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .padding(.bottom, embedded ? 90 : 0)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .scrollContentBackground(.hidden)
        .navigationTitle(focus.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: 快捷面板

    private var quickPanel: some View {
        ScrollView {
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    fontSizeStepper
                    pageTurnMenu
                }
                HStack(spacing: 10) {
                    fontMenu
                    boldButton
                }
                spacingPresets
                backgroundRow
                Toggle("跟随系统深浅色", isOn: $settings.followSystemAppearance)
                    .font(.subheadline)
                    .padding(.horizontal, 16)
                    .frame(height: 48)
                    .glassPanel(in: Capsule())
                NavigationLink {
                    moreSettings
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "gearshape").frame(width: 22)
                        Text("更多设置")
                        Spacer()
                        Text("排版、标题、页眉页脚、翻页…")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 16)
                    .frame(height: 48)
                    .contentShape(Capsule())
                    .glassPanel(in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("阅读设置")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var fontSizeStepper: some View {
        HStack(spacing: 0) {
            Button {
                settings.fontSize = max(12, settings.fontSize - 1)
            } label: {
                Text("A").font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(settings.fontSize <= 12)
            Text("\(Int(settings.fontSize))")
                .font(.system(.subheadline, design: .rounded).weight(.semibold).monospacedDigit())
                .frame(minWidth: 30)
            Button {
                settings.fontSize = min(40, settings.fontSize + 1)
            } label: {
                Text("A").font(.system(size: 20, weight: .semibold))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(settings.fontSize >= 40)
        }
        .frame(height: 48)
        .frame(maxWidth: .infinity)
        .glassPanel(in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("字号 \(Int(settings.fontSize))")
    }

    private var pageTurnMenu: some View {
        PopoverMenu(items: PageTurnStyle.allCases.map { style in
            PopoverMenuItem(title: style.name, checked: settings.pageTurn == style) { settings.pageTurn = style }
        }) {
            quickCapsuleLabel(icon: "book.pages", title: "翻页 · " + settings.pageTurn.name)
        }
    }

    private var currentFontName: String {
        if let name = settings.customFontName {
            return fonts.first(where: { $0.postScriptName == name })?.displayName ?? "导入字体"
        }
        return settings.fontDesign.name
    }

    private var fontMenu: some View {
        var items = ReaderFontDesign.allCases.map { design in
            PopoverMenuItem(title: design.name, checked: settings.customFontName == nil && settings.fontDesign == design) {
                settings.customFontName = nil
                settings.fontDesign = design
            }
        }
        items += fonts.map { font in
            PopoverMenuItem(title: font.displayName, checked: settings.customFontName == font.postScriptName) {
                settings.customFontName = font.postScriptName
            }
        }
        items.append(PopoverMenuItem(title: "导入字体…", icon: "plus", afterDismiss: true) { importFont() })
        return PopoverMenu(items: items) {
            quickCapsuleLabel(icon: "textformat", title: currentFontName)
        }
    }

    private var boldButton: some View {
        Button {
            settings.boldText.toggle()
        } label: {
            Image(systemName: "bold")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(settings.boldText ? Color.white : Color.primary)
                .frame(width: 64, height: 48)
                .background {
                    if settings.boldText { Capsule().fill(Color.accentColor) }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassPanel(in: Capsule())
        .accessibilityLabel(settings.boldText ? "取消加粗" : "文字加粗")
    }

    private func quickCapsuleLabel(icon: String, title: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 14, weight: .medium))
            Text(title).font(.subheadline).lineLimit(1)
            Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity)
        .frame(height: 48)
        .contentShape(Capsule())
        .glassPanel(in: Capsule())
    }

    /// 排版预设（参照 legado 的排版档位）：只改行距、段距、左右边距
    private static let spacingPresets: [(name: String, line: Double, paragraph: Double, margin: Double)] = [
        ("紧凑", 5, 6, 16), ("标准", 9, 10, 24), ("舒适", 13, 14, 28), ("宽松", 17, 20, 34)
    ]

    private var spacingPresets: some View {
        HStack(spacing: 8) {
            ForEach(Self.spacingPresets, id: \.name) { preset in
                let selected = settings.lineSpacing == preset.line && settings.paragraphSpacing == preset.paragraph
                    && settings.margin == preset.margin
                Button {
                    settings.lineSpacing = preset.line
                    settings.paragraphSpacing = preset.paragraph
                    settings.margin = preset.margin
                } label: {
                    VStack(spacing: 3) {
                        SpacingGlyph(lines: preset.line)
                        Text(preset.name).font(.caption)
                    }
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background {
                        if selected { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.accentColor) }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .glassPanel(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    private var backgroundRow: some View {
        let _ = settings.themeRevision
        let current = settings.effectiveTheme(systemDark: systemDark)
        let themes = ReaderThemeLibrary.themes(dark: false) + ReaderThemeLibrary.themes(dark: true)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(themes, id: \.id) { theme in
                    ThemeSwatch(name: theme.name, palette: settings.palette(for: theme), selected: current == theme) {
                        settings.select(theme)
                    }
                    .frame(width: 50)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .glassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: 更多设置（分类）

    private var moreSettings: some View {
        ScrollView {
            VStack(spacing: 14) {
                CardStack(verticalPadding: 12, minHeight: 50) {
                    categoryLink("文字与排版", icon: "textformat.size") { page("文字与排版") { textCard; layoutCard } }
                    categoryLink("章节标题", icon: "textformat") { page("章节标题") { titleCard } }
                    categoryLink("主题与背景", icon: "paintpalette") { page("主题与背景") { themeCard } }
                    categoryLink("页眉与页脚", icon: "rectangle.topthird.inset.filled") {
                        ReaderTipSettingsPage(settings: settings, systemDark: systemDark)
                    }
                    categoryLink("翻页与屏幕", icon: "book.pages") { page("翻页与屏幕") { pageTurnCard; screenCard } }
                    categoryLink("文字处理", icon: "wand.and.stars") { page("文字处理") { textProcessingCard } }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("更多设置")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func categoryLink<Destination: View>(_ title: String, icon: String,
                                                 @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.tint)
                    .frame(width: 24)
                Text(title)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func page<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(spacing: 14) { content() }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
        }
        .scrollContentBackground(.hidden)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var screenCard: some View {
        SettingsCard(title: "屏幕") {
            Toggle("阅读时屏幕常亮", isOn: $settings.keepScreenOn)
        }
    }

    // MARK: 文字

    private var textCard: some View {
        SettingsCard(title: "文字") {
            ValueSlider(title: "字号", value: $settings.fontSize, range: 12...40, step: 1,
                        format: ValueSlider.integer, unit: "pt")
            VStack(alignment: .leading, spacing: 8) {
                Text("字体").font(.subheadline)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ReaderFontDesign.allCases) { design in
                            Chip(title: design.name, selected: settings.customFontName == nil && settings.fontDesign == design) {
                                settings.customFontName = nil
                                settings.fontDesign = design
                            }
                        }
                        ForEach(fonts) { font in
                            Chip(title: font.displayName, selected: settings.customFontName == font.postScriptName) {
                                settings.customFontName = font.postScriptName
                            }
                            .contextMenu {
                                Button(role: .destructive) {
                                    if settings.customFontName == font.postScriptName { settings.customFontName = nil }
                                    FontStore.delete(font)
                                    fonts = FontStore.list()
                                } label: {
                                    Label("删除字体", systemImage: "trash")
                                }
                            }
                        }
                        Chip(title: "导入", systemImage: "plus", selected: false) { importFont() }
                    }
                    .padding(.vertical, 2)
                }
            }
            Toggle("文字加粗", isOn: $settings.boldText)
        }
    }

    private func importFont() {
        DocumentPicker.shared.present(types: FontStore.fontTypes, allowsMultiple: false) { urls in
            guard let url = urls.first else { return }
            do {
                if let font = try FontStore.importFont(from: url) {
                    fonts = FontStore.list()
                    settings.customFontName = font.postScriptName
                } else {
                    message = "无法识别这个字体文件"
                }
            } catch {
                message = "导入字体失败：\(error.localizedDescription)"
            }
        }
    }

    // MARK: 排版

    private var layoutCard: some View {
        SettingsCard(title: "排版") {
            ValueSlider(title: "行距", value: $settings.lineSpacing, range: 0...40, step: 1, format: ValueSlider.integer, unit: "pt")
            ValueSlider(title: "段距", value: $settings.paragraphSpacing, range: 0...60, step: 2, format: ValueSlider.integer, unit: "pt")
            ValueSlider(title: "字距", value: $settings.letterSpacing, range: 0...0.5, step: 0.05, format: ValueSlider.decimals(2))
            ValueSlider(title: "首行缩进", value: $settings.indent, range: 0...4, unit: "字")
            ValueSlider(title: "左右边距", value: $settings.margin, range: 4...64, step: 2, format: ValueSlider.integer, unit: "pt")
            ValueSlider(title: "上下边距", value: $settings.verticalMargin, range: 0...60, step: 2, format: ValueSlider.integer, unit: "pt")
            Toggle("两端对齐", isOn: $settings.justified)
            Button("恢复默认排版") { settings.resetTypography() }
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    // MARK: 标题

    private var titleCard: some View {
        SettingsCard(title: "章节标题") {
            ValueSlider(title: "标题字号（比正文大）", value: $settings.titleSizeDelta, range: 0...16, step: 1,
                        format: { "+" + ValueSlider.integer($0) }, unit: "pt")
            Toggle("标题居中", isOn: $settings.titleCentered)
            Toggle("标题加粗", isOn: $settings.titleBold)
            if isEPUB {
                Toggle("使用书内样式", isOn: $settings.publisherStyles)
                Text("关闭后 EPUB 的颜色、字体、对齐与缩进都按上面的设置显示。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .cardFootnote()
            }
        }
    }

    // MARK: 背景

    /// 主题与背景：浅色 / 深色主题、背景设置、跟随系统、主题管理（见 ReaderThemeSettingsViews.swift）
    private var themeCard: some View {
        ReaderThemeSection(settings: settings, systemDark: systemDark)
    }

    // MARK: 翻页

    private var pageTurnCard: some View {
        SettingsCard(title: "翻页方式") {
            HStack(spacing: 8) {
                ForEach(PageTurnStyle.allCases) { style in
                    Chip(title: style.name, selected: settings.pageTurn == style, expand: true) {
                        settings.pageTurn = style
                    }
                }
            }
            do {
                Toggle("竖排", isOn: $settings.verticalText)
                Text(settings.pageTurn == .scroll
                     ? "滚动翻页时保持横排，换成其他翻页方式后生效。"
                     : "文字从上到下成列、从右往左排，翻页方向随之反过来：点左侧或向右滑翻到下一页。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .cardFootnote()
            }
        }
    }

    // MARK: 文字处理

    private var textProcessingCard: some View {
        SettingsCard(title: "文字处理") {
            // 锚定弹窗选择（不用 Menu，避免 iOS 26 菜单变形导致卡片错位）
            PopoverPickerRow(title: "繁简转换",
                             options: ChineseConversion.allCases.map { (value: $0, title: $0.title) },
                             selection: $settings.chineseConversion, minHeight: 32)
            NavigationLink {
                ReplaceRulesView(bookTitle: nil)
            } label: {
                HStack {
                    Text("替换净化")
                    Spacer()
                    Text(replaceRules.isEnabled ? "\(replaceRules.rules.filter(\.isEnabled).count) 条启用" : "已关闭")
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: 显示

    private var displayCard: some View {
        SettingsCard(title: "显示") {
            NavigationLink {
                ReaderTipSettingsPage(settings: settings, systemDark: systemDark)
            } label: {
                HStack {
                    Text("页眉与页脚")
                    Spacer()
                    Text(settings.showHeader || settings.showFooter
                         ? [settings.showHeader ? "页眉" : nil, settings.showFooter ? "页脚" : nil].compactMap { $0 }.joined(separator: "、")
                         : "已隐藏")
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Toggle("阅读时屏幕常亮", isOn: $settings.keepScreenOn)
        }
    }
}

// MARK: - 组件

struct SettingsCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        // 标题在外，每一项一条独立的玻璃长条
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 6)
            CardStack(verticalPadding: 12, minHeight: 50) { content }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Chip: View {
    let title: String
    var systemImage: String? = nil
    let selected: Bool
    var expand: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage { Image(systemName: systemImage).font(.caption.weight(.semibold)) }
                Text(title).font(.subheadline).lineLimit(1)
            }
            .padding(.horizontal, expand ? 4 : 14)
            .padding(.vertical, 7)
            .frame(maxWidth: expand ? .infinity : nil)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(selected ? Color.accentColor : Color.primary.opacity(0.07), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// 排版预设的小图标：行距越大，三条线隔得越开
private struct SpacingGlyph: View {
    let lines: Double

    var body: some View {
        VStack(spacing: CGFloat(1.5 + lines / 5)) {
            ForEach(0..<3, id: \.self) { _ in
                Capsule().frame(width: 18, height: 2)
            }
        }
        .frame(height: 18)
    }
}

private struct ThemeSwatch: View {
    let name: String
    let palette: ReaderPalette
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack {
                    Circle().fill(palette.background.color)
                    if let path = palette.backgroundImagePath, let image = ReaderImageCache.image(at: path) {
                        Image(uiImage: image).resizable().scaledToFill().clipShape(Circle())
                    }
                    Text("文").font(.callout).foregroundStyle(palette.text.color)
                }
                .frame(width: 42, height: 42)
                .overlay(Circle().stroke(selected ? Color.accentColor : Color.gray.opacity(0.3), lineWidth: selected ? 3 : 1))
                Text(name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }
}
