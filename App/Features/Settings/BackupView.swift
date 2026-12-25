import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// 备份与恢复：导出到文件 / 从文件恢复；WebDAV（坚果云、群晖、NAS 等）备份与恢复、每天自动备份
struct BackupView: View {
    @Environment(\.modelContext) private var context

    @State private var config = WebDAVConfig.load()
    @AppStorage(WebDAVConfig.autoKey) private var autoBackup = false
    @State private var busy: String?
    @State private var message: String?
    @State private var shareURL: URL?
    @State private var remoteFiles: [String] = []
    @State private var showRemote = false
    @State private var confirmRestore: URL?

    private var lastBackupText: String {
        let last = UserDefaults.standard.double(forKey: WebDAVConfig.lastKey)
        guard last > 0 else { return "还没有自动备份过" }
        return "上次自动备份：" + Date(timeIntervalSince1970: last).formatted(date: .abbreviated, time: .shortened)
    }

    var body: some View {
        List { Group {
            Section {
                Button { exportToFile() } label: { Label("导出备份文件", systemImage: "square.and.arrow.up") }
                Button { pickFile() } label: { Label("从备份文件恢复", systemImage: "square.and.arrow.down") }
            } header: {
                Text("本机")
            } footer: {
                Text("备份包含全部书籍、封面、字体、书签笔记、阅读进度、替换规则、阅读统计和设置。恢复时同一本书会被覆盖，其他书保留。")
            }

            Section {
                TextField("地址，例如 https://dav.jianguoyun.com/dav/", text: $config.url)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("账号", text: $config.user)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("密码（坚果云请用应用密码）", text: $config.password)
                Button("保存并测试连接") { testConnection() }
                    .disabled(config.url.isEmpty || config.user.isEmpty || config.password.isEmpty)
            } header: {
                Text("WebDAV")
            } footer: {
                Text("备份放在服务器的 zhenjian 文件夹里，最多保留最近 10 份。")
            }

            Section {
                Button { backupToWebDAV() } label: { Label("立即备份到 WebDAV", systemImage: "icloud.and.arrow.up") }
                Button { loadRemote() } label: { Label("从 WebDAV 恢复", systemImage: "icloud.and.arrow.down") }
                Toggle("每天自动备份", isOn: $autoBackup)
            } footer: {
                Text(autoBackup ? lastBackupText + "。打开 App 时，距上次超过一天会自动备份。" : "打开后，每天第一次打开 App 时自动备份。")
            }
            .disabled(!config.isComplete)
        }.glassListRow() }
        .scrollContentBackground(.hidden)
        .themePage(.settings)
        .navigationTitle("备份与恢复")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy != nil)
        .overlay {
            if let busy {
                ProgressView(busy)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 20)
                    .glassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
        }
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
            if let shareURL { ActivitySheet(items: [shareURL]) }
        }
        .sheet(isPresented: $showRemote) {
            NavigationStack {
                List { ForEach(remoteFiles, id: \.self) { name in
                    Button {
                        showRemote = false
                        restoreRemote(name)
                    } label: {
                        Text(displayName(name))
                    }
                }.glassListRow() }
.scrollContentBackground(.hidden)
                .overlay {
                    if remoteFiles.isEmpty { ContentUnavailableView("没有备份", systemImage: "icloud.slash") }
                }
                .navigationTitle("选择备份")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { Button("关闭") { showRemote = false } }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .confirmationDialog("用这份备份恢复？", isPresented: Binding(get: { confirmRestore != nil }, set: { if !$0 { confirmRestore = nil } }),
                            titleVisibility: .visible) {
            Button("恢复") {
                if let url = confirmRestore { restore(url) }
            }
            Button("取消", role: .cancel) { confirmRestore = nil }
        } message: {
            Text("备份里的书会覆盖现有的同一本书，进度和笔记以备份为准。WebDAV、在线语音等服务的地址和账号不会从备份恢复，保持本机的设置。")
        }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    /// zhenjian-backup-20261218-083000.zip → 2026-12-18 08:30
    private func displayName(_ name: String) -> String {
        let core = name.replacingOccurrences(of: "zhenjian-backup-", with: "").replacingOccurrences(of: ".zip", with: "")
        let parts = core.split(separator: "-")
        guard parts.count == 2, parts[0].count == 8, parts[1].count == 6 else { return name }
        let d = Array(parts[0]), t = Array(parts[1])
        return "\(String(d[0..<4]))-\(String(d[4..<6]))-\(String(d[6..<8])) \(String(t[0..<2])):\(String(t[2..<4]))"
    }

    private func run(_ title: String, _ work: @escaping () async throws -> String?) {
        busy = title
        Task { @MainActor in
            do {
                let result = try await work()
                busy = nil
                if let result { message = result }
            } catch {
                busy = nil
                message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func exportToFile() {
        withPrivateAuth {
            run("正在打包…") {
                shareURL = try await BackupManager.createBackup(context: context)
                return nil
            }
        }
    }

    /// v0.63.1（A2）：备份里有私密书时，导出（存文件、传 WebDAV）前先验证面容 ID / 设备密码
    private func withPrivateAuth(_ then: @escaping () -> Void) {
        guard BackupManager.needsPrivateAuth(context: context) else {
            then()
            return
        }
        PrivateShelf.verify(reason: "导出包含私密书的备份") { ok, error in
            if ok { then() } else if let error { message = error }
        }
    }

    private func pickFile() {
        DocumentPicker.shared.present(types: [.zip], allowsMultiple: false) { urls in
            guard let url = urls.first else { return }
            confirmRestore = url
        }
    }

    private func restore(_ url: URL) {
        confirmRestore = nil
        run("正在恢复…") {
            let count = try await BackupManager.restore(from: url, context: context)
            var text = "已恢复 \(count) 本书。部分阅读设置重新打开 App 后生效。"
            if let note = BackupManager.lastRestoreNote { text += "\n" + note }
            return text
        }
    }

    private func testConnection() {
        config.save()
        let client = WebDAVClient(config: config)
        run("正在连接…") {
            try await client.prepare()
            return "连接成功"
        }
    }

    private func backupToWebDAV() {
        config.save()
        let client = WebDAVClient(config: config)
        withPrivateAuth {
            run("正在备份…") {
                let file = try await BackupManager.createBackup(context: context)
                defer { try? FileManager.default.removeItem(at: file) }
                try await client.upload(file)
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: WebDAVConfig.lastKey)
                return "已备份到 WebDAV"
            }
        }
    }

    private func loadRemote() {
        config.save()
        let client = WebDAVClient(config: config)
        run("正在读取…") {
            remoteFiles = try await client.list()
            showRemote = true
            return nil
        }
    }

    private func restoreRemote(_ name: String) {
        let client = WebDAVClient(config: config)
        run("正在下载…") {
            let file = try await client.download(name)
            confirmRestore = file
            return nil
        }
    }
}
