import SwiftUI
import UIKit
import QuartzCore

// MARK: - 统一的数值调节条（参照 主流阅读软件）
//
// 第一行：标题 + 数值（点数值可以直接输入）+ 单位；
// 第二行：减号 + 一整条滑块 + 加号（每点一下走一格）；
// 第三行（可选）：范围与说明。
// 滑块总是占满整行，所以每个页面里的调节条长短一致。以后新增的数值设置都用它。

struct ValueSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    /// 数值的显示方式
    var format: (Double) -> String = { String(format: "%.2f", $0) }
    /// 数值后面的单位（如 ×、秒、段）
    var unit: String? = nil
    /// 调节条下面的说明
    var note: String? = nil
    /// 显示的数是实际值的几倍（百分比为 100），输入时按它换算回去
    var inputScale: Double = 1
    /// 单行样式：标题、减号、滑块、加号、数值排成一行（标题样式编辑页用）
    var compact = false
    /// 开始 / 结束拖动滑块（标题样式编辑页用它在手指上方浮出示意图）
    var onEditingChanged: ((Bool) -> Void)? = nil
    /// 默认值：有它时，双击名称恢复默认；点数值输入时也多一个「恢复默认」按钮
    var defaultValue: Double? = nil

    @State private var editing = false
    @State private var input = ""
    /// 拖动中的位置：滑块跟手只改它，设置按格（step）去重、限频写回，避免每一像素都触发整页重排导致卡顿
    @State private var dragValue: Double?
    /// 限频写回的计时和「补写」（v0.60.9）：以前限频时直接丢掉这一格，手指停下来后预览一直停在上一格，
    /// 要再动一下或松手才更新；现在被限掉的那一格会在间隔到了以后补写上
    @State private var throttle = ValueSliderThrottle()

    private var shownValue: Double { dragValue ?? value }

    /// 数值和单位放在同一个小胶囊里：× 和 % 紧贴数字，其余单位隔一个空格
    private func label(_ number: Double) -> String {
        let text = format(number)
        guard let unit, !unit.isEmpty else { return text }
        return ["×", "%"].contains(unit) ? text + unit : text + " " + unit
    }

    var body: some View {
        Group {
            if compact { compactBody } else { fullBody }
        }
        // 拖动中被移走（翻页签、收起分组）：把拖动收尾，免得预览一直停在「拖动中」
        .onDisappear { if dragValue != nil || throttle.registered { endDrag() } }
        .alert(title, isPresented: $editing) {
            TextField(format(value), text: $input)
                .keyboardType(.decimalPad)
            Button("确定") {
                let cleaned = input.filter { "0123456789.-".contains($0) }
                if let number = Double(cleaned) { value = snap(number / inputScale) }
            }
            if let defaultValue {
                Button("恢复默认 \(label(snap(defaultValue)))") { resetToDefault() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("范围 \(format(range.lowerBound)) - \(format(range.upperBound))\(unit.map { " " + $0 } ?? "")"
                 + (defaultValue == nil ? "" : "\n双击左边的名称也能恢复默认"))
        }
    }

    /// 恢复默认值（双击名称或在输入框里点）
    private func resetToDefault() {
        guard let defaultValue else { return }
        let target = snap(defaultValue)
        guard target != value else { return }
        value = target
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    /// 名称：有默认值时双击恢复默认
    private var titleLabel: some View {
        Text(title)
            .foregroundStyle(.primary)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { resetToDefault() }
            .accessibilityAction(named: "恢复默认") { resetToDefault() }
    }

    private var compactBody: some View {
        HStack(spacing: 4) {
            titleLabel.lineLimit(1).frame(minWidth: 64, alignment: .leading)
            stepButton("minus", delta: -step)
            track
            stepButton("plus", delta: step)
            // 数值放在小胶囊里（和完整样式一致），看得出能点：点一下直接输入
            Button {
                input = format(value)
                editing = true
            } label: {
                Text(label(snap(shownValue)))
                    .font(.system(.subheadline, design: .rounded).monospacedDigit().weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .frame(minWidth: 44)
                    .background(Color.primary.opacity(0.07), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(title) \(label(value))，点按输入")
        }
        .padding(.vertical, 6)
    }

    private var fullBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                titleLabel
                Spacer(minLength: 8)
                Button {
                    input = format(value)
                    editing = true
                } label: {
                    Text(label(snap(shownValue)))
                        .font(.system(.subheadline, design: .rounded).monospacedDigit().weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .frame(minWidth: 44)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(title) \(label(value))，点按输入")
            }
            HStack(spacing: 6) {
                stepButton("minus", delta: -step)
                track
                stepButton("plus", delta: step)
            }
            if let note {
                Text(note)
                    .font(.themed(.caption2))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 9)
    }

    /// 胶囊滑杆（v0.61.0，见 PillSlider.swift）：拖动中显示拖动值，按格去重、限频写回
    private var track: some View {
        PillTrack(value: shownValue, range: range, step: step,
                  accessibilityTitle: title, accessibilityValueText: label(snap(shownValue)),
                  onBegin: { editingChanged(true) },
                  onChange: { drag($0) },
                  onEnd: { editingChanged(false) },
                  onStep: { direction in
                      value = snap(value + Double(direction) * step)
                  })
    }

    /// 开始 / 结束拖动：登记到 SliderDragState（钉住的预览在拖动时不改变高度，页面不会在手指下面跳动）
    private func editingChanged(_ isEditing: Bool) {
        if isEditing {
            if !throttle.registered {
                throttle.registered = true
                SliderDragState.shared.begin()
            }
        } else {
            endDrag()
        }
        onEditingChanged?(isEditing)
    }

    private func drag(_ raw: Double) {
        let clamped = min(max(raw, range.lowerBound), range.upperBound)
        // 拖到两头时轻震一下（只在刚到达时）
        if let previous = dragValue, previous != clamped, clamped == range.lowerBound || clamped == range.upperBound {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        let snapped = snap(clamped)
        // 格数不多时每走一格轻轻「嗒」一下（精确到格，不用盯着数字）
        if step > 0, (range.upperBound - range.lowerBound) / step <= 120,
           let previous = dragValue, snap(previous) != snapped {
            self.throttle.tick()
        }
        dragValue = clamped
        let throttle = self.throttle
        let binding = $value
        throttle.pending = snapped
        let elapsed = CACurrentMediaTime() - throttle.lastCommit
        if elapsed >= ValueSliderThrottle.interval {
            throttle.flush(into: binding)
        } else if throttle.work == nil {
            // 间隔没到：记下这一格，间隔一到就补写（拖动中预览、页面跟着最新的一格走）
            let work = DispatchWorkItem { [throttle] in
                throttle.work = nil
                throttle.flush(into: binding)
            }
            throttle.work = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (ValueSliderThrottle.interval - elapsed), execute: work)
        }
    }

    private func endDrag() {
        throttle.work?.cancel()
        throttle.work = nil
        if let dragValue {
            let snapped = snap(dragValue)
            if snapped != value { value = snapped }
        }
        throttle.pending = nil
        dragValue = nil
        if throttle.registered {
            throttle.registered = false
            SliderDragState.shared.end()
        }
    }

    private func snap(_ raw: Double) -> Double {
        let clamped = min(max(raw, range.lowerBound), range.upperBound)
        guard step > 0 else { return clamped }
        let steps = ((clamped - range.lowerBound) / step).rounded()
        let snapped = range.lowerBound + steps * step
        // 去掉浮点误差（如 0.30000000004）
        return min(max((snapped * 10000).rounded() / 10000, range.lowerBound), range.upperBound)
    }

    private func stepButton(_ icon: String, delta: Double) -> some View {
        let enabled = delta < 0 ? value > range.lowerBound + step / 2 : value < range.upperBound - step / 2
        // 按住连续加减（buttonRepeatBehavior），一格一格地精确调
        return PillStepButton(systemImage: icon, enabled: enabled,
                              accessibilityTitle: delta < 0 ? "减小\(title)" : "增大\(title)") {
            value = snap(value + delta)
        }
    }
}

extension ValueSlider {
    /// 整数设置用的版本
    init(title: String, value: Binding<Int>, range: ClosedRange<Int>, step: Int = 1,
         unit: String? = nil, note: String? = nil) {
        self.init(title: title,
                  value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) }),
                  range: Double(range.lowerBound)...Double(range.upperBound), step: Double(step),
                  format: { String(Int($0.rounded())) }, unit: unit, note: note)
    }

    static func decimals(_ digits: Int) -> (Double) -> String {
        { String(format: "%.\(digits)f", $0) }
    }

    static func integer(_ value: Double) -> String { String(Int(value.rounded())) }

    static func percent(_ value: Double) -> String { String(Int((value * 100).rounded())) }
}

/// ValueSlider 拖动时限频写回用的计时器（引用类型：延时补写时拿到的是最新的一格）
final class ValueSliderThrottle: @unchecked Sendable {
    /// 两次写回之间至少隔多久（约 20 次 / 秒）
    static let interval: CFTimeInterval = 0.05
    var lastCommit: CFTimeInterval = 0
    var pending: Double?
    var work: DispatchWorkItem?
    /// 这次拖动已经登记到 SliderDragState
    var registered = false

    private var lastTick: CFTimeInterval = 0
    private lazy var feedback = UISelectionFeedbackGenerator()

    /// 走一格的轻震（最多约每秒 25 次，快速拖动时不会连成一片）
    func tick() {
        let now = CACurrentMediaTime()
        guard now - lastTick > 0.04 else { return }
        lastTick = now
        feedback.selectionChanged()
    }

    func flush(into binding: Binding<Double>) {
        guard let value = pending else { return }
        pending = nil
        lastCommit = CACurrentMediaTime()
        if binding.wrappedValue != value { binding.wrappedValue = value }
    }
}

/// 有没有 ValueSlider 正在被拖（v0.60.9）：钉在页面顶部的预览拖动时锁住高度（内容按比例缩放），
/// 页面不会因为预览变高变矮而在手指下面上下跳
@MainActor
final class SliderDragState: ObservableObject {
    static let shared = SliderDragState()
    @Published private(set) var isDragging = false
    private var count = 0

    func begin() {
        count += 1
        if !isDragging { isDragging = true }
    }

    func end() {
        count = max(count - 1, 0)
        if count == 0, isDragging { isDragging = false }
    }
}
