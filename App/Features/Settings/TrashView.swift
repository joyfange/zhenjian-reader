import SwiftUI
import SwiftData

/// 我的 › 回收站（v0.62.0）：删除的书保留 30 天，可以恢复（书签、笔记一起回来）或彻底删除
struct TrashView: View {
    @ObservedObject private var trash = BookTrash.shared
    @Environment(\.modelContext) private var context
    @State private var pendingPurge: BookTrash.Entry?
    @State private var confirmEmpty = false
    @State private var totalSize = 0
    @ObservedObject private var privacy = PrivateShelf.shared
    @ObservedObject private var shelfStore = ShelfStore.shared

    /// 私密书架锁着时，回收站里的私密书先不列出来（v0.63.0）；「全部恢复」「清空」也只动列出来的这些
    private var shown: [BookTrash.Entry] {
        guard privacy.hiding else { return trash.entries }
        return trash.entries.filter { !shelfStore.isPrivate($0.id) }
    }

    private var hiddenCount: Int { trash.entries.count - shown.count }

    private var listFooter: String {
        var text = "删除的书在这里保留 \(BookTrash.retentionDays) 天，书籍文件、书签和笔记都还在；过期后打开 App 时彻底删除。"
        if hiddenCount > 0 { text += "另有 \(hiddenCount) 本私密书，在书架解锁私密书后显示。" }
        return text
    }

    var body: some View {
        let entries = shown
        return MinePage(title: "回收站") {
            if entries.isEmpty {
                MinePageSection(title: nil) {
                    VStack(spacing: 8) {
                        Image(systemName: "trash").font(.system(size: 30)).foregroundStyle(.secondary)
                        Text("回收站是空的").font(.themed(.subheadline)).foregroundStyle(.secondary)
                        if hiddenCount > 0 {
                            Text("另有 \(hiddenCount) 本私密书，在书架解锁私密书后显示。")
                                .font(.themed(.caption)).foregroundStyle(.tertiary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                }
            } else {
                MinePageSection(title: "\(entries.count) 本书 · \(ByteCountFormatter.string(fromByteCount: Int64(totalSize), countStyle: .file))",
                                footer: listFooter) {
                    ForEach(entries) { entry in
                        row(entry)
                    }
                }
                MinePageSection(title: nil) {
                    Button {
                        for entry in shown { trash.restore(entry, context: context) }
                        refreshSize()
                    } label: {
                        HStack {
                            Text("全部恢复").foregroundStyle(.tint)
                            Spacer()
                        }
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    MinePageDivider()
                    Button(role: .destructive) {
                        confirmEmpty = true
                    } label: {
                        HStack {
                            Text("清空回收站").foregroundStyle(.red)
                            Spacer()
                        }
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .confirmationDialog("彻底删除《\(pendingPurge?.book.title ?? "")》？",
                            isPresented: Binding(get: { pendingPurge != nil }, set: { if !$0 { pendingPurge = nil } }),
                            titleVisibility: .visible) {
            Button("彻底删除", role: .destructive) {
                if let entry = pendingPurge { trash.purge(entry) }
                pendingPurge = nil
                refreshSize()
            }
            Button("取消", role: .cancel) { pendingPurge = nil }
        } message: {
            Text("书籍文件、书签和笔记都会删除，无法恢复。")
        }
        .confirmationDialog("清空回收站？", isPresented: $confirmEmpty, titleVisibility: .visible) {
            Button("彻底删除 \(shown.count) 本书", role: .destructive) {
                for entry in shown { trash.purge(entry) }
                refreshSize()
            }
        } message: {
            Text("书籍文件、书签和笔记都会删除，无法恢复。")
        }
        .task { refreshSize() }
        .onChange(of: privacy.hiding) { _, _ in refreshSize() }
    }

    private func row(_ entry: BookTrash.Entry) -> some View {
        let notes = entry.annotations.count
        let days = trash.daysLeft(entry)
        return HStack(spacing: 12) {
            BookCoverView(title: entry.book.title, author: entry.book.author, coverPath: entry.book.coverPath)
                .frame(width: 40, height: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.book.title).font(.themed(.body)).lineLimit(1)
                Text((days <= 0 ? "下次打开时彻底删除" : "\(days) 天后彻底删除") + (notes > 0 ? " · \(notes) 条书签和笔记" : ""))
                    .font(.themed(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button("恢复") {
                trash.restore(entry, context: context)
                refreshSize()
            }
            .font(.themed(.subheadline).weight(.semibold))
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .frame(minWidth: 44, minHeight: 44)
            Button {
                pendingPurge = entry
            } label: {
                Image(systemName: "trash").foregroundStyle(.red)
                    .frame(width: 36, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("彻底删除")
        }
        .padding(.vertical, 8)
    }

    private func refreshSize() {
        let ids = shown.map(\.id)
        Task {
            totalSize = await Task.detached { ids.reduce(0) { $0 + BookStorage.size(of: $1) } }.value
        }
    }
}
