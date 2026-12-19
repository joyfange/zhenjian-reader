import SwiftUI

// MARK: - 弹出菜单（锚定在按钮旁边的小玻璃卡片）
//
// 不用 SwiftUI 的 Menu：iOS 26 的 Menu 会把按钮「拎起来」变形成菜单，关闭时按钮回到旧位置，
// 页面在滚动时就会错位、叠到别的卡片上、跟着滚动乱跳。
// 这里用系统 popover（在手机上也保持弹出样式）：弹窗出现在按钮的上方或下方，带箭头指向按钮，
// 系统保证弹窗不会盖住按钮本身；按钮留在原位不动，所以不会再出现覆盖原卡片的问题。

struct PopoverMenuItem: Identifiable {
    let id = UUID()
    let title: String
    var subtitle: String? = nil
    var icon: String? = nil
    var checked = false
    var destructive = false
    /// true：先收起弹窗再执行（会弹出相册、文件、确认框的操作必须这样，否则系统不让同时弹两个）
    var afterDismiss = false
    let action: () -> Void
}

/// 弹窗里的选项列表
struct PopoverMenuList: View {
    let items: [PopoverMenuItem]
    let dismiss: () -> Void

    var body: some View {
        let content = VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Rectangle().fill(Color.secondary.opacity(0.18)).frame(height: 0.5).padding(.leading, 16)
                }
                Button {
                    if item.afterDismiss {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { item.action() }
                    } else {
                        item.action()
                        dismiss()
                    }
                } label: {
                    HStack(spacing: 12) {
                        if let icon = item.icon {
                            Image(systemName: icon)
                                .font(.system(size: 16))
                                .frame(width: 22)
                                .foregroundStyle(item.destructive ? Color.red : Color.accentColor)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .foregroundStyle(item.destructive ? Color.red : Color.primary)
                                .lineLimit(1)
                            if let subtitle = item.subtitle {
                                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                        Spacer(minLength: 12)
                        if item.checked {
                            Image(systemName: "checkmark")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
        .frame(minWidth: 220, idealWidth: 260, maxWidth: 320)

        if items.count > 7 {
            ScrollView { content }
                .frame(maxHeight: 380)
                .presentationCompactAdaptation(.popover)
        } else {
            content
                .fixedSize(horizontal: false, vertical: true)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// 点一下从旁边弹出选项卡片的按钮
struct PopoverMenu<Label: View>: View {
    let items: [PopoverMenuItem]
    @ViewBuilder var label: Label
    @State private var shown = false

    var body: some View {
        Button { shown = true } label: { label }
            .buttonStyle(.plain)
            .popover(isPresented: $shown, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
                PopoverMenuList(items: items) { shown = false }
            }
    }
}

extension View {
    /// 由外部状态（例如长按）弹出选项卡片，锚定在这个视图上
    func popoverMenu(isPresented: Binding<Bool>, items: [PopoverMenuItem]) -> some View {
        popover(isPresented: isPresented, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
            PopoverMenuList(items: items) { isPresented.wrappedValue = false }
        }
    }
}

/// 设置行：左边标题，右边当前值 + 上下箭头，点一下弹出单选卡片
struct PopoverPickerRow<Value: Hashable>: View {
    let title: String
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    var minHeight: CGFloat = 50

    private var currentTitle: String {
        options.first { $0.value == selection }?.title ?? ""
    }

    var body: some View {
        PopoverMenu(items: options.map { option in
            PopoverMenuItem(title: option.title, checked: option.value == selection) { selection = option.value }
        }) {
            HStack(spacing: 6) {
                Text(title).foregroundStyle(.primary)
                Spacer(minLength: 8)
                Text(currentTitle).foregroundStyle(.secondary).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tint)
            }
            .frame(minHeight: minHeight)
            .contentShape(Rectangle())
        }
    }
}
