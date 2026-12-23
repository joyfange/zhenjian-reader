import SwiftUI
import UIKit
import Combine

/// 阅读页的翻页容器：按设置选择覆盖、平移、仿真、滚动或无动画
struct PagedReaderView: UIViewControllerRepresentable {
    @ObservedObject var vm: ReaderViewModel
    let style: PageTurnStyle

    func makeUIViewController(context: Context) -> ReaderPagerController {
        let controller: ReaderPagerController
        switch style {
        case .curl: controller = PageViewPager(vm: vm, curl: true)
        case .slide: controller = PageViewPager(vm: vm, curl: false)
        case .cover: controller = CoverPager(vm: vm, animated: true)
        case .none: controller = CoverPager(vm: vm, animated: false)
        case .scroll: controller = ScrollPager(vm: vm)
        }
        controller.lastToken = vm.reloadToken
        controller.lastDecorationToken = vm.decorationToken
        controller.setAutoReading(vm.autoPaging)
        return controller
    }

    func updateUIViewController(_ controller: ReaderPagerController, context: Context) {
        controller.setAutoReading(vm.autoPaging)
        if controller.lastToken != vm.reloadToken {
            controller.lastToken = vm.reloadToken
            controller.lastDecorationToken = vm.decorationToken
            controller.reload()
        } else if controller.lastDecorationToken != vm.decorationToken {
            controller.lastDecorationToken = vm.decorationToken
            controller.refreshVisible()
        }
    }
}

// MARK: - 基类

/// 各种翻页方式共用：点击分区（左 30% 上一页、右 30% 下一页、中间菜单）、生成单页
class ReaderPagerController: UIViewController {
    let vm: ReaderViewModel
    var lastToken = -1
    var lastDecorationToken = -1

    init(vm: ReaderViewModel) {
        self.vm = vm
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = vm.style.palette.backgroundColor
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.delegate = overlayFilter
        view.addGestureRecognizer(tap)
        let press = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        press.minimumPressDuration = 0.45
        press.delegate = overlayFilter
        view.addGestureRecognizer(press)
        tap.require(toFail: press)
        installSelectionHandles()
    }

    /// 点、长按落在浮在页面上的面板里时不接（交给面板自己的按钮）
    private lazy var overlayFilter = OverlayTouchFilter(owner: self)

    // MARK: 自由选择文字（长按后拖动、拖两端手柄调整范围）

    private let startHandle = SelectionHandleView(isStart: true)
    private let endHandle = SelectionHandleView(isStart: false)
    private var selectionObserver: AnyCancellable?
    /// 长按起点：按住不放拖动时从这里选到手指处
    private var pressAnchor: (chapter: Int, index: Int)?
    private var pressMoved = false
    private var dragOffset: CGPoint = .zero

    private func installSelectionHandles() {
        for handle in [startHandle, endHandle] {
            handle.isHidden = true
            handle.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(handleSelectionDrag(_:))))
            view.addSubview(handle)
        }
        selectionObserver = vm.$selection.map { _ in () }
            .merge(with: vm.$position.map { _ in () })
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.updateSelectionHandles() }
            }
    }

    /// 打开全书插图浏览，从这张图开始；不在全书插图里的（如标题头图）单独看
    func openImageViewer(path: String) {
        let target = URL(fileURLWithPath: path).standardizedFileURL.path
        var items = vm.bookImages()
        var start = items.firstIndex { $0.path == target }
        if start == nil {
            items = [BookImageItem(path: path, chapters: [])]
            start = 0
        }
        let viewer = BookImageViewer(items: items, index: start ?? 0) { [weak self] item in
            self?.vm.locateImage(item) ?? false
        }
        present(viewer, animated: true)
    }

    /// 当前屏幕上的页（滚动模式会有好几页）
    func visiblePages() -> [(content: PageContent, textView: CoreTextPageView)] {
        hitPage(at: CGPoint(x: view.bounds.midX, y: view.bounds.midY)).map { [$0] } ?? []
    }

    func isOnSelectionHandle(_ point: CGPoint) -> Bool {
        [startHandle, endHandle].contains { !$0.isHidden && $0.frame.insetBy(dx: -8, dy: -8).contains(point) }
    }

    /// 把两端手柄摆到选区首尾；不在当前页上的一端隐藏
    func updateSelectionHandles() {
        guard isViewLoaded else { return }
        startHandle.isHidden = true
        endHandle.isHidden = true
        updateSelectionScreenRect()
        guard let selection = vm.selection, selection.annotationID == nil, selection.range.length > 0,
              !vm.isVertical else { return }
        let first = selection.range.location
        let last = NSMaxRange(selection.range) - 1
        for page in visiblePages() where page.content.position.chapter == selection.chapter {
            let textView = page.textView
            if startHandle.isHidden, let rect = textView.caretRect(at: first, trailing: false) {
                startHandle.place(caret: textView.convert(rect, to: view))
            }
            if endHandle.isHidden, let rect = textView.caretRect(at: last, trailing: true) {
                endHandle.place(caret: textView.convert(rect, to: view))
            }
        }
        view.bringSubviewToFront(startHandle)
        view.bringSubviewToFront(endHandle)
    }

    /// 选区在窗口里的上下范围（选中条据此避开选区）。起点在前一页时从屏幕顶算起，终点在后一页时算到屏幕底；
    /// 竖排、找不到位置时为 nil（选中条留在底部）
    private func updateSelectionScreenRect() {
        var rect: CGRect?
        if let selection = vm.selection, selection.range.length > 0, !vm.isVertical, view.window != nil {
            let first = selection.range.location
            let last = NSMaxRange(selection.range) - 1
            var foundStart = false
            var foundEnd = false
            for page in visiblePages() where page.content.position.chapter == selection.chapter {
                let textView = page.textView
                if let caret = textView.caretRect(at: first, trailing: false) {
                    let r = textView.convert(caret, to: nil)
                    rect = rect.map { $0.union(r) } ?? r
                    foundStart = true
                }
                if let caret = textView.caretRect(at: last, trailing: true) {
                    let r = textView.convert(caret, to: nil)
                    rect = rect.map { $0.union(r) } ?? r
                    foundEnd = true
                }
            }
            if var found = rect {
                let screen = view.convert(view.bounds, to: nil)
                if !foundStart { found = CGRect(x: found.minX, y: screen.minY, width: found.width, height: found.maxY - screen.minY) }
                if !foundEnd { found = CGRect(x: found.minX, y: found.minY, width: found.width, height: screen.maxY - found.minY) }
                rect = found
            }
        }
        if vm.selectionScreenRect != rect { vm.selectionScreenRect = rect }
    }

    @objc private func handleSelectionDrag(_ gesture: UIPanGestureRecognizer) {
        guard let handle = gesture.view as? SelectionHandleView, let selection = vm.selection,
              selection.annotationID == nil else { return }
        let point = gesture.location(in: view)
        switch gesture.state {
        case .began:
            // 手指按在手柄圆点上，换算成光标中间，拖动时文字不被手指挡住
            dragOffset = CGPoint(x: handle.caretMid.x - point.x, y: handle.caretMid.y - point.y)
        case .changed:
            let target = CGPoint(x: point.x + dragOffset.x, y: point.y + dragOffset.y)
            guard let hit = stringIndex(at: target), hit.chapter == selection.chapter else { return }
            let start = selection.range.location
            let end = NSMaxRange(selection.range)
            let range: NSRange
            if handle.isStart {
                let newStart = min(hit.index, end - 1)
                range = NSRange(location: newStart, length: end - newStart)
            } else {
                let newEnd = max(hit.index + 1, start + 1)
                range = NSRange(location: start, length: newEnd - start)
            }
            if range != selection.range {
                vm.updateSelection(chapter: selection.chapter, range: range)
                UISelectionFeedbackGenerator().selectionChanged()
            }
        default:
            break
        }
    }

    /// 高亮、选中变化：原地重画可见页，不改变位置
    func refreshVisible() {
        reload()
    }

    /// 手指下的那一页（正文视图与内容）
    func hitPage(at point: CGPoint) -> (content: PageContent, textView: CoreTextPageView)? { nil }

    private func stringIndex(at point: CGPoint) -> (chapter: Int, index: Int)? {
        guard let hit = hitPage(at: point) else { return nil }
        let local = hit.textView.convert(point, from: view)
        guard let index = hit.textView.stringIndex(at: local) else { return nil }
        return (hit.content.position.chapter, index)
    }

    @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            pressAnchor = nil
            pressMoved = false
            // 背景可交互的弹窗开着：不在弹窗下面选字（选中条会被弹窗挡住）
            if vm.backgroundSheetOpen { return }
            // 按在手柄上不动：交给手柄，不重新选
            if isOnSelectionHandle(recognizer.location(in: view)) { return }
            if vm.showMenu { vm.showMenu = false }
            if vm.notePeek != nil { vm.notePeek = nil }
            // 长按插图：打开全书插图浏览（不选文字）
            if let hit = hitPage(at: recognizer.location(in: view)),
               let path = hit.textView.imagePath(at: hit.textView.convert(recognizer.location(in: view), from: view)),
               FileManager.default.fileExists(atPath: path) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                openImageViewer(path: path)
                return
            }
            guard let target = stringIndex(at: recognizer.location(in: view)) else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            if let annotation = vm.annotation(at: target.index, chapter: target.chapter) {
                vm.select(annotation, chapter: target.chapter)
            } else {
                // 长按不动：先选中这一句；按住拖动：从按下的字选到手指处（由自己决定选哪些）
                vm.beginSelection(chapter: target.chapter, index: target.index)
                pressAnchor = target
            }
        case .changed:
            guard let anchor = pressAnchor,
                  let target = stringIndex(at: recognizer.location(in: view)), target.chapter == anchor.chapter else { return }
            if !pressMoved && target.index == anchor.index { return }
            pressMoved = true
            let low = min(anchor.index, target.index)
            let high = max(anchor.index, target.index) + 1
            let range = NSRange(location: low, length: high - low)
            if vm.selection?.range != range {
                vm.updateSelection(chapter: anchor.chapter, range: range)
                UISelectionFeedbackGenerator().selectionChanged()
            }
        default:
            pressAnchor = nil
        }
    }

    /// 排版或位置变了：回到 vm.position
    func reload() {
        view.backgroundColor = vm.style.palette.backgroundColor
        resetAutoReading()
    }

    // MARK: 自动阅读（参照 主流阅读软件：下一页从上往下逐行盖过当前页，盖满即翻到下一页）

    private var autoLink: CADisplayLink?
    private var autoLastStamp: CFTimeInterval = 0
    private var autoProgress: CGFloat = 0
    private var autoOverlay: UIView?
    private var autoTarget: PagePosition?

    func setAutoReading(_ on: Bool) {
        if on, autoLink == nil {
            let link = CADisplayLink(target: AutoReadProxy(self), selector: #selector(AutoReadProxy.step(_:)))
            link.add(to: .main, forMode: .common)
            autoLink = link
            autoLastStamp = 0
        } else if !on, let link = autoLink {
            link.invalidate()
            autoLink = nil
            resetAutoReading()
        }
    }

    /// 用户自己翻页、重新排版时：收起正在盖过来的下一页，从头计时
    func resetAutoReading() {
        autoOverlay?.removeFromSuperview()
        autoOverlay = nil
        autoTarget = nil
        autoProgress = 0
        autoLastStamp = 0
    }

    fileprivate func autoStep(_ link: CADisplayLink) {
        guard vm.autoPaging else {
            setAutoReading(false)
            return
        }
        let elapsed = autoLastStamp == 0 ? 0 : min(link.timestamp - autoLastStamp, 0.1)
        autoLastStamp = link.timestamp
        guard !vm.autoPagePaused, elapsed > 0, view.window != nil else { return }
        advanceAutoReading(by: CGFloat(elapsed) / CGFloat(max(vm.autoPageSeconds, 1)))
    }

    /// 前进一段（fraction：一屏的几分之几）。分页模式：下一页从顶部往下盖；子类（滚动）改为平滑滚动
    func advanceAutoReading(by fraction: CGFloat) {
        guard let current = currentAutoPosition() else { return }
        if autoOverlay == nil {
            guard let next = vm.position(after: current) else {
                vm.stopAutoPage()
                return
            }
            let page = makePage(next)
            let clip = UIView(frame: CGRect(x: 0, y: 0, width: view.bounds.width, height: 0))
            clip.clipsToBounds = true
            clip.isUserInteractionEnabled = false
            clip.backgroundColor = vm.style.palette.backgroundColor
            page.loadViewIfNeeded()
            page.view.frame = view.bounds
            clip.addSubview(page.view)
            let line = UIView(frame: CGRect(x: 0, y: 0, width: view.bounds.width, height: 1))
            line.backgroundColor = vm.style.palette.textColor.withAlphaComponent(0.35)
            line.tag = 9_001
            clip.addSubview(line)
            view.addSubview(clip)
            autoOverlay = clip
            autoTarget = next
            autoProgress = 0
        }
        autoProgress = min(autoProgress + fraction, 1)
        let height = view.bounds.height * autoProgress
        autoOverlay?.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: height)
        autoOverlay?.viewWithTag(9_001)?.frame = CGRect(x: 0, y: max(height - 1, 0), width: view.bounds.width, height: 1)
        guard autoProgress >= 1, let target = autoTarget else { return }
        let overlay = autoOverlay
        autoOverlay = nil
        autoTarget = nil
        autoProgress = 0
        showDirectly(target)
        overlay?.removeFromSuperview()
    }

    /// 当前显示的页（自动阅读从这里往后）
    func currentAutoPosition() -> PagePosition? { vm.position }

    /// 不带动画直接换到某页（自动阅读盖满时）
    func showDirectly(_ target: PagePosition) {
        vm.didShow(target)
    }

    func turn(forward: Bool) {}

    func makePage(_ position: PagePosition) -> PageContentViewController {
        PageContentViewController(content: vm.content(for: position), geometry: vm.geometry, palette: vm.style.palette)
    }

    @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
        // 阅读设置等弹窗开着（背景可交互）：点正文和以前点压暗的背景一样，只收起弹窗
        if vm.backgroundSheetOpen {
            vm.closeBackgroundPanels()
            return
        }
        if isOnSelectionHandle(recognizer.location(in: view)) { return }
        if vm.showMenu {
            vm.showMenu = false
            return
        }
        if vm.selection != nil {
            vm.clearMarks()
            return
        }
        if vm.notePeek != nil {
            vm.notePeek = nil
            return
        }
        // 点在想法标记（划线末尾的小圆）上：弹出想法气泡
        if let hit = hitPage(at: recognizer.location(in: view)) {
            let local = hit.textView.convert(recognizer.location(in: view), from: view)
            if let id = hit.textView.noteBadge(at: local), let rect = hit.textView.noteBadgeRect(for: id) {
                UISelectionFeedbackGenerator().selectionChanged()
                vm.showNotePeek(id: id, anchor: hit.textView.convert(rect, to: nil))
                return
            }
        }
        // 点在插图上（中间区域）打开大图；左右两侧仍用来翻页
        let tapX = recognizer.location(in: view).x
        let middle = tapX > view.bounds.width * 0.3 && tapX < view.bounds.width * 0.7
        if middle, let hit = hitPage(at: recognizer.location(in: view)) {
            let local = hit.textView.convert(recognizer.location(in: view), from: view)
            if let path = hit.textView.imagePath(at: local), FileManager.default.fileExists(atPath: path) {
                openImageViewer(path: path)
                return
            }
        }
        if let target = stringIndex(at: recognizer.location(in: view)),
           let annotation = vm.annotation(at: target.index, chapter: target.chapter) {
            vm.select(annotation, chapter: target.chapter)
            return
        }
        // 九宫格点击区域（我的 › 阅读设置 › 点击区域）；竖排左右两列对调
        let point = recognizer.location(in: view)
        switch TapZoneStore.shared.action(x: point.x, y: point.y, size: view.bounds.size, vertical: vm.isVertical) {
        case .previous: turn(forward: false)
        case .next: turn(forward: true)
        case .menu: vm.showMenu = true
        case .bookmark: vm.toggleBookmark()
        case .readAloud: vm.speech.togglePlay(with: vm)
        case .none: break
        }
    }

    // MARK: 下拉书签（参照 主流阅读软件：整页跟手下拉，上方出现提示，过半松手加 / 删书签；滚动模式不装）

    private lazy var pullDownDelegate = PullDownBookmarkDelegate(owner: self)
    private lazy var pullDownGesture: UIPanGestureRecognizer = {
        let gesture = UIPanGestureRecognizer(target: self, action: #selector(handlePullDown(_:)))
        gesture.maximumNumberOfTouches = 1
        gesture.delegate = pullDownDelegate
        return gesture
    }()
    private var pullHint: UILabel?
    private var pullWasBookmarked = false
    private var pullArmed = false

    private static let pullFullTranslation: CGFloat = 180
    private static let pullCommitProgress: CGFloat = 0.55

    func installPullDownBookmark() {
        view.addGestureRecognizer(pullDownGesture)
    }

    var canPullDownBookmark: Bool {
        !vm.showMenu && vm.selection == nil && vm.notePeek == nil && !vm.autoPaging && !vm.showReadAloud
            && !vm.backgroundSheetOpen
    }

    private func pullHintText() -> String {
        switch (pullWasBookmarked, pullArmed) {
        case (false, false): return "下拉添加书签"
        case (false, true): return "松开添加书签"
        case (true, false): return "下拉删除书签"
        case (true, true): return "松开删除书签"
        }
    }

    private func updatePullHint() {
        guard let hint = pullHint else { return }
        let icon = NSTextAttachment(image: UIImage(systemName: pullWasBookmarked ? "bookmark.slash" : "bookmark.fill",
                                                  withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))?
            .withTintColor(pullWasBookmarked ? vm.style.palette.textColor.withAlphaComponent(0.6) : .systemOrange,
                           renderingMode: .alwaysOriginal) ?? UIImage())
        let text = NSMutableAttributedString(attachment: icon)
        text.append(NSAttributedString(string: "  " + pullHintText(), attributes: [
            .font: UIFont.systemFont(ofSize: 14, weight: .semibold),
            .foregroundColor: vm.style.palette.textColor.withAlphaComponent(0.7)
        ]))
        hint.attributedText = text
        hint.sizeToFit()
    }

    @objc private func handlePullDown(_ gesture: UIPanGestureRecognizer) {
        let translation = max(gesture.translation(in: view).y, 0)
        let progress = min(translation / Self.pullFullTranslation, 1)
        switch gesture.state {
        case .began:
            resetAutoReading()
            pullWasBookmarked = vm.currentPageBookmark != nil
            pullArmed = false
            let hint = UILabel()
            hint.alpha = 0
            view.addSubview(hint)
            pullHint = hint
            updatePullHint()
        case .changed:
            // 跟手，越往下越「硬」（橡皮筋），最多降 220pt
            let offset = 220 * (1 - exp(-translation / 220))
            for subview in view.subviews where subview !== pullHint {
                subview.transform = CGAffineTransform(translationX: 0, y: offset)
            }
            if let hint = pullHint {
                hint.alpha = min(progress * 2.5, 1)
                hint.center = CGPoint(x: view.bounds.midX, y: offset - 10 - hint.bounds.height / 2)
            }
            let armed = progress >= Self.pullCommitProgress
            if armed != pullArmed {
                pullArmed = armed
                updatePullHint()
                UISelectionFeedbackGenerator().selectionChanged()
            }
        case .ended, .cancelled, .failed:
            let velocity = gesture.velocity(in: view).y
            let commit = gesture.state == .ended
                && (progress >= Self.pullCommitProgress || (velocity >= 1100 && progress >= 0.18))
            let hint = pullHint
            pullHint = nil
            if commit, (vm.currentPageBookmark != nil) == pullWasBookmarked {
                vm.toggleBookmark()
            }
            UIView.animate(withDuration: 0.42, delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0,
                           options: [.allowUserInteraction, .beginFromCurrentState]) {
                for subview in self.view.subviews where subview !== hint {
                    subview.transform = .identity
                }
                hint?.alpha = 0
            } completion: { _ in
                hint?.removeFromSuperview()
            }
        default:
            break
        }
    }

    func embed(_ child: UIViewController, below sibling: UIView? = nil) {
        addChild(child)
        child.view.frame = view.bounds
        child.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        if let sibling, sibling.superview === view {
            view.insertSubview(child.view, belowSubview: sibling)
        } else {
            view.addSubview(child.view)
        }
        child.didMove(toParent: self)
    }

    func unembed(_ child: UIViewController?) {
        guard let child else { return }
        child.willMove(toParent: nil)
        child.view.removeFromSuperview()
        child.removeFromParent()
    }
}

// MARK: - 仿真 / 平移（UIPageViewController）

final class PageViewPager: ReaderPagerController, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
    private let curl: Bool
    private var pageController: UIPageViewController!
    private var isTurning = false

    init(vm: ReaderViewModel, curl: Bool) {
        self.curl = curl
        super.init(vm: vm)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 竖排（从右往左）：平移时左右对调；仿真把书脊放到右边
    private var rightToLeft = false

    override func viewDidLoad() {
        super.viewDidLoad()
        rightToLeft = vm.isVertical
        if curl {
            let spine: UIPageViewController.SpineLocation = rightToLeft ? .max : .min
            pageController = UIPageViewController(
                transitionStyle: .pageCurl, navigationOrientation: .horizontal,
                options: [.spineLocation: NSNumber(value: spine.rawValue)])
            pageController.isDoubleSided = false
        } else {
            pageController = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal, options: nil)
        }
        pageController.dataSource = self
        pageController.delegate = self
        pageController.view.backgroundColor = vm.style.palette.backgroundColor
        embed(pageController)
        for recognizer in pageController.gestureRecognizers where recognizer is UITapGestureRecognizer {
            recognizer.isEnabled = false
        }
        pageController.setViewControllers([makePage(vm.position)], direction: .forward, animated: false)
        view.clipsToBounds = true
        installPullDownBookmark()
    }

    override func reload() {
        super.reload()
        guard isViewLoaded, let pageController else { return }
        isTurning = false
        pageController.view.backgroundColor = vm.style.palette.backgroundColor
        pageController.setViewControllers([makePage(vm.position)], direction: .forward, animated: false)
    }

    override func hitPage(at point: CGPoint) -> (content: PageContent, textView: CoreTextPageView)? {
        guard let page = pageController?.viewControllers?.first as? PageContentViewController, let textView = page.textView else { return nil }
        return (page.content, textView)
    }

    override func refreshVisible() {
        guard isViewLoaded, let pageController, !isTurning else { return }
        let position = (pageController.viewControllers?.first as? PageContentViewController)?.content.position ?? vm.position
        pageController.setViewControllers([makePage(position)], direction: .forward, animated: false)
    }

    override func currentAutoPosition() -> PagePosition? {
        guard !isTurning else { return nil }
        return (pageController?.viewControllers?.first as? PageContentViewController)?.content.position
    }

    override func showDirectly(_ target: PagePosition) {
        pageController.setViewControllers([makePage(target)], direction: .forward, animated: false)
        vm.didShow(target)
    }

    func pageViewController(_ pageViewController: UIPageViewController,
                            willTransitionTo pendingViewControllers: [UIViewController]) {
        resetAutoReading()
    }

    override func turn(forward: Bool) {
        resetAutoReading()
        guard !isTurning, let current = pageController.viewControllers?.first as? PageContentViewController else { return }
        let next = forward ? vm.position(after: current.content.position) : vm.position(before: current.content.position)
        guard let target = next else { return }
        isTurning = true
        // 平移竖排时数据源前后对调，动画方向也随之对调
        let swapped = rightToLeft && !curl
        let direction: UIPageViewController.NavigationDirection = (forward != swapped) ? .forward : .reverse
        pageController.setViewControllers([makePage(target)], direction: direction, animated: true) { [weak self] _ in
            DispatchQueue.main.async {
                self?.isTurning = false
                self?.vm.didShow(target)
            }
        }
    }

    func pageViewController(_ pageViewController: UIPageViewController,
                            viewControllerBefore viewController: UIViewController) -> UIViewController? {
        guard let page = viewController as? PageContentViewController else { return nil }
        let swapped = rightToLeft && !curl
        let target = swapped ? vm.position(after: page.content.position) : vm.position(before: page.content.position)
        return target.map { makePage($0) }
    }

    func pageViewController(_ pageViewController: UIPageViewController,
                            viewControllerAfter viewController: UIViewController) -> UIViewController? {
        guard let page = viewController as? PageContentViewController else { return nil }
        let swapped = rightToLeft && !curl
        let target = swapped ? vm.position(before: page.content.position) : vm.position(after: page.content.position)
        return target.map { makePage($0) }
    }

    func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool,
                            previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
        guard completed, let page = pageViewController.viewControllers?.first as? PageContentViewController else { return }
        vm.didShow(page.content.position)
    }
}

// MARK: - 覆盖 / 无动画

/// 覆盖：下一页垫在下面，当前页跟手向左滑走；上一页从左侧盖回来。无动画模式手势与点击直接换页
final class CoverPager: ReaderPagerController, UIGestureRecognizerDelegate {
    private let animated: Bool
    private var current: PageContentViewController?
    private var incoming: (page: PageContentViewController, forward: Bool, target: PagePosition)?
    private var isAnimating = false
    /// 重新加载时递增，丢弃之前动画的收尾
    private var generation = 0
    private lazy var pan: UIPanGestureRecognizer = {
        let gesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        gesture.maximumNumberOfTouches = 1
        gesture.delegate = self
        return gesture
    }()

    init(vm: ReaderViewModel, animated: Bool) {
        self.animated = animated
        super.init(vm: vm)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.clipsToBounds = true
        view.addGestureRecognizer(pan)
        installPullDownBookmark()
        show(vm.position)
    }

    override func reload() {
        super.reload()
        guard isViewLoaded else { return }
        generation += 1
        if let incoming {
            incoming.page.view.layer.removeAllAnimations()
            unembed(incoming.page)
        }
        current?.view.layer.removeAllAnimations()
        incoming = nil
        isAnimating = false
        show(vm.position)
    }

    override func hitPage(at point: CGPoint) -> (content: PageContent, textView: CoreTextPageView)? {
        guard incoming == nil, let current, let textView = current.textView else { return nil }
        return (current.content, textView)
    }

    override func refreshVisible() {
        guard isViewLoaded, !isAnimating, incoming == nil else { return }
        show(current?.content.position ?? vm.position)
    }

    private func show(_ position: PagePosition) {
        unembed(current)
        let page = makePage(position)
        embed(page)
        current = page
    }

    private var width: CGFloat { max(view.bounds.width, 1) }
    /// 横排 1；竖排（从右往左读）-1：所有水平位移取反
    private var sign: CGFloat { vm.isVertical ? -1 : 1 }

    private func applyShadow(_ view: UIView, on: Bool) {
        view.layer.shadowColor = UIColor.black.cgColor
        view.layer.shadowOpacity = on ? 0.28 : 0
        view.layer.shadowRadius = 10
        view.layer.shadowOffset = CGSize(width: 2 * sign, height: 0)
        view.layer.shadowPath = on ? UIBezierPath(rect: view.bounds).cgPath : nil
    }

    /// 准备要翻到的那一页：向后翻垫在当前页下面，向前翻放在左侧屏外
    private func prepare(forward: Bool) -> Bool {
        guard let current else { return false }
        let next = forward ? vm.position(after: current.content.position) : vm.position(before: current.content.position)
        guard let target = next else { return false }
        let page = makePage(target)
        if forward {
            embed(page, below: current.view)
            if animated { applyShadow(current.view, on: true) }
        } else {
            embed(page)
            page.view.transform = CGAffineTransform(translationX: -width * sign, y: 0)
            if animated { applyShadow(page.view, on: true) }
        }
        incoming = (page, forward, target)
        return true
    }

    override func turn(forward: Bool) {
        resetAutoReading()
        guard !isAnimating, incoming == nil, prepare(forward: forward) else { return }
        finish(commit: true)
    }

    override func currentAutoPosition() -> PagePosition? {
        guard !isAnimating, incoming == nil else { return nil }
        return current?.content.position
    }

    override func showDirectly(_ target: PagePosition) {
        show(target)
        vm.didShow(target)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === pan, !isAnimating, incoming == nil,
              !isOnSelectionHandle(pan.location(in: view)),
              !vm.isOverOverlay(view.convert(pan.location(in: view), to: nil)) else { return false }
        let velocity = pan.velocity(in: view)
        return abs(velocity.x) > abs(velocity.y)
    }

    /// 以下 dx、速度都换算成「横排方向」：竖排时左右取反
    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        let dx = gesture.translation(in: view).x * sign
        switch gesture.state {
        case .began:
            if vm.showMenu { vm.showMenu = false }
            resetAutoReading()
            let forward = gesture.velocity(in: view).x * sign < 0
            _ = prepare(forward: forward)
        case .changed:
            guard animated, let incoming, let current else { return }
            if incoming.forward {
                current.view.transform = CGAffineTransform(translationX: min(0, dx) * sign, y: 0)
            } else {
                incoming.page.view.transform = CGAffineTransform(translationX: (-width + max(0, dx)) * sign, y: 0)
            }
        case .ended, .cancelled, .failed:
            guard let incoming else { return }
            let velocity = gesture.velocity(in: view).x * sign
            let commit: Bool
            if gesture.state != .ended {
                commit = false
            } else if incoming.forward {
                commit = (dx < -width * 0.15 && velocity < 300) || velocity < -500
            } else {
                commit = (dx > width * 0.15 && velocity > -300) || velocity > 500
            }
            finish(commit: commit)
        default:
            break
        }
    }

    private func finish(commit: Bool) {
        guard let incoming, let current else { return }
        isAnimating = true
        let width = self.width
        let moving: UIView = incoming.forward ? current.view : incoming.page.view
        let targetX: CGFloat
        if incoming.forward {
            targetX = commit ? -width : 0
        } else {
            targetX = commit ? 0 : -width
        }
        let token = generation
        let completion: () -> Void = { [weak self] in
            guard let self, token == self.generation else { return }
            if commit {
                self.unembed(current)
                incoming.page.view.transform = .identity
                self.applyShadow(incoming.page.view, on: false)
                self.current = incoming.page
                self.vm.didShow(incoming.target)
            } else {
                self.unembed(incoming.page)
                current.view.transform = .identity
                self.applyShadow(current.view, on: false)
            }
            self.incoming = nil
            self.isAnimating = false
        }
        guard animated else {
            completion()
            return
        }
        let finalX = targetX * sign
        let distance = abs(moving.transform.tx - finalX)
        let duration = max(0.12, min(0.3, Double(distance / width) * 0.3))
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            moving.transform = CGAffineTransform(translationX: finalX, y: 0)
        } completion: { _ in
            completion()
        }
    }
}

// MARK: - 上下滚动

/// 上下滚动：各页按正文区高度首尾相接；只装载当前章与前后各一章，跨章时平移窗口并保持位置
final class ScrollPager: ReaderPagerController, UITableViewDataSource, UITableViewDelegate {
    private let table = UITableView(frame: .zero, style: .plain)
    private let backgroundImage = UIImageView()
    private let header = ReaderTipBarView(frame: .zero)
    private let footer = ReaderTipBarView(frame: .zero)
    private var rows: [PagePosition] = []
    private var windowChapters: ClosedRange<Int> = 0...0
    private var lastReported: PagePosition?
    private var isAdjusting = false
    /// 上次 reload 时的页高（重排后按比例保留页内位置）
    private var lastRowHeight: CGFloat = 0

    private var rowHeight: CGFloat { max(vm.geometry.textFrame.height, 1) }
    /// 章首头图「顶到屏幕顶边」时正文区上方那一截（滚动时跟着章首一起走）
    private let topHeaderHost = UIView()
    private var topHeaderKey: String?
    private var topHeaderScrim: UIView?

    override func viewDidLoad() {
        super.viewDidLoad()
        backgroundImage.contentMode = .scaleAspectFill
        backgroundImage.clipsToBounds = true
        view.addSubview(backgroundImage)
        topHeaderHost.clipsToBounds = true
        topHeaderHost.isUserInteractionEnabled = false
        view.addSubview(topHeaderHost)

        table.dataSource = self
        table.delegate = self
        table.separatorStyle = .none
        table.backgroundColor = .clear
        table.showsVerticalScrollIndicator = false
        table.allowsSelection = false
        table.contentInsetAdjustmentBehavior = .never
        table.estimatedRowHeight = 0
        table.estimatedSectionHeaderHeight = 0
        table.estimatedSectionFooterHeight = 0
        table.register(ScrollPageCell.self, forCellReuseIdentifier: ScrollPageCell.reuseID)
        view.addSubview(table)

        view.addSubview(header)
        view.addSubview(footer)
        reload()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutFrames()
    }

    private func layoutFrames() {
        let geometry = vm.geometry
        let text = geometry.textFrame
        backgroundImage.frame = view.bounds
        let tableFrame = CGRect(x: 0, y: text.minY, width: view.bounds.width, height: text.height)
        if table.frame != tableFrame { table.frame = tableFrame }
        header.frame = geometry.headerFrame
        footer.frame = geometry.footerFrame
        topHeaderHost.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: max(text.minY, 0))
        updateTopHeader()
    }

    /// 章首头图开了「顶到屏幕顶边」：章首这一页的顶边在正文区顶边或更上面时（停在章首、或往下读时），
    /// 头图往上那一截画在正文区上方（屏幕顶边到正文区之间），跟着内容一起滚走；章首还在正文区下面（往回翻到上一章末尾）时不画，
    /// 免得盖住上一章的字。页眉按头图的设置隐藏或压在图上（垫一层纸色渐变）
    private func updateTopHeader() {
        guard isViewLoaded else { return }
        let textTop = vm.geometry.textFrame.minY
        var found: (key: String, image: UIImage, top: CGFloat, bottom: CGFloat, mode: Int)?
        if textTop > 0.5 {
            for cell in table.visibleCells {
                guard let pageCell = cell as? ScrollPageCell, let item = pageCell.topBleedHeader,
                      let image = ReaderImageCache.image(at: item.path) else { continue }
                // 这一页的顶边在屏幕上的位置
                let cellTop = table.frame.minY + cell.frame.minY - table.contentOffset.y
                let naturalTop = cellTop + item.rect.minY
                // 章首在正文区顶边下面：不往上延伸
                if cellTop > table.frame.minY + 0.5 { continue }
                let bottom = cellTop + item.rect.maxY
                guard bottom > 0 else { continue }
                found = (item.path, image, naturalTop - textTop, bottom, item.headerTopMode ?? 0)
                break
            }
        }
        guard let found else {
            if topHeaderKey != nil {
                topHeaderHost.subviews.forEach { $0.removeFromSuperview() }
                topHeaderScrim?.removeFromSuperview()
                topHeaderScrim = nil
                topHeaderKey = nil
                header.alpha = 1
            }
            return
        }
        // 位置每次都更新；图片换了才重建
        let width = view.bounds.width
        let key = found.key + "|\(width)"
        if topHeaderKey != key || topHeaderHost.subviews.isEmpty {
            topHeaderHost.subviews.forEach { $0.removeFromSuperview() }
            topHeaderHost.addSubview(BleedImageLayout.titleHeaderView(image: found.image, width: width, visibleTop: found.top,
                                                                      bottom: found.bottom))
            topHeaderKey = key
        } else if let container = topHeaderHost.subviews.first {
            container.frame = CGRect(x: 0, y: found.top, width: width, height: max(found.bottom - found.top, 1))
            if let imageView = container.subviews.first {
                let fullHeight = found.image.size.width > 0 ? width * found.image.size.height / found.image.size.width : container.bounds.height
                imageView.frame = CGRect(x: 0, y: container.bounds.height - fullHeight, width: width, height: fullHeight)
            }
        }
        // 页眉：隐藏（头图露在页眉处时）或压在图上
        let visibleInBand = min(found.bottom, textTop) - max(found.top, 0)
        if found.mode == 1 {
            header.alpha = 1
            if topHeaderScrim == nil, vm.geometry.showHeader {
                let scrim = BleedImageLayout.headerScrim(color: vm.style.palette.backgroundColor, width: width,
                                                         height: vm.geometry.headerFrame.maxY + 14)
                view.insertSubview(scrim, aboveSubview: topHeaderHost)
                topHeaderScrim = scrim
            }
            topHeaderScrim?.alpha = visibleInBand > 1 ? 1 : 0
        } else {
            topHeaderScrim?.removeFromSuperview()
            topHeaderScrim = nil
            header.alpha = visibleInBand > vm.geometry.headerFrame.height * 0.5 ? 0 : 1
        }
    }

    override func reload() {
        super.reload()
        guard isViewLoaded else { return }
        // 重排（字号、边距、页眉页脚……）而不是跳转：保留在这一页里滚到的位置（按页高的比例），
        // 以前每次重排都退回这一页的顶端，拖一下滑杆画面就往上跳一截
        var intraPage: CGFloat = 0
        if vm.relayoutReloadToken == vm.reloadToken, lastRowHeight > 0, let last = lastReported,
           let oldIndex = rows.firstIndex(of: last) {
            intraPage = min(max(table.contentOffset.y / lastRowHeight - CGFloat(oldIndex), -0.5), 0.5)
        }
        let palette = vm.style.palette
        backgroundImage.image = palette.backgroundImagePath.flatMap { ReaderImageCache.image(at: $0) }
        header.isHidden = !vm.geometry.showHeader
        footer.isHidden = !vm.geometry.showFooter
        layoutFrames()
        isAdjusting = true
        buildWindow(around: vm.position.chapter)
        table.reloadData()
        table.layoutIfNeeded()
        let index = rows.firstIndex(of: vm.position) ?? 0
        let maxY = max(table.contentSize.height - table.bounds.height, 0)
        table.contentOffset = CGPoint(x: 0, y: min(max((CGFloat(index) + intraPage) * rowHeight, 0), maxY))
        lastRowHeight = rowHeight
        isAdjusting = false
        lastReported = vm.position
        updateLabels(vm.position)
        topHeaderKey = nil
        updateTopHeader()
    }

    private func buildWindow(around chapter: Int) {
        let last = max(vm.chapters.count - 1, 0)
        let center = min(max(chapter, 0), last)
        let range = max(center - 1, 0)...min(center + 1, last)
        windowChapters = range
        rows = range.flatMap { index in
            (0..<max(vm.layout(for: index).pages.count, 1)).map { PagePosition(chapter: index, page: $0) }
        }
    }

    private func updateLabels(_ position: PagePosition) {
        let content = vm.content(for: position)
        let color = vm.style.palette.textColor
        let tips = vm.geometry.tips
        // 滚动时一屏可能跨两页，按屏幕顶端那一页算；章节首页的单独设置照常生效
        let bars = tips.bars(chapterStart: content.tips.isChapterStart)
        header.configure(position: .header, bar: bars.header, config: tips, values: content.tips, textColor: color)
        footer.configure(position: .footer, bar: bars.footer, config: tips, values: content.tips, textColor: color)
        header.isHidden = !vm.geometry.showHeader || bars.header == nil
        footer.isHidden = !vm.geometry.showFooter
    }

    override func visiblePages() -> [(content: PageContent, textView: CoreTextPageView)] {
        table.visibleCells.compactMap { cell in
            guard let pageCell = cell as? ScrollPageCell, let content = pageCell.content else { return nil }
            return (content, pageCell.pageView)
        }
    }

    override func hitPage(at point: CGPoint) -> (content: PageContent, textView: CoreTextPageView)? {
        let local = table.convert(point, from: view)
        guard let indexPath = table.indexPathForRow(at: local),
              let cell = table.cellForRow(at: indexPath) as? ScrollPageCell,
              let content = cell.content else { return nil }
        return (content, cell.pageView)
    }

    override func refreshVisible() {
        guard isViewLoaded else { return }
        isAdjusting = true
        let offset = table.contentOffset
        table.reloadData()
        table.layoutIfNeeded()
        table.contentOffset = offset
        isAdjusting = false
        updateTopHeader()
    }

    /// 滚动模式的自动阅读：平滑向下滚，速度为每屏 N 秒
    override func advanceAutoReading(by fraction: CGFloat) {
        guard !table.isDragging, !table.isDecelerating else { return }
        let maxY = max(table.contentSize.height - table.bounds.height, 0)
        guard table.contentOffset.y < maxY - 0.5 else {
            vm.stopAutoPage()
            return
        }
        let target = min(table.contentOffset.y + rowHeight * fraction, maxY)
        table.contentOffset = CGPoint(x: 0, y: target)
    }

    override func turn(forward: Bool) {
        let maxY = max(table.contentSize.height - table.bounds.height, 0)
        let target = min(max(table.contentOffset.y + (forward ? rowHeight : -rowHeight), 0), maxY)
        guard abs(target - table.contentOffset.y) > 0.5 else { return }
        isScrollAnimating = true
        table.setContentOffset(CGPoint(x: 0, y: target), animated: true)
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows.count }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat { rowHeight }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: ScrollPageCell.reuseID, for: indexPath)
        if let pageCell = cell as? ScrollPageCell, rows.indices.contains(indexPath.row) {
            pageCell.configure(content: vm.content(for: rows[indexPath.row]), textFrame: vm.geometry.textFrame,
                               height: rowHeight)
        }
        return cell
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if vm.selection != nil { updateSelectionHandles() }
        if vm.notePeek != nil { vm.notePeek = nil }
        updateTopHeader()
        guard !isAdjusting, !rows.isEmpty else { return }
        let y = scrollView.contentOffset.y
        let index = min(max(Int((y + rowHeight * 0.5) / rowHeight), 0), rows.count - 1)
        let position = rows[index]
        if position != lastReported {
            lastReported = position
            vm.didShow(position)
            updateLabels(position)
        }
        shiftWindowIfNeeded(force: false)
    }

    /// 拖动、惯性滚动、翻页动画进行中改偏移会打断滚动（画面跳一下、惯性被掐断）：
    /// 这时先不平移窗口，等滚动停下再平移；只有滚到窗口最边上才立即平移
    private func shiftWindowIfNeeded(force: Bool) {
        guard !isAdjusting, !rows.isEmpty else { return }
        let y = table.contentOffset.y
        let index = min(max(Int((y + rowHeight * 0.5) / rowHeight), 0), rows.count - 1)
        let position = rows[index]
        let last = max(vm.chapters.count - 1, 0)
        let wanted = max(position.chapter - 1, 0)...min(position.chapter + 1, last)
        guard wanted != windowChapters else { return }
        let scrolling = table.isDragging || table.isDecelerating || isScrollAnimating
        let atEdge = index == 0 || index == rows.count - 1
        if scrolling && !atEdge && !force { return }
        shiftWindow(anchorIndex: index, offset: y)
    }

    private var isScrollAnimating = false

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        isScrollAnimating = false
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { shiftWindowIfNeeded(force: true) }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        shiftWindowIfNeeded(force: true)
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        isScrollAnimating = false
        shiftWindowIfNeeded(force: true)
    }

    /// 跨章：重建前后各一章的窗口，调整偏移让画面不动
    private func shiftWindow(anchorIndex: Int, offset: CGFloat) {
        let anchor = rows[anchorIndex]
        let within = offset - CGFloat(anchorIndex) * rowHeight
        isAdjusting = true
        buildWindow(around: anchor.chapter)
        table.reloadData()
        table.layoutIfNeeded()
        if let newIndex = rows.firstIndex(of: anchor) {
            table.contentOffset = CGPoint(x: 0, y: CGFloat(newIndex) * rowHeight + within)
        }
        isAdjusting = false
        updateTopHeader()
    }
}

private final class ScrollPageCell: UITableViewCell {
    static let reuseID = "ScrollPageCell"
    let pageView = CoreTextPageView(frame: .zero)
    private(set) var content: PageContent?
    private let chapterImage = UIImageView()
    private var bleedViews: [UIView] = []
    /// 这一页是章首、头图开了「顶到屏幕顶边」：正文区上方那一截由滚动视图画（ScrollPager.updateTopHeader）
    private(set) var topBleedHeader: BleedImageItem?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none
        chapterImage.contentMode = .scaleAspectFill
        chapterImage.clipsToBounds = true
        contentView.addSubview(chapterImage)
        contentView.addSubview(pageView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(content: PageContent, textFrame: CGRect, height: CGFloat) {
        pageView.frame = CGRect(x: textFrame.minX, y: 0, width: textFrame.width, height: height)
        self.content = content
        pageView.framesetter = content.framesetter
        pageView.range = content.range
        pageView.highlights = content.highlights
        pageView.setNeedsDisplay()
        bleedViews.forEach { $0.removeFromSuperview() }
        bleedViews = []
        topBleedHeader = nil
        // 滚动模式：页与页首尾相接，图只能铺到这一页（章首）的顶边；顶到屏幕顶边的头图露出靠下的部分（和翻页模式正文区里看到的一致）
        let pageWidth = max(contentView.bounds.width, textFrame.maxX + textFrame.minX)
        for item in pageView.bleedImages() {
            guard let image = ReaderImageCache.image(at: item.path) else { continue }
            let top = item.isAtTop ? 0 : item.rect.minY
            let imageView: UIView
            if item.isTitleHeader {
                imageView = BleedImageLayout.titleHeaderView(image: image, width: pageWidth, visibleTop: item.rect.minY, bottom: item.rect.maxY)
                if item.headerTopMode != nil, item.isAtTop { topBleedHeader = item }
            } else {
                imageView = BleedImageLayout.illustrationView(
                    image: image, frame: CGRect(x: 0, y: top, width: pageWidth, height: max(item.rect.maxY - top, 1)))
            }
            contentView.insertSubview(imageView, belowSubview: pageView)
            bleedViews.append(imageView)
        }
        if let path = content.backgroundImagePath, let image = ReaderImageCache.image(at: path) {
            chapterImage.image = image
            chapterImage.isHidden = false
            chapterImage.frame = CGRect(x: 0, y: 0, width: contentView.bounds.width, height: height)
            chapterImage.autoresizingMask = [.flexibleWidth]
        } else {
            chapterImage.image = nil
            chapterImage.isHidden = true
        }
    }
}

// MARK: - 单页

/// 单页：页眉章节名、CoreText 正文、页脚时间电量与进度
final class PageContentViewController: UIViewController {
    let content: PageContent
    let geometry: PageGeometry
    let palette: ReaderPalette
    private(set) var textView: CoreTextPageView?

    init(content: PageContent, geometry: PageGeometry, palette: ReaderPalette) {
        self.content = content
        self.geometry = geometry
        self.palette = palette
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = palette.backgroundColor
        let frame = geometry.textFrame

        let backgroundPath = content.backgroundImagePath ?? palette.backgroundImagePath
        if let path = backgroundPath, let image = ReaderImageCache.image(at: path) {
            let background = UIImageView(image: image)
            background.frame = view.bounds
            background.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            background.contentMode = .scaleAspectFill
            background.clipsToBounds = true
            view.addSubview(background)
        }

        let textView = CoreTextPageView(frame: frame)
        textView.framesetter = content.framesetter
        textView.range = content.range
        textView.highlights = content.highlights
        textView.vertical = content.vertical
        // 铺满的图（出血的头图、占满正文宽度的书内插图）：左右铺到屏幕边，垫在文字下面。
        // 书内插图在这一页最上面时往上铺到屏幕顶边；标题头图只有开了「顶到屏幕顶边」才铺到顶边
        var hidesHeader = false
        var overlayHeader = false
        for item in textView.bleedImages() {
            guard let image = ReaderImageCache.image(at: item.path) else { continue }
            let bottom = frame.minY + item.rect.maxY
            if item.isTitleHeader {
                let toTop = item.headerTopMode != nil && item.isAtTop
                let top = toTop ? 0 : frame.minY + item.rect.minY
                view.addSubview(BleedImageLayout.titleHeaderView(image: image, width: view.bounds.width, visibleTop: top, bottom: bottom))
                if toTop {
                    if item.headerTopMode == 1 { overlayHeader = true } else { hidesHeader = true }
                }
            } else {
                let top = item.isAtTop ? 0 : frame.minY + item.rect.minY
                view.addSubview(BleedImageLayout.illustrationView(
                    image: image, frame: CGRect(x: 0, y: top, width: view.bounds.width, height: max(bottom - top, 1))))
                if item.isAtTop { hidesHeader = true }
            }
        }
        if overlayHeader, !hidesHeader, geometry.showHeader {
            // 页眉压在图上：垫一层纸色渐变，文字才看得清
            view.addSubview(BleedImageLayout.headerScrim(color: palette.backgroundColor, width: view.bounds.width,
                                                         height: geometry.headerFrame.maxY + 14))
        }
        view.addSubview(textView)
        self.textView = textView

        if content.isBookmarked {
            // 参照 主流阅读软件：页面右上角从顶边垂下一条带 V 形缺口的橙色缎带
            // 不压到页眉：页眉离顶边近（没有刘海的机型）时缎带缩短
            let room = geometry.showHeader ? geometry.headerFrame.minY - 4 : BookmarkRibbonView.length
            var frame = BookmarkRibbonView.frame(in: CGRect(origin: .zero, size: geometry.size))
            frame.size.height = max(36, min(BookmarkRibbonView.length, room))
            let ribbon = BookmarkRibbonView(frame: frame)
            view.addSubview(ribbon)
        }

        let tips = geometry.tips
        let bars = tips.bars(chapterStart: content.tips.isChapterStart)
        // 头图铺到顶边的那一页按设置不画页眉（或压在图上），免得字直接压在图上看不清
        if geometry.showHeader, !hidesHeader, let bar = bars.header, !bar.isEmpty || tips.headerLine {
            let header = ReaderTipBarView(frame: geometry.headerFrame)
            header.configure(position: .header, bar: bar, config: tips, values: content.tips, textColor: palette.textColor)
            view.addSubview(header)
        }

        if geometry.showFooter {
            let footer = ReaderTipBarView(frame: geometry.footerFrame)
            footer.configure(position: .footer, bar: bars.footer, config: tips, values: content.tips, textColor: palette.textColor)
            view.addSubview(footer)
        }
    }
}


/// CADisplayLink 会强引用 target：用弱引用中转，避免阅读页关掉后控制器不释放
private final class AutoReadProxy: NSObject {
    weak var owner: ReaderPagerController?

    init(_ owner: ReaderPagerController) {
        self.owner = owner
    }

    @objc func step(_ link: CADisplayLink) {
        guard let owner else {
            link.invalidate()
            return
        }
        MainActor.assumeIsolated { owner.autoStep(link) }
    }
}


/// 翻页点按 / 长按的代理：触摸落在想法气泡、选中条等 SwiftUI 面板的区域里时不接，
/// 免得点面板上的按钮被当成点正文（收起面板、翻页、重新选字）
final class OverlayTouchFilter: NSObject, UIGestureRecognizerDelegate {
    weak var owner: ReaderPagerController?

    init(owner: ReaderPagerController) {
        self.owner = owner
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let owner else { return true }
        return !owner.vm.isOverOverlay(touch.location(in: nil))
    }
}

/// 下拉书签手势的代理：只在明显向下拖时开始；翻页的横向拖动等它失败后再开始，互不抢手势
final class PullDownBookmarkDelegate: NSObject, UIGestureRecognizerDelegate {
    weak var owner: ReaderPagerController?

    init(owner: ReaderPagerController) {
        self.owner = owner
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let owner, owner.canPullDownBookmark, let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
        let velocity = pan.velocity(in: owner.view)
        return velocity.y > 0 && abs(velocity.y) > abs(velocity.x) * 1.4
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let owner, otherGestureRecognizer is UIPanGestureRecognizer, otherGestureRecognizer !== gestureRecognizer,
              let otherView = otherGestureRecognizer.view else { return false }
        return otherView.isDescendant(of: owner.view)
    }
}

/// 书签缎带：页面右上角从顶边垂下，下端剪成 V 形缺口，橙色
final class BookmarkRibbonView: UIView {
    static let width: CGFloat = 16
    static let length: CGFloat = 60
    static let trailingInset: CGFloat = 32
    static let notchDepth: CGFloat = 6

    static func frame(in pageBounds: CGRect) -> CGRect {
        CGRect(x: pageBounds.maxX - trailingInset - width, y: pageBounds.minY, width: width, height: length)
    }

    override class var layerClass: AnyClass { CAShapeLayer.self }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        let shape = layer as? CAShapeLayer
        shape?.fillColor = UIColor.systemOrange.cgColor
        shape?.shadowColor = UIColor.black.cgColor
        shape?.shadowOpacity = 0.15
        shape?.shadowRadius = 1.5
        shape?.shadowOffset = CGSize(width: 0, height: 1)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rect = bounds
        let path = UIBezierPath()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - Self.notchDepth))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.close()
        (layer as? CAShapeLayer)?.path = path.cgPath
    }
}


/// 选区两端的手柄：一根和文字等高的竖线加一个圆点（开头圆点在上，结尾圆点在下），按住圆点拖动
final class SelectionHandleView: UIView {
    let isStart: Bool
    /// 光标中点（父视图坐标），拖动时用来换算目标位置
    private(set) var caretMid: CGPoint = .zero
    private let bar = UIView()
    private let knob = UIView()
    private static let knobSize: CGFloat = 12
    private static let hitWidth: CGFloat = 32

    init(isStart: Bool) {
        self.isStart = isStart
        super.init(frame: .zero)
        backgroundColor = .clear
        bar.backgroundColor = .systemBlue
        knob.backgroundColor = .systemBlue
        knob.layer.cornerRadius = Self.knobSize / 2
        addSubview(bar)
        addSubview(knob)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func place(caret: CGRect) {
        let knobSize = Self.knobSize
        let height = caret.height + knobSize + 6
        frame = CGRect(x: caret.midX - Self.hitWidth / 2,
                       y: isStart ? caret.minY - knobSize - 6 : caret.minY,
                       width: Self.hitWidth, height: height)
        let barX = Self.hitWidth / 2 - 1
        if isStart {
            knob.frame = CGRect(x: Self.hitWidth / 2 - knobSize / 2, y: 0, width: knobSize, height: knobSize)
            bar.frame = CGRect(x: barX, y: knobSize - 2, width: 2, height: height - knobSize + 2)
        } else {
            bar.frame = CGRect(x: barX, y: 0, width: 2, height: caret.height + 2)
            knob.frame = CGRect(x: Self.hitWidth / 2 - knobSize / 2, y: height - knobSize, width: knobSize, height: knobSize)
        }
        caretMid = CGPoint(x: caret.midX, y: caret.midY)
        isHidden = false
    }
}
