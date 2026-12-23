import SwiftUI
import UIKit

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
    @State private var lastCommit = Date.distantPast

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
        HStack(spacing: 8) {
            titleLabel.lineLimit(1).frame(minWidth: 64, alignment: .leading)
            stepButton("minus", delta: -step)
            Slider(value: Binding(get: { shownValue }, set: { drag($0) }), in: range,
                   onEditingChanged: { isEditing in
                       if !isEditing { endDrag() }
                       onEditingChanged?(isEditing)
                   })
            .accessibilityLabel(title)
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
            HStack(spacing: 10) {
                stepButton("minus", delta: -step)
                Slider(value: Binding(get: { shownValue }, set: { drag($0) }), in: range,
                       onEditingChanged: { isEditing in
                           if !isEditing { endDrag() }
                           onEditingChanged?(isEditing)
                       })
                .accessibilityLabel(title)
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

    private func drag(_ raw: Double) {
        let clamped = min(max(raw, range.lowerBound), range.upperBound)
        // 拖到两头时轻震一下（只在刚到达时）
        if let previous = dragValue, previous != clamped, clamped == range.lowerBound || clamped == range.upperBound {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        dragValue = clamped
        let snapped = snap(clamped)
        let now = Date()
        // 数值真的变了、且离上次写回超过 1/15 秒才写回
        if snapped != value, now.timeIntervalSince(lastCommit) > 1.0 / 15 {
            value = snapped
            lastCommit = now
        }
    }

    private func endDrag() {
        if let dragValue {
            let snapped = snap(dragValue)
            if snapped != value { value = snapped }
        }
        dragValue = nil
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
        return Button {
            value = snap(value + delta)
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            // 加减号跟随主题强调色（白色符号 + 强调色圆底）
            Image(systemName: "\(icon).circle.fill")
                .font(.system(size: 22))
                .symbolRenderingMode(.palette)
                .foregroundStyle(Color.white, enabled ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary.opacity(0.3)))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(delta < 0 ? "减小\(title)" : "增大\(title)")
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
