import SwiftUI
import SwiftData

/// 局域网传书页：显示地址，电脑浏览器打开即可上传；离开页面自动关闭服务
struct WiFiTransferView: View {
    @Environment(\.modelContext) private var context
    @ObservedObject private var server = WiFiTransferServer.shared

    var body: some View {
        List { Group {
            Section {
                VStack(spacing: 14) {
                    Image(systemName: "wifi")
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(server.isRunning ? Color.accentColor : Color.secondary)
                    if let address = server.address {
                        Text("在电脑浏览器打开").font(.themed(.subheadline)).foregroundStyle(.secondary)
                        Text(address)
                            .font(.system(.title2, design: .monospaced).weight(.semibold))
                            .textSelection(.enabled)
                            .multilineTextAlignment(.center)
                        Button {
                            UIPasteboard.general.string = address
                        } label: {
                            Label("复制地址", systemImage: "doc.on.doc").font(.themed(.subheadline))
                        }
                        .buttonStyle(.bordered)
                    } else {
                        Text("没有连接 Wi-Fi").font(.themed(.headline))
                        Text("请让手机和电脑连接同一个 Wi-Fi 后再打开这一页。")
                            .font(.themed(.subheadline))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            } footer: {
                Text("手机和电脑需在同一个 Wi-Fi 下。传书期间请停留在这一页，屏幕会保持常亮；离开后服务自动关闭。")
            }
            if !server.received.isEmpty {
                Section("已导入 \(server.received.count) 本") {
                    ForEach(Array(server.received.enumerated()), id: \.offset) { _, name in
                        Label(name, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                }
            }
            if !server.failures.isEmpty {
                Section("导入失败") {
                    ForEach(Array(server.failures.enumerated()), id: \.offset) { _, text in
                        Text(text).font(.themed(.footnote)).foregroundStyle(.red)
                    }
                }
            }
        }.listRowBackground(GlassListRowBackground()) }
        .scrollContentBackground(.hidden)
        .themePage(.settings)
        .navigationTitle("局域网传书")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            server.start(context: context)
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            server.stop()
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }
}
