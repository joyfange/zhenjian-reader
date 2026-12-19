import SwiftUI
import SwiftData

/// 我的（参考 legado：大标题 + App 卡片 + 分组圆角设置卡片；Yuedu：数据概览）
struct MineView: View {
    @EnvironmentObject private var settings: ReaderSettings
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var rules = ReplaceRuleStore.shared
    @ObservedObject private var tocRules = TXTTocRuleStore.shared
    @Environment(\.appTheme) private var appTheme
    @AppStorage(AppAppearance.key) private var appearanceRaw = 0
    @AppStorage(WebDAVConfig.autoKey) private var autoBackup = false

    @State private var storage = 0
    @State private var message: String?

    var body: some View {
        NavigationStack { ThemePageContainer(scope: .settings) {
            ScrollView(showsIndicators: false) {
                // 参照 legado-ios「我的」：大标题 + 分组标题 + 每项一条独立的圆角玻璃长条，项间距 8
                VStack(alignment: .leading, spacing: 24) {
                    Text("我的")
                        .font(.themed(.largeTitle).bold())
                        .padding(.top, 12)
                        .padding(.bottom, -10)
                    section("阅读") {
                        linkRow("字体与排版", icon: "textformat.size", value: nil) {
                            ReaderSettingsSheet(settings: settings, isEPUB: true, systemDark: colorScheme == .dark,
                                                focus: .typography, embedded: true)
                        }
                        linkRow("外观主题", icon: "paintpalette", value: appTheme.displayName) {
                            AppearanceSettingsView()
                        }
                        linkRow("翻页与显示", icon: "book.pages", value: settings.pageTurn.name) {
                            ReaderSettingsSheet(settings: settings, isEPUB: true, systemDark: colorScheme == .dark,
                                                focus: .pageTurn, embedded: true)
                        }
                        linkRow("字体管理", icon: "character.textbox", value: nil) {
                            FontManagerView(settings: settings)
                        }
                        linkRow("朗读", icon: "headphones", value: nil) {
                            ReadAloudSettingsView(speech: ReadAloudController.shared)
                        }
                    }
                    section("规则") {
                        linkRow("替换净化", icon: "text.badge.checkmark",
                                value: rules.isEnabled ? "\(rules.rules.filter(\.isEnabled).count) 条启用" : "已关闭") {
                            ReplaceRulesView(bookTitle: nil)
                        }
                        linkRow("TXT 目录规则", icon: "list.bullet.indent",
                                value: "\(tocRules.enabledCount) 条启用") {
                            TOCRulesView()
                        }
                    }
                    section("文件与存储") {
                        linkRow("局域网传书", icon: "wifi", value: nil) { WiFiTransferView() }
                        linkRow("备份与恢复", icon: "externaldrive.badge.icloud", value: autoBackup ? "每天自动" : nil) { BackupView() }
                        linkRow("存储空间", icon: "internaldrive",
                                value: ByteCountFormatter.string(fromByteCount: Int64(storage), countStyle: .file)) { StorageView() }
                    }
                    section("更多") {
                        linkRow("其他设置", icon: "gearshape", value: nil) { OtherSettingsView() }
                        linkRow("隐私说明", icon: "lock.shield", value: nil) { PrivacyView() }
                        linkRow("关于枕间阅读", icon: "info.circle", value: AboutView.version) { AboutView() }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 100)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .toolbar(.hidden, for: .navigationBar)
            .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好", role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
            .task {
                storage = await Task.detached { BookStorage.totalSize() }.value
            }
        } }
    }

    // MARK: 分组与长条

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.themed(.body))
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
                .font(.themed(.body))
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            if let value {
                Text(value)
                    .font(.themed(.footnote))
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
                    .font(.themed(.caption).weight(.medium))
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
        NavigationLink {
            destination().hidesRootTabBar()
        } label: {
            settingRow(title, icon: icon, value: value)
        }
        .buttonStyle(.plain)
    }

}

/// 「我的」行图标：墨色为主、暖棕点缀（参照 legado-ios 的双色线性图标）
struct MineRowIcon: View {
    let systemName: String
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var appTheme

    /// 点缀色：经典主题是暖棕，外观主题跟随强调色
    private var detail: Color {
        if !appTheme.isStandard { return Color.accentColor }
        return colorScheme == .dark ? Color(red: 0.82, green: 0.67, blue: 0.52) : Color(red: 0.73, green: 0.57, blue: 0.42)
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
                .foregroundStyle(.primary, detail)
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
                    Text("枕间阅读").font(.themed(.title).bold())
                    Text("版本 \(Self.version)").font(.themed(.subheadline)).foregroundStyle(.secondary)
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
                        Image(systemName: "chevron.right").font(.themed(.footnote).weight(.semibold)).foregroundStyle(.tertiary)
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
        .themePage(.settings)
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
                Text(title).font(.themed(.subheadline).weight(.semibold))
                Text(detail).font(.themed(.footnote)).foregroundStyle(.secondary)
            }
        }
    }
}

/// 开源许可与致谢
struct AcknowledgementsView: View {
    var body: some View {
        List { Group {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("OpenCC").font(.themed(.headline))
                    Text("繁简转换词典，Apache License 2.0").font(.themed(.subheadline)).foregroundStyle(.secondary)
                    Text("https://github.com/BYVoid/OpenCC").font(.themed(.caption)).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            } footer: {
                Text("枕间阅读的代码为原创实现。功能设计参考了开源阅读软件 legado 及其 iOS 移植，在此致谢。")
            }
        }.glassListRow() }
        .scrollContentBackground(.hidden)
        .themePage(.settings)
        .navigationTitle("开源许可")
        .navigationBarTitleDisplayMode(.inline)
    }
}
