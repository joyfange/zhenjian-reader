import SwiftUI
import UIKit

// MARK: - 预置样式

struct TitlePresetItem: Identifiable {
    let id: String
    let name: String
    let summary: String
    let make: () -> TitleStyleV2
}

enum TitleStylePresets {
    private static func style(_ name: String, type: Int = 1, box: String = "", number: String = "", title: String = "") -> TitleStyleV2 {
        var style = TitleStyleV2()
        style.name = name
        style.type = type
        style.box = TitleBox(css: box)
        style.number = TitleBox(css: number)
        style.title = TitleBox(css: title)
        return style
    }

    /// 头图卡片：章首一张图，深色小卡片压在图上，卡片左边露出头图里的角色（在「头图」里换图，卡片上的头像跟着换）
    static func headerCardCSS(fallback: String) -> String {
        """
        display: block;
        width: fit-content;
        max-width: calc(86% - 3.5em);
        margin: 0 auto;
        padding: 0 0.8em 0 2.7em;
        line-height: 2.1em;
        text-align: left;
        text-indent: 0;
        font-size: 0.92em;
        font-weight: 500;
        border-radius: 0.5em;
        color: rgba(243,231,201,1);
        border-left: 1px solid #26304A;
        background-color: rgba(38,48,74,1);
        background-image: linear-gradient(#26304A, #26304A), linear-gradient(#26304A, #26304A), var(--head-image, url("../\(fallback)"));
        background-origin: content-box, border-box, padding-box;
        background-clip: content-box, border-box, padding-box;
        background-position: 0 0, 0 2.1em, -1.9em -0.25em;
        background-size: auto, 100% 100%, 6em 4em;
        background-repeat: no-repeat, no-repeat, no-repeat;
        box-shadow: 2px 2px 1.5px #E8B44C;
        """
    }

    private static func headerCard(_ name: String, image: String) -> TitleStyleV2 {
        var s = style(name, type: 0, box: headerCardCSS(fallback: image), title: "font-size: inherit;\nfont-weight: inherit;")
        s.header.enabled = true
        s.header.images = [image]
        s.header.ratio = 3
        s.header.crop = 2
        s.header.titlePosition = 1
        s.header.overlap = 22
        s.header.maxHeight = 50
        s.header.mask = 0
        return s
    }

    static let all: [TitlePresetItem] = [
        TitlePresetItem(id: "quiet", name: "静页余白", summary: "极简居中标题，以细线收束留白") {
            style("静页余白",
                  box: "margin: 8px 0 0 0;\npadding: 0 0 22px 0;\nborder-bottom: 0.6px solid {textColor|a:0.3};",
                  number: "font-size: 13px;\nletter-spacing: 3px;\ncolor: {mutedColor};",
                  title: "font-size: 23px;\nfont-weight: 400;\nletter-spacing: 2px;")
        },
        TitlePresetItem(id: "double", name: "墨痕双界", summary: "上下细线分隔，适合正文密集的作品") {
            style("墨痕双界",
                  box: "padding: 18px 0;\nborder-top: 0.6px solid {textColor|a:0.3};\nborder-bottom: 0.6px solid {textColor|a:0.3};",
                  number: "font-size: 13px;\ncolor: {mutedColor};",
                  title: "font-size: 22px;\nfont-weight: 500;")
        },
        TitlePresetItem(id: "tag", name: "左锋题签", summary: "左对齐标题，以主题色竖线强调") {
            style("左锋题签",
                  box: "text-align: left;\npadding: 2px 0 2px 12px;\nborder-left: 3px solid {primaryColor};",
                  number: "font-size: 12px;\ncolor: {mutedColor};",
                  title: "font-size: 22px;\nfont-weight: 600;")
        },
        TitlePresetItem(id: "dark", name: "暗幕章牌", summary: "深色标题卡片，适合悬疑或暗色题材") {
            style("暗幕章牌",
                  box: "text-align: left;\nbackground-color: #1E2433;\nborder-radius: 6px;\npadding: 18px;",
                  number: "font-size: 12px;\ncolor: rgba(255,255,255,0.5);",
                  title: "font-size: 22px;\nfont-weight: 600;\ncolor: #FFFFFF;")
        },
        TitlePresetItem(id: "purple", name: "缃紫章序", summary: "暗紫章节序号搭配朱红章名，形成上下分色") {
            style("缃紫章序",
                  number: "font-size: 14px;\nfont-weight: 600;\nletter-spacing: 2px;\ncolor: #5B4A7A;",
                  title: "font-size: 24px;\nfont-weight: 600;\ncolor: #C0392B;")
        },
        TitlePresetItem(id: "emblem", name: "中央章徽", summary: "胶囊式章节序号居中悬于章名上方") {
            style("中央章徽",
                  number: "width: fit-content;\nmargin: 0 auto 8px auto;\npadding: 2px 9px;\nfont-size: 11px;\nfont-weight: 600;\ncolor: {backgroundColor};\nbackground-color: {textColor};\nborder-radius: 999px;",
                  title: "font-size: 22px;\nfont-weight: 600;")
        },
        TitlePresetItem(id: "frame", name: "边框索引", summary: "完整细框搭配主题色粗边，结构清晰醒目") {
            style("边框索引",
                  box: "text-align: left;\npadding: 14px 16px;\nborder: 1px solid {textColor|a:0.35};\nborder-left: 4px solid {primaryColor};",
                  number: "font-size: 12px;\ncolor: {mutedColor};",
                  title: "font-size: 21px;\nfont-weight: 600;")
        },
        TitlePresetItem(id: "ticket", name: "旧票章页", summary: "暖纸色票卡搭配胶囊式章节序号") {
            style("旧票章页",
                  box: "background-color: #F3E9DA;\nborder: 1px dashed #C9B79A;\nborder-radius: 4px;\npadding: 20px 16px;",
                  number: "width: fit-content;\nmargin: 0 auto 8px auto;\npadding: 2px 8px;\nfont-size: 11px;\nfont-weight: 600;\ncolor: #FFFFFF;\nbackground-color: #B5523B;\nborder-radius: 999px;",
                  title: "font-size: 22px;\nfont-weight: 600;\ncolor: #4A3B2A;")
        },
        TitlePresetItem(id: "half", name: "半染标线", summary: "半高色带标记序号，以底线收束左对齐章名") {
            style("半染标线",
                  box: "text-align: left;\npadding: 0 0 12px 0;\nborder-bottom: 1px solid {textColor|a:0.25};",
                  number: "width: fit-content;\nmargin: 0 0 6px 0;\npadding: 0 4px;\nfont-size: 13px;\nfont-weight: 600;\nbackground-color: {primaryColor|a:0.22};",
                  title: "font-size: 22px;\nfont-weight: 600;")
        },
        TitlePresetItem(id: "giant", name: "巨幅序标", summary: "放大章节序号，以字号层级压章名") {
            style("巨幅序标",
                  number: "font-size: 44px;\nfont-weight: 700;\ncolor: {primaryColor|a:0.85};",
                  title: "font-size: 18px;\nfont-weight: 500;")
        },
        TitlePresetItem(id: "fox", name: "头图卡片 · 提灯小狐",
                        summary: "章首配一张图，标题卡片压在图上；在「头图」里换图，卡片上的头像跟着换") {
            headerCard("头图卡片 · 提灯小狐", image: TitleStyleLibrary.builtInImage("head_fox"))
        },
        TitlePresetItem(id: "owl", name: "头图卡片 · 书堆猫头鹰",
                        summary: "章首配一张图，标题卡片压在图上；在「头图」里换图，卡片上的头像跟着换") {
            headerCard("头图卡片 · 书堆猫头鹰", image: TitleStyleLibrary.builtInImage("head_owl"))
        },
    ]
}

// MARK: - 样式库（我的标题样式、分组、当前使用的样式）

struct TitleStyleLibraryData: Codable {
    var styles: [TitleStyleV2] = []
    var groups: [String] = []
    /// 全局使用的样式（nil = 不使用标题样式）
    var selectedID: String?
    /// 按书单独设置：书 id → 样式 id（空字符串 = 不使用）
    var bookStyles: [String: String] = [:]
    /// 按阅读主题单独设置：主题 id → 样式 id
    var themeStyles: [String: String] = [:]
    /// 生效书籍类型：0 全部书籍 · 1 精排书籍（EPUB 等）· 2 纯文本书籍（TXT 等）
    var bookType = 0
    /// 书的标题拆分规则（空 = 继承全局）
    var bookRegex: [String: String] = [:]

    init() {}

    private enum CodingKeys: String, CodingKey { case styles, groups, selectedID, bookStyles, themeStyles, bookType, bookRegex }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        styles = v(.styles, []); groups = v(.groups, []); selectedID = v(.selectedID, nil)
        bookStyles = v(.bookStyles, [:]); themeStyles = v(.themeStyles, [:]); bookType = v(.bookType, 0)
        bookRegex = v(.bookRegex, [:])
    }
}

@MainActor
final class TitleStyleLibrary: ObservableObject {
    static let shared = TitleStyleLibrary()
    private static let key = "reader.titleStyleLibrary.v2"

    @Published private(set) var data: TitleStyleLibraryData

    private init() {
        if let raw = UserDefaults.standard.data(forKey: Self.key),
           var value = try? JSONDecoder().decode(TitleStyleLibraryData.self, from: raw) {
            // v0.49.0 的头图卡片换成新版（卡片头像改由整体背景显示）
            for index in value.styles.indices where !value.styles[index].box.css.contains("head-image") {
                let name = value.styles[index].name
                if let preset = TitleStylePresets.all.first(where: { $0.name == name && ["fox", "owl"].contains($0.id) }) {
                    var fresh = preset.make()
                    fresh.id = value.styles[index].id
                    fresh.group = value.styles[index].group
                    fresh.header.images = value.styles[index].header.images.isEmpty ? fresh.header.images : value.styles[index].header.images
                    value.styles[index] = fresh
                }
            }
            data = value
        } else {
            // 第一次用新版：旧的标题样式不再使用；放两套头图卡片作为示例
            var initial = TitleStyleLibraryData()
            initial.styles = TitleStylePresets.all.filter { $0.id == "owl" || $0.id == "fox" }.map { $0.make() }
            data = initial
            persist()
        }
        applyToReader()
    }

    var styles: [TitleStyleV2] { data.styles }
    var groups: [String] { data.groups }
    var selected: TitleStyleV2? { data.selectedID.flatMap { id in data.styles.first { $0.id == id } } }

    func style(_ id: String) -> TitleStyleV2? { data.styles.first { $0.id == id } }

    func update(_ change: (inout TitleStyleLibraryData) -> Void) {
        var copy = data
        change(&copy)
        data = copy
        persist()
        applyToReader()
    }

    private func persist() {
        if let raw = try? JSONEncoder().encode(data) { UserDefaults.standard.set(raw, forKey: Self.key) }
    }

    /// 应用到阅读排版（全局样式）
    func applyToReader() {
        let chosen = selected
        let bookType = data.bookType
        ReaderTitleStyleStore.shared.update { config in
            config.advanced = chosen != nil
            config.v2 = chosen
            config.scope = bookType == 1 ? 2 : (bookType == 2 ? 1 : 0)
        }
    }

    /// 阅读页用的标题样式：本书单独设置 → 主题单独设置 → 全局（全局和主题受「生效书籍类型」限制）
    func readerConfig(base: ReaderTitleStyleConfig?, bookID: String, themeID: String, format: String) -> ReaderTitleStyleConfig? {
        var config = base ?? ReaderTitleStyleStore.shared.config.forLayout
        if let regex = data.bookRegex[bookID], !regex.isEmpty { config.numberRegex = regex }
        func with(_ id: String) -> ReaderTitleStyleConfig? {
            guard !id.isEmpty, let style = style(id) else { return nil }
            var copy = config
            copy.advanced = true
            copy.v2 = style
            return copy
        }
        if let id = data.bookStyles[bookID] { return with(id) }
        let rich = ["epub", "mobi", "azw3", "azw"].contains(format.lowercased())
        let allowed = data.bookType == 0 || (data.bookType == 1 && rich) || (data.bookType == 2 && !rich)
        guard allowed else { return nil }
        if let id = data.themeStyles[themeID] { return with(id) }
        guard let base, base.advanced, base.v2 != nil else { return nil }
        return config
    }

    func select(_ id: String?) {
        update { $0.selectedID = id }
    }

    func save(_ style: TitleStyleV2) {
        update { data in
            if let index = data.styles.firstIndex(where: { $0.id == style.id }) {
                data.styles[index] = style
            } else {
                data.styles.append(style)
            }
        }
    }

    func delete(_ ids: Set<String>) {
        update { data in
            data.styles.removeAll { ids.contains($0.id) }
            if let selected = data.selectedID, ids.contains(selected) { data.selectedID = nil }
        }
    }

    func move(_ ids: Set<String>, toGroup group: String) {
        update { data in
            for index in data.styles.indices where ids.contains(data.styles[index].id) { data.styles[index].group = group }
        }
    }

    /// 内置头图：第一次用时复制进标题资源目录
    nonisolated static func builtInImage(_ name: String) -> String {
        let fileName = name + ".jpg"
        let target = ReaderTitleStyleStore.assetDirectory.appendingPathComponent(fileName)
        if !FileManager.default.fileExists(atPath: target.path), let source = Bundle.main.url(forResource: name, withExtension: "jpg") {
            try? FileManager.default.createDirectory(at: ReaderTitleStyleStore.assetDirectory, withIntermediateDirectories: true)
            try? FileManager.default.copyItem(at: source, to: target)
        }
        return fileName
    }

    // MARK: 分享 / 导入

    struct ShareFile: Codable {
        var format = "zhenjian.titleStyles"
        var version = 2
        var styles: [TitleStyleV2]
        var assets: [String: String]
    }

    func exportFile(_ ids: Set<String>? = nil) -> URL? {
        let chosen = ids.map { set in data.styles.filter { set.contains($0.id) } } ?? data.styles
        guard !chosen.isEmpty else { return nil }
        var assets: [String: String] = [:]
        for style in chosen {
            let names = style.header.images + [style.box, style.number, style.title]
                .compactMap { TitleCSS.backgroundImage(CSSDecls($0.css)) }.filter { $0 != "@head" }
            for name in names where assets[name] == nil {
                if let raw = try? Data(contentsOf: ReaderTitleStyleStore.assetDirectory.appendingPathComponent(name)) {
                    assets[name] = raw.base64EncodedString()
                }
            }
        }
        let file = ShareFile(styles: chosen, assets: assets)
        guard let raw = try? JSONEncoder().encode(file) else { return nil }
        let name = chosen.count == 1 ? chosen[0].displayName : "标题样式（\(chosen.count) 个）"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name.replacingOccurrences(of: "/", with: "-") + ".zjtitle")
        do {
            try raw.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// 导入分享的标题样式；返回导入了几个
    func importFile(_ url: URL) -> Int {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let raw = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(ShareFile.self, from: raw) else { return 0 }
        try? FileManager.default.createDirectory(at: ReaderTitleStyleStore.assetDirectory, withIntermediateDirectories: true)
        for (name, base64) in file.assets {
            let target = ReaderTitleStyleStore.assetDirectory.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: target.path), let bytes = Data(base64Encoded: base64) {
                try? bytes.write(to: target, options: .atomic)
            }
        }
        update { data in
            for var style in file.styles {
                style.id = UUID().uuidString
                if !style.group.isEmpty, !data.groups.contains(style.group) { data.groups.append(style.group) }
                data.styles.append(style)
            }
        }
        return file.styles.count
    }
}
