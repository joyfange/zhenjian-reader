import SwiftUI
import SwiftData

/// 我的（参考 legado：大标题 + App 卡片 + 分组圆角设置卡片；Yuedu：数据概览）
struct MineView: View {
    @EnvironmentObject private var settings: ReaderSettings
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var rules = ReplaceRuleStore.shared
    @ObservedObject private var stats = ReadingStatsStore.shared
    @AppStorage(AppAppearance.key) private var appearanceRaw = 0
    @AppStorage(WebDAVConfig.autoKey) private var autoBackup = false
    @Query private var books: [Book]
    @Query private var annotations: [Annotation]

    @State private var showReaderSettings = false
    @State private var storage = 0
    @State private var message: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    appCard
                    overviewCard
                    section("阅读") {
                        actionRow("阅读设置", icon: "textformat.size", tint: .orange, detail: "字体、排版、主题") {
                            showReaderSettings = true
                        }
                        menuRow("界面外观", icon: "circle.lefthalf.filled", tint: .indigo,
                                value: AppAppearance(rawValue: appearanceRaw)?.title ?? "跟随系统") {
                            Picker("界面外观", selection: $appearanceRaw) {
                                ForEach(AppAppearance.allCases) { Text($0.title).tag($0.rawValue) }
                            }
                        }
                        menuRow("繁简转换", icon: "character.book.closed", tint: .teal,
                                value: settings.chineseConversion.title, last: true) {
                            Picker("繁简转换", selection: $settings.chineseConversion) {
                                ForEach(ChineseConversion.allCases) { Text($0.title).tag($0) }
                            }
                        }
                    }
                    section("规则") {
                        linkRow("替换净化", icon: "wand.and.stars", tint: .purple,
                                detail: rules.isEnabled ? "\(rules.rules.filter(\.isEnabled).count) 条启用" : "已关闭", last: true) {
                            ReplaceRulesView(bookTitle: nil)
                        }
                    }
                    section("书籍与数据") {
                        linkRow("局域网传书", icon: "wifi", tint: .blue, detail: "电脑拖书进来") { WiFiTransferView() }
                        linkRow("备份与恢复", icon: "externaldrive.badge.icloud", tint: .cyan,
                                detail: autoBackup ? "每天自动" : "文件、WebDAV") { BackupView() }
                        infoRow("书籍占用", icon: "internaldrive", tint: .gray,
                                value: ByteCountFormatter.string(fromByteCount: Int64(storage), countStyle: .file))
                        actionRow("清除临时文件", icon: "trash", tint: .red, detail: nil, last: true) { clearCache() }
                    }
                    section("关于") {
                        linkRow("关于枕间阅读", icon: "info.circle", tint: .blue, detail: AboutView.version) { AboutView() }
                        linkRow("开源许可", icon: "doc.text", tint: .green, detail: nil, last: true) { AcknowledgementsView() }
                    }
                    Text("所有书籍和数据只保存在这台设备上")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 100)
            }
            .background(alignment: .top) {
                LinearGradient(colors: [Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.12), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 320)
                    .ignoresSafeArea(edges: .top)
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

    // MARK: 头部

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("我的").font(.largeTitle.bold())
            Text("按照你的方式阅读").font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.top, 12)
        .padding(.horizontal, 4)
    }

    private var appCard: some View {
        NavigationLink {
            AboutView()
        } label: {
            HStack(spacing: 16) {
                AppBadge(size: 60)
                VStack(alignment: .leading, spacing: 5) {
                    Text("枕间阅读").font(.title3.weight(.semibold))
                    Text("安静地读完每一本书").font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(Color.secondary.opacity(0.12), in: Circle())
            }
            .padding(16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: true)
    }

    private var overviewCard: some View {
        HStack(spacing: 0) {
            metric(ReadingStatsStore.format(stats.todaySeconds), "今日", icon: "sun.max.fill", tint: .orange)
            divider
            metric("\(stats.streak) 天", "连续", icon: "flame.fill", tint: .red)
            divider
            metric("\(books.count) 本", "书架", icon: "books.vertical.fill", tint: .blue)
            divider
            metric("\(annotations.count)", "笔记", icon: "highlighter", tint: .pink)
        }
        .padding(.vertical, 16)
        .glassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var divider: some View {
        Rectangle().fill(Color.secondary.opacity(0.2)).frame(width: 0.5, height: 34)
    }

    private func metric(_ value: String, _ label: String, icon: String, tint: Color) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 13)).foregroundStyle(tint)
            Text(value).font(.subheadline.weight(.semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.5)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 4)
    }

    // MARK: 设置行

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 6)
            VStack(spacing: 0, content: content)
                .glassPanel(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func rowLabel(_ title: String, icon: String, tint: Color, trailing: String?, pill: Bool = false,
                          chevron: Bool, last: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(tint.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Text(title).foregroundStyle(.primary)
                Spacer(minLength: 8)
                if let trailing {
                    if pill {
                        HStack(spacing: 3) {
                            Text(trailing)
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                    } else {
                        Text(trailing).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            if !last {
                Rectangle().fill(Color.secondary.opacity(0.18)).frame(height: 0.5).padding(.leading, 60)
            }
        }
        .contentShape(Rectangle())
    }

    private func linkRow<Destination: View>(_ title: String, icon: String, tint: Color, detail: String?, last: Bool = false,
                                            @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink(destination: destination) {
            rowLabel(title, icon: icon, tint: tint, trailing: detail, chevron: true, last: last)
        }
        .buttonStyle(.plain)
    }

    private func actionRow(_ title: String, icon: String, tint: Color, detail: String?, last: Bool = false,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            rowLabel(title, icon: icon, tint: tint, trailing: detail, chevron: true, last: last)
        }
        .buttonStyle(.plain)
    }

    private func menuRow<Content: View>(_ title: String, icon: String, tint: Color, value: String, last: Bool = false,
                                        @ViewBuilder content: () -> Content) -> some View {
        let items = content()
        return Menu {
            items
        } label: {
            rowLabel(title, icon: icon, tint: tint, trailing: value, pill: true, chevron: false, last: last)
        }
        .buttonStyle(.plain)
    }

    private func infoRow(_ title: String, icon: String, tint: Color, value: String) -> some View {
        rowLabel(title, icon: icon, tint: tint, trailing: value, chevron: false, last: false)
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

/// App 标志：渐变圆角方块 + 书本
struct AppBadge: View {
    let size: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.36, green: 0.42, blue: 0.95), Color(red: 0.55, green: 0.33, blue: 0.85)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: "book.pages.fill")
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .shadow(color: Color(red: 0.4, green: 0.35, blue: 0.9).opacity(0.3), radius: size * 0.12, y: size * 0.06)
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
