import SwiftUI
import UIKit

// MARK: - 共享状态

/// 开书 / 合书动画需要的书架信息：每本书封面在窗口里的位置、动画期间要藏起的封面、书架截图
@MainActor
final class BookTransitionCenter: ObservableObject {
    static let shared = BookTransitionCenter()

    /// 动画进行中藏起书架上的这本书（动画里那本就是它）
    @Published var hiddenBookID: UUID?

    private var coverFrames: [UUID: CGRect] = [:]
    /// 打开书时的书架截图（这本书的位置是空的），合书时垫在下面
    var shelfSnapshot: UIImage?
    /// 同一时刻的系统级截图视图（和屏幕像素完全一致，玻璃材质、搜索框不会变色）；优先用它垫底
    var shelfReplica: UIView?
    /// 打开的这本书的封面图
    var coverImage: UIImage?
    /// 阅读页第一页已经显示
    var readerReady = false

    func record(_ frame: CGRect, for id: UUID) {
        coverFrames[id] = frame
    }

    func forget(_ id: UUID) {
        coverFrames.removeValue(forKey: id)
    }

    /// 书在屏幕上可见时返回它的封面位置
    func visibleFrame(for id: UUID, in bounds: CGRect) -> CGRect? {
        guard let frame = coverFrames[id], frame.width > 4, frame.height > 4 else { return nil }
        let visible = frame.intersection(bounds)
        guard !visible.isNull, visible.width * visible.height > frame.width * frame.height * 0.5 else { return nil }
        return frame
    }
}

/// 书架封面：登记位置；开合动画进行中暂时藏起
struct BookTransitionSource: ViewModifier {
    let id: UUID
    @ObservedObject private var center = BookTransitionCenter.shared

    func body(content: Content) -> some View {
        content
            .opacity(center.hiddenBookID == id ? 0 : 1)
            .background {
                GeometryReader { proxy in
                    let frame = proxy.frame(in: .global)
                    Color.clear
                        .onAppear { center.record(frame, for: id) }
                        .onChange(of: frame) { _, newValue in center.record(newValue, for: id) }
                }
            }
    }
}

extension View {
    func bookTransitionSource(_ id: UUID) -> some View {
        modifier(BookTransitionSource(id: id))
    }
}

// MARK: - 动画模型

/// 一个进度 p 描述整本书：0 = 合上停在书架封面处，1 = 打开铺满屏幕。
/// 打开与合上是同一个模型正反播放：书从封面大小长到整屏，同时封面以左侧书脊为轴向外翻开。
enum BookFlipCurve {
    static let openDuration: TimeInterval = 0.6
    static let closeDuration: TimeInterval = 0.52
    static let maxAngle: CGFloat = .pi * 0.58

    static func clamp(_ value: CGFloat) -> CGFloat { min(max(value, 0), 1) }

    static func segment(_ p: CGFloat, from start: CGFloat, to end: CGFloat) -> CGFloat {
        clamp((p - start) / (end - start))
    }

    static func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

    static func mix(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
        CGRect(x: mix(a.minX, b.minX, t), y: mix(a.minY, b.minY, t),
               width: mix(a.width, b.width, t), height: mix(a.height, b.height, t))
    }

    /// 打开：两头慢
    static func easeInOut(_ t: CGFloat) -> CGFloat {
        let x = clamp(t)
        return x * x * (3 - 2 * x)
    }

    /// 合上：起手快、落下轻
    static func easeOut(_ t: CGFloat) -> CGFloat {
        let x = 1 - clamp(t)
        return 1 - x * x * x
    }
}

/// 动画舞台：底色、书页（纸或阅读页截图）、书脊阴影、绕书脊翻转的封面
@MainActor
final class BookFlipStage: UIView {
    private let backdrop = UIView()
    private let page: UIView
    private let spineShade = CAGradientLayer()
    private let cover = CALayer()
    private let coverShade = CALayer()
    private let closedFrame: CGRect
    private let openFrame: CGRect
    private let closedRadius: CGFloat
    private let openRadius: CGFloat
    private let backdropAlpha: CGFloat

    init(bounds: CGRect, closedFrame: CGRect, openFrame: CGRect, openRadius: CGFloat,
         page: UIView, coverImage: UIImage?, backdropColor: UIColor, backdropAlpha: CGFloat) {
        self.page = page
        self.closedFrame = closedFrame
        self.openFrame = openFrame
        self.closedRadius = 6
        self.openRadius = openRadius
        self.backdropAlpha = backdropAlpha
        super.init(frame: bounds)
        isUserInteractionEnabled = false
        backgroundColor = .clear

        backdrop.frame = self.bounds
        backdrop.backgroundColor = backdropColor
        backdrop.alpha = 0
        addSubview(backdrop)

        page.transform = .identity
        page.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        page.bounds = CGRect(origin: .zero, size: bounds.size)
        page.layer.cornerCurve = .continuous
        page.layer.masksToBounds = true
        addSubview(page)

        spineShade.colors = [UIColor.black.withAlphaComponent(0.45).cgColor, UIColor.black.withAlphaComponent(0).cgColor]
        spineShade.startPoint = CGPoint(x: 0, y: 0.5)
        spineShade.endPoint = CGPoint(x: 1, y: 0.5)
        spineShade.opacity = 0
        layer.addSublayer(spineShade)

        cover.anchorPoint = CGPoint(x: 0, y: 0.5)
        cover.isDoubleSided = false
        cover.masksToBounds = true
        cover.cornerCurve = .continuous
        if let cgImage = coverImage?.cgImage {
            cover.contents = cgImage
            cover.contentsGravity = .resizeAspectFill
            cover.contentsScale = coverImage?.scale ?? UIScreen.main.scale
        } else {
            cover.backgroundColor = UIColor(red: 0.36, green: 0.3, blue: 0.5, alpha: 1).cgColor
        }
        coverShade.backgroundColor = UIColor.black.cgColor
        coverShade.opacity = 0
        cover.addSublayer(coverShade)
        layer.addSublayer(cover)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 进度 p 时各图层的取值；摆放与关键帧动画共用
    private func values(at p: CGFloat) -> [(CALayer, String, Any)] {
        let frame = BookFlipCurve.mix(closedFrame, openFrame, BookFlipCurve.segment(p, from: 0, to: 1))
        let unfold = BookFlipCurve.segment(p, from: 0.03, to: 0.85)
        let radius = BookFlipCurve.mix(closedRadius, openRadius, BookFlipCurve.segment(p, from: 0, to: 0.5))
        let scaleX = max(frame.width / max(bounds.width, 1), 0.001)
        let scaleY = max(frame.height / max(bounds.height, 1), 0.001)
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let size = CGRect(origin: .zero, size: frame.size)

        var rotation = CATransform3DIdentity
        rotation.m34 = -1 / 850
        rotation = CATransform3DRotate(rotation, -BookFlipCurve.maxAngle * unfold, 0, 1, 0)
        let coverOpacity = 1 - BookFlipCurve.segment(p, from: 0.8, to: 0.95)
        let shade = 0.2 * (1 - cos(BookFlipCurve.maxAngle * unfold)) / (1 - cos(BookFlipCurve.maxAngle))
        // 书脊阴影不再压在纸面上：以前翻开途中纸面左侧会被压暗一截（最多约 8%），
        // 看起来像纸色先发灰、动画结束再变亮。阴影只留在封面自己身上（coverShade）。
        let spine: CGFloat = 0
        let spineWidth = min(frame.width * 0.2, frame.width)

        return [
            (backdrop.layer, "opacity", NSNumber(value: Float(backdropAlpha * BookFlipCurve.segment(p, from: 0.05, to: 0.7)))),
            (page.layer, "position", NSValue(cgPoint: center)),
            (page.layer, "transform", NSValue(caTransform3D: CATransform3DMakeScale(scaleX, scaleY, 1))),
            (page.layer, "cornerRadius", NSNumber(value: Double(radius / scaleX))),
            (spineShade, "bounds", NSValue(cgRect: CGRect(x: 0, y: 0, width: spineWidth, height: frame.height))),
            (spineShade, "position", NSValue(cgPoint: CGPoint(x: frame.minX + spineWidth / 2, y: frame.midY))),
            (spineShade, "opacity", NSNumber(value: Float(spine))),
            (cover, "bounds", NSValue(cgRect: size)),
            (cover, "position", NSValue(cgPoint: CGPoint(x: frame.minX, y: frame.midY))),
            (cover, "transform", NSValue(caTransform3D: rotation)),
            (cover, "opacity", NSNumber(value: Float(coverOpacity))),
            (cover, "cornerRadius", NSNumber(value: Double(radius))),
            (coverShade, "bounds", NSValue(cgRect: size)),
            (coverShade, "position", NSValue(cgPoint: CGPoint(x: frame.width / 2, y: frame.height / 2))),
            (coverShade, "opacity", NSNumber(value: Float(shade))),
        ]
    }

    func apply(_ p: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (layer, keyPath, value) in values(at: p) { layer.setValue(value, forKeyPath: keyPath) }
        CATransaction.commit()
    }

    /// 预先采样成关键帧交给渲染进程播放，主线程忙着排版时也不掉帧
    func play(from start: CGFloat, to end: CGFloat, duration: TimeInterval, completion: @escaping @MainActor () -> Void) {
        let opening = end > start
        let sampleCount = 60
        let samples = (0...sampleCount).map { index -> [(CALayer, String, Any)] in
            let t = CGFloat(index) / CGFloat(sampleCount)
            let eased = opening ? BookFlipCurve.easeInOut(t) : BookFlipCurve.easeOut(t)
            return values(at: BookFlipCurve.mix(start, end, eased))
        }
        let keyTimes = (0...sampleCount).map { NSNumber(value: Double($0) / Double(sampleCount)) }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock {
            MainActor.assumeIsolated { completion() }
        }
        for (layer, keyPath, value) in samples[sampleCount] { layer.setValue(value, forKeyPath: keyPath) }
        for column in samples[0].indices {
            let (layer, keyPath, _) = samples[0][column]
            let animation = CAKeyframeAnimation(keyPath: keyPath)
            animation.values = samples.map { $0[column].2 }
            animation.keyTimes = keyTimes
            animation.duration = duration
            animation.calculationMode = .linear
            layer.add(animation, forKey: "bookFlip.\(column)")
        }
        CATransaction.commit()
    }
}

// MARK: - 打开书

/// 开书动画播完、阅读页也排好后才拿掉动画层
@MainActor
private final class RevealGate {
    var animationDone = false
    var contentReady = false
    /// 阅读页截图已经贴到纸面上
    var pageCaptured = false
}

@MainActor
enum BookOpener {
    private static var overlay: UIWindow?
    private static var generation = 0
    /// 开书动画结束、阅读页真正露出来（阅读页这时才调亮度）
    static let didFinishOpen = Notification.Name("ZhenjianReaderDidFinishOpen")
    /// 翻书动画开始播放（阅读页跟着动画同步调亮度）
    static let willPlayOpen = Notification.Name("ZhenjianReaderWillPlayOpen")
    static var isAnimating: Bool { overlay != nil }

    /// 播放开书动画；书不在屏幕上或开启了「减弱动态效果」时直接呈现
    static func open(bookID: UUID, coverImage: UIImage?, paperColor: UIColor, present: @escaping () -> Void) {
        let center = BookTransitionCenter.shared
        finish()
        center.readerReady = false
        guard let window = keyWindow() else {
            present()
            return
        }
        let bounds = window.bounds
        guard !UIAccessibility.isReduceMotionEnabled,
              let scene = window.windowScene,
              let frame = center.visibleFrame(for: bookID, in: bounds) else {
            center.shelfSnapshot = snapshot(of: window, rect: bounds)
            center.shelfReplica = window.snapshotView(afterScreenUpdates: false)
            center.coverImage = coverImage
            present()
            return
        }
        // v0.61.0 开书「闪一下」的根源：以前先显示（透明的）动画层、藏起书架上的封面，32ms 以后才截书架垫到动画层底下。
        // 录屏里点书后约 17–83ms（4 帧）书架上所有玻璃控件（搜索框、继续阅读卡片、筛选胶囊、底部标签栏）整体变了一下色
        // （标签栏 RGB 254,254,245 → 254,248,238 → 回来），这段时间看到的是底下正在重画的真实书架，然后才被截图盖住。
        // 现在第一帧就先把此刻屏幕上的书架原样复制（afterScreenUpdates: false，不触发重画，和屏幕逐像素一致）垫在最底下，
        // 底下的书架怎么重画、藏封面、弹出阅读页都看不到。复制里那本书的封面被动画里的纸面盖住（纸面从封面大小长到整屏，始终比封面大）
        let firstShelf = window.snapshotView(afterScreenUpdates: false)
        generation += 1
        let token = generation
        let cover = coverImage ?? snapshot(of: window, rect: frame)
        center.coverImage = cover


        let host = UIWindow(windowScene: scene)
        host.frame = bounds
        host.windowLevel = .normal + 1
        host.backgroundColor = .clear
        // 动画层管着状态栏：开头和书架一样显示，翻书时淡出，到阅读页（隐藏状态栏）时不再一下子消失
        let root = BookOverlayRootController()
        root.view.backgroundColor = .clear
        host.rootViewController = root
        if let firstShelf {
            firstShelf.frame = root.view.bounds
            firstShelf.isUserInteractionEnabled = false
            root.view.addSubview(firstShelf)
        }

        let paper = UIView(frame: bounds)
        paper.backgroundColor = paperColor
        let stage = BookFlipStage(bounds: bounds, closedFrame: frame, openFrame: bounds, openRadius: 0,
                                  page: paper, coverImage: cover, backdropColor: paperColor, backdropAlpha: 0)
        root.view.addSubview(stage)
        stage.apply(0)
        host.isHidden = false
        overlay = host
        center.hiddenBookID = bookID

        Task { @MainActor in
            // 等书架刷新（这本书已藏起）后截图，垫在动画下面，再呈现阅读页
            try? await Task.sleep(nanoseconds: 32_000_000)
            guard token == generation, overlay === host else { return }
            // 用系统级截图视图垫底：和真实界面逐像素一致。
            // 以前用 drawHierarchy 画成图片，玻璃材质（搜索框、底栏）画出来偏暗，开书时就像先暗一下、合书后再亮回来
            center.shelfSnapshot = snapshot(of: window, rect: bounds)
            if let replica = window.snapshotView(afterScreenUpdates: true) {
                // 这一份（封面已藏起）留给合书动画垫底；开书动画底下已经有第一帧的书架，不再换
                center.shelfReplica = replica
                if firstShelf == nil {
                    replica.frame = root.view.bounds
                    replica.isUserInteractionEnabled = false
                    root.view.insertSubview(replica, at: 0)
                }
            } else if firstShelf == nil, let shelf = center.shelfSnapshot {
                let shelfView = UIImageView(image: shelf)
                shelfView.frame = root.view.bounds
                root.view.insertSubview(shelfView, at: 0)
            }
            present()

            // 先等阅读页排好并截图贴到纸面上，再开始翻书：翻开过程中纸面就是真正的内容，
            // 动画结束直接换成阅读页（不先出现纯色再淡入），排版也不会挤在动画里造成卡顿
            let gate = RevealGate()
            var waited = 0
            while waited < 40, !center.readerReady, token == generation {
                try? await Task.sleep(nanoseconds: 30_000_000)
                waited += 1
            }
            guard token == generation, overlay === host else { return }
            if center.readerReady {
                try? await Task.sleep(nanoseconds: 16_000_000)
                if let pageView = window.snapshotView(afterScreenUpdates: true) {
                    pageView.frame = paper.bounds
                    paper.addSubview(pageView)
                    gate.pageCaptured = true
                    gate.contentReady = true
                }
            }
            NotificationCenter.default.post(name: willPlayOpen, object: nil)
            UIView.animate(withDuration: BookFlipCurve.openDuration * 0.6, delay: BookFlipCurve.openDuration * 0.2) {
                root.hidesStatusBar = true
                root.setNeedsStatusBarAppearanceUpdate()
            }
            stage.play(from: 0, to: 1, duration: BookFlipCurve.openDuration) {
                gate.animationDone = true
                reveal(gate, host: host, token: token)
            }
            guard !gate.contentReady else { return }
            // 阅读页排得慢：动画照常播放，排好后淡出动画层
            while waited < 150, !center.readerReady, token == generation {
                try? await Task.sleep(nanoseconds: 30_000_000)
                waited += 1
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
            gate.contentReady = true
            reveal(gate, host: host, token: token)
        }
    }

    private static func reveal(_ gate: RevealGate, host: UIWindow, token: Int) {
        guard gate.animationDone, gate.contentReady, token == generation, overlay === host else { return }
        if gate.pageCaptured {
            finish()
            return
        }
        UIView.animate(withDuration: 0.16, delay: 0, options: [.curveEaseOut]) {
            host.alpha = 0
        } completion: { _ in
            MainActor.assumeIsolated {
                if overlay === host { finish() }
            }
        }
    }

    static func finish() {
        let wasAnimating = overlay != nil
        if wasAnimating { BookTransitionCenter.shared.hiddenBookID = nil }
        overlay?.isHidden = true
        overlay?.rootViewController = nil
        overlay = nil
        if wasAnimating { NotificationCenter.default.post(name: didFinishOpen, object: nil) }
    }

    static func keyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
    }

    static func snapshot(of view: UIView, rect: CGRect) -> UIImage? {
        guard rect.width > 1, rect.height > 1, view.bounds.width > 1 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = view.window?.screen.scale ?? UIScreen.main.scale
        // 用标准动态范围截图：扩展范围（HDR）的截图在支持高亮度的屏幕上会比实际界面更亮或更暗
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: rect.size, format: format).image { _ in
            view.drawHierarchy(in: CGRect(x: -rect.minX, y: -rect.minY, width: view.bounds.width, height: view.bounds.height),
                               afterScreenUpdates: true)
        }
    }
}

/// 开书动画层的根控制器：状态栏随动画淡出
final class BookOverlayRootController: UIViewController {
    var hidesStatusBar = false
    override var prefersStatusBarHidden: Bool { hidesStatusBar }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
}

// MARK: - 合上书

/// 当前阅读页的合书控制器：左边缘右滑、返回按钮都走同一段合书动画
@MainActor
enum BookCloser {
    static weak var active: ReaderCloseGesture.Controller?
    /// 合书动画开始（阅读页借此提前恢复亮度）
    static let willClose = Notification.Name("ZhenjianReaderWillClose")

    /// 能播合书动画就播放并返回 true
    @discardableResult
    static func close() -> Bool {
        active?.closeBook() ?? false
    }
}

/// 阅读页全屏呈现时：从左边缘向右拖，整页跟手缩小，松手后缩回书架上的封面并合上
struct ReaderCloseGesture: UIViewControllerRepresentable {
    let bookID: UUID
    let paperColor: UIColor
    let onClose: () -> Void

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.bookID = bookID
        controller.paperColor = paperColor
        controller.onClose = onClose
        controller.install()
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.uninstall()
    }

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        var bookID = UUID()
        var paperColor: UIColor = .systemBackground
        var onClose: (() -> Void)?

        private var pan: UIScreenEdgePanGestureRecognizer?
        private weak var host: UIViewController?
        private var underlay: UIView?
        private var dim: UIView?
        private var isBusy = false

        override func loadView() {
            view = UIView(frame: .zero)
            view.isUserInteractionEnabled = false
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            install()
        }

        func install() {
            guard pan == nil, view.window != nil else { return }
            var top: UIViewController = self
            while let parent = top.parent { top = parent }
            let gesture = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            gesture.edges = .left
            gesture.delegate = self
            top.view.addGestureRecognizer(gesture)
            pan = gesture
            host = top
            BookCloser.active = self
        }

        func uninstall() {
            if let pan { pan.view?.removeGestureRecognizer(pan) }
            pan = nil
            removeUnderlay()
            if BookCloser.active === self { BookCloser.active = nil }
        }

        // 翻页的拖动等它失败后才开始：从边缘起手归合书，其余照常翻页
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer is UIPanGestureRecognizer && otherGestureRecognizer !== gestureRecognizer
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard !isBusy, let host, host.presentedViewController == nil else { return false }
            return true
        }

        @objc private func handlePan(_ gesture: UIScreenEdgePanGestureRecognizer) {
            guard let hostView = host?.view else { return }
            let translation = max(gesture.translation(in: hostView.superview ?? hostView).x, 0)
            let width = max(hostView.bounds.width, 1)
            let progress = min(translation / width, 1)
            switch gesture.state {
            case .began:
                prepareUnderlay()
                applyDrag(progress: progress, translation: translation)
            case .changed:
                applyDrag(progress: progress, translation: translation)
            case .ended:
                let velocity = gesture.velocity(in: hostView.superview ?? hostView).x
                if progress > 0.3 || velocity > 700 {
                    finishClose()
                } else {
                    cancelDrag()
                }
            case .cancelled, .failed:
                cancelDrag()
            default:
                break
            }
        }

        /// 阅读页下面垫上书架截图（全屏呈现时真正的书架已移出窗口）
        private func prepareUnderlay() {
            guard underlay == nil, let hostView = host?.view, let window = hostView.window else { return }
            var topLevel: UIView = hostView
            while let superview = topLevel.superview, superview !== window { topLevel = superview }
            let container = UIView(frame: window.bounds)
            container.isUserInteractionEnabled = false
            container.backgroundColor = .systemBackground
            if let replica = BookTransitionCenter.shared.shelfReplica {
                replica.removeFromSuperview()
                replica.frame = container.bounds
                replica.isUserInteractionEnabled = false
                container.addSubview(replica)
            } else if let shelf = BookTransitionCenter.shared.shelfSnapshot {
                let imageView = UIImageView(image: shelf)
                imageView.preferredImageDynamicRange = .standard
                imageView.frame = container.bounds
                container.addSubview(imageView)
            }
            let dim = UIView(frame: container.bounds)
            dim.backgroundColor = .black
            // 不压暗书架：合书时书架一直保持原本亮度（压暗再变亮看起来像闪了一下）
            dim.alpha = 0
            container.addSubview(dim)
            window.insertSubview(container, belowSubview: topLevel)
            underlay = container
            self.dim = dim
            hostView.layer.cornerCurve = .continuous
            hostView.layer.masksToBounds = true
        }

        private func removeUnderlay() {
            underlay?.removeFromSuperview()
            underlay = nil
            dim = nil
        }

        private func applyDrag(progress: CGFloat, translation: CGFloat) {
            guard let hostView = host?.view else { return }
            let scale = 1 - 0.16 * progress
            hostView.transform = CGAffineTransform(translationX: translation * 0.55, y: 0).scaledBy(x: scale, y: scale)
            hostView.layer.cornerRadius = 32 * progress / scale
            dim?.alpha = 0
        }

        private func cancelDrag() {
            guard let hostView = host?.view else { return }
            isBusy = true
            UIView.animate(withDuration: 0.4, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                hostView.transform = .identity
                hostView.layer.cornerRadius = 0
                self.dim?.alpha = 0
            } completion: { _ in
                hostView.layer.masksToBounds = false
                self.removeUnderlay()
                self.isBusy = false
            }
        }

        /// 返回按钮调用：从整屏开始合书
        func closeBook() -> Bool {
            guard !isBusy, let host, host.presentedViewController == nil, host.view.window != nil else { return false }
            prepareUnderlay()
            finishClose()
            return true
        }

        private func finishClose() {
            guard let hostView = host?.view, let window = hostView.window else {
                onClose?()
                return
            }
            isBusy = true
            NotificationCenter.default.post(name: BookCloser.willClose, object: nil)
            let center = BookTransitionCenter.shared
            let bounds = window.bounds
            let start = hostView.frame
            let startRadius = hostView.layer.cornerRadius * hostView.transform.a
            let fromFullScreen = abs(start.width - bounds.width) < 1 && abs(start.minX) < 1

            guard !UIAccessibility.isReduceMotionEnabled,
                  center.shelfSnapshot != nil,
                  let target = center.visibleFrame(for: bookID, in: bounds),
                  let pageSnapshot = hostView.snapshotView(afterScreenUpdates: false) else {
                fadeAway(hostView)
                return
            }
            dim?.alpha = 0
            let stage = BookFlipStage(bounds: bounds, closedFrame: target, openFrame: start, openRadius: startRadius,
                                      page: pageSnapshot, coverImage: center.coverImage,
                                      backdropColor: paperColor, backdropAlpha: 0)
            window.addSubview(stage)
            stage.apply(1)
            hostView.alpha = 0
            if let dim, !fromFullScreen {
                // 拖动关闭时书架上的暗层在合书前半段就淡掉，不留到动画结束后再突然变亮
                UIView.animate(withDuration: BookFlipCurve.closeDuration * 0.4, delay: 0, options: [.curveEaseOut]) {
                    dim.alpha = 0
                }
            }
            stage.play(from: 1, to: 0, duration: BookFlipCurve.closeDuration) { [weak self] in
                self?.onClose?()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    stage.removeFromSuperview()
                    self?.removeUnderlay()
                }
            }
        }

        /// 书不在书架可见区域：整页向右滑出后关闭
        private func fadeAway(_ hostView: UIView) {
            UIView.animate(withDuration: 0.28, delay: 0, options: [.curveEaseIn, .beginFromCurrentState]) {
                hostView.transform = CGAffineTransform(translationX: hostView.bounds.width, y: 0)
                self.dim?.alpha = 0
            } completion: { _ in
                self.onClose?()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    self.removeUnderlay()
                }
            }
        }
    }
}
