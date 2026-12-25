import SwiftUI

/// 四个主页面（书架 / 笔记 / 统计 / 我的）顶栏的同一套尺寸（v0.64.0，规格 B）。
/// 四页的标题都放在导航栏左侧、右侧按钮同一行（和 v0.62.0 的书架一样），所以标题的左距、距顶距离由导航栏统一决定，
/// 四页一定对齐：iOS 26 上在 428pt 宽的手机上实测标题左距约 20pt、右侧玻璃圆外沿距屏幕右边约 20pt。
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

    var body: some View {
        if glass {
            Image(systemName: symbol)
                .font(.system(size: PageHeader.iconSize, weight: .semibold))
                .foregroundStyle(Color.primary)
                .frame(width: PageHeader.buttonSize, height: PageHeader.buttonSize)
                .glassPanel(in: Circle(), interactive: true)
                .frame(width: PageHeader.hitSize, height: PageHeader.hitSize)
                .contentShape(Rectangle())
        } else {
            Image(systemName: symbol)
        }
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
                    HStack(spacing: PageHeader.hitSpacing) { content }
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
