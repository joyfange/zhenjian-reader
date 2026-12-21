import UIKit
import Photos

/// 书里的一张插图：文件路径 + 用到它的章节（封面等没有）
struct BookImageItem: Hashable {
    let path: String
    let chapters: [Int]
}

/// 看图背景：自动 → 白底 → 黑底 → 自动
private enum ViewerBackground: Int {
    case auto, white, black

    var title: String {
        switch self {
        case .auto: "自动"
        case .white: "白底"
        case .black: "黑底"
        }
    }

    var next: ViewerBackground { ViewerBackground(rawValue: (rawValue + 1) % 3) ?? .auto }
}

/// 全书插图浏览（参照 Reeden）：黑底全屏、左右滑动看全书插图、顶部「第几张 / 共几张」，
/// 底部工具栏：旋转、背景（自动 / 白底 / 黑底）、全部（全书插图网格）、定位原文、关闭、保存。
/// 单击隐藏 / 显示工具栏，双击放大，双指缩放，下拉关闭。
final class BookImageViewer: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    private var items: [BookImageItem]
    private var index: Int
    /// 定位原文：返回 true 表示已跳转（关闭浏览）；false 弹提示
    private let locate: (BookImageItem) -> Bool
    private var rotations: [Int: Int] = [:]
    private var background = ViewerBackground.auto
    private var backgroundButton: UIButton?
    private var chromeHidden = false

    private lazy var collection: UICollectionView = {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        let view = UICollectionView(frame: .zero, collectionViewLayout: layout)
        view.isPagingEnabled = true
        view.backgroundColor = .clear
        view.showsHorizontalScrollIndicator = false
        view.contentInsetAdjustmentBehavior = .never
        view.register(ZoomImageCell.self, forCellWithReuseIdentifier: "cell")
        view.dataSource = self
        view.delegate = self
        return view
    }()
    private let counter = PaddingLabel()
    private let toolbar = UIStackView()
    private let toolbarBackground = UIView()
    private let toast = PaddingLabel()
    private var didScrollToStart = false
    private var panStart: CGPoint = .zero

    init(items: [BookImageItem], index: Int, locate: @escaping (BookImageItem) -> Bool) {
        self.items = items
        self.index = min(max(index, 0), max(items.count - 1, 0))
        self.locate = locate
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalPresentationCapturesStatusBarAppearance = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var prefersStatusBarHidden: Bool { chromeHidden }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.addSubview(collection)

        counter.font = .systemFont(ofSize: 12, weight: .medium)
        counter.textColor = .white
        counter.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        counter.insets = UIEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)
        counter.layer.cornerRadius = 11
        counter.clipsToBounds = true
        view.addSubview(counter)

        toolbarBackground.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        toolbarBackground.layer.cornerRadius = 10
        toolbarBackground.layer.cornerCurve = .continuous
        view.addSubview(toolbarBackground)
        toolbar.axis = .horizontal
        toolbar.spacing = 0
        toolbar.distribution = .fillProportionally
        let buttons: [(String, String, Selector)] = [
            ("旋转", "arrow.clockwise", #selector(rotate)),
            ("自动", "paintpalette", #selector(cycleBackground)),
            ("全部", "square.grid.2x2", #selector(showAll)),
            ("定位原文", "scope", #selector(locateOriginal)),
            ("关闭", "xmark", #selector(close)),
            ("保存", "square.and.arrow.down", #selector(save)),
        ]
        for (title, icon, action) in buttons {
            let button = toolButton(title: title, icon: icon, action: action)
            if action == #selector(cycleBackground) { backgroundButton = button }
            toolbar.addArrangedSubview(button)
        }
        view.addSubview(toolbar)

        toast.font = .systemFont(ofSize: 13)
        toast.textColor = .label
        toast.backgroundColor = .systemBackground
        toast.insets = UIEdgeInsets(top: 9, left: 16, bottom: 9, right: 16)
        toast.layer.cornerRadius = 10
        toast.clipsToBounds = true
        toast.alpha = 0
        view.addSubview(toast)

        let tap = UITapGestureRecognizer(target: self, action: #selector(toggleChrome))
        tap.cancelsTouchesInView = false
        collection.addGestureRecognizer(tap)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        view.addGestureRecognizer(pan)
        updateCounter()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bounds = view.bounds
        let insets = view.safeAreaInsets
        collection.frame = bounds
        (collection.collectionViewLayout as? UICollectionViewFlowLayout)?.itemSize = bounds.size
        collection.collectionViewLayout.invalidateLayout()
        let counterSize = counter.intrinsicContentSize
        counter.frame = CGRect(x: (bounds.width - counterSize.width) / 2, y: insets.top + 64,
                               width: counterSize.width, height: 22)
        // 工具栏：右下角一条深色半透明圆角条
        let fitting = toolbar.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        let barWidth = min(bounds.width - 24, max(fitting.width, 270))
        let barFrame = CGRect(x: bounds.width - barWidth - 16, y: bounds.height - insets.bottom - 44 - 50,
                              width: barWidth, height: 50)
        toolbarBackground.frame = barFrame
        toolbar.frame = barFrame.insetBy(dx: 6, dy: 0)
        if !didScrollToStart, bounds.width > 0 {
            didScrollToStart = true
            collection.layoutIfNeeded()
            collection.contentOffset = CGPoint(x: CGFloat(index) * bounds.width, y: 0)
            applyBackground()
        }
    }

    private func toolButton(title: String, icon: String, action: Selector) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .regular))
        config.imagePlacement = .top
        config.imagePadding = 2
        config.baseForegroundColor = .white
        config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6)
        var attributed = AttributedString(title)
        attributed.font = .systemFont(ofSize: 13)
        config.attributedTitle = attributed
        let button = UIButton(configuration: config)
        button.addTarget(self, action: action, for: .touchUpInside)
        return button
    }

    // MARK: 数据

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { items.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "cell", for: indexPath) as! ZoomImageCell
        cell.fitInsets = UIEdgeInsets(top: view.safeAreaInsets.top, left: 0, bottom: view.safeAreaInsets.bottom, right: 0)
        cell.configure(path: items[indexPath.item].path, rotation: rotations[indexPath.item] ?? 0)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        collectionView.bounds.size
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        let width = max(scrollView.bounds.width, 1)
        let newIndex = min(max(Int((scrollView.contentOffset.x / width).rounded()), 0), max(items.count - 1, 0))
        guard newIndex != index else { return }
        index = newIndex
        updateCounter()
        applyBackground()
    }

    private func updateCounter() {
        counter.text = items.isEmpty ? "" : "\(index + 1) / \(items.count)"
        view.setNeedsLayout()
    }

    private var currentCell: ZoomImageCell? {
        collection.cellForItem(at: IndexPath(item: index, section: 0)) as? ZoomImageCell
    }

    // MARK: 工具栏

    @objc private func toggleChrome() {
        chromeHidden.toggle()
        UIView.animate(withDuration: 0.2) {
            self.toolbar.alpha = self.chromeHidden ? 0 : 1
            self.toolbarBackground.alpha = self.chromeHidden ? 0 : 1
            self.counter.alpha = self.chromeHidden ? 0 : 1
            self.setNeedsStatusBarAppearanceUpdate()
        }
    }

    @objc private func rotate() {
        let value = ((rotations[index] ?? 0) + 1) % 4
        rotations[index] = value
        currentCell?.setRotation(value, animated: true)
    }

    /// 背景：自动（按图片决定，深色透明图用白底，其余黑底）→ 白底 → 黑底
    @objc private func cycleBackground() {
        background = background.next
        if var config = backgroundButton?.configuration {
            var attributed = AttributedString(background.title)
            attributed.font = .systemFont(ofSize: 13)
            config.attributedTitle = attributed
            backgroundButton?.configuration = config
        }
        applyBackground()
    }

    private func applyBackground() {
        let color: UIColor
        switch background {
        case .white:
            color = .white
        case .black:
            color = .black
        case .auto:
            if items.indices.contains(index), let image = ReaderImageCache.image(at: items[index].path),
               image.hasTransparency, image.isMostlyDark {
                color = .white
            } else {
                color = .black
            }
        }
        UIView.animate(withDuration: 0.2) { self.view.backgroundColor = color }
    }

    @objc private func showAll() {
        let grid = BookImageGridController(items: items, selected: index) { [weak self] picked in
            guard let self else { return }
            self.index = picked
            self.collection.contentOffset = CGPoint(x: CGFloat(picked) * self.collection.bounds.width, y: 0)
            self.updateCounter()
            self.applyBackground()
        }
        let navigation = UINavigationController(rootViewController: grid)
        navigation.modalPresentationStyle = .fullScreen
        present(navigation, animated: true)
    }

    @objc private func locateOriginal() {
        guard items.indices.contains(index) else { return }
        if locate(items[index]) {
            dismiss(animated: false)
        } else {
            showToast("未在正文中找到这张插图")
        }
    }

    @objc private func close() {
        dismiss(animated: true)
    }

    @objc private func save() {
        guard items.indices.contains(index), let image = UIImage(contentsOfFile: items[index].path) else { return }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard status == .authorized || status == .limited else {
                        self.showToast("没有相册权限，请在系统设置里允许")
                        return
                    }
                    UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
                    self.showToast("已保存到相册")
                }
            }
        }
    }

    private func showToast(_ text: String) {
        toast.text = text
        let size = toast.intrinsicContentSize
        toast.frame = CGRect(x: 20, y: toolbar.frame.minY - size.height - 8, width: size.width, height: size.height)
        view.bringSubviewToFront(toast)
        UIView.animate(withDuration: 0.2) { self.toast.alpha = 1 }
        UIView.animate(withDuration: 0.25, delay: 1.6, options: []) { self.toast.alpha = 0 }
    }

    // MARK: 下拉关闭

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        let translation = recognizer.translation(in: view)
        switch recognizer.state {
        case .began:
            panStart = collection.center
        case .changed:
            collection.center = CGPoint(x: panStart.x, y: panStart.y + max(translation.y, 0))
            let progress = min(max(translation.y, 0) / max(view.bounds.height / 2, 1), 1)
            view.alpha = 1 - progress * 0.6
        case .ended, .cancelled:
            if translation.y > 120 || recognizer.velocity(in: view).y > 900 {
                dismiss(animated: true)
            } else {
                UIView.animate(withDuration: 0.25) {
                    self.collection.center = self.panStart
                    self.view.alpha = 1
                }
            }
        default:
            break
        }
    }
}

extension BookImageViewer: UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        if let cell = currentCell, cell.isZoomed { return false }
        let velocity = pan.velocity(in: view)
        return velocity.y > 0 && abs(velocity.y) > abs(velocity.x) * 1.5
    }
}

// MARK: - 单张（可缩放、可旋转）

private final class ZoomImageCell: UICollectionViewCell, UIScrollViewDelegate {
    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private var image: UIImage?
    private var rotation = 0
    /// 图片放在状态栏和底部横条之间
    var fitInsets: UIEdgeInsets = .zero

    var isZoomed: Bool { scrollView.zoomScale > 1.01 }

    override init(frame: CGRect) {
        super.init(frame: frame)
        scrollView.delegate = self
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 5
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        contentView.addSubview(scrollView)
        imageView.contentMode = .scaleAspectFit
        scrollView.addSubview(imageView)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(path: String, rotation: Int) {
        image = ReaderImageCache.image(at: path) ?? UIImage(contentsOfFile: path)
        imageView.image = image
        self.rotation = rotation
        scrollView.zoomScale = 1
        setNeedsLayout()
    }

    func setRotation(_ value: Int, animated: Bool) {
        rotation = value
        scrollView.setZoomScale(1, animated: false)
        if animated {
            UIView.animate(withDuration: 0.25) { self.layoutImage() }
        } else {
            layoutImage()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollView.frame = contentView.bounds
        if scrollView.zoomScale <= 1.01 { layoutImage() }
    }

    /// 按旋转后的方向把图片完整放进屏幕
    private func layoutImage() {
        let bounds = scrollView.bounds
        guard let image, image.size.width > 0, image.size.height > 0, bounds.width > 0 else { return }
        let sideways = rotation % 2 == 1
        let visual = sideways ? CGSize(width: image.size.height, height: image.size.width) : image.size
        let area = CGRect(origin: .zero, size: bounds.size).inset(by: fitInsets)
        let scale = min(area.width / visual.width, area.height / visual.height)
        let fitted = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        imageView.transform = .identity
        imageView.bounds = CGRect(origin: .zero, size: fitted)
        imageView.transform = CGAffineTransform(rotationAngle: CGFloat(rotation) * .pi / 2)
        scrollView.contentSize = bounds.size
        imageView.center = CGPoint(x: area.midX, y: area.midY)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        let size = scrollView.contentSize
        let bounds = scrollView.bounds.size
        imageView.center = CGPoint(x: max(size.width, bounds.width) / 2, y: max(size.height, bounds.height) / 2)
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
}

// MARK: - 全书插图网格

private final class BookImageGridController: UICollectionViewController {
    private let items: [BookImageItem]
    private let selected: Int
    private let onPick: (Int) -> Void

    init(items: [BookImageItem], selected: Int, onPick: @escaping (Int) -> Void) {
        self.items = items
        self.selected = selected
        self.onPick = onPick
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 6
        layout.minimumLineSpacing = 6
        layout.sectionInset = UIEdgeInsets(top: 8, left: 12, bottom: 24, right: 12)
        super.init(collectionViewLayout: layout)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "全书插图"
        collectionView.backgroundColor = .systemGroupedBackground
        collectionView.register(ThumbCell.self, forCellWithReuseIdentifier: "thumb")
        navigationItem.leftBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "arrow.left"), style: .plain,
                                                           target: self, action: #selector(back))
        let count = UILabel()
        count.text = "\(items.count)"
        count.font = .systemFont(ofSize: 13)
        count.textColor = .secondaryLabel
        navigationItem.rightBarButtonItem = UIBarButtonItem(customView: count)
        navigationController?.navigationBar.prefersLargeTitles = false
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = (collectionView.bounds.width - 24 - 12) / 3
        (collectionViewLayout as? UICollectionViewFlowLayout)?.itemSize = CGSize(width: floor(width), height: floor(width * 1.1))
    }

    @objc private func back() { dismiss(animated: true) }

    override func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { items.count }

    override func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "thumb", for: indexPath) as! ThumbCell
        cell.configure(path: items[indexPath.item].path, selected: indexPath.item == selected)
        return cell
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        onPick(indexPath.item)
        dismiss(animated: true)
    }
}

private final class ThumbCell: UICollectionViewCell {
    private let imageView = UIImageView()
    private var path: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.layer.cornerRadius = 6
        imageView.backgroundColor = .secondarySystemFill
        contentView.addSubview(imageView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        imageView.frame = contentView.bounds
    }

    func configure(path: String, selected: Bool) {
        self.path = path
        imageView.image = nil
        imageView.layer.borderWidth = selected ? 2 : 0
        imageView.layer.borderColor = UIColor.label.cgColor
        let size = CGSize(width: 240, height: 264)
        DispatchQueue.global(qos: .userInitiated).async {
            let thumb = UIImage(contentsOfFile: path)?.preparingThumbnail(of: size)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if self.path == path { self.imageView.image = thumb }
                }
            }
        }
    }
}

/// 带内边距的标签（页码胶囊、提示）
final class PaddingLabel: UILabel {
    var insets = UIEdgeInsets.zero

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: insets))
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + insets.left + insets.right, height: size.height + insets.top + insets.bottom)
    }
}

private extension UIImage {
    var hasTransparency: Bool {
        guard let alpha = cgImage?.alphaInfo else { return false }
        return alpha == .first || alpha == .last || alpha == .premultipliedFirst || alpha == .premultipliedLast
    }

    /// 缩到 8×8 看平均亮度（只算不透明像素）
    var isMostlyDark: Bool {
        guard let cgImage else { return false }
        var pixels = [UInt8](repeating: 0, count: 8 * 8 * 4)
        guard let context = CGContext(data: &pixels, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 8, height: 8))
        var total: CGFloat = 0
        var count: CGFloat = 0
        for i in stride(from: 0, to: pixels.count, by: 4) where pixels[i + 3] > 40 {
            let a = CGFloat(pixels[i + 3]) / 255
            total += (CGFloat(pixels[i]) * 0.299 + CGFloat(pixels[i + 1]) * 0.587 + CGFloat(pixels[i + 2]) * 0.114) / 255 / a
            count += 1
        }
        return count > 0 && total / count < 0.35
    }
}
