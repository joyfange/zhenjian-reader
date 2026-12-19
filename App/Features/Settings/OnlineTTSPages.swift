import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
import WebKit

// MARK: - 朗读：语音来源各页（系统语音、微软在线语音、朗读源、云端语音）与 AI 多角色
//
// 合并 legado 的「朗读管理」与 Yuedu 的「语音朗读设定」。

private let previewSample = "枕上诗书闲处好，门前风景雨来佳。"

/// 设置行：标题 + 右侧值 + 箭头
private struct TTSValueRow: View {
    let title: String
    let value: String
    var accessory = "chevron.right"

    var body: some View {
        HStack {
            Text(title).foregroundStyle(.primary)
            Spacer()
            Text(value).foregroundStyle(.secondary).lineLimit(1)
            Image(systemName: accessory)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accessory == "chevron.right" ? Color.secondary.opacity(0.65) : Color.accentColor)
        }
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }
}

private struct TTSActionRow: View {
    let title: String
    let icon: String
    var tint: Color = .accentColor
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Label(title, systemImage: icon).foregroundStyle(tint)
                Spacer()
                if busy { ProgressView() }
            }
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 语音行的弹出菜单：试听、设为默认 / 对白 / 本书语音
@MainActor
private func voiceActions(_ id: String, speech: ReadAloudController) -> [PopoverMenuItem] {
    var items = [
        PopoverMenuItem(title: speech.isActive ? "朗读中不能试听" : "试听", icon: "play.circle") {
            speech.previewVoice(id, sample: previewSample)
        },
        PopoverMenuItem(title: "设为默认语音", icon: "person.wave.2", checked: speech.voiceID == id) { speech.voiceID = id },
        PopoverMenuItem(title: "设为对白语音", icon: "quote.bubble", checked: speech.dialogueEnabled && speech.dialogueVoiceID == id) {
            speech.dialogueVoiceID = id
            speech.dialogueEnabled = true
        }
    ]
    if let book = speech.bookID {
        items.append(PopoverMenuItem(title: "设为《\(speech.currentBookTitle ?? "本书")》的语音", icon: "book",
                                     checked: speech.bookVoice(book) == id) {
            speech.setBookVoice(id, for: book)
        })
    }
    return items
}

/// 语音行右侧的标记：默认 / 对白
private struct VoiceBadges: View {
    let id: String
    @ObservedObject var speech: ReadAloudController

    var body: some View {
        HStack(spacing: 6) {
            if speech.voiceID == id {
                Text("默认").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.accentColor)
            }
            if speech.dialogueEnabled, speech.dialogueVoiceID == id {
                Text("对白").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.orange)
            }
            if let book = speech.bookID, speech.bookVoice(book) == id {
                Text("本书").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.purple)
            }
        }
    }
}

private struct OnlineErrorBanner: View {
    @ObservedObject var speech: ReadAloudController

    var body: some View {
        if let error = speech.onlineError {
            Label(error, systemImage: "exclamationmark.triangle")
                .font(.themed(.footnote))
                .foregroundStyle(.orange)
                .padding(.horizontal, 6)
        }
    }
}

// MARK: - 系统语音

struct SystemVoicesPage: View {
    @ObservedObject var speech: ReadAloudController
    @State private var personalVoice = ReadAloudController.personalVoiceStatus

    var body: some View {
        let options = ReadAloudController.voiceOptions
        let groups = Dictionary(grouping: options, by: \.group)
        let order = options.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
        MinePage(title: "系统语音") {
            MinePageSection(title: "个人语音",
                            footer: "授权后，你在「设置 › 辅助功能 › 个人语音」里录制的声音会出现在下面的「个人语音」分组里（iOS 17 起）。") {
                HStack {
                    Text("个人语音")
                    Spacer()
                    Text(personalVoice).foregroundStyle(.secondary)
                }
                .frame(minHeight: 50)
                if personalVoice == "未设置" {
                    MinePageDivider()
                    TTSActionRow(title: "允许使用个人语音", icon: "person.crop.circle.badge.checkmark") {
                        ReadAloudController.requestPersonalVoice { personalVoice = $0 }
                    }
                }
            }
            MinePageSection(title: nil) {
                voiceRow(id: "", title: "系统默认中文语音", detail: nil)
            }
            ForEach(order, id: \.self) { group in
                MinePageSection(title: group) {
                    ForEach(Array((groups[group] ?? []).enumerated()), id: \.element.id) { index, voice in
                        if index > 0 { MinePageDivider() }
                        voiceRow(id: voice.id, title: voice.title, detail: nil)
                    }
                }
            }
            Text("想要更自然的系统声音：系统设置 › 辅助功能 › 朗读内容 › 声音 › 中文，下载「增强」或「高级」语音，下载后会出现在这里。Siri 声音系统只留给自带应用使用。")
                .font(.themed(.caption))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
        }
        .onDisappear { speech.stopPreview() }
    }

    private func voiceRow(id: String, title: String, detail: String?) -> some View {
        PopoverMenu(items: voiceActions(id, speech: speech)) {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                VoiceBadges(id: id, speech: speech)
                Image(systemName: "ellipsis").foregroundStyle(.secondary)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
    }
}

// MARK: - 微软在线语音

struct EdgeVoicesPage: View {
    @ObservedObject var speech: ReadAloudController
    @State private var catalog = EdgeVoiceCatalog.cached
    @State private var loading = false
    @State private var message: String?
    @State private var search = ""
    @State private var favorites = EdgeVoiceFavorites.names
    @State private var showAll = false

    private var filteredCatalog: [EdgeVoice] {
        let keyword = search.trimmingCharacters(in: .whitespaces)
        let builtIn = Set(EdgeVoice.builtIn.map(\.name))
        let list = catalog.filter { !builtIn.contains($0.name) && (showAll || $0.name.hasPrefix("zh-")) }
        guard !keyword.isEmpty else { return list }
        return list.filter {
            $0.name.localizedCaseInsensitiveContains(keyword) || $0.title.localizedCaseInsensitiveContains(keyword)
                || $0.group.localizedCaseInsensitiveContains(keyword)
        }
    }

    var body: some View {
        MinePage(title: "微软在线语音") {
            OnlineErrorBanner(speech: speech)
            MinePageSection(title: "常用中文语音",
                            footer: "来自微软 Edge「大声朗读」，免费、无需登录，需要联网。点语音可以试听，或设为默认、对白、本书语音。") {
                ForEach(Array(EdgeVoice.builtIn.enumerated()), id: \.element.id) { index, voice in
                    if index > 0 { MinePageDivider() }
                    row(voice, favorable: false)
                }
            }
            MinePageSection(title: "更多语音",
                            footer: catalog.isEmpty
                            ? "联网获取微软全部 300 多个语音（含各国语言），收藏的语音会出现在各处的语音选择里。"
                            : "共 \(catalog.count) 个语音。点星号收藏，收藏的语音会出现在各处的语音选择里。") {
                TTSActionRow(title: catalog.isEmpty ? "获取全部微软语音" : "重新获取语音列表", icon: "arrow.down.circle", busy: loading) {
                    Task { await fetch() }
                }
                .disabled(loading)
                if !catalog.isEmpty {
                    MinePageDivider()
                    Toggle("显示其他语言", isOn: $showAll).frame(minHeight: 50)
                    MinePageDivider()
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索语音", text: $search)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    .frame(minHeight: 46)
                    ForEach(filteredCatalog.prefix(200)) { voice in
                        MinePageDivider()
                        row(voice, favorable: true)
                    }
                }
            }
        }
        .onDisappear { speech.stopPreview() }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func row(_ voice: EdgeVoice, favorable: Bool) -> some View {
        HStack(spacing: 10) {
            PopoverMenu(items: voiceActions(voice.id, speech: speech)) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(voice.title).foregroundStyle(.primary)
                        Text("\(voice.group) · \(voice.name)").font(.themed(.caption)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    VoiceBadges(id: voice.id, speech: speech)
                }
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            if favorable {
                Button {
                    EdgeVoiceFavorites.toggle(voice.name)
                    favorites = EdgeVoiceFavorites.names
                } label: {
                    Image(systemName: favorites.contains(voice.name) ? "star.fill" : "star")
                        .foregroundStyle(favorites.contains(voice.name) ? Color.yellow : Color.secondary)
                        .frame(width: 34, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(favorites.contains(voice.name) ? "取消收藏" : "收藏")
            }
        }
    }

    private func fetch() async {
        loading = true
        defer { loading = false }
        do {
            catalog = try await EdgeVoiceCatalog.fetch()
        } catch {
            message = error.localizedDescription
        }
    }
}

// MARK: - 朗读源（legado 格式）

struct HTTPSourcesPage: View {
    @ObservedObject var speech: ReadAloudController
    @ObservedObject private var store = HTTPTTSStore.shared
    @State private var editing: HTTPTTSSource?
    @State private var account: HTTPTTSSource?
    @State private var pendingDelete: Set<UUID> = []
    @State private var exportURL: URL?
    @State private var message: String?
    @State private var askingURL = false
    @State private var importAddress = ""
    @State private var search = ""
    @State private var editMode: EditMode = .inactive
    @State private var selection = Set<UUID>()

    private var filtered: [HTTPTTSSource] {
        let keyword = search.trimmingCharacters(in: .whitespaces)
        guard !keyword.isEmpty else { return store.sources }
        return store.sources.filter { $0.name.localizedCaseInsensitiveContains(keyword) || $0.url.localizedCaseInsensitiveContains(keyword) }
    }

    private var isSelecting: Bool { editMode.isEditing }

    var body: some View {
        List(selection: $selection) {
            Group {
                if let error = speech.onlineError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .selectionDisabled()
                }
                Section {
                    if filtered.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "waveform").font(.system(size: 30)).foregroundStyle(.secondary)
                            Text(store.sources.isEmpty ? "还没有朗读源" : "没有找到相关朗读源").font(.headline)
                            Text(store.sources.isEmpty ? "点右上角 + 新建、导入 legado 朗读源，或恢复内置朗读源。" : "换个关键词试试")
                                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                        .selectionDisabled()
                    }
                    ForEach(filtered) { source in
                        row(source).tag(source.id)
                    }
                    .onMove { from, to in
                        guard search.isEmpty else { return }
                        store.move(fromOffsets: from, toOffset: to)
                    }
                } footer: {
                    Text("朗读源和 legado（阅读）的格式一致。点「…」可以试听、设为默认 / 对白 / 本书语音、编辑、填写账号或登录、复制源 JSON。点「选择」可以多选导出、删除，拖动排序。")
                }
            }
            .glassListRow()
        }
        .scrollContentBackground(.hidden)
        .environment(\.editMode, $editMode)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "搜索朗读源")
        .themePage(.settings)
        .hidesRootTabBar()
        .navigationTitle("朗读源")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(isSelecting ? "完成" : "选择") {
                    withAnimation {
                        editMode = isSelecting ? .inactive : .active
                        selection.removeAll()
                    }
                }
                .disabled(store.sources.isEmpty && !isSelecting)
            }
            if !isSelecting {
                ToolbarItem(placement: .topBarTrailing) {
                    PopoverMenu(items: addMenu) {
                        Image(systemName: "plus").font(.system(size: 17, weight: .semibold)).frame(width: 34, height: 34)
                    }
                    .accessibilityLabel("新建或导入")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isSelecting { batchBar }
        }
        .onDisappear { speech.stopPreview() }
        .sheet(item: $editing) { source in
            HTTPTTSSourceEditor(source: source) { store.upsert($0) }
                .glassSheetBackground()
        }
        .sheet(item: $account) { source in
            HTTPSourceAccountPage(source: source)
                .glassSheetBackground()
        }
        .sheet(isPresented: Binding(get: { exportURL != nil }, set: { if !$0 { exportURL = nil } })) {
            if let exportURL { ActivitySheet(items: [exportURL]) }
        }
        .confirmationDialog(pendingDelete.count == 1 ? "删除这个朗读源？" : "删除选中的 \(pendingDelete.count) 个朗读源？",
                            isPresented: Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                let ids = pendingDelete.map(VoiceRef.httpID)
                if ids.contains(speech.voiceID) { speech.voiceID = "" }
                if ids.contains(speech.dialogueVoiceID) { speech.dialogueVoiceID = "" }
                store.delete(pendingDelete)
                selection.subtract(pendingDelete)
                pendingDelete = []
            }
            Button("取消", role: .cancel) { pendingDelete = [] }
        }
        .alert("从网址导入", isPresented: $askingURL) {
            TextField("https://", text: $importAddress)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("导入") { Task { await importFromURL() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("朗读源 JSON 的网址（单个或数组都可以），同名或同网址的朗读源会被覆盖。")
        }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func row(_ source: HTTPTTSSource) -> some View {
        let id = VoiceRef.httpID(source.id)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(source.name.isEmpty ? "未命名" : source.name).foregroundStyle(.primary).lineLimit(1)
                    if source.builtin != nil {
                        Text("内置").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    if !source.loginFields.isEmpty || source.webLoginURL != nil {
                        Image(systemName: "person.badge.key").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                Text(source.url).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                if isSelecting {
                    if selection.contains(source.id) { selection.remove(source.id) } else { selection.insert(source.id) }
                } else {
                    editing = source
                }
            }
            VoiceBadges(id: id, speech: speech)
            if !isSelecting {
                PopoverMenu(items: rowMenu(source)) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 40)
                        .contentShape(Rectangle())
                }
            }
        }
        .padding(.vertical, 2)
        .swipeActions(edge: .trailing) {
            Button("删除", role: .destructive) { pendingDelete = [source.id] }
        }
    }

    private func rowMenu(_ source: HTTPTTSSource) -> [PopoverMenuItem] {
        var items = voiceActions(VoiceRef.httpID(source.id), speech: speech)
        items.append(PopoverMenuItem(title: "编辑", icon: "pencil", afterDismiss: true) { editing = source })
        if !source.loginFields.isEmpty || source.webLoginURL != nil {
            items.append(PopoverMenuItem(title: "账号设置与登录", icon: "person.badge.key", afterDismiss: true) { account = source })
        }
        items.append(PopoverMenuItem(title: "复制源 JSON", icon: "doc.on.doc") {
            if let text = store.jsonText(source.id) {
                UIPasteboard.general.string = text
                message = "已复制朗读源 JSON"
            }
        })
        items.append(PopoverMenuItem(title: "复制一份", icon: "plus.square.on.square", afterDismiss: true) {
            if let copy = store.duplicate(source.id) { editing = copy }
        })
        items.append(PopoverMenuItem(title: "删除", icon: "trash", destructive: true, afterDismiss: true) {
            pendingDelete = [source.id]
        })
        return items
    }

    private var addMenu: [PopoverMenuItem] {
        [
            PopoverMenuItem(title: "新建朗读源", icon: "plus", afterDismiss: true) { editing = HTTPTTSSource(name: "", url: "") },
            PopoverMenuItem(title: "从文件导入", icon: "square.and.arrow.down", afterDismiss: true) { importFile() },
            PopoverMenuItem(title: "从剪贴板导入", icon: "doc.on.clipboard") { importClipboard() },
            PopoverMenuItem(title: "从网址导入", icon: "link", afterDismiss: true) {
                importAddress = ""
                askingURL = true
            },
            PopoverMenuItem(title: "导出全部", icon: "square.and.arrow.up", afterDismiss: true) {
                if let url = store.exportFile() { exportURL = url } else { message = "导出失败" }
            },
            PopoverMenuItem(title: "恢复内置朗读源", icon: "arrow.counterclockwise") {
                let count = store.restoreBuiltIns()
                message = count > 0 ? "已恢复 \(count) 个内置朗读源" : "内置朗读源都在"
            }
        ]
    }

    private var batchBar: some View {
        let allIDs = Set(filtered.map(\.id))
        let allSelected = !allIDs.isEmpty && allIDs.isSubset(of: selection)
        return HStack(spacing: 18) {
            Button(allSelected ? "取消全选" : "全选") {
                if allSelected { selection.subtract(allIDs) } else { selection.formUnion(allIDs) }
            }
            Button("反选") { selection = allIDs.subtracting(selection) }
            Spacer()
            Text("已选 \(selection.count)").font(.footnote).foregroundStyle(.secondary)
            Button {
                if let url = store.exportFile(selection) { exportURL = url }
            } label: {
                Image(systemName: "square.and.arrow.up")
            }
            .disabled(selection.isEmpty)
            Button {
                pendingDelete = selection
            } label: {
                Image(systemName: "trash").foregroundStyle(selection.isEmpty ? Color.secondary : Color.red)
            }
            .disabled(selection.isEmpty)
        }
        .font(.system(size: 15, weight: .semibold))
        .padding(.horizontal, 18)
        .frame(height: 52)
        .glassPanel(in: Capsule())
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private func importFile() {
        DocumentPicker.shared.present(types: [.json, .plainText, .text], allowsMultiple: false) { urls in
            guard let url = urls.first else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                message = "无法读取这个文件"
                return
            }
            report(store.importSources(from: data))
        }
    }

    private func importClipboard() {
        guard let text = UIPasteboard.general.string, let data = text.data(using: .utf8) else {
            message = "剪贴板里没有文字"
            return
        }
        report(store.importSources(from: data))
    }

    private func importFromURL() async {
        let address = importAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: address), url.scheme == "http" || url.scheme == "https" else {
            message = "网址无效"
            return
        }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            report(store.importSources(from: data))
        } catch {
            message = "下载失败：\(error.localizedDescription)"
        }
    }

    private func report(_ count: Int) {
        message = count > 0 ? "已导入 \(count) 个朗读源" : "没有可导入的朗读源（不是朗读源 JSON）"
    }
}

/// 编辑一个朗读源，带试听
struct HTTPTTSSourceEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var source: HTTPTTSSource
    let onSave: (HTTPTTSSource) -> Void
    @State private var sample = previewSample
    @State private var testing = false
    @State private var result: String?

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section("朗读源") {
                        TextField("名称", text: $source.name)
                        TextField("网址", text: $source.url, axis: .vertical)
                            .font(.system(.body, design: .monospaced))
                            .lineLimit(2...10)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }
                    Section {
                        TextField("请求头 JSON（可不填）", text: $source.header, axis: .vertical)
                            .font(.system(.footnote, design: .monospaced))
                            .lineLimit(1...6)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        TextField("返回类型校验，例如 audio（可不填）", text: $source.contentType)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        Toggle("启用 Cookie", isOn: $source.enabledCookieJar)
                    } header: {
                        Text("请求")
                    } footer: {
                        Text("和 legado 一样：{{speakText}} 是朗读文字、{{speakSpeed}} 是语速（正常为 10），{{ }} 里可以写 JS（如 java.encodeURI(speakText)）；整段可用 @js: 或 <js></js>；网址后加 ,{\"method\":\"POST\",\"body\":\"…\"} 发 POST。账号字段用 source.getLoginInfoMap().get('名称') 取。")
                    }
                    Section {
                        TextField("登录网址（可不填）", text: $source.loginUrl, axis: .vertical)
                            .font(.system(.footnote, design: .monospaced))
                            .lineLimit(1...4)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        TextField(#"账号字段 JSON，例如 [{"name":"AppKey","type":"text"}]"#, text: $source.loginUi, axis: .vertical)
                            .font(.system(.footnote, design: .monospaced))
                            .lineLimit(1...6)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    } header: {
                        Text("登录")
                    } footer: {
                        Text("登录网址是网页时，可以在「账号设置与登录」里打开网页登录，登录后的 Cookie 会带进朗读请求（需开启 Cookie）。legado 用脚本登录的朗读源暂不支持脚本部分，可以手动填写登录头。")
                    }
                    Section("试听") {
                        TextField("试听文字", text: $sample, axis: .vertical)
                        Button {
                            test()
                        } label: {
                            HStack {
                                Label("试听", systemImage: "play.circle")
                                if testing { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(source.url.isEmpty || testing || ReadAloudController.shared.isActive)
                        if let result {
                            Text(result).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                .glassListRow()
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(source.name.isEmpty ? "朗读源" : source.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    PopoverMenu(items: [
                        PopoverMenuItem(title: "粘贴源 JSON", icon: "doc.on.clipboard") { pasteSource() },
                        PopoverMenuItem(title: "复制源 JSON", icon: "doc.on.doc") { copySource() }
                    ]) {
                        Image(systemName: "ellipsis.circle").frame(width: 34, height: 34)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        if source.name.trimmingCharacters(in: .whitespaces).isEmpty { source.name = "朗读源" }
                        onSave(source)
                        dismiss()
                    }
                    .disabled(source.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onDisappear { OnlineVoicePreview.shared.stop() }
        }
    }

    private func pasteSource() {
        guard let text = UIPasteboard.general.string, let data = text.data(using: .utf8),
              let pasted = (try? JSONDecoder().decode(HTTPTTSSource.self, from: data))
                ?? (try? JSONDecoder().decode([HTTPTTSSource].self, from: data))?.first else {
            result = "剪贴板里不是朗读源 JSON"
            return
        }
        let id = source.id
        let builtin = source.builtin
        source = pasted
        source.id = id
        source.builtin = builtin
        result = "已粘贴「\(pasted.name)」，保存后生效"
    }

    private func copySource() {
        if let data = try? JSONSerialization.data(withJSONObject: source.legadoJSON, options: [.prettyPrinted, .withoutEscapingSlashes]) {
            UIPasteboard.general.string = String(data: data, encoding: .utf8)
            result = "已复制朗读源 JSON"
        }
    }

    private func test() {
        testing = true
        result = nil
        let current = source
        let speed = ReadAloudController.shared.speed
        Task {
            do {
                let data = try await HTTPTTSClient.synthesize(source: current, text: sample, speed: speed)
                let duration = try AVAudioPlayerHolder.play(data)
                result = "成功，音频 \(data.count / 1024) KB，时长约 \(Int(duration.rounded())) 秒"
            } catch {
                result = "失败：\(error.localizedDescription)"
            }
            testing = false
        }
    }
}

/// 朗读源的账号字段、登录头和网页登录（legado 的登录、Yuedu 的帐号设定）
struct HTTPSourceAccountPage: View {
    @Environment(\.dismiss) private var dismiss
    let source: HTTPTTSSource
    @State private var values: [String: String] = [:]
    @State private var header = ""
    @State private var webLogin = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if !source.loginFields.isEmpty {
                        Section {
                            ForEach(source.loginFields, id: \.name) { field in
                                let binding = Binding(get: { values[field.name] ?? "" }, set: { values[field.name] = $0 })
                                if (field.type ?? "").lowercased() == "password" {
                                    SecureField(field.name, text: binding)
                                } else {
                                    TextField(field.name, text: binding)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                }
                            }
                        } header: {
                            Text("账号")
                        } footer: {
                            Text("只保存在本机钥匙串，朗读源里用 source.getLoginInfoMap().get('名称') 读取。")
                        }
                    }
                    if let url = source.webLoginURL {
                        Section {
                            Button {
                                webLogin = true
                            } label: {
                                Label("打开网页登录", systemImage: "globe")
                            }
                        } footer: {
                            Text("在 \(url.host() ?? "网站") 登录后，Cookie 会带进朗读请求（需在编辑里开启「启用 Cookie」）。")
                        }
                    }
                    Section {
                        TextField(#"登录头 JSON，例如 {"Authorization":"Bearer …"}"#, text: $header, axis: .vertical)
                            .font(.system(.footnote, design: .monospaced))
                            .lineLimit(1...6)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if !header.isEmpty {
                            Button("清除登录头", role: .destructive) { header = "" }
                        }
                    } header: {
                        Text("登录头")
                    } footer: {
                        Text("每次朗读请求都会带上这些请求头。")
                    }
                }
                .glassListRow()
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(source.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        let trimmed = header.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty, (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) == nil {
                            message = "登录头不是有效的 JSON"
                            return
                        }
                        HTTPTTSStore.shared.setLoginInfo(values, for: source.id)
                        HTTPTTSStore.shared.setLoginHeader(trimmed, for: source.id)
                        dismiss()
                    }
                }
            }
            .onAppear {
                values = HTTPTTSStore.loginInfo(source.id)
                header = HTTPTTSStore.loginHeader(source.id)
            }
            .sheet(isPresented: $webLogin) {
                if let url = source.webLoginURL {
                    WebLoginSheet(url: url, title: source.name)
                }
            }
            .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好", role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
        }
    }
}

/// 网页登录：关闭时把网页里的 Cookie 同步给朗读请求
struct WebLoginSheet: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL
    let title: String

    var body: some View {
        NavigationStack {
            WebLoginView(url: url)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("登录 · \(title)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("完成") {
                            WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
                                cookies.forEach { HTTPCookieStorage.shared.setCookie($0) }
                            }
                            dismiss()
                        }
                    }
                }
        }
    }
}

private struct WebLoginView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}

/// 编辑器里试听用的播放器（保持引用，播完前不被释放）
@MainActor
enum AVAudioPlayerHolder {
    private static var player: AVAudioPlayer?

    /// 返回时长（秒）
    static func play(_ data: Data) throws -> Double {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? session.setActive(true)
        let player = try AVAudioPlayer(data: data)
        self.player = player
        player.play()
        return player.duration
    }
}

// MARK: - 云端语音（Azure、OpenAI 兼容）

struct CloudVoicesPage: View {
    @ObservedObject var speech: ReadAloudController
    @ObservedObject private var cloud = CloudTTSStore.shared
    @State private var azureKeyInput = ""
    @State private var openAIKeyInput = ""
    @State private var loading = false
    @State private var message: String?

    var body: some View {
        MinePage(title: "云端语音") {
            OnlineErrorBanner(speech: speech)
            MinePageSection(title: "Azure 语音",
                            footer: "用你自己的 Azure 语音服务密钥，费用由你的账号计算。很多中文声音能演出开心、悲伤、生气、耳语等语气：在 AI 多角色里开启「按语气朗读」后，对白会按 AI 判断的语气来读。") {
                HStack {
                    Text("区域")
                    TextField("例如 eastasia", text: $cloud.azureRegion)
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(.secondary)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .frame(minHeight: 50)
                MinePageDivider()
                keyRow(placeholder: cloud.hasAzureKey ? "已保存，输入新密钥可替换" : "密钥", text: $azureKeyInput) {
                    cloud.setAzureKey(azureKeyInput)
                    azureKeyInput = ""
                    if cloud.hasAzureKey { Task { await refreshAzure() } }
                }
                if cloud.hasAzureKey {
                    MinePageDivider()
                    TTSActionRow(title: cloud.azureVoices.isEmpty ? "获取声音清单" : "重新获取声音清单（\(cloud.azureVoices.count) 个）",
                                 icon: "arrow.down.circle", busy: loading) {
                        Task { await refreshAzure() }
                    }
                    .disabled(loading)
                    ForEach(cloud.azureVoices.filter { $0.locale.hasPrefix("zh") }) { voice in
                        MinePageDivider()
                        PopoverMenu(items: voiceActions(voice.id, speech: speech)) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(voice.title).foregroundStyle(.primary)
                                    Text(voice.styles.isEmpty ? voice.locale : "\(voice.locale) · \(voice.styles.count) 种语气")
                                        .font(.themed(.caption)).foregroundStyle(.secondary)
                                }
                                Spacer()
                                VoiceBadges(id: voice.id, speech: speech)
                            }
                            .frame(minHeight: 52)
                            .contentShape(Rectangle())
                        }
                    }
                    MinePageDivider()
                    TTSActionRow(title: "移除密钥", icon: "trash", tint: .red) { cloud.setAzureKey("") }
                }
            }
            MinePageSection(title: "OpenAI 兼容语音接口",
                            footer: "填写支持 /audio/speech 的接口（OpenAI 或兼容服务）。gpt-4o-mini-tts 等模型会按 AI 判断的语气朗读。") {
                HStack {
                    Text("接口地址")
                    TextField(CloudTTSStore.defaultOpenAIBase, text: $cloud.openAIBaseURL)
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(.secondary)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .frame(minHeight: 50)
                MinePageDivider()
                HStack {
                    Text("模型")
                    TextField(CloudTTSStore.defaultOpenAIModel, text: $cloud.openAIModel)
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(.secondary)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .frame(minHeight: 50)
                MinePageDivider()
                keyRow(placeholder: cloud.hasOpenAIKey ? "已保存，输入新密钥可替换" : "密钥", text: $openAIKeyInput) {
                    cloud.setOpenAIKey(openAIKeyInput)
                    openAIKeyInput = ""
                }
                if cloud.hasOpenAIKey {
                    ForEach(CloudTTSStore.openAIVoices, id: \.self) { voice in
                        MinePageDivider()
                        let id = VoiceRef.openAIID(voice)
                        PopoverMenu(items: voiceActions(id, speech: speech)) {
                            HStack {
                                Text(voice).foregroundStyle(.primary)
                                Spacer()
                                VoiceBadges(id: id, speech: speech)
                            }
                            .frame(minHeight: 48)
                            .contentShape(Rectangle())
                        }
                    }
                    MinePageDivider()
                    TTSActionRow(title: "移除密钥", icon: "trash", tint: .red) { cloud.setOpenAIKey("") }
                }
            }
            Text("密钥只保存在这台设备的钥匙串里，不包含在备份中。")
                .font(.themed(.caption))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
        }
        .onDisappear { speech.stopPreview() }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func keyRow(placeholder: String, text: Binding<String>, save: @escaping () -> Void) -> some View {
        HStack {
            SecureField(placeholder, text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("保存", action: save)
                .disabled(text.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .frame(minHeight: 50)
    }

    private func refreshAzure() async {
        loading = true
        defer { loading = false }
        do {
            let count = try await cloud.refreshAzureVoices()
            message = "已获取 \(count) 个声音"
        } catch {
            message = error.localizedDescription
        }
    }
}

// MARK: - AI 多角色

struct AIRoleSettingsPage: View {
    @ObservedObject private var store = AIRoleStore.shared
    @ObservedObject private var speech = ReadAloudController.shared
    @State private var editingEndpoint: AIEndpoint?
    @State private var confirmReset = false

    var body: some View {
        MinePage(title: "AI 多角色") {
            MinePageSection(title: nil, footer: "开启后，朗读每章前会把这一章的对白发给你选的大模型，判断每句话是谁说的、性别、年龄段和语气，再按角色换语音；下一章会在播放时预先分析。结果保存在本机，同一章不会重复分析，费用由你的 AI 服务计算。") {
                Toggle("AI 多角色朗读", isOn: $store.enabled).frame(minHeight: 50)
            }
            MinePageSection(title: "接口配置",
                            footer: store.endpoints.isEmpty
                            ? "点「添加接口」填写 OpenAI 兼容接口（OpenAI、DeepSeek、通义、Kimi 等）。"
                            : "点一个接口作为当前使用的接口；点「…」编辑或删除。密钥只保存在本机钥匙串。") {
                ForEach(Array(store.endpoints.enumerated()), id: \.element.id) { index, endpoint in
                    if index > 0 { MinePageDivider() }
                    HStack {
                        Button {
                            store.currentEndpointID = endpoint.id
                        } label: {
                            HStack {
                                Image(systemName: store.currentEndpoint?.id == endpoint.id ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(store.currentEndpoint?.id == endpoint.id ? Color.accentColor : Color.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(endpoint.name.isEmpty ? "未命名接口" : endpoint.name).foregroundStyle(.primary)
                                    Text("\(endpoint.model) · \(endpoint.baseURL)")
                                        .font(.themed(.caption)).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                if !store.hasKey(endpoint) {
                                    Text("未填密钥").font(.themed(.caption)).foregroundStyle(.orange)
                                }
                            }
                            .frame(minHeight: 54)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        PopoverMenu(items: [
                            PopoverMenuItem(title: "编辑", icon: "pencil", afterDismiss: true) { editingEndpoint = endpoint },
                            PopoverMenuItem(title: "删除", icon: "trash", destructive: true) { store.deleteEndpoint(endpoint.id) }
                        ]) {
                            Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 30, height: 44)
                        }
                    }
                }
                if !store.endpoints.isEmpty { MinePageDivider() }
                TTSActionRow(title: "添加接口", icon: "plus") {
                    editingEndpoint = AIEndpoint(name: "", baseURL: AIRoleStore.defaultBaseURL, model: AIRoleStore.defaultModel)
                }
            }
            MinePageSection(title: "分析参数", footer: "每次发送的句数越多，请求次数越少，但单次输入更长；同时请求越多分析越快，但可能被接口限流。") {
                stepper("每次发送", value: $store.batchSize, range: 20...200, step: 20, unit: "句")
                MinePageDivider()
                stepper("同时请求", value: $store.concurrency, range: 1...4, step: 1, unit: "个")
            }
            MinePageSection(title: "按性别和年龄配音",
                            footer: "角色没有单独指定语音时按这里配音；「不指定」表示用对白语音。可以选系统、微软在线、朗读源或云端语音。") {
                voicePicker("男性角色", selection: store.maleVoice) { store.maleVoice = $0 }
                MinePageDivider()
                voicePicker("女性角色", selection: store.femaleVoice) { store.femaleVoice = $0 }
                MinePageDivider()
                voicePicker("孩童", selection: store.childVoice) { store.childVoice = $0 }
                MinePageDivider()
                voicePicker("年长者", selection: store.elderVoice) { store.elderVoice = $0 }
                MinePageDivider()
                voicePicker("性别不明", selection: store.unknownVoice) { store.unknownVoice = $0 }
                MinePageDivider()
                Toggle("同性别角色自动区分音调", isOn: $store.autoPitch).frame(minHeight: 50)
                MinePageDivider()
                Toggle("按语气朗读", isOn: $store.emotionEnabled).frame(minHeight: 50)
            }
            bookSection
            if let status = store.status {
                Text(status)
                    .font(.themed(.caption))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            }
        }
        .sheet(item: $editingEndpoint) { endpoint in
            AIEndpointEditor(endpoint: endpoint)
                .glassSheetBackground()
        }
    }

    @ViewBuilder
    private var bookSection: some View {
        if let book = speech.bookID, let vm = speech.vm {
            let characters = store.characters(book: book)
            let chapter = speech.chapter
            MinePageSection(title: "《\(speech.currentBookTitle ?? "")》",
                            footer: "本章：" + (store.summary(book: book, chapter: chapter).map { "\($0.lines) 句对白、\($0.roles) 个角色" } ?? "尚未分析")
                            + "；全书已分析 \(store.analyzedChapterCount(book: book)) 章。") {
                TTSActionRow(title: store.isAnalyzed(book: book, chapter: chapter) ? "重新分析本章" : "分析本章", icon: "wand.and.stars",
                             tint: store.hasKey ? .accentColor : .secondary,
                             busy: store.analyzing.contains("\(book.uuidString)#\(chapter)")) {
                    speech.reanalyzeCurrentChapter()
                }
                .disabled(!store.hasKey)
                MinePageDivider()
                if let progress = store.prefetchProgress {
                    HStack {
                        Text("预先分析 \(progress.done) / \(progress.total) 章").foregroundStyle(.secondary)
                        Spacer()
                        Button("停止") { store.stopPrefetch() }
                    }
                    .frame(minHeight: 50)
                } else {
                    HStack {
                        Text("预先分析").foregroundStyle(store.hasKey ? Color.primary : Color.secondary)
                        Spacer()
                        Button("接下来 5 章") { prefetch(book: book, vm: vm, count: 5) }
                        Button("20 章") { prefetch(book: book, vm: vm, count: 20) }
                            .padding(.leading, 8)
                    }
                    .disabled(!store.hasKey)
                    .frame(minHeight: 50)
                }
            }
            MinePageSection(title: "角色", footer: characters.isEmpty
                            ? "还没有分析结果。开启 AI 多角色后开始朗读，或点「分析本章」。"
                            : "点角色可以单独指定语音、改性别，或把别称合并到同一个角色（共用一个声音）。") {
                ForEach(Array(characters.prefix(60).enumerated()), id: \.element.id) { index, character in
                    if index > 0 { MinePageDivider() }
                    characterRow(character, book: book, others: characters.map(\.name).filter { $0 != character.name })
                }
                if !characters.isEmpty { MinePageDivider() }
                TTSActionRow(title: "重设本书的角色设定", icon: "arrow.counterclockwise", tint: .red) { confirmReset = true }
            }
            .confirmationDialog("重设这本书的角色设定？", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("重设", role: .destructive) { store.clearBook(book) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("会清掉这本书的 AI 分析结果、角色语音、别称合并和性别修改。书本身和朗读设置不受影响。")
            }
        } else {
            Text("开始朗读一本书后，这里会显示这本书分析出的角色，可以给角色单独指定语音。")
                .font(.themed(.caption))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
        }
    }

    private func characterRow(_ character: AIRoleStore.Character, book: UUID, others: [String]) -> some View {
        let bound = store.bindings(for: book)[character.name] ?? ""
        var items = ReadAloudController.voiceMenuItems(selection: bound, noneTitle: "按性别和年龄") {
            store.bind(character.name, voice: $0, book: book)
        }
        items.insert(contentsOf: [
            PopoverMenuItem(title: "性别：男", icon: "person", checked: character.gender == "male") {
                store.setGender("male", for: character.name, book: book)
            },
            PopoverMenuItem(title: "性别：女", icon: "person", checked: character.gender == "female") {
                store.setGender("female", for: character.name, book: book)
            }
        ], at: 0)
        for other in others.prefix(15) {
            items.append(PopoverMenuItem(title: "合并到「\(other)」", icon: "arrow.triangle.merge") {
                store.setAlias(character.name, to: other, book: book)
            })
        }
        for alias in character.aliases {
            items.append(PopoverMenuItem(title: "拆出别称「\(alias)」", icon: "arrow.triangle.branch") {
                store.setAlias(alias, to: nil, book: book)
            })
        }
        return PopoverMenu(items: items) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(character.name).foregroundStyle(.primary)
                    Text(detail(character)).font(.themed(.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(bound.isEmpty ? "按性别和年龄" : ReadAloudController.voiceTitle(bound))
                    .foregroundStyle(.secondary).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.tint)
            }
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
    }

    private func detail(_ character: AIRoleStore.Character) -> String {
        var parts = [genderTitle(character.gender)]
        if let age = character.age, let title = ageTitle(age) { parts.append(title) }
        parts.append("\(character.count) 句")
        if !character.aliases.isEmpty { parts.append("又称" + character.aliases.prefix(3).joined(separator: "、")) }
        return parts.joined(separator: " · ")
    }

    private func genderTitle(_ gender: String) -> String {
        switch gender {
        case "male": return "男"
        case "female": return "女"
        default: return "性别不明"
        }
    }

    private func ageTitle(_ age: String) -> String? {
        switch age {
        case "child": return "孩童"
        case "young": return "青年"
        case "adult": return "成年"
        case "elder": return "年长"
        default: return nil
        }
    }

    private func prefetch(book: UUID, vm: ReaderViewModel, count: Int) {
        let start = speech.chapter + 1
        let end = min(start + count, vm.chapters.count)
        guard start < end else {
            store.stopPrefetch()
            return
        }
        store.prefetch(book: book, chapters: Array(start..<end)) { [weak vm] index in
            vm?.speechText(chapter: index) ?? ""
        }
    }

    private func stepper(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, step: Int, unit: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text("\(value.wrappedValue) \(unit)").foregroundStyle(.secondary)
            Stepper("", value: value, in: range, step: step).labelsHidden()
        }
        .frame(minHeight: 50)
    }

    private func voicePicker(_ title: String, selection: String, set: @escaping (String) -> Void) -> some View {
        PopoverMenu(items: ReadAloudController.voiceMenuItems(selection: selection, noneTitle: "不指定（用对白语音）", set: set)) {
            TTSValueRow(title: title, value: ReadAloudController.voiceTitle(selection, fallback: "不指定"),
                        accessory: "chevron.up.chevron.down")
        }
    }
}

/// 编辑一个 AI 接口配置
struct AIEndpointEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var endpoint: AIEndpoint
    @State private var key = ""
    @State private var testing = false
    @State private var result: String?

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("名称，例如 DeepSeek", text: $endpoint.name)
                        TextField("接口地址（含 /v1）", text: $endpoint.baseURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("模型", text: $endpoint.model)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } header: {
                        Text("基本信息")
                    } footer: {
                        Text("接口地址是包含 /v1 的根地址，会自动加上 /chat/completions。")
                    }
                    Section {
                        SecureField(AIRoleStore.shared.hasKey(endpoint) ? "已保存，输入新密钥可替换" : "API 密钥", text: $key)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } header: {
                        Text("密钥")
                    } footer: {
                        Text("只保存在本机钥匙串，不包含在备份中。")
                    }
                    Section {
                        Button {
                            testing = true
                            result = nil
                            let current = endpoint
                            let currentKey = key.isEmpty ? AIRoleStore.shared.key(for: current) : key
                            Task {
                                result = await AIRoleStore.shared.testConnection(current, key: currentKey)
                                testing = false
                            }
                        } label: {
                            HStack {
                                Label("测试连接", systemImage: "bolt.horizontal.circle")
                                if testing { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(testing || (key.isEmpty && !AIRoleStore.shared.hasKey(endpoint)))
                        if let result {
                            Text(result).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                .glassListRow()
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(endpoint.name.isEmpty ? "接口配置" : endpoint.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        if endpoint.name.trimmingCharacters(in: .whitespaces).isEmpty { endpoint.name = endpoint.model }
                        AIRoleStore.shared.upsertEndpoint(endpoint, key: key)
                        dismiss()
                    }
                    .disabled(endpoint.baseURL.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
