import SwiftUI

// MARK: - 统一的数值调节条（参照 legado）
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

    @State private var editing = false
    @State private var input = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(title).foregroundStyle(.primary)
                Spacer(minLength: 8)
                Button {
                    input = format(value)
                    editing = true
                } label: {
                    Text(format(value))
                        .font(.system(.callout, design: .rounded).monospacedDigit())
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .frame(minWidth: 50)
                        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(title) \(format(value))\(unit ?? "")，点按输入")
                if let unit {
                    Text(unit).font(.themed(.subheadline)).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 12) {
                stepButton("minus", delta: -step)
                Slider(value: Binding(get: { value }, set: { value = snap($0) }), in: range)
                    .accessibilityLabel(title)
                stepButton("plus", delta: step)
            }
            if let note {
                Text(note)
                    .font(.themed(.caption))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 12)
        .alert(title, isPresented: $editing) {
            TextField(format(value), text: $input)
                .keyboardType(.decimalPad)
            Button("确定") {
                let cleaned = input.filter { "0123456789.-".contains($0) }
                if let number = Double(cleaned) { value = snap(number / inputScale) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("范围 \(format(range.lowerBound)) - \(format(range.upperBound))\(unit.map { " " + $0 } ?? "")")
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
        return Button {
            value = snap(value + delta)
        } label: {
            Image(systemName: "\(icon).circle.fill")
                .font(.system(size: 26))
                .symbolRenderingMode(.palette)
                .foregroundStyle(Color(uiColor: .systemBackground), enabled ? Color.primary : Color.secondary.opacity(0.35))
                .frame(width: 34, height: 34)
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
