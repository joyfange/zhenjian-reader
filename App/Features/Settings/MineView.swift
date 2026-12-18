import SwiftUI
import SwiftData

/// 我的（参考 legado：大标题 + App 卡片 + 分组圆角设置卡片；Yuedu：数据概览）
struct MineView: View {
    @EnvironmentObject private var settings: ReaderSettings
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var rules = ReplaceRuleStore.shared
    @AppStorage(AppAppearance.key) private var appearanceRaw = 0
    @AppStorage(WebDAVConfig.autoKey) private var autoBackup = false

    @State private var showReaderSettings = false
    @State private var storage = 0
    @State private var message: String?

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                // 参照 legado-ios「我的」：大标题 + 分组标题 + 每项一条独立的圆角玻璃长条，项间距 8
                VStack(alignment: .leading, spacing: 24) {
                    Text("我的")
                        .font(.largeTitle.bold())
                        .padding(.top, 12)
                        .padding(.bottom, -10)
                    section("阅读") {
                        actionRow("阅读设置", icon: "textformat.size") { showReaderSettings = true }
                        menuRow("界面外观", icon: "circle.lefthalf.filled",
                                value: AppAppearance(rawValue: appearanceRaw)?.title ?? "跟随系统") {
                            Picker("界面外观", selection: $appearanceRaw) {
                                ForEach(AppAppearance.allCases) { Text($0.title).tag($0.rawValue) }
                            }
                        }
                        menuRow("繁简转换", icon: "character.book.closed", value: settings.chineseConversion.title) {
                            Picker("繁简转换", selection: $settings.chineseConversion) {
                                ForEach(ChineseConversion.allCases) { Text($0.title).tag($0) }
                            }
                        }
                    }
                    section("规则") {
                        linkRow("替换净化", icon: "text.badge.checkmark",
                                value: rules.isEnabled ? "\(rules.rules.filter(\.isEnabled).count) 条启用" : "已关闭") {
                            ReplaceRulesView(bookTitle: nil)
                        }
                    }
                    section("文件与存储") {
                        linkRow("局域网传书", icon: "wifi", value: nil) { WiFiTransferView() }
                        linkRow("备份与恢复", icon: "externaldrive.badge.icloud", value: autoBackup ? "每天自动" : nil) { BackupView() }
                        settingRow("书籍占用", icon: "internaldrive",
                                   value: ByteCountFormatter.string(fromByteCount: Int64(storage), countStyle: .file), chevron: false)
                        actionRow("清除临时文件", icon: "trash") { clearCache() }
                    }
                    section("关于") {
                        linkRow("关于枕间阅读", icon: "info.circle", value: AboutView.version) { AboutView() }
                        linkRow("开源许可", icon: "doc.text", value: nil) { AcknowledgementsView() }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 100)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .toolbar(.hidden, for: .navigationBar)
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

    // MARK: 分组与长条

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.body)
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            VStack(spacing: 8, content: content)
        }
    }

    /// 一条独立的玻璃长条：图标、标题、右侧值（可选描边胶囊）、箭头
    private func settingRow(_ title: String, icon: String, value: String?, pill: Bool = false, chevron: Bool = true) -> some View {
        HStack(spacing: 18) {
            MineRowIcon(systemName: icon)
                .frame(width: 26, height: 24)
            Text(title)
                .font(.body)
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            if let value {
                Text(value)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, pill ? 10 : 0)
                    .padding(.vertical, pill ? 4 : 0)
                    .overlay {
                        if pill { Capsule().strokeBorder(Color.secondary.opacity(0.35), lineWidth: 0.5) }
                    }
            }
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.secondary.opacity(0.65))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .glassPanel(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func linkRow<Destination: View>(_ title: String, icon: String, value: String?,
                                            @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink(destination: destination) {
            settingRow(title, icon: icon, value: value)
        }
        .buttonStyle(.plain)
    }

    private func actionRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            settingRow(title, icon: icon, value: nil)
        }
        .buttonStyle(.plain)
    }

    private func menuRow<Content: View>(_ title: String, icon: String, value: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        let items = content()
        return Menu {
            items
        } label: {
            settingRow(title, icon: icon, value: value, pill: true)
        }
        .buttonStyle(.plain)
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

/// 「我的」行图标：墨色为主、暖棕点缀（参照 legado-ios 的双色线性图标）
struct MineRowIcon: View {
    let systemName: String
    @Environment(\.colorScheme) private var colorScheme

    private var detail: Color {
        colorScheme == .dark ? Color(red: 0.82, green: 0.67, blue: 0.52) : Color(red: 0.73, green: 0.57, blue: 0.42)
    }

    var body: some View {
        if systemName == "textformat.size" {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text("A").font(.system(size: 24, weight: .light)).foregroundStyle(.primary)
                Text("A").font(.system(size: 13, weight: .medium)).foregroundStyle(detail)
            }
        } else {
            Image(systemName: systemName)
                .font(.system(size: 20, weight: .regular))
                .symbolRenderingMode(.palette)
                .foregroundStyle(Color.primary, detail)
        }
    }
}

/// App 标志：渐变圆角方块 + 书本
struct AppBadge: View {
    let size: CGFloat

    var body: some View {
        Image("AppLogo")
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            .shadow(color: Color(red: 0.15, green: 0.15, blue: 0.45).opacity(0.3), radius: size * 0.12, y: size * 0.06)
    }
}

/// 关于
struct AboutView: View {
    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short)（\(build)）"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 12) {
                    AppBadge(size: 96)
                    Text("枕间阅读").font(.title.bold())
                    Text("版本 \(Self.version)").font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.top, 30)
                VStack(alignment: .leading, spacing: 14) {
                    feature("books.vertical", "多种格式", "TXT、EPUB、MOBI / AZW3、PDF、Markdown、漫画 CBZ")
                    feature("textformat.size", "精细排版", "字体、字距、行距、段距、主题、五种翻页方式")
                    feature("headphones", "听书", "后台与锁屏播放、跟读高亮、定时停止、对白换声")
                    feature("highlighter", "笔记", "划线、笔记、书签，导出 Markdown")
                    feature("lock.shield", "隐私", "不需要账号，不联网收集任何数据，书籍只保存在本机")
                }
                .padding(18)
                .glassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                NavigationLink {
                    AcknowledgementsView()
                } label: {
                    HStack {
                        Text("开源许可")
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(16)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .glassPanel(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 60)
        }
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func feature(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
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
