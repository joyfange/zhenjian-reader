import SwiftUI
import SwiftData

/// 系列页（v0.63.0 改版，和书架同一套样子）：
/// · 紧凑头部：小封面 + 系列名 +「N 本 · 总进度 X%」+ 细进度条，下面整行「继续阅读第 N 卷」
/// · 各卷用和书架一样的网格（列数、间距、边距、封面比例），当前卷描边并标「当前」
/// · 点一卷翻书打开（和书架同一套翻书动画，封面位置当场换算）；长按一卷只弹菜单（详情 / 设为系列封面 / 移出系列），不开书
/// · 右上角菜单：调整卷序（网格换成可拖动的列表，点「完成」回到网格）、重命名、系列封面、解散系列
/// · 系列只剩一本时自动解散（ShelfStore 里的规则不变），页面回到书架
struct SeriesDetailView: View {
    let seriesID: UUID
    @Query private var allBooks: [Book]
    @ObservedObject private var store = ShelfStore.shared
    @ObservedObject private var privacy = PrivateShelf.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var appTheme
    @State private var detailBook: Book?
    @State private var renaming = false
    @State private var nameDraft = ""
    @State private var confirmDissolve = false
    @State private var reordering = false
    /// 长按弹出菜单的那一卷
    @State private var menuBookID: UUID?
    @State private var press = ShelfPressTracker()

    private var series: ShelfStore.Series? { store.seriesInfo(seriesID) }
    /// 看得见的卷（私密书架锁着时不含私密书）
    private var volumes: [Book] { store.volumes(of: seriesID, in: privacy.visible(allBooks)) }

    var body: some View {
        let shown = volumes
        return Group {
            if let series, !shown.isEmpty {
                if reordering {
                    reorderList(shown)
                } else {
                    grid(ShelfSeriesItem(series: series, volumes: shown, matching: shown))
                }
            } else {
                ContentUnavailableView("这个系列里没有书", systemImage: "square.stack",
                                       description: Text("系列已经解散，书都还在书架上。"))
            }
        }
        .themePage(.shelf)
        .navigationTitle(reordering ? "调整卷序" : "")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $detailBook) { book in
            BookDetailView(book: book).hidesRootTabBar()
        }
        .toolbar { toolbarContent }
        // 移出卷后系列只剩一本、自动解散了（或者私密书重新隐藏后这里一卷都看不到了）：回到书架
        .onChange(of: series == nil || shown.isEmpty) { _, gone in
            if gone { dismiss() }
        }
        .alert("重命名系列", isPresented: $renaming) {
            TextField("系列名称", text: $nameDraft)
            Button("取消", role: .cancel) {}
            Button("保存") { store.renameSeries(seriesID, to: nameDraft) }
        }
        .confirmationDialog("解散这个系列？", isPresented: $confirmDissolve, titleVisibility: .visible) {
            Button("解散", role: .destructive) {
                // 解散后 series 变成 nil，上面的 onChange 会回到书架
                store.dissolveSeries(seriesID)
            }
        } message: {
            Text("只拆开系列，每本书都还在书架上。")
        }
    }

    // MARK: 顶部按钮

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if reordering {
            ToolbarItem(placement: .topBarTrailing) {
                Button("完成") {
                    withAnimation(.easeInOut(duration: 0.2)) { reordering = false }
                }
                .fontWeight(.semibold)
            }
        } else if let series {
            ToolbarItem(placement: .topBarTrailing) {
                SeriesMenu(series: series, volumes: volumes,
                           onReorder: {
                               menuBookID = nil
                               withAnimation(.easeInOut(duration: 0.2)) { reordering = true }
                           },
                           onRename: {
                               nameDraft = series.name
                               renaming = true
                           },
                           onDissolve: { confirmDissolve = true })
            }
        }
    }

    // MARK: 网格

    private func grid(_ item: ShelfSeriesItem) -> some View {
        let current = item.current
        let currentIndex = item.volumes.firstIndex { $0.id == current.id } ?? 0
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SeriesHeader(item: item, currentIndex: currentIndex, totalWords: Self.totalWords(item.volumes)) {
                    open(current)
                }
                .padding(.horizontal, 16)
                LazyVGrid(columns: ShelfGridLayout.columns(appTheme), alignment: .leading, spacing: ShelfGridLayout.spacing) {
                    ForEach(Array(item.volumes.enumerated()), id: \.element.id) { index, book in
                        volumeItem(book, index: index, isCurrent: book.id == current.id, isCover: item.series.coverBookID == book.id)
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.top, 4)
            .padding(.bottom, 32)
        }
    }

    /// v0.63.1（B6）：头部不再写「还需 N 小时」，改成全系列共多少字（各卷字数相加；字数还没算出来时为 nil）
    @MainActor
    private static func totalWords(_ volumes: [Book]) -> String? {
        let total = volumes.reduce(0) { $0 + max($1.wordCount, 0) }
        guard total > 0 else { return nil }
        if total >= 10_000 {
            let wan = Double(total) / 10_000
            return wan >= 100 ? "共 \(Int(wan.rounded())) 万字" : String(format: "共 %.1f 万字", wan)
        }
        return "共 \(total) 字"
    }

    /// 一卷：轻点打开；长按在下方弹出菜单（不用 contextMenu：它会把封面放进系统预览层，翻书动画找不到封面位置）
    private func volumeItem(_ book: Book, index: Int, isCurrent: Bool, isCover: Bool) -> some View {
        let id = book.id
        return SeriesVolumeCell(book: book, index: index, isCurrent: isCurrent)
            .frame(maxWidth: ShelfGridLayout.coverMaxWidth(appTheme))
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { tap(book) }
            .onLongPressGesture(minimumDuration: 0.4, perform: {
                guard !reordering else { return }
                press.longPressFired = id
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                menuBookID = id
            }, onPressingChanged: { pressing in
                if pressing {
                    press.began = CACurrentMediaTime()
                    press.longPressFired = nil
                } else {
                    press.ended = CACurrentMediaTime()
                }
            })
            .popover(isPresented: Binding(get: { menuBookID == id },
                                          set: { if !$0, menuBookID == id { menuBookID = nil } }),
                     attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
                volumePopover(book, isCover: isCover)
                    .presentationCompactAdaptation(.popover)
            }
    }

    private func tap(_ book: Book) {
        // 和书架一样：长按只弹菜单，永远不开书；菜单开着时轻点只收起菜单
        if menuBookID != nil {
            menuBookID = nil
            return
        }
        if press.longPressFired != nil { return }
        if press.began > 0 {
            let end = press.ended >= press.began ? press.ended : CACurrentMediaTime()
            if end - press.began > 0.35 { return }
        }
        open(book)
    }

    private func volumePopover(_ book: Book, isCover: Bool) -> some View {
        VStack(spacing: 0) {
            popoverRow("书籍详情", icon: "info.circle") { detailBook = book }
            Divider()
            popoverRow(isCover ? "封面改回跟随当前卷" : "设为系列封面", icon: "photo.on.rectangle") {
                store.setSeriesCover(seriesID, book: isCover ? nil : book.id)
            }
            Divider()
            popoverRow("移出系列", icon: "rectangle.stack.badge.minus", destructive: true) {
                withAnimation { store.removeFromSeries([book.id]) }
            }
        }
        .frame(width: 240)
    }

    private func popoverRow(_ title: String, icon: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            menuBookID = nil
            // 等弹出层收起再执行（免得弹出层还在时跳转或删掉这一格）
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { action() }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 16)).frame(width: 22)
                Text(title).font(.themed(.body)).lineLimit(1)
                Spacer(minLength: 4)
            }
            .foregroundStyle(destructive ? Color.red : Color.primary)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: 调整卷序

    private func reorderList(_ shown: [Book]) -> some View {
        List {
            Section {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, book in
                    HStack(spacing: 12) {
                        BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
                            .frame(width: 34, height: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("第 \(index + 1) 卷").font(.themed(.caption).weight(.semibold)).foregroundStyle(.secondary)
                            Text(book.title).font(.themed(.body)).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 2)
                }
                .onMove { offsets, destination in
                    var moved = shown.map(\.id)
                    moved.move(fromOffsets: offsets, toOffset: destination)
                    store.reorderVolumes(seriesID, ordered: Self.merge(moved, into: store.volumes(of: seriesID, in: allBooks).map(\.id)))
                }
            } header: {
                Text("拖动右侧把手调整卷序，排好点「完成」").textCase(nil)
            }
            .glassListRow()
        }
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(.active))
    }

    /// 只排看得见的卷：藏起来的私密卷留在原来的位置上，看得见的卷按拖好的顺序依次填进其余位置
    private static func merge(_ moved: [UUID], into full: [UUID]) -> [UUID] {
        let visible = Set(moved)
        var queue = moved[...]
        var result: [UUID] = []
        for id in full {
            if visible.contains(id), let next = queue.popFirst() { result.append(next) } else { result.append(id) }
        }
        result.append(contentsOf: queue)
        return result
    }

    private func open(_ book: Book) {
        AppRouter.shared.open(book, paperColor: ReaderSettings.shared.paperColor(for: colorScheme), slot: "series")
    }
}

/// 系列页头部：横排小封面 + 系列名 / 本数与总进度 / 进度条 / 预计剩余，下面整行「继续阅读第 N 卷」（总高约 140pt）
private struct SeriesHeader: View {
    let item: ShelfSeriesItem
    let currentIndex: Int
    let totalWords: String?
    let onContinue: () -> Void
    @Environment(\.appTheme) private var appTheme

    var body: some View {
        VStack(spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                BookCoverView(title: item.coverBook.title, author: item.coverBook.author, coverPath: item.coverBook.coverPath)
                    .frame(width: 64, height: 90)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                info
            }
            continueButton
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// v0.63.1（B1）：不再是整宽的实心大胶囊——居左、高 48 的玻璃胶囊，主题色字，图标 18
    private var continueButton: some View {
        Button(action: onContinue) {
            HStack(spacing: 8) {
                Image(systemName: "book.fill").font(.system(size: 18, weight: .semibold))
                Text(buttonTitle).font(.themed(.subheadline).weight(.semibold)).lineLimit(1)
            }
            .foregroundStyle(.tint)
            .padding(.horizontal, 18)
            .frame(height: 48)
            .glassPanel(in: Capsule(), interactive: true)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var buttonTitle: String {
        let started = item.current.lastReadAt != nil
        return (started ? "继续阅读第 " : "开始阅读第 ") + "\(currentIndex + 1) 卷"
    }

    private var info: some View {
        let progress = min(max(item.progress, 0), 1)
        return VStack(alignment: .leading, spacing: 5) {
            Text(item.series.name)
                .font(.themed(.title3).weight(.bold))
                .lineLimit(2)
            Text("\(item.volumes.count) 本 · 总进度 \(Int((progress * 100).rounded()))%")
                .font(.themed(.subheadline))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            SeriesProgressBar(value: progress, tint: ThemeTint.fill(appTheme))
                .frame(height: 4)
                .padding(.top, 2)
            if let totalWords {
                Text(totalWords)
                    .font(.themed(.caption))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SeriesProgressBar: View {
    let value: Double
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(tint).frame(width: max(proxy.size.width * value, value > 0 ? 4 : 0))
            }
        }
    }
}

/// 系列页的一卷：封面（和书架同一比例、同一套翻书来源）+「第 N 卷」+ 进度；当前卷描边并标「当前」
private struct SeriesVolumeCell: View {
    let book: Book
    let index: Int
    let isCurrent: Bool
    @Environment(\.appTheme) private var appTheme

    private var radius: CGFloat { appTheme.isStandard ? 6 : CGFloat(appTheme.customization.coverCornerRadius) }

    private var progressText: String {
        if book.effectiveStatus == .finished { return "已读完" }
        if book.lastReadAt == nil { return book.effectiveStatus == .want ? "想读" : "未读" }
        return String(format: "已读 %.0f%%", min(max(book.progress, 0), 1) * 100)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            cover
                .frame(maxWidth: .infinity)
                .padding(.bottom, 4)
            // v0.63.1（B6）：卷下先写书名，再写卷号和进度
            Text(book.title)
                .font(.themed(.subheadline).weight(isCurrent ? .semibold : .regular))
                .lineLimit(1)
            HStack(spacing: 4) {
                Text("第 \(index + 1) 卷 · " + progressText)
                    .font(.themed(.caption2))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                StarRow(rating: book.stars, size: 7)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("第 \(index + 1) 卷，\(book.title)，\(progressText)\(isCurrent ? "，当前" : "")")
    }

    /// 描边和「当前」标记放在翻书来源里面：翻书时和封面一起藏起来
    private var cover: some View {
        let tint = ThemeTint.fill(appTheme)
        return BookCoverView(title: book.title, author: book.author, coverPath: book.coverPath)
            .aspectRatio(0.72, contentMode: .fit)
            .overlay {
                if isCurrent {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(tint, lineWidth: 1.5)
                }
            }
            .overlay(alignment: .topLeading) {
                if isCurrent {
                    Text("当前")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(ThemeTint.onFill(appTheme))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(tint))
                        .padding(5)
                }
            }
            .bookTransitionSource(book.id, slot: "series")
    }
}

/// 系列页右上角菜单
private struct SeriesMenu: View {
    let series: ShelfStore.Series
    let volumes: [Book]
    let onReorder: () -> Void
    let onRename: () -> Void
    let onDissolve: () -> Void
    @ObservedObject private var store = ShelfStore.shared

    var body: some View {
        Menu {
            Button(action: onReorder) {
                Label("调整卷序", systemImage: "arrow.up.arrow.down")
            }
            .disabled(volumes.count < 2)
            Button(action: onRename) {
                Label("重命名", systemImage: "pencil")
            }
            coverMenu
            Divider()
            Button(role: .destructive, action: onDissolve) {
                Label("解散系列", systemImage: "rectangle.stack.badge.minus")
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("更多")
    }

    private var coverMenu: some View {
        Menu {
            Button {
                store.setSeriesCover(series.id, book: nil)
            } label: {
                if series.coverBookID == nil {
                    Label("跟随当前卷", systemImage: "checkmark")
                } else {
                    Text("跟随当前卷")
                }
            }
            ForEach(Array(volumes.enumerated()), id: \.element.id) { index, book in
                Button {
                    store.setSeriesCover(series.id, book: book.id)
                } label: {
                    if series.coverBookID == book.id {
                        Label("第 \(index + 1) 卷 · \(book.title)", systemImage: "checkmark")
                    } else {
                        Text("第 \(index + 1) 卷 · \(book.title)")
                    }
                }
            }
        } label: {
            Label("系列封面", systemImage: "photo.on.rectangle")
        }
    }
}
