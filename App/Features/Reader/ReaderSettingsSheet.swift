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
    @State private var photoItem: PhotosPickerItem?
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
            } else {
                NavigationStack { content }
            }
        }
        .onAppear { fonts = FontStore.list() }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task { @MainActor in
                if let data = try? await item.loadTransferable(type: Data.self), let name = CustomThemeImage.save(data) {
                    let old = settings.customImagePath
                    settings.customImagePath = name
                    CustomThemeImage.remove(old)
                    settings.select(.custom)
                } else {
                    message = "无法读取这张图片"
                }
                photoItem = nil
            }
        }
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

    // MARK: 文字

    private var textCard: some View {
        SettingsCard(title: "文字") {
            StepperRow(title: "字号", value: "\(Int(settings.fontSize))",
                       minus: { settings.fontSize = max(12, settings.fontSize - 1) },
                       plus: { settings.fontSize = min(40, settings.fontSize + 1) })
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
            StepperRow(title: "行距", value: "\(Int(settings.lineSpacing))",
                       minus: { settings.lineSpacing = max(0, settings.lineSpacing - 1) },
                       plus: { settings.lineSpacing = min(40, settings.lineSpacing + 1) })
            StepperRow(title: "段距", value: "\(Int(settings.paragraphSpacing))",
                       minus: { settings.paragraphSpacing = max(0, settings.paragraphSpacing - 2) },
                       plus: { settings.paragraphSpacing = min(60, settings.paragraphSpacing + 2) })
            StepperRow(title: "字距", value: String(format: "%.2f", settings.letterSpacing),
                       minus: { settings.letterSpacing = max(0, ((settings.letterSpacing - 0.05) * 100).rounded() / 100) },
                       plus: { settings.letterSpacing = min(0.5, ((settings.letterSpacing + 0.05) * 100).rounded() / 100) })
            StepperRow(title: "首行缩进", value: "\(settings.indent) 字",
                       minus: { settings.indent = max(0, settings.indent - 1) },
                       plus: { settings.indent = min(4, settings.indent + 1) })
            StepperRow(title: "左右边距", value: "\(Int(settings.margin))",
                       minus: { settings.margin = max(4, settings.margin - 2) },
                       plus: { settings.margin = min(64, settings.margin + 2) })
            StepperRow(title: "上下边距", value: "\(Int(settings.verticalMargin))",
                       minus: { settings.verticalMargin = max(0, settings.verticalMargin - 2) },
                       plus: { settings.verticalMargin = min(60, settings.verticalMargin + 2) })
            Toggle("两端对齐", isOn: $settings.justified)
            Button("恢复默认排版") { settings.resetTypography() }
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    // MARK: 标题

    private var titleCard: some View {
        SettingsCard(title: "章节标题") {
            StepperRow(title: "标题字号", value: "+\(Int(settings.titleSizeDelta))",
                       minus: { settings.titleSizeDelta = max(0, settings.titleSizeDelta - 1) },
                       plus: { settings.titleSizeDelta = min(16, settings.titleSizeDelta + 1) })
            Toggle("标题居中", isOn: $settings.titleCentered)
            Toggle("标题加粗", isOn: $settings.titleBold)
            if isEPUB {
                Toggle("使用书内样式", isOn: $settings.publisherStyles)
                Text("关闭后 EPUB 的颜色、字体、对齐与缩进都按上面的设置显示。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: 背景

    private var currentTheme: ReaderTheme { settings.effectiveTheme(systemDark: systemDark) }

    private var themeCard: some View {
        SettingsCard(title: "背景") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 12) {
                ForEach(ReaderTheme.allCases) { theme in
                    ThemeSwatch(name: theme.name, palette: settings.palette(for: theme), selected: currentTheme == theme) {
                        settings.followSystemAppearance = false
                        settings.select(theme)
                    }
                }
            }
            if currentTheme == .custom {
                ColorPicker("背景颜色", selection: Binding(
                    get: { settings.customBackground.color },
                    set: { settings.customBackground = RGBAColor(UIColor($0)) }), supportsOpacity: false)
                ColorPicker("文字颜色", selection: Binding(
                    get: { settings.customText.color },
                    set: { settings.customText = RGBAColor(UIColor($0)) }), supportsOpacity: false)
                HStack {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label(settings.customImagePath == nil ? "选择背景图片" : "更换背景图片", systemImage: "photo")
                    }
                    Spacer()
                    if settings.customImagePath != nil {
                        Button("移除", role: .destructive) {
                            let old = settings.customImagePath
                            settings.customImagePath = nil
                            CustomThemeImage.remove(old)
                        }
                    }
                }
                .font(.subheadline)
            }
            if ReaderThemeBinding.isBound {
                Label("已在「外观主题 › 主题切换」绑定阅读主题，阅读页底色与文字跟随外观主题；关闭绑定后这里的主题才生效。",
                      systemImage: "link")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Toggle("跟随系统深色模式", isOn: $settings.followSystemAppearance)
            if settings.followSystemAppearance {
                Text("系统浅色时用「\(settings.dayTheme.name)」，深色时用「\(settings.nightTheme.name)」。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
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
            }
        }
    }

    // MARK: 文字处理

    private var textProcessingCard: some View {
        SettingsCard(title: "文字处理") {
            HStack {
                Text("繁简转换")
                Spacer()
                Picker("繁简转换", selection: $settings.chineseConversion) {
                    ForEach(ChineseConversion.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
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
            Toggle("显示页眉（章节名）", isOn: $settings.showHeader)
            Toggle("显示页脚（时间、电量、进度）", isOn: $settings.showFooter)
            Toggle("阅读时屏幕常亮", isOn: $settings.keepScreenOn)
        }
    }
}

// MARK: - 组件

struct SettingsCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

private struct StepperRow: View {
    let title: String
    let value: String
    let minus: () -> Void
    let plus: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(.subheadline)
            Spacer()
            roundButton("minus", action: minus)
            Text(value)
                .font(.subheadline.monospacedDigit())
                .frame(minWidth: 48)
            roundButton("plus", action: plus)
        }
    }

    private func roundButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 34, height: 30)
                .background(Color.primary.opacity(0.07), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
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
