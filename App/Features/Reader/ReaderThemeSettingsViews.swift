import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 主题与背景（参照 主流阅读软件 的阅读主题设置，结合 主流阅读软件 的自定义阅读背景）

struct ReaderThemeSection: View {
    @ObservedObject var settings: ReaderSettings
    let systemDark: Bool

    @State private var editor: ReaderThemeEditorTarget?
    @State private var showManager = false
    @State private var showPhotos = false
    @State private var photoItem: PhotosPickerItem?
    @State private var deleting: ReaderTheme?
    @State private var showSaveAs = false
    @State private var saveAsName = ""
    @State private var message: String?

    private var current: ReaderTheme { settings.effectiveTheme(systemDark: systemDark) }
    private var palette: ReaderPalette { settings.palette(for: current) }

    var body: some View {
        let _ = settings.themeRevision
        VStack(spacing: 14) {
            SettingsCard(title: "浅色主题") { swatchGrid(dark: false) }
            SettingsCard(title: "深色主题") {
                swatchGrid(dark: true)
                footnote("轻点选用；再点一次已选中的色块可以直接编辑它。「新建」做一套自己的主题；长按色块可编辑、隐藏或删除（内置主题删除后可在「管理主题」里恢复）。")
            }
            backgroundCard
            systemCard
            manageCard
        }
        .sheet(item: $editor) { target in
            ReaderThemeEditorView(settings: settings, target: target)
        }
        .sheet(isPresented: $showManager) {
            ReaderThemeManagerView(settings: settings, systemDark: systemDark)
        }
        .photosPicker(isPresented: $showPhotos, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task { @MainActor in
                if let data = try? await item.loadTransferable(type: Data.self) {
                    applyImage(data)
                } else {
                    message = "无法读取这张图片"
                }
                photoItem = nil
            }
        }
        .confirmationDialog("删除主题？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("删除「\(deleting?.name ?? "")」", role: .destructive) {
                if let theme = deleting { settings.updateThemes { ReaderThemeLibrary.delete(theme.id) } }
                deleting = nil
            }
            Button("取消", role: .cancel) { deleting = nil }
        } message: {
            Text(deleting?.isBuiltin == true ? "内置主题删除后可以在「管理主题」里恢复。" : "新建的主题删除后无法恢复。")
        }
        .alert("保存为新主题", isPresented: $showSaveAs) {
            TextField("主题名称", text: $saveAsName)
            Button("保存") { saveAsNewTheme() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("用当前主题的颜色和背景图新建一套主题。")
        }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    // MARK: 色块

    private func swatchGrid(dark: Bool) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 12) {
            ForEach(ReaderThemeLibrary.themes(dark: dark), id: \.id) { theme in
                // 长按不用 contextMenu：系统会把色块连同周围的玻璃卡片一起拎起来，出现一圈玻璃框；改成底部选项
                ReaderThemeSwatch(name: theme.name, palette: settings.palette(for: theme), selected: current == theme,
                                  action: {
                                      if current == theme {
                                          editor = ReaderThemeEditorTarget(themeID: theme.id, dark: dark)
                                      } else {
                                          settings.select(theme)
                                      }
                                  },
                                  menuItems: swatchMenu(theme))
            }
            Button {
                editor = ReaderThemeEditorTarget(themeID: nil, dark: dark)
            } label: {
                VStack(spacing: 5) {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.tint)
                        .frame(width: 42, height: 42)
                        .overlay(Circle().strokeBorder(Color.gray.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                    Text("新建").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(dark ? "新建深色主题" : "新建浅色主题")
        }
    }

    private func swatchMenu(_ theme: ReaderTheme) -> [PopoverMenuItem] {
        var items = [PopoverMenuItem(title: "编辑颜色和背景图", icon: "slider.horizontal.3", afterDismiss: true) {
            editor = ReaderThemeEditorTarget(themeID: theme.id, dark: theme.isDark)
        }]
        if theme != current {
            items.append(PopoverMenuItem(title: "隐藏", icon: "eye.slash") {
                settings.updateThemes { ReaderThemeLibrary.setHidden(theme.id, true) }
            })
        }
        items.append(PopoverMenuItem(title: "删除", icon: "trash", destructive: true, afterDismiss: true) { deleting = theme })
        return items
    }

    private var imageMenu: [PopoverMenuItem] {
        [PopoverMenuItem(title: "从相册选择", icon: "photo.on.rectangle", afterDismiss: true) { showPhotos = true },
         PopoverMenuItem(title: "从文件选择", icon: "folder", afterDismiss: true) { pickImageFile() }]
    }

    // MARK: 背景设置

    private var backgroundCard: some View {
        SettingsCard(title: "背景设置 · \(current.name)") {
            ReaderThemePreview(palette: palette, title: current.name)
            let imageName = ReaderThemeLibrary.imageName(current.id)
            Toggle("使用背景图", isOn: Binding(
                get: { ReaderThemeLibrary.usesImage(current.id) && imageName != nil },
                set: { on in
                    if on, imageName == nil { showPhotos = true } else { modifyCurrent { $0.usesImage = on } }
                }))
            PopoverMenu(items: imageMenu) {
                rowLabel(imageName == nil ? "选择背景图片" : "更换背景图片", icon: "photo")
            }
            if imageName != nil {
                Button(role: .destructive) {
                    modifyCurrent { $0.imageName = nil; $0.usesImage = false }
                } label: { rowLabel("删除背景图片", icon: "trash", destructive: true) }
                .buttonStyle(.plain)
            }
            ColorPicker("文字颜色", selection: Binding(
                get: { palette.text.color },
                set: { color in modifyCurrent { $0.text = RGBAColor(UIColor(color)) } }), supportsOpacity: false)
            ColorPicker("背景颜色", selection: Binding(
                get: { palette.background.color },
                set: { color in modifyCurrent { $0.background = RGBAColor(UIColor(color)) } }), supportsOpacity: false)
            Button {
                let auto = ReaderThemeLibrary.automaticText(for: palette.background)
                modifyCurrent { $0.text = auto }
            } label: { rowLabel("按背景自动设置文字颜色", icon: "wand.and.stars") }
            .buttonStyle(.plain)
            if ReaderThemeLibrary.contrast(palette.text, palette.background) < 3 {
                Label("文字和背景颜色太接近，阅读时可能看不清。", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .cardFootnote()
            }
            if current.isBuiltin, ReaderThemeLibrary.override(current.id) != nil {
                Button {
                    settings.updateThemes { ReaderThemeLibrary.setOverride(current.id, nil) }
                } label: { rowLabel("恢复「\(current.name)」原来的颜色", icon: "arrow.uturn.backward") }
                .buttonStyle(.plain)
            }
            footnote("改文字颜色、背景颜色或背景图会直接保存到当前选中的「\(current.name)」，不会切换到别的主题。背景图铺满阅读页，文字颜色仍按上面的设置。")
        }
    }

    // MARK: 跟随系统

    private var systemCard: some View {
        SettingsCard(title: "深浅色") {
            if ReaderThemeBinding.isBound {
                Label("已在「外观主题 › 主题切换」绑定阅读主题，阅读页底色与文字跟随外观主题；关闭绑定后这里的主题才生效。",
                      systemImage: "link")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .cardFootnote()
            }
            Toggle("跟随系统深色模式", isOn: $settings.followSystemAppearance)
            footnote(settings.followSystemAppearance
                     ? "系统浅色时用「\(settings.dayTheme.name)」，深色时用「\(settings.nightTheme.name)」；在上面点选即可更换。"
                     : "开启后，系统切到深色时自动换成选中的深色主题，切回浅色时恢复选中的浅色主题。")
        }
    }

    // MARK: 主题管理

    private var manageCard: some View {
        SettingsCard(title: "主题管理") {
            Button { showManager = true } label: { rowLabel("管理主题（显示 / 隐藏 / 恢复）", icon: "eye", chevron: true) }
                .buttonStyle(.plain)
            Button {
                saveAsName = current.name + " 副本"
                showSaveAs = true
            } label: { rowLabel("保存为新主题", icon: "plus.square.on.square") }
            .buttonStyle(.plain)
            Button { exportCurrent() } label: { rowLabel("导出当前主题", icon: "square.and.arrow.up") }
                .buttonStyle(.plain)
            Button { importPack() } label: { rowLabel("导入主题包", icon: "square.and.arrow.down") }
                .buttonStyle(.plain)
            footnote("主题包含配色、背景图、字号、间距、边距和章节标题；字体文件和翻页方式不包含在内。")
        }
    }

    // MARK: 动作

    private struct Fields {
        var background: RGBAColor
        var text: RGBAColor
        var imageName: String?
        var usesImage: Bool
    }

    /// 修改当前主题（内置主题改的是它自己的覆盖值，新建主题直接改）
    private func modifyCurrent(_ change: (inout Fields) -> Void) {
        let id = current.id
        let base = settings.palette(for: current)
        var fields = Fields(background: base.background, text: base.text,
                            imageName: ReaderThemeLibrary.imageName(id), usesImage: ReaderThemeLibrary.usesImage(id))
        change(&fields)
        settings.updateThemes {
            if var user = ReaderThemeLibrary.userTheme(id) {
                user.background = fields.background
                user.text = fields.text
                user.imageName = fields.imageName
                user.usesImage = fields.usesImage && fields.imageName != nil
                ReaderThemeLibrary.saveUserTheme(user)
            } else if ReaderThemeLibrary.builtin(id) != nil {
                ReaderThemeLibrary.setOverride(id, ReaderThemeLibrary.Override(
                    background: fields.background, text: fields.text,
                    imageName: fields.imageName, usesImage: fields.usesImage && fields.imageName != nil))
            }
        }
    }

    private func applyImage(_ data: Data) {
        guard let name = CustomThemeImage.save(data) else {
            message = "无法读取这张图片"
            return
        }
        modifyCurrent { $0.imageName = name; $0.usesImage = true }
    }

    private func pickImageFile() {
        DocumentPicker.shared.present(types: [.image], allowsMultiple: false) { urls in
            guard let url = urls.first else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) { applyImage(data) } else { message = "无法读取这张图片" }
        }
    }

    private func saveAsNewTheme() {
        guard ReaderThemeLibrary.userThemes().count < ReaderThemeLibrary.maxUserThemes else {
            message = "新建主题已有 \(ReaderThemeLibrary.maxUserThemes) 套，请先删掉不用的。"
            return
        }
        let name = saveAsName.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = settings.palette(for: current)
        var imageName: String?
        if let old = ReaderThemeLibrary.imageName(current.id),
           let data = try? Data(contentsOf: CustomThemeImage.url(for: old)) {
            imageName = CustomThemeImage.save(data)
        }
        let theme = ReaderThemeLibrary.UserTheme(
            id: ReaderThemeLibrary.newUserThemeID(), name: name.isEmpty ? "我的主题" : name, dark: current.isDark,
            background: base.background, text: base.text,
            imageName: imageName, usesImage: imageName != nil && ReaderThemeLibrary.usesImage(current.id))
        settings.updateThemes { ReaderThemeLibrary.saveUserTheme(theme) }
        settings.select(ReaderTheme(id: theme.id))
    }

    private func exportCurrent() {
        let base = settings.palette(for: current)
        var imageData: Data?
        if let name = ReaderThemeLibrary.imageName(current.id) {
            imageData = try? Data(contentsOf: CustomThemeImage.url(for: name))
        }
        let pack = ReaderThemePack(
            name: current.name, dark: current.isDark, background: base.background, text: base.text,
            usesImage: ReaderThemeLibrary.usesImage(current.id) && imageData != nil, imageData: imageData,
            fontSize: settings.fontSize, lineSpacing: settings.lineSpacing, paragraphSpacing: settings.paragraphSpacing,
            letterSpacing: settings.letterSpacing, indent: settings.indent, justified: settings.justified,
            boldText: settings.boldText, margin: settings.margin, verticalMargin: settings.verticalMargin,
            titleCentered: settings.titleCentered, titleSizeDelta: settings.titleSizeDelta, titleBold: settings.titleBold)
        guard let data = try? JSONEncoder().encode(pack) else { return }
        let safeName = current.name.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory
            .appending(path: "阅读主题-\(safeName).\(ReaderThemePack.fileExtension)")
        do {
            try data.write(to: url, options: .atomic)
            ShareSheet.present(url)
        } catch {
            message = "导出失败：\(error.localizedDescription)"
        }
    }

    private func importPack() {
        var types: [UTType] = [.json, .data]
        if let custom = UTType(filenameExtension: ReaderThemePack.fileExtension) { types.insert(custom, at: 0) }
        DocumentPicker.shared.present(types: types, allowsMultiple: false) { urls in
            guard let url = urls.first else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url),
                  let pack = try? JSONDecoder().decode(ReaderThemePack.self, from: data),
                  pack.format == ReaderThemePack.formatID else {
                message = "无法导入这个主题包。"
                return
            }
            guard ReaderThemeLibrary.userThemes().count < ReaderThemeLibrary.maxUserThemes else {
                message = "新建主题已有 \(ReaderThemeLibrary.maxUserThemes) 套，请先删掉不用的再导入。"
                return
            }
            let imageName = pack.imageData.flatMap { CustomThemeImage.save($0) }
            let name = pack.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let theme = ReaderThemeLibrary.UserTheme(
                id: ReaderThemeLibrary.newUserThemeID(), name: name.isEmpty ? "导入的主题" : name, dark: pack.dark,
                background: pack.background, text: pack.text,
                imageName: imageName, usesImage: pack.usesImage && imageName != nil)
            settings.updateThemes { ReaderThemeLibrary.saveUserTheme(theme) }
            if let v = pack.fontSize { settings.fontSize = min(max(v, 12), 40) }
            if let v = pack.lineSpacing { settings.lineSpacing = min(max(v, 0), 40) }
            if let v = pack.paragraphSpacing { settings.paragraphSpacing = min(max(v, 0), 60) }
            if let v = pack.letterSpacing { settings.letterSpacing = min(max(v, 0), 0.5) }
            if let v = pack.indent { settings.indent = min(max(v, 0), 4) }
            if let v = pack.justified { settings.justified = v }
            if let v = pack.boldText { settings.boldText = v }
            if let v = pack.margin { settings.margin = min(max(v, 4), 64) }
            if let v = pack.verticalMargin { settings.verticalMargin = min(max(v, 0), 60) }
            if let v = pack.titleCentered { settings.titleCentered = v }
            if let v = pack.titleSizeDelta { settings.titleSizeDelta = min(max(v, 0), 16) }
            if let v = pack.titleBold { settings.titleBold = v }
            settings.select(ReaderTheme(id: theme.id))
            message = "已导入「\(theme.name)」"
        }
    }

    // MARK: 小组件

    private func rowLabel(_ title: String, icon: String, destructive: Bool = false, chevron: Bool = false) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .frame(width: 22)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(destructive ? AnyShapeStyle(Color.red) : AnyShapeStyle(.tint))
            Text(title).foregroundStyle(destructive ? Color.red : Color.primary)
            Spacer(minLength: 8)
            if chevron {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .frame(minHeight: 32)
        .contentShape(Rectangle())
    }

    private func footnote(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).cardFootnote()
    }
}

// MARK: - 色块

struct ReaderThemeSwatch: View {
    let name: String
    let palette: ReaderPalette
    let selected: Bool
    let action: () -> Void
    /// 长按弹出的选项（锚定在色块旁边的弹窗，不用 contextMenu，避免整块卡片被拎起出现玻璃框）
    var menuItems: [PopoverMenuItem] = []
    @State private var showMenu = false

    var body: some View {
        VStack(spacing: 5) {
                ZStack {
                    Circle().fill(palette.background.color)
                    if let path = palette.backgroundImagePath, let image = ReaderImageCache.image(at: path) {
                        Image(uiImage: image).resizable().scaledToFill().frame(width: 42, height: 42).clipShape(Circle())
                    }
                    Text("文").font(.callout).foregroundStyle(palette.text.color)
                }
                .frame(width: 42, height: 42)
                .overlay(Circle().stroke(selected ? Color.accentColor : Color.gray.opacity(0.3), lineWidth: selected ? 3 : 1))
                Text(name).font(.caption2).foregroundStyle(selected ? .primary : .secondary).lineLimit(1)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .onLongPressGesture(minimumDuration: 0.45) {
            guard !menuItems.isEmpty else { return }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            showMenu = true
        }
        .popoverMenu(isPresented: $showMenu, items: menuItems)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "更多操作") { if !menuItems.isEmpty { showMenu = true } }
    }
}

/// 阅读页预览：背景色或背景图上显示一段正文
struct ReaderThemePreview: View {
    let palette: ReaderPalette
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 15, weight: .semibold))
            Text("床前明月光，疑是地上霜。举头望明月，低头思故乡。这是阅读页的文字效果预览。")
                .font(.system(size: 13))
                .lineSpacing(4)
        }
        .foregroundStyle(palette.text.color)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                palette.background.color
                if let path = palette.backgroundImagePath, let image = ReaderImageCache.image(at: path) {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.gray.opacity(0.25), lineWidth: 0.5))
    }
}

// MARK: - 编辑 / 新建

struct ReaderThemeEditorTarget: Identifiable {
    let id = UUID()
    /// nil：新建
    let themeID: String?
    let dark: Bool
}

struct ReaderThemeEditorView: View {
    @ObservedObject var settings: ReaderSettings
    let target: ReaderThemeEditorTarget
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var dark = false
    @State private var background = RGBAColor(red: 1, green: 1, blue: 1)
    @State private var text = RGBAColor(red: 0.12, green: 0.12, blue: 0.12)
    @State private var automaticText = false
    @State private var imageName: String?
    @State private var usesImage = false
    @State private var originalImage: String?
    /// 编辑期间新存的图片；取消时删掉
    @State private var createdImages: Set<String> = []
    @State private var showPhotos = false
    @State private var photoItem: PhotosPickerItem?
    @State private var message: String?
    @State private var loaded = false

    private var isNew: Bool { target.themeID == nil }
    private var isBuiltin: Bool { target.themeID.flatMap { ReaderThemeLibrary.builtin($0) } != nil }
    private var effectiveText: RGBAColor { automaticText ? ReaderThemeLibrary.automaticText(for: background) : text }
    private var previewPalette: ReaderPalette {
        ReaderPalette(background: background, text: effectiveText,
                      backgroundImagePath: usesImage ? imageName.map { CustomThemeImage.url(for: $0).path } : nil)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    ReaderThemePreview(palette: previewPalette, title: name.isEmpty ? "预览" : name)
                    SettingsCard(title: "名称") {
                        if isBuiltin {
                            Text(name).foregroundStyle(.secondary)
                        } else {
                            TextField("主题名称", text: $name)
                        }
                        if isNew {
                            GlassSegmented(options: [(value: false, title: "浅色主题"), (value: true, title: "深色主题")],
                                           selection: $dark)
                        }
                    }
                    SettingsCard(title: "颜色") {
                        ColorPicker("背景颜色", selection: Binding(
                            get: { background.color }, set: { background = RGBAColor(UIColor($0)) }), supportsOpacity: false)
                        Toggle("自动文字颜色", isOn: $automaticText)
                        if !automaticText {
                            ColorPicker("文字颜色", selection: Binding(
                                get: { text.color }, set: { text = RGBAColor(UIColor($0)) }), supportsOpacity: false)
                        }
                        if ReaderThemeLibrary.contrast(effectiveText, background) < 3 {
                            Label("文字和背景颜色太接近，阅读时可能看不清。", systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .cardFootnote()
                        }
                    }
                    SettingsCard(title: "背景图片") {
                        Toggle("使用背景图", isOn: Binding(
                            get: { usesImage && imageName != nil },
                            set: { on in if on, imageName == nil { showPhotos = true } else { usesImage = on } }))
                        PopoverMenu(items: [
                            PopoverMenuItem(title: "从相册选择", icon: "photo.on.rectangle", afterDismiss: true) { showPhotos = true },
                            PopoverMenuItem(title: "从文件选择", icon: "folder", afterDismiss: true) { pickImageFile() }
                        ]) {
                            Label(imageName == nil ? "选择背景图" : "更换背景图", systemImage: "photo")
                                .foregroundStyle(.tint)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        if imageName != nil {
                            Button(role: .destructive) {
                                imageName = nil
                                usesImage = false
                            } label: {
                                Label("移除背景图", systemImage: "trash")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.red)
                        }
                        Text("背景图铺满阅读页，文字颜色仍按上面的设置；不用背景图时显示背景颜色。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .cardFootnote()
                    }
                }
                .padding(16)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .themePage(.settings)
            .navigationTitle(isNew ? (dark ? "新建深色主题" : "新建浅色主题") : "编辑「\(name)」")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { cancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                }
            }
        }
        .interactiveDismissDisabled()
        .onAppear(perform: load)
        .photosPicker(isPresented: $showPhotos, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task { @MainActor in
                if let data = try? await item.loadTransferable(type: Data.self) {
                    useImage(data)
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

    private func load() {
        guard !loaded else { return }
        loaded = true
        dark = target.dark
        if let id = target.themeID {
            let palette = ReaderThemeLibrary.palette(for: id)
            name = ReaderThemeLibrary.name(of: id)
            dark = ReaderThemeLibrary.isDark(id)
            background = palette.background
            text = palette.text
            imageName = ReaderThemeLibrary.imageName(id)
            usesImage = ReaderThemeLibrary.usesImage(id)
            originalImage = imageName
        } else {
            name = ""
            background = target.dark ? ReaderThemeLibrary.hex(0x1C1C1E) : ReaderThemeLibrary.hex(0xFAF6EE)
            text = ReaderThemeLibrary.automaticText(for: background)
            automaticText = true
        }
    }

    private func useImage(_ data: Data) {
        guard let saved = CustomThemeImage.save(data) else {
            message = "无法读取这张图片"
            return
        }
        createdImages.insert(saved)
        imageName = saved
        usesImage = true
    }

    private func pickImageFile() {
        DocumentPicker.shared.present(types: [.image], allowsMultiple: false) { urls in
            guard let url = urls.first else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) { useImage(data) } else { message = "无法读取这张图片" }
        }
    }

    private func cancel() {
        for image in createdImages { CustomThemeImage.remove(image) }
        dismiss()
    }

    private func save() {
        // 编辑期间换过、最后没用上的图片删掉
        for image in createdImages where image != imageName { CustomThemeImage.remove(image) }
        let finalText = effectiveText
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = target.themeID {
            settings.updateThemes {
                if var user = ReaderThemeLibrary.userTheme(id) {
                    user.name = trimmed.isEmpty ? user.name : trimmed
                    user.background = background
                    user.text = finalText
                    user.imageName = imageName
                    user.usesImage = usesImage && imageName != nil
                    ReaderThemeLibrary.saveUserTheme(user)
                } else if ReaderThemeLibrary.builtin(id) != nil {
                    ReaderThemeLibrary.setOverride(id, ReaderThemeLibrary.Override(
                        background: background, text: finalText, imageName: imageName,
                        usesImage: usesImage && imageName != nil))
                }
            }
            if originalImage != imageName, let old = originalImage, ReaderThemeLibrary.imageName(id) != old {
                CustomThemeImage.remove(old)
            }
        } else {
            guard ReaderThemeLibrary.userThemes().count < ReaderThemeLibrary.maxUserThemes else {
                message = "新建主题已有 \(ReaderThemeLibrary.maxUserThemes) 套，请先删掉不用的。"
                return
            }
            let theme = ReaderThemeLibrary.UserTheme(
                id: ReaderThemeLibrary.newUserThemeID(),
                name: trimmed.isEmpty ? (dark ? "我的深色主题" : "我的浅色主题") : trimmed,
                dark: dark, background: background, text: finalText,
                imageName: imageName, usesImage: usesImage && imageName != nil)
            settings.updateThemes { ReaderThemeLibrary.saveUserTheme(theme) }
            settings.select(ReaderTheme(id: theme.id))
        }
        dismiss()
    }
}

// MARK: - 管理主题

struct ReaderThemeManagerView: View {
    @ObservedObject var settings: ReaderSettings
    let systemDark: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var isSelecting = false
    @State private var selection = Set<String>()
    @State private var confirmDelete = false

    var body: some View {
        let _ = settings.themeRevision
        let current = settings.effectiveTheme(systemDark: systemDark)
        let selectable = (ReaderThemeLibrary.themes(dark: false, includeHidden: true)
                          + ReaderThemeLibrary.themes(dark: true, includeHidden: true)).map(\.id).filter { $0 != current.id }
        let hidden = ReaderThemeLibrary.hiddenIDs()
        let deleted = ReaderThemeLibrary.builtins.filter { ReaderThemeLibrary.deletedIDs().contains($0.id) }
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    group("浅色主题", dark: false, current: current, hidden: hidden)
                    group("深色主题", dark: true, current: current, hidden: hidden)
                    if !deleted.isEmpty, !isSelecting {
                        SettingsCard(title: "已删除的内置主题") {
                            ForEach(deleted, id: \.id) { item in
                                HStack {
                                    Text(item.name)
                                    Spacer()
                                    Button("恢复") {
                                        settings.updateThemes { ReaderThemeLibrary.restoreDeleted(item.id) }
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                        }
                    }
                    Text("关掉的主题不会出现在色块里；当前正在用的主题始终显示、不能隐藏或删除。点「选择」可以多选显示、隐藏或删除，删掉的内置主题可以在这里恢复。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(16)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .themePage(.settings)
            .navigationTitle("管理主题")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    SelectModeButton(isSelecting: $isSelecting) { selection.removeAll() }
                }
                if !isSelecting {
                    ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if isSelecting {
                    BatchSelectionBar(selection: $selection, all: selectable, unit: "个", hint: "选择主题（正在用的不能选）", actions: [
                        BatchAction(title: "显示", icon: "eye") {
                            settings.updateThemes { selection.forEach { ReaderThemeLibrary.setHidden($0, false) } }
                        },
                        BatchAction(title: "隐藏", icon: "eye.slash") {
                            settings.updateThemes { selection.forEach { ReaderThemeLibrary.setHidden($0, true) } }
                        },
                        BatchAction(title: "删除", icon: "trash", destructive: true) { confirmDelete = true }
                    ])
                }
            }
            .confirmationDialog("删除选中的 \(selection.count) 个主题？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    let ids = selection.filter { $0 != current.id }
                    settings.updateThemes { ids.forEach { ReaderThemeLibrary.delete($0) } }
                    selection.removeAll()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("内置主题删除后可以在这里恢复，新建的主题删除后无法恢复。")
            }
        }
    }

    private func group(_ title: String, dark: Bool, current: ReaderTheme, hidden: Set<String>) -> some View {
        SettingsCard(title: title) {
            ForEach(ReaderThemeLibrary.themes(dark: dark, includeHidden: true), id: \.id) { theme in
                if isSelecting {
                    SelectableRow(id: theme.id, isSelecting: theme != current, selection: $selection) {
                        HStack(spacing: 10) {
                            Circle().fill(settings.palette(for: theme).background.color)
                                .frame(width: 22, height: 22)
                                .overlay(Circle().stroke(Color.gray.opacity(0.3), lineWidth: 0.5))
                            Text(theme.name)
                            if theme == current { Text("使用中").font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            if hidden.contains(theme.id), theme != current {
                                Text("已隐藏").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .frame(minHeight: 34)
                        .opacity(theme == current ? 0.5 : 1)
                    }
                } else {
                Toggle(isOn: Binding(
                    get: { theme == current || !hidden.contains(theme.id) },
                    set: { on in settings.updateThemes { ReaderThemeLibrary.setHidden(theme.id, !on) } })) {
                    HStack(spacing: 10) {
                        Circle().fill(settings.palette(for: theme).background.color)
                            .frame(width: 22, height: 22)
                            .overlay(Circle().stroke(Color.gray.opacity(0.3), lineWidth: 0.5))
                        Text(theme.name)
                        if theme == current { Text("使用中").font(.caption).foregroundStyle(.secondary) }
                    }
                }
                .disabled(theme == current)
                }
            }
        }
    }
}
