import SwiftUI
import SwiftData

/// 缓存管理（参照 主流阅读软件「缓存管理」，只保留本地阅读用得到的部分）：
/// 听书音频缓存、网络缓存、临时文件、已删除书籍留下的文件、已删除书籍的阅读记录，可分项清除或一键清理。
struct CacheManagerView: View {
    @Query private var books: [Book]
    @ObservedObject private var stats = ReadingStatsStore.shared
    @State private var sizes = CacheSizes()
    @State private var loaded = false
    @State private var working = false
    @State private var message: String?
    @State private var confirmAll = false
    @State private var booksSize = 0

    struct CacheSizes {
        var tts = 0
        var network = 0
        var temporary = 0
        var orphanFiles = 0
        var orphanCount = 0
        var total: Int { tts + network + temporary + orphanFiles }
    }

    /// 书架上的书和回收站里的书（v0.62.0：回收站里的书文件还要留着恢复，不算残留）
    private var bookIDs: Set<String> { Set(books.map(\.id.uuidString)).union(BookTrash.shared.ids.map(\.uuidString)) }

    private var orphanRecords: [UUID] {
        let ids = Set(books.map(\.id)).union(BookTrash.shared.ids)
        return stats.bookRecords().keys.filter { !ids.contains($0) }
    }

    var body: some View {
        MinePage(title: "存储与缓存") {
            MinePageSection(title: nil) {
                VStack(spacing: 6) {
                    Text(loaded ? format(sizes.total) : "正在统计…")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text("可以清理的缓存").font(.themed(.caption)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 90)
            }
            MinePageSection(title: "书籍", footer: "删除书籍请到书架长按封面。") {
                NavigationLink {
                    StorageView()
                } label: {
                    HStack {
                        Text("书籍占用")
                        Spacer()
                        Text(loaded ? format(booksSize) : "…").foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 54)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            MinePageSection(title: "缓存", footer: "清除缓存不会删除书籍、笔记、进度和设置。听书音频清除后，再听同一段会重新下载。") {
                cacheRow("听书音频", detail: "在线语音朗读过的段落", size: sizes.tts) { clear(.tts) }
                MinePageDivider()
                cacheRow("网络缓存", detail: "在线语音等网络请求的缓存", size: sizes.network) { clear(.network) }
                MinePageDivider()
                cacheRow("临时文件", detail: "导入、导出、备份时留下的中间文件", size: sizes.temporary) { clear(.temporary) }
            }
            MinePageSection(title: "残留数据", footer: "书架上已经没有的书留下的文件和阅读记录；正在导入书时请勿清理。") {
                cacheRow("无用书籍文件", detail: sizes.orphanCount > 0 ? "\(sizes.orphanCount) 个文件" : "没有残留",
                         size: sizes.orphanFiles) { clear(.orphanFiles) }
                MinePageDivider()
                let records = orphanRecords.count
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("已删除书籍的阅读记录")
                        Text(records > 0 ? "\(records) 本书" : "没有残留").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("清除") { clear(.records) }
                        .buttonStyle(.borderless)
                        .disabled(records == 0 || working)
                }
                .frame(minHeight: 54)
            }
            MinePageSection(title: nil) {
                Button(role: .destructive) { confirmAll = true } label: {
                    Text("一键清理全部")
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.red)
                .disabled(working || (sizes.total == 0 && orphanRecords.isEmpty))
            }
        }
        .hidesRootTabBar()
        .task { await reload() }
        .confirmationDialog("清理全部缓存与残留数据？", isPresented: $confirmAll, titleVisibility: .visible) {
            Button("清理", role: .destructive) { clear(.all) }
        } message: {
            Text("书籍、笔记、进度和设置都会保留。")
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        }
    }

    private func cacheRow(_ title: String, detail: String, size: Int, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(loaded ? format(size) : "…")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
            Button("清除", action: action)
                .buttonStyle(.borderless)
                .disabled(!loaded || size == 0 || working)
        }
        .frame(minHeight: 54)
    }

    private func format(_ bytes: Int) -> String {
        bytes == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    // MARK: 统计

    private func reload() async {
        let ids = bookIDs
        let network = URLCache.shared.currentDiskUsage
        let result = await Task.detached(priority: .userInitiated) { () -> CacheSizes in
            var value = CacheSizes()
            value.tts = Self.folderSize(Self.ttsDirectory)
            value.temporary = Self.folderSize(FileManager.default.temporaryDirectory)
            let orphans = Self.orphanItems(keeping: ids)
            value.orphanCount = orphans.count
            value.orphanFiles = orphans.reduce(0) { $0 + Self.itemSize($1) }
            return value
        }.value
        sizes = result
        sizes.network = network
        booksSize = await Task.detached { BookStorage.totalSize() }.value
        loaded = true
    }

    nonisolated private static var ttsDirectory: URL {
        URL.cachesDirectory.appending(path: "TTSAudio", directoryHint: .isDirectory)
    }

    nonisolated private static func itemSize(_ url: URL) -> Int {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return 0 }
        if isDirectory.boolValue { return folderSize(url) }
        return (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }

    nonisolated private static func folderSize(_ url: URL) -> Int {
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total = 0
        for case let item as URL in enumerator {
            total += (try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return total
    }

    /// Books 目录里的文件都以书的 UUID 开头（正文 .txt、目录 .toc.json、内容文件夹、自定义封面）；
    /// 开头的 UUID 不在书架上的就是删除书后残留的
    nonisolated private static func orphanItems(keeping ids: Set<String>) -> [URL] {
        let directory = BookStorage.booksDirectory
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.compactMap { name in
            guard name.count >= 36 else { return nil }
            let prefix = String(name.prefix(36))
            guard UUID(uuidString: prefix) != nil, !ids.contains(prefix) else { return nil }
            return directory.appending(path: name)
        }
    }

    // MARK: 清除

    private enum Target { case tts, network, temporary, orphanFiles, records, all }

    private func clear(_ target: Target) {
        guard !working else { return }
        working = true
        let before = sizes.total
        let ids = bookIDs
        let records = orphanRecords
        if target == .network || target == .all { URLCache.shared.removeAllCachedResponses() }
        if target == .records || target == .all { for id in records { stats.forget(id) } }
        Task {
            await Task.detached(priority: .userInitiated) {
                let manager = FileManager.default
                if target == .tts || target == .all {
                    for url in (try? manager.contentsOfDirectory(at: Self.ttsDirectory, includingPropertiesForKeys: nil)) ?? [] {
                        try? manager.removeItem(at: url)
                    }
                }
                if target == .temporary || target == .all {
                    for url in (try? manager.contentsOfDirectory(at: manager.temporaryDirectory, includingPropertiesForKeys: nil)) ?? [] {
                        try? manager.removeItem(at: url)
                    }
                }
                if target == .orphanFiles || target == .all {
                    for url in Self.orphanItems(keeping: ids) { try? manager.removeItem(at: url) }
                }
            }.value
            await reload()
            working = false
            if target == .records {
                message = "已清除 \(records.count) 本书的阅读记录"
            } else {
                let freed = max(before - sizes.total, 0)
                message = freed > 0 ? "已清理 \(format(freed))" : "已清理"
            }
        }
    }
}
