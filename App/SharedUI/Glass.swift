import SwiftUI

/// iOS 26 使用液态玻璃，低版本退回毛玻璃材质
extension View {
    /// 玻璃卡片：经典主题是原来的液态玻璃（iOS 26）/ 毛玻璃；外观主题改了界面效果或卡片背景时按主题绘制
    /// role = .overlay：弹出菜单、长按卡片这类浮层（v0.64.2，见 ThemeSurfaceRole）
    func glassPanel<S: Shape>(in shape: S, interactive: Bool = false, role: ThemeSurfaceRole = .card) -> some View {
        modifier(ThemedSurfaceModifier(shape: AnyShape(shape), isRoundedRect: S.self == RoundedRectangle.self,
                                       interactive: interactive, role: role))
    }

    /// 弹出面板：iOS 26 使用系统液态玻璃面板，低版本用毛玻璃
    @ViewBuilder
    func glassSheetBackground() -> some View {
        if #available(iOS 26.0, *) {
            self
        } else {
            self.presentationBackground(.ultraThinMaterial)
        }
    }

    @ViewBuilder
    func glassProminentButtonStyle() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent)
        }
        #else
        self.buttonStyle(.borderedProminent)
        #endif
    }

    @ViewBuilder
    func glassButtonStyle() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.buttonStyle(.glass)
        } else {
            self.buttonStyle(.bordered)
        }
        #else
        self.buttonStyle(.bordered)
        #endif
    }
}

/// 多个玻璃元素放在一起时合并渲染（iOS 26）
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// 列表行的玻璃底（参照 主流阅读软件 的独立玻璃行）：每行一块和卡片同款的主题玻璃，四周留一点空隙，
/// 不再用系统不透明的白色行，也不用会被背景染色的材质
struct GlassListRowBackground: View {
    var body: some View {
        Color.clear
            .glassPanel(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 2)
            .padding(.vertical, 3)
    }
}

extension View {
    /// 列表行改成独立的玻璃行（隐藏分隔线）
    func glassListRow() -> some View {
        listRowBackground(GlassListRowBackground())
            .listRowSeparator(.hidden)
    }
}


extension View {
    /// 阅读页的设置类弹窗（v0.60.8）：比半屏多一个小档（只占屏幕底部一小块）；中档及以下背景不压暗、
    /// 正文可以左右翻页看效果（点正文收起弹窗，见 ReaderPagerController.handleTap）。全屏档照旧压暗。
    /// 部署目标是 iOS 17，这几个 API（iOS 16 / 16.4）都可用
    func readerSettingsSheet(detent: Binding<PresentationDetent>) -> some View {
        self
            .presentationDetents([.height(ReaderSheetMetrics.small), .medium, .large], selection: detent)
            .presentationDragIndicator(.visible)
            .presentationContentInteraction(.scrolls)
            .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            .glassSheetBackground()
    }

    /// 阅读页弹出的页面：参照 主流阅读软件 半屏弹出（可上拉到全屏），带拖动条
    func readerHalfSheet() -> some View {
        self
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationContentInteraction(.scrolls)
            .glassSheetBackground()
    }
}

/// 阅读页弹窗的档位
enum ReaderSheetMetrics {
    /// 小档：导航栏 + 两三行设置，上面大半屏是正文
    static let small: CGFloat = 260
}
