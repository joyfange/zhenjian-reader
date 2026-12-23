import SwiftUI
import UIKit

// MARK: - 胶囊滑杆（v0.61.0）
//
// 交互参照 Reeden 的排版面板（粗胶囊轨道 + 白色圆钮，两边加减、右边数值），外观是枕简自己的：
// 轨道是一条浅色胶囊，已选的一段用主题强调色淡淡铺上（范围跨过 0 时从 0 铺起，负数往左铺），
// 格数少（≤ 12 格，如首行缩进 0–4 字）时轨道上点出每一格。
//
// 画面全部是 SwiftUI（颜色跟随主题强调色）；手指拖动交给上面一层透明的 UISlider——
// 和系统滑杆一样只在按住圆钮时拖动，在滚动列表里上下滑不会误拖，拖动跟手、不抢滚动。

struct PillTrack: View {
    /// 显示的值（拖动中由外面传入拖动值）
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    /// 读屏用的名称和数值文字
    var accessibilityTitle: String = ""
    var accessibilityValueText: String = ""
    var onBegin: () -> Void = {}
    /// 手指拖到的位置（原始值，未按格取整）
    var onChange: (Double) -> Void
    var onEnd: () -> Void = {}
    /// 读屏「增大 / 减小」
    var onStep: (Int) -> Void = { _ in }

    @Environment(\.colorScheme) private var colorScheme

    static let height: CGFloat = 26
    static let knob: CGFloat = 22
    static let inset: CGFloat = 2

    private var span: Double { max(range.upperBound - range.lowerBound, 0.000_001) }

    private func fraction(_ number: Double) -> CGFloat {
        CGFloat(min(max((number - range.lowerBound) / span, 0), 1))
    }

    /// 格数（用来决定画不画刻度点）
    private var stepCount: Int {
        guard step > 0 else { return 0 }
        return Int((span / step).rounded())
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let knob = Self.knob
            let travel = max(width - knob - Self.inset * 2, 1)
            let knobCenter = Self.inset + knob / 2 + travel * fraction(value)
            // 范围跨过 0（如页眉上边距 -30…60）：从 0 那一点往两边铺
            let origin = range.lowerBound < 0 && range.upperBound > 0 ? fraction(0) : 0
            let originCenter = Self.inset + knob / 2 + travel * origin
            let fillStart = min(knobCenter, originCenter) - knob / 2
            let fillWidth = abs(knobCenter - originCenter) + knob
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08))
                Capsule()
                    .fill(.tint)
                    .opacity(colorScheme == .dark ? 0.42 : 0.3)
                    .frame(width: max(fillWidth, knob), height: Self.height - Self.inset * 2)
                    .offset(x: fillStart)
                if stepCount >= 2 && stepCount <= 12 {
                    ForEach(0...stepCount, id: \.self) { index in
                        let x = Self.inset + knob / 2 + travel * CGFloat(index) / CGFloat(stepCount)
                        Circle()
                            .fill(Color.primary.opacity(0.22))
                            .frame(width: 3, height: 3)
                            .offset(x: x - 1.5)
                    }
                }
                Circle()
                    .fill(colorScheme == .dark ? Color(white: 0.9) : Color.white)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.18), radius: 2.5, y: 1)
                    .frame(width: knob, height: knob)
                    .offset(x: knobCenter - knob / 2)
            }
            .frame(height: Self.height)
            .overlay {
                PillTouchSlider(fraction: Double(fraction(value)), knob: knob, inset: Self.inset,
                                title: accessibilityTitle, valueText: accessibilityValueText,
                                onBegin: onBegin,
                                onChange: { fraction in onChange(range.lowerBound + fraction * span) },
                                onEnd: onEnd, onStep: onStep)
            }
        }
        .frame(height: Self.height)
    }
}

/// 透明的 UISlider：只负责接手指（和系统滑杆一样只在按住圆钮时拖），画面由 PillTrack 画
private struct PillTouchSlider: UIViewRepresentable {
    let fraction: Double
    let knob: CGFloat
    let inset: CGFloat
    let title: String
    let valueText: String
    let onBegin: () -> Void
    let onChange: (Double) -> Void
    let onEnd: () -> Void
    let onStep: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PillHitSlider {
        let slider = PillHitSlider(frame: .zero)
        slider.minimumValue = 0
        slider.maximumValue = 1
        slider.isContinuous = true
        slider.backgroundColor = .clear
        let clear = UIImage()
        slider.setMinimumTrackImage(clear, for: .normal)
        slider.setMaximumTrackImage(clear, for: .normal)
        let thumb = PillHitSlider.clearThumb
        slider.setThumbImage(thumb, for: .normal)
        slider.setThumbImage(thumb, for: .highlighted)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.began(_:)), for: .touchDown)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.ended(_:)),
                         for: [.touchUpInside, .touchUpOutside, .touchCancel])
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        slider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return slider
    }

    func updateUIView(_ slider: PillHitSlider, context: Context) {
        context.coordinator.parent = self
        slider.knob = knob
        slider.inset = inset
        slider.onStep = onStep
        slider.accessibilityLabel = title
        slider.accessibilityValue = valueText
        if !slider.isTracking, abs(Double(slider.value) - fraction) > 0.000_1 {
            slider.value = Float(fraction)
        }
    }

    static func dismantleUIView(_ slider: PillHitSlider, coordinator: Coordinator) {
        // 拖动中被移走：照常收尾（拖动状态、补写最后一格）
        if coordinator.tracking {
            coordinator.tracking = false
            coordinator.parent?.onEnd()
        }
    }

    final class Coordinator: NSObject {
        var parent: PillTouchSlider?
        var tracking = false

        @objc func began(_ slider: UISlider) {
            guard !tracking else { return }
            tracking = true
            parent?.onBegin()
        }

        @objc func changed(_ slider: UISlider) {
            if !tracking {
                tracking = true
                parent?.onBegin()
            }
            parent?.onChange(Double(slider.value))
        }

        @objc func ended(_ slider: UISlider) {
            guard tracking else { return }
            tracking = false
            parent?.onEnd()
        }
    }
}

final class PillHitSlider: UISlider {
    var knob: CGFloat = PillTrack.knob
    var inset: CGFloat = PillTrack.inset
    var onStep: ((Int) -> Void)?

    /// 手指接触区（比画出来的圆钮大一圈）
    static let hitSize: CGFloat = 34

    static let clearThumb: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: hitSize, height: hitSize), format: format).image { _ in }
    }()

    /// 轨道：让「轨道宽 - 接触区宽」正好等于圆钮可以走的距离，圆钮中心和 PillTrack 画的完全重合
    override func trackRect(forBounds bounds: CGRect) -> CGRect {
        let travel = max(bounds.width - knob - inset * 2, 1)
        let width = travel + Self.hitSize
        let minX = inset + knob / 2 - Self.hitSize / 2
        return CGRect(x: minX, y: bounds.midY - 1, width: width, height: 2)
    }

    override func thumbRect(forBounds bounds: CGRect, trackRect rect: CGRect, value: Float) -> CGRect {
        let span = max(maximumValue - minimumValue, 0.000_001)
        let fraction = CGFloat(min(max((value - minimumValue) / span, 0), 1))
        let x = rect.minX + (rect.width - Self.hitSize) * fraction
        return CGRect(x: x, y: bounds.midY - Self.hitSize / 2, width: Self.hitSize, height: Self.hitSize)
    }

    override func accessibilityIncrement() { onStep?(1) }
    override func accessibilityDecrement() { onStep?(-1) }
}

// MARK: - 加减按钮（按住连续加减）

struct PillStepButton: View {
    let systemImage: String
    let enabled: Bool
    let accessibilityTitle: String
    let action: () -> Void

    var body: some View {
        Button {
            action()
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(enabled ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary.opacity(0.45)))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.primary.opacity(enabled ? 0.08 : 0.04)))
                .frame(width: 30, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .disabled(!enabled)
        .accessibilityLabel(accessibilityTitle)
    }
}
