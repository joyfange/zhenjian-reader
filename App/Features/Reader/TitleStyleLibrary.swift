import SwiftUI
import UIKit

// MARK: - 预置样式

struct TitleStylePreset: Identifiable {
    let id: String
    let name: String
    let summary: String
    let make: () -> TitleStyleV2
}

enum TitleStylePresets {
    private static func style(_ name: String, type: Int = 1, _ build: (inout TitleStyleV2) -> Void) -> TitleStyleV2 {
        var style = TitleStyleV2()
        style.name = name
        style.type = type
        build(&style)
        return style
    }

    private static func headerCard(_ name: String, image: String) -> TitleStyleV2 {
        style(name, type: 0) { s in
            s.header.enabled = true
            s.header.images = [image]
            s.header.ratio = 3
            s.header.crop = 2
            s.header.titlePosition = 1
            s.header.overlap = 22
            s.header.maxHeight = 50
            s.header.mask = 0
            s.avatar = true
            s.title.fontSize = 14
            s.title.weight = 6
            s.title.textColor = .theme("text")
            s.title.backgroundColor = .theme("background")
            s.title.borderWidth = 1
            s.title.borderColor = .theme("text", 0.75)
            s.title.borderRadius = 8
            s.title.padding = [10, 12, 6, 6]
            s.title.css = "width: fit-content;"
        }
    }

    static let all: [TitleStylePreset] = [
        TitleStylePreset(id: "quiet", name: "静页余白", summary: "极简居中标题，以细线收束留白") {
            style("静页余白") { s in
                s.number.fontSize = 13; s.number.letterSpacing = 3; s.number.textColor = .theme("muted")
                s.title.fontSize = 23; s.title.weight = 4; s.title.letterSpacing = 2
                s.box.margin = [0, 0, 28, 0]
                s.box.padding = [0, 0, 0, 22]
                s.box.css = "border-bottom: 0.6px solid {textColor|a:0.3};"
            }
        },
        TitleStylePreset(id: "double", name: "墨痕双界", summary: "上下细线分隔，适合正文密集的作品") {
            style("墨痕双界") { s in
                s.number.fontSize = 13; s.number.textColor = .theme("muted")
                s.title.fontSize = 22; s.title.weight = 5
                s.box.padding = [0, 0, 18, 18]
                s.box.css = "border-top: 0.6px solid {textColor|a:0.3}; border-bottom: 0.6px solid {textColor|a:0.3};"
            }
        },
        TitleStylePreset(id: "tag", name: "左锋题签", summary: "左对齐标题，以主题色竖线强调") {
            style("左锋题签") { s in
                s.box.align = 1
                s.box.padding = [12, 0, 2, 2]
                s.box.css = "border-left: 3px solid {primaryColor};"
                s.number.fontSize = 12; s.number.textColor = .theme("muted")
                s.title.fontSize = 22; s.title.weight = 6
            }
        },
        TitleStylePreset(id: "dark", name: "暗幕章牌", summary: "深色标题卡片，适合悬疑或暗色题材") {
            style("暗幕章牌") { s in
                s.box.align = 1
                s.box.backgroundColor = .fixed("1E2433")
                s.box.borderRadius = 6
                s.box.padding = [18, 18, 18, 18]
                s.number.fontSize = 12; s.number.textColor = .fixed("FFFFFF", 0.5)
                s.title.fontSize = 22; s.title.weight = 6; s.title.textColor = .fixed("FFFFFF")
            }
        },
        TitleStylePreset(id: "purple", name: "缃紫章序", summary: "暗紫章节序号搭配朱红章名，形成上下分色") {
            style("缃紫章序") { s in
                s.number.fontSize = 14; s.number.weight = 6; s.number.letterSpacing = 2; s.number.textColor = .fixed("5B4A7A")
                s.title.fontSize = 24; s.title.weight = 6; s.title.textColor = .fixed("C0392B")
            }
        },
        TitleStylePreset(id: "emblem", name: "中央章徽", summary: "胶囊式章节序号居中悬于章名上方") {
            style("中央章徽") { s in
                s.number.fontSize = 11; s.number.weight = 6; s.number.textColor = .theme("background")
                s.number.backgroundColor = .theme("text"); s.number.borderRadius = 9
                s.number.padding = [9, 9, 2, 2]
                s.number.css = "width: fit-content;"
                s.title.fontSize = 22; s.title.weight = 6
            }
        },
        TitleStylePreset(id: "frame", name: "边框索引", summary: "完整细框搭配主题色粗边，结构清晰醒目") {
            style("边框索引") { s in
                s.box.align = 1
                s.box.borderWidth = 1; s.box.borderColor = .theme("text", 0.35)
                s.box.padding = [16, 16, 14, 14]
                s.box.css = "border-left: 4px solid {primaryColor};"
                s.number.fontSize = 12; s.number.textColor = .theme("muted")
                s.title.fontSize = 21; s.title.weight = 6
            }
        },
        TitleStylePreset(id: "ticket", name: "旧票章页", summary: "暖纸色票卡搭配胶囊式章节序号") {
            style("旧票章页") { s in
                s.box.backgroundColor = .fixed("F3E9DA")
                s.box.borderRadius = 4
                s.box.padding = [16, 16, 20, 20]
                s.box.css = "border: 1px dashed #C9B79A;"
                s.number.fontSize = 11; s.number.weight = 6; s.number.textColor = .fixed("FFFFFF")
                s.number.backgroundColor = .fixed("B5523B"); s.number.borderRadius = 8
                s.number.padding = [8, 8, 2, 2]; s.number.css = "width: fit-content;"
                s.title.fontSize = 22; s.title.weight = 6; s.title.textColor = .fixed("4A3B2A")
            }
        },
        TitleStylePreset(id: "half", name: "半染标线", summary: "半高色带标记序号，以底线收束左对齐章名") {
            style("半染标线") { s in
                s.box.align = 1
                s.box.padding = [0, 0, 0, 12]
                s.box.css = "border-bottom: 1px solid {textColor|a:0.25};"
                s.number.fontSize = 13; s.number.weight = 6; s.number.decoration = 6
                s.title.fontSize = 22; s.title.weight = 6
            }
        },
        TitleStylePreset(id: "giant", name: "巨幅序标", summary: "放大章节序号，以字号层级压章名") {
            style("巨幅序标") { s in
                s.number.fontSize = 44; s.number.weight = 7; s.number.textColor = .theme("accent", 0.85)
                s.title.fontSize = 18; s.title.weight = 5
            }
        },
        TitleStylePreset(id: "fox", name: "头图卡片 · 提灯小狐",
                         summary: "章首配一张图，标题卡片压在图上；在「头图」里换图，卡片上的头像跟着换") {
            headerCard("头图卡片 · 提灯小狐", image: TitleStyleLibrary.builtInImage("head_fox"))
        },
        TitleStylePreset(id: "owl", name: "头图卡片 · 书堆猫头鹰",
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
           let value = try? JSONDecoder().decode(TitleStyleLibraryData.self, from: raw) {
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
            let names = style.header.images + [style.box.backgroundImage, style.number.backgroundImage, style.title.backgroundImage].compactMap { $0 }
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
