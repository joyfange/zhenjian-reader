import SwiftUI
import PhotosUI
import UIKit

/// 阅读设置：文字、排版、标题、背景、翻页、显示（玻璃卡片）
struct ReaderSettingsSheet: View {
    @ObservedObject var settings: ReaderSettings
    let isEPUB: Bool
    let systemDark: Bool

    @ObservedObject private var replaceRules = ReplaceRuleStore.shared
    /// 标题样式库：改了样式（或本书开关）后这里的摘要、开关立即跟着变
    @ObservedObject private var titleLibrary = ChapterTitleLibrary.shared
    @State private var fonts: [ImportedFont] = []
    @State private var message: String?
    @State private var confirmsReset = false
    /// 长按字体点了删除（先确认，v0.61.1）
    @State private var pendingFontDelete: ImportedFont?
    @AppStorage(ReaderMenuAutoHide.key) private var menuAutoHide = false

    /// 「我的」里按分区单独打开：字体与排版、主题与背景、翻页与显示
    enum Focus: String, Hashable {
        case all, typography, theme, pageTurn, readerTheme, titleStyle, headerFooter, textProcessing, highlight

        var title: String {
            switch self {
            case .titleStyle: return "标题样式"
            case .highlight: return "正则高亮"
            case .headerFooter: return "页眉与页脚"
            case .textProcessing: return "繁简与替换"
            case .all: return "阅读设置"
            case .typography: return "文字与排版"
            case .theme: return "主题与背景"
            case .pageTurn: return "翻页方式"
            case .readerTheme: return "阅读界面"
            }
        }
    }

    var focus: Focus = .all
    /// true：推入现有导航栈（「我的」）；false：作为弹窗自带导航栈（阅读页）
    var embedded = false
    /// 标题样式预览用的章节名（阅读页里传当前章）
    var sampleTitle: String? = nil
    /// 当前书（标题样式「本书单独设置」用）
    var bookID: String? = nil
    /// 当前书名（正则高亮「只对本书生效」用）
    var bookTitle: String? = nil
    /// 当前章开头的正文（标题样式预览用）
    var sampleBody: String? = nil
    /// 当前书的章节名（标题样式预览里可以换成本书任意一章）
    var bookChapters: [String] = []
    /// 标题样式预览用真实章节排版（EPUB 书自带 CSS、TXT 原文都和阅读页一样）
    var chapterSource: TitleChapterSource? = nil

    var body: some View {
        Group {
            if embedded {
                content.themePage(.settings).hidesRootTabBar()
            } else if focus == .all {
                // 阅读页样式面板的「更多设置」：按分类列出全部阅读设置
                NavigationStack { moreSettings }
            } else if focus == .headerFooter {
                NavigationStack { ReaderTipSettingsPage(settings: settings, systemDark: systemDark, showsPreview: false) }
            } else if focus == .highlight {
                NavigationStack {
                    ReaderHighlightSettingsPage(settings: settings, systemDark: systemDark,
                                                book: bookID.map { ReaderHighlightBookRef(id: $0, title: bookTitle ?? "本书") })
                }
            } else if focus == .titleStyle {
                NavigationStack { ChapterTitleHomePage(settings: settings, systemDark: systemDark, sampleTitle: sampleTitle, sampleBody: sampleBody, bookID: bookID, isRichBook: isEPUB, bookChapters: bookChapters, chapterSource: chapterSource) }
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
                }
                if focus == .all {
                    titleCard
                }
                if focus == .all || focus == .theme || focus == .readerTheme {
                    themeCard
                }
                if focus == .all || focus == .pageTurn {
                    pageTurnCard
                }
                if focus == .all || focus == .textProcessing {
                    textProcessingCard
                }
                if focus == .all {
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

    // MARK: 更多设置（分类）

    /// 阅读页样式面板的「更多设置」：只放面板和其它入口里没有的设置（参照 主流阅读软件 阅读设置的其余项）
    private var moreSettings: some View {
        ScrollView {
            VStack(spacing: 14) {
                SettingsCard(title: "排版") {
                    Toggle("竖排", isOn: $settings.verticalText)
                    Text(settings.pageTurn == .scroll
                         ? "滚动翻页时保持横排，换成其他翻页方式后生效。"
                         : "文字从上到下成列、从右往左排，翻页方向随之反过来：点左侧或向右滑翻到下一页。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .cardFootnote()
                    if isEPUB {
                        Toggle("使用书内样式", isOn: $settings.publisherStyles)
                        Text("关闭后 EPUB 的颜色、字体、对齐与缩进都按阅读设置显示。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .cardFootnote()
                    }
                }
                SettingsCard(title: "屏幕") {
                    Toggle("阅读时屏幕常亮", isOn: $settings.keepScreenOn)
                    Toggle("菜单 5 秒不操作自动隐藏", isOn: $menuAutoHide)
                    Text("呼出菜单后 5 秒没碰它就收起；打开样式面板、书籍卡片或拖滑杆时不会收。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .cardFootnote()
                }
                SettingsCard(title: "恢复") {
                    Button("恢复默认排版") { confirmsReset = true }
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .center)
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
        .confirmationDialog("删除字体「\(pendingFontDelete?.displayName ?? "")」？",
                            isPresented: Binding(get: { pendingFontDelete != nil }, set: { if !$0 { pendingFontDelete = nil } }),
                            titleVisibility: .visible) {
            Button("删除字体", role: .destructive) {
                if let font = pendingFontDelete {
                    if settings.customFontName == font.postScriptName { settings.customFontName = nil }
                    FontStore.delete(font)
                    fonts = FontStore.list()
                }
                pendingFontDelete = nil
            }
            Button("取消", role: .cancel) { pendingFontDelete = nil }
        } message: {
            Text("字体文件会从枕简里删除，无法恢复；正文正在用它时换回系统字体。")
        }
        .confirmationDialog("恢复默认排版？", isPresented: $confirmsReset, titleVisibility: .visible) {
            Button("恢复默认", role: .destructive) { settings.resetTypography() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("字号、行距、段距、字距、缩进、边距、加粗和标题样式回到默认值，主题和页眉页脚不变。")
        }
    }

    private func categoryLink<Destination: View>(_ title: String, icon: String,
                                                 @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .themeIcon()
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
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { pendingFontDelete = font }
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
            NavigationLink {
                ChapterTitleHomePage(settings: settings, systemDark: systemDark, sampleTitle: sampleTitle, sampleBody: sampleBody, bookID: bookID, isRichBook: isEPUB, bookChapters: bookChapters, chapterSource: chapterSource)
            } label: {
                navLine("标题样式", detail: titleLibrary.summary(bookID: bookID))
            }
            .buttonStyle(.plain)
            if let bookID {
                // 快速开关：本书不用标题样式（书里自带的标题照原样显示），再打开就跟随全局
                Toggle("本书使用标题样式", isOn: Binding(get: { titleStyleInUse }, set: { on in
                    if on {
                        titleLibrary.selectForBook(bookID, nil)
                        if titleLibrary.effectiveStyle(bookID: bookID, format: isEPUB ? "epub" : "txt") == nil {
                            // 全局没有（或生效范围不含这类书）：本书单独用全局样式，没有全局样式时用默认样式
                            titleLibrary.selectForBook(bookID, titleLibrary.data.globalID ?? (TitlePresets.prefix + "quiet"))
                        }
                    } else {
                        titleLibrary.selectForBook(bookID, "")
                    }
                }))
            }
            if titleStyleInUse {
                Text("标题的字体、字号、对齐、间距在「标题样式」里设置。").font(.caption).foregroundStyle(.secondary).cardFootnote()
            } else {
                ValueSlider(title: "标题字号（比正文大）", value: $settings.titleSizeDelta, range: 0...16, step: 1,
                            format: { "+" + ValueSlider.integer($0) }, unit: "pt")
                Toggle("标题居中", isOn: $settings.titleCentered)
                Toggle("标题加粗", isOn: $settings.titleBold)
            }
            if isEPUB {
                Toggle("使用书内样式", isOn: $settings.publisherStyles)
                Text("关闭后 EPUB 的颜色、字体、对齐与缩进都按上面的设置显示。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .cardFootnote()
            }
        }
    }

    /// 当前书（没有书时按全局）实际在用标题样式
    private var titleStyleInUse: Bool {
        if let bookID { return titleLibrary.effectiveStyle(bookID: bookID, format: isEPUB ? "epub" : "txt") != nil }
        return titleLibrary.globalStyle != nil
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
        }
    }

    private func navLine(_ title: String, detail: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(detail).foregroundStyle(.secondary)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }

    // MARK: 显示

    private var displayCard: some View {
        SettingsCard(title: "显示") {
            NavigationLink {
                ReaderTipSettingsPage(settings: settings, systemDark: systemDark, showsPreview: embedded)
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
