import UIKit
import Vision

// MARK: - 自动取景：找出图里的人脸（没有人脸时找画面主体），填充裁切时让它落在画面中间

/// 一张图里值得保留的地方
struct TitleSubject: Equatable, Sendable {
    enum Kind: Sendable { case faces, salient, none }
    var kind: Kind
    /// 焦点（占原图宽高的比例，左上角为原点）
    var focus: CGPoint
    /// 要尽量完整保留的范围（同样是比例，左上角为原点）
    var bounds: CGRect

    static let center = TitleSubject(kind: .none, focus: CGPoint(x: 0.5, y: 0.5), bounds: CGRect(x: 0, y: 0, width: 1, height: 1))

    var summary: String {
        switch kind {
        case .faces: return "已对准人脸"
        case .salient: return "没找到人脸，已对准画面主体"
        case .none: return "没找到人脸和主体，按居中裁切"
        }
    }
}

enum TitleSubjectFinder {
    private final class Store: @unchecked Sendable {
        let lock = NSLock()
        var results: [String: TitleSubject] = [:]
    }
    private static let store = Store()

    /// 已经算过的结果（不触发计算，编辑页显示用）
    static func cached(_ key: String) -> TitleSubject? {
        store.lock.lock(); defer { store.lock.unlock() }
        return store.results[key]
    }

    /// 同步计算（渲染在后台线程调用；同一张图只算一次）
    static func subject(for image: UIImage, key: String) -> TitleSubject {
        if let hit = cached(key) { return hit }
        let found = detect(image)
        store.lock.lock()
        if store.results.count > 64 { store.results.removeAll() }
        store.results[key] = found
        store.lock.unlock()
        return found
    }

    /// 后台计算，算好回到主线程
    static func load(_ image: UIImage, key: String, completion: @escaping @MainActor (TitleSubject) -> Void) {
        if let hit = cached(key) {
            Task { @MainActor in completion(hit) }
            return
        }
        let box = TitleRenderBox(image)
        DispatchQueue.global(qos: .userInitiated).async {
            let found = subject(for: box.value, key: key)
            Task { @MainActor in completion(found) }
        }
    }

    private static func detect(_ image: UIImage) -> TitleSubject {
        guard let cg = image.cgImage else { return .center }
        let orientation = cgOrientation(image.imageOrientation)
        let handler = VNImageRequestHandler(cgImage: cg, orientation: orientation, options: [:])
        let faces = VNDetectFaceRectanglesRequest()
        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        do {
            try handler.perform([faces])
        } catch {}
        // Vision 的坐标原点在左下角，换成左上角
        func flip(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: 1 - rect.maxY, width: rect.width, height: rect.height)
        }
        let faceRects = (faces.results ?? [])
            .filter { $0.confidence > 0.5 && $0.boundingBox.width > 0.02 }
            .map { flip($0.boundingBox) }
        if !faceRects.isEmpty {
            // 只取大的脸（合影里远处的小脸不算），合起来当作要保留的范围
            let largest = faceRects.map { $0.width * $0.height }.max() ?? 0
            let main = faceRects.filter { $0.width * $0.height >= largest * 0.25 }
            var union = main[0]
            for rect in main.dropFirst() { union = union.union(rect) }
            // 人脸框只到眉毛：往上多留一点额头和头发，焦点放在眼睛略上
            let padded = CGRect(x: union.minX - union.width * 0.15, y: union.minY - union.height * 0.35,
                                width: union.width * 1.3, height: union.height * 1.55)
                .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            let focus = CGPoint(x: union.midX, y: union.minY + union.height * 0.42)
            return TitleSubject(kind: .faces, focus: focus, bounds: padded)
        }
        do {
            try handler.perform([saliency])
        } catch {}
        if let observation = saliency.results?.first, let objects = observation.salientObjects, !objects.isEmpty {
            var union = flip(objects[0].boundingBox)
            for object in objects.dropFirst() { union = union.union(flip(object.boundingBox)) }
            return TitleSubject(kind: .salient, focus: CGPoint(x: union.midX, y: union.midY), bounds: union)
        }
        return .center
    }
}

extension TitleSubjectFinder {
    fileprivate static func cgOrientation(_ orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}

/// 填充裁切的取景计算（渲染和编辑页的取景框共用）
enum TitleCropMath {
    /// 图片按「填充裁切」画进 rect 时，图片的画法（位置和大小）
    static func fillRect(natural: CGSize, in rect: CGRect, spec: TitleImage, subject: TitleSubject?) -> CGRect {
        guard natural.width > 0, natural.height > 0 else { return rect }
        let zoom = CGFloat(min(max(spec.zoom, 1), 4))
        let scale = max(rect.width / natural.width, rect.height / natural.height) * zoom
        let size = CGSize(width: natural.width * scale, height: natural.height * scale)
        let focus: CGPoint
        switch spec.framing {
        case .anchor:
            let y: CGFloat
            switch spec.anchor {
            case .top: y = 0
            case .center: y = 0.5
            case .bottom: y = 1
            }
            focus = CGPoint(x: 0.5, y: y)
        case .auto:
            focus = (subject ?? .center).focus
        case .manual:
            focus = CGPoint(x: min(max(spec.focusX, 0), 1), y: min(max(spec.focusY, 0), 1))
        }
        var x: CGFloat
        var y: CGFloat
        if spec.framing == .anchor {
            // 和以前一样：水平居中，竖直按对齐贴边（放大时在这个基础上按比例取）
            x = rect.minX - (size.width - rect.width) * focus.x
            y = rect.minY - (size.height - rect.height) * focus.y
        } else {
            // 让焦点尽量落在画面中间，但不露出图片以外的空白
            x = rect.midX - size.width * focus.x
            y = rect.midY - size.height * focus.y
            x = min(max(x, rect.maxX - size.width), rect.minX)
            y = min(max(y, rect.maxY - size.height), rect.minY)
            if spec.framing == .auto, let subject, subject.kind == .faces {
                // 取景框比脸高时，脸往上放一点（头顶留白别太多）：保证整张脸都在框里即可
                let faceTop = y + size.height * subject.bounds.minY
                let faceBottom = y + size.height * subject.bounds.maxY
                if faceBottom - faceTop < rect.height {
                    if faceTop < rect.minY { y += rect.minY - faceTop }
                    if faceBottom > rect.maxY { y -= faceBottom - rect.maxY }
                    y = min(max(y, rect.maxY - size.height), rect.minY)
                }
            }
        }
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// 取景框在原图里的范围（比例）：编辑页把它画在原图上
    static func window(natural: CGSize, frameAspect: CGFloat, spec: TitleImage, subject: TitleSubject?) -> CGRect {
        guard natural.width > 0, natural.height > 0, frameAspect > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let rect = CGRect(x: 0, y: 0, width: 1000, height: 1000 / frameAspect)
        let drawn = fillRect(natural: natural, in: rect, spec: spec, subject: subject)
        return CGRect(x: (rect.minX - drawn.minX) / drawn.width, y: (rect.minY - drawn.minY) / drawn.height,
                      width: rect.width / drawn.width, height: rect.height / drawn.height)
    }

    /// 拖动取景框后对应的焦点：把框的中心当作焦点
    static func focus(forWindowCenter center: CGPoint) -> CGPoint {
        CGPoint(x: min(max(center.x, 0), 1), y: min(max(center.y, 0), 1))
    }
}
