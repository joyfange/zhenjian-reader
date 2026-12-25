import SwiftUI
import UIKit

/// 四个主页面（书架 / 笔记 / 统计 / 我的）顶栏的同一套尺寸（v0.64.0，规格 B）。
/// 四页的标题都放在导航栏左侧、右侧按钮同一行（和 v0.62.0 的书架一样），所以标题的左距、距顶距离由导航栏统一决定。
/// v0.64.1：用户截图（428pt 宽）实测导航栏里的「…」「+」外沿离屏幕右边约 28pt，而页签行的筛选圆、底部搜索圆约 20pt——
/// 导航栏给每个按钮另加了几 pt 的边距（两颗圆之间也因此是 24pt 而不是 12pt），这个数系统说了算、各机型不同。
/// 现在右侧玻璃圆在运行时量自己在屏幕上的实际位置，整体挪到和内容里的圆同一条右边线（HeaderTrailingGroup），不再靠写死的实测值。
enum PageHeader {
    /// 标题字号（动态字体默认大小时 28pt 粗体；最多放大到 xLarge，导航栏高度放得下）
    static let titleSize: CGFloat = 28
    /// 右侧圆形按钮直径、图标大小、按钮之间的间距
    static let buttonSize: CGFloat = 40
    static let iconSize: CGFloat = 18
    static let buttonSpacing: CGFloat = 12
    /// 点按区（按钮画 40，外面留到 44）
    static let hitSize: CGFloat = 44
    /// 内容里和右侧按钮对齐的圆形按钮（书架页签行的筛选按钮）：44 的点按区离屏幕右边的距离，
    /// 这样 40 的圆外沿离右边约 20pt，和导航栏里的「…」「+」在同一竖线上（录屏实测）
    static let inlineTrailing: CGFloat = 18

    /// 两个 44 点按区之间的间距：圆和圆之间正好 buttonSpacing
    static var hitSpacing: CGFloat { buttonSpacing - (hitSize - buttonSize) }

    /// 圆外沿到内容右边（安全区右边）的距离：筛选圆和顶栏右侧的圆都对齐到这条线
    static var circleTrailing: CGFloat { inlineTrailing + (hitSize - buttonSize) / 2 }

    static var titleFont: Font { Font.themed(.title).weight(.bold) }
}

/// 主页面左上角的大标题
struct PageTitleText: View {
    let title: String

    var body: some View {
        Text(title)
            .font(PageHeader.titleFont)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .foregroundStyle(.primary)
            .lineLimit(1)
            .fixedSize()
            .accessibilityAddTraits(.isHeader)
    }
}

/// 顶栏右侧按钮的图标（v0.63.1 书架 B5 的样子，v0.64.0 四页共用）：glass = 自己画直径 40 的玻璃圆
/// （iOS 26 去掉了导航栏自带的玻璃底），图标 18，外面留出 44×44 的点按区；false = 只给图标，底由导航栏画（iOS 26 以前）
struct HeaderCircleIcon: View {
    let symbol: String
    let glass: Bool
    /// 放在 HeaderTrailingGroup 里时有值：按量出来的位置整体右移（v0.64.1）
    @Environment(\.headerTrailingAlign) private var align

    var body: some View {
        if glass {
            let circle = Image(systemName: symbol)
                .font(.system(size: PageHeader.iconSize, weight: .semibold))
                .foregroundStyle(Color.primary)
                .frame(width: PageHeader.buttonSize, height: PageHeader.buttonSize)
                .glassPanel(in: Circle(), interactive: true)
                .frame(width: PageHeader.hitSize, height: PageHeader.hitSize)
                .contentShape(Rectangle())
            if let align {
                HeaderShiftedCircle(align: align) { circle }
            } else {
                circle
            }
        } else {
            Image(systemName: symbol)
        }
    }
}

// MARK: - 顶栏右侧圆的右边线对齐（v0.64.1）

/// 一组顶栏右侧圆共用的右移量：取最右边那颗圆「没挪之前」在窗口里的位置，算出挪到 PageHeader.circleTrailing 要挪多少。
/// 量的是没挪之前的位置（探针不在 offset 里面），所以挪完再量结果不变，不会来回跳
final class HeaderTrailingAlign: ObservableObject {
    @Published private(set) var shift: CGFloat = 0
    /// 每颗圆（探针）没挪之前的右边缘、目标右边缘（窗口坐标）
    private var rights: [ObjectIdentifier: CGFloat] = [:]
    private var target: CGFloat?

    func report(_ probe: ObjectIdentifier, frame: CGRect?, window: UIWindow?) {
        if let frame, let window {
            rights[probe] = frame.maxX
            target = window.bounds.width - window.safeAreaInsets.right - PageHeader.circleTrailing
        } else {
            rights.removeValue(forKey: probe)
        }
        recompute()
    }

    private func recompute() {
        guard let target, let right = rights.values.max() else { return }
        // 圆比 44 的点按区每边窄 2pt
        let circleRight = right - (PageHeader.hitSize - PageHeader.buttonSize) / 2
        var next = ((target - circleRight) * 2).rounded() / 2
        // 量出来的数明显不对（转场中途、横竖屏切换中）就不挪，宁可保持系统位置
        if next < -8 || next > 16 { next = 0 }
        if abs(next - shift) >= 0.5 { shift = next }
    }
}

private struct HeaderTrailingAlignKey: EnvironmentKey {
    static let defaultValue: HeaderTrailingAlign? = nil
}

extension EnvironmentValues {
    var headerTrailingAlign: HeaderTrailingAlign? {
        get { self[HeaderTrailingAlignKey.self] }
        set { self[HeaderTrailingAlignKey.self] = newValue }
    }
}

/// 顶栏右侧的一组玻璃圆（四页共用）：圆和圆之间 12pt；整组挪到和内容里的筛选圆、底部搜索圆同一条右边线
struct HeaderTrailingGroup<Content: View>: View {
    @StateObject private var align = HeaderTrailingAlign()
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        HStack(spacing: PageHeader.hitSpacing) { content }
            .environment(\.headerTrailingAlign, align)
    }
}

/// 一颗圆：画面和点按区一起右移；探针和圆并排放在 ZStack 里、自己不挪，量到的永远是没挪之前的位置
private struct HeaderShiftedCircle<CircleView: View>: View {
    @ObservedObject var align: HeaderTrailingAlign
    @ViewBuilder let circle: CircleView

    var body: some View {
        ZStack {
            HeaderEdgeProbe(align: align)
                .frame(width: PageHeader.hitSize, height: PageHeader.hitSize)
                .accessibilityHidden(true)
            circle.offset(x: align.shift)
        }
    }
}

/// 量自己在窗口里的位置（UIKit 坐标，导航栏里的 SwiftUI 坐标空间不可靠）
private struct HeaderEdgeProbe: UIViewRepresentable {
    let align: HeaderTrailingAlign

    func makeUIView(context: Context) -> HeaderEdgeProbeView {
        let view = HeaderEdgeProbeView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.align = align
        return view
    }

    func updateUIView(_ view: HeaderEdgeProbeView, context: Context) {
        view.align = align
        view.scheduleMeasure()
    }

    static func dismantleUIView(_ view: HeaderEdgeProbeView, coordinator: ()) {
        view.align?.report(ObjectIdentifier(view), frame: nil, window: nil)
    }
}

final class HeaderEdgeProbeView: UIView {
    weak var align: HeaderTrailingAlign?
    private var orientationObserver: NSObjectProtocol?

    deinit {
        if let orientationObserver { NotificationCenter.default.removeObserver(orientationObserver) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scheduleMeasure()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            align?.report(ObjectIdentifier(self), frame: nil, window: nil)
            return
        }
        scheduleMeasure()
        // 导航栏刚出现时按钮可能还在动画里：稍后再量一次
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.measure() }
        if orientationObserver == nil {
            orientationObserver = NotificationCenter.default.addObserver(forName: UIDevice.orientationDidChangeNotification,
                                                                         object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { self?.measure() }
            }
        }
    }

    /// 等这一轮布局结束再量（也避免在 SwiftUI 更新视图时改 @Published）
    func scheduleMeasure() {
        DispatchQueue.main.async { [weak self] in self?.measure() }
    }

    private func measure() {
        guard let window, bounds.width > 0 else { return }
        align?.report(ObjectIdentifier(self), frame: convert(bounds, to: nil), window: window)
    }
}

/// 主页面导航栏左侧的标题（笔记 / 统计 / 我的；书架有长按私密书架，自己写）
struct RootPageTitleToolbar: ToolbarContent {
    let title: String

    var body: some ToolbarContent {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .topBarLeading) { PageTitleText(title: title) }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarLeading) { PageTitleText(title: title) }
        }
        #else
        ToolbarItem(placement: .topBarLeading) { PageTitleText(title: title) }
        #endif
        // 导航栏中间不显示居中的小标题（标题在左侧）
        ToolbarItem(placement: .principal) {
            Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
        }
    }
}

extension View {
    /// 主页面顶栏：标题在导航栏左侧，和右侧按钮同一行（四页同一套位置和字号）
    func rootPageTitle(_ title: String) -> some View {
        self
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { RootPageTitleToolbar(title: title) }
    }

    /// iOS 26 上自己画玻璃圆的顶栏按钮放在这里：一个导航栏按钮里横排，圆和圆之间正好 12pt，不套导航栏自带的玻璃底
    func rootPageTrailingCircles<Buttons: View>(@ViewBuilder _ buttons: () -> Buttons) -> some View {
        let content = buttons()
        return self.toolbar {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: .topBarTrailing) {
                    HeaderTrailingGroup { content }
                }
                .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: PageHeader.hitSpacing) { content }
                }
            }
            #else
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: PageHeader.hitSpacing) { content }
            }
            #endif
        }
    }
}

enum HeaderGlass {
    /// 这台设备上顶栏按钮要不要自己画玻璃圆（iOS 26 起）
    static var available: Bool {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { return true }
        return false
        #else
        return false
        #endif
    }
}
