import SwiftUI
import SwiftData

/// 我的（参考 主流阅读软件：大标题 + App 卡片 + 分组圆角设置卡片；主流阅读软件：数据概览）
struct MineView: View {
    /// 只往下一级页面传（下一级自己订阅变化），这一页本身不显示设置（见 ReaderSettings.shared）
    private var settings: ReaderSettings { .shared }
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var rules = ReplaceRuleStore.shared
    @ObservedObject private var tocRules = TXTTocRuleStore.shared
    @ObservedObject private var stats = ReadingStatsStore.shared
    @ObservedObject private var highlight = ReaderHighlightStore.shared
    @Environment(\.appTheme) private var appTheme
    @AppStorage(WebDAVConfig.autoKey) private var autoBackup = false
    @AppStorage(AppLock.key) private var appLockOn = false
    @ObservedObject private var reminders = ReadingReminderStore.shared
    @ObservedObject private var trash = BookTrash.shared

    @State private var storage = 0

    var body: some View {
        NavigationStack { ThemePageContainer(scope: .settings) {
            ScrollView(showsIndicators: false) {
                // 参照 主流阅读软件「我的」：顶部概览卡 + 按用途分组，每项一条独立玻璃长条，名称直白
                VStack(alignment: .leading, spacing: 24) {
                    Text("我的")
                        .font(.themed(.largeTitle).bold())
                        .padding(.top, 12)
                        .padding(.bottom, -10)
                    section("阅读") {
                        linkRow("阅读设置", icon: "book", value: nil) {
                            ReadingSettingsHub(settings: settings)
                        }
                        linkRow("听书设置", icon: "headphones", value: nil) {
                            ReadAloudSettingsView(speech: ReadAloudController.shared)
                        }
                        linkRow("界面外观", icon: "paintpalette", value: appTheme.displayName) {
                            AppearanceSettingsView()
                        }
                        linkRow("阅读提醒", icon: "bell", value: reminders.summary) {
                            ReadingRemindersView()
                        }
                    }
                    section("文字规则") {
                        linkRow("替换净化", icon: "text.badge.checkmark",
                                value: rules.isEnabled ? "\(rules.rules.filter(\.isEnabled).count) 条启用" : "已关闭") {
                            ReplaceRulesView(bookTitle: nil)
                        }
                        linkRow("正则高亮", icon: "highlighter", value: highlight.enabled ? "已开启" : "已关闭") {
                            ReaderHighlightSettingsPage(settings: settings, systemDark: colorScheme == .dark).themePage(.settings)
                        }
                        linkRow("TXT 目录识别", icon: "list.bullet.indent",
                                value: "\(tocRules.enabledCount) 条启用") {
                            TOCRulesView()
                        }
                    }
                    section("数据") {
                        linkRow("阅读记录", icon: "clock.arrow.circlepath",
                                value: ReadingStatsStore.format(stats.totalSeconds)) { ReadRecordsView() }
                        linkRow("Wi-Fi 传书", icon: "wifi", value: nil) { WiFiTransferView() }
                        linkRow("备份与恢复", icon: "externaldrive.badge.icloud", value: autoBackup ? "每天自动" : nil) { BackupView() }
                        linkRow("回收站", icon: "trash", value: trash.entries.isEmpty ? nil : "\(trash.entries.count) 本") { TrashView() }
                        linkRow("存储与缓存", icon: "internaldrive",
                                value: ByteCountFormatter.string(fromByteCount: Int64(storage), countStyle: .file)) { CacheManagerView() }
                    }
                    section("其他") {
                        linkRow("隐私锁与私密书架", icon: "lock", value: appLockOn ? "已开启" : nil) { AppLockSettingsView() }
                        linkRow("通用设置", icon: "gearshape", value: nil) { OtherSettingsView() }
                        linkRow("关于枕简", icon: "info.circle", value: AboutView.version) { AboutView() }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 100)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .toolbar(.hidden, for: .navigationBar)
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

/// 「我的」行图标：整枚图标用主题强调色（见 AppTheme.swift 的 themeIcon）。
/// 以前用 palette 双色（墨色 + 点缀色）：只有带第二层的符号（如 info.circle、externaldrive.badge.icloud）
/// 会染上强调色，单层符号（book、bell、wifi、lock、gearshape…）整枚是墨色，看起来一半跟随主题一半不跟随；
/// 经典主题的点缀色还写死成暖棕。现在每个图标都一样跟随主题。
struct MineRowIcon: View {
    let systemName: String

    var body: some View {
        if systemName == "textformat.size" {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text("A").font(.system(size: 24, weight: .light))
                Text("A").font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(.tint)
        } else {
            Image(systemName: systemName)
                .font(.system(size: 20, weight: .regular))
                .themeIcon()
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
            .shadow(color: Color(red: 0.30, green: 0.22, blue: 0.62).opacity(0.3), radius: size * 0.12, y: size * 0.06)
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
                    Text("枕简").font(.themed(.title).bold())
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
                    PrivacyView()
                } label: {
                    HStack {
                        Text("隐私说明")
                        Spacer()
                        Image(systemName: "chevron.right").font(.themed(.footnote).weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(16)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .glassPanel(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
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
                .themeIcon()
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
                Text("枕简的代码为原创实现。感谢所有开源阅读项目的启发。")
            }
        }.glassListRow() }
        .scrollContentBackground(.hidden)
        .themePage(.settings)
        .navigationTitle("开源许可")
        .navigationBarTitleDisplayMode(.inline)
    }
}


/// 「我的 › 阅读设置」：把原来的「字体与排版」「翻页与显示」合成一页，按用途分组，每项一句话说明
struct ReadingSettingsHub: View {
    @ObservedObject var settings: ReaderSettings
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var titleStore = ChapterTitleLibrary.shared
    @ObservedObject private var tapZones = TapZoneStore.shared
    @AppStorage(ReaderOrientation.key) private var orientationRaw = 0
    @AppStorage(ReaderMenuAutoHide.key) private var menuAutoHide = false
    @State private var confirmsReset = false

    private var dark: Bool { colorScheme == .dark }

    var body: some View {
        MinePage(title: "阅读设置") {
            MinePageSection(title: "正文") {
                row("文字与排版", "字号、字体、行距、段距、边距、缩进", icon: "textformat.size") {
                    ReaderSettingsSheet(settings: settings, isEPUB: true, systemDark: dark, focus: .typography, embedded: true)
                }
                row("字体管理", "导入、删除自己的字体", icon: "character.textbox") {
                    FontManagerView(settings: settings)
                }
                row("标题样式", titleStore.summary(), icon: "textformat") {
                    ChapterTitleHomePage(settings: settings, systemDark: dark)
                }
                row("背景与配色", "阅读背景、文字颜色、浅色和深色主题", icon: "circle.lefthalf.filled") {
                    ReaderSettingsSheet(settings: settings, isEPUB: true, systemDark: dark, focus: .readerTheme, embedded: true)
                }
            }
            MinePageSection(title: "翻页与显示") {
                row("翻页方式", (settings.pageTurn.name == "无" ? "无动画" : settings.pageTurn.name) + (settings.verticalText ? " · 竖排" : ""), icon: "book.pages") {
                    ReaderSettingsSheet(settings: settings, isEPUB: true, systemDark: dark, focus: .pageTurn, embedded: true)
                }
                row("页眉页脚", "书名、章节、时间、电量、进度的位置与边距", icon: "rectangle.topthird.inset.filled") {
                    ReaderTipSettingsPage(settings: settings, systemDark: dark).themePage(.settings)
                }
                row("点击区域", tapZones.isDefault ? "左侧上一页、中间菜单、右侧下一页" : "已自定义", icon: "square.grid.3x3") {
                    TapZoneSettingsPage().themePage(.settings)
                }
                if UIDevice.current.userInterfaceIdiom == .phone {
                    PopoverPickerRow(title: "屏幕方向",
                                     options: ReaderOrientation.allCases.map { (value: $0.rawValue, title: $0.title) },
                                     selection: $orientationRaw, minHeight: 50)
                }
                Toggle("阅读时屏幕常亮", isOn: $settings.keepScreenOn)
                Toggle("菜单 5 秒不操作自动隐藏", isOn: $menuAutoHide)
            }
            MinePageSection(title: "文字处理", footer: "替换净化、正则高亮在「我的 › 文字规则」里。") {
                PopoverPickerRow(title: "繁简转换",
                                 options: ChineseConversion.allCases.map { (value: $0, title: $0.title) },
                                 selection: $settings.chineseConversion, minHeight: 50)
            }
            MinePageSection(title: nil) {
                Button("恢复默认排版", role: .destructive) { confirmsReset = true }
                    .frame(maxWidth: .infinity)
            }
        }
        .hidesRootTabBar()
        .confirmationDialog("恢复默认排版？", isPresented: $confirmsReset, titleVisibility: .visible) {
            Button("恢复默认", role: .destructive) { settings.resetTypography() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("字号、行距、段距、字距、缩进、边距、加粗和标题样式回到默认值，主题和页眉页脚不变。")
        }
    }

    private func row<Destination: View>(_ title: String, _ detail: String, icon: String,
                                        @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink {
            destination().hidesRootTabBar()
        } label: {
            HStack(spacing: 14) {
                MineRowIcon(systemName: icon).frame(width: 26, height: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
