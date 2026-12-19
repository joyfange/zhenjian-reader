import SwiftUI

// MARK: - 统一的多选管理（参照 TXT 目录规则页）
//
// 右上角「选择 / 完成」进入多选；每行前面出现圆圈，点行即选中；
// 底部玻璃操作条：已选数量、全选 / 取消全选、反选，以及这一页的批量操作（启用、停用、隐藏、导出、删除……）。
// 以后新增的、有删除 / 隐藏等管理操作的列表都用这一套。

struct BatchAction {
    let title: String
    let icon: String
    var destructive = false
    /// 不需要选中也能用（如「恢复全部」）
    var alwaysEnabled = false
    let action: () -> Void
}

/// 右上角的「选择 / 完成」按钮
struct SelectModeButton: View {
    @Binding var isSelecting: Bool
    var disabled = false
    var onChange: () -> Void = {}

    var body: some View {
        Button(isSelecting ? "完成" : "选择") {
            withAnimation(.snappy) {
                isSelecting.toggle()
                onChange()
            }
        }
        .disabled(disabled && !isSelecting)
    }
}

/// 行前面的选择圆圈
struct SelectionCircle: View {
    let selected: Bool

    var body: some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 21))
            .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary.opacity(0.6)))
            .frame(width: 26)
            .transition(.move(edge: .leading).combined(with: .opacity))
            .accessibilityLabel(selected ? "已选中" : "未选中")
    }
}

/// 可选中的行：多选时前面加圆圈、点整行切换选中；平时照常显示内容
struct SelectableRow<ID: Hashable, Content: View>: View {
    let id: ID
    let isSelecting: Bool
    @Binding var selection: Set<ID>
    @ViewBuilder var content: Content

    var body: some View {
        if isSelecting {
            Button {
                if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
            } label: {
                HStack(spacing: 12) {
                    SelectionCircle(selected: selection.contains(id))
                    content
                        .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            content
        }
    }
}

/// 底部批量操作条
struct BatchSelectionBar<ID: Hashable>: View {
    @Binding var selection: Set<ID>
    /// 当前列表里能选的全部
    let all: [ID]
    /// 计数单位：条、个、本
    var unit = "项"
    var hint = "点行选择"
    let actions: [BatchAction]

    var body: some View {
        let allIDs = Set(all)
        let chosen = selection.intersection(allIDs)
        let allSelected = !allIDs.isEmpty && allIDs.isSubset(of: selection)
        VStack(spacing: 10) {
            HStack {
                Text(chosen.isEmpty ? hint : "已选 \(chosen.count) \(unit)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(allSelected ? "取消全选" : "全选") {
                    if allSelected { selection.subtract(allIDs) } else { selection.formUnion(allIDs) }
                }
                .font(.footnote.weight(.semibold))
                .disabled(allIDs.isEmpty)
                Button("反选") {
                    selection = allIDs.subtracting(selection)
                }
                .font(.footnote.weight(.semibold))
                .padding(.leading, 10)
                .disabled(allIDs.isEmpty)
            }
            HStack(spacing: 0) {
                ForEach(Array(actions.enumerated()), id: \.offset) { _, item in
                    let enabled = item.alwaysEnabled || !chosen.isEmpty
                    Button(action: item.action) {
                        VStack(spacing: 4) {
                            Image(systemName: item.icon).font(.system(size: 17))
                            Text(item.title).font(.system(size: 11)).lineLimit(1)
                        }
                        .foregroundStyle(!enabled ? Color.secondary : (item.destructive ? Color.red : Color.primary))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!enabled)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// 单选标记（参照 Yuedu）：选中是强调色实心圆勾，未选是空心圆
struct RadioMark: View {
    let selected: Bool

    var body: some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 21))
            .symbolRenderingMode(.palette)
            .foregroundStyle(selected ? AnyShapeStyle(Color.white) : AnyShapeStyle(Color.secondary.opacity(0.5)),
                             selected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary.opacity(0.5)))
            .accessibilityLabel(selected ? "已选择" : "未选择")
    }
}
