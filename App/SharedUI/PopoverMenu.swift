import SwiftUI
import UIKit

// MARK: - 弹出菜单（锚定在按钮旁边的小玻璃卡片）
//
// 不用 SwiftUI 的 Menu：iOS 26 的 Menu 会把按钮「拎起来」变形成菜单，关闭时按钮回到旧位置，
// 页面在滚动时就会错位、叠到别的卡片上、跟着滚动乱跳。
// 也不用 SwiftUI 的 .popover：它在手机上固定朝一个方向弹，按钮靠近屏幕顶部时会被挤到状态栏下面、内容被遮住。
// 这里直接用 UIKit 的 popover：系统按可用空间自动选择在按钮上方还是下方弹出，带箭头指向按钮，
// 弹窗不会盖住按钮本身，内容超出时可以滚动。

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

    static let rowHeight: CGFloat = 46
    static let width: CGFloat = 264

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        Rectangle().fill(Color.secondary.opacity(0.2)).frame(height: 0.5).padding(.leading, 16)
                    }
                    Button {
                        if item.afterDismiss {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { item.action() }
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
                                    .font(.system(size: 16))
                                    .foregroundStyle(item.destructive ? Color.red : Color.primary)
                                    .lineLimit(1)
                                if let subtitle = item.subtitle {
                                    Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 8)
                            if item.checked {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(.horizontal, 16)
                        .frame(height: item.subtitle == nil ? Self.rowHeight : Self.rowHeight + 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: Self.width)
    }

    /// 弹窗大小：按行数算，最多 420 高，超出可以滚动
    static func size(for items: [PopoverMenuItem]) -> CGSize {
        let rows = items.reduce(CGFloat(0)) { $0 + ($1.subtitle == nil ? rowHeight : rowHeight + 12) }
        let height = rows + CGFloat(max(items.count - 1, 0)) * 0.5 + 8
        return CGSize(width: width, height: min(height, 420))
    }
}

/// 放在按钮背后的锚点：负责用 UIKit popover 弹出选项卡片
private struct PopoverAnchor: UIViewRepresentable {
    @Binding var isPresented: Bool
    let items: [PopoverMenuItem]

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onClose = { isPresented = false }
        if isPresented {
            if coordinator.controller == nil {
                // 等这一轮界面更新结束再弹，避免「正在更新视图时弹出」的警告
                DispatchQueue.main.async { coordinator.present(items: items, from: view) }
            }
        } else if coordinator.controller != nil {
            coordinator.dismiss()
        }
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        coordinator.dismiss()
    }

    @MainActor
    final class Coordinator: NSObject, UIPopoverPresentationControllerDelegate {
        var controller: UIViewController?
        var onClose: (() -> Void)?

        func present(items: [PopoverMenuItem], from view: UIView) {
            guard controller == nil else { return }
            guard view.window != nil, let top = DocumentPicker.topViewController() else {
                onClose?()
                return
            }
            let host = UIHostingController(rootView: PopoverMenuList(items: items) { [weak self] in self?.close() })
            host.view.backgroundColor = .clear
            host.modalPresentationStyle = .popover
            host.preferredContentSize = PopoverMenuList.size(for: items)
            if let popover = host.popoverPresentationController {
                popover.sourceView = view
                popover.sourceRect = view.bounds
                popover.permittedArrowDirections = [.up, .down]
                popover.delegate = self
            }
            controller = host
            top.present(host, animated: true)
        }

        func close() {
            dismiss()
            onClose?()
        }

        func dismiss() {
            guard let controller else { return }
            self.controller = nil
            if controller.presentingViewController != nil {
                controller.dismiss(animated: true)
            }
        }

        // 手机上也保持弹出样式（不变成全屏）
        nonisolated func adaptivePresentationStyle(for controller: UIPresentationController,
                                                   traitCollection: UITraitCollection) -> UIModalPresentationStyle {
            .none
        }

        nonisolated func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            MainActor.assumeIsolated {
                controller = nil
                onClose?()
            }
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
            .background(PopoverAnchor(isPresented: $shown, items: items))
    }
}

extension View {
    /// 由外部状态（例如长按）弹出选项卡片，锚定在这个视图上
    func popoverMenu(isPresented: Binding<Bool>, items: [PopoverMenuItem]) -> some View {
        background(PopoverAnchor(isPresented: isPresented, items: items))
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

// MARK: - 玻璃分段控件
//
// 系统分段控件（.segmented）是不透明的白色底，放在玻璃界面里很突兀；这里换成玻璃胶囊 + 选中项浅色高亮。

struct GlassSegmented<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let selected = option.value == selection
                Button {
                    withAnimation(.snappy(duration: 0.22)) { selection = option.value }
                } label: {
                    Text(option.title)
                        .font(.system(size: 14, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .frame(height: 32)
                        .background {
                            if selected {
                                Capsule().fill(Color.accentColor.opacity(0.2))
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(3)
        .glassPanel(in: Capsule())
    }
}
