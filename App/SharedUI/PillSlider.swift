import SwiftUI
import UIKit

// MARK: - 胶囊滑杆（v0.61.0，v0.61.1 重画）
//
// 交互参照 Reeden 的排版面板（粗胶囊轨道 + 白色圆钮，两边加减、右边数值），外观是枕简自己的：
// 一条安静的浅色胶囊轨道，没有彩色进度条（v0.61.1）；格数少（≤ 12 格，如首行缩进 0–4 字）时轨道上点出每一格；
// 范围跨过 0（如页眉上边距 -30…60）时在 0 的位置刻一道短线。圆钮中间一颗主题色小点。
//
// v0.61.1 根因修复：v0.61.0 在画面上面叠了一层「透明的」系统 UISlider 来接手指。iOS 26 的 UISlider 是新的液态玻璃滑杆，
// 空图片的轨道会被当成没设，按住、拖动和面板移动时系统自己的彩色轨道和玻璃圆钮会冒出来，
// 在每条滑杆周围画出一条彩色长条。现在接手指的是一个什么都不画的 UIControl（PillHitControl），
// 系统滑杆的任何画面都不可能再出现；行为和系统滑杆一样：只有按住圆钮才拖，点轨道不跳，在滚动列表里上下滑不误拖。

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
    var onMove: (Double) -> Void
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
            let crossesZero = range.lowerBound < 0 && range.upperBound > 0
            let zeroX = Self.inset + knob / 2 + travel * fraction(0)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08))
                if stepCount >= 2 && stepCount <= 12 {
                    ForEach(0...stepCount, id: \.self) { index in
                        let x = Self.inset + knob / 2 + travel * CGFloat(index) / CGFloat(stepCount)
                        Circle()
                            .fill(Color.primary.opacity(0.22))
                            .frame(width: 3, height: 3)
                            .offset(x: x - 1.5)
                    }
                } else if crossesZero {
                    Capsule()
                        .fill(Color.primary.opacity(0.22))
                        .frame(width: 1.5, height: 10)
                        .offset(x: zeroX - 0.75)
                }
                Circle()
                    .fill(colorScheme == .dark ? Color(white: 0.9) : Color.white)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5))
                    .overlay(Circle().fill(.tint).frame(width: 6, height: 6))
                    .shadow(color: .black.opacity(0.18), radius: 2.5, y: 1)
                    .frame(width: knob, height: knob)
                    .offset(x: knobCenter - knob / 2)
            }
            .frame(height: Self.height)
            .overlay {
                PillTouchArea(fraction: Double(fraction(value)), knob: knob, inset: Self.inset,
                              title: accessibilityTitle, valueText: accessibilityValueText,
                              onBegin: onBegin,
                              onMove: { fraction in onMove(range.lowerBound + fraction * span) },
                              onEnd: onEnd, onStep: onStep)
            }
        }
        .frame(height: Self.height)
    }
}

/// 接手指的一层：什么都不画的 UIControl（画面全部由 PillTrack 画）
private struct PillTouchArea: UIViewRepresentable {
    let fraction: Double
    let knob: CGFloat
    let inset: CGFloat
    let title: String
    let valueText: String
    let onBegin: () -> Void
    let onMove: (Double) -> Void
    let onEnd: () -> Void
    let onStep: (Int) -> Void

    func makeUIView(context: Context) -> PillHitControl {
        let control = PillHitControl(frame: .zero)
        control.backgroundColor = .clear
        control.isOpaque = false
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return control
    }

    func updateUIView(_ control: PillHitControl, context: Context) {
        control.knob = knob
        control.inset = inset
        control.onBegin = onBegin
        control.onMove = onMove
        control.onEnd = onEnd
        control.onStep = onStep
        control.accessibilityLabel = title
        control.accessibilityValue = valueText
        // 拖动中位置由手指决定，不被外面的值拉回去
        if !control.isDragging { control.fraction = fraction }
    }

    static func dismantleUIView(_ control: PillHitControl, coordinator: ()) {
        // 拖动中被移走：照常收尾（拖动状态、补写最后一格）
        control.finishDragIfNeeded()
    }
}

/// 只接手指、不画任何东西的滑杆控件：按住圆钮（含周围一圈）才开始拖，点轨道其他地方不跳
final class PillHitControl: UIControl {
    var knob: CGFloat = PillTrack.knob
    var inset: CGFloat = PillTrack.inset
    /// 当前位置（0…1）
    var fraction: Double = 0
    var onBegin: (() -> Void)?
    var onMove: ((Double) -> Void)?
    var onEnd: (() -> Void)?
    var onStep: ((Int) -> Void)?
    private(set) var isDragging = false
    /// 按下点和圆钮中心的水平距离（拖动时圆钮不会跳到手指正下方）
    private var grabOffset: CGFloat = 0

    /// 手指接触区（比画出来的圆钮大一圈）
    static let hitSize: CGFloat = 40

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var travel: CGFloat { max(bounds.width - knob - inset * 2, 1) }

    private func knobCenterX(_ value: Double) -> CGFloat {
        inset + knob / 2 + travel * CGFloat(min(max(value, 0), 1))
    }

    /// 这一点在不在圆钮的接触区里
    private func isOnKnob(_ point: CGPoint) -> Bool {
        abs(point.x - knobCenterX(fraction)) <= Self.hitSize / 2
    }

    // v0.64.1 根因修复（录屏 20:28「界面效果」页）：iOS 26 的导航栈多了「在页面任意位置往右滑就返回上一页」的手势
    // （interactiveContentPopGestureRecognizer）。它不认识这个自己画的控件（推断：系统 UISlider 有专门让路的处理）。
    // 录屏里按住圆钮往右拖时圆钮一动不动、整页先往右滑出（看起来就是「退出」）：页面是滚动视图，会把按下先压住约 0.15 秒
    // 再交给滑杆，返回手势却立刻看得到手指，往右一动就被它认走了。往左拖不会触发，所以时好时坏。
    // 现在手指一按到圆钮上（hitTest，比任何手势都早），就把所在导航栈的两个返回手势先停用，松手、取消或控件被移走时恢复；
    // 按在轨道别处、页面其他地方，右滑返回照常。
    private var suspendedPopGestures: [UIGestureRecognizer] = []

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        if hit === self, event?.type == .touches, isOnKnob(point) {
            suspendPopGestures()
            // 这次按下最后没变成拖动（被列表滚动接走等）：过一会儿自己恢复，不会把返回手势一直停着
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, !self.isDragging else { return }
                self.resumePopGestures()
            }
        }
        return hit
    }

    private func suspendPopGestures() {
        guard suspendedPopGestures.isEmpty else { return }
        var responder: UIResponder? = self
        while let current = responder {
            if let navigation = current as? UINavigationController {
                var recognizers: [UIGestureRecognizer?] = [navigation.interactivePopGestureRecognizer]
                #if compiler(>=6.2)
                if #available(iOS 26.0, *) { recognizers.append(navigation.interactiveContentPopGestureRecognizer) }
                #endif
                for case let recognizer? in recognizers where recognizer.isEnabled {
                    recognizer.isEnabled = false
                    suspendedPopGestures.append(recognizer)
                }
            }
            responder = current.next
        }
    }

    func resumePopGestures() {
        guard !suspendedPopGestures.isEmpty else { return }
        for recognizer in suspendedPopGestures { recognizer.isEnabled = true }
        suspendedPopGestures.removeAll()
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        let point = touch.location(in: self)
        let center = knobCenterX(fraction)
        guard isOnKnob(point) else { return false }
        suspendPopGestures()
        grabOffset = point.x - center
        isDragging = true
        onBegin?()
        return true
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        guard isDragging else { return false }
        let x = touch.location(in: self).x - grabOffset
        let value = Double(min(max((x - inset - knob / 2) / travel, 0), 1))
        if value != fraction {
            fraction = value
            onMove?(value)
        }
        return true
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        finishDragIfNeeded()
    }

    override func cancelTracking(with event: UIEvent?) {
        finishDragIfNeeded()
    }

    func finishDragIfNeeded() {
        resumePopGestures()
        guard isDragging else { return }
        isDragging = false
        onEnd?()
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        // 离开窗口（页面关掉、被换掉）：停用的返回手势一定要还回去
        if newWindow == nil { resumePopGestures() }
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
