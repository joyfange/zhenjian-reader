import SwiftUI
import UIKit

// MARK: - 9-Slice 拉伸（参照 Reeden 录屏）
//
// 存在这一部分的 CSS 里（和 Reeden 的写法一致）：
//   reeden-background-nine-slice: 上 右 下 左        拉伸区（绿框）离图片四边的距离，图片像素
//   reeden-background-nine-slice-content: 上 右 下 左 内容区（橙框）离图片四边的距离
//   reeden-background-nine-slice-scale: 100%          边饰大小
//   reeden-background-nine-slice-basis: bubble | card 气泡（跟字缩放）/ 卡片（铺满整块）
//   reeden-background-nine-slice-mode: all | horizontal | vertical  拉伸方向

struct NineSlice: Equatable {
    enum Axis: Int { case all = 0, horizontal = 1, vertical = 2 }

    /// 拉伸区离四边的距离：上、右、下、左
    var stretch: [Double]
    /// 内容区离四边的距离：上、右、下、左
    var content: [Double]
    var scale: Double = 100
    var bubble = false
    var axis = Axis.all

    static let keys = ["reeden-background-nine-slice", "reeden-background-nine-slice-content", "reeden-background-nine-slice-scale",
                       "reeden-background-nine-slice-basis", "reeden-background-nine-slice-mode"]

    static func pixelSize(_ image: UIImage) -> CGSize {
        if let cg = image.cgImage { return CGSize(width: cg.width, height: cg.height) }
        return CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
    }

    /// 默认：拉伸区是正中间 1×1，内容区四边各留 20%
    static func defaults(_ size: CGSize) -> NineSlice {
        let w = max(Double(size.width), 2), h = max(Double(size.height), 2)
        let top = (h / 2).rounded(.down), left = (w / 2).rounded(.down)
        let ch = (h * 0.2).rounded(), cw = (w * 0.2).rounded()
        return NineSlice(stretch: [top, w - left - 1, h - top - 1, left], content: [ch, cw, ch, cw])
    }

    static func numbers(_ value: String?) -> [Double]? {
        guard let value else { return nil }
        let list = value.split(whereSeparator: { $0 == " " || $0 == "," })
            .compactMap { Double($0.lowercased().replacingOccurrences(of: "px", with: "")) }
        guard !list.isEmpty else { return nil }
        let t = list[0], r = list.count > 1 ? list[1] : t, b = list.count > 2 ? list[2] : t, l = list.count > 3 ? list[3] : r
        return [t, r, b, l]
    }

    static func read(_ d: CSSDecls, size: CGSize) -> NineSlice {
        var s = defaults(size)
        if let v = numbers(d["reeden-background-nine-slice"]) { s.stretch = v }
        if let v = numbers(d["reeden-background-nine-slice-content"]) { s.content = v }
        if let v = d["reeden-background-nine-slice-scale"],
           let n = Double(v.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)) { s.scale = n }
        if let v = d["reeden-background-nine-slice-basis"]?.lowercased() { s.bubble = v.contains("bubble") }
        switch d["reeden-background-nine-slice-mode"]?.lowercased() ?? "" {
        case "horizontal": s.axis = .horizontal
        case "vertical": s.axis = .vertical
        default: s.axis = .all
        }
        return s.clamped(size)
    }

    static func clear(_ d: inout CSSDecls) {
        for key in keys { d[key] = nil }
    }

    func write(_ d: inout CSSDecls) {
        func join(_ list: [Double]) -> String { list.map { String(Int($0.rounded())) }.joined(separator: " ") }
        d["reeden-background-nine-slice"] = join(stretch)
        d["reeden-background-nine-slice-content"] = join(content)
        d["reeden-background-nine-slice-scale"] = "\(Int(scale.rounded()))%"
        d["reeden-background-nine-slice-basis"] = bubble ? "bubble" : "card"
        d["reeden-background-nine-slice-mode"] = axis == .all ? nil : (axis == .horizontal ? "horizontal" : "vertical")
    }

    // 绝对坐标（像素）
    func contentRect(_ size: CGSize) -> CGRect {
        let w = Double(size.width), h = Double(size.height)
        return CGRect(x: content[3], y: content[0], width: max(w - content[3] - content[1], 1), height: max(h - content[0] - content[2], 1))
    }

    func stretchRect(_ size: CGSize) -> CGRect {
        let w = Double(size.width), h = Double(size.height)
        var x = stretch[3], y = stretch[0]
        var rw = max(w - stretch[3] - stretch[1], 1), rh = max(h - stretch[0] - stretch[2], 1)
        if axis == .horizontal { y = 0; rh = h }
        if axis == .vertical { x = 0; rw = w }
        return CGRect(x: x, y: y, width: rw, height: rh)
    }

    /// 拉伸区大小（显示用）
    func stretchLabel(_ size: CGSize) -> String {
        let r = stretchRect(size)
        return "\(Int(r.width.rounded())) × \(Int(r.height.rounded()))"
    }

    /// 把内容区、拉伸区限制在图片里；内容区（橙框）包住拉伸区（绿框）
    func clamped(_ size: CGSize) -> NineSlice {
        var s = self
        let w = max(Double(size.width), 2), h = max(Double(size.height), 2)
        if s.stretch.count != 4 { s.stretch = NineSlice.defaults(size).stretch }
        if s.content.count != 4 { s.content = NineSlice.defaults(size).content }
        // 内容区至少 2 像素
        var left = min(max(s.content[3], 0), w - 2), right = min(max(w - s.content[1], left + 2), w)
        var top = min(max(s.content[0], 0), h - 2), bottom = min(max(h - s.content[2], top + 2), h)
        if right - left < 2 { left = max(right - 2, 0) }
        if bottom - top < 2 { top = max(bottom - 2, 0) }
        s.content = [top, w - right, h - bottom, left]
        // 拉伸区在内容区里，至少 1 像素
        var sl = min(max(s.stretch[3], left), right - 1), sr = min(max(w - s.stretch[1], sl + 1), right)
        var st = min(max(s.stretch[0], top), bottom - 1), sb = min(max(h - s.stretch[2], st + 1), bottom)
        if sr - sl < 1 { sl = sr - 1 }
        if sb - st < 1 { st = sb - 1 }
        s.stretch = [st, w - sr, h - sb, sl]
        s.scale = min(max(s.scale, 10), 400)
        return s
    }

    /// 排版引擎用的简写：basis 比例 上 右 下 左 方向（basis 0 气泡 · 1 卡片；气泡的比例是「点 / 像素」，卡片是百分比）
    func engineSpec(pointsPerPixel: Double?) -> String {
        let scaleValue = bubble ? (pointsPerPixel ?? 1) : scale
        let head: [Double] = [bubble ? 0 : 1, scaleValue]
        let list: [Double] = head + stretch + [Double(axis.rawValue)]
        return list.map { String(format: "%.4f", $0) }.joined(separator: " ")
    }
}

// MARK: - 绘制（CoreText 坐标，y 向上）

enum NineSliceDrawer {
    /// spec：basis 比例 上 右 下 左 方向（见 NineSlice.engineSpec）
    static func draw(_ image: CGImage, spec: [CGFloat], in rect: CGRect, context: CGContext) {
        guard spec.count >= 6, rect.width > 0.5, rect.height > 0.5 else {
            context.draw(image, in: rect)
            return
        }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let s: CGFloat = spec[0] == 0 ? max(spec[1], 0.0001) : rect.width / max(w, 1) * spec[1] / 100
        let axis = spec.count > 6 ? Int(spec[6]) : 0
        let st = min(max(spec[2], 0), h - 1), sr = min(max(spec[3], 0), w - 1)
        let sb = min(max(spec[4], 0), h - 1), sl = min(max(spec[5], 0), w - 1)

        /// 一个方向上的三段：源（起点、长度）与目标（起点、长度）
        func segments(start a: CGFloat, end b: CGFloat, total: CGFloat, length: CGFloat, sliced: Bool) -> [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            guard sliced else { return [(0, total, 0, length)] }
            var first = a * s, last = b * s
            var middle = length - first - last
            if middle < 0 {
                let k = length / max(first + last, 0.001)
                first *= k
                last *= k
                middle = 0
            }
            var midSource = total - a - b
            var midStart = a
            if midSource < 1 { midSource = 1; midStart = min(a, total - 1) }
            return [(0, a, 0, first), (midStart, midSource, first, middle), (total - b, b, first + middle, last)]
        }

        let columns = segments(start: sl, end: sr, total: w, length: rect.width, sliced: axis != 2)
        let rows = segments(start: st, end: sb, total: h, length: rect.height, sliced: axis != 1)
        context.saveGState()
        context.interpolationQuality = .high
        for row in rows {
            guard row.1 >= 0.5, row.3 > 0.01 else { continue }
            for column in columns {
                guard column.1 >= 0.5, column.3 > 0.01 else { continue }
                let source = CGRect(x: column.0.rounded(), y: row.0.rounded(),
                                    width: max(column.1.rounded(), 1), height: max(row.1.rounded(), 1))
                guard let piece = image.cropping(to: source) else { continue }
                // 目标：从上往下排，CoreText 里上是 maxY；多画 0.5 点盖住接缝
                let target = CGRect(x: rect.minX + column.2, y: rect.maxY - row.2 - row.3,
                                    width: column.3 + 0.5, height: row.3 + 0.5)
                context.draw(piece, in: target)
            }
        }
        context.restoreGState()
    }
}

// MARK: - 居中卡片弹窗

/// 居中的卡片弹窗（颜色、9-Slice、CSS 文本都用它）。用 fullScreenCover 弹出并配 .presentationBackground(.clear)
struct TitleCardDialog<Content: View, Footer: View>: View {
    var title: String? = nil
    var onHelp: (() -> Void)? = nil
    var onClose: (() -> Void)? = nil
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        ZStack {
            Color.black.opacity(0.32).ignoresSafeArea()
            VStack(spacing: 0) {
                if let title {
                    HStack(spacing: 16) {
                        Text(title).font(.title3.weight(.semibold))
                        Spacer()
                        if let onHelp {
                            Button(action: onHelp) {
                                Image(systemName: "questionmark.circle").font(.system(size: 19))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("说明")
                        }
                        if let onClose {
                            Button(action: onClose) {
                                Image(systemName: "xmark").font(.system(size: 17, weight: .medium))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("关闭")
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 20)
                    .padding(.bottom, 10)
                }
                content
                footer
            }
            .frame(maxWidth: 520)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color(uiColor: .systemBackground)))
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 24, y: 8)
            .padding(.horizontal, 14)
            .padding(.vertical, 22)
        }
    }
}

/// 弹窗底部的「次要 + 主要」两个按钮
struct TitleDialogButtons: View {
    let secondary: String
    let primary: String
    let onSecondary: () -> Void
    let onPrimary: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Spacer()
            Button(action: onSecondary) {
                Text(secondary).font(.body.weight(.medium))
                    .padding(.horizontal, 22).padding(.vertical, 11)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            Button(action: onPrimary) {
                Text(primary).font(.body.weight(.semibold)).foregroundStyle(Color(uiColor: .systemBackground))
                    .padding(.horizontal, 22).padding(.vertical, 11)
                    .background(Color.primary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
}

// MARK: - 小控件

/// 胶囊分段（常规 / 边框 / 边距 / CSS）
struct TitleChipTabs: View {
    let options: [(value: Int, title: String)]
    @Binding var selection: Int

    var body: some View {
        HStack(spacing: 10) {
            ForEach(options, id: \.value) { option in
                let selected = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.title)
                        .font(.system(size: 15, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color(uiColor: .systemBackground) : Color.primary)
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(selected ? Color.primary : Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }
}

/// 小分段（气泡 / 卡片、全部 / 水平 / 垂直、整体 / 章名 / 头图）
struct TitleMiniSegmented: View {
    let options: [(value: Int, title: String, dot: Bool)]
    @Binding var selection: Int
    var fill = false
    var height: CGFloat = 32

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let selected = option.value == selection
                Button { withAnimation(.easeOut(duration: 0.18)) { selection = option.value } } label: {
                    HStack(alignment: .top, spacing: 1) {
                        Text(option.title)
                            .font(.system(size: 15, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.primary : Color.secondary)
                        if option.dot {
                            Circle().fill(Color.green).frame(width: 5, height: 5)
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(maxWidth: fill ? .infinity : nil)
                    .frame(height: height - 6)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(uiColor: .systemBackground))
                                .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.07)))
    }
}

/// 棋盘格（透明区域）
struct TitleCheckerboard: View {
    var cell: CGFloat = 8

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.93)))
            let columns = Int(size.width / cell) + 1, rows = Int(size.height / cell) + 1
            var path = Path()
            for row in 0..<rows {
                for column in 0..<columns where (row + column) % 2 == 0 {
                    path.addRect(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell))
                }
            }
            context.fill(path, with: .color(Color(white: 0.84)))
        }
    }
}

// MARK: - 9-Slice 弹窗

struct NineSliceSheet: View {
    let image: UIImage
    let initial: NineSlice
    /// 效果预览：用这一部分的样式排出两段示例文字
    let sample: (NineSlice) -> AnyView
    let onDone: (NineSlice) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var slice: NineSlice
    @State private var effectOpen = true
    @State private var showsHelp = false
    @State private var expanded = false

    init(image: UIImage, initial: NineSlice, sample: @escaping (NineSlice) -> AnyView, onDone: @escaping (NineSlice) -> Void) {
        self.image = image
        self.initial = initial
        self.sample = sample
        self.onDone = onDone
        _slice = State(initialValue: initial)
    }

    private var size: CGSize { NineSlice.pixelSize(image) }

    private func binding(_ path: WritableKeyPath<NineSlice, [Double]>, _ index: Int) -> Binding<Double> {
        Binding(get: { slice[keyPath: path][index] }, set: { value in
            var copy = slice
            copy[keyPath: path][index] = value
            // 改橙框：推着绿框走
            if path == \NineSlice.content {
                let pushed = max(copy.stretch[index], value)
                copy.stretch[index] = pushed
            }
            slice = copy.clamped(size)
        })
    }

    var body: some View {
        TitleCardDialog(title: "9-Slice 拉伸", onHelp: { showsHelp = true }, onClose: { dismiss() }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    effectSection
                    contentSection
                    stretchSection
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }
        } footer: {
            TitleDialogButtons(secondary: "重置", primary: "确定", onSecondary: {
                var fresh = NineSlice.defaults(size)
                fresh.bubble = slice.bubble
                slice = fresh
            }, onPrimary: {
                onDone(slice.clamped(size))
                dismiss()
            })
        }
        .fullScreenCover(isPresented: $showsHelp) {
            NineSliceHelpSheet().presentationBackground(.clear)
        }
        .fullScreenCover(isPresented: $expanded) {
            NineSliceExpandedEditor(image: image, slice: $slice).presentationBackground(.clear)
        }
    }

    // 效果
    private var effectSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("效果").font(.headline)
                Spacer()
                TitleMiniSegmented(options: [(0, "气泡", false), (1, "卡片", false)],
                                   selection: Binding(get: { slice.bubble ? 0 : 1 }, set: { slice.bubble = $0 == 0 }))
                Button { withAnimation(.snappy) { effectOpen.toggle() } } label: {
                    Image(systemName: effectOpen ? "chevron.down" : "chevron.right")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                        .frame(width: 26, height: 30)
                }
                .buttonStyle(.plain)
            }
            if effectOpen {
                Text(slice.bubble ? "图案跟着字号放大缩小，适合给几个字加贴纸、对话气泡" : "图案跟着这一段的宽度放大缩小，适合整段卡片底图")
                    .font(.footnote).foregroundStyle(.secondary)
                sample(slice)
                    .frame(maxWidth: .infinity, minHeight: 200, alignment: .top)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.12), lineWidth: 1))
                    .allowsHitTesting(false)
            }
        }
    }

    // 内容边距
    private var contentSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("内容边距").font(.headline)
                Spacer()
                Button {
                    var copy = slice
                    copy.content = NineSlice.defaults(size).content
                    slice = copy.clamped(size)
                } label: {
                    Image(systemName: "arrow.counterclockwise").font(.system(size: 16)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("重置内容边距")
            }
            NineSliceContentCanvas(image: image, slice: $slice)
                .frame(height: canvasHeight)
            HStack(alignment: .top) {
                Text(slice.bubble ? "把橙框拖到放文字的地方，橙框高度就是一个字；框外的空白会留在文字前后"
                                  : "把橙框拖到放文字的地方，整张图随这一块的宽度缩放")
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button { expanded = true } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.primary.opacity(0.15), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("放大编辑")
            }
            VStack(spacing: 0) {
                ValueSlider(title: "上边距", value: binding(\.content, 0), range: 0...Double(size.height), step: 1,
                            format: { ValueSlider.integer($0) }, compact: true)
                ValueSlider(title: "下边距", value: binding(\.content, 2), range: 0...Double(size.height), step: 1,
                            format: { ValueSlider.integer($0) }, compact: true)
                ValueSlider(title: "左边距", value: binding(\.content, 3), range: 0...Double(size.width), step: 1,
                            format: { ValueSlider.integer($0) }, compact: true)
                ValueSlider(title: "右边距", value: binding(\.content, 1), range: 0...Double(size.width), step: 1,
                            format: { ValueSlider.integer($0) }, compact: true)
                ValueSlider(title: "边饰大小", value: Binding(get: { slice.scale }, set: { slice.scale = $0 }),
                            range: 10...400, step: 1, format: { ValueSlider.integer($0) }, compact: true)
            }
        }
    }

    // 拉伸位置
    private var stretchSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("拉伸位置").font(.headline)
                Text(slice.stretchLabel(size)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                TitleMiniSegmented(options: [(0, "全部", false), (1, "水平", false), (2, "垂直", false)],
                                   selection: Binding(get: { slice.axis.rawValue }, set: { value in
                                       var copy = slice
                                       copy.axis = NineSlice.Axis(rawValue: value) ?? .all
                                       slice = copy.clamped(size)
                                   }))
            }
            NineSliceStretchCanvas(image: image, slice: $slice)
                .frame(height: canvasHeight + 40)
            Text("绿色选区的地方会被拉长。放在没有图案的空白处，图案就不会变形")
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var canvasHeight: CGFloat {
        let ratio = size.height / max(size.width, 1)
        return min(max(300 * ratio, 110), 240)
    }
}

/// 图片在画布里的位置（等比完整显示）
private func fittedRect(_ image: CGSize, in canvas: CGSize, inset: CGFloat = 6) -> CGRect {
    let available = CGSize(width: max(canvas.width - inset * 2, 1), height: max(canvas.height - inset * 2, 1))
    let k = min(available.width / max(image.width, 1), available.height / max(image.height, 1))
    let size = CGSize(width: image.width * k, height: image.height * k)
    return CGRect(x: (canvas.width - size.width) / 2, y: (canvas.height - size.height) / 2, width: size.width, height: size.height)
}

/// 内容边距画布：拖橙框四角、四边改大小，拖框里面整体移动；橙框推着绿框走
struct NineSliceContentCanvas: View {
    let image: UIImage
    @Binding var slice: NineSlice

    private enum Target: Equatable { case corner(Int), edge(Int), move }
    @State private var target: Target?
    @State private var start: NineSlice?

    private var size: CGSize { NineSlice.pixelSize(image) }

    var body: some View {
        GeometryReader { geo in
            let fit = fittedRect(size, in: geo.size)
            let k = fit.width / max(size.width, 1)
            let content = slice.contentRect(size)
            let box = CGRect(x: fit.minX + content.minX * k, y: fit.minY + content.minY * k,
                             width: content.width * k, height: content.height * k)
            let stretch = slice.stretchRect(size)
            let green = CGRect(x: fit.minX + stretch.minX * k, y: fit.minY + stretch.minY * k,
                               width: max(stretch.width * k, 1), height: max(stretch.height * k, 1))
            ZStack(alignment: .topLeading) {
                TitleCheckerboard()
                Image(uiImage: image).resizable().frame(width: fit.width, height: fit.height).offset(x: fit.minX, y: fit.minY)
                // 绿框：被拉长的地方（虚线贯穿整个画布）
                Path { path in
                    if slice.axis != .vertical {
                        for x in [green.minX, green.maxX] {
                            path.move(to: CGPoint(x: x, y: 0))
                            path.addLine(to: CGPoint(x: x, y: geo.size.height))
                        }
                    }
                    if slice.axis != .horizontal {
                        for y in [green.minY, green.maxY] {
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: geo.size.width, y: y))
                        }
                    }
                }
                .stroke(Color.green.opacity(0.75), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                Rectangle().fill(Color.green.opacity(0.12))
                    .frame(width: green.width, height: green.height).offset(x: green.minX, y: green.minY)
                // 橙框：文字所在的位置
                Rectangle().fill(Color.orange.opacity(0.14))
                    .overlay(Rectangle().stroke(Color.orange, lineWidth: 2))
                    .overlay(Text("内容区").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.orange))
                    .frame(width: box.width, height: box.height).offset(x: box.minX, y: box.minY)
                ForEach(0..<4, id: \.self) { index in
                    let point = corner(index, of: box)
                    Circle().fill(Color.orange).frame(width: 13, height: 13)
                        .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                        .offset(x: point.x - 6.5, y: point.y - 6.5)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .local)
                .onChanged { value in
                    if target == nil {
                        start = slice
                        target = hit(value.startLocation, box: box)
                    }
                    guard let target, let start else { return }
                    slice = apply(target, to: start, dx: value.translation.width / max(k, 0.0001),
                                  dy: value.translation.height / max(k, 0.0001))
                }
                .onEnded { _ in
                    target = nil
                    start = nil
                })
        }
    }

    private func corner(_ index: Int, of box: CGRect) -> CGPoint {
        switch index {
        case 0: return CGPoint(x: box.minX, y: box.minY)
        case 1: return CGPoint(x: box.maxX, y: box.minY)
        case 2: return CGPoint(x: box.maxX, y: box.maxY)
        default: return CGPoint(x: box.minX, y: box.maxY)
        }
    }

    private func hit(_ point: CGPoint, box: CGRect) -> Target? {
        for index in 0..<4 {
            let c = corner(index, of: box)
            if hypot(point.x - c.x, point.y - c.y) < 24 { return .corner(index) }
        }
        let tolerance: CGFloat = 14
        let insideX = point.x > box.minX - tolerance && point.x < box.maxX + tolerance
        let insideY = point.y > box.minY - tolerance && point.y < box.maxY + tolerance
        if insideX, abs(point.y - box.minY) < tolerance { return .edge(0) }
        if insideY, abs(point.x - box.maxX) < tolerance { return .edge(1) }
        if insideX, abs(point.y - box.maxY) < tolerance { return .edge(2) }
        if insideY, abs(point.x - box.minX) < tolerance { return .edge(3) }
        if box.contains(point) { return .move }
        return nil
    }

    private func apply(_ target: Target, to start: NineSlice, dx: CGFloat, dy: CGFloat) -> NineSlice {
        let w = Double(size.width), h = Double(size.height)
        var top = start.content[0], right = w - start.content[1], bottom = h - start.content[2], left = start.content[3]
        let x = Double(dx), y = Double(dy)
        switch target {
        case .move:
            let mx = min(max(x, -left), w - right)
            let my = min(max(y, -top), h - bottom)
            left += mx; right += mx; top += my; bottom += my
        case .edge(let edge):
            switch edge {
            case 0: top = min(max(top + y, 0), bottom - 2)
            case 1: right = max(min(right + x, w), left + 2)
            case 2: bottom = max(min(bottom + y, h), top + 2)
            default: left = min(max(left + x, 0), right - 2)
            }
        case .corner(let index):
            if index == 0 || index == 1 { top = min(max(top + y, 0), bottom - 2) } else { bottom = max(min(bottom + y, h), top + 2) }
            if index == 0 || index == 3 { left = min(max(left + x, 0), right - 2) } else { right = max(min(right + x, w), left + 2) }
        }
        var result = start
        result.content = [top.rounded(), (w - right).rounded(), (h - bottom).rounded(), left.rounded()]
        // 橙框必须包住绿框：拖过绿线时推着绿线一起走
        var stretch = result.stretch
        let sw = w - stretch[1] - stretch[3], sh = h - stretch[0] - stretch[2]
        if stretch[3] < left { stretch[3] = left; stretch[1] = max(w - left - sw, 0) }
        if w - stretch[1] > right { stretch[1] = w - right; stretch[3] = max(right - sw, 0) }
        if stretch[0] < top { stretch[0] = top; stretch[2] = max(h - top - sh, 0) }
        if h - stretch[2] > bottom { stretch[2] = h - bottom; stretch[0] = max(bottom - sh, 0) }
        result.stretch = stretch
        return result.clamped(size)
    }
}

/// 拉伸位置画布：拖绿线调整可拉长范围的边界，拖中心圆点整块平移
struct NineSliceStretchCanvas: View {
    let image: UIImage
    @Binding var slice: NineSlice

    private enum Target: Equatable { case vertical(Int), horizontal(Int), move }
    @State private var target: Target?
    @State private var start: NineSlice?

    private var size: CGSize { NineSlice.pixelSize(image) }

    var body: some View {
        GeometryReader { geo in
            let fit = fittedRect(size, in: geo.size, inset: 8)
            let k = fit.width / max(size.width, 1)
            let stretch = slice.stretchRect(size)
            let green = CGRect(x: fit.minX + stretch.minX * k, y: fit.minY + stretch.minY * k,
                               width: max(stretch.width * k, 1), height: max(stretch.height * k, 1))
            let content = slice.contentRect(size)
            let box = CGRect(x: fit.minX + content.minX * k, y: fit.minY + content.minY * k,
                             width: content.width * k, height: content.height * k)
            ZStack(alignment: .topLeading) {
                TitleCheckerboard()
                Image(uiImage: image).resizable().frame(width: fit.width, height: fit.height).offset(x: fit.minX, y: fit.minY)
                Rectangle().fill(Color.black.opacity(0.28)).frame(width: fit.width, height: fit.height).offset(x: fit.minX, y: fit.minY)
                Rectangle().stroke(Color.orange.opacity(0.9), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .background(Rectangle().fill(Color.orange.opacity(0.1)))
                    .frame(width: box.width, height: box.height).offset(x: box.minX, y: box.minY)
                Rectangle().fill(Color.green.opacity(0.22))
                    .frame(width: green.width, height: green.height).offset(x: green.minX, y: green.minY)
                // 绿线贯穿整张图
                Path { path in
                    if slice.axis != .vertical {
                        for x in [green.minX, green.maxX] {
                            path.move(to: CGPoint(x: x, y: fit.minY))
                            path.addLine(to: CGPoint(x: x, y: fit.maxY))
                        }
                    }
                    if slice.axis != .horizontal {
                        for y in [green.minY, green.maxY] {
                            path.move(to: CGPoint(x: fit.minX, y: y))
                            path.addLine(to: CGPoint(x: fit.maxX, y: y))
                        }
                    }
                }
                .stroke(Color.green, lineWidth: 2.5)
                // 线两端的把手
                if slice.axis != .vertical {
                    ForEach(0..<2, id: \.self) { index in
                        let x = index == 0 ? green.minX : green.maxX
                        Capsule().fill(Color.green).frame(width: 14, height: 5).offset(x: x - 7, y: fit.minY - 3)
                        Capsule().fill(Color.green).frame(width: 14, height: 5).offset(x: x - 7, y: fit.maxY - 2)
                    }
                }
                if slice.axis != .horizontal {
                    ForEach(0..<2, id: \.self) { index in
                        let y = index == 0 ? green.minY : green.maxY
                        Capsule().fill(Color.green).frame(width: 5, height: 14).offset(x: fit.minX - 3, y: y - 7)
                        Capsule().fill(Color.green).frame(width: 5, height: 14).offset(x: fit.maxX - 2, y: y - 7)
                    }
                }
                Circle().fill(Color.green).frame(width: 13, height: 13)
                    .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                    .offset(x: green.midX - 6.5, y: green.midY - 6.5)
                if let badge = badgeText {
                    Text(badge).font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Color.green, in: RoundedRectangle(cornerRadius: 5))
                        .offset(x: fit.minX + 4, y: fit.minY + 4)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .local)
                .onChanged { value in
                    if target == nil {
                        start = slice
                        target = hit(value.startLocation, green: green)
                    }
                    guard let target, let start else { return }
                    slice = apply(target, to: start, dx: value.translation.width / max(k, 0.0001),
                                  dy: value.translation.height / max(k, 0.0001))
                }
                .onEnded { _ in
                    target = nil
                    start = nil
                })
        }
    }

    /// 拖动中显示绿线的位置（像素）
    private var badgeText: String? {
        guard let target else { return nil }
        let r = slice.stretchRect(size)
        switch target {
        case .vertical(let index): return String(Int((index == 0 ? r.minX : r.maxX).rounded()))
        case .horizontal(let index): return String(Int((index == 0 ? r.minY : r.maxY).rounded()))
        case .move: return "\(Int(r.minX.rounded())), \(Int(r.minY.rounded()))"
        }
    }

    private func hit(_ point: CGPoint, green: CGRect) -> Target? {
        if hypot(point.x - green.midX, point.y - green.midY) < 22 { return .move }
        var best: (Target, CGFloat)?
        func consider(_ t: Target, _ distance: CGFloat) {
            if distance < 18, distance < (best?.1 ?? .infinity) { best = (t, distance) }
        }
        if slice.axis != .vertical {
            consider(.vertical(0), abs(point.x - green.minX))
            consider(.vertical(1), abs(point.x - green.maxX))
        }
        if slice.axis != .horizontal {
            consider(.horizontal(0), abs(point.y - green.minY))
            consider(.horizontal(1), abs(point.y - green.maxY))
        }
        if let best { return best.0 }
        if green.insetBy(dx: -10, dy: -10).contains(point) { return .move }
        return nil
    }

    private func apply(_ target: Target, to start: NineSlice, dx: CGFloat, dy: CGFloat) -> NineSlice {
        let w = Double(size.width), h = Double(size.height)
        let content = start.contentRect(size)
        let minX = Double(content.minX), maxX = Double(content.maxX), minY = Double(content.minY), maxY = Double(content.maxY)
        var left = start.stretch[3], right = w - start.stretch[1], top = start.stretch[0], bottom = h - start.stretch[2]
        let x = Double(dx), y = Double(dy)
        switch target {
        case .move:
            if start.axis != .vertical {
                let mx = min(max(x, minX - left), maxX - right)
                left += mx; right += mx
            }
            if start.axis != .horizontal {
                let my = min(max(y, minY - top), maxY - bottom)
                top += my; bottom += my
            }
        case .vertical(let index):
            if index == 0 { left = min(max(left + x, minX), right - 1) } else { right = max(min(right + x, maxX), left + 1) }
        case .horizontal(let index):
            if index == 0 { top = min(max(top + y, minY), bottom - 1) } else { bottom = max(min(bottom + y, maxY), top + 1) }
        }
        var result = start
        result.stretch = [top.rounded(), (w - right).rounded(), (h - bottom).rounded(), left.rounded()]
        return result.clamped(size)
    }
}

/// 放大编辑内容边距
struct NineSliceExpandedEditor: View {
    let image: UIImage
    @Binding var slice: NineSlice
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        TitleCardDialog(title: "内容边距", onClose: { dismiss() }) {
            VStack(alignment: .leading, spacing: 12) {
                NineSliceContentCanvas(image: image, slice: $slice)
                    .frame(maxHeight: .infinity)
                Text(slice.bubble ? "把橙框拖到放文字的地方，橙框高度就是一个字；框外的空白会留在文字前后"
                                  : "把橙框拖到放文字的地方，整张图随这一块的宽度缩放")
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20)
        } footer: {
            HStack {
                Spacer()
                Button { dismiss() } label: {
                    Text("完成").font(.body.weight(.semibold)).foregroundStyle(Color(uiColor: .systemBackground))
                        .padding(.horizontal, 22).padding(.vertical, 11)
                        .background(Color.primary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(20)
        }
    }
}

/// 9-Slice 说明
struct NineSliceHelpSheet: View {
    @Environment(\.dismiss) private var dismiss

    private static let sections: [(icon: String, title: String, items: [String])] = [
        ("rectangle.split.1x2", "拉伸模式：哪块可以被拉长", [
            "绿线围出的范围会被拉长，绿线以外的部分原样保留。想让某个角上的花纹完整不变形，就把绿线拖到花纹外面。",
            "拖绿线：调整可拉长范围的边界。绿线贯穿整张图，在离中心远一点的位置更容易拖动。",
            "拖中心圆点：整块范围一起平移，不改变大小。",
            "全部：横向、纵向都可拉伸，适合四角都有装饰的边框。水平：只横向拉伸，高度固定，适合横条花边。垂直：只纵向拉伸，宽度固定，适合竖条花边。",
        ]),
        ("arrow.up.left.and.arrow.down.right.square", "边饰大小：边框画多粗", [
            "控制边框花纹画多粗，和卡片的边饰大小一样：百分比越大边框越粗，越小越细，文字始终排在橙框里，不会压到边框上。气泡高度 = 上下边框 + 一个字高，所以边框变粗时气泡也会变高。",
            "所有气泡用同一个比例，调字号时边框和文字一起放大缩小。",
            "拖滑块或点两端的减号、加号调整，上方预览会实时变化。",
        ]),
        ("square.dashed", "内容边距：文字排在哪", [
            "橙色框是正文里文字所在的位置，框的高度就是一个字高，每个气泡的四角一样大，调大字号时边框和花纹一起放大。",
            "拖橙框四边和四角的圆点改大小，拖框里面整体移动。橙框必须包住绿线，否则长短不同的气泡边距会对不齐：拖过绿线时会推着绿线一起走，画布上的绿色虚线就是它现在的位置（效果选「气泡」的整块高亮除外，橙框可以放在绿线旁边）。",
            "橙框外面的部分也属于气泡：框外是透明空白时，正文里文字前后会空出同样宽的位置，不想留空就把橙框拉到贴住图案。",
            "框越小，边框相对文字越大；框越大，边框越细。",
            "效果选「卡片」时整张图跟着高亮这一块的宽度变大变小：边饰大小 100% 时原图宽度等于高亮块宽度，橙框不再对应一个字高。",
        ]),
    ]

    var body: some View {
        TitleCardDialog(title: "9-Slice 拉伸", onClose: { dismiss() }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("9-Slice 会把背景图切成九块：四个角原样不动，四条边只朝一个方向拉长，中间那块两个方向都拉长。高亮有长有短时，气泡边框上的花纹才不会被拉变形。")
                        Text("下面三块分别决定：可拉伸的范围、边框相对文字的大小、文字的位置。")
                    }
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    ForEach(Self.sections, id: \.title) { section in
                        VStack(alignment: .leading, spacing: 10) {
                            Label(section.title, systemImage: section.icon).font(.subheadline.weight(.semibold))
                            ForEach(section.items, id: \.self) { item in
                                HStack(alignment: .top, spacing: 8) {
                                    Text("•").foregroundStyle(.secondary)
                                    Text(item).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                }
                                .font(.subheadline)
                            }
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
        } footer: {
            EmptyView()
        }
    }
}

// MARK: - CSS 编辑器（语法高亮 + 颜色色块）

/// 让工具栏把内容插到光标处
final class CSSEditorController: ObservableObject {
    weak var textView: UITextView?

    /// 插到光标处；编辑器不在时返回 false
    @discardableResult
    func insert(_ snippet: String) -> Bool {
        guard let textView else { return false }
        let ns = (textView.text ?? "") as NSString
        var range = textView.selectedRange
        if range.location == NSNotFound || range.location > ns.length { range = NSRange(location: ns.length, length: 0) }
        textView.textStorage.replaceCharacters(in: range, with: snippet)
        textView.selectedRange = NSRange(location: range.location + (snippet as NSString).length, length: 0)
        textView.delegate?.textViewDidChange?(textView)
        return true
    }

    /// 光标在一行开头（或空行）
    var atLineStart: Bool {
        guard let textView else { return true }
        let ns = (textView.text ?? "") as NSString
        let location = min(textView.selectedRange.location, ns.length)
        guard location > 0 else { return true }
        let lineRange = ns.lineRange(for: NSRange(location: location, length: 0))
        let before = ns.substring(with: NSRange(location: lineRange.location, length: location - lineRange.location))
        return before.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

struct CSSCodeEditor: UIViewRepresentable {
    @Binding var text: String
    let controller: CSSEditorController
    var palette: TitleColorPalette?
    /// 点颜色色块：范围与原文
    var onColorTap: (NSRange, String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> CSSTextView {
        let view = CSSTextView()
        view.delegate = context.coordinator
        view.palette = palette
        view.text = text
        view.highlight()
        view.onColorTap = onColorTap
        controller.textView = view
        return view
    }

    func updateUIView(_ view: CSSTextView, context: Context) {
        context.coordinator.parent = self
        view.palette = palette
        view.onColorTap = onColorTap
        controller.textView = view
        if view.text != text {
            let selection = view.selectedRange
            view.text = text
            view.highlight()
            let length = (text as NSString).length
            view.selectedRange = NSRange(location: min(selection.location, length), length: 0)
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: CSSCodeEditor
        init(_ parent: CSSCodeEditor) { self.parent = parent }

        func textViewDidChange(_ textView: UITextView) {
            (textView as? CSSTextView)?.highlight()
            if parent.text != textView.text { parent.text = textView.text }
        }
    }
}

final class CSSTextView: UITextView {
    var onColorTap: ((NSRange, String) -> Void)?
    var palette: TitleColorPalette?
    private let cssStorage: NSTextStorage
    private var swatches: [UIButton] = []
    private var colors: [(range: NSRange, text: String, color: UIColor)] = []

    static let codeFont = UIFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    private static let propertyColor = UIColor.systemBlue
    private static let numberColor = UIColor(red: 0.66, green: 0.47, blue: 0.05, alpha: 1)
    private static let stringColor = UIColor.systemGreen
    private static let placeholderColor = UIColor.systemPurple
    private static let commentColor = UIColor.secondaryLabel

    private static let propertyPattern = try? NSRegularExpression(pattern: #"(?:^|[;{\s])(-{0,2}[a-zA-Z][-a-zA-Z0-9]*)\s*:"#, options: [.anchorsMatchLines])
    private static let numberPattern = try? NSRegularExpression(pattern: #"(?<![-#\w.])-?\d*\.?\d+(?:px|em|rem|%|deg|ms|s|vh|vw|pt)?(?![\w])"#)
    private static let functionPattern = try? NSRegularExpression(pattern: #"([a-zA-Z-]+)\("#)
    private static let stringPattern = try? NSRegularExpression(pattern: #""[^"\n]*"|'[^'\n]*'"#)
    private static let placeholderPattern = try? NSRegularExpression(pattern: #"\{[a-zA-Z]+(?:\|a:[0-9.]+)?\}"#)
    private static let colorPattern = try? NSRegularExpression(pattern: #"#[0-9a-fA-F]{8}\b|#[0-9a-fA-F]{6}\b|#[0-9a-fA-F]{3,4}\b|rgba?\([^)]*\)|hsla?\([^)]*\)|\{(?:textColor|backgroundColor|primaryColor|accentColor|mutedColor|roleColor)(?:\|a:[0-9.]+)?\}"#)
    private static let commentPattern = try? NSRegularExpression(pattern: #"/\*[\s\S]*?\*/"#)

    init() {
        let storage = NSTextStorage()
        let manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        manager.addTextContainer(container)
        cssStorage = storage
        super.init(frame: .zero, textContainer: container)
        backgroundColor = .clear
        font = Self.codeFont
        autocorrectionType = .no
        autocapitalizationType = .none
        smartQuotesType = .no
        smartDashesType = .no
        smartInsertDeleteType = .no
        spellCheckingType = .no
        textContainerInset = UIEdgeInsets(top: 10, left: 6, bottom: 10, right: 6)
        typingAttributes = [.font: Self.codeFont, .foregroundColor: UIColor.label]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func highlight() {
        let string = cssStorage.string as NSString
        let full = NSRange(location: 0, length: string.length)
        let source = cssStorage.string
        cssStorage.beginEditing()
        cssStorage.setAttributes([.font: Self.codeFont, .foregroundColor: UIColor.label], range: full)
        func paint(_ pattern: NSRegularExpression?, group: Int = 0, _ color: UIColor) {
            guard let pattern else { return }
            for match in pattern.matches(in: source, range: full) {
                let range = match.range(at: group)
                guard range.location != NSNotFound else { continue }
                cssStorage.addAttribute(.foregroundColor, value: color, range: range)
            }
        }
        paint(Self.numberPattern, Self.numberColor)
        paint(Self.functionPattern, group: 1, Self.propertyColor)
        paint(Self.propertyPattern, group: 1, Self.propertyColor)
        paint(Self.placeholderPattern, Self.placeholderColor)
        paint(Self.stringPattern, Self.stringColor)
        paint(Self.commentPattern, Self.commentColor)
        // 颜色：前面留出色块的位置
        var found: [(range: NSRange, text: String, color: UIColor)] = []
        let currentPalette = palette
        for match in Self.colorPattern?.matches(in: source, range: full) ?? [] {
            guard match.range.location > 0 else { continue }
            let text = string.substring(with: match.range)
            var color: UIColor?
            if text.hasPrefix("{") {
                if let parsed = TitleCSS.titleColor(text) {
                    color = currentPalette.map { parsed.resolve($0) } ?? UIColor.systemPurple
                }
            } else {
                color = HTMLAttributedConverter.parseColor(text)
            }
            guard let color else { continue }
            let previous = string.character(at: match.range.location - 1)
            // 行首的颜色不加色块（没有前一个字可以留位置）
            guard previous != 10 && previous != 13 else { continue }
            cssStorage.addAttribute(.kern, value: 16, range: NSRange(location: match.range.location - 1, length: 1))
            found.append((range: match.range, text: text, color: color))
        }
        cssStorage.endEditing()
        colors = found
        typingAttributes = [.font: Self.codeFont, .foregroundColor: UIColor.label]
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        placeSwatches()
    }

    private func placeSwatches() {
        while swatches.count < colors.count {
            let button = UIButton(type: .custom)
            button.layer.cornerRadius = 2
            button.layer.borderWidth = 0.5
            button.layer.borderColor = UIColor.separator.cgColor
            button.addTarget(self, action: #selector(swatchTapped(_:)), for: .touchUpInside)
            addSubview(button)
            swatches.append(button)
        }
        for (index, button) in swatches.enumerated() {
            guard index < colors.count else {
                button.isHidden = true
                continue
            }
            let item = colors[index]
            let glyphs = layoutManager.glyphRange(forCharacterRange: NSRange(location: item.range.location, length: 1), actualCharacterRange: nil)
            let rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
            button.isHidden = false
            button.tag = index
            button.backgroundColor = item.color
            button.frame = CGRect(x: rect.minX + textContainerInset.left - 13, y: rect.midY + textContainerInset.top - 5, width: 10, height: 10)
        }
    }

    @objc private func swatchTapped(_ sender: UIButton) {
        guard sender.tag < colors.count else { return }
        let item = colors[sender.tag]
        onColorTap?(item.range, item.text)
    }
}
