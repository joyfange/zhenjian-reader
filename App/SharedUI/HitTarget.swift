import SwiftUI

extension View {
    /// 把点按区往外扩（v0.60.8，点按区 ≥44pt）：看起来的大小、在排版里占的位置都不变——
    /// 先加边距并设成可点的形状，再用同样大小的负边距抵掉，只有手指点得到的范围变大。
    /// 用在按钮的 label 里（按钮的点按区就是 label 的可点形状）。
    func expandedHitArea(horizontal: CGFloat = 0, vertical: CGFloat = 0) -> some View {
        self
            .padding(.horizontal, horizontal)
            .padding(.vertical, vertical)
            .contentShape(Rectangle())
            .padding(.horizontal, -horizontal)
            .padding(.vertical, -vertical)
    }
}
