import SwiftUI
import UIKit

// MARK: - 弹出菜单（锚定在按钮旁边的小玻璃卡片）
//
// 不用 SwiftUI 的 Menu：iOS 26 的 Menu 会把按钮「拎起来」变形成菜单，关闭时按钮回到旧位置，
// 页面在滚动时就会错位、叠到别的卡片上、跟着滚动乱跳。
// 也不用 SwiftUI 的 .popover：它在手机上固定朝一个方向弹，按钮靠近屏幕顶部时会被挤到状态栏下面、内容被遮住。
// 这里仿照 iOS 26 系统菜单的样子自己画：全屏透明层上放一张圆角玻璃卡片，从按钮所在位置展开，
// 放不下时自动往上挪；弹出时页面不能滚动，所以卡片不会错位；关闭后按钮原样留在原处。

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

/// 弹出卡片（仿 iOS 26 系统菜单：圆角玻璃卡片、左侧勾选、无分隔线，从按钮所在位置展开）
struct PopoverMenuList: View {
    let items: [PopoverMenuItem]
    /// 关闭卡片；参数是关闭后要执行的操作
    let close: (_ then: (() -> Void)?) -> Void

    static let rowHeight: CGFloat = 42
    static let subtitleRowHeight: CGFloat = 52
    static let verticalPadding: CGFloat = 8
    private static let titleFont = UIFont.systemFont(ofSize: 16)
    private static let subtitleFont = UIFont.systemFont(ofSize: 12)

    private var hasCheck: Bool { items.contains { $0.checked } }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(items) { item in
                    Button {
                        if item.afterDismiss {
                            close(item.action)
                        } else {
                            item.action()
                            close(nil)
                        }
                    } label: {
                        HStack(spacing: 10) {
                            if hasCheck {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .opacity(item.checked ? 1 : 0)
                                    .frame(width: 16)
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
                            Spacer(minLength: 10)
                            if let icon = item.icon {
                                Image(systemName: icon)
                                    .font(.system(size: 15))
                                    .foregroundStyle(item.destructive ? Color.red : Color.primary)
                                    .frame(width: 22)
                            }
                        }
                        .padding(.horizontal, 18)
                        .frame(height: item.subtitle == nil ? Self.rowHeight : Self.subtitleRowHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PopoverRowStyle())
                }
            }
            .padding(.vertical, Self.verticalPadding)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
    }

    /// 卡片大小：宽度按最长的文字算，高度按行数算（超出可用高度时可滚动）
    static func size(for items: [PopoverMenuItem], maxWidth: CGFloat, maxHeight: CGFloat) -> CGSize {
        let check: CGFloat = items.contains { $0.checked } ? 26 : 0
        let icon: CGFloat = items.contains { $0.icon != nil } ? 32 : 0
        let text = items.map { item -> CGFloat in
            let title = (item.title as NSString).size(withAttributes: [.font: titleFont]).width
            let subtitle = ((item.subtitle ?? "") as NSString).size(withAttributes: [.font: subtitleFont]).width
            return max(title, subtitle)
        }.max() ?? 0
        let width = min(max(ceil(text) + check + icon + 36 + 12, 190), min(320, maxWidth))
        let rows = items.reduce(CGFloat(0)) { $0 + ($1.subtitle == nil ? rowHeight : subtitleRowHeight) }
        return CGSize(width: width, height: min(rows + verticalPadding * 2, maxHeight))
    }
}

/// 按下时行背景变浅灰（和系统菜单一样）
private struct PopoverRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.primary.opacity(0.08) : Color.clear)
    }
}

/// 弹出卡片的外观（v0.64.2 起所有弹出卡片共用：选项卡片、长按卡片、说明气泡）：
/// 圆角玻璃卡片、没有箭头，底跟随外观主题的界面效果（ThemeSurfaceRole.overlay：透明 / 卡片背景模式也保证看得清）；
/// 外观主题开了「卡片背景」并改了卡片圆角时，弹出卡片的圆角跟着一起变
struct PopoverCardChrome: ViewModifier {
    static let radius: CGFloat = 26
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.themeInReader) private var inReader

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return content
            .glassPanel(in: shape, role: .overlay)
            .clipShape(shape)
            .shadow(color: .black.opacity(0.14), radius: 24, y: 10)
    }

    /// 和 ThemedSurfaceModifier 的「卡片背景」圆角一致
    private var cornerRadius: CGFloat {
        let custom = theme.customization
        let follows = !theme.isStandard && (!inReader || custom.readerPanelFollowsTheme)
        guard follows, custom.customCard else { return Self.radius }
        return ResolvedAppPalette(theme: theme, dark: scheme == .dark).cardRadius ?? Self.radius
    }
}

extension View {
    func popoverCardChrome() -> some View { modifier(PopoverCardChrome()) }
}

/// 弹出卡片放在单独的全屏透明层里（overFullScreen），拿不到页面的环境：把锚点处的外观主题、阅读页标记、深浅色带过去，
/// 卡片的界面效果、强调色、文字颜色才和页面一致（v0.64.2；以前弹出菜单一直是系统玻璃，不跟随界面效果）
struct PopoverHostEnvironment {
    let theme: AppTheme
    let inReader: Bool
    let colorScheme: ColorScheme

    init(_ values: EnvironmentValues) {
        theme = values.appTheme
        inReader = values.themeInReader
        colorScheme = values.colorScheme
    }

    var interfaceStyle: UIUserInterfaceStyle { colorScheme == .dark ? .dark : .light }
}

extension View {
    func popoverHostEnvironment(_ env: PopoverHostEnvironment) -> some View {
        self.modifier(AppThemeForeground())
            .modifier(ThemeTintModifier())
            .environment(\.appTheme, env.theme)
            .environment(\.themeInReader, env.inReader)
            .environment(\.colorScheme, env.colorScheme)
    }
}

/// 全屏透明层 + 定位好的卡片：点卡片外面关闭；卡片从按钮那一角展开
private struct PopoverMenuOverlay: View {
    let items: [PopoverMenuItem]
    let anchor: CGRect
    let container: CGSize
    let safeArea: UIEdgeInsets
    let finish: () -> Void
    @State private var shown = false
    @State private var closing = false

    var body: some View {
        let margin: CGFloat = 12
        let top = safeArea.top + 6
        let bottom = container.height - max(safeArea.bottom, 12) - 6
        let size = PopoverMenuList.size(for: items, maxWidth: container.width - margin * 2, maxHeight: bottom - top)
        // 水平：宽行（整行可点）贴右；窄按钮在右半边贴右，在左半边贴左
        let alignTrailing = anchor.width > container.width * 0.55 || anchor.midX > container.width / 2
        var x = alignTrailing ? anchor.maxX - size.width - (anchor.width > container.width * 0.55 ? 6 : 0) : anchor.minX
        x = min(max(x, margin), container.width - margin - size.width)
        // 垂直：从按钮顶部往下展开，放不下就往上挪
        var y = anchor.minY - 4
        var expandsUp = false
        if y + size.height > bottom {
            y = max(top, min(anchor.maxY + 4, bottom) - size.height)
            expandsUp = true
        }
        let unit = UnitPoint(x: alignTrailing ? 1 : 0, y: expandsUp ? 1 : 0)
        return ZStack(alignment: .topLeading) {
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .onTapGesture { close(nil) }
                .accessibilityHidden(true)
            PopoverMenuList(items: items) { then in close(then) }
                .frame(width: size.width, height: size.height)
                .popoverCardChrome()
                .accessibilityAddTraits(.isModal)
                .accessibilityAction(.escape) { close(nil) }
                .scaleEffect(shown ? 1 : 0.4, anchor: unit)
                .opacity(shown ? 1 : 0)
                .offset(x: x, y: y)
        }
        .frame(width: container.width, height: container.height, alignment: .topLeading)
        .ignoresSafeArea()
        .onAppear {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) { shown = true }
        }
    }

    private func close(_ then: (() -> Void)?) {
        guard !closing else { return }
        closing = true
        withAnimation(.easeIn(duration: 0.16)) { shown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.17) {
            finish()
            if let then { DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { then() } }
        }
    }
}

/// 放在按钮背后的锚点：负责弹出选项卡片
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
                let env = PopoverHostEnvironment(context.environment)
                // 等这一轮界面更新结束再弹，避免「正在更新视图时弹出」的警告
                DispatchQueue.main.async { coordinator.present(items: items, env: env, from: view) }
            }
        } else if coordinator.controller != nil {
            coordinator.dismiss()
        }
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        coordinator.dismiss()
    }

    @MainActor
    final class Coordinator: NSObject {
        var controller: UIViewController?
        var onClose: (() -> Void)?

        func present(items: [PopoverMenuItem], env: PopoverHostEnvironment, from view: UIView) {
            guard controller == nil else { return }
            guard let window = view.window, let top = DocumentPicker.topViewController() else {
                onClose?()
                return
            }
            let anchor = view.convert(view.bounds, to: window)
            let overlay = PopoverMenuOverlay(items: items, anchor: anchor, container: window.bounds.size,
                                             safeArea: window.safeAreaInsets) { [weak self] in
                self?.dismiss()
                self?.onClose?()
            }
            let host = UIHostingController(rootView: overlay.popoverHostEnvironment(env))
            host.view.backgroundColor = .clear
            host.overrideUserInterfaceStyle = env.interfaceStyle
            host.view.accessibilityViewIsModal = true
            host.modalPresentationStyle = .overFullScreen
            controller = host
            top.present(host, animated: false)
        }

        func dismiss() {
            guard let controller else { return }
            self.controller = nil
            if controller.presentingViewController != nil {
                controller.dismiss(animated: false)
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
    /// 每项前面的图标（可选，数量与 options 一致）
    var icons: [String] = []
    @Namespace private var animation

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let selected = option.value == selection
                Button {
                    withAnimation(.easeOut(duration: 0.22)) { selection = option.value }
                } label: {
                    HStack(spacing: 6) {
                        if icons.indices.contains(index) {
                            Image(systemName: icons[index]).font(.system(size: 13, weight: .medium))
                        }
                        Text(option.title)
                            .font(.system(size: 15, weight: selected ? .semibold : .regular))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background {
                        if selected {
                            // 选中项是一块主题玻璃胶囊（和卡片同款），不是染色的高亮
                            Color.clear
                                .glassPanel(in: Capsule())
                                .matchedGeometryEffect(id: "segment", in: animation)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(4)
        .background { Color.clear.glassPanel(in: Capsule()) }
    }
}

// MARK: - 锚定卡片（没有箭头的弹出卡片，v0.64.2）
//
// 用户截图（IMG_1373）：书架长按弹出的卡片左上角有一个指向封面的小尖角（SwiftUI .popover 的箭头），
// 和其他弹出卡片（PopoverMenu）不一样。SwiftUI 的 .popover 不能去掉箭头，所以长按卡片、系列页长按卡片、
// 标题编辑器的「比例与大小」说明气泡都改用这里：和 PopoverMenu 同一种全屏透明层 + 圆角玻璃卡片，
// 卡片放在锚点（封面、按钮）的下方，下面放不下就放上方，再放不下就贴着屏幕边、尽量少挡住锚点；
// 点卡片外面关闭；卡片里的内容可以换页（长按卡片的二级页），高度跟着内容变。
// 内容必须自己定宽（例如 .frame(width: 240)）；超出屏幕可用高度时卡片里可以滚动。

/// 弹出层里的内容和状态：页面每次刷新都把最新的内容送过来（置顶、分组改了以后卡片上的字立即变）
@MainActor
final class AnchoredCardModel: ObservableObject {
    @Published var content: AnyView
    @Published var closing = false

    init(content: AnyView) {
        self.content = content
    }
}

private struct AnchoredCardSizeKey: PreferenceKey {
    static let defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

private struct AnchoredCardOverlay: View {
    @ObservedObject var model: AnchoredCardModel
    let anchor: CGRect
    let container: CGSize
    let safeArea: UIEdgeInsets
    /// true：先试锚点上方（说明气泡这类在页面下半部分的）
    let prefersAbove: Bool
    let tapOutside: () -> Void
    @State private var measured: CGSize = .zero
    @State private var appeared = false
    /// 第一次量好尺寸时决定放在锚点上方还是下方，之后换二级页也不换边（免得卡片跳来跳去）
    @State private var above: Bool?

    private let margin: CGFloat = 12
    private let gap: CGFloat = 8
    private var top: CGFloat { safeArea.top + 6 }
    private var bottom: CGFloat { container.height - max(safeArea.bottom, 12) - 6 }

    var body: some View {
        let width = min(measured.width, container.width - margin * 2)
        let height = min(measured.height, max(bottom - top, 120))
        let placeAbove = above ?? Self.choose(anchor: anchor, height: height, top: top, bottom: bottom,
                                              gap: gap, prefersAbove: prefersAbove)
        let alignTrailing = anchor.midX > container.width / 2
        var x = alignTrailing ? anchor.maxX - width : anchor.minX
        x = min(max(x, margin), max(margin, container.width - margin - width))
        var y = placeAbove ? anchor.minY - gap - height : anchor.maxY + gap
        y = min(max(y, top), max(top, bottom - height))
        let visible = appeared && !model.closing
        return ZStack(alignment: .topLeading) {
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .onTapGesture { tapOutside() }
                .accessibilityHidden(true)
            card(width: width, height: height)
                .scaleEffect(visible ? 1 : 0.4, anchor: UnitPoint(x: alignTrailing ? 1 : 0, y: placeAbove ? 1 : 0))
                .opacity(visible ? 1 : 0)
                .offset(x: x, y: y)
        }
        .frame(width: container.width, height: container.height, alignment: .topLeading)
        .ignoresSafeArea()
        .onPreferenceChange(AnchoredCardSizeKey.self) { size in
            MainActor.assumeIsolated { sizeChanged(size) }
        }
    }

    private func sizeChanged(_ size: CGSize) {
        guard size.width > 0, size.height > 0, size != measured else { return }
        if appeared {
            withAnimation(.easeInOut(duration: 0.2)) { measured = size }
            return
        }
        measured = size
        if above == nil {
            above = Self.choose(anchor: anchor, height: min(size.height, max(bottom - top, 120)), top: top,
                                bottom: bottom, gap: gap, prefersAbove: prefersAbove)
            // 尺寸量好了再展开，第一帧不会从 0 大小跳出来
            DispatchQueue.main.async {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) { appeared = true }
            }
        }
    }

    private func card(width: CGFloat, height: CGFloat) -> some View {
        ScrollView {
            model.content
                .fixedSize(horizontal: false, vertical: true)
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(key: AnchoredCardSizeKey.self, value: proxy.size)
                    }
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .frame(width: max(width, 1), height: max(height, 1))
        .popoverCardChrome()
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { tapOutside() }
    }

    /// 放上方还是下方：先试偏好的一边，放不下试另一边，都放不下选空间大的一边（之后贴着屏幕边）
    static func choose(anchor: CGRect, height: CGFloat, top: CGFloat, bottom: CGFloat,
                       gap: CGFloat, prefersAbove: Bool) -> Bool {
        let spaceAbove = anchor.minY - gap - top
        let spaceBelow = bottom - anchor.maxY - gap
        if prefersAbove {
            if height <= spaceAbove { return true }
            if height <= spaceBelow { return false }
        } else {
            if height <= spaceBelow { return false }
            if height <= spaceAbove { return true }
        }
        return spaceAbove > spaceBelow
    }
}

/// 放在锚点背后：负责弹出 / 更新 / 收起锚定卡片
private struct AnchoredCardAnchor: UIViewRepresentable {
    @Binding var isPresented: Bool
    let content: AnyView?
    let prefersAbove: Bool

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
        guard isPresented, let content else {
            coordinator.wanted = false
            coordinator.dismiss(animated: true)
            return
        }
        coordinator.latest = content
        if let model = coordinator.model {
            // 弹出层是另一个界面宿主：下一轮再改它的内容，带上这次改动的动画（换二级页时淡入淡出）
            let transaction = context.transaction
            DispatchQueue.main.async {
                guard coordinator.model === model else { return }
                withTransaction(transaction) { model.content = content }
            }
        } else if !coordinator.wanted {
            coordinator.wanted = true
            let env = PopoverHostEnvironment(context.environment)
            let above = prefersAbove
            // 等这一轮界面更新结束再弹，避免「正在更新视图时弹出」的警告
            DispatchQueue.main.async { coordinator.present(env: env, prefersAbove: above, from: view) }
        }
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        coordinator.wanted = false
        coordinator.dismiss(animated: false)
    }

    @MainActor
    final class Coordinator: NSObject {
        var controller: UIViewController?
        var model: AnchoredCardModel?
        var latest: AnyView?
        /// 页面要求弹出（弹出要等下一轮，这期间可能又被收起）
        var wanted = false
        var onClose: (() -> Void)?

        func present(env: PopoverHostEnvironment, prefersAbove: Bool, from view: UIView) {
            guard wanted, controller == nil, let content = latest else { return }
            guard let window = view.window, let top = DocumentPicker.topViewController() else {
                wanted = false
                onClose?()
                return
            }
            let model = AnchoredCardModel(content: content)
            let overlay = AnchoredCardOverlay(model: model, anchor: view.convert(view.bounds, to: window),
                                              container: window.bounds.size, safeArea: window.safeAreaInsets,
                                              prefersAbove: prefersAbove) { [weak self] in
                guard let self else { return }
                self.wanted = false
                self.dismiss(animated: true)
                self.onClose?()
            }
            let host = UIHostingController(rootView: overlay.popoverHostEnvironment(env))
            host.view.backgroundColor = .clear
            host.overrideUserInterfaceStyle = env.interfaceStyle
            host.view.accessibilityViewIsModal = true
            host.modalPresentationStyle = .overFullScreen
            controller = host
            self.model = model
            top.present(host, animated: false)
        }

        func dismiss(animated: Bool) {
            guard let controller else { return }
            self.controller = nil
            let model = self.model
            self.model = nil
            let remove = {
                if controller.presentingViewController != nil { controller.dismiss(animated: false) }
            }
            guard animated, let model else {
                remove()
                return
            }
            withAnimation(.easeIn(duration: 0.16)) { model.closing = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.17) { remove() }
        }
    }
}

extension View {
    /// 没有箭头的弹出卡片，锚定在这个视图上（v0.64.2，替代 SwiftUI 的 .popover）。
    /// 内容只在弹出时生成；它读到的页面状态变了，卡片里的内容跟着变
    func anchoredCard<Content: View>(isPresented: Binding<Bool>, prefersAbove: Bool = false,
                                     @ViewBuilder content: () -> Content) -> some View {
        background(AnchoredCardAnchor(isPresented: isPresented,
                                      content: isPresented.wrappedValue ? AnyView(content()) : nil,
                                      prefersAbove: prefersAbove))
    }
}
