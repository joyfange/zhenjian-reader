import SwiftUI
import UIKit

/// 基于 UIPageViewController 的翻页容器：仿真（卷页）与平移两种效果
struct PagedReaderView: UIViewControllerRepresentable {
    @ObservedObject var vm: ReaderViewModel
    let style: PageTurnStyle
    let theme: ReaderTheme

    func makeCoordinator() -> Coordinator { Coordinator(vm: vm) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let controller: UIPageViewController
        switch style {
        case .curl:
            controller = ReaderPageController(
                transitionStyle: .pageCurl,
                navigationOrientation: .horizontal,
                options: [.spineLocation: NSNumber(value: UIPageViewController.SpineLocation.min.rawValue)])
            controller.isDoubleSided = false
        case .slide:
            controller = ReaderPageController(transitionStyle: .scroll, navigationOrientation: .horizontal, options: nil)
        }
        controller.dataSource = context.coordinator
        controller.delegate = context.coordinator
        controller.view.backgroundColor = theme.background

        for recognizer in controller.gestureRecognizers where recognizer is UITapGestureRecognizer {
            recognizer.isEnabled = false
        }
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        controller.view.addGestureRecognizer(tap)

        context.coordinator.pageController = controller
        context.coordinator.lastToken = vm.reloadToken
        controller.setViewControllers([context.coordinator.makePage(vm.position)], direction: .forward, animated: false)
        return controller
    }

    func updateUIViewController(_ controller: UIPageViewController, context: Context) {
        context.coordinator.vm = vm
        controller.view.backgroundColor = theme.background
        if context.coordinator.lastToken != vm.reloadToken {
            context.coordinator.lastToken = vm.reloadToken
            controller.setViewControllers([context.coordinator.makePage(vm.position)], direction: .forward, animated: false)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var vm: ReaderViewModel
        weak var pageController: UIPageViewController?
        var lastToken = -1
        private var isTurning = false

        init(vm: ReaderViewModel) { self.vm = vm }

        func makePage(_ position: PagePosition) -> PageContentViewController {
            PageContentViewController(content: vm.content(for: position), geometry: vm.geometry, theme: vm.style.theme)
        }

        func pageViewController(_ pageViewController: UIPageViewController,
                                viewControllerBefore viewController: UIViewController) -> UIViewController? {
            guard let page = viewController as? PageContentViewController,
                  let target = vm.position(before: page.content.position) else { return nil }
            return makePage(target)
        }

        func pageViewController(_ pageViewController: UIPageViewController,
                                viewControllerAfter viewController: UIViewController) -> UIViewController? {
            guard let page = viewController as? PageContentViewController,
                  let target = vm.position(after: page.content.position) else { return nil }
            return makePage(target)
        }

        func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool,
                                previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
            guard completed, let page = pageViewController.viewControllers?.first as? PageContentViewController else { return }
            vm.didShow(page.content.position)
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard let view = recognizer.view else { return }
            if vm.showMenu {
                vm.showMenu = false
                return
            }
            let x = recognizer.location(in: view).x
            let width = view.bounds.width
            if x < width * 0.3 {
                turn(forward: false)
            } else if x > width * 0.7 {
                turn(forward: true)
            } else {
                vm.showMenu = true
            }
        }

        func turn(forward: Bool) {
            guard !isTurning, let controller = pageController,
                  let current = controller.viewControllers?.first as? PageContentViewController else { return }
            let next = forward ? vm.position(after: current.content.position) : vm.position(before: current.content.position)
            guard let target = next else { return }
            isTurning = true
            controller.setViewControllers([makePage(target)], direction: forward ? .forward : .reverse, animated: true) { [weak self] _ in
                DispatchQueue.main.async {
                    self?.isTurning = false
                    self?.vm.didShow(target)
                }
            }
        }
    }
}

/// 让翻页手势给系统左边缘返回手势让路，实现 legado 式「边缘右滑退出」
final class ReaderPageController: UIPageViewController {
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard let popGesture = navigationController?.interactivePopGestureRecognizer else { return }
        var recognizers = gestureRecognizers
        for subview in view.subviews {
            if let scrollView = subview as? UIScrollView { recognizers.append(scrollView.panGestureRecognizer) }
        }
        for recognizer in recognizers where recognizer is UIPanGestureRecognizer {
            recognizer.require(toFail: popGesture)
        }
    }
}

/// 单页：顶部章节名、CoreText 正文、底部时间电量与页码
final class PageContentViewController: UIViewController {
    let content: PageContent
    let geometry: PageGeometry
    let theme: ReaderTheme

    init(content: PageContent, geometry: PageGeometry, theme: ReaderTheme) {
        self.content = content
        self.geometry = geometry
        self.theme = theme
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.background
        let frame = geometry.textFrame

        let textView = CoreTextPageView(frame: frame)
        textView.framesetter = content.framesetter
        textView.range = content.range
        view.addSubview(textView)

        let header = UILabel(frame: CGRect(x: frame.minX, y: frame.minY - 26, width: frame.width, height: 16))
        header.font = .systemFont(ofSize: 12)
        header.textColor = theme.secondary
        header.text = content.chapterTitle
        view.addSubview(header)

        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        var status = Self.timeFormatter.string(from: Date())
        if level >= 0 { status += "  电量 \(Int(level * 100))%" }

        let footerY = frame.maxY + 10
        let left = UILabel(frame: CGRect(x: frame.minX, y: footerY, width: frame.width / 2, height: 16))
        left.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        left.textColor = theme.secondary
        left.text = status
        view.addSubview(left)

        let right = UILabel(frame: CGRect(x: frame.midX, y: footerY, width: frame.width / 2, height: 16))
        right.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        right.textColor = theme.secondary
        right.textAlignment = .right
        right.text = "\(content.pageLabel)  " + String(format: "%.1f%%", content.progress * 100)
        view.addSubview(right)
    }
}
