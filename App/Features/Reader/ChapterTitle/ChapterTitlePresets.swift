import Foundation

// MARK: - 内置标题样式

enum TitlePresets {
    static let prefix = "preset."

    private static func make(_ id: String, _ name: String, _ summary: String, _ edit: (inout ChapterTitleStyle) -> Void) -> ChapterTitleStyle {
        var style = ChapterTitleStyle()
        style.id = prefix + id
        style.name = name
        style.summary = summary
        edit(&style)
        return style
    }

    /// 头图卡片：章首一张插画，深色小卡片压在图上，卡片左边是插画主角的圆形头像
    private static func headerCard(_ id: String, _ name: String, image: String, card: String, cardNight: String,
                                   ink: String, accent: String) -> ChapterTitleStyle {
        make(id, name, "章首插画 + 压图小卡片，卡片带插画主角头像；在「头图」里换图，头像跟着换") { s in
            s.layout.arrangement = .inline
            s.layout.separator = "  "
            s.layout.align = .center
            s.layout.topMargin = 8
            s.layout.bottomSpacing = 26
            s.header.image.enabled = true
            s.header.image.sources = [image]
            s.header.image.fit = .fill
            s.header.image.anchor = .center
            s.header.aspect = 2.15
            s.header.radius = 14
            s.header.placement = .overlap
            s.header.overlap = 22
            s.box.enabled = true
            s.box.width = .fit
            s.box.fill = .solid(.hex(card, night: cardNight))
            s.box.radius = 9
            s.box.paddingTop = 8
            s.box.paddingBottom = 8
            s.box.paddingLeft = 10
            s.box.paddingRight = 16
            s.box.avatar = true
            s.box.shadow = TitleShadow(enabled: true, color: .hex(accent), x: 2, y: 2, blur: 0)
            s.numberText = .small(.hex(accent), scale: 0.78, weight: 600, spacing: 0.06)
            s.nameText = TitleTextStyle(font: TitleFonts.reading, size: 0.95, weight: 500, letterSpacing: 0.04, lineHeight: 1.2,
                                        fill: .solid(.hex(ink)))
            s.autoDark = false
        }
    }

    /// 通顶头图：头图铺满屏幕宽并顶到屏幕顶边（章首页不显示页眉），底边柔和地融进纸色，压图小卡片带头像
    private static func fullBleedCard(_ id: String, _ name: String, image: String, card: String, ink: String, accent: String) -> ChapterTitleStyle {
        var style = headerCard(id, name, image: image, card: card, cardNight: card, ink: ink, accent: accent)
        style.summary = "插画从屏幕最顶端铺下来，章首页不显示页眉；压图小卡片带插画主角头像"
        style.header.bleed = true
        style.header.bleedTop = true
        style.header.runningHeader = .hide
        style.header.aspect = 1.9
        style.header.radius = 0
        style.header.mask = TitleHeaderMask(shape: .soft, edge: .bottom, depth: 0.16)
        style.header.overlap = 24
        style.layout.bottomSpacing = 24
        return style
    }

    static let all: [ChapterTitleStyle] = [
        make("quiet", "静页余白", "极简居中，序号小字疏排，以一道细线收束留白") { s in
            s.numberText = .small(.theme(.muted), scale: 0.68, weight: 400, spacing: 0.3)
            s.nameText.size = 1.25
            s.nameText.weight = 400
            s.nameText.letterSpacing = 0.1
            s.layout.gap = 8
            s.layout.topMargin = 36
            s.ornament = TitleOrnament(kind: .line, position: .below, width: 0.12, thickness: 0.8, spacing: 16, color: .theme(.muted, 0.6))
        },
        make("double", "墨痕双界", "上下两道细线夹住标题，适合正文密集的作品") { s in
            s.box.enabled = true
            s.box.borderTop = 0.6
            s.box.borderBottom = 0.6
            s.box.borderColor = .theme(.text, 0.3)
            s.box.paddingTop = 18
            s.box.paddingBottom = 18
            s.box.radius = 0
            s.numberText = .small(.theme(.muted), scale: 0.68, weight: 400, spacing: 0.2)
            s.nameText.size = 1.2
            s.nameText.weight = 500
        },
        make("tag", "左锋题签", "左对齐，强调色竖线领起章名") { s in
            s.layout.align = .leading
            s.box.enabled = true
            s.box.borderLeft = 3.5
            s.box.borderColor = .theme(.accent)
            s.box.radius = 0
            s.box.paddingTop = 2
            s.box.paddingBottom = 2
            s.box.paddingLeft = 12
            s.box.paddingRight = 0
            s.numberText = .small(.theme(.muted), scale: 0.66, weight: 500, spacing: 0.1)
            s.nameText.size = 1.2
            s.nameText.weight = 650
            s.layout.gap = 3
        },
        make("dark", "暗幕章牌", "深色标题卡片，适合悬疑、暗色题材") { s in
            s.layout.align = .leading
            s.box.enabled = true
            s.box.fill = .solid(.hex("#1E2433", night: "#2A3145"))
            s.box.radius = 8
            s.box.paddingTop = 18
            s.box.paddingBottom = 18
            s.box.paddingLeft = 18
            s.box.paddingRight = 18
            s.box.shadow = TitleShadow(enabled: true, color: .hex("#000000", 0.25), x: 0, y: 4, blur: 10)
            s.numberText = .small(.hex("#FFFFFF", 0.5), scale: 0.66, weight: 500, spacing: 0.15)
            s.nameText.size = 1.2
            s.nameText.fill = .solid(.hex("#FFFFFF"))
            s.autoDark = false
        },
        make("purple", "缃紫章序", "暗紫序号、朱红章名，上下分色") { s in
            s.numberText = .small(.hex("#5B4A7A", night: "#B9A6DE"), scale: 0.78, weight: 600, spacing: 0.15)
            s.nameText.size = 1.35
            s.nameText.fill = .solid(.hex("#C0392B", night: "#F08A7E"))
            s.layout.gap = 8
        },
        make("emblem", "中央章徽", "胶囊章徽悬在章名上方") { s in
            s.numberText = .small(.theme(.background), scale: 0.6, weight: 600, spacing: 0.08)
            s.numberText.marker = TitleMarker(kind: .pill, color: .theme(.text), paddingX: 9, paddingY: 3)
            s.nameText.size = 1.25
            s.layout.gap = 14
        },
        make("frame", "边框索引", "完整细框 + 强调色粗边，结构清晰") { s in
            s.layout.align = .leading
            s.box.enabled = true
            s.box.borderTop = 1
            s.box.borderRight = 1
            s.box.borderBottom = 1
            s.box.borderLeft = 4
            s.box.borderColor = .theme(.accent, 0.8)
            s.box.radius = 2
            s.box.paddingTop = 14
            s.box.paddingBottom = 14
            s.numberText = .small(.theme(.muted), scale: 0.66, weight: 500)
            s.nameText.size = 1.15
        },
        make("ticket", "旧票章页", "暖纸色票卡、虚线边，胶囊序号") { s in
            s.box.enabled = true
            s.box.fill = .solid(.hex("#F3E9DA", night: "#3A332B"))
            s.box.borderTop = 1
            s.box.borderRight = 1
            s.box.borderBottom = 1
            s.box.borderLeft = 1
            s.box.borderStyle = .dashed
            s.box.borderColor = .hex("#C9B79A", night: "#7A6A55")
            s.box.radius = 4
            s.box.paddingTop = 20
            s.box.paddingBottom = 20
            s.numberText = .small(.hex("#FFFFFF"), scale: 0.6, weight: 600, spacing: 0.08)
            s.numberText.marker = TitleMarker(kind: .pill, color: .hex("#B5523B"), paddingX: 8, paddingY: 3)
            s.nameText.size = 1.25
            s.nameText.fill = .solid(.hex("#4A3B2A", night: "#EADBC4"))
            s.layout.gap = 12
            s.corners = TitleCorners(kind: .dots, size: 10, thickness: 1.5, inset: 7, color: .hex("#C9B79A", night: "#7A6A55"))
            s.autoDark = false
        },
        make("half", "半染标线", "半高色带标出序号，底线收束左对齐章名") { s in
            s.layout.align = .leading
            s.box.enabled = true
            s.box.borderBottom = 1
            s.box.borderColor = .theme(.text, 0.25)
            s.box.radius = 0
            s.box.paddingTop = 0
            s.box.paddingBottom = 12
            s.box.paddingLeft = 0
            s.box.paddingRight = 0
            s.numberText = .small(.theme(.text), scale: 0.72, weight: 600, spacing: 0.06)
            s.numberText.marker = TitleMarker(kind: .highlight, color: .theme(.accent, 0.3), paddingX: 3, paddingY: 0, radius: 1)
            s.nameText.size = 1.2
        },
        make("giant", "巨幅序标", "放大阿拉伯序号，以字号层级压住章名") { s in
            s.numbering.numeral = .arabic
            s.numbering.template = "{n}"
            s.numbering.padDigits = 2
            s.numberText = TitleTextStyle(font: "Georgia-Bold", size: 2.6, weight: 700, letterSpacing: 0, lineHeight: 1,
                                          fill: .solid(.theme(.accent, 0.85)))
            s.nameText.size = 1.0
            s.nameText.weight = 500
            s.nameText.letterSpacing = 0.12
            s.layout.gap = 2
        },
        headerCard("fox", "头图卡片 · 提灯小狐", image: "builtin:head_fox", card: "#26304A", cardNight: "#26304A",
                   ink: "#F3E7C9", accent: "#E8B44C"),
        headerCard("owl", "头图卡片 · 书堆猫头鹰", image: "builtin:head_owl", card: "#3B2A20", cardNight: "#3B2A20",
                   ink: "#F6EAD3", accent: "#D9A55B"),
        fullBleedCard("owl-top", "通顶头图 · 书堆猫头鹰", image: "builtin:head_owl", card: "#3B2A20", ink: "#F6EAD3", accent: "#D9A55B"),
        fullBleedCard("fox-top", "通顶头图 · 提灯小狐", image: "builtin:head_fox", card: "#26304A", ink: "#F3E7C9", accent: "#E8B44C"),
        make("banner", "卷首横幅", "插画铺满屏幕顶端并渐隐，章名叠在画上") { s in
            s.layout.arrangement = .numberAbove
            s.layout.bottomSpacing = 30
            s.header.image.enabled = true
            s.header.image.sources = ["builtin:head_fox", "builtin:head_owl"]
            s.header.image.rotation = .sequential
            s.header.image.brightness = 0.62
            s.header.image.nightDim = 0.2
            s.header.bleed = true
            s.header.bleedTop = true
            s.header.aspect = 1.6
            s.header.fade = .bottom
            s.header.placement = .behind
            s.numberText = .small(.hex("#FFFFFF", 0.85), scale: 0.7, weight: 500, spacing: 0.35)
            s.numberText.shadow = TitleShadow(enabled: true, color: .hex("#000000", 0.5), x: 0, y: 1, blur: 4)
            s.nameText.size = 1.55
            s.nameText.weight = 700
            s.nameText.fill = .solid(.hex("#FFFFFF"))
            s.nameText.shadow = TitleShadow(enabled: true, color: .hex("#000000", 0.55), x: 0, y: 2, blur: 8)
            s.autoDark = false
        },
        make("frontispiece", "宋刻扉页", "每章独占一页，花饰上下相夹，明朝体中文序号") { s in
            s.layout.fullPage = true
            s.numbering.numeral = .chinese
            s.numbering.template = "第{n}{u}"
            s.numberText = .small(.theme(.muted), scale: 0.8, weight: 400, spacing: 0.5)
            s.numberText.font = "HiraMinProN-W3"
            s.nameText = TitleTextStyle(font: "HiraMinProN-W6", size: 1.7, weight: 600, letterSpacing: 0.18, lineHeight: 1.35,
                                        fill: .solid(.theme(.text)))
            s.layout.gap = 18
            s.ornament = TitleOrnament(kind: .floral, position: .both, width: 0.42, thickness: 0.7, size: 18, spacing: 22,
                                       color: .theme(.accent, 0.8))
            s.dropCap = TitleDropCap(enabled: true, lines: 2, font: TitleFonts.followName, weight: 600, color: .theme(.accent))
        },
        make("vertical", "竖排题签", "古籍题签式竖排，细框收边，序号在右") { s in
            s.layout.arrangement = .vertical
            s.layout.align = .trailing
            s.layout.gap = 10
            s.layout.topMargin = 20
            s.box.enabled = true
            s.box.width = .fit
            s.box.borderTop = 1
            s.box.borderRight = 1
            s.box.borderBottom = 1
            s.box.borderLeft = 1
            s.box.borderStyle = .double
            s.box.borderTop = 3
            s.box.borderRight = 3
            s.box.borderBottom = 3
            s.box.borderLeft = 3
            s.box.borderColor = .theme(.accent, 0.75)
            s.box.radius = 0
            s.box.paddingTop = 14
            s.box.paddingBottom = 14
            s.box.paddingLeft = 12
            s.box.paddingRight = 12
            s.numberText = .small(.theme(.muted), scale: 0.72, weight: 400, spacing: 0)
            s.numberText.font = "HiraMinProN-W3"
            s.nameText = TitleTextStyle(font: "HiraMinProN-W6", size: 1.3, weight: 600, letterSpacing: 0, lineHeight: 1.05,
                                        fill: .solid(.theme(.text)))
            s.volume.mode = .hide
        },
        make("neon", "霓虹夜读", "渐变发光章名，英文序号疏排，夜间更好看") { s in
            s.numbering.numeral = .arabic
            s.numbering.template = "CHAPTER {n}"
            s.numbering.padDigits = 2
            s.numberText = .small(.theme(.accent), scale: 0.62, weight: 600, spacing: 0.45)
            s.numberText.font = "AvenirNext-DemiBold"
            s.nameText.size = 1.45
            s.nameText.weight = 800
            s.nameText.fill = .gradient(.hex("#FF5E9C", night: "#FF7AB0"), .hex("#4FA8FF", night: "#6FE3FF"), angle: 0)
            s.nameText.shadow = TitleShadow(enabled: true, color: .hex("#FF5E9C", 0.45), x: 0, y: 0, blur: 9)
            s.layout.gap = 10
            s.ornament = TitleOrnament(kind: .dots, position: .below, width: 0.2, thickness: 1.2, size: 10, spacing: 14,
                                       color: .hex("#4FA8FF", 0.8, night: "#6FE3FF"))
        },
        make("gilt", "金箔描边", "金色渐变描边章名，直角括线与菱纹点缀") { s in
            s.box.enabled = true
            s.box.paddingTop = 20
            s.box.paddingBottom = 20
            s.numberText = .small(.hex("#A8822E", night: "#D9B866"), scale: 0.7, weight: 500, spacing: 0.3)
            s.nameText.size = 1.5
            s.nameText.weight = 800
            s.nameText.fill = .gradient(.hex("#C9A227"), .hex("#F5E6A8"), angle: 90)
            s.nameText.stroke = TitleStroke(width: 0.6, color: .hex("#8A6A1F", night: "#C9A227"))
            s.corners = TitleCorners(kind: .doubleBrackets, size: 16, thickness: 1.4, inset: 2, color: .hex("#B8912F", night: "#D9B866"))
            s.ornament = TitleOrnament(kind: .diamond, position: .between, width: 0.36, thickness: 0.8, size: 12, spacing: 8,
                                       color: .hex("#B8912F", night: "#D9B866"))
            s.autoDark = false
        },
        make("magazine", "杂志大字", "大号序号与章名左右并排，副标题跟在下面") { s in
            s.layout.arrangement = .sideBySide
            s.layout.align = .leading
            s.numbering.numeral = .arabic
            s.numbering.template = "{n}"
            s.numbering.padDigits = 2
            s.numberText = TitleTextStyle(font: "Futura-Medium", size: 2.8, weight: 700, letterSpacing: -0.02, lineHeight: 1,
                                          fill: .solid(.theme(.accent)))
            s.nameText.size = 1.25
            s.nameText.weight = 700
            s.nameText.lineHeight = 1.2
            s.subtitleText = .small(.theme(.muted), scale: 0.8, weight: 400, spacing: 0.02)
            s.cleanup.subtitle = .both
            s.ornament = TitleOrnament(kind: .line, position: .below, width: 1, thickness: 2, spacing: 12, color: .theme(.text, 0.85))
        },
        make("watermark", "水印巨号", "超大淡色数字衬在章名后面") { s in
            s.watermark = TitleWatermark(enabled: true, source: .arabic, size: 5.5, font: "Georgia-Bold", color: .theme(.accent, 0.13))
            s.numberText = .small(.theme(.muted), scale: 0.66, weight: 500, spacing: 0.25)
            s.nameText.size = 1.4
            s.nameText.weight = 700
            s.layout.minHeight = 120
            s.layout.gap = 8
        },
        make("english", "英文书章", "Chapter Twelve 式英文序号，斜体章名与花饰") { s in
            s.numbering.numeral = .english
            s.numbering.template = "Chapter {n}"
            s.numberText = .small(.theme(.muted), scale: 0.8, weight: 400, spacing: 0.2)
            s.numberText.font = "Baskerville"
            s.numberText.uppercase = true
            s.nameText = TitleTextStyle(font: "Baskerville", size: 1.45, weight: 400, italic: true, letterSpacing: 0.02,
                                        lineHeight: 1.25, fill: .solid(.theme(.text)))
            s.ornament = TitleOrnament(kind: .floral, position: .between, width: 0.3, thickness: 0.6, size: 15, spacing: 10,
                                       color: .theme(.muted))
            s.dropCap = TitleDropCap(enabled: true, lines: 3, font: "Baskerville", weight: 400, color: .theme(.text), style: .plain)
        },
        make("dropcap", "书卷首字", "简洁章名配首字下沉，像纸书的章首") { s in
            s.layout.align = .leading
            s.numberText = .small(.theme(.accent), scale: 0.7, weight: 600, spacing: 0.18)
            s.nameText.size = 1.3
            s.nameText.weight = 700
            s.layout.gap = 4
            s.ornament = TitleOrnament(kind: .line, position: .below, width: 0.18, thickness: 2, spacing: 14, color: .theme(.accent))
            s.dropCap = TitleDropCap(enabled: true, lines: 3, font: TitleFonts.followName, weight: 700, color: .theme(.accent),
                                     style: .filled, boxColor: .theme(.accent, 0.12))
        },
        make("plain", "素净一行", "序号和章名同一行，左对齐，干净利落") { s in
            s.layout.arrangement = .inline
            s.layout.align = .leading
            s.layout.separator = "  "
            s.numberText = TitleTextStyle(size: 1.2, weight: 700, letterSpacing: 0.02, fill: .solid(.theme(.accent)))
            s.nameText.size = 1.2
            s.nameText.weight = 700
            s.layout.topMargin = 12
            s.layout.bottomSpacing = 22
        },
        make("seal", "朱印章名", "朱红方印序号，章名宋体居中") { s in
            s.layout.arrangement = .numberAbove
            s.numbering.numeral = .chinese
            s.numbering.template = "{n}"
            s.numberText = TitleTextStyle(font: "HiraMinProN-W6", size: 0.82, weight: 700, letterSpacing: 0.05, lineHeight: 1.1,
                                          fill: .solid(.hex("#FFFFFF")))
            s.numberText.marker = TitleMarker(kind: .box, color: .hex("#B43A2E", night: "#C4564A"), paddingX: 7, paddingY: 5, radius: 3)
            s.nameText = TitleTextStyle(font: "HiraMinProN-W6", size: 1.35, weight: 600, letterSpacing: 0.2, lineHeight: 1.3,
                                        fill: .solid(.theme(.text)))
            s.layout.gap = 16
            s.ornament = TitleOrnament(kind: .wave, position: .below, width: 0.16, thickness: 1, size: 12, spacing: 14,
                                       color: .hex("#B43A2E", 0.7, night: "#C4564A"))
        },
        make("paper", "纸笺纹理", "米色纸笺卡片，九宫格拉伸不变形，四角花饰") { s in
            s.box.enabled = true
            s.box.width = .percent
            s.box.widthPercent = 0.86
            s.box.fill = .gradient(.hex("#FBF5E8", night: "#2E2A24"), .hex("#F1E6CE", night: "#26221D"), angle: 90)
            s.box.borderTop = 1
            s.box.borderRight = 1
            s.box.borderBottom = 1
            s.box.borderLeft = 1
            s.box.borderColor = .hex("#D8C7A3", night: "#5C5242")
            s.box.radius = 6
            s.box.paddingTop = 22
            s.box.paddingBottom = 22
            s.box.shadow = TitleShadow(enabled: true, color: .hex("#7A5C2E", 0.18), x: 0, y: 3, blur: 8)
            s.corners = TitleCorners(kind: .floral, size: 13, thickness: 1, inset: 8, color: .hex("#B89B63", night: "#8C7A55"))
            s.numberText = .small(.hex("#9C7B45", night: "#C2A877"), scale: 0.7, weight: 500, spacing: 0.25)
            s.nameText.fill = .solid(.hex("#3F3426", night: "#EADFC8"))
            s.nameText.size = 1.3
            s.layout.gap = 10
            s.autoDark = false
        },
    ]

    static func preset(_ id: String) -> ChapterTitleStyle? { all.first { $0.id == id } }

    /// 旧版（v0.50 及以前）样式名 / 预设 id → 新预设
    static let legacyNames: [String: String] = [
        "静页余白": "quiet", "墨痕双界": "double", "左锋题签": "tag", "暗幕章牌": "dark", "缃紫章序": "purple",
        "中央章徽": "emblem", "边框索引": "frame", "旧票章页": "ticket", "半染标线": "half", "巨幅序标": "giant",
        "头图卡片 · 提灯小狐": "fox", "头图卡片 · 书堆猫头鹰": "owl",
        // v0.4x 组合标题样式的预设 id
        "simple": "quiet", "ink": "quiet", "quote": "tag", "divider": "double", "right": "plain", "diamond": "gilt",
    ]

    static func legacy(_ key: String) -> ChapterTitleStyle? {
        if let id = legacyNames[key] { return preset(prefix + id) }
        if key.contains("小狐") || key.contains("狐") { return preset(prefix + "fox") }
        if key.contains("猫头鹰") { return preset(prefix + "owl") }
        return nil
    }
}
