import SwiftUI
import UIKit

// MARK: - 标题样式库：我的样式、分组、全局 / 按书选择、导入导出

struct ChapterTitleLibraryData: Codable {
    /// 我的样式（内置样式不存，复制后才出现在这里）
    var styles: [ChapterTitleStyle] = []
    var groups: [String] = []
    /// 全局使用的样式 id（nil = 不使用标题样式，用阅读设置里的简单标题）
    var globalID: String? = TitlePresets.prefix + "quiet"
    /// 按书单独设置：书 id → 样式 id（空字符串 = 这本书不用标题样式）
    var bookStyles: [String: String] = [:]
    /// 全局样式的生效范围：0 全部书 · 1 只用于 EPUB 等精排书 · 2 只用于 TXT 等纯文本
    var scope = 0
    /// 最近用过的颜色
    var recentColors: [RGBAColor] = []
    /// 我的颜色（手动收藏）
    var savedColors: [RGBAColor] = []
    /// 收藏的样式（内置、我的都能收藏），在样式库最上面「收藏」里，按收藏先后排
    var favorites: [String] = []
}

@MainActor
final class ChapterTitleLibrary: ObservableObject {
    static let shared = ChapterTitleLibrary()
    private static let key = "reader.chapterTitle.v3"

    @Published private(set) var data: ChapterTitleLibraryData

    private init() {
        if let raw = UserDefaults.standard.data(forKey: Self.key), let value = Self.decode(raw) {
            data = value
        } else {
            data = Self.migrate()
            persist()
        }
        TitleFontDownloader.shared.activateSaved()
    }

    // MARK: 读取

    var presets: [ChapterTitleStyle] { TitlePresets.all }
    var styles: [ChapterTitleStyle] { data.styles }
    var groups: [String] { data.groups }

    func style(_ id: String?) -> ChapterTitleStyle? {
        guard let id, !id.isEmpty else { return nil }
        return data.styles.first { $0.id == id } ?? TitlePresets.preset(id)
    }

    var globalStyle: ChapterTitleStyle? { style(data.globalID) }

    static func isRich(_ format: String) -> Bool {
        ["epub", "mobi", "azw3", "azw", "kf8"].contains(format.lowercased())
    }

    /// 这本书用的标题样式：本书单独设置优先，其次全局（受生效范围限制）；nil 表示用简单标题
    func effectiveStyle(bookID: String?, format: String) -> ChapterTitleStyle? {
        if let bookID, let id = data.bookStyles[bookID] { return id.isEmpty ? nil : style(id) }
        let rich = Self.isRich(format)
        switch data.scope {
        case 1 where !rich: return nil
        case 2 where rich: return nil
        default: return globalStyle
        }
    }

    /// 设置页里显示的当前样式名
    func summary(bookID: String? = nil) -> String {
        if let bookID, let id = data.bookStyles[bookID] {
            return id.isEmpty ? "本书不使用" : (style(id)?.name ?? "不使用") + "（本书）"
        }
        return globalStyle?.name ?? "不使用"
    }

    // MARK: 修改

    private func update(_ change: (inout ChapterTitleLibraryData) -> Void) {
        var copy = data
        change(&copy)
        data = copy
        persist()
    }

    private func persist() {
        if let raw = try? JSONEncoder().encode(data) { UserDefaults.standard.set(raw, forKey: Self.key) }
    }

    func selectGlobal(_ id: String?) { update { $0.globalID = id } }

    /// 本书：nil 跟随全局 · "" 不使用 · 其余为样式 id
    func selectForBook(_ bookID: String, _ id: String?) {
        update { data in
            if let id { data.bookStyles[bookID] = id } else { data.bookStyles.removeValue(forKey: bookID) }
        }
    }

    func setScope(_ scope: Int) { update { $0.scope = scope } }

    /// 所有书都用这个样式：设为全局、范围改成全部书、清掉每本书的单独设置
    func applyToAllBooks(_ id: String?) {
        update { data in
            data.globalID = id
            data.scope = 0
            data.bookStyles = [:]
        }
    }

    func isFavorite(_ id: String) -> Bool { data.favorites.contains(id) }

    func toggleFavorite(_ id: String) {
        update { data in
            if let index = data.favorites.firstIndex(of: id) { data.favorites.remove(at: index) } else { data.favorites.append(id) }
        }
    }

    /// 收藏的样式（已删除的跳过）
    var favoriteStyles: [ChapterTitleStyle] { data.favorites.compactMap { style($0) } }

    /// 保存（新建或覆盖）；内置样式不能覆盖，自动存成副本
    @discardableResult
    func save(_ style: ChapterTitleStyle) -> ChapterTitleStyle {
        var value = style
        if value.isPreset {
            value.id = UUID().uuidString
            value.name = uniqueName(value.name)
        }
        update { data in
            if let index = data.styles.firstIndex(where: { $0.id == value.id }) {
                data.styles[index] = value
            } else {
                data.styles.append(value)
            }
            if !value.group.isEmpty, !data.groups.contains(value.group) { data.groups.append(value.group) }
        }
        return value
    }

    @discardableResult
    func duplicate(_ id: String) -> ChapterTitleStyle? {
        guard var copy = style(id) else { return nil }
        copy.id = UUID().uuidString
        copy.name = uniqueName(copy.name + " 副本")
        return save(copy)
    }

    func uniqueName(_ base: String) -> String {
        let names = Set(data.styles.map(\.name))
        guard names.contains(base) else { return base }
        var index = 2
        while names.contains("\(base) \(index)") { index += 1 }
        return "\(base) \(index)"
    }

    func rename(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update { data in
            if let index = data.styles.firstIndex(where: { $0.id == id }) { data.styles[index].name = trimmed }
        }
    }

    func delete(_ ids: Set<String>) {
        update { data in
            data.styles.removeAll { ids.contains($0.id) }
            data.favorites.removeAll { ids.contains($0) }
            if let global = data.globalID, ids.contains(global) { data.globalID = nil }
            data.bookStyles = data.bookStyles.filter { !ids.contains($0.value) }
        }
    }

    func move(from source: IndexSet, to destination: Int) {
        update { $0.styles.move(fromOffsets: source, toOffset: destination) }
    }

    func setGroup(_ ids: Set<String>, group: String) {
        update { data in
            for index in data.styles.indices where ids.contains(data.styles[index].id) { data.styles[index].group = group }
            if !group.isEmpty, !data.groups.contains(group) { data.groups.append(group) }
        }
    }

    func addGroup(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update { data in if !data.groups.contains(trimmed) { data.groups.append(trimmed) } }
    }

    func renameGroup(_ old: String, to new: String) {
        let trimmed = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update { data in
            if let index = data.groups.firstIndex(of: old) { data.groups[index] = trimmed }
            for i in data.styles.indices where data.styles[i].group == old { data.styles[i].group = trimmed }
        }
    }

    func deleteGroup(_ name: String) {
        update { data in
            data.groups.removeAll { $0 == name }
            for i in data.styles.indices where data.styles[i].group == name { data.styles[i].group = "" }
        }
    }

    func moveGroups(from source: IndexSet, to destination: Int) {
        update { $0.groups.move(fromOffsets: source, toOffset: destination) }
    }

    func rememberColor(_ color: RGBAColor) {
        update { data in
            data.recentColors.removeAll { $0 == color }
            data.recentColors.insert(color, at: 0)
            if data.recentColors.count > 16 { data.recentColors.removeLast(data.recentColors.count - 16) }
        }
    }

    func saveColor(_ color: RGBAColor) {
        update { data in
            data.savedColors.removeAll { $0.hexString == color.hexString }
            data.savedColors.insert(color, at: 0)
            if data.savedColors.count > 32 { data.savedColors.removeLast(data.savedColors.count - 32) }
        }
    }

    func removeSavedColor(_ color: RGBAColor) {
        update { $0.savedColors.removeAll { $0 == color } }
    }

    // MARK: 分享码 / 文件

    struct ShareFile: Codable {
        var format = "zhenjian.chapterTitle"
        var version = 3
        var styles: [ChapterTitleStyle]
        /// 用到的导入图片：文件名 → base64
        var assets: [String: String] = [:]
    }

    static let codePrefix = "ZJTITLE:"

    private func shareFile(_ chosen: [ChapterTitleStyle]) -> ShareFile {
        var assets: [String: String] = [:]
        for style in chosen {
            let maskSources = style.header.mask.source.isEmpty ? [] : [style.header.mask.source]
            for source in style.header.image.sources + style.box.texture.sources + maskSources where assets[source] == nil {
                if let raw = TitleAssets.data(source) { assets[source] = raw.base64EncodedString() }
            }
        }
        return ShareFile(styles: chosen, assets: assets)
    }

    /// 分享码：一段可以复制粘贴的文字
    func shareCode(_ ids: [String]) -> String? {
        shareCode(for: ids.compactMap { style($0) })
    }

    func shareCode(for chosen: [ChapterTitleStyle]) -> String? {
        guard !chosen.isEmpty, let raw = try? JSONEncoder().encode(shareFile(chosen)) else { return nil }
        return Self.codePrefix + raw.base64EncodedString()
    }

    func exportFile(_ ids: [String]) -> URL? {
        let chosen = ids.compactMap { style($0) }
        guard !chosen.isEmpty, let raw = try? JSONEncoder().encode(shareFile(chosen)) else { return nil }
        let name = chosen.count == 1 ? chosen[0].name : "标题样式（\(chosen.count) 个）"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(name.replacingOccurrences(of: "/", with: "-") + ".zjtitle")
        do {
            try raw.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// 导入分享码或 JSON；返回导入的样式
    @discardableResult
    func importCode(_ text: String) -> [ChapterTitleStyle] {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var raw: Data?
        if !trimmed.hasPrefix("{"), let prefix = trimmed.range(of: Self.codePrefix) {
            // 分享码前面可能带着别的文字（「复制这段：ZJTITLE:…」）：从前缀后面取
            trimmed = String(trimmed[prefix.upperBound...])
            // 聊天软件转发时可能夹进换行、空格：去掉所有空白再解码
            var view = String.UnicodeScalarView()
            for scalar in trimmed.unicodeScalars where !CharacterSet.whitespacesAndNewlines.contains(scalar) { view.append(scalar) }
            let compact = String(view)
            raw = Data(base64Encoded: compact, options: .ignoreUnknownCharacters)
        } else {
            raw = trimmed.data(using: .utf8)
        }
        guard let raw else { return [] }
        return importData(raw)
    }

    @discardableResult
    func importFile(_ url: URL) -> [ChapterTitleStyle] {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let raw = try? Data(contentsOf: url) else { return [] }
        if let text = String(data: raw, encoding: .utf8), text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(Self.codePrefix) {
            return importCode(text)
        }
        return importData(raw)
    }

    private func importData(_ raw: Data) -> [ChapterTitleStyle] {
        guard let object = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else { return [] }
        var objects: [Any] = []
        if let list = object["styles"] as? [Any] { objects = list } else { objects = [object] }
        var renamed: [String: String] = [:]
        for (name, base64) in (object["assets"] as? [String: String]) ?? [:] {
            if let bytes = Data(base64Encoded: base64), let saved = TitleAssets.save(bytes) { renamed[name] = saved }
        }
        var imported: [ChapterTitleStyle] = []
        for item in objects {
            guard var style = TitleCodec.style(from: item) else { continue }
            style.id = UUID().uuidString
            style.name = uniqueName(style.name)
            style.header.image.sources = style.header.image.sources.compactMap { $0.hasPrefix("builtin:") ? $0 : renamed[$0] }
            style.box.texture.sources = style.box.texture.sources.compactMap { $0.hasPrefix("builtin:") ? $0 : renamed[$0] }
            if !style.header.mask.source.isEmpty, !style.header.mask.source.hasPrefix("builtin:") {
                style.header.mask.source = renamed[style.header.mask.source] ?? ""
            }
            imported.append(style)
        }
        guard !imported.isEmpty else { return [] }
        update { data in
            for style in imported {
                data.styles.append(style)
                if !style.group.isEmpty, !data.groups.contains(style.group) { data.groups.append(style.group) }
            }
        }
        return imported
    }

    // MARK: 存储与迁移

    private static func decode(_ raw: Data) -> ChapterTitleLibraryData? {
        guard let object = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else { return nil }
        var stylesObject = object
        stylesObject["styles"] = [Any]()
        guard var data = TitleCodec.decode(ChapterTitleLibraryData.self, from: stylesObject, defaults: ChapterTitleLibraryData()) else {
            return nil
        }
        // 每个样式单独宽松解码：个别坏数据不影响其它样式
        data.styles = ((object["styles"] as? [Any]) ?? []).compactMap { TitleCodec.style(from: $0) }
        return data
    }

    /// 从 v0.50 及以前的标题样式迁移：选中的样式换成最接近的新预设；自己做的头图样式保留图片
    private static func migrate() -> ChapterTitleLibraryData {
        var result = ChapterTitleLibraryData()
        let defaults = UserDefaults.standard
        var oldIDs: [String: String] = [:]   // 旧样式 id → 新样式 id
        if let raw = defaults.data(forKey: "reader.titleStyleLibrary.v2"),
           let old = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] {
            result.groups = (old["groups"] as? [String]) ?? []
            for item in (old["styles"] as? [[String: Any]]) ?? [] {
                guard let id = item["id"] as? String else { continue }
                let name = (item["name"] as? String) ?? ""
                let group = (item["group"] as? String) ?? ""
                let header = item["header"] as? [String: Any]
                let images = ((header?["images"] as? [String]) ?? []).map { image -> String in
                    if image.hasPrefix("head_owl") { return "builtin:head_owl" }
                    if image.hasPrefix("head_fox") { return "builtin:head_fox" }
                    return image
                }
                let headerOn = (header?["enabled"] as? Bool) ?? false
                if let preset = TitlePresets.legacy(name) {
                    var copy = preset
                    copy.id = UUID().uuidString
                    copy.name = name.isEmpty ? preset.name : name
                    copy.group = group
                    if headerOn, !images.isEmpty, copy.header.image.enabled { copy.header.image.sources = images }
                    result.styles.append(copy)
                    oldIDs[id] = copy.id
                } else {
                    // 手写 CSS 的样式无法逐条翻译：按有无头图换成最接近的预设，名字和图片保留
                    var copy = (headerOn ? TitlePresets.preset(TitlePresets.prefix + "fox") : TitlePresets.preset(TitlePresets.prefix + "quiet"))
                        ?? ChapterTitleStyle()
                    copy.id = UUID().uuidString
                    copy.name = (name.isEmpty ? "旧样式" : name) + "（迁移）"
                    copy.group = group
                    if headerOn, !images.isEmpty { copy.header.image.sources = images }
                    result.styles.append(copy)
                    oldIDs[id] = copy.id
                }
            }
            if let selected = old["selectedID"] as? String {
                result.globalID = oldIDs[selected]
            } else if old["selectedID"] == nil || old["selectedID"] is NSNull {
                result.globalID = nil
            }
            for (book, styleID) in (old["bookStyles"] as? [String: String]) ?? [:] {
                result.bookStyles[book] = styleID.isEmpty ? "" : (oldIDs[styleID] ?? "")
            }
            switch (old["bookType"] as? Int) ?? 0 {
            case 1: result.scope = 1
            case 2: result.scope = 2
            default: result.scope = 0
            }
            return result
        }
        // 更早的 v1 组合标题样式
        if let raw = defaults.data(forKey: "reader.titleStyle.v1"),
           let old = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] {
            let advanced = (old["advanced"] as? Bool) ?? false
            let preset = (old["presetID"] as? String).flatMap { TitlePresets.legacy($0) }
            result.globalID = advanced ? (preset?.id ?? TitlePresets.prefix + "quiet") : nil
            switch (old["scope"] as? Int) ?? 0 {
            case 1: result.scope = 2
            case 2: result.scope = 1
            default: result.scope = 0
            }
            return result
        }
        return result
    }
}
