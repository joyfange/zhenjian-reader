import SwiftUI
import UIKit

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
        view.addGestureRecognizer(tap)
        let press = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        press.minimumPressDuration = 0.45
        view.addGestureRecognizer(press)
        tap.require(toFail: press)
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
        guard recognizer.state == .began else { return }
        if vm.showMenu { vm.showMenu = false }
        guard let target = stringIndex(at: recognizer.location(in: view)) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if let annotation = vm.annotation(at: target.index, chapter: target.chapter) {
            vm.select(annotation, chapter: target.chapter)
        } else {
            vm.beginSelection(chapter: target.chapter, index: target.index)
        }
    }

    /// 排版或位置变了：回到 vm.position
    func reload() {
        view.backgroundColor = vm.style.palette.backgroundColor
        resetAutoReading()
    }

    // MARK: 自动阅读（参照 legado：下一页从上往下逐行盖过当前页，盖满即翻到下一页）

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
        if vm.showMenu {
            vm.showMenu = false
            return
        }
        if vm.selection != nil {
            vm.clearMarks()
            return
        }
        // 点在插图上（中间区域）打开大图；左右两侧仍用来翻页
        let tapX = recognizer.location(in: view).x
        let middle = tapX > view.bounds.width * 0.3 && tapX < view.bounds.width * 0.7
        if middle, let hit = hitPage(at: recognizer.location(in: view)) {
            let local = hit.textView.convert(recognizer.location(in: view), from: view)
            if let path = hit.textView.imagePath(at: local), let image = UIImage(contentsOfFile: path) {
                let origin = hit.textView.imageRect(for: path).map { hit.textView.convert($0, to: nil) }
                let preview = ImagePreviewController(image: image, sourceRect: origin)
                present(preview, animated: false)
                return
            }
        }
        if let target = stringIndex(at: recognizer.location(in: view)),
           let annotation = vm.annotation(at: target.index, chapter: target.chapter) {
            vm.select(annotation, chapter: target.chapter)
            return
        }
        let x = recognizer.location(in: view).x
        let width = max(view.bounds.width, 1)
        // 竖排从右往左读：点左侧下一页、右侧上一页
        if x < width * 0.3 {
            turn(forward: vm.isVertical)
        } else if x > width * 0.7 {
            turn(forward: !vm.isVertical)
        } else {
            vm.showMenu = true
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
        guard gestureRecognizer === pan, !isAnimating, incoming == nil else { return false }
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
    private let header = UILabel()
    private let footer = UILabel()
    private var rows: [PagePosition] = []
    private var windowChapters: ClosedRange<Int> = 0...0
    private var lastReported: PagePosition?
    private var isAdjusting = false

    private var rowHeight: CGFloat { max(vm.geometry.textFrame.height, 1) }

    override func viewDidLoad() {
        super.viewDidLoad()
        backgroundImage.contentMode = .scaleAspectFill
        backgroundImage.clipsToBounds = true
        view.addSubview(backgroundImage)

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

        for label in [header, footer] {
            label.font = .systemFont(ofSize: 12)
            view.addSubview(label)
        }
        footer.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        footer.textAlignment = .right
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
    }

    override func reload() {
        super.reload()
        guard isViewLoaded else { return }
        let palette = vm.style.palette
        backgroundImage.image = palette.backgroundImagePath.flatMap { ReaderImageCache.image(at: $0) }
        header.textColor = palette.secondaryColor
        footer.textColor = palette.secondaryColor
        header.isHidden = !vm.geometry.showHeader
        footer.isHidden = !vm.geometry.showFooter
        layoutFrames()
        isAdjusting = true
        buildWindow(around: vm.position.chapter)
        table.reloadData()
        table.layoutIfNeeded()
        let index = rows.firstIndex(of: vm.position) ?? 0
        table.contentOffset = CGPoint(x: 0, y: CGFloat(index) * rowHeight)
        isAdjusting = false
        lastReported = vm.position
        updateLabels(vm.position)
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
        header.text = content.chapterTitle
        footer.text = "\(content.pageLabel)  " + String(format: "%.1f%%", content.progress * 100)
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
    }
}

private final class ScrollPageCell: UITableViewCell {
    static let reuseID = "ScrollPageCell"
    let pageView = CoreTextPageView(frame: .zero)
    private(set) var content: PageContent?
    private let chapterImage = UIImageView()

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
        view.addSubview(textView)
        self.textView = textView

        if content.isBookmarked {
            let ribbon = UIImageView(image: UIImage(systemName: "bookmark.fill"))
            ribbon.tintColor = UIColor.systemRed.withAlphaComponent(0.85)
            ribbon.contentMode = .scaleAspectFit
            ribbon.frame = CGRect(x: geometry.size.width - geometry.insets.right - 34, y: max(geometry.insets.top, 20) - 6, width: 18, height: 26)
            view.addSubview(ribbon)
        }

        if geometry.showHeader {
            let header = UILabel(frame: geometry.headerFrame)
            header.font = .systemFont(ofSize: 12)
            header.textColor = palette.secondaryColor
            header.text = content.chapterTitle
            view.addSubview(header)
        }

        if geometry.showFooter {
            UIDevice.current.isBatteryMonitoringEnabled = true
            let level = UIDevice.current.batteryLevel
            var status = Self.timeFormatter.string(from: Date())
            if level >= 0 { status += "  电量 \(Int(level * 100))%" }
            let footerFrame = geometry.footerFrame

            let left = UILabel(frame: CGRect(x: footerFrame.minX, y: footerFrame.minY, width: footerFrame.width / 2, height: footerFrame.height))
            left.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            left.textColor = palette.secondaryColor
            left.text = status
            view.addSubview(left)

            let right = UILabel(frame: CGRect(x: footerFrame.midX, y: footerFrame.minY, width: footerFrame.width / 2, height: footerFrame.height))
            right.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            right.textColor = palette.secondaryColor
            right.textAlignment = .right
            right.text = "\(content.pageLabel)  " + String(format: "%.1f%%", content.progress * 100)
            view.addSubview(right)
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
