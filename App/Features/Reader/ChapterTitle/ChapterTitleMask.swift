import UIKit
import CoreImage

// MARK: - 头图蒙版：程序画出的边缘形状（柔边、波浪、撕纸、毛边、笔刷、云烟、山峦）或自选灰度图
//
// 生成一张灰度蒙版（白色保留、黑色透出下面的纸色），绘制方式和 ChapterTitleRenderer 的 grayMask 一样：
// 在 UIKit 坐标里画，裁剪时按同样的方式上下翻转使用。

enum TitleMaskPainter {
    private static let ciContext = CIContext(options: nil)
    private static let previewCache = NSCache<NSString, UIImage>()

    /// 简单的可重复随机数：同一个 seed 每次画出同样的形状
    private struct Random {
        var state: UInt64
        init(_ seed: Int) { state = (UInt64(bitPattern: Int64(seed)) &* 2654435761 &+ 0x9E3779B97F4A7C15) | 1 }
        mutating func next() -> CGFloat {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return CGFloat(state % 1_000_000) / 1_000_000
        }
        mutating func range(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * next() }
    }

    static func isActive(_ mask: TitleHeaderMask) -> Bool {
        switch mask.shape {
        case .none: return false
        case .custom: return !mask.source.isEmpty && TitleAssets.image(mask.source) != nil
        default: return true
        }
    }

    /// 画好的灰度蒙版（像素尺寸 = canvas × scale）；不需要蒙版时返回 nil
    /// topInset：画布上方不属于头图本身的高度（头图顶到屏幕顶边时）：这一段始终保留，形状深度按头图本身的高度算
    static func mask(_ mask: TitleHeaderMask, canvas: CGSize, scale: CGFloat, topInset: CGFloat = 0) -> CGImage? {
        guard isActive(mask), canvas.width > 1, canvas.height > 1 else { return nil }
        let width = Int(ceil(canvas.width * scale)), height = Int(ceil(canvas.height * scale))
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: scale, y: -scale)
        UIGraphicsPushContext(ctx)
        let rect = CGRect(origin: .zero, size: canvas)
        var blur: CGFloat = 0
        let inset = min(max(topInset, 0), canvas.height - 1)
        if mask.shape == .custom {
            // 自选图只铺在头图本身的范围；上方多出的一段保留
            let content = CGRect(x: 0, y: inset, width: canvas.width, height: canvas.height - inset)
            UIColor.white.setFill()
            UIRectFill(rect)
            UIColor.black.setFill()
            UIRectFill(content)
            TitleAssets.image(mask.source)?.draw(in: content)
            if mask.invert {
                ctx.setBlendMode(.difference)
                ctx.setFillColor(UIColor.white.cgColor)
                ctx.fill(content)
                ctx.setBlendMode(.normal)
            }
        } else {
            UIColor.white.setFill()
            UIRectFill(rect)
            let depth = (canvas.height - inset) * CGFloat(min(max(mask.depth, 0.03), 0.7))
            if mask.edge == .bottom || mask.edge == .both {
                blur = cut(mask, in: rect, depth: depth)
            }
            if inset < 0.5, mask.edge == .top || mask.edge == .both {
                ctx.saveGState()
                ctx.translateBy(x: 0, y: canvas.height)
                ctx.scaleBy(x: 1, y: -1)
                // 上边用另一个 seed：上下两条边不会一模一样
                var top = mask
                top.seed = mask.seed &+ 7919
                blur = max(blur, cut(top, in: rect, depth: depth))
                ctx.restoreGState()
            }
        }
        UIGraphicsPopContext()
        guard let image = ctx.makeImage() else { return nil }
        guard blur > 0.2 else { return image }
        return blurred(image, radius: blur * scale)
    }

    /// 在底边画出要透出的黑色区域；返回需要的柔化半径（pt）
    private static func cut(_ mask: TitleHeaderMask, in rect: CGRect, depth: CGFloat) -> CGFloat {
        var random = Random(mask.seed)
        let w = rect.width, h = rect.height
        let black = UIColor.black
        black.setFill()
        black.setStroke()
        switch mask.shape {
        case .none, .custom:
            return 0
        case .soft:
            // 一条直边，靠柔化做出羽化
            UIRectFill(CGRect(x: 0, y: h - depth * 0.5, width: w, height: depth * 0.5 + 1))
            return depth * 0.32
        case .wave:
            let path = UIBezierPath()
            let base = h - depth * 0.5
            let amplitude = depth * 0.38
            let waves = random.range(1.6, 3.2)
            let phase = random.range(0, .pi * 2)
            path.move(to: CGPoint(x: 0, y: h + 1))
            var x: CGFloat = 0
            while x <= w {
                let y = base + amplitude * sin(x / w * waves * .pi * 2 + phase) + amplitude * 0.25 * sin(x / w * waves * 5.1 * .pi + phase * 1.7)
                path.addLine(to: CGPoint(x: x, y: y))
                x += 2
            }
            path.addLine(to: CGPoint(x: w, y: h + 1))
            path.close()
            path.fill()
            return 0.8
        case .torn:
            // 撕纸：大的起伏 + 细碎锯齿，边缘锐利
            let path = UIBezierPath()
            path.move(to: CGPoint(x: 0, y: h + 1))
            var x: CGFloat = 0
            var drift = random.range(0.3, 0.7)
            while x <= w + 1 {
                drift = min(max(drift + random.range(-0.18, 0.18), 0.12), 0.92)
                let jag = random.range(-0.12, 0.12)
                path.addLine(to: CGPoint(x: x, y: h - depth * (drift + jag)))
                x += random.range(3, 11)
            }
            path.addLine(to: CGPoint(x: w + 1, y: h + 1))
            path.close()
            path.fill()
            return 0.35
        case .deckle:
            // 毛边：手工纸那种细密不齐的边
            let path = UIBezierPath()
            path.move(to: CGPoint(x: 0, y: h + 1))
            var x: CGFloat = 0
            while x <= w + 1 {
                let y = h - depth * 0.45 + depth * 0.22 * (random.next() - 0.5) + depth * 0.12 * sin(x * 0.07 + CGFloat(mask.seed))
                path.addLine(to: CGPoint(x: x, y: y))
                x += random.range(1.2, 3)
            }
            path.addLine(to: CGPoint(x: w + 1, y: h + 1))
            path.close()
            path.fill()
            return 0.6
        case .brush:
            // 笔刷：底部一片透出，上面几道长短不一、两头收尖的横向笔触
            UIRectFill(CGRect(x: 0, y: h - depth * 0.28, width: w, height: depth * 0.28 + 1))
            let strokes = 7
            for index in 0..<strokes {
                let t = CGFloat(index) / CGFloat(strokes - 1)
                let y = h - depth * (0.3 + 0.62 * t)
                let thickness = depth * random.range(0.1, 0.22) * (1 - t * 0.45)
                let length = w * random.range(0.25, 0.75) * (1 - t * 0.35)
                let start = random.next() < 0.5 ? random.range(-0.1, 0.25) * w : w - length - random.range(-0.1, 0.25) * w
                let path = UIBezierPath()
                path.move(to: CGPoint(x: start, y: y))
                path.addQuadCurve(to: CGPoint(x: start + length, y: y + thickness * random.range(-0.6, 0.6)),
                                  controlPoint: CGPoint(x: start + length / 2, y: y + thickness * random.range(-1.2, 1.2)))
                path.lineWidth = thickness
                path.lineCapStyle = .round
                path.stroke()
                // 飞白：几道细线
                for _ in 0..<2 {
                    let line = UIBezierPath()
                    let offset = thickness * random.range(-0.9, 0.9)
                    line.move(to: CGPoint(x: start + length * random.range(0.2, 0.5), y: y + offset))
                    line.addLine(to: CGPoint(x: start + length * random.range(0.8, 1.15), y: y + offset + random.range(-1, 1)))
                    line.lineWidth = max(thickness * 0.18, 0.6)
                    line.lineCapStyle = .round
                    line.stroke()
                }
            }
            return 0.9
        case .cloud:
            // 云烟：一排大小不一的圆团，柔化后像烟雾
            UIRectFill(CGRect(x: 0, y: h - depth * 0.42, width: w, height: depth * 0.42 + 1))
            var x: CGFloat = -depth * 0.2
            while x < w + depth * 0.3 {
                let radius = depth * random.range(0.18, 0.42)
                let y = h - depth * random.range(0.35, 0.7)
                UIBezierPath(ovalIn: CGRect(x: x - radius, y: y - radius * 0.8, width: radius * 2, height: radius * 1.6)).fill()
                x += radius * random.range(0.9, 1.5)
            }
            return depth * 0.12
        case .hills:
            // 山峦：两层远近起伏的山脊
            for layer in 0..<2 {
                let path = UIBezierPath()
                path.move(to: CGPoint(x: 0, y: h + 1))
                let peaks = Int(random.range(3, 6))
                let top = layer == 0 ? 0.95 : 0.62
                var points: [CGPoint] = []
                for index in 0...peaks * 2 {
                    let px = w * CGFloat(index) / CGFloat(peaks * 2)
                    let high = index % 2 == 1
                    let py = h - depth * (high ? CGFloat(top) * random.range(0.65, 1) : CGFloat(top) * random.range(0.2, 0.45))
                    points.append(CGPoint(x: px, y: py))
                }
                path.addLine(to: points[0])
                for index in 1..<points.count {
                    let a = points[index - 1], b = points[index]
                    path.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), controlPoint: a)
                }
                if let last = points.last { path.addLine(to: last) }
                path.addLine(to: CGPoint(x: w, y: h + 1))
                path.close()
                if layer == 0 {
                    // 远山半透：保留一半
                    UIColor(white: 0.45, alpha: 1).setFill()
                } else {
                    black.setFill()
                }
                path.fill()
            }
            return 0.6
        }
    }

    private static func blurred(_ image: CGImage, radius: CGFloat) -> CGImage {
        let input = CIImage(cgImage: image)
        let output = input.clampedToExtent().applyingGaussianBlur(sigma: Double(radius)).cropped(to: input.extent)
        guard let result = ciContext.createCGImage(output, from: input.extent, format: .L8,
                                                   colorSpace: CGColorSpaceCreateDeviceGray()) else { return image }
        return result
    }

    /// 编辑页的小样：一块渐变色样张套上蒙版（深色 = 图，浅色 = 纸）
    static func preview(_ mask: TitleHeaderMask, size: CGSize, ink: UIColor, paper: UIColor) -> UIImage {
        let key = "\(mask.shape.rawValue)|\(mask.edge.rawValue)|\(mask.depth)|\(mask.seed)|\(mask.source)|\(mask.invert)|\(size)|\(RGBAColor(ink).hexString)|\(RGBAColor(paper).hexString)" as NSString
        if let cached = previewCache.object(forKey: key) { return cached }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        var sample = mask
        // 小样里边缘画得深一点，看得清形状
        if sample.shape != .custom { sample.depth = max(mask.depth, 0.42) }
        let gray = self.mask(sample, canvas: size, scale: 2)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let ctx = renderer.cgContext
            let rect = CGRect(origin: .zero, size: size)
            paper.setFill()
            UIRectFill(rect)
            ctx.saveGState()
            if let gray {
                ctx.translateBy(x: 0, y: size.height)
                ctx.scaleBy(x: 1, y: -1)
                ctx.clip(to: rect, mask: gray)
                ctx.translateBy(x: 0, y: size.height)
                ctx.scaleBy(x: 1, y: -1)
            }
            let colors = [ink.cgColor, ink.withAlphaComponent(0.7).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1]) {
                ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
            ctx.restoreGState()
        }
        previewCache.setObject(image, forKey: key)
        return image
    }
}
