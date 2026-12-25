import SwiftUI
import SwiftData

/// 系列页（v0.62.0）：各卷按卷序排列，可以拖动排序、移出系列；顶部继续阅读当前卷；改名、换封面、解散
struct SeriesDetailView: View {
    let seriesID: UUID
    @Query private var books: [Book]
    @ObservedObject private var store = ShelfStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var appTheme
    @State private var detailBook: Book?
    @State private var renaming = false
    @State private var nameDraft = ""
    @State private var confirmDissolve = false
    @State private var reordering = false

    private var series: ShelfStore.Series? { store.seriesInfo(seriesID) }
    private var volumes: [Book] { store.volumes(of: seriesID, in: books) }

    var body: some View {
        Group {
            if let series, !volumes.isEmpty {
                content(series, volumes: volumes)
            } else {
                ContentUnavailableView("系列已解散", systemImage: "square.stack",
                                       description: Text("书都还在书架上。"))
            }
        }
        .themePage(.shelf)
        .navigationTitle(series?.name ?? "系列")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $detailBook) { book in
            BookDetailView(book: book).hidesRootTabBar()
        }
        .toolbar {
            if let series {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            withAnimation { reordering.toggle() }
                        } label: {
                            Label(reordering ? "完成排序" : "调整卷序", systemImage: "arrow.up.arrow.down")
                        }
                        Button {
                            nameDraft = series.name
                            renaming = true
                        } label: { Label("重命名", systemImage: "pencil") }
                        Menu {
                            Button {
                                store.setSeriesCover(seriesID, book: nil)
                            } label: {
                                if series.coverBookID == nil {
                                    Label("跟随当前在读的一卷", systemImage: "checkmark")
                                } else {
                                    Text("跟随当前在读的一卷")
                                }
                            }
                            ForEach(volumes) { book in
                                Button {
                                    store.setSeriesCover(seriesID, book: book.id)
                                } label: {
                                    if series.coverBookID == book.id {
                                        Label(book.title, systemImage: "checkmark")
                                    } else {
                                        Text(book.title)
                                    }
                                }
                            }
                        } label: { Label("系列封面", systemImage: "photo.on.rectangle") }
                        Divider()
                        Button(role: .destructive) {
                            confirmDissolve = true
                        } label: { Label("解散系列", systemImage: "rectangle.stack.badge.minus") }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("更多")
                }
            }
        }
        // 移出卷后系列只剩一本、自动解散了：回到书架
        .onChange(of: series == nil) { _, gone in
            if gone { dismiss() }
        }
        .alert("重命名系列", isPresented: $renaming) {
            TextField("系列名称", text: $nameDraft)
            Button("取消", role: .cancel) {}
            Button("保存") { store.renameSeries(seriesID, to: nameDraft) }
        }
        .confirmationDialog("解散这个系列？", isPresented: $confirmDissolve, titleVisibility: .visible) {
            Button("解散", role: .destructive) {
                // 解散后 series 变成 nil，下面的 onChange 会回到书架
                store.dissolveSeries(seriesID)
            }
        } message: {
            Text("只拆开系列，每本书都还在书架上。")
        }
    }

    private func content(_ series: ShelfStore.Series, volumes: [Book]) -> some View {
        let item = ShelfSeriesItem(series: series, volumes: volumes, matching: volumes)
        let current = item.current
        let pace = ReadingPace.charsPerMinute(books: books)
        return List {
            Section {
                VStack(spacing: 12) {
                    StackedCover(book: item.coverBook, count: volumes.count)
                        .frame(width: 128, height: 172)
                    Text(series.name)
                        .font(.themed(.title3).weight(.bold))
                        .multilineTextAlignment(.center)
                    Text("\(volumes.count) 本 · \(SeriesProgressLabel.text(item))")
                        .font(.themed(.subheadline))
                        .foregroundStyle(.secondary)
                    Button {
                        open(current, slot: "series")
                    } label: {
                        Label(current.lastReadAt == nil ? "开始阅读《\(current.title)》" : "继续阅读《\(current.title)》",
                              systemImage: "book.fill")
                            .font(.themed(.headline))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .glassProminentButtonStyle()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            Section {
                ForEach(Array(volumes.enumerated()), id: \.element.id) { index, book in
                    volumeRow(book, index: index, isCurrent: book.id == current.id, pace: pace)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button {
                                withAnimation { store.removeFromSeries([book.id]) }
                            } label: { Label("移出系列", systemImage: "rectangle.stack.badge.minus") }
                            .tint(.orange)
                            Button {
                                detailBook = book
                            } label: { Label("详情", systemImage: "info.circle") }
                            .tint(.gray)
                        }
                }
                .onMove { offsets, destination in
                    var ids = volumes.map(\.id)
                    ids.move(fromOffsets: offsets, toOffset: destination)
                    store.reorderVolumes(seriesID, ordered: ids)
                }
            } header: {
                Text(reordering ? "拖动右侧把手调整卷序" : "左滑一卷可以移出系列或看详情")
                    .textCase(nil)
            }
            .glassListRow()
        }
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(reordering ? .active : .inactive))
    }

    private func volumeRow(_ book: Book, index: Int, isCurrent: Bool, pace: Double) -> some View {
        HStack(spacing: 12) {
            BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
                .frame(width: 44, height: 62)
                .bookTransitionSource(book.id, slot: "series")
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("第 \(index + 1) 卷")
                        .font(.themed(.caption).weight(.semibold))
                        .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    if isCurrent {
                        Text("当前").font(.themed(.caption2)).foregroundStyle(.tint)
                    }
                }
                Text(book.title).font(.themed(.body)).lineLimit(1)
                Text([book.progressLabel, ReadingPace.remaining(for: book, charsPerMinute: pace)].compactMap { $0 }.joined(separator: " · "))
                    .font(.themed(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            guard !reordering else { return }
            open(book, slot: "series")
        }
    }

    private func open(_ book: Book, slot: String) {
        AppRouter.shared.open(book, paperColor: ReaderSettings.shared.paperColor(for: colorScheme), slot: slot)
    }
}
