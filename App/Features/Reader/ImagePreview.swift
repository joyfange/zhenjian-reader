import UIKit

/// 插图大图：黑底全屏，从插图原位置放大展开；双指缩放、双击放大/还原、下拉关闭、右上角关闭、右下角分享保存
final class ImagePreviewController: UIViewController, UIScrollViewDelegate {
    private let image: UIImage
    /// 插图在屏幕上的位置（窗口坐标），用于展开和收回动画
    private let sourceRect: CGRect?
    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private let closeButton = UIButton(type: .system)
    private let shareButton = UIButton(type: .system)
    private var panStart: CGPoint = .zero
    private var didAppear = false

    init(image: UIImage, sourceRect: CGRect?) {
        self.image = image
        self.sourceRect = sourceRect
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalPresentationCapturesStatusBarAppearance = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0)

        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.delegate = self
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 5
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.decelerationRate = .fast
        view.addSubview(scrollView)

        imageView.image = image
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        scrollView.addSubview(imageView)

        let symbol = UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        closeButton.setImage(UIImage(systemName: "xmark", withConfiguration: symbol), for: .normal)
        closeButton.tintColor = .white
        closeButton.addTarget(self, action: #selector(close), for: .touchUpInside)
        closeButton.alpha = 0
        view.addSubview(closeButton)

        shareButton.setImage(UIImage(systemName: "square.and.arrow.up", withConfiguration: symbol), for: .normal)
        shareButton.tintColor = .white
        shareButton.addTarget(self, action: #selector(share), for: .touchUpInside)
        shareButton.alpha = 0
        view.addSubview(shareButton)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        let singleTap = UITapGestureRecognizer(target: self, action: #selector(toggleChrome))
        singleTap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(singleTap)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        view.addGestureRecognizer(pan)

        let press = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        scrollView.addGestureRecognizer(press)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let insets = view.safeAreaInsets
        closeButton.frame = CGRect(x: view.bounds.width - 60, y: max(insets.top, 20) + 4, width: 44, height: 44)
        shareButton.frame = CGRect(x: view.bounds.width - 60, y: view.bounds.height - max(insets.bottom, 16) - 52,
                                   width: 44, height: 44)
        if scrollView.zoomScale == 1 { layoutImage() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didAppear else { return }
        didAppear = true
        layoutImage()
        let target = imageView.frame
        if let sourceRect, sourceRect.width > 1, sourceRect.height > 1 {
            imageView.frame = sourceRect
        } else {
            imageView.alpha = 0
            imageView.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
        }
        UIView.animate(withDuration: 0.32, delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0) {
            self.view.backgroundColor = .black
            self.imageView.transform = .identity
            self.imageView.frame = target
            self.imageView.alpha = 1
            self.closeButton.alpha = 1
            self.shareButton.alpha = 1
        }
    }

    /// 图片按比例放进屏幕，居中
    private func layoutImage() {
        let bounds = view.bounds
        guard image.size.width > 0, image.size.height > 0, bounds.width > 0 else { return }
        let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        imageView.transform = .identity
        imageView.frame = CGRect(origin: .zero, size: size)
        scrollView.contentSize = size
        centerImage()
    }

    private func centerImage() {
        let bounds = scrollView.bounds
        let size = imageView.frame.size
        let x = max((bounds.width - size.width) / 2, 0)
        let y = max((bounds.height - size.height) / 2, 0)
        imageView.frame.origin = CGPoint(x: x, y: y)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        let bounds = scrollView.bounds
        let size = imageView.frame.size
        scrollView.contentInset = UIEdgeInsets(top: max((bounds.height - size.height) / 2, 0),
                                               left: max((bounds.width - size.width) / 2, 0),
                                               bottom: 0, right: 0)
        if scrollView.zoomScale <= 1.001 {
            scrollView.contentInset = .zero
            centerImage()
        } else {
            imageView.frame.origin = .zero
        }
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        if scrollView.zoomScale > 1.01 {
            scrollView.setZoomScale(1, animated: true)
            return
        }
        let point = recognizer.location(in: imageView)
        let scale: CGFloat = 2.5
        let size = CGSize(width: scrollView.bounds.width / scale, height: scrollView.bounds.height / scale)
        scrollView.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                                   width: size.width, height: size.height), animated: true)
    }

    @objc private func toggleChrome() {
        let hidden = closeButton.alpha > 0.5
        UIView.animate(withDuration: 0.2) {
            self.closeButton.alpha = hidden ? 0 : 1
            self.shareButton.alpha = hidden ? 0 : 1
        }
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        share()
    }

    @objc private func share() {
        let controller = UIActivityViewController(activityItems: [image], applicationActivities: nil)
        controller.popoverPresentationController?.sourceView = shareButton
        controller.popoverPresentationController?.sourceRect = shareButton.bounds
        present(controller, animated: true)
    }

    /// 未放大时上下拖动：图片跟手、背景变淡，拖远或甩出就关闭
    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        let translation = recognizer.translation(in: view)
        switch recognizer.state {
        case .began:
            panStart = imageView.center
        case .changed:
            imageView.center = CGPoint(x: panStart.x + translation.x, y: panStart.y + translation.y)
            let progress = min(abs(translation.y) / max(view.bounds.height / 2, 1), 1)
            imageView.transform = CGAffineTransform(scaleX: 1 - progress * 0.25, y: 1 - progress * 0.25)
            view.backgroundColor = UIColor.black.withAlphaComponent(1 - progress * 0.85)
            closeButton.alpha = 1 - progress * 2
            shareButton.alpha = 1 - progress * 2
        case .ended, .cancelled:
            let velocity = recognizer.velocity(in: view).y
            if abs(translation.y) > 120 || abs(velocity) > 900 {
                close()
            } else {
                UIView.animate(withDuration: 0.25, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0) {
                    self.imageView.transform = .identity
                    self.imageView.center = self.panStart
                    self.view.backgroundColor = .black
                    self.closeButton.alpha = 1
                    self.shareButton.alpha = 1
                }
            }
        default:
            break
        }
    }

    @objc private func close() {
        let zoomedOut = scrollView.zoomScale <= 1.01
        UIView.animate(withDuration: 0.26, delay: 0, options: [.curveEaseInOut]) {
            self.view.backgroundColor = UIColor.black.withAlphaComponent(0)
            self.closeButton.alpha = 0
            self.shareButton.alpha = 0
            if zoomedOut, let sourceRect = self.sourceRect, sourceRect.width > 1 {
                self.imageView.transform = .identity
                self.imageView.frame = sourceRect
            } else {
                self.imageView.alpha = 0
            }
        } completion: { _ in
            self.dismiss(animated: false)
        }
    }
}

extension ImagePreviewController: UIGestureRecognizerDelegate {
    /// 只有未放大、且主要是上下方向时才接管拖动
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        guard scrollView.zoomScale <= 1.01 else { return false }
        let velocity = pan.velocity(in: view)
        return abs(velocity.y) > abs(velocity.x)
    }
}
