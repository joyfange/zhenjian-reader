import SwiftUI
import SwiftData

/// 我的：阅读设置、替换净化、外观、存储空间、关于
struct MineView: View {
    @EnvironmentObject private var settings: ReaderSettings
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var rules = ReplaceRuleStore.shared
    @ObservedObject private var stats = ReadingStatsStore.shared
    @AppStorage(AppAppearance.key) private var appearanceRaw = 0
    @Query private var books: [Book]
    @Query private var annotations: [Annotation]

    @State private var showReaderSettings = false
    @State private var storage = 0
    @State private var message: String?

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short)（\(build)）"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    profileHeader
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
                Section("阅读") {
                    Button {
                        showReaderSettings = true
                    } label: {
                        row("阅读设置", icon: "textformat.size", tint: .orange, detail: "字体、排版、主题、翻页")
                    }
                    .buttonStyle(.plain)
                    NavigationLink {
                        ReplaceRulesView(bookTitle: nil)
                    } label: {
                        row("替换净化", icon: "wand.and.stars", tint: .purple,
                            detail: rules.isEnabled ? "\(rules.rules.filter(\.isEnabled).count) 条启用" : "已关闭")
                    }
                    HStack {
                        row("繁简转换", icon: "character.book.closed", tint: .teal, detail: nil)
                        Picker("", selection: $settings.chineseConversion) {
                            ForEach(ChineseConversion.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                }
                Section("外观") {
                    HStack {
                        row("界面外观", icon: "circle.lefthalf.filled", tint: .indigo, detail: nil)
                        Picker("", selection: $appearanceRaw) {
                            ForEach(AppAppearance.allCases) { Text($0.title).tag($0.rawValue) }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                }
                Section("书籍与数据") {
                    NavigationLink {
                        WiFiTransferView()
                    } label: {
                        row("局域网传书", icon: "wifi", tint: .blue, detail: "电脑浏览器拖书进来")
                    }
                    NavigationLink {
                        BackupView()
                    } label: {
                        row("备份与恢复", icon: "externaldrive.badge.icloud", tint: .cyan, detail: "文件、WebDAV")
                    }
                }
                Section("存储") {
                    row("书籍占用", icon: "internaldrive", tint: .gray,
                        detail: ByteCountFormatter.string(fromByteCount: Int64(storage), countStyle: .file))
                    Button {
                        clearCache()
                    } label: {
                        row("清除临时文件", icon: "trash", tint: .red, detail: nil)
                    }
                    .buttonStyle(.plain)
                }
                Section("关于") {
                    row("版本", icon: "info.circle", tint: .blue, detail: version)
                    NavigationLink {
                        AcknowledgementsView()
                    } label: {
                        row("开源许可", icon: "doc.text", tint: .green, detail: nil)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("我的")
            .sheet(isPresented: $showReaderSettings) {
                ReaderSettingsSheet(settings: settings, isEPUB: true, systemDark: colorScheme == .dark)
                    .presentationDetents([.medium, .large])
                    .glassSheetBackground()
            }
            .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好", role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
            .task {
                storage = await Task.detached { BookStorage.totalSize() }.value
            }
        }
    }

    private var profileHeader: some View {
        HStack(spacing: 0) {
            headerMetric("\(books.count)", "本书")
            headerMetric(ReadingStatsStore.format(stats.totalSeconds), "累计阅读")
            headerMetric("\(annotations.count)", "条笔记")
        }
        .padding(.vertical, 18)
        .glassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func headerMetric(_ value: String, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.title3.weight(.bold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.5)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func row(_ title: String, icon: String, tint: Color, detail: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(title)
            Spacer(minLength: 8)
            if let detail {
                Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }

    private func clearCache() {
        let temp = FileManager.default.temporaryDirectory
        var freed = 0
        let items = (try? FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        for url in items {
            freed += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            try? FileManager.default.removeItem(at: url)
        }
        message = freed > 0 ? "已清除 \(ByteCountFormatter.string(fromByteCount: Int64(freed), countStyle: .file))" : "没有需要清除的临时文件"
    }
}

/// 开源许可与致谢
struct AcknowledgementsView: View {
    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("OpenCC").font(.headline)
                    Text("繁简转换词典，Apache License 2.0").font(.subheadline).foregroundStyle(.secondary)
                    Text("https://github.com/BYVoid/OpenCC").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            } footer: {
                Text("枕间阅读的代码为原创实现。功能设计参考了开源阅读软件 legado 及其 iOS 移植，在此致谢。")
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("开源许可")
        .navigationBarTitleDisplayMode(.inline)
    }
}
