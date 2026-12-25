import SwiftUI
import UIKit

// MARK: - 共享状态

/// 开书 / 合书动画需要的书架信息：每本书封面在屏幕上的位置、动画期间要藏起的封面、书架截图
@MainActor
final class BookTransitionCenter: ObservableObject {
    static let shared = BookTransitionCenter()

    /// 动画进行中藏起的那一个封面（书架格子、系列页格子、详情页各是一个来源，只藏动画里那一个）
    @Published var hiddenSource: String?

    /// v0.61.2 之前唯一的位置来源：SwiftUI GeometryReader 记下的全局坐标。只在它变化时更新，
    /// 详情页和书架格子同一本书共用一个键、长按弹出层出现收起后可能留下旧值，所以现在只作最后的后备
    private var coverFrames: [String: CGRect] = [:]
    /// 每个封面下面垫的一个 UIView：开书、合书时当场换算它在窗口里的位置（不靠上一次布局回调记下的值）
    private var anchors: [String: NSHashTable<BookTransitionAnchorView>] = [:]
    /// 打开的这本书从哪个封面翻开：合书时翻回同一个封面
    weak var openedAnchor: BookTransitionAnchorView?
    /// 开书时封面在屏幕上的位置（书架截图里空出来的就是这里）
    var openedFrame: CGRect?
    var openedBookID: UUID?
    /// 开书时没找到封面、从屏幕中间翻开：合书时翻回中间后淡出
    var openedSynthetic = false
    /// 打开书时的书架截图（这本书的位置是空的），合书时垫在下面
    var shelfSnapshot: UIImage?
    /// 同一时刻的系统级截图视图（和屏幕像素完全一致，玻璃材质、搜索框不会变色）；优先用它垫底
    var shelfReplica: UIView?
    /// 打开的这本书的封面图
    var coverImage: UIImage?
    /// 阅读页第一页已经显示
    var readerReady = false
    /// 开书动画里已经把屏幕亮度调到阅读亮度：这是调之前的系统亮度（阅读页取走后负责在合书时调回去）
    private var brightnessBeforeOpen: CGFloat?

    static func key(_ id: UUID, _ slot: String) -> String { id.uuidString + "|" + slot }

    func record(_ frame: CGRect, for key: String) {
        coverFrames[key] = frame
    }

    func forget(_ id: UUID) {
        let prefix = id.uuidString + "|"
        coverFrames = coverFrames.filter { !$0.key.hasPrefix(prefix) }
    }

    func register(_ anchor: BookTransitionAnchorView, key: String) {
        let table = anchors[key] ?? NSHashTable<BookTransitionAnchorView>.weakObjects()
        table.add(anchor)
        anchors[key] = table
    }

    func unregister(_ anchor: BookTransitionAnchorView, key: String) {
        anchors[key]?.remove(anchor)
    }

    func setBrightnessBeforeOpen(_ value: CGFloat?) { brightnessBeforeOpen = value }

    /// 阅读页出现时取走（只取一次）
    func takeBrightnessBeforeOpen() -> CGFloat? {
        defer { brightnessBeforeOpen = nil }
        return brightnessBeforeOpen
    }

    private func isMostlyVisible(_ frame: CGRect, in bounds: CGRect) -> Bool {
        guard frame.width > 4, frame.height > 4 else { return false }
        let visible = frame.intersection(bounds)
        return !visible.isNull && visible.width * visible.height > frame.width * frame.height * 0.5
    }

    /// 锚点在 window 坐标里的位置。锚点所在的页面被全屏阅读页盖住、暂时移出窗口时，
    /// 换算到它最上层的父视图（铺满屏幕、原点在左上角的页面根视图）
    private func frame(of anchor: BookTransitionAnchorView, in window: UIWindow) -> CGRect? {
        guard !anchor.isHidden, anchor.bounds.width > 1 else { return nil }
        if let own = anchor.window {
            let rect = anchor.convert(anchor.bounds, to: own)
            return own === window ? rect : window.convert(rect, from: own)
        }
        var root: UIView = anchor
        while let parent = root.superview { root = parent }
        guard root !== anchor,
              abs(root.bounds.width - window.bounds.width) < 1, abs(root.bounds.height - window.bounds.height) < 1 else { return nil }
        return anchor.convert(anchor.bounds, to: root)
    }

    /// 开书：在窗口里、当前看得见一大半的封面。先找点的那个来源（slot），再找这本书的其他来源
    func openSource(for id: UUID, slot: String?, in window: UIWindow) -> (frame: CGRect, anchor: BookTransitionAnchorView?)? {
        let slots = ([slot].compactMap { $0 } + ["cell", "detail", "series"]).reduce(into: [String]()) {
            if !$0.contains($1) { $0.append($1) }
        }
        for slot in slots {
            for anchor in anchors[Self.key(id, slot)]?.allObjects ?? [] where anchor.window === window {
                if let rect = frame(of: anchor, in: window), isMostlyVisible(rect, in: window.bounds) {
                    return (rect, anchor)
                }
            }
        }
        // 后备的旧记录只认点的那个封面（v0.64.0）：详情页、系列页有了常驻底部的继续阅读条，封面滚出屏幕时也能开书，
        // 这时不能拿书架格子以前记下的位置（那一页正被详情页盖着）来翻，找不到就从屏幕中间翻开。合书（slot 为 nil）照旧找全部
        let fallbackSlots = slot.map { [$0] } ?? slots
        for slot in fallbackSlots {
            if let rect = coverFrames[Self.key(id, slot)], isMostlyVisible(rect, in: window.bounds) { return (rect, nil) }
        }
        return nil
    }

    /// 合书：翻回开书时的那个封面（当场换算位置）；找不到时用开书时记下的位置
    func closeTarget(for id: UUID, in window: UIWindow) -> CGRect? {
        if let anchor = openedAnchor, openedBookID == id, anchor.bookID == id,
           let rect = frame(of: anchor, in: window), isMostlyVisible(rect, in: window.bounds) {
            return rect
        }
        if openedBookID == id, let rect = openedFrame, isMostlyVisible(rect, in: window.bounds) { return rect }
        return openSource(for: id, slot: nil, in: window)?.frame
    }

    /// 没有封面可翻时用的位置：屏幕中间一本书大小
    static func syntheticFrame(in bounds: CGRect) -> CGRect {
        let width = min(bounds.width * 0.34, 150)
        let height = width / 0.72
        return CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
    }
}

/// 垫在封面下面的定位视图：不画东西、不接触摸，只用来当场换算封面在屏幕上的位置
final class BookTransitionAnchorView: UIView {
    var bookID = UUID()
    private(set) var key = ""

    func update(bookID: UUID, slot: String) {
        let newKey = BookTransitionCenter.key(bookID, slot)
        guard newKey != key else { return }
        if !key.isEmpty { BookTransitionCenter.shared.unregister(self, key: key) }
        self.bookID = bookID
        key = newKey
        BookTransitionCenter.shared.register(self, key: newKey)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

private struct BookTransitionAnchor: UIViewRepresentable {
    let id: UUID
    let slot: String

    func makeUIView(context: Context) -> BookTransitionAnchorView {
        let view = BookTransitionAnchorView(frame: .zero)
        view.update(bookID: id, slot: slot)
        return view
    }

    func updateUIView(_ view: BookTransitionAnchorView, context: Context) {
        view.update(bookID: id, slot: slot)
    }

    static func dismantleUIView(_ view: BookTransitionAnchorView, coordinator: ()) {
        if !view.key.isEmpty { BookTransitionCenter.shared.unregister(view, key: view.key) }
    }
}

/// 书架封面：登记位置；开合动画进行中暂时藏起
struct BookTransitionSource: ViewModifier {
    let id: UUID
    let slot: String
    @ObservedObject private var center = BookTransitionCenter.shared

    func body(content: Content) -> some View {
        let key = BookTransitionCenter.key(id, slot)
        content
            .opacity(center.hiddenSource == key ? 0 : 1)
            .background {
                BookTransitionAnchor(id: id, slot: slot)
                    .allowsHitTesting(false)
                GeometryReader { proxy in
                    let frame = proxy.frame(in: .global)
                    Color.clear
                        .onAppear { center.record(frame, for: key) }
                        .onChange(of: frame) { _, newValue in center.record(newValue, for: key) }
                }
            }
    }
}

extension View {
    /// slot：同一本书在屏幕上可能有几个封面（书架格子 cell、系列页格子 series、详情页 detail），各登记各的
    func bookTransitionSource(_ id: UUID, slot: String = "cell") -> some View {
        modifier(BookTransitionSource(id: id, slot: slot))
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

@MainActor
enum BookOpener {
    private static var overlay: UIWindow?
    private static var generation = 0
    /// 开书动画结束、阅读页真正露出来
    static let didFinishOpen = Notification.Name("ZhenjianReaderDidFinishOpen")
    /// 翻书动画开始播放
    static let willPlayOpen = Notification.Name("ZhenjianReaderWillPlayOpen")
    static var isAnimating: Bool { overlay != nil }

    /// 播放开书动画。
    /// - fromCover：false 时（统计、笔记、搜索、启动时继续阅读）屏幕上没有这本书的封面，直接呈现
    /// - slot：点的是哪一个封面（书架格子、系列页格子、详情页）
    /// - brightness：阅读亮度（跟随系统时为 nil）：在翻书后半段调好，书翻开铺满时已经是阅读亮度
    /// - preparePage：排好阅读页第一页并返回它（铺满屏幕大小的视图）；翻书途中贴到纸面上，书翻开时落在排好的正文上
    static func open(bookID: UUID, slot: String?, fromCover: Bool, coverImage: UIImage?, paperColor: UIColor,
                     brightness: CGFloat?, preparePage: (() -> UIView?)?, present: @escaping () -> Void) {
        let center = BookTransitionCenter.shared
        finish()
        center.readerReady = false
        center.openedAnchor = nil
        center.openedFrame = nil
        center.openedBookID = bookID
        center.openedSynthetic = false
        center.setBrightnessBeforeOpen(nil)
        guard let window = appWindow() else {
            present()
            return
        }
        let bounds = window.bounds
        let source = fromCover ? center.openSource(for: bookID, slot: slot, in: window) : nil
        guard fromCover, !UIAccessibility.isReduceMotionEnabled, let scene = window.windowScene else {
            center.shelfSnapshot = snapshot(of: window, rect: bounds)
            center.shelfReplica = window.snapshotView(afterScreenUpdates: false)
            center.coverImage = coverImage
            present()
            return
        }
        // v0.61.2：从书架、详情页点开时一定翻书。以前封面位置找不到（长按弹出层出现、收起后 GeometryReader 留下的旧值，
        // 或者从详情页回来后格子还记着详情页封面的位置）就直接呈现阅读页、合书时滑出去——录屏里的「长按后直接进书」。
        // 现在开书时当场换算封面下面那个 UIView 的位置；真找不到封面时从屏幕中间翻开（合书时翻回中间并淡出）
        let frame = source?.frame ?? BookTransitionCenter.syntheticFrame(in: bounds)
        center.openedAnchor = source?.anchor
        center.openedFrame = frame
        center.openedSynthetic = source == nil
        let hiddenKey = source?.anchor.map { $0.key }
            ?? source.map { _ in BookTransitionCenter.key(bookID, slot ?? "cell") }

        // v0.61.1 起开书时书架上面什么都不盖，也不动书架（v0.61.0 盖一份书架截图，iOS 26 液态玻璃在截图里颜色不同，就是那一下闪）：
        // 1. 点书的同一帧就开始翻书，动画层只有纸面和封面，周围露出来的就是真书架本身；
        // 2. 纸面长满整屏、把书架完全盖住以后，才藏封面、截书架（留给合书动画）、在下面呈现阅读页；
        // 3. v0.61.2：翻书途中就把第一页排好贴在纸面上（只排版，不碰书架），书翻开时落在正文上，
        //    阅读页在下面就绪后动画层淡出（上下两层内容一样，看不出切换）。不再先出现一整屏空白纸。
        generation += 1
        let token = generation
        // 没有封面图时截屏幕上的封面：不触发重画（afterUpdates: false），书架不会因此变一下
        let cover = coverImage ?? (source != nil ? snapshot(of: window, rect: frame, afterUpdates: false) : nil)
        center.coverImage = cover

        let host = UIWindow(windowScene: scene)
        host.frame = bounds
        host.windowLevel = .normal + 1
        host.backgroundColor = .clear
        // 动画层管着状态栏：开头和书架一样显示，翻书时淡出，到阅读页（隐藏状态栏）时不再一下子消失
        let root = BookOverlayRootController()
        root.view.backgroundColor = .clear
        host.rootViewController = root

        let paper = UIView(frame: bounds)
        paper.backgroundColor = paperColor
        let stage = BookFlipStage(bounds: bounds, closedFrame: frame, openFrame: bounds, openRadius: 0,
                                  page: paper, coverImage: cover, backdropColor: paperColor, backdropAlpha: 0)
        root.view.addSubview(stage)
        stage.apply(0)
        host.isHidden = false
        overlay = host
        let started = CACurrentMediaTime()

        NotificationCenter.default.post(name: willPlayOpen, object: nil)
        UIView.animate(withDuration: BookFlipCurve.openDuration * 0.6, delay: BookFlipCurve.openDuration * 0.2) {
            root.hidesStatusBar = true
            root.setNeedsStatusBarAppearanceUpdate()
        }
        stage.play(from: 0, to: 1, duration: BookFlipCurve.openDuration) {
            Task { @MainActor in
                guard token == generation, overlay === host else { return }
                // 纸面已经盖满整屏：这时才动书架（藏封面、截图），在下面呈现阅读页，屏幕上看不到这些
                center.hiddenSource = hiddenKey
                try? await Task.sleep(nanoseconds: 32_000_000)
                guard token == generation, overlay === host else { return }
                center.shelfSnapshot = snapshot(of: window, rect: bounds)
                center.shelfReplica = window.snapshotView(afterScreenUpdates: true)
                present()
                var waited = 0
                while waited < 150, !center.readerReady, token == generation {
                    try? await Task.sleep(nanoseconds: 30_000_000)
                    waited += 1
                }
                // 第一页画上去再揭开
                try? await Task.sleep(nanoseconds: 50_000_000)
                reveal(host: host, token: token)
            }
        }
        // 先把翻书的第一帧交给渲染进程，再在主线程上排第一页（关键帧动画在渲染进程里播，主线程排版不会让翻书卡住）
        CATransaction.flush()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            guard token == generation, overlay === host else { return }
            if let preparePage, let pageView = preparePage() {
                guard token == generation, overlay === host else { return }
                pageView.frame = paper.bounds
                pageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                pageView.isUserInteractionEnabled = false
                pageView.alpha = 0
                paper.addSubview(pageView)
                UIView.animate(withDuration: 0.14, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                    pageView.alpha = 1
                }
            }
            guard token == generation, overlay === host else { return }
            // 阅读亮度：在翻书的后半段（纸面已经盖住大半个屏幕）慢慢调好，书翻开铺满时正好到位；
            // 不再等正文出现后才调（v0.61.1 录屏里正文出来后屏幕又暗一下）
            if let brightness, let screen = window.windowScene?.screen {
                let target = min(max(brightness, 0.02), 1)
                center.setBrightnessBeforeOpen(screen.brightness)
                let elapsed = CACurrentMediaTime() - started
                let begin = BookFlipCurve.openDuration * 0.35
                let delay = max(begin - elapsed, 0)
                let duration = max(BookFlipCurve.openDuration - max(elapsed, begin), 0.25)
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    guard token == generation else { return }
                    BrightnessRamp.set(target, on: screen, duration: duration)
                }
            }
        }
    }

    private static func reveal(host: UIWindow, token: Int) {
        guard token == generation, overlay === host else { return }
        // 动画层（纸面上已经是排好的第一页，或者阅读页的底色）淡出，下面就是同样的阅读页
        UIView.animate(withDuration: 0.16, delay: 0, options: [.curveEaseOut]) {
            host.alpha = 0
        } completion: { _ in
            MainActor.assumeIsolated {
                if overlay === host { finish() }
            }
        }
    }

    /// 中途取消开书（v0.63.1：私密书架在翻书途中重新隐藏）：动画层收掉，还没呈现的阅读页不再呈现
    static func cancel() {
        generation += 1
        finish()
    }

    static func finish() {
        let wasAnimating = overlay != nil
        if wasAnimating { BookTransitionCenter.shared.hiddenSource = nil }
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

    /// App 的主窗口（书架、阅读页所在的那一个）：不是开书动画层、锁屏层这类临时窗口
    static func appWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let normal = scene?.windows.filter { $0.windowLevel == .normal && !$0.isHidden && $0 !== overlay } ?? []
        return normal.first { $0.isKeyWindow } ?? normal.first ?? keyWindow()
    }

    static func snapshot(of view: UIView, rect: CGRect, afterUpdates: Bool = true) -> UIImage? {
        guard rect.width > 1, rect.height > 1, view.bounds.width > 1 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = view.window?.screen.scale ?? UIScreen.main.scale
        // 用标准动态范围截图：扩展范围（HDR）的截图在支持高亮度的屏幕上会比实际界面更亮或更暗
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: rect.size, format: format).image { _ in
            view.drawHierarchy(in: CGRect(x: -rect.minX, y: -rect.minY, width: view.bounds.width, height: view.bounds.height),
                               afterScreenUpdates: afterUpdates)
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

            // v0.61.2：合书一定翻回去。翻回开书时的那个封面（当场换算位置）；找不到封面时（从统计、笔记打开，
            // 或书已经不在屏幕上）翻回屏幕中间再淡出，不再整页向右滑出去
            let liveTarget = center.closeTarget(for: bookID, in: window)
            let synthetic = liveTarget == nil || (center.openedSynthetic && center.openedBookID == bookID)
            let target = liveTarget ?? BookTransitionCenter.syntheticFrame(in: bounds)
            guard !UIAccessibility.isReduceMotionEnabled,
                  center.shelfSnapshot != nil || center.shelfReplica != nil,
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
                if synthetic {
                    // 书架上没有对应的封面可落：合上的书在原地淡出
                    UIView.animate(withDuration: 0.18, delay: 0.02, options: [.curveEaseOut]) {
                        stage.alpha = 0
                    } completion: { _ in
                        stage.removeFromSuperview()
                        self?.removeUnderlay()
                    }
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        stage.removeFromSuperview()
                        self?.removeUnderlay()
                    }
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
