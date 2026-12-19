import SwiftUI
import SwiftData
import AVFoundation

// 「我的」里的二级页面（参照 legado / Yuedu 的设置分区，代码自写）：
// 单选列表、字体管理、朗读设置、TXT 目录规则、存储空间、其他设置、隐私说明

// MARK: - 通用：玻璃分组

struct MinePageSection<Content: View>: View {
    let title: String?
    var footer: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.themed(.footnote).weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 6)
            }
            VStack(spacing: 0) { content }
                .padding(.horizontal, 16)
                .glassPanel(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            if let footer {
                Text(footer)
                    .font(.themed(.caption))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            }
        }
    }
}

struct MinePageDivider: View {
    var body: some View {
        Rectangle().fill(Color.secondary.opacity(0.18)).frame(height: 0.6)
    }
}

/// 页面骨架：滚动 + 统一边距 + 行内标题
struct MinePage<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) { content }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 100)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
        }
        .scrollContentBackground(.hidden)
        .themePage(.settings)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .hidesRootTabBar()
    }
}

// MARK: - 单选列表（界面外观、繁简转换、启动页面）

struct OptionListPage<Value: Hashable>: View {
    let title: String
    let options: [(value: Value, title: String, detail: String?)]
    @Binding var selection: Value
    var footer: String? = nil

    var body: some View {
        MinePage(title: title) {
            MinePageSection(title: nil, footer: footer) {
                ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                    if index > 0 { MinePageDivider() }
                    Button {
                        selection = option.value
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.title).foregroundStyle(.primary)
                                if let detail = option.detail {
                                    Text(detail).font(.themed(.caption)).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if selection == option.value {
                                Image(systemName: "checkmark")
                                    .font(.themed(.body).weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - 字体管理

struct FontManagerView: View {
    @ObservedObject var settings: ReaderSettings
    @State private var fonts: [ImportedFont] = []
    @State private var pendingDelete: ImportedFont?
    @State private var message: String?

    var body: some View {
        MinePage(title: "字体管理") {
            MinePageSection(title: "正文字体", footer: "选中的字体用于 TXT 正文；EPUB 在关闭「使用书内样式」后也会使用。") {
                fontRow(title: "系统默认", detail: nil, selected: settings.customFontName == nil && settings.fontDesign == .system) {
                    settings.customFontName = nil
                    settings.fontDesign = .system
                }
                ForEach(fonts) { font in
                    MinePageDivider()
                    fontRow(title: font.displayName, detail: font.fileName, selected: settings.customFontName == font.postScriptName,
                            fontName: font.postScriptName) {
                        settings.customFontName = font.postScriptName
                    }
                    .contextMenu {
                        Button("删除", systemImage: "trash", role: .destructive) { pendingDelete = font }
                    }
                }
            }
            Button {
                importFont()
            } label: {
                Label("导入字体文件（TTF、OTF、TTC）", systemImage: "plus")
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .glassPanel(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
            if !fonts.isEmpty {
                Text("长按字体可以删除。字体文件只保存在本机。")
                    .font(.themed(.caption))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            }
        }
        .onAppear { fonts = FontStore.list() }
        .confirmationDialog("删除字体「\(pendingDelete?.displayName ?? "")」？",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let font = pendingDelete { delete(font) }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func fontRow(title: String, detail: String?, selected: Bool, fontName: String? = nil,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).foregroundStyle(.primary)
                    Text("枕上诗书闲处好")
                        .font(fontName.map { Font.custom($0, size: 15) } ?? .system(size: 15))
                        .foregroundStyle(.secondary)
                    if let detail {
                        Text(detail).font(.themed(.caption2)).foregroundStyle(.tertiary)
                    }
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark").font(.themed(.body).weight(.semibold)).foregroundStyle(Color.accentColor)
                }
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func importFont() {
        DocumentPicker.shared.present(types: FontStore.fontTypes, allowsMultiple: false) { urls in
            guard let url = urls.first else { return }
            do {
                if let font = try FontStore.importFont(from: url) {
                    fonts = FontStore.list()
                    settings.customFontName = font.postScriptName
                } else {
                    message = "这个文件里没有可用的字体"
                }
            } catch {
                message = "导入字体失败：\(error.localizedDescription)"
            }
        }
    }

    private func delete(_ font: ImportedFont) {
        // 同一个文件里的字体会一起删掉，当前正在用的就退回系统字体
        let removed = Set(fonts.filter { $0.fileName == font.fileName }.map(\.postScriptName))
        if let current = settings.customFontName, removed.contains(current) {
            settings.customFontName = nil
        }
        FontStore.delete(font)
        fonts = FontStore.list()
    }
}

// MARK: - 朗读设置

struct ReadAloudSettingsView: View {
    @ObservedObject var speech: ReadAloudController
    @State private var confirmReset = false
    @State private var personalVoice = ReadAloudController.personalVoiceStatus

    private static let sleepOptions: [(value: Int, title: String, detail: String?)] = [
        (0, "不定时", nil), (-1, "读完本章停止", nil), (15, "15 分钟", nil), (30, "30 分钟", nil),
        (45, "45 分钟", nil), (60, "60 分钟", nil), (90, "90 分钟", nil)
    ]

    private var sleepTitle: String {
        Self.sleepOptions.first { $0.value == speech.defaultSleep }?.title ?? "\(speech.defaultSleep) 分钟"
    }

    var body: some View {
        MinePage(title: "朗读设置") {
            MinePageSection(title: "语音", footer: "语速范围 0.5× - 2.0×（iOS 系统语音的限制）；音调 0.5 低沉、1.0 正常、2.0 高亮。") {
                sliderRow("语速", value: $speech.speed, range: ReadAloudController.speedRange, format: "%.2f×", width: 56)
                MinePageDivider()
                sliderRow("音调", value: $speech.pitch, range: 0.5...2.0, format: "%.2f", width: 44)
                MinePageDivider()
                NavigationLink {
                    VoicePickerPage(title: "旁白语音", noneTitle: "系统默认", selection: $speech.voiceID)
                } label: {
                    valueRow("旁白语音", ReadAloudController.voiceTitle(speech.voiceID))
                }
                .buttonStyle(.plain)
                MinePageDivider()
                Button {
                    speech.previewVoice()
                } label: {
                    HStack {
                        Label(speech.isActive ? "朗读中不能试听" : "试听当前语音", systemImage: "play.circle")
                            .foregroundStyle(speech.isActive ? Color.secondary : Color.accentColor)
                        Spacer()
                    }
                    .frame(minHeight: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(speech.isActive)
            }
            MinePageSection(title: "对白配音", footer: "引号里的对白换一种声音、音调来读，和旁白区分开。") {
                Toggle("对白换声朗读", isOn: $speech.dialogueEnabled).frame(minHeight: 50)
                if speech.dialogueEnabled {
                    MinePageDivider()
                    NavigationLink {
                        VoicePickerPage(title: "对白语音", noneTitle: "与旁白相同", selection: $speech.dialogueVoiceID)
                    } label: {
                        valueRow("对白语音", ReadAloudController.voiceTitle(speech.dialogueVoiceID, fallback: "与旁白相同"))
                    }
                    .buttonStyle(.plain)
                    MinePageDivider()
                    sliderRow("对白音调", value: $speech.dialoguePitch, range: 0.7...1.5, format: "%.2f", width: 44)
                }
            }
            MinePageSection(title: "朗读方式") {
                sliderRow("段间停顿", value: $speech.paragraphPause, range: 0...1.5, format: "%.2f 秒", width: 62)
                MinePageDivider()
                Toggle("读完自动读下一章", isOn: $speech.continuesChapters).frame(minHeight: 50)
                MinePageDivider()
                Toggle("翻页跟随朗读", isOn: $speech.followsPage).frame(minHeight: 50)
            }
            MinePageSection(title: "朗读过滤",
                            footer: "只影响朗读，不改变正文显示。开启「跳过推广语和网址」后会略过「请收藏本站」这类推广短句和网址；屏蔽词所在的句子朗读时直接略过；读音修正把读错的字词换成正确读法再读。") {
                Toggle("跳过推广语和网址", isOn: $speech.skipPromotions).frame(minHeight: 50)
                MinePageDivider()
                NavigationLink {
                    ReadAloudBlockWordsPage(speech: speech)
                } label: {
                    valueRow("朗读屏蔽词", speech.blockWords.isEmpty ? "未设置" : "\(speech.blockWords.count) 条")
                }
                .buttonStyle(.plain)
                MinePageDivider()
                NavigationLink {
                    ReadAloudPronunciationPage(speech: speech)
                } label: {
                    valueRow("读音修正", speech.pronunciations.isEmpty ? "未设置" : "\(speech.pronunciations.count) 条")
                }
                .buttonStyle(.plain)
            }
            MinePageSection(title: "朗读高亮", footer: "正在朗读的段落改用这个颜色的文字显示，翻页和滚动模式都一样。") {
                Toggle("朗读高亮", isOn: $speech.highlightEnabled).frame(minHeight: 50)
                if speech.highlightEnabled {
                    MinePageDivider()
                    ColorPicker("浅色主题高亮色", selection: hexBinding(\.lightHighlightHex), supportsOpacity: false)
                        .frame(minHeight: 50)
                    MinePageDivider()
                    ColorPicker("深色主题高亮色", selection: hexBinding(\.darkHighlightHex), supportsOpacity: false)
                        .frame(minHeight: 50)
                }
            }
            MinePageSection(title: "定时与屏幕", footer: "默认定时在每次开始朗读时自动开启，朗读面板的「定时停止」可以临时改。屏幕常亮只防止自动锁屏，按电源键锁屏后朗读在后台继续。") {
                NavigationLink {
                    OptionListPage(title: "默认定时停止", options: Self.sleepOptions, selection: $speech.defaultSleep)
                } label: {
                    valueRow("默认定时停止", sleepTitle)
                }
                .buttonStyle(.plain)
                MinePageDivider()
                Toggle("朗读时保持屏幕常亮", isOn: $speech.wakeLock).frame(minHeight: 50)
            }
            MinePageSection(title: "音频与控制", footer: "开启「与其他应用同时播放」后，朗读和音乐等其他音频一起播放；关闭时朗读独占音频。来电时朗读总会暂停。") {
                Toggle("与其他应用同时播放", isOn: $speech.mixWithOthers).frame(minHeight: 50)
                MinePageDivider()
                NavigationLink {
                    OptionListPage(title: "上一首 / 下一首",
                                   options: [(value: false, title: "切换章节", detail: "耳机、锁屏、控制中心的上一首 / 下一首切换章节"),
                                             (value: true, title: "切换段落", detail: "耳机、锁屏、控制中心的上一首 / 下一首切换段落")],
                                   selection: $speech.remoteSkipsParagraph)
                } label: {
                    valueRow("上一首 / 下一首", speech.remoteSkipsParagraph ? "切换段落" : "切换章节")
                }
                .buttonStyle(.plain)
            }
            MinePageSection(title: "个人语音", footer: "授权后，你在「设置 › 辅助功能 › 个人语音」里录制的声音会出现在语音列表的「个人语音」分组里（iOS 17 起）。") {
                HStack {
                    Text("个人语音")
                    Spacer()
                    Text(personalVoice).foregroundStyle(.secondary)
                }
                .frame(minHeight: 50)
                if personalVoice == "未设置" {
                    MinePageDivider()
                    Button {
                        ReadAloudController.requestPersonalVoice { personalVoice = $0 }
                    } label: {
                        HStack {
                            Text("允许使用个人语音").foregroundStyle(Color.accentColor)
                            Spacer()
                        }
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            MinePageSection(title: nil) {
                Button(role: .destructive) { confirmReset = true } label: {
                    HStack {
                        Text("恢复默认设置").foregroundStyle(.red)
                        Spacer()
                    }
                    .frame(minHeight: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .onDisappear { speech.stopPreview() }
        .confirmationDialog("把朗读设置恢复为默认值？", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("恢复默认设置", role: .destructive) { speech.resetSettings() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("语音、语速、音调、对白、高亮、定时和音频设置恢复默认；屏蔽词和读音修正保留。")
        }
    }

    private func hexBinding(_ keyPath: ReferenceWritableKeyPath<ReadAloudController, String>) -> Binding<Color> {
        Binding(
            get: { Color(uiColor: UIColor(readAloudHex: speech[keyPath: keyPath]) ?? .systemRed) },
            set: { speech[keyPath: keyPath] = UIColor($0).readAloudHex })
    }

    private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                           format: String, width: CGFloat) -> some View {
        HStack {
            Text(title)
            Slider(value: value, in: range, step: 0.05)
            Text(String(format: format, value.wrappedValue))
                .font(.themed(.callout).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: width, alignment: .trailing)
        }
        .frame(minHeight: 50)
    }

    private func valueRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.primary)
            Spacer()
            Text(value).foregroundStyle(.secondary).lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.themed(.caption).weight(.medium))
                .foregroundStyle(Color.secondary.opacity(0.65))
        }
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }
}

/// 朗读屏蔽词：含这些词的句子朗读时略过
struct ReadAloudBlockWordsPage: View {
    @ObservedObject var speech: ReadAloudController
    @State private var input = ""

    var body: some View {
        MinePage(title: "朗读屏蔽词") {
            MinePageSection(title: "添加", footer: "可以一次输入多个，用空格或逗号隔开。只影响朗读，不改变正文显示。") {
                HStack {
                    TextField("例如：本章完", text: $input)
                        .submitLabel(.done)
                        .onSubmit(add)
                    Button("添加", action: add)
                        .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .frame(minHeight: 50)
            }
            if !speech.blockWords.isEmpty {
                MinePageSection(title: "已添加 \(speech.blockWords.count) 条") {
                    ForEach(Array(speech.blockWords.enumerated()), id: \.offset) { index, word in
                        if index > 0 { MinePageDivider() }
                        HStack {
                            Text(word)
                            Spacer()
                            Button {
                                speech.blockWords.remove(at: index)
                            } label: {
                                Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("删除\(word)")
                        }
                        .frame(minHeight: 46)
                    }
                }
            }
        }
    }

    private func add() {
        let words = input
            .components(separatedBy: CharacterSet(charactersIn: " ,，、\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !speech.blockWords.contains($0) }
        guard !words.isEmpty else { return }
        var seen = Set<String>()
        speech.blockWords += words.filter { seen.insert($0).inserted }
        input = ""
    }
}

/// 读音修正：原文 → 读作
struct ReadAloudPronunciationPage: View {
    @ObservedObject var speech: ReadAloudController
    @State private var from = ""
    @State private var to = ""

    var body: some View {
        MinePage(title: "读音修正") {
            MinePageSection(title: "添加", footer: "朗读时把「原文」换成「读作」再读，例如「长孙」读作「掌孙」。只影响朗读，不改变正文显示。") {
                TextField("原文", text: $from).frame(minHeight: 46)
                MinePageDivider()
                TextField("读作", text: $to).frame(minHeight: 46)
                MinePageDivider()
                Button {
                    let source = from.trimmingCharacters(in: .whitespaces)
                    guard !source.isEmpty else { return }
                    speech.pronunciations.removeAll { $0.from == source }
                    speech.pronunciations.append(.init(from: source, to: to.trimmingCharacters(in: .whitespaces)))
                    from = ""
                    to = ""
                } label: {
                    HStack {
                        Text("添加").foregroundStyle(Color.accentColor)
                        Spacer()
                    }
                    .frame(minHeight: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(from.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !speech.pronunciations.isEmpty {
                MinePageSection(title: "已添加 \(speech.pronunciations.count) 条") {
                    ForEach(Array(speech.pronunciations.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { MinePageDivider() }
                        HStack {
                            Text(item.from)
                            Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                            Text(item.to.isEmpty ? "（不读）" : item.to).foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                speech.pronunciations.removeAll { $0.id == item.id }
                            } label: {
                                Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("删除\(item.from)")
                        }
                        .frame(minHeight: 46)
                    }
                }
            }
        }
    }
}

/// 中文语音列表，可试听
struct VoicePickerPage: View {
    let title: String
    let noneTitle: String
    @Binding var selection: String
    @State private var preview = AVSpeechSynthesizer()

    var body: some View {
        let voices = ReadAloudController.voiceOptions
        let groups = Dictionary(grouping: voices, by: \.group)
        let order = ["个人语音", "普通话", "台湾国语", "粤语"]
        let keys = groups.keys.sorted { (order.firstIndex(of: $0) ?? 99, $0) < (order.firstIndex(of: $1) ?? 99, $1) }
        MinePage(title: title) {
            MinePageSection(title: nil) {
                row(id: "", title: noneTitle)
            }
            ForEach(keys, id: \.self) { key in
                MinePageSection(title: key) {
                    ForEach(Array((groups[key] ?? []).enumerated()), id: \.element.id) { index, voice in
                        if index > 0 { MinePageDivider() }
                        row(id: voice.id, title: voice.title)
                    }
                }
            }
            Text("想要更自然的声音：系统设置 › 辅助功能 › 朗读内容 › 声音 › 中文，下载「增强」或「高级」语音。")
                .font(.themed(.caption))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
        }
        .onDisappear { preview.stopSpeaking(at: .immediate) }
    }

    private func row(id: String, title: String) -> some View {
        Button {
            selection = id
            speakSample(id)
        } label: {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                if selection == id {
                    Image(systemName: "checkmark").font(.themed(.body).weight(.semibold)).foregroundStyle(Color.accentColor)
                }
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func speakSample(_ id: String) {
        // 正在后台听书时不试听，免得打断
        guard !ReadAloudController.shared.isActive else { return }
        preview.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: "枕上诗书闲处好，门前风景雨来佳。")
        utterance.voice = id.isEmpty ? AVSpeechSynthesisVoice(language: "zh-CN") : AVSpeechSynthesisVoice(identifier: id)
        preview.speak(utterance)
    }
}

// MARK: - TXT 目录规则

/// 用户保存的 TXT 目录规则（正则），在阅读页「目录规则」里和内置规则一起出现
struct SavedTOCRule: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var pattern: String
}

@MainActor
final class TOCRuleStore: ObservableObject {
    static let shared = TOCRuleStore()
    private static let key = "toc.savedRules"

    @Published private(set) var rules: [SavedTOCRule]

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode([SavedTOCRule].self, from: data) {
            rules = decoded
        } else {
            rules = []
        }
    }

    func upsert(_ rule: SavedTOCRule) {
        if let index = rules.firstIndex(where: { $0.id == rule.id }) {
            rules[index] = rule
        } else {
            rules.append(rule)
        }
        save()
    }

    func delete(_ id: UUID) {
        rules.removeAll { $0.id == id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(rules) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}

struct TOCRulesView: View {
    @ObservedObject private var store = TOCRuleStore.shared
    @State private var editing: SavedTOCRule?

    var body: some View {
        MinePage(title: "TXT 目录规则") {
            MinePageSection(title: "我的规则", footer: store.rules.isEmpty ? "还没有自己的规则。新建后，在阅读页的「目录规则」里就能选用。" : "长按规则可以编辑或删除。") {
                ForEach(Array(store.rules.enumerated()), id: \.element.id) { index, rule in
                    if index > 0 { MinePageDivider() }
                    Button {
                        editing = rule
                    } label: {
                        ruleRow(rule.name, rule.pattern, monospaced: true)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("编辑", systemImage: "pencil") { editing = rule }
                        Button("删除", systemImage: "trash", role: .destructive) { store.delete(rule.id) }
                    }
                }
                if !store.rules.isEmpty { MinePageDivider() }
                Button {
                    editing = SavedTOCRule(name: "", pattern: "")
                } label: {
                    Label("新建规则", systemImage: "plus")
                        .foregroundStyle(Color.accentColor)
                        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            MinePageSection(title: "内置规则", footer: "导入 TXT 时会自动识别章节；分错时在阅读页目录里换一条规则重新分章。") {
                ForEach(Array(TXTChapterParser.tocRules.enumerated()), id: \.element.id) { index, rule in
                    if index > 0 { MinePageDivider() }
                    ruleRow(rule.name, rule.example, monospaced: false)
                }
            }
        }
        .sheet(item: $editing) { rule in
            TOCRuleEditor(rule: rule) { store.upsert($0) }
                .presentationDetents([.medium, .large])
                .glassSheetBackground()
        }
    }

    private func ruleRow(_ title: String, _ detail: String, monospaced: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).foregroundStyle(.primary)
            Text(detail)
                .font(monospaced ? .system(.caption, design: .monospaced) : .caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

struct TOCRuleEditor: View {
    @State var rule: SavedTOCRule
    let onSave: (SavedTOCRule) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var sample = "第一章 风起\n正文第一段……\n第二章 云涌"

    private var isValid: Bool { TXTChapterParser.isValid(rule.pattern) }
    private var matches: [String] {
        guard isValid, let regex = try? NSRegularExpression(pattern: rule.pattern, options: [.anchorsMatchLines]) else { return [] }
        let text = sample as NSString
        return regex.matches(in: sample, range: NSRange(location: 0, length: text.length)).prefix(20).map {
            text.substring(with: $0.range).trimmingCharacters(in: TXTChapterParser.trimSet)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("名称") {
                    TextField("例如 第X话", text: $rule.name)
                }
                Section {
                    TextField("正则，例如 ^第.{1,8}话.*$", text: $rule.pattern, axis: .vertical)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    if !rule.pattern.isEmpty, !isValid {
                        Text("正则写法有误").foregroundStyle(.red)
                    }
                } header: {
                    Text("正则")
                } footer: {
                    Text("按行匹配，匹配到的那一行就是章节标题。")
                }
                Section("试一试") {
                    TextField("粘贴几行正文", text: $sample, axis: .vertical)
                        .lineLimit(3...8)
                    if isValid {
                        if matches.isEmpty {
                            Text("没有匹配到标题").foregroundStyle(.secondary)
                        } else {
                            ForEach(Array(matches.enumerated()), id: \.offset) { _, title in
                                Label(title, systemImage: "list.bullet").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(rule.name.isEmpty ? "新建规则" : rule.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        var saved = rule
                        saved.name = saved.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(saved)
                        dismiss()
                    }
                    .disabled(rule.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !isValid || rule.pattern.isEmpty)
                }
            }
        }
    }
}

// MARK: - 存储空间

struct StorageView: View {
    @Query(sort: \Book.title) private var books: [Book]
    @State private var sizes: [UUID: Int] = [:]
    @State private var temporary = 0
    @State private var loaded = false
    @State private var message: String?

    private var total: Int { sizes.values.reduce(0, +) }

    var body: some View {
        MinePage(title: "存储空间") {
            MinePageSection(title: nil) {
                HStack {
                    Text("书籍共占用")
                    Spacer()
                    Text(loaded ? format(total) : "正在统计…").foregroundStyle(.secondary)
                }
                .frame(minHeight: 50)
                MinePageDivider()
                HStack {
                    Text("临时文件")
                    Spacer()
                    Text(format(temporary)).foregroundStyle(.secondary)
                    Button("清除") { clearTemporary() }
                        .buttonStyle(.borderless)
                        .disabled(temporary == 0)
                }
                .frame(minHeight: 50)
            }
            if loaded, !books.isEmpty {
                MinePageSection(title: "按书籍", footer: "删除书籍请到书架长按封面。") {
                    let sorted = books.sorted { (sizes[$0.id] ?? 0) > (sizes[$1.id] ?? 0) }
                    ForEach(Array(sorted.enumerated()), id: \.element.id) { index, book in
                        if index > 0 { MinePageDivider() }
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(book.title).lineLimit(1)
                                Text(book.format.uppercased()).font(.themed(.caption2)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(format(sizes[book.id] ?? 0))
                                .font(.themed(.callout).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 50)
                    }
                }
            }
        }
        .task { await load() }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func format(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private func load() async {
        let ids = books.map(\.id)
        let result = await Task.detached(priority: .userInitiated) { () -> ([UUID: Int], Int) in
            var map: [UUID: Int] = [:]
            for id in ids { map[id] = BookStorage.size(of: id) }
            return (map, StorageView.temporarySize())
        }.value
        sizes = result.0
        temporary = result.1
        loaded = true
    }

    nonisolated static func temporarySize() -> Int {
        let temp = FileManager.default.temporaryDirectory
        guard let enumerator = FileManager.default.enumerator(at: temp, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total = 0
        for case let url as URL in enumerator {
            total += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return total
    }

    private func clearTemporary() {
        let temp = FileManager.default.temporaryDirectory
        let items = (try? FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)) ?? []
        for url in items { try? FileManager.default.removeItem(at: url) }
        let freed = temporary
        temporary = Self.temporarySize()
        message = freed > 0 ? "已清除 \(format(max(freed - temporary, 0)))" : "没有需要清除的临时文件"
    }
}

// MARK: - 其他设置

enum LaunchPreferences {
    static let tabKey = "app.launchTab"
    static let resumeKey = "app.resumeLastBook"

    static let tabOptions: [(value: Int, title: String, detail: String?)] = [
        (0, "书架", nil),
        (1, "笔记", nil),
        (2, "统计", nil),
    ]

    static func tabTitle(_ value: Int) -> String {
        tabOptions.first { $0.value == value }?.title ?? "书架"
    }
}

struct OtherSettingsView: View {
    @AppStorage(LaunchPreferences.tabKey) private var launchTab = 0
    @AppStorage(LaunchPreferences.resumeKey) private var resumeLastBook = false
    @AppStorage("app.onboarded") private var onboarded = true

    var body: some View {
        MinePage(title: "其他设置") {
            MinePageSection(title: "启动", footer: "开启后，打开 App 时直接回到上次读的那本书。") {
                NavigationLink {
                    OptionListPage(title: "启动页面", options: LaunchPreferences.tabOptions, selection: $launchTab)
                } label: {
                    HStack {
                        Text("启动页面").foregroundStyle(.primary)
                        Spacer()
                        Text(LaunchPreferences.tabTitle(launchTab)).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.themed(.caption).weight(.medium))
                            .foregroundStyle(Color.secondary.opacity(0.65))
                    }
                    .frame(minHeight: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                MinePageDivider()
                Toggle("启动时继续阅读", isOn: $resumeLastBook).frame(minHeight: 50)
            }
            MinePageSection(title: "帮助") {
                Button {
                    onboarded = false
                } label: {
                    HStack {
                        Text("再看一次新手引导").foregroundStyle(.primary)
                        Spacer()
                    }
                    .frame(minHeight: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - 隐私说明

struct PrivacyView: View {
    var body: some View {
        MinePage(title: "隐私说明") {
            MinePageSection(title: nil) {
                VStack(alignment: .leading, spacing: 14) {
                    item("不需要账号", "枕间阅读不提供注册登录，也不会要求你提供手机号、邮箱等个人信息。")
                    item("书籍与笔记只在本机", "导入的书、阅读进度、划线笔记、统计数据都保存在这台设备上，不会上传到我们的服务器（我们没有服务器）。")
                    item("联网只用于你主动开启的功能", "局域网传书只在同一 Wi-Fi 内传输；WebDAV 备份只连接你自己填写的地址。")
                    item("朗读", "听书使用系统自带的语音合成，在设备上完成。")
                    item("删除数据", "在书架删除书籍会同时删除它的文件与笔记；卸载 App 会清除全部数据。")
                }
                .padding(.vertical, 16)
            }
        }
    }

    private func item(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.themed(.subheadline).weight(.semibold))
            Text(detail).font(.themed(.footnote)).foregroundStyle(.secondary)
        }
    }
}
