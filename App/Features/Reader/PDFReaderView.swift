import SwiftUI
import PDFKit
import UIKit

/// PDF 阅读：系统 PDFKit 原样显示，左右翻页或上下滚动；目录（PDF 书签）、页码拖动、全文搜索、反色夜读，自动记住读到哪页
struct PDFReaderView: View {
    let book: Book
    @ObservedObject var settings: ReaderSettings
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var model: PDFReaderModel

    init(book: Book, settings: ReaderSettings, onClose: @escaping () -> Void) {
        self.book = book
        self.settings = settings
        self.onClose = onClose
        _model = StateObject(wrappedValue: PDFReaderModel(book: book))
    }

    private var palette: ReaderPalette { settings.effectivePalette(systemDark: colorScheme == .dark) }

    var body: some View {
        ZStack {
            Color(uiColor: model.inverted ? .black : palette.backgroundColor).ignoresSafeArea()
            if let document = model.document {
                PDFKitView(model: model, document: document,
                           background: model.inverted ? .white : palette.backgroundColor)
                    .colorInvertIf(model.inverted)
                    .ignoresSafeArea()
                    .onAppear {
                        DispatchQueue.main.async { BookTransitionCenter.shared.readerReady = true }
                    }
            } else {
                ContentUnavailableView("无法打开这个 PDF", systemImage: "doc.questionmark")
                    .onAppear { BookTransitionCenter.shared.readerReady = true }
            }
            if model.showMenu {
                menu
                    .transition(.opacity)
                    .readerChrome(dark: palette.isDark || model.inverted)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.showMenu)
        .background {
            ReaderCloseGesture(bookID: book.id, paperColor: palette.backgroundColor, onClose: onClose)
                .frame(width: 0, height: 0)
        }
        .statusBarHidden(!model.showMenu)
        .persistentSystemOverlays(.hidden)
        .onDisappear { model.saveProgress() }
        .sheet(isPresented: $model.showOutline) {
            PDFOutlineView(model: model)
                .presentationDetents([.medium, .large])
                .glassSheetBackground()
        }
        .sheet(isPresented: $model.showSearch) {
            PDFSearchView(model: model)
                .presentationDetents([.medium, .large])
                .glassSheetBackground()
        }
    }

    private func close() {
        model.saveProgress()
        if !BookCloser.close() { onClose() }
    }

    private var menu: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: close) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassPanel(in: Circle(), interactive: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(book.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(model.currentTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassPanel(in: Capsule())
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)

            Spacer()
                .contentShape(Rectangle())
                .onTapGesture { model.showMenu = false }

            VStack(spacing: 14) {
                HStack(spacing: 12) {
                    Button { model.go(toPage: model.currentPage - 1) } label: {
                        Image(systemName: "chevron.left").frame(width: 30, height: 30)
                    }
                    .buttonStyle(.plain)
                    Slider(value: Binding(get: { Double(model.sliderPage) },
                                          set: { model.sliderPage = Int($0.rounded()) }),
                           in: 0...Double(max(model.pageCount - 1, 1)), step: 1,
                           onEditingChanged: { editing in
                               if !editing { model.go(toPage: model.sliderPage) }
                           })
                    Button { model.go(toPage: model.currentPage + 1) } label: {
                        Image(systemName: "chevron.right").frame(width: 30, height: 30)
                    }
                    .buttonStyle(.plain)
                }
                Text("\(model.sliderPage + 1) / \(model.pageCount) 页")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                HStack {
                    menuButton("目录", icon: "list.bullet") {
                        model.showMenu = false
                        model.showOutline = true
                    }
                    menuButton("搜索", icon: "magnifyingglass") {
                        model.showMenu = false
                        model.showSearch = true
                    }
                    menuButton(model.vertical ? "左右翻页" : "上下滚动",
                               icon: model.vertical ? "rectangle.split.2x1" : "rectangle.split.1x2") {
                        model.vertical.toggle()
                    }
                    menuButton(model.inverted ? "原色" : "反色", icon: model.inverted ? "sun.max" : "moon") {
                        model.inverted.toggle()
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .glassPanel(in: RoundedRectangle(cornerRadius: 30, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
    }

    private func menuButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 19))
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private extension View {
    @ViewBuilder func colorInvertIf(_ on: Bool) -> some View {
        if on { colorInvert() } else { self }
    }
}

// MARK: - 状态

@MainActor
final class PDFReaderModel: ObservableObject {
    let book: Book
    let document: PDFDocument?
    let outline: [Chapter]

    @Published var showMenu = false
    @Published var showOutline = false
    @Published var showSearch = false
    @Published private(set) var currentPage = 0
    @Published var sliderPage = 0
    @Published var vertical: Bool { didSet { UserDefaults.standard.set(vertical, forKey: "pdf.vertical") } }
    @Published var inverted: Bool { didSet { UserDefaults.standard.set(inverted, forKey: "pdf.inverted") } }
    /// 让视图翻到某页或选中搜索结果
    @Published var request: Request?

    enum Request: Equatable {
        case page(Int)
        case selection(page: Int, range: NSRange)
    }

    // 搜索
    @Published var query = ""
    @Published private(set) var results: [PDFSearchHit] = []
    @Published private(set) var isSearching = false
    private var searchTask: Task<Void, Never>?

    var pageCount: Int { document?.pageCount ?? 0 }
    let fileURL: URL

    init(book: Book) {
        self.book = book
        fileURL = BookStorage.contentDirectory(for: book.id).appending(path: "book.pdf")
        document = PDFDocument(url: fileURL)
        outline = BookStorage.loadChapters(for: book.id).filter { $0.length < 10 && $0.href == nil }
        vertical = UserDefaults.standard.bool(forKey: "pdf.vertical")
        inverted = UserDefaults.standard.bool(forKey: "pdf.inverted")
        let start = min(max(book.chapterIndex, 0), max((document?.pageCount ?? 1) - 1, 0))
        currentPage = start
        sliderPage = start
    }

    var currentTitle: String {
        if let item = outline.last(where: { $0.start <= currentPage }), outline.count > 1 { return item.title }
        return "第 \(currentPage + 1) 页"
    }

    func didChangePage(_ index: Int) {
        guard index != currentPage else { return }
        currentPage = index
        sliderPage = index
        saveProgress()
    }

    func go(toPage index: Int) {
        guard pageCount > 0 else { return }
        let target = min(max(index, 0), pageCount - 1)
        sliderPage = target
        request = .page(target)
    }

    func saveProgress() {
        guard pageCount > 0 else { return }
        book.chapterIndex = currentPage
        book.chapterOffset = 0
        let newProgress = Double(currentPage + 1) / Double(pageCount)
        BookActions.noteProgress(book, from: book.progress, to: newProgress)
        book.progress = newProgress
        book.currentChapterTitle = currentTitle
        book.lastReadAt = Date()
    }

    func search() {
        searchTask?.cancel()
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        results = []
        guard !text.isEmpty else { return }
        isSearching = true
        let url = fileURL
        searchTask = Task { [weak self] in
            let hits = await Task.detached(priority: .userInitiated) { () -> [PDFSearchHit] in
                guard let document = PDFDocument(url: url) else { return [] }
                var found: [PDFSearchHit] = []
                for index in 0..<document.pageCount {
                    if Task.isCancelled || found.count >= 500 { break }
                    guard let content = document.page(at: index)?.string, !content.isEmpty else { continue }
                    let ns = content as NSString
                    var location = 0
                    while location < ns.length, found.count < 500 {
                        let range = ns.range(of: text, options: [.caseInsensitive],
                                             range: NSRange(location: location, length: ns.length - location))
                        guard range.location != NSNotFound else { break }
                        let start = max(range.location - 18, 0)
                        let end = min(NSMaxRange(range) + 30, ns.length)
                        let snippet = ns.substring(with: NSRange(location: start, length: end - start))
                            .replacingOccurrences(of: "\n", with: " ")
                        found.append(PDFSearchHit(page: index, range: range, snippet: snippet))
                        location = NSMaxRange(range)
                    }
                }
                return found
            }.value
            guard let self, !Task.isCancelled else { return }
            self.results = hits
            self.isSearching = false
        }
    }

    func open(_ hit: PDFSearchHit) {
        sliderPage = hit.page
        request = .selection(page: hit.page, range: hit.range)
    }
}

struct PDFSearchHit: Identifiable, Hashable {
    let id = UUID()
    let page: Int
    let range: NSRange
    let snippet: String
}

// MARK: - PDFView

struct PDFKitView: UIViewRepresentable {
    @ObservedObject var model: PDFReaderModel
    let document: PDFDocument
    let background: UIColor

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = document
        view.autoScales = true
        view.backgroundColor = background
        view.pageShadowsEnabled = true
        configure(view, vertical: model.vertical)
        context.coordinator.vertical = model.vertical
        if let page = document.page(at: model.currentPage) {
            DispatchQueue.main.async { view.go(to: page) }
        }
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.pageChanged(_:)),
                                               name: .PDFViewPageChanged, object: view)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        tap.delegate = context.coordinator
        view.addGestureRecognizer(tap)
        context.coordinator.view = view
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        view.backgroundColor = background
        if context.coordinator.vertical != model.vertical {
            context.coordinator.vertical = model.vertical
            let page = view.currentPage
            configure(view, vertical: model.vertical)
            if let page { DispatchQueue.main.async { view.go(to: page) } }
        }
        if let request = model.request {
            DispatchQueue.main.async {
                model.request = nil
                switch request {
                case .page(let index):
                    if let page = document.page(at: index) { view.go(to: page) }
                case .selection(let index, let range):
                    guard let page = document.page(at: index) else { return }
                    view.go(to: page)
                    if let selection = page.selection(for: range) {
                        selection.color = UIColor.systemOrange.withAlphaComponent(0.5)
                        view.setCurrentSelection(selection, animate: true)
                        view.go(to: selection)
                    }
                }
            }
        }
    }

    private func configure(_ view: PDFView, vertical: Bool) {
        if vertical {
            view.usePageViewController(false)
            view.displayMode = .singlePageContinuous
            view.displayDirection = .vertical
        } else {
            view.displayMode = .singlePage
            view.displayDirection = .horizontal
            view.usePageViewController(true, withViewOptions: [UIPageViewController.OptionsKey.interPageSpacing: 16])
        }
        view.autoScales = true
        let fit = view.scaleFactorForSizeToFit
        if fit > 0 {
            view.minScaleFactor = fit
            view.maxScaleFactor = max(fit * 5, 4)
        }
    }

    static func dismantleUIView(_ view: PDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let model: PDFReaderModel
        weak var view: PDFView?
        var vertical = false

        init(model: PDFReaderModel) {
            self.model = model
        }

        @objc func pageChanged(_ notification: Notification) {
            guard let view, let page = view.currentPage, let document = view.document else { return }
            let index = document.index(for: page)
            MainActor.assumeIsolated { model.didChangePage(index) }
        }

        /// 中间点一下开关菜单；左右两侧点一下翻页（左右翻页模式）
        @objc func tapped(_ recognizer: UITapGestureRecognizer) {
            guard let view else { return }
            let x = recognizer.location(in: view).x
            let width = max(view.bounds.width, 1)
            MainActor.assumeIsolated {
                if model.showMenu {
                    model.showMenu = false
                } else if !vertical && x < width * 0.25 {
                    model.go(toPage: model.currentPage - 1)
                } else if !vertical && x > width * 0.75 {
                    model.go(toPage: model.currentPage + 1)
                } else {
                    model.showMenu = true
                }
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            // 双击缩放时不要同时开菜单
            if let tap = other as? UITapGestureRecognizer, tap.numberOfTapsRequired == 2 { return false }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
            if let tap = other as? UITapGestureRecognizer, tap.numberOfTapsRequired == 2 { return true }
            return false
        }
    }
}

// MARK: - 目录与搜索

struct PDFOutlineView: View {
    @ObservedObject var model: PDFReaderModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if model.outline.count <= 1 {
                    ContentUnavailableView("这个 PDF 没有目录", systemImage: "list.bullet",
                                           description: Text("可以用底部的页码滑块跳转"))
                } else {
                    ScrollViewReader { proxy in
                        List(Array(model.outline.enumerated()), id: \.offset) { index, item in
                            let isCurrent = model.outline.lastIndex(where: { $0.start <= model.currentPage }) == index
                            Button {
                                model.go(toPage: item.start)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(item.title)
                                        .lineLimit(2)
                                        .foregroundStyle(isCurrent ? Color.accentColor : Color.primary)
                                        .padding(.leading, CGFloat(item.length) * 16)
                                    Spacer()
                                    Text("\(item.start + 1)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .id(index)
                            .listRowBackground(Color.clear)
                        }
                        .listStyle(.plain)
                        .onAppear {
                            if let current = model.outline.lastIndex(where: { $0.start <= model.currentPage }) {
                                proxy.scrollTo(current, anchor: .center)
                            }
                        }
                    }
                }
            }
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } }
            }
        }
    }
}

struct PDFSearchView: View {
    @ObservedObject var model: PDFReaderModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索 PDF 文字", text: $model.query)
                        .focused($focused)
                        .submitLabel(.search)
                        .onSubmit { model.search() }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .glassPanel(in: Capsule())
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                if model.isSearching {
                    ProgressView().padding(.top, 30)
                    Spacer()
                } else if model.results.isEmpty {
                    Spacer()
                    Text(model.query.isEmpty ? "输入关键词后按搜索" : "没有找到（扫描版 PDF 没有文字可搜）")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                } else {
                    List(model.results) { hit in
                        Button {
                            model.open(hit)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("第 \(hit.page + 1) 页").font(.caption).foregroundStyle(.secondary)
                                Text(hit.snippet).font(.subheadline).lineLimit(2).foregroundStyle(Color.primary)
                            }
                        }
                        .listRowBackground(Color.clear)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle(model.results.isEmpty ? "搜索" : "搜索 · \(model.results.count) 处")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } }
            }
            .onAppear { focused = model.query.isEmpty }
        }
    }
}
