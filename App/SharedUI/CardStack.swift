import SwiftUI

// MARK: - 独立长条卡片
//
// 一组设置不再挤在一块大卡片里用分隔线隔开，而是每一项一条独立的圆角玻璃长条，条与条之间留空（参照 Yuedu / legado-ios）。
// 写法不变：仍然在内容里放 MinePageDivider() 当分隔，它在这里只表示「这里换下一条」，不会画出来；
// 用 .cardFootnote() 标记的说明文字不放进长条，直接显示在长条之间。

private struct CardDividerTrait: _ViewTraitKey {
    static let defaultValue = false
}

private struct CardFootnoteTrait: _ViewTraitKey {
    static let defaultValue = false
}

extension View {
    /// 卡片之间的说明文字（不画成长条）
    func cardFootnote() -> some View {
        _trait(CardFootnoteTrait.self, true)
    }

    fileprivate func cardDivider() -> some View {
        _trait(CardDividerTrait.self, true)
    }
}

/// 分隔：在独立长条里表示「换下一条」，本身不显示
struct CardBreak: View {
    var body: some View {
        Color.clear.frame(width: 0, height: 0).cardDivider()
    }
}

enum CardStackStyle {
    /// 主题玻璃（设置页）
    case glass
    /// 浅浅的底色（朗读面板等浮层里）
    case tinted
}

struct CardStack<Content: View>: View {
    var style: CardStackStyle = .glass
    var spacing: CGFloat = 8
    var cornerRadius: CGFloat = 16
    var horizontalPadding: CGFloat = 16
    var verticalPadding: CGFloat = 0
    /// 每条长条的最小高度
    var minHeight: CGFloat = 0
    @ViewBuilder var content: Content

    var body: some View {
        _VariadicView.Tree(CardStackLayout(style: style, spacing: spacing, cornerRadius: cornerRadius,
                                           horizontalPadding: horizontalPadding, verticalPadding: verticalPadding,
                                           minHeight: minHeight)) {
            content
        }
    }
}

private struct CardStackLayout: _VariadicView_MultiViewRoot {
    let style: CardStackStyle
    let spacing: CGFloat
    let cornerRadius: CGFloat
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat
    let minHeight: CGFloat

    @ViewBuilder
    func body(children: _VariadicView.Children) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(children) { child in
                if child[CardDividerTrait.self] {
                    EmptyView()
                } else if child[CardFootnoteTrait.self] {
                    child
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    card(child)
                }
            }
        }
    }

    @ViewBuilder
    private func card(_ child: _VariadicView.Children.Element) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        switch style {
        case .glass:
            child
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, verticalPadding)
                .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
                .glassPanel(in: shape)
        case .tinted:
            child
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, verticalPadding)
                .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
                .background(shape.fill(Color.primary.opacity(0.05)))
        }
    }
}
