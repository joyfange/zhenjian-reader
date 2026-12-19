import SwiftData
import SwiftUI

// MARK: - TXT 目录规则管理（legado + Yuedu）
//
// legado：启用勾选、左滑启用 / 停用、删除、拖动排序、新建、导入导出 JSON、恢复内置规则、标题处理 JS、测试文本。
// Yuedu：分卷正则、示例、用书架上的 TXT 预览分章结果、从网址导入、删除确认、自动识别取章节最多的规则。
// 另外：搜索、多选（全选 / 反选 / 批量启用停用 / 导出 / 删除 / 置顶置底）、复制、上移下移。

struct TOCRulesView: View {
    @ObservedObject private var store = TXTTocRuleStore.shared
    @Query(sort: \Book.addedAt, order: .reverse) private var books: [Book]
    @State private var editing: TXTTocRule?
    @State private var search = ""
    @State private var editMode: EditMode = .inactive
    @State private var selection = Set<UUID>()
    @State private var pendingDelete: Set<UUID> = []
    @State private var exportURL: URL?
    @State private var message: String?
    @State private var askingURL = false
    @State private var importAddress = ""
    @State private var importing = false

    private var txtBooks: [Book] { books.filter { $0.format == "txt" } }

    private var filtered: [TXTTocRule] {
        let keyword = search.trimmingCharacters(in: .whitespaces)
        guard !keyword.isEmpty else { return store.rules }
        return store.rules.filter {
            $0.name.localizedCaseInsensitiveContains(keyword) || $0.rule.localizedCaseInsensitiveContains(keyword)
                || $0.example.localizedCaseInsensitiveContains(keyword)
        }
    }

    private var isSelecting: Bool { editMode.isEditing }

    var body: some View {
        List(selection: $selection) {
            Group {
                Section {
                    if filtered.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "list.number").font(.system(size: 30)).foregroundStyle(.secondary)
                            Text(store.rules.isEmpty ? "没有目录规则" : "没有找到相关规则").font(.headline)
                            Text(store.rules.isEmpty ? "没有规则时，TXT 会按长度分段。可以新建、导入或恢复内置规则。" : "换个关键词试试")
                                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                        .selectionDisabled()
                    }
                    ForEach(filtered) { rule in
                        row(rule)
                            .tag(rule.id)
                    }
                    .onMove { source, destination in
                        guard search.isEmpty else { return }
                        store.move(fromOffsets: source, toOffset: destination)
                    }
                } header: {
                    Text("规则（\(store.enabledCount)/\(store.rules.count) 条启用）")
                } footer: {
                    Text("导入 TXT 时，每本书使用找到章节最多的已启用规则，数量相同时取靠上的；都找不到时按长度分段。规则改动在下次导入或在阅读页「目录规则」里重新分章时生效，阅读位置和书签会保留。点圆圈启用或停用，左滑也可以；点「选择」可以多选、拖动排序。")
                }
            }
            .glassListRow()
        }
        .scrollContentBackground(.hidden)
        .environment(\.editMode, $editMode)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "搜索名称或正则")
        .themePage(.settings)
        .hidesRootTabBar()
        .navigationTitle("TXT 目录规则")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(isSelecting ? "完成" : "选择") {
                    withAnimation {
                        editMode = isSelecting ? .inactive : .active
                        selection.removeAll()
                    }
                }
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
        .overlay { if importing { ProgressView("正在导入…").padding(20).glassPanel(in: RoundedRectangle(cornerRadius: 16)) } }
        .sheet(item: $editing) { rule in
            TOCRuleEditor(rule: rule, books: txtBooks) { store.upsert($0) }
                .glassSheetBackground()
        }
        .sheet(isPresented: Binding(get: { exportURL != nil }, set: { if !$0 { exportURL = nil } })) {
            if let exportURL { ActivitySheet(items: [exportURL]) }
        }
        .confirmationDialog(pendingDelete.count == 1 ? "删除这条规则？" : "删除选中的 \(pendingDelete.count) 条规则？",
                            isPresented: Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                store.delete(pendingDelete)
                selection.subtract(pendingDelete)
                pendingDelete = []
            }
            Button("取消", role: .cancel) { pendingDelete = [] }
        } message: {
            Text("内置规则删除后可以用「恢复内置规则」找回。")
        }
        .alert("从网址导入", isPresented: $askingURL) {
            TextField("https://", text: $importAddress)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("导入") { Task { await importFromURL() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("legado 的 TXT 目录规则 JSON 网址")
        }
        .alert("TXT 目录规则", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    // MARK: 行

    private func row(_ rule: TXTTocRule) -> some View {
        HStack(spacing: 12) {
            if !isSelecting {
                Button {
                    store.setEnabled(!rule.enable, ids: [rule.id])
                } label: {
                    Image(systemName: rule.enable ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 21))
                        .foregroundStyle(rule.enable ? Color.accentColor : Color.secondary)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(rule.enable ? "停用" : "启用")
            }
            Button {
                if isSelecting {
                    if selection.contains(rule.id) { selection.remove(rule.id) } else { selection.insert(rule.id) }
                } else {
                    editing = rule
                }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(rule.name.isEmpty ? "未命名规则" : rule.name).foregroundStyle(.primary).lineLimit(1)
                        if rule.isBuiltin { tag("内置", .secondary) }
                        if !rule.volumeRule.isEmpty { tag("分卷", .orange) }
                        if !rule.replacement.isEmpty { tag("JS", .purple) }
                    }
                    Text(rule.rule)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !isSelecting {
                PopoverMenu(items: rowMenu(rule)) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 36)
                        .contentShape(Rectangle())
                }
            }
        }
        .padding(.vertical, 2)
        .swipeActions(edge: .leading) {
            Button(rule.enable ? "停用" : "启用") { store.setEnabled(!rule.enable, ids: [rule.id]) }
                .tint(rule.enable ? .orange : .green)
        }
        .swipeActions(edge: .trailing) {
            Button("删除", role: .destructive) { pendingDelete = [rule.id] }
        }
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().stroke(color.opacity(0.5), lineWidth: 0.8))
    }

    private func rowMenu(_ rule: TXTTocRule) -> [PopoverMenuItem] {
        let index = store.rules.firstIndex { $0.id == rule.id } ?? 0
        var items = [
            PopoverMenuItem(title: "编辑", icon: "pencil", afterDismiss: true) { editing = rule },
            PopoverMenuItem(title: rule.enable ? "停用" : "启用", icon: rule.enable ? "nosign" : "checkmark.circle") {
                store.setEnabled(!rule.enable, ids: [rule.id])
            },
            PopoverMenuItem(title: "复制", icon: "plus.square.on.square", afterDismiss: true) {
                if let copy = store.duplicate(rule.id) { editing = copy }
            }
        ]
        if index > 0 {
            items.append(PopoverMenuItem(title: "置顶", icon: "arrow.up.to.line") { store.moveToTop([rule.id]) })
            items.append(PopoverMenuItem(title: "上移", icon: "arrow.up") { store.move(rule.id, by: -1) })
        }
        if index < store.rules.count - 1 {
            items.append(PopoverMenuItem(title: "下移", icon: "arrow.down") { store.move(rule.id, by: 1) })
            items.append(PopoverMenuItem(title: "置底", icon: "arrow.down.to.line") { store.moveToBottom([rule.id]) })
        }
        items.append(PopoverMenuItem(title: "导出这条", icon: "square.and.arrow.up", afterDismiss: true) {
            exportURL = store.exportFile([rule.id])
        })
        items.append(PopoverMenuItem(title: "删除", icon: "trash", destructive: true, afterDismiss: true) {
            pendingDelete = [rule.id]
        })
        return items
    }

    private var addMenu: [PopoverMenuItem] {
        [
            PopoverMenuItem(title: "新建规则", icon: "plus", afterDismiss: true) {
                editing = TXTTocRule(name: "", rule: "")
            },
            PopoverMenuItem(title: "从文件导入", icon: "square.and.arrow.down", afterDismiss: true) { importFile() },
            PopoverMenuItem(title: "从剪贴板导入", icon: "doc.on.clipboard") { importClipboard() },
            PopoverMenuItem(title: "从网址导入", icon: "link", afterDismiss: true) {
                importAddress = ""
                askingURL = true
            },
            PopoverMenuItem(title: "导出全部", icon: "square.and.arrow.up", afterDismiss: true) {
                exportURL = store.exportFile()
            },
            PopoverMenuItem(title: "恢复内置规则", icon: "arrow.counterclockwise") {
                let count = store.restoreDefaults()
                message = count > 0 ? "已恢复 \(count) 条内置规则" : "内置规则都在，没有需要恢复的"
            }
        ]
    }

    // MARK: 多选

    private var batchBar: some View {
        let allIDs = Set(filtered.map(\.id))
        let allSelected = !allIDs.isEmpty && allIDs.isSubset(of: selection)
        return VStack(spacing: 10) {
            HStack {
                Text(selection.isEmpty ? "选择规则，或拖动右侧把手排序" : "已选 \(selection.count) 条")
                    .font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Button(allSelected ? "取消全选" : "全选") {
                    if allSelected { selection.subtract(allIDs) } else { selection.formUnion(allIDs) }
                }
                .font(.footnote.weight(.semibold))
                Button("反选") {
                    selection = allIDs.subtracting(selection)
                }
                .font(.footnote.weight(.semibold))
                .padding(.leading, 10)
            }
            HStack(spacing: 0) {
                batchButton("启用", "checkmark.circle") { store.setEnabled(true, ids: selection) }
                batchButton("停用", "nosign") { store.setEnabled(false, ids: selection) }
                batchButton("置顶", "arrow.up.to.line") { store.moveToTop(selection) }
                batchButton("置底", "arrow.down.to.line") { store.moveToBottom(selection) }
                batchButton("导出", "square.and.arrow.up") { exportURL = store.exportFile(selection) }
                batchButton("删除", "trash", destructive: true) { pendingDelete = selection }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private func batchButton(_ title: String, _ icon: String, destructive: Bool = false,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 17))
                Text(title).font(.system(size: 11))
            }
            .foregroundStyle(selection.isEmpty ? Color.secondary : (destructive ? Color.red : Color.primary))
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(selection.isEmpty)
    }

    // MARK: 导入

    private func importFile() {
        DocumentPicker.shared.present(types: [.json, .plainText, .text], allowsMultiple: false) { urls in
            guard let url = urls.first else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                message = "无法读取这个文件"
                return
            }
            importData(data)
        }
    }

    private func importClipboard() {
        guard let text = UIPasteboard.general.string, let data = text.data(using: .utf8) else {
            message = "剪贴板里没有文字"
            return
        }
        importData(data)
    }

    private func importFromURL() async {
        let text = importAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), url.scheme == "http" || url.scheme == "https" else {
            message = "网址无效"
            return
        }
        importing = true
        defer { importing = false }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            importData(data)
        } catch {
            message = "下载失败：\(error.localizedDescription)"
        }
    }

    private func importData(_ data: Data) {
        do {
            let count = try store.importData(data)
            message = count > 0 ? "已导入 \(count) 条目录规则" : "没有可导入的规则（正则为空或写法有误）"
        } catch {
            message = "不是有效的目录规则 JSON"
        }
    }
}

// MARK: - 编辑

struct TOCRuleEditor: View {
    private enum PreviewSource: Hashable {
        case example
        case book(UUID)
    }

    @Environment(\.dismiss) private var dismiss
    @State var rule: TXTTocRule
    let books: [Book]
    let onSave: (TXTTocRule) -> Void
    @State private var source: PreviewSource = .example
    @State private var preview: (titles: [String], count: Int) = ([], 0)
    @State private var previewing = false
    @State private var previewFailure: String?
    @State private var bookTexts: [UUID: String] = [:]

    private static let previewLimit = 100

    private var sourceTitle: String {
        switch source {
        case .example: return "示例文字"
        case .book(let id): return books.first { $0.id == id }?.title ?? "书籍"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("名称", text: $rule.name)
                        Toggle("启用（参与自动识别）", isOn: $rule.enable)
                    }
                    Section {
                        regexField("章节正则", text: $rule.rule)
                    } header: {
                        Text("章节正则")
                    } footer: {
                        Text("和 legado 一样按多行模式匹配，不会自动加 ^；每处匹配到的文字就是一章的标题。")
                    }
                    Section {
                        regexField("选填", text: $rule.volumeRule)
                    } header: {
                        Text("分卷正则")
                    } footer: {
                        Text("分卷标题只在后面紧跟章节标题时才成为一章，避免正文里的卷名被误分。")
                    }
                    Section {
                        TextField("选填，例如 result.replace(/\\s+/g, ' ')", text: $rule.replacement, axis: .vertical)
                            .font(.system(.callout, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .lineLimit(1...6)
                    } header: {
                        Text("标题处理 JavaScript")
                    } footer: {
                        Text("result 是匹配到的标题，脚本的返回值作为新标题；返回空时保留原标题。")
                    }
                    Section("示例文字") {
                        TextField("几行包含标题的正文，用来预览", text: $rule.example, axis: .vertical)
                            .lineLimit(3...10)
                    }
                    previewSection
                }
                .glassListRow()
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(rule.rule.isEmpty && rule.name.isEmpty ? "新建目录规则" : "编辑目录规则")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        if rule.name.trimmingCharacters(in: .whitespaces).isEmpty { rule.name = "未命名规则" }
                        onSave(rule)
                        dismiss()
                    }
                    .disabled(rule.validationError != nil)
                }
            }
            .task(id: PreviewKey(rule: rule.rule, volume: rule.volumeRule, script: rule.replacement,
                                 example: rule.example, source: source)) {
                await refreshPreview()
            }
        }
    }

    private struct PreviewKey: Hashable {
        let rule: String
        let volume: String
        let script: String
        let example: String
        let source: PreviewSource
    }

    private func regexField(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text, axis: .vertical)
            .font(.system(.callout, design: .monospaced))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .lineLimit(1...8)
    }

    @ViewBuilder
    private var previewSection: some View {
        Section {
            PopoverMenu(items: [PopoverMenuItem(title: "示例文字", checked: source == .example) { source = .example }]
                        + books.prefix(30).map { book in
                            PopoverMenuItem(title: book.title, checked: source == .book(book.id)) { source = .book(book.id) }
                        }) {
                HStack {
                    Text("预览内容").foregroundStyle(.primary)
                    Spacer()
                    Text(sourceTitle).foregroundStyle(.secondary).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(.tint)
                }
                .contentShape(Rectangle())
            }
            if let error = rule.validationError, !rule.rule.isEmpty {
                Text(error).font(.footnote).foregroundStyle(.red)
            } else if previewing {
                ProgressView().frame(maxWidth: .infinity)
            } else if let previewFailure {
                Text(previewFailure).foregroundStyle(.secondary)
            } else if preview.titles.isEmpty {
                Text(rule.rule.isEmpty ? "输入章节正则后显示预览" : "没有找到章节").foregroundStyle(.secondary)
            } else {
                ForEach(Array(preview.titles.enumerated()), id: \.offset) { _, title in
                    Text(title).lineLimit(1)
                }
            }
        } header: {
            Text("预览")
        } footer: {
            if !previewing, preview.count > 0 {
                Text(preview.count > Self.previewLimit
                     ? "找到 \(preview.count) 章，显示前 \(Self.previewLimit) 章。"
                     : "找到 \(preview.count) 章。")
            }
        }
    }

    private func refreshPreview() async {
        previewFailure = nil
        guard rule.validationError == nil else {
            preview = ([], 0)
            return
        }
        // 输入停顿一下再算
        try? await Task.sleep(nanoseconds: 300_000_000)
        guard !Task.isCancelled else { return }
        var text = rule.example
        if case .book(let id) = source {
            if let cached = bookTexts[id] {
                text = cached
            } else {
                previewing = true
                let url = BookStorage.textURL(for: id)
                let loaded = await Task.detached(priority: .userInitiated) { try? String(contentsOf: url, encoding: .utf8) }.value
                guard !Task.isCancelled else { return }
                guard let loaded else {
                    previewing = false
                    previewFailure = "无法读取这本书"
                    return
                }
                bookTexts[id] = loaded
                text = loaded
            }
        }
        previewing = true
        let current = rule
        let content = text
        let limit = Self.previewLimit
        let result = await Task.detached(priority: .userInitiated) {
            TXTChapterParser.titles(content, rule: current, limit: limit)
        }.value
        guard !Task.isCancelled else { return }
        preview = result
        previewing = false
    }
}
