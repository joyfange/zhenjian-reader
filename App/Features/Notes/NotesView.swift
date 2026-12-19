import SwiftUI
import SwiftData

/// 笔记：所有书的划线、笔记、书签，按书分组；点一条回到原文；可导出 Markdown
struct NotesView: View {
    @EnvironmentObject private var settings: ReaderSettings
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    @Query(sort: [SortDescriptor(\Annotation.createdAt, order: .reverse)]) private var annotations: [Annotation]
    @Query private var books: [Book]

    private enum Filter: String, CaseIterable, Identifiable {
        case all = "全部", notes = "划线笔记", bookmarks = "书签"
        var id: String { rawValue }
    }

    @State private var filter: Filter = .all
    @State private var keyword = ""
    @State private var isSelecting = false
    @State private var selection = Set<UUID>()
    @State private var confirmDelete = false
    @State private var shareText: String?

    private var bookMap: [UUID: Book] {
        Dictionary(books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var shown: [Annotation] {
        annotations.filter { annotation in
            guard bookMap[annotation.bookID] != nil else { return false }
            switch filter {
            case .all: break
            case .notes: if annotation.isBookmark { return false }
            case .bookmarks: if !annotation.isBookmark { return false }
            }
            guard !keyword.isEmpty else { return true }
            return annotation.text.localizedCaseInsensitiveContains(keyword)
                || annotation.note.localizedCaseInsensitiveContains(keyword)
                || annotation.chapterTitle.localizedCaseInsensitiveContains(keyword)
        }
    }

    /// 按书分组，组的顺序按最近一条的时间
    private var groups: [(book: Book, items: [Annotation])] {
        var order: [UUID] = []
        var grouped: [UUID: [Annotation]] = [:]
        for annotation in shown {
            if grouped[annotation.bookID] == nil { order.append(annotation.bookID) }
            grouped[annotation.bookID, default: []].append(annotation)
        }
        return order.compactMap { id in bookMap[id].map { ($0, grouped[id] ?? []) } }
    }

    var body: some View {
        NavigationStack { ThemePageContainer(scope: .notes) {
            Group {
                if annotations.isEmpty {
                    ContentUnavailableView {
                        Label("还没有笔记", systemImage: "highlighter")
                    } description: {
                        Text("阅读时长按文字可以划线、写笔记，点上方书签按钮可以加书签，都会汇总在这里。")
                    }
                } else {
                    list
                }
            }
            .navigationTitle("笔记")
            .toolbar {
                if !annotations.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        SelectModeButton(isSelecting: $isSelecting) { selection.removeAll() }
                    }
                    if !isSelecting {
                        ToolbarItem(placement: .topBarTrailing) {
                            ShareLink(item: markdown(), preview: SharePreview("枕间阅读笔记")) {
                                Image(systemName: "square.and.arrow.up")
                            }
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if isSelecting {
                    BatchSelectionBar(selection: $selection, all: shown.map(\.id), unit: "条", hint: "点笔记或书签选择", actions: [
                        BatchAction(title: "复制", icon: "doc.on.doc") {
                            UIPasteboard.general.string = markdown(only: selection)
                        },
                        BatchAction(title: "导出", icon: "square.and.arrow.up") {
                            shareText = markdown(only: selection)
                        },
                        BatchAction(title: "删除", icon: "trash", destructive: true) { confirmDelete = true }
                    ])
                    .padding(.bottom, 64)
                }
            }
            .confirmationDialog("删除选中的 \(selection.intersection(Set(shown.map(\.id))).count) 条？", isPresented: $confirmDelete,
                                titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    for annotation in annotations where selection.contains(annotation.id) { context.delete(annotation) }
                    try? context.save()
                    selection.removeAll()
                    if annotations.isEmpty { isSelecting = false }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("删除后无法恢复。")
            }
            .sheet(isPresented: Binding(get: { shareText != nil }, set: { if !$0 { shareText = nil } })) {
                if let shareText { ActivitySheet(items: [shareText]) }
            }
        } }
    }

    private var list: some View {
        List {
            Section {
                GlassSegmented(options: Filter.allCases.map { (value: $0, title: $0.rawValue) }, selection: $filter)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }
            if groups.isEmpty {
                Text(keyword.isEmpty ? "这个分类里还没有内容" : "没有找到相关的笔记")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
            ForEach(groups, id: \.book.id) { group in
                Section {
                    ForEach(group.items) { annotation in
                        SelectableRow(id: annotation.id, isSelecting: isSelecting, selection: $selection) {
                            Button {
                                AppRouter.shared.open(group.book, paperColor: settings.paperColor(for: colorScheme),
                                                      jump: .annotation(annotation.id), fromCover: false)
                            } label: {
                                AnnotationRow(annotation: annotation)
                            }
                            .buttonStyle(.plain)
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                context.delete(annotation)
                                try? context.save()
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                        .glassListRow()
                    }
                } header: {
                    HStack(spacing: 10) {
                        BookCoverView(title: group.book.title, author: group.book.author, coverPath: group.book.coverPath)
                            .frame(width: 26, height: 36)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(group.book.title).font(.themed(.subheadline).weight(.semibold)).foregroundStyle(.primary)
                            Text("\(group.items.count) 条").font(.themed(.caption2)).foregroundStyle(.secondary)
                        }
                    }
                    .textCase(nil)
                    .padding(.vertical, 4)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .searchable(text: $keyword, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "搜索笔记")
    }

    /// 导出成 Markdown：每本书一节，划线用引用，笔记跟在后面
    private func markdown(only ids: Set<UUID>? = nil) -> String {
        var lines = ["# 枕间阅读笔记", ""]
        for whole in groups {
            let group = (book: whole.book, items: ids.map { set in whole.items.filter { set.contains($0.id) } } ?? whole.items)
            if group.items.isEmpty { continue }
            lines.append("## 《\(group.book.title)》" + (group.book.author.isEmpty ? "" : " \(group.book.author)"))
            lines.append("")
            var chapter = ""
            for annotation in group.items.sorted(by: { ($0.chapterIndex, $0.offset) < ($1.chapterIndex, $1.offset) }) {
                if annotation.chapterTitle != chapter {
                    chapter = annotation.chapterTitle
                    lines.append("### \(chapter)")
                    lines.append("")
                }
                let text = annotation.text.replacingOccurrences(of: "\n", with: " ")
                lines.append(annotation.isBookmark ? "- 🔖 \(text)" : "> \(text)")
                if !annotation.note.isEmpty {
                    lines.append("")
                    lines.append(annotation.note)
                }
                lines.append("")
            }
        }
        return lines.joined(separator: "\n")
    }
}
