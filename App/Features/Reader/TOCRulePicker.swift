import SwiftUI

/// TXT 目录规则：自动识别、内置规则（显示能分出几章）、自定义正则、按字数切分。选中后重新分章。
struct TOCRulePicker: View {
    @ObservedObject var vm: ReaderViewModel
    let onApplied: () -> Void
    @Environment(\.dismiss) private var dismiss

    private enum Choice: Hashable {
        case auto
        case preset(String)
        case saved(UUID)
        case custom
        case bySize
    }

    @AppStorage("toc.customPattern") private var customPattern = ""
    @ObservedObject private var savedRules = TOCRuleStore.shared
    @State private var counts: [String: Int] = [:]
    @State private var customCount: Int?
    @State private var pending: Choice?
    @State private var message: String?
    @State private var working = false

    var body: some View {
        NavigationStack {
            List { Group {
                Section {
                    row(title: "自动识别", detail: "按常见章节格式自动选择", count: nil) { pending = .auto }
                } footer: {
                    Text("当前 \(vm.chapters.count) 章。重新分章后，书签和笔记可能偏到相邻位置。")
                }
                Section("内置规则") {
                    ForEach(TXTChapterParser.tocRules) { rule in
                        row(title: rule.name, detail: rule.example, count: counts[rule.name]) { pending = .preset(rule.name) }
                    }
                }
                if !savedRules.rules.isEmpty {
                    Section("我的规则") {
                        ForEach(savedRules.rules) { rule in
                            row(title: rule.name, detail: rule.pattern, count: counts["saved-" + rule.id.uuidString]) {
                                pending = .saved(rule.id)
                            }
                        }
                    }
                }
                Section {
                    TextField("正则，例如 第.{1,8}章.*", text: $customPattern, axis: .vertical)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    if !customPattern.isEmpty {
                        if TXTChapterParser.isValid(customPattern) {
                            HStack {
                                Text(customCount.map { "可分出 \($0) 章" } ?? "正在统计…")
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("使用") { pending = .custom }
                                    .disabled((customCount ?? 0) < 2)
                            }
                        } else {
                            Text("正则写法有误").foregroundStyle(.red)
                        }
                    }
                } header: {
                    Text("自定义规则")
                } footer: {
                    Text("每行开头匹配到的就是一章的标题。")
                }
                Section {
                    row(title: "按字数切分", detail: "每章约 6000 字", count: nil) { pending = .bySize }
                }
            }.listRowBackground(GlassListRowBackground()) }
            .scrollContentBackground(.hidden)
            .disabled(working)
            .overlay { if working { ProgressView() } }
            .navigationTitle("目录规则")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .confirmationDialog("重新分章？", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                                titleVisibility: .visible) {
                Button("重新分章") {
                    if let choice = pending { apply(choice) }
                }
                Button("取消", role: .cancel) { pending = nil }
            } message: {
                Text("会按新规则生成目录，阅读位置尽量保持不变。")
            }
            .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好", role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
        }
        .task { await countPresets() }
        .task(id: customPattern) { await countCustom() }
    }

    private func row(title: String, detail: String, count: Int?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let count {
                    Text(count >= 2 ? "\(count) 章" : "不适用")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func countPresets() async {
        let text = vm.sourceText
        var patterns = TXTChapterParser.tocRules.map { ($0.name, $0.pattern) }
        patterns += savedRules.rules.filter { TXTChapterParser.isValid($0.pattern) }.map { ("saved-" + $0.id.uuidString, $0.pattern) }
        let rules = patterns
        let result = await Task.detached(priority: .userInitiated) {
            var counts: [String: Int] = [:]
            for (key, pattern) in rules { counts[key] = TXTChapterParser.count(text, pattern: pattern) }
            return counts
        }.value
        counts = result
    }

    private func countCustom() async {
        customCount = nil
        let pattern = customPattern
        guard TXTChapterParser.isValid(pattern) else { return }
        // 输入停顿一下再统计
        try? await Task.sleep(nanoseconds: 400_000_000)
        guard !Task.isCancelled else { return }
        let text = vm.sourceText
        let count = await Task.detached(priority: .userInitiated) {
            TXTChapterParser.count(text, pattern: pattern)
        }.value
        guard !Task.isCancelled else { return }
        customCount = count
    }

    private func apply(_ choice: Choice) {
        pending = nil
        let text = vm.sourceText
        let pattern: String?
        switch choice {
        case .auto, .bySize: pattern = nil
        case .preset(let name): pattern = TXTChapterParser.tocRules.first { $0.name == name }?.pattern
        case .saved(let id): pattern = savedRules.rules.first { $0.id == id }?.pattern
        case .custom: pattern = customPattern
        }
        working = true
        Task {
            let chapters = await Task.detached(priority: .userInitiated) { () -> [Chapter]? in
                switch choice {
                case .auto: return TXTChapterParser.parse(text)
                case .bySize: return TXTChapterParser.splitBySize(text as NSString)
                case .preset, .saved, .custom: return pattern.flatMap { TXTChapterParser.parse(text, pattern: $0) }
                }
            }.value
            working = false
            guard let chapters, !chapters.isEmpty else {
                message = "这条规则在本书里找不到足够的章节标题"
                return
            }
            vm.replaceChapters(chapters)
            dismiss()
            onApplied()
        }
    }
}
