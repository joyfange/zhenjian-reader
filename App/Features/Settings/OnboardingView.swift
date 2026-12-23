import SwiftUI

/// 首次打开的引导：三页介绍，最后「开始阅读」
struct OnboardingView: View {
    let onFinish: () -> Void
    @State private var page = 0

    private struct Page {
        let icon: String
        let tint: Color
        let title: String
        let detail: String
        let points: [(String, String)]
    }

    private let pages: [Page] = [
        Page(icon: "square.and.arrow.down.on.square", tint: .accentColor, title: "把书放进书架",
             detail: "支持 TXT、EPUB、MOBI / AZW3、PDF、Markdown、漫画 CBZ",
             points: [("plus.circle", "书架右上角「+」从「文件」导入"),
                      ("square.and.arrow.up", "在其他 App 里分享或「用枕简打开」"),
                      ("wifi", "「我的 › 局域网传书」用电脑浏览器拖进来")]),
        Page(icon: "book.pages", tint: .accentColor, title: "舒服地读，安心地听",
             detail: "排版、主题、翻页方式都可以按自己的习惯调",
             points: [("hand.tap", "点屏幕中间呼出菜单，左右两侧翻页"),
                      ("highlighter", "长按文字划线、写笔记，汇总在「笔记」"),
                      ("headphones", "听书可后台和锁屏播放，退出书也不停")]),
        Page(icon: "lock.shield", tint: .accentColor, title: "你的书只属于你",
             detail: "不需要账号，不收集任何数据",
             points: [("iphone", "书籍、进度和笔记都只保存在这台设备"),
                      ("externaldrive.badge.icloud", "可以备份到文件或自己的 WebDAV"),
                      ("chart.bar", "阅读时长只在本机统计，给你自己看")]),
    ]

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                ForEach(pages.indices, id: \.self) { index in
                    pageView(pages[index]).tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            HStack(spacing: 7) {
                ForEach(pages.indices, id: \.self) { index in
                    Capsule()
                        .fill(index == page ? Color.primary : Color.secondary.opacity(0.3))
                        .frame(width: index == page ? 20 : 7, height: 7)
                }
            }
            .animation(.spring(response: 0.3), value: page)
            .padding(.bottom, 22)
            Button {
                if page < pages.count - 1 {
                    withAnimation { page += 1 }
                } else {
                    onFinish()
                }
            } label: {
                Text(page < pages.count - 1 ? "继续" : "开始阅读")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
            }
            .glassProminentButtonStyle()
            .padding(.horizontal, 28)
            Button("跳过") { onFinish() }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.vertical, 14)
                .opacity(page < pages.count - 1 ? 1 : 0)
        }
        .frame(maxWidth: 560)
    }

    private func pageView(_ page: Page) -> some View {
        VStack(spacing: 26) {
            Spacer(minLength: 20)
            if page.title == pages[0].title {
                AppBadge(size: 92)
            } else {
                Image(systemName: page.icon)
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(page.tint)
                    .frame(width: 92, height: 92)
                    .background(page.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            }
            VStack(spacing: 10) {
                Text(page.title).font(.title.bold()).multilineTextAlignment(.center)
                Text(page.detail).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            VStack(alignment: .leading, spacing: 18) {
                ForEach(page.points.indices, id: \.self) { index in
                    HStack(spacing: 14) {
                        Image(systemName: page.points[index].0)
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(page.tint)
                            .frame(width: 28)
                        Text(page.points[index].1).font(.subheadline)
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(20)
            .glassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(.horizontal, 28)
            Spacer(minLength: 10)
        }
        .padding(.top, 20)
    }
}
