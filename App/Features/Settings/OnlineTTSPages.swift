import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 在线语音与朗读源

struct OnlineVoicesPage: View {
    @ObservedObject var speech: ReadAloudController
    @ObservedObject private var store = HTTPTTSStore.shared
    @State private var editing: HTTPTTSSource?
    @State private var deleting: HTTPTTSSource?
    @State private var exportURL: URL?
    @State private var message: String?
    @State private var askingURL = false
    @State private var importAddress = ""

    var body: some View {
        MinePage(title: "在线语音") {
            if let error = speech.onlineError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.themed(.footnote))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 6)
            }
            MinePageSection(title: "微软在线语音",
                            footer: "来自微软 Edge「大声朗读」，免费、无需登录，声音自然。点语音可以试听或设为旁白、对白语音。") {
                ForEach(Array(EdgeVoice.all.enumerated()), id: \.element.id) { index, voice in
                    if index > 0 { MinePageDivider() }
                    voiceRow(id: voice.id, title: voice.title, detail: voice.group, extra: [])
                }
            }
            MinePageSection(title: "朗读源",
                            footer: store.sources.isEmpty
                            ? "朗读源和 legado（阅读）的格式一致，可以导入别人分享的朗读源 JSON，也可以自己新建。"
                            : "点朗读源可以试听、设为旁白或对白语音、编辑或删除。") {
                ForEach(Array(store.sources.enumerated()), id: \.element.id) { index, source in
                    if index > 0 { MinePageDivider() }
                    voiceRow(id: VoiceRef.httpID(source.id), title: source.name, detail: source.url, extra: [
                        PopoverMenuItem(title: "编辑", icon: "pencil", afterDismiss: true) { editing = source },
                        PopoverMenuItem(title: "删除", icon: "trash", destructive: true, afterDismiss: true) { deleting = source }
                    ])
                }
                if !store.sources.isEmpty { MinePageDivider() }
                Button {
                    editing = HTTPTTSSource(name: "", url: "")
                } label: {
                    Label("新建朗读源", systemImage: "plus")
                        .foregroundStyle(Color.accentColor)
                        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            MinePageSection(title: "导入与导出", footer: "支持 legado 导出的朗读源 JSON（单个或多个）。") {
                actionRow("从文件导入", icon: "square.and.arrow.down") { importFile() }
                MinePageDivider()
                actionRow("从剪贴板导入", icon: "doc.on.clipboard") { importClipboard() }
                MinePageDivider()
                actionRow("从网址导入", icon: "link") {
                    importAddress = ""
                    askingURL = true
                }
                if !store.sources.isEmpty {
                    MinePageDivider()
                    actionRow("导出全部朗读源", icon: "square.and.arrow.up") {
                        if let url = store.exportFile() { exportURL = url } else { message = "导出失败" }
                    }
                }
            }
        }
        .onDisappear { speech.stopPreview() }
        .sheet(item: $editing) { source in
            HTTPTTSSourceEditor(source: source) { store.upsert($0) }
                .glassSheetBackground()
        }
        .sheet(isPresented: Binding(get: { exportURL != nil }, set: { if !$0 { exportURL = nil } })) {
            if let exportURL { ActivitySheet(items: [exportURL]) }
        }
        .confirmationDialog("删除朗读源「\(deleting?.name ?? "")」？",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let source = deleting {
                    let id = VoiceRef.httpID(source.id)
                    if speech.voiceID == id { speech.voiceID = "" }
                    if speech.dialogueVoiceID == id { speech.dialogueVoiceID = "" }
                    store.delete(source.id)
                }
                deleting = nil
            }
            Button("取消", role: .cancel) { deleting = nil }
        }
        .alert("从网址导入", isPresented: $askingURL) {
            TextField("https://…", text: $importAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("导入") { importFromURL() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("填写朗读源 JSON 的网址")
        }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func voiceRow(id: String, title: String, detail: String, extra: [PopoverMenuItem]) -> some View {
        let isNarrator = speech.voiceID == id
        let isDialogue = speech.dialogueVoiceID == id
        var items = [
            PopoverMenuItem(title: speech.isActive ? "朗读中不能试听" : "试听", icon: "play.circle") {
                speech.previewVoice(id, sample: "枕上诗书闲处好，门前风景雨来佳。")
            },
            PopoverMenuItem(title: "设为旁白语音", icon: "person.wave.2", checked: isNarrator) { speech.voiceID = id },
            PopoverMenuItem(title: "设为对白语音", icon: "quote.bubble", checked: isDialogue) {
                speech.dialogueVoiceID = id
                speech.dialogueEnabled = true
            }
        ]
        items.append(contentsOf: extra)
        return PopoverMenu(items: items) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title.isEmpty ? "未命名" : title).foregroundStyle(.primary)
                    Text(detail).font(.themed(.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if isNarrator {
                    Text("旁白").font(.themed(.caption2).weight(.semibold)).foregroundStyle(Color.accentColor)
                }
                if isDialogue {
                    Text("对白").font(.themed(.caption2).weight(.semibold)).foregroundStyle(Color.orange)
                }
                Image(systemName: "ellipsis").foregroundStyle(.secondary)
            }
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
    }

    private func actionRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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

    private func importFromURL() {
        let address = importAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: address), url.scheme?.hasPrefix("http") == true else {
            message = "网址无效"
            return
        }
        Task {
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                report(store.importSources(from: data))
            } catch {
                message = "下载失败：\(error.localizedDescription)"
            }
        }
    }

    private func report(_ count: Int) {
        message = count > 0 ? "已导入 \(count) 个朗读源" : "没有可导入的新朗读源（可能已存在，或不是朗读源 JSON）"
    }
}

/// 编辑一个朗读源，带试听
struct HTTPTTSSourceEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var source: HTTPTTSSource
    let onSave: (HTTPTTSSource) -> Void
    @State private var sample = "枕上诗书闲处好，门前风景雨来佳。"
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
                            .lineLimit(2...8)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }
                    Section {
                        TextField("请求头 JSON（可不填）", text: $source.header, axis: .vertical)
                            .font(.system(.footnote, design: .monospaced))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        TextField("返回类型校验，例如 audio（可不填）", text: $source.contentType)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    } header: {
                        Text("高级")
                    } footer: {
                        Text("和 legado 一样：{{speakText}} 是朗读文字、{{speakSpeed}} 是语速（正常为 10），{{ }} 里可以写 JS（如 java.encodeURI(speakText)）；整段可用 @js: 或 <js></js>；网址后加 ,{\"method\":\"POST\",\"body\":\"…\"} 发 POST。")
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
                .listRowBackground(GlassListRowBackground())
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(source.name.isEmpty ? "朗读源" : source.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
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

    private func test() {
        testing = true
        result = nil
        let current = source
        let speed = ReadAloudController.shared.speed
        Task {
            do {
                let data = try await HTTPTTSClient.synthesize(source: current, text: sample, speed: speed)
                let player = try AVAudioPlayerHolder.play(data)
                result = "成功，音频 \(data.count / 1024) KB，时长约 \(Int(player.rounded())) 秒"
            } catch {
                result = "失败：\(error.localizedDescription)"
            }
            testing = false
        }
    }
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

// MARK: - AI 多角色

struct AIRoleSettingsPage: View {
    @ObservedObject private var store = AIRoleStore.shared
    @ObservedObject private var speech = ReadAloudController.shared
    @State private var keyInput = ""
    @State private var testResult: String?
    @State private var testing = false
    @State private var confirmClear = false

    var body: some View {
        MinePage(title: "AI 多角色") {
            MinePageSection(title: nil, footer: "开启后，朗读到某章时会把这一章的对白发给你填写的大模型，判断每句话是谁说的、说话人性别，再按角色换语音；结果保存在本机，同一章不会重复分析。还没分析完的部分先用对白语音读。") {
                Toggle("AI 多角色朗读", isOn: $store.enabled).frame(minHeight: 50)
            }
            MinePageSection(title: "接口", footer: "兼容 OpenAI 接口的服务都可以（如 OpenAI、DeepSeek、通义、Kimi 等），填它们的接口地址和模型名。密钥只保存在本机钥匙串。") {
                field("接口地址", text: $store.baseURL, placeholder: AIRoleStore.defaultBaseURL)
                MinePageDivider()
                field("模型", text: $store.model, placeholder: AIRoleStore.defaultModel)
                MinePageDivider()
                HStack {
                    SecureField(store.hasKey ? "已保存密钥（输入新密钥可替换）" : "API 密钥", text: $keyInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("保存") {
                        store.setKey(keyInput)
                        keyInput = ""
                    }
                    .disabled(keyInput.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .frame(minHeight: 50)
                MinePageDivider()
                Button {
                    testing = true
                    testResult = nil
                    Task {
                        testResult = await store.testConnection()
                        testing = false
                    }
                } label: {
                    HStack {
                        Label("测试连接", systemImage: "bolt.horizontal.circle")
                            .foregroundStyle(store.hasKey ? Color.accentColor : Color.secondary)
                        Spacer()
                        if testing { ProgressView() }
                    }
                    .frame(minHeight: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!store.hasKey || testing)
                if let testResult {
                    Text(testResult).font(.themed(.footnote)).foregroundStyle(.secondary).padding(.bottom, 10)
                }
            }
            MinePageSection(title: "按性别配音", footer: "角色没有单独指定语音时，按性别使用这里的语音；「不指定」表示用对白语音。可以选系统、微软在线语音或朗读源。") {
                voicePicker("男性角色", selection: store.maleVoice) { store.maleVoice = $0 }
                MinePageDivider()
                voicePicker("女性角色", selection: store.femaleVoice) { store.femaleVoice = $0 }
                MinePageDivider()
                voicePicker("性别不明", selection: store.unknownVoice) { store.unknownVoice = $0 }
            }
            if let book = speech.bookID {
                let characters = store.characters(book: book)
                MinePageSection(title: "《\(speech.currentBookTitle ?? "")》的角色",
                                footer: characters.isEmpty ? "还没有分析结果。开启后开始朗读，或点「重新分析本章」。" : "给主要角色单独指定语音，朗读时优先使用。") {
                    ForEach(Array(characters.prefix(40).enumerated()), id: \.element.name) { index, character in
                        if index > 0 { MinePageDivider() }
                        let bound = store.bindings(for: book)[character.name] ?? ""
                        PopoverMenu(items: ReadAloudController.voiceMenuItems(selection: bound, noneTitle: "按性别") {
                            store.bind(character.name, voice: $0, book: book)
                        }) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(character.name).foregroundStyle(.primary)
                                    Text("\(genderTitle(character.gender)) · \(character.count) 句")
                                        .font(.themed(.caption)).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(bound.isEmpty ? "按性别" : ReadAloudController.voiceTitle(bound))
                                    .foregroundStyle(.secondary).lineLimit(1)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.tint)
                            }
                            .frame(minHeight: 52)
                            .contentShape(Rectangle())
                        }
                    }
                    if !characters.isEmpty { MinePageDivider() }
                    Button {
                        speech.reanalyzeCurrentChapter()
                    } label: {
                        Label("重新分析本章", systemImage: "arrow.clockwise")
                            .foregroundStyle(store.hasKey ? Color.accentColor : Color.secondary)
                            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!store.hasKey)
                    MinePageDivider()
                    Button {
                        confirmClear = true
                    } label: {
                        Label("清除本书分析结果", systemImage: "trash")
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .confirmationDialog("清除这本书的 AI 分析结果？", isPresented: $confirmClear, titleVisibility: .visible) {
                    Button("清除", role: .destructive) { store.clearBook(book) }
                    Button("取消", role: .cancel) {}
                }
            } else {
                Text("开始朗读一本书后，这里会显示这本书分析出的角色，可以给角色单独指定语音。")
                    .font(.themed(.caption))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            }
            if let status = store.status {
                Text(status)
                    .font(.themed(.caption))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            }
        }
    }

    private func genderTitle(_ gender: String) -> String {
        switch gender {
        case "male": return "男"
        case "female": return "女"
        default: return "性别不明"
        }
    }

    private func field(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        HStack {
            Text(title)
            TextField(placeholder, text: text)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(.secondary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
        .frame(minHeight: 50)
    }

    private func voicePicker(_ title: String, selection: String, set: @escaping (String) -> Void) -> some View {
        PopoverMenu(items: ReadAloudController.voiceMenuItems(selection: selection, noneTitle: "不指定（用对白语音）", set: set)) {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                Text(ReadAloudController.voiceTitle(selection, fallback: "不指定")).foregroundStyle(.secondary).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.tint)
            }
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
    }
}
