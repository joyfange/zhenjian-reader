import SwiftUI
import UIKit
import CoreText
import PhotosUI

// 章节标题样式（参照 主流阅读软件 的「标题样式」：章节数 / 章节名拆分、元素组合、六个官方预设、我的预设、
// 浅色 / 深色两套、字体、章节数识别正则、导入导出）。标题由一组元素组成：章节数、章节名、文本、装饰线、线条、色块、图片。
// 阅读页用 CoreText 排版：线条、色块、图片画成图片占位（和插图同一套绘制）。

// MARK: - 模型

enum ReaderTitleElementKind: String, Codable, CaseIterable, Identifiable, Hashable {
    case chapterNumber, chapterName, text, ornament, line, block, image

    var id: String { rawValue }

    var title: String {
        switch self {
        case .chapterNumber: return "章节数"
        case .chapterName: return "章节名"
        case .text: return "文本"
        case .ornament: return "装饰线"
        case .line: return "线条"
        case .block: return "色块"
        case .image: return "图片"
        }
    }

    var icon: String {
        switch self {
        case .chapterNumber: return "number"
        case .chapterName: return "text.alignleft"
        case .text: return "textformat"
        case .ornament: return "suit.diamond"
        case .line: return "minus"
        case .block: return "rectangle.fill"
        case .image: return "photo"
        }
    }

    var isTextual: Bool { self == .chapterNumber || self == .chapterName || self == .text }
}

struct ReaderTitleElement: Codable, Identifiable, Hashable {
    var id = "qr-" + UUID().uuidString.prefix(8).lowercased()
    var kind: ReaderTitleElementKind
    /// 文本元素的文字（章节数、章节名用当前章节的值）
    var text = ""
    var hidden = false
    /// 0 左 · 1 居中 · 2 右
    var align = 1
    /// 字号：正文字号的倍数
    var fontScale = 1.0
    /// 字重 100…900
    var weight = 400
    var italic = false
    /// 空 = 跟随正文颜色（浅色 / 深色自动适配）
    var colorHex = ""
    var opacity = 1.0
    /// 字间距（pt）
    var letterSpacing = 0.0
    var marginTop = 0.0
    var marginBottom = 0.0
    var underline = false
    var strokeWidth = 0.0
    var strokeHex = "#000000"
    var cornerRadius = 0.0
    /// 线条 / 色块 / 图片 / 装饰线的宽度（pt）
    var width = 60.0
    /// 线条粗细 / 色块高度 / 图片高度（pt）
    var height = 1.0
    /// 色块颜色；空 = 跟随正文颜色
    var backgroundHex = ""
    /// 文字前画一道竖线（「竖线引用」）
    var leadingBar = false
    /// 图片资源文件名
    var imageName = ""
    /// 章节名元素显示整个标题（「单行」布局）
    var fullTitle = false

    init(kind: ReaderTitleElementKind) {
        self.kind = kind
        switch kind {
        case .chapterNumber:
            fontScale = 0.72; opacity = 0.55; letterSpacing = 1
        case .chapterName:
            fontScale = 1.3; weight = 500
        case .text:
            text = "◇ ◆ ◇"; fontScale = 0.7; opacity = 0.35; letterSpacing = 6
        case .ornament:
            width = 90; height = 1; opacity = 0.5
        case .line:
            width = 60; height = 1; opacity = 0.3
        case .block:
            width = 40; height = 4; cornerRadius = 2; opacity = 0.6
        case .image:
            width = 120; height = 40
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, text, hidden, align, fontScale, weight, italic, colorHex, opacity, letterSpacing,
             marginTop, marginBottom, underline, strokeWidth, strokeHex, cornerRadius, width, height,
             backgroundHex, leadingBar, imageName, fullTitle
    }

    /// 缺字段时取默认值（也能读 主流阅读软件 导出的标题样式）
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = (try? c.decode(ReaderTitleElementKind.self, forKey: .kind)) ?? .text
        self.init(kind: kind)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        id = v(.id, id); text = v(.text, text); hidden = v(.hidden, hidden)
        align = v(.align, align); fontScale = v(.fontScale, fontScale); weight = v(.weight, weight)
        italic = v(.italic, italic); colorHex = v(.colorHex, colorHex); opacity = v(.opacity, opacity)
        letterSpacing = v(.letterSpacing, letterSpacing); marginTop = v(.marginTop, marginTop)
        marginBottom = v(.marginBottom, marginBottom); underline = v(.underline, underline)
        strokeWidth = v(.strokeWidth, strokeWidth); strokeHex = v(.strokeHex, strokeHex)
        cornerRadius = v(.cornerRadius, cornerRadius); width = v(.width, width); height = v(.height, height)
        backgroundHex = v(.backgroundHex, backgroundHex); leadingBar = v(.leadingBar, leadingBar)
        imageName = v(.imageName, imageName); fullTitle = v(.fullTitle, fullTitle)
    }

    var layerTitle: String {
        switch kind {
        case .text: return text.isEmpty ? "文本" : "文本：\(text)"
        default: return kind.title
        }
    }
}

struct ReaderTitleTemplate: Codable, Hashable {
    var elements: [ReaderTitleElement]
    /// 上方间距（pt）
    var topSpacing = 16.0
    /// 与正文间距（pt）
    var bottomSpacing = 24.0

    init(elements: [ReaderTitleElement], topSpacing: Double = 16, bottomSpacing: Double = 24) {
        self.elements = elements
        self.topSpacing = topSpacing
        self.bottomSpacing = bottomSpacing
    }

    private enum CodingKeys: String, CodingKey { case elements, topSpacing, bottomSpacing }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        elements = (try? c.decodeIfPresent([ReaderTitleElement].self, forKey: .elements)) ?? []
        topSpacing = (try? c.decodeIfPresent(Double.self, forKey: .topSpacing)) ?? 16
        bottomSpacing = (try? c.decodeIfPresent(Double.self, forKey: .bottomSpacing)) ?? 24
    }
}

struct ReaderTitleMyPreset: Codable, Identifiable, Hashable {
    var id = UUID().uuidString
    var name: String
    var light: ReaderTitleTemplate
    var dark: ReaderTitleTemplate
}

struct ReaderTitleStyleConfig: Codable, Hashable {
    /// 组合样式：开启后用预设 / 元素排版标题；关闭时用简单样式（居中、字号、加粗）
    var advanced = false
    var presetID = "simple"
    var light: ReaderTitleTemplate
    var dark: ReaderTitleTemplate
    /// 字体："system" 系统 · "serif" 宋体 · "reading" 跟随正文 · 其余为导入字体的 PostScript 名
    var numberFont = "system"
    var nameFont = "reading"
    /// 章节数识别正则：第一个捕获组是章节数，第二个是章节名
    var numberRegex = ReaderTitleStyleConfig.defaultRegex
    var myPresets: [ReaderTitleMyPreset] = []
    /// 新版标题样式：一套参数生成标题（nil = 旧版元素组合）
    var design: TitleDesign? = nil
    /// 我的样式
    var myDesigns: [TitleDesign] = []
    /// 生效范围：0 全部书 · 1 只用于 TXT 等纯文本 · 2 只用于 EPUB 等精排书
    var scope = 0
    /// 新版标题样式（整体 / 序号 / 章名 / 头图）：有值时用它排标题
    var v2: TitleStyleV2? = nil

    static let defaultRegex = "^\\s*(第\\s*[0-9零〇一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]+\\s*[章节回卷集部篇话幕])\\s*[:：、.·\\-—]?\\s*(.*)$"

    init() {
        light = ReaderTitlePresets.simple.template
        dark = ReaderTitlePresets.simple.template
    }

    private enum CodingKeys: String, CodingKey {
        case advanced, presetID, light, dark, numberFont, nameFont, numberRegex, myPresets, design, myDesigns, scope, v2
    }

    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        advanced = v(.advanced, advanced); presetID = v(.presetID, presetID)
        light = v(.light, light); dark = v(.dark, dark)
        numberFont = v(.numberFont, numberFont); nameFont = v(.nameFont, nameFont)
        numberRegex = v(.numberRegex, numberRegex); myPresets = v(.myPresets, myPresets)
        design = v(.design, design); myDesigns = v(.myDesigns, myDesigns); scope = v(.scope, scope)
        v2 = v(.v2, v2)
    }

    /// 这本书（按格式）用不用标题样式
    func applies(toFormat format: String) -> Bool {
        let rich = ["epub", "mobi"].contains(format)
        switch scope {
        case 1: return !rich
        case 2: return rich
        default: return true
        }
    }

    func template(dark: Bool) -> ReaderTitleTemplate { dark ? self.dark : light }

    mutating func setTemplate(_ value: ReaderTitleTemplate, dark: Bool) {
        if dark { self.dark = value } else { light = value }
    }

    /// 阅读排版只需要的部分（不带我的预设，改预设不触发重排）
    var forLayout: ReaderTitleStyleConfig {
        var copy = self
        copy.myPresets = []
        copy.myDesigns = []
        return copy
    }
}

// MARK: - 官方预设

struct ReaderTitlePreset: Identifiable {
    let id: String
    let name: String
    let icon: String
    let template: ReaderTitleTemplate
}

enum ReaderTitlePresets {
    private static func element(_ kind: ReaderTitleElementKind, _ edit: (inout ReaderTitleElement) -> Void) -> ReaderTitleElement {
        var value = ReaderTitleElement(kind: kind)
        value.id = "qr-" + kind.rawValue.lowercased()
        edit(&value)
        return value
    }

    static let simple = ReaderTitlePreset(id: "simple", name: "简约居中", icon: "text.aligncenter", template: .init(elements: [
        element(.text) { $0.id = "qr-decoration-0"; $0.text = "◇ ◆ ◇"; $0.fontScale = 0.7; $0.opacity = 0.3; $0.letterSpacing = 6; $0.marginBottom = 8 },
        element(.chapterName) { $0.fontScale = 1.3; $0.weight = 500; $0.marginBottom = 4 },
        element(.chapterNumber) { $0.fontScale = 0.72; $0.opacity = 0.5; $0.letterSpacing = 1 }
    ], topSpacing: 16, bottomSpacing: 24))

    static let ink = ReaderTitlePreset(id: "ink", name: "水墨留白", icon: "drop", template: .init(elements: [
        element(.chapterNumber) { $0.fontScale = 0.7; $0.opacity = 0.45; $0.letterSpacing = 5; $0.marginBottom = 10 },
        element(.chapterName) { $0.fontScale = 1.45; $0.weight = 300; $0.letterSpacing = 3 },
        element(.line) { $0.width = 28; $0.height = 1; $0.opacity = 0.35; $0.marginTop = 16 }
    ], topSpacing: 40, bottomSpacing: 36))

    static let quote = ReaderTitlePreset(id: "quote", name: "竖线引用", icon: "text.quote", template: .init(elements: [
        element(.chapterNumber) { $0.align = 0; $0.fontScale = 0.75; $0.opacity = 0.5; $0.letterSpacing = 1; $0.marginBottom = 4 },
        element(.chapterName) { $0.align = 0; $0.fontScale = 1.3; $0.weight = 600; $0.leadingBar = true }
    ], topSpacing: 18, bottomSpacing: 26))

    static let divider = ReaderTitlePreset(id: "divider", name: "上下分隔", icon: "line.3.horizontal", template: .init(elements: [
        element(.line) { $0.id = "qr-line-top"; $0.width = 150; $0.opacity = 0.22; $0.marginBottom = 12 },
        element(.chapterName) { $0.fontScale = 1.25; $0.weight = 500; $0.marginBottom = 4 },
        element(.chapterNumber) { $0.fontScale = 0.72; $0.opacity = 0.5; $0.letterSpacing = 2; $0.marginBottom = 12 },
        element(.line) { $0.id = "qr-line-bottom"; $0.width = 150; $0.opacity = 0.22 }
    ], topSpacing: 18, bottomSpacing: 24))

    static let right = ReaderTitlePreset(id: "right", name: "右对齐", icon: "text.alignright", template: .init(elements: [
        element(.chapterNumber) { $0.align = 2; $0.fontScale = 0.75; $0.opacity = 0.5; $0.letterSpacing = 2; $0.marginBottom = 4 },
        element(.chapterName) { $0.align = 2; $0.fontScale = 1.35; $0.weight = 600 },
        element(.line) { $0.align = 2; $0.width = 40; $0.height = 2; $0.opacity = 0.4; $0.marginTop = 10 }
    ], topSpacing: 20, bottomSpacing: 26))

    static let diamond = ReaderTitlePreset(id: "diamond", name: "菱形装饰", icon: "suit.diamond", template: .init(elements: [
        element(.ornament) { $0.width = 110; $0.height = 1; $0.opacity = 0.45; $0.marginBottom = 10 },
        element(.chapterName) { $0.fontScale = 1.35; $0.weight = 600; $0.marginBottom = 6 },
        element(.chapterNumber) { $0.fontScale = 0.72; $0.opacity = 0.5; $0.letterSpacing = 2 }
    ], topSpacing: 20, bottomSpacing: 26))

    static let all: [ReaderTitlePreset] = [simple, ink, quote, divider, right, diamond]
}

// MARK: - 存储

final class ReaderTitleStyleStore: ObservableObject {
    static let shared = ReaderTitleStyleStore()
    private static let key = "reader.titleStyle.v1"

    @Published private(set) var config: ReaderTitleStyleConfig
    /// 阅读排版用的标题样式（没开组合样式时是 nil）
    var layoutConfig: ReaderTitleStyleConfig? { config.advanced ? config.forLayout : nil }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let value = try? JSONDecoder().decode(ReaderTitleStyleConfig.self, from: data) {
            config = value
        } else {
            config = ReaderTitleStyleConfig()
        }
    }

    func update(_ change: (inout ReaderTitleStyleConfig) -> Void) {
        var copy = config
        change(&copy)
        guard copy != config else { return }
        config = copy
        if let data = try? JSONEncoder().encode(copy) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    // MARK: 图片资源

    static var assetDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TitleAssets", isDirectory: true)
    }

    static func saveAsset(_ data: Data) -> String? {
        guard let image = UIImage(data: data), let png = image.pngData() else { return nil }
        try? FileManager.default.createDirectory(at: assetDirectory, withIntermediateDirectories: true)
        let name = "asset-\(UUID().uuidString.prefix(8).lowercased()).png"
        guard (try? png.write(to: assetDirectory.appendingPathComponent(name), options: .atomic)) != nil else { return nil }
        return name
    }

    static func assetImage(_ name: String) -> UIImage? {
        guard !name.isEmpty else { return nil }
        return ReaderImageCache.image(at: assetDirectory.appendingPathComponent(name).path)
    }

    // MARK: 导入导出（剪贴板文字，图片以 base64 带上）

    struct ExportFile: Codable {
        var format = "zhenjian.titleStyle"
        var version = 1
        var light: ReaderTitleTemplate
        var dark: ReaderTitleTemplate
        var numberFont: String?
        var nameFont: String?
        var numberRegex: String?
        var assets: [String: String]?
    }

    func exportText() -> String? {
        var assets: [String: String] = [:]
        for element in config.light.elements + config.dark.elements where element.kind == .image {
            if let data = try? Data(contentsOf: Self.assetDirectory.appendingPathComponent(element.imageName)) {
                assets[element.imageName] = data.base64EncodedString()
            }
        }
        let file = ExportFile(light: config.light, dark: config.dark, numberFont: config.numberFont,
                              nameFont: config.nameFont, numberRegex: config.numberRegex,
                              assets: assets.isEmpty ? nil : assets)
        guard let data = try? JSONEncoder().encode(file) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// 导入别人分享的样式（也认 主流阅读软件 导出的 JSON）；成功返回 true
    func importText(_ text: String) -> Bool {
        guard let data = text.data(using: .utf8),
              var file = try? JSONDecoder().decode(ExportFile.self, from: data),
              !(file.light.elements.isEmpty && file.dark.elements.isEmpty) else { return false }
        try? FileManager.default.createDirectory(at: Self.assetDirectory, withIntermediateDirectories: true)
        var renamed: [String: String] = [:]
        for (name, base64) in file.assets ?? [:] {
            if let bytes = Data(base64Encoded: base64), let fresh = Self.saveAsset(bytes) { renamed[name] = fresh }
        }
        for index in file.light.elements.indices where file.light.elements[index].kind == .image {
            file.light.elements[index].imageName = renamed[file.light.elements[index].imageName] ?? ""
        }
        for index in file.dark.elements.indices where file.dark.elements[index].kind == .image {
            file.dark.elements[index].imageName = renamed[file.dark.elements[index].imageName] ?? ""
        }
        update { config in
            config.advanced = true
            config.presetID = "custom"
            config.light = file.light.elements.isEmpty ? file.dark : file.light
            config.dark = file.dark.elements.isEmpty ? file.light : file.dark
            if let value = file.numberFont { config.numberFont = value }
            if let value = file.nameFont { config.nameFont = value }
            if let value = file.numberRegex, (try? NSRegularExpression(pattern: value)) != nil { config.numberRegex = value }
        }
        return true
    }
}

// MARK: - 排版

struct ReaderTitleRenderContext {
    let config: ReaderTitleStyleConfig
    let template: ReaderTitleTemplate
    let fontSize: CGFloat
    let foreground: UIColor
    /// 正文字体（「跟随正文」时用）
    let readingFont: (CGFloat, UIFont.Weight) -> UIFont
    /// true：给阅读页 CoreText 用（图片换成占位 + 绘制属性）；false：给预览的 UILabel 用（NSTextAttachment）
    var forEngine = false
    var vertical = false
    /// 正文宽度（头图等图片不超过它；0 = 不限）
    var maxWidth: CGFloat = 0
    /// 第几章（头图按章轮换用）
    var chapterIndex = 0
}

enum ReaderTitleRenderer {
    private static let expressionCache = NSCache<NSString, NSRegularExpression>()

    private static func expression(_ pattern: String) -> NSRegularExpression? {
        if let cached = expressionCache.object(forKey: pattern as NSString) { return cached }
        guard let value = try? NSRegularExpression(pattern: pattern) else { return nil }
        expressionCache.setObject(value, forKey: pattern as NSString)
        return value
    }

    /// 「第二章 木鸢」拆成章节数「第二章」和章节名「木鸢」；拆不出来时章节数为空、章节名是整个标题
    static func split(_ title: String, regex: String) -> (number: String, name: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = regex.isEmpty ? ReaderTitleStyleConfig.defaultRegex : regex
        guard let regex = expression(pattern),
              let match = regex.firstMatch(in: trimmed, range: NSRange(location: 0, length: (trimmed as NSString).length)),
              match.numberOfRanges >= 2 else {
            return ("", trimmed)
        }
        let ns = trimmed as NSString
        let number = match.range(at: 1).location == NSNotFound ? "" : ns.substring(with: match.range(at: 1))
        var name = ""
        if match.numberOfRanges >= 3, match.range(at: 2).location != NSNotFound {
            name = ns.substring(with: match.range(at: 2))
        }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // 只有「第二章」没有章节名：整个标题当章节名，章节数这一行不画（免得上下各写一遍）
        if name.isEmpty { return ("", trimmed) }
        return (number.trimmingCharacters(in: .whitespaces), name)
    }

    static func color(_ hex: String, fallback: UIColor, opacity: Double) -> UIColor {
        let base = UIColor(readerHex: hex) ?? fallback
        return base.withAlphaComponent(base.cgColor.alpha * CGFloat(min(max(opacity, 0), 1)))
    }

    static func uiWeight(_ weight: Int) -> UIFont.Weight {
        switch weight {
        case ..<250: return .ultraLight
        case ..<350: return .light
        case ..<450: return .regular
        case ..<550: return .medium
        case ..<650: return .semibold
        case ..<750: return .bold
        default: return .heavy
        }
    }

    static func font(spec: String, context: ReaderTitleRenderContext, size: CGFloat, weight: Int, italic: Bool) -> UIFont {
        let w = uiWeight(weight)
        var font: UIFont
        switch spec {
        case "reading":
            font = context.readingFont(size, w)
        case "serif":
            font = UIFont(name: weight >= 550 ? "STSongti-SC-Bold" : "STSongti-SC-Regular", size: size)
                ?? UIFont.systemFont(ofSize: size, weight: w)
        case "system", "":
            font = UIFont.systemFont(ofSize: size, weight: w)
        default:
            font = UIFont(name: spec, size: size) ?? UIFont.systemFont(ofSize: size, weight: w)
            if weight >= 600, let bold = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitBold)) {
                font = UIFont(descriptor: bold, size: size)
            }
        }
        if italic, let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitItalic)) {
            font = UIFont(descriptor: descriptor, size: size)
        }
        return font
    }

    /// 线条 / 色块 / 装饰线 / 图片画成图片
    static func attachmentImage(_ element: ReaderTitleElement, color ink: UIColor) -> UIImage? {
        let width = CGFloat(min(max(element.width, 1), 600))
        switch element.kind {
        case .line where element.text.hasPrefix("fade"):
            // 渐隐细线：fade 两端渐隐 · fadeRight 左实右隐 · fadeLeft 左隐右实
            let height = CGFloat(min(max(element.height, 0.5), 6))
            return UIGraphicsImageRenderer(size: CGSize(width: width, height: height)).image { context in
                fadeLine(in: context.cgContext, rect: CGRect(x: 0, y: 0, width: width, height: height), ink: ink, mode: element.text)
            }
        case .ornament where element.text == "star" || element.text == "dots":
            let height: CGFloat = 10
            return UIGraphicsImageRenderer(size: CGSize(width: width, height: height)).image { context in
                let cg = context.cgContext
                let mid = height / 2
                if element.text == "dots" {
                    ink.setFill()
                    let spacing: CGFloat = 9
                    for index in -1...1 {
                        let x = width / 2 + CGFloat(index) * spacing
                        let r: CGFloat = index == 0 ? 1.8 : 1.3
                        cg.fillEllipse(in: CGRect(x: x - r, y: mid - r, width: r * 2, height: r * 2))
                    }
                    return
                }
                // 两侧渐隐细线 + 中间四角星
                let star: CGFloat = 9
                let gap: CGFloat = 7
                let side = max((width - star - gap * 2) / 2, 0)
                let thickness = CGFloat(min(max(element.height, 0.5), 3))
                fadeLine(in: cg, rect: CGRect(x: 0, y: mid - thickness / 2, width: side, height: thickness), ink: ink, mode: "fadeLeft")
                fadeLine(in: cg, rect: CGRect(x: width - side, y: mid - thickness / 2, width: side, height: thickness), ink: ink, mode: "fadeRight")
                let c = CGPoint(x: width / 2, y: mid)
                let outer = star / 2, inner = star / 7
                let path = UIBezierPath()
                for i in 0..<8 {
                    let angle = CGFloat(i) * .pi / 4 - .pi / 2
                    let radius = i % 2 == 0 ? outer : inner
                    let point = CGPoint(x: c.x + cos(angle) * radius, y: c.y + sin(angle) * radius)
                    if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                path.close()
                ink.setFill()
                path.fill()
            }
        case .line, .block:
            let height = CGFloat(min(max(element.height, 0.5), 200))
            let fill = element.kind == .block
                ? color(element.backgroundHex, fallback: ink, opacity: element.backgroundHex.isEmpty ? 1 : element.opacity)
                : ink
            return UIGraphicsImageRenderer(size: CGSize(width: width, height: height)).image { _ in
                fill.setFill()
                UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: width, height: height),
                             cornerRadius: CGFloat(min(element.cornerRadius, Double(height) / 2))).fill()
            }
        case .ornament:
            let thickness = CGFloat(min(max(element.height, 0.5), 6))
            let diamond: CGFloat = 7
            let height = max(diamond, thickness) + 2
            return UIGraphicsImageRenderer(size: CGSize(width: width, height: height)).image { _ in
                ink.setFill()
                let mid = height / 2
                let gap: CGFloat = 6
                let lineWidth = max((width - diamond - gap * 2) / 2, 0)
                UIBezierPath(rect: CGRect(x: 0, y: mid - thickness / 2, width: lineWidth, height: thickness)).fill()
                UIBezierPath(rect: CGRect(x: width - lineWidth, y: mid - thickness / 2, width: lineWidth, height: thickness)).fill()
                let path = UIBezierPath()
                path.move(to: CGPoint(x: width / 2, y: mid - diamond / 2))
                path.addLine(to: CGPoint(x: width / 2 + diamond / 2, y: mid))
                path.addLine(to: CGPoint(x: width / 2, y: mid + diamond / 2))
                path.addLine(to: CGPoint(x: width / 2 - diamond / 2, y: mid))
                path.close()
                path.fill()
            }
        case .image where element.id == "td-header":
            // 章节头图：按设定的宽高裁切铺满（居中裁切），圆角
            guard let image = ReaderTitleStyleStore.assetImage(element.imageName) else { return nil }
            let height = CGFloat(min(max(element.height, 20), 600))
            let size = CGSize(width: width, height: height)
            let spec = HeaderSpec(element.text)
            let scale = max(width / max(image.size.width, 1), height / max(image.size.height, 1))
            let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let y: CGFloat = spec.crop == 0 ? 0 : (spec.crop == 2 ? height - drawn.height : (height - drawn.height) / 2)
            return UIGraphicsImageRenderer(size: size).image { context in
                UIBezierPath(roundedRect: CGRect(origin: .zero, size: size),
                             cornerRadius: CGFloat(min(element.cornerRadius, Double(height) / 2))).addClip()
                image.draw(in: CGRect(x: (width - drawn.width) / 2, y: y, width: drawn.width, height: drawn.height),
                           blendMode: .normal, alpha: CGFloat(min(max(element.opacity, 0), 1)))
                if spec.brightness < 0.99 {
                    UIColor.black.withAlphaComponent(CGFloat(1 - spec.brightness)).setFill()
                    context.fill(CGRect(origin: .zero, size: size))
                } else if spec.brightness > 1.01 {
                    UIColor.white.withAlphaComponent(CGFloat(min(spec.brightness - 1, 0.8))).setFill()
                    context.fill(CGRect(origin: .zero, size: size))
                }
                // 撕纸、笔刷、云边、波浪：把边缘擦成不规则的形状
                if spec.fade >= 4 {
                    HeaderMasks.erase(mode: spec.fade, size: size, context: context.cgContext)
                }
                // 渐隐蒙版：把边缘擦成透明，图片自然融进纸色
                if spec.fade > 0, spec.fade <= 3,
                   let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                             colors: [UIColor(white: 0, alpha: 0).cgColor, UIColor.black.cgColor] as CFArray,
                                             locations: [0, 1]) {
                    let cg = context.cgContext
                    cg.setBlendMode(.destinationOut)
                    let band = height * 0.42
                    cg.drawLinearGradient(gradient, start: CGPoint(x: 0, y: height - band), end: CGPoint(x: 0, y: height), options: [])
                    if spec.fade >= 2 {
                        cg.drawLinearGradient(gradient, start: CGPoint(x: 0, y: band * 0.7), end: .zero, options: [])
                    }
                    if spec.fade >= 3 {
                        let side = width * 0.16
                        cg.drawLinearGradient(gradient, start: CGPoint(x: side, y: 0), end: .zero, options: [])
                        cg.drawLinearGradient(gradient, start: CGPoint(x: width - side, y: 0), end: CGPoint(x: width, y: 0), options: [])
                    }
                    cg.setBlendMode(.normal)
                }
            }
        case .image:
            guard let image = ReaderTitleStyleStore.assetImage(element.imageName) else { return nil }
            let height = CGFloat(min(max(element.height, 1), 400))
            let ratio = min(width / max(image.size.width, 1), height / max(image.size.height, 1))
            let size = CGSize(width: max(image.size.width * ratio, 1), height: max(image.size.height * ratio, 1))
            return UIGraphicsImageRenderer(size: size).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size), blendMode: .normal, alpha: CGFloat(min(max(element.opacity, 0), 1)))
            }
        default:
            return nil
        }
    }

    /// 图片放进标题：预览用 NSTextAttachment；阅读页用图片占位（图片先写进临时目录，按路径绘制）
    private static func imagePiece(_ image: UIImage, key: String, paragraph: NSParagraphStyle, align: Int? = nil,
                                   context: ReaderTitleRenderContext, baselineOffset: CGFloat = 0) -> NSAttributedString {
        if context.forEngine, !context.vertical {
            // 横排：用普通的空格字符占位（字号定高度、字距补足宽度），不用 run delegate。
            // 真机上标题里出现 run delegate 和 2pt 小字号时，后面正文的段落会被当成一段排（缩进、段距丢失，短行被拉开）。
            // 占位用一个透明的汉字（不是空白字符，行首行尾不会被吞掉）；
            // 独占一行的装饰按对齐方式直接算横向位置，行内的竖线用字距补足宽度
            let path = TitleImageFiles.path(for: image, key: key)
            let size = image.size
            let fontSize = max(8, min(size.height / 1.15, 120))
            let font = UIFont.systemFont(ofSize: fontSize)
            let advance = ("一" as NSString).size(withAttributes: [.font: font]).width
            var attrs: [NSAttributedString.Key: Any] = [
                .readerImagePath: path,
                .readerImageFitSize: NSValue(cgSize: size),
                .paragraphStyle: paragraph,
                .font: font,
                .kern: size.width - advance,
                .foregroundColor: UIColor.clear,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): UIColor.clear.cgColor,
            ]
            if let align { attrs[.readerImageAlign] = NSNumber(value: align) }
            return NSAttributedString(string: "一", attributes: attrs)
        }
        if context.forEngine {
            let path = TitleImageFiles.path(for: image, key: key)
            var attrs: [NSAttributedString.Key: Any] = [
                .readerImagePath: path,
                .paragraphStyle: paragraph,
                .font: UIFont.systemFont(ofSize: 2),
            ]
            let size = image.size
            let delegate = context.vertical ? ImageRun.delegate(width: size.height, height: size.width)
                                            : ImageRun.delegate(width: size.width, height: size.height)
            if let delegate { attrs[NSAttributedString.Key(kCTRunDelegateAttributeName as String)] = delegate }
            return NSAttributedString(string: "\u{FFFC}", attributes: attrs)
        }
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = CGRect(x: 0, y: baselineOffset, width: image.size.width, height: image.size.height)
        let piece = NSMutableAttributedString(attachment: attachment)
        piece.addAttributes([.paragraphStyle: paragraph, .font: UIFont.systemFont(ofSize: 2)],
                            range: NSRange(location: 0, length: piece.length))
        return piece
    }

    /// 一章的标题块（以换行结尾）
    static func attributedTitle(_ title: String, context: ReaderTitleRenderContext) -> NSAttributedString {
        let parts = split(title, regex: context.config.numberRegex)
        let output = NSMutableAttributedString()
        // 先去掉隐藏的和没有内容的（标题里没有「第几章」时的章节数、空文本、没有图的图片），
        // 「标题上方」「与正文间距」加在真正画出来的第一个、最后一个元素上
        let visible = context.template.elements.map {
            prepared($0, title: title, maxWidth: context.maxWidth, chapterIndex: context.chapterIndex)
        }.filter { element in
            guard !element.hidden else { return false }
            switch element.kind {
            case .chapterNumber: return !parts.number.isEmpty
            case .text: return !element.text.isEmpty
            case .chapterName: return true
            default: return attachmentImage(element, color: context.foreground) != nil
            }
        }
        guard !visible.isEmpty else { return output }
        let ctColorKey = NSAttributedString.Key(kCTForegroundColorAttributeName as String)
        for (index, element) in visible.enumerated() {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = element.align == 0 ? .left : (element.align == 2 ? .right : .center)
            paragraph.paragraphSpacingBefore = CGFloat(element.marginTop) + (index == 0 ? CGFloat(context.template.topSpacing) : 0)
            // 阅读页（横排）：与正文间距用单独的一行占位，不靠段后距（富文本里段后距可能被后面的段落样式影响）
            let spacerBottom = context.forEngine && !context.vertical
            paragraph.paragraphSpacing = CGFloat(element.marginBottom)
                + (index == visible.count - 1 && !spacerBottom ? CGFloat(context.template.bottomSpacing) : 0)
            paragraph.lineBreakMode = .byWordWrapping
            let size = max(6, context.fontSize * CGFloat(element.fontScale))
            let ink = color(element.colorHex, fallback: context.foreground, opacity: element.opacity)
            if element.kind.isTextual {
                let text: String
                switch element.kind {
                case .chapterNumber: text = parts.number
                case .chapterName: text = element.fullTitle || parts.name.isEmpty ? title : parts.name
                default: text = element.text
                }
                // 标题里没有「第几章」时章节数这一行不画，免得多出空行
                if text.isEmpty { continue }
                let spec = element.kind == .chapterNumber ? context.config.numberFont : context.config.nameFont
                let font = self.font(spec: spec, context: context, size: size, weight: element.weight, italic: element.italic)
                var attributes: [NSAttributedString.Key: Any] = [
                    .font: font, .foregroundColor: ink, ctColorKey: ink.cgColor,
                    .paragraphStyle: paragraph, .kern: CGFloat(element.letterSpacing)
                ]
                if element.underline {
                    attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
                    attributes[.underlineColor] = context.forEngine ? ink.cgColor as Any : ink
                }
                if element.strokeWidth > 0 {
                    let stroke = UIColor(readerHex: element.strokeHex) ?? .black
                    // 负数：描边的同时保留填充
                    attributes[.strokeWidth] = -CGFloat(element.strokeWidth) / size * 100
                    attributes[.strokeColor] = context.forEngine ? stroke.cgColor as Any : stroke
                }
                if element.leadingBar {
                    let barHeight = max(font.capHeight * 1.45, 6)
                    let bar = UIGraphicsImageRenderer(size: CGSize(width: 3, height: barHeight)).image { _ in
                        ink.withAlphaComponent(0.85).setFill()
                        UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 3, height: barHeight), cornerRadius: 1.5).fill()
                    }
                    output.append(imagePiece(bar, key: "bar-\(ink.readerHex)-\(Int(barHeight * 10))", paragraph: paragraph,
                                             context: context, baselineOffset: (font.capHeight - barHeight) / 2))
                    output.append(NSAttributedString(string: "  ", attributes: attributes))
                }
                output.append(NSAttributedString(string: text, attributes: attributes))
                output.append(NSAttributedString(string: "\n", attributes: attributes))
            } else if let image = attachmentImage(element, color: ink) {
                let piece = imagePiece(image, key: imageKey(element, ink: ink), paragraph: paragraph, align: element.align,
                                       context: context)
                if element.id == "td-header", context.forEngine, !context.vertical, HeaderSpec(element.text).bleed {
                    let marked = NSMutableAttributedString(attributedString: piece)
                    marked.addAttribute(.readerImageBleed, value: NSNumber(value: true),
                                        range: NSRange(location: 0, length: marked.length))
                    output.append(marked)
                } else {
                    output.append(piece)
                }
                // 换行用和占位同样的字号（不用 2pt 小字号）
                let breakSize = context.forEngine && !context.vertical ? max(8, min(image.size.height / 1.15, 120)) : 2
                output.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: paragraph,
                                                                             .font: UIFont.systemFont(ofSize: breakSize)]))
            }
        }
        let gap = CGFloat(context.template.bottomSpacing)
        if context.forEngine, !context.vertical, gap >= 1, output.length > 0 {
            let spacer = NSMutableParagraphStyle()
            spacer.minimumLineHeight = gap
            spacer.maximumLineHeight = gap
            spacer.lineSpacing = 0
            spacer.paragraphSpacing = 0
            spacer.paragraphSpacingBefore = 0
            output.append(NSAttributedString(string: "\u{200B}\n", attributes: [
                .paragraphStyle: spacer, .font: UIFont.systemFont(ofSize: 1),
                .foregroundColor: UIColor.clear,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): UIColor.clear.cgColor,
            ]))
        }
        return output
    }

    /// 头图：从几张图里按章节挑一张（固定用第一张；随机按章节名定，每章固定不变）；图片宽度不超过正文宽度
    private static func prepared(_ element: ReaderTitleElement, title: String, maxWidth: CGFloat,
                                 chapterIndex: Int = 0) -> ReaderTitleElement {
        guard element.kind == .image else { return element }
        var copy = element
        let names = element.imageName.split(separator: "|").map(String.init).filter { !$0.isEmpty }
        let spec = HeaderSpec(element.text)
        if element.id == "td-header" {
            let base = maxWidth > 0 ? Double(maxWidth) : 300
            // 贴顶出血：占满正文宽度、不要圆角（页面再把它铺到屏幕边缘）
            copy.width = spec.bleed ? base : base * spec.widthRatio
            if spec.bleed { copy.cornerRadius = 0 }
        }
        if names.count > 1 {
            if spec.mode == "rotate" {
                copy.imageName = names[((chapterIndex % names.count) + names.count) % names.count]
            } else if spec.mode == "random" {
                var hash: UInt64 = 5381
                for byte in title.utf8 { hash = (hash &* 33) &+ UInt64(byte) }
                copy.imageName = names[Int(hash % UInt64(names.count))]
            } else {
                copy.imageName = names[0]
            }
        } else {
            copy.imageName = names.first ?? ""
        }
        if maxWidth > 0 { copy.width = min(copy.width, Double(maxWidth)) }
        return copy
    }

    /// 横向渐隐的细线
    private static func fadeLine(in cg: CGContext, rect: CGRect, ink: UIColor, mode: String) {
        guard rect.width > 0 else { return }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ink.getRed(&r, green: &g, blue: &b, alpha: &a)
        let solid = UIColor(red: r, green: g, blue: b, alpha: a).cgColor
        let clear = UIColor(red: r, green: g, blue: b, alpha: 0).cgColor
        let colors: [CGColor]
        let locations: [CGFloat]
        switch mode {
        case "fadeRight": colors = [solid, clear]; locations = [0, 1]
        case "fadeLeft": colors = [clear, solid]; locations = [0, 1]
        default: colors = [clear, solid, clear]; locations = [0, 0.5, 1]
        }
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray,
                                        locations: locations) else { return }
        cg.saveGState()
        cg.addPath(UIBezierPath(roundedRect: rect, cornerRadius: rect.height / 2).cgPath)
        cg.clip()
        cg.drawLinearGradient(gradient, start: CGPoint(x: rect.minX, y: rect.midY), end: CGPoint(x: rect.maxX, y: rect.midY), options: [])
        cg.restoreGState()
    }

    private static func imageKey(_ element: ReaderTitleElement, ink: UIColor) -> String {
        (element.kind == .line || element.kind == .ornament ? element.text.filter { $0.isLetter } + "-" : "") +
        "\(element.kind.rawValue)-\(Int(element.width * 10))x\(Int(element.height * 10))-r\(Int(element.cornerRadius * 10))"
            + "-\(ink.readerHex)-\(Int(element.opacity * 100))-\(element.backgroundHex)-\(element.imageName)"
            // 头图的裁切位置、亮度、渐隐等都存在 text 里：必须算进缓存键，否则阅读页一直用旧图，调了看不出效果
            + (element.id == "td-header" ? "-h" + element.text : "")
    }
}

extension ReaderTitleRenderer {
    /// 章首已经有插图：标题前面有图片，或标题后第一个有内容的位置就是图片
    /// （以前只看标题前有没有 U+FFFC，书里别的占位符也会被当成插图，导致没插图的章节也不加头图）
    static func chapterOpensWithImage(_ text: NSAttributedString, titleRange: NSRange) -> Bool {
        let length = text.length
        guard length > 0 else { return false }
        func isImage(at index: Int) -> Bool {
            text.attribute(.readerImagePath, at: index, effectiveRange: nil) != nil
                && text.attribute(.readerImageFitSize, at: index, effectiveRange: nil) == nil
        }
        let before = min(max(titleRange.location, 0), length)
        if before > 0 {
            var found = false
            text.enumerateAttribute(.readerImagePath, in: NSRange(location: 0, length: before)) { value, range, stop in
                if value != nil, isImage(at: range.location) { found = true; stop.pointee = true }
            }
            if found { return true }
        }
        let string = text.string as NSString
        var index = min(NSMaxRange(titleRange), length)
        let blanks = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}\u{2028}\u{2029}"))
        while index < length {
            if isImage(at: index) { return true }
            guard let scalar = UnicodeScalar(string.character(at: index)), blanks.contains(scalar) else { return false }
            index += 1
        }
        return false
    }
}

/// 头图元素的设置（存在元素的 text 里：取图方式;裁切位置;亮度;宽度比例;跳过已有插图）
struct HeaderSpec {
    var mode = "fixed"
    /// 0 靠上 · 1 居中 · 2 靠下
    var crop = 1
    var brightness = 1.0
    var widthRatio = 1.0
    var skipExisting = true
    /// 渐隐蒙版：0 无 · 1 底部 · 2 上下 · 3 四周（让图片边缘融进纸色）
    var fade = 0
    /// 贴顶出血：图片铺满屏幕顶部和左右两边
    var bleed = false

    init(_ raw: String) {
        let parts = raw.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        if let first = parts.first, !first.isEmpty { mode = first }
        if parts.count > 1, let value = Int(parts[1]) { crop = value }
        if parts.count > 2, let value = Double(parts[2]) { brightness = min(max(value, 0.3), 1.5) }
        if parts.count > 3, let value = Double(parts[3]) { widthRatio = min(max(value, 0.3), 1) }
        if parts.count > 4 { skipExisting = parts[4] != "0" }
        if parts.count > 5, let value = Int(parts[5]) { fade = min(max(value, 0), 8) }
        if parts.count > 6 { bleed = parts[6] == "1" }
    }

    init(mode: String, crop: Int, brightness: Double, widthRatio: Double, skipExisting: Bool, fade: Int = 0,
         bleed: Bool = false) {
        self.mode = mode; self.crop = crop; self.brightness = brightness
        self.widthRatio = widthRatio; self.skipExisting = skipExisting; self.fade = fade; self.bleed = bleed
    }

    var raw: String {
        "\(mode);\(crop);\(brightness);\(widthRatio);\(skipExisting ? 1 : 0);\(fade);\(bleed ? 1 : 0)"
    }
}

extension ReaderTitleRenderer {
    /// EPUB 等富文本：把章首标题（range）换成组合标题样式排出的标题。返回新文本和长度变化
    static func replaceHeading(in base: NSAttributedString, range: NSRange, chapterTitle: String,
                               style: LayoutStyle, maxWidth: CGFloat = 0,
                               chapterIndex: Int = 0) -> (text: NSAttributedString, delta: Int)? {
        guard let titleStyle = style.titleStyle, NSMaxRange(range) <= base.length else { return nil }
        let heading = (base.string as NSString).substring(with: range)
            .replacingOccurrences(of: "\u{2028}", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}")))
        let titleText = heading.isEmpty ? chapterTitle : heading
        if let v2 = titleStyle.v2 {
            // 新版标题样式：章首已有插图且勾了「跳过已有头图的章节」时不加头图
            let skip = v2.header.skipExisting && chapterOpensWithImage(base, titleRange: range)
            let block = NSMutableAttributedString(attributedString: TitleStyleRenderer.block(
                title: titleText, style: v2, layout: style, width: maxWidth, regex: titleStyle.numberRegex,
                chapterIndex: chapterIndex, includeHeader: !skip))
            guard block.length > 0 else { return nil }
            // 原来的标题连同后面的换行一起被替换：补一个换行，正文另起一段
            let rangeEndsWithBreak = range.length > 0
                && [0x0A, 0x2028].contains((base.string as NSString).character(at: NSMaxRange(range) - 1))
            if rangeEndsWithBreak {
                var attributes = block.attributes(at: block.length - 1, effectiveRange: nil)
                attributes.removeValue(forKey: .readerImagePath)
                attributes.removeValue(forKey: .readerImageFitSize)
                attributes.removeValue(forKey: NSAttributedString.Key(kCTRunDelegateAttributeName as String))
                block.append(NSAttributedString(string: "\n", attributes: attributes))
            }
            let delta = block.length - range.length
            TitleStyleRenderer.shiftDecorations(in: base, after: NSMaxRange(range), by: delta)
            TitleStyleRenderer.shiftDecorations(in: block, by: range.location)
            let replaced = NSMutableAttributedString(attributedString: base)
            replaced.replaceCharacters(in: range, with: block)
            return (replaced, delta)
        }
        var template = titleStyle.template(dark: style.palette.isDark)
        // 「跳过已有头图的章节」：标题前面已经有插图时不再加头图
        if let header = template.elements.first(where: { $0.id == "td-header" }),
           HeaderSpec(header.text).skipExisting, chapterOpensWithImage(base, titleRange: range) {
            template.elements.removeAll { $0.id == "td-header" }
        }
        let context = ReaderTitleRenderContext(
            config: titleStyle, template: template,
            fontSize: CGFloat(style.fontSize), foreground: style.palette.textColor,
            readingFont: { size, weight in style.font(size: Double(size), weight: weight) },
            forEngine: true, vertical: style.vertical, maxWidth: maxWidth, chapterIndex: chapterIndex)
        let block = ReaderTitleRenderer.attributedTitle(titleText, context: context)
        guard block.length > 0 else { return nil }
        let replaced = NSMutableAttributedString(attributedString: base)
        replaced.replaceCharacters(in: range, with: block)
        return (replaced, block.length - range.length)
    }
}

/// 阅读页里标题的线条、色块、图片：画好的图片存成临时文件，排版只记路径（和插图同一套绘制）
enum TitleImageFiles {
    private static let lock = NSLock()
    private static var written = Set<String>()

    static var directory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("TitleImages", isDirectory: true)
    }

    static func path(for image: UIImage, key: String) -> String {
        let safe = key.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }
        let url = directory.appendingPathComponent(String(safe) + "@\(Int(image.scale))x.png")
        lock.lock()
        defer { lock.unlock() }
        if !written.contains(url.path) || !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if let data = image.pngData() { try? data.write(to: url, options: .atomic) }
            written.insert(url.path)
        }
        return url.path
    }
}

// MARK: - 预览

struct ReaderTitlePreview: UIViewRepresentable {
    let text: NSAttributedString
    let background: UIColor

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    func updateUIView(_ label: UILabel, context: Context) {
        label.attributedText = text
        label.backgroundColor = background
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UILabel, context: Context) -> CGSize? {
        let width = proposal.width ?? 320
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(size.height, 40))
    }
}

// MARK: - 设置页

struct ReaderTitleStyleLegacyPage: View {
    @ObservedObject var settings: ReaderSettings
    let systemDark: Bool
    /// 预览用的章节名：从阅读页进来时是当前章，否则用示例
    var sampleTitle: String? = nil
    private var previewTitle: String {
        let value = sampleTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? "第一章 江湖夜雨" : value
    }
    @ObservedObject private var store = ReaderTitleStyleStore.shared
    @State private var editingDark = false
    @State private var fonts: [ImportedFont] = []
    @State private var message: String?
    @State private var naming = false
    @State private var presetName = ""
    @State private var tab: Tab = .presets

    enum Tab: String, CaseIterable, Hashable {
        case presets = "预设", elements = "元素", layout = "间距字体", share = "导入导出"
    }

    private var config: ReaderTitleStyleConfig { store.config }
    private var template: ReaderTitleTemplate { config.template(dark: editingDark) }

    private func updateTemplate(_ change: (inout ReaderTitleTemplate) -> Void) {
        store.update { config in
            var value = config.template(dark: editingDark)
            change(&value)
            config.setTemplate(value, dark: editingDark)
            config.presetID = "custom"
        }
    }

    var body: some View {
        MinePage(title: "标题样式") {
            preview
            MinePageSection(title: nil) {
                GlassSegmented(options: [(value: false, title: "简单样式"), (value: true, title: "组合样式")],
                               selection: Binding(get: { config.advanced }, set: { value in store.update { $0.advanced = value } }))
                    .padding(.vertical, 6)
            }
            if config.advanced {
                GlassSegmented(options: Tab.allCases.map { (value: $0, title: $0.rawValue) }, selection: $tab)
                switch tab {
                case .presets:
                    presetSection
                case .elements:
                    elementSection
                    MinePageSection(title: "可视化编辑", footer: "画布：点选元素后拖动换位置、换对齐，直接调大小；源码：整套样式以文字编辑，可整段复制、粘贴。") {
                        NavigationLink {
                            ReaderTitleCanvasPage(settings: settings, systemDark: systemDark, dark: editingDark)
                        } label: {
                            navRow("画布设计", detail: editingDark ? "深色主题" : "浅色主题")
                        }
                        .buttonStyle(.plain)
                        MinePageDivider()
                        NavigationLink {
                            ReaderTitleSourceEditor(dark: editingDark)
                        } label: {
                            navRow("源码编辑", detail: editingDark ? "深色主题" : "浅色主题")
                        }
                        .buttonStyle(.plain)
                    }
                case .layout:
                    spacingSection
                    fontSection
                    MinePageSection(title: "章节数识别", footer: "从标题里分出「第几章」和章节名；拆不出来时整个标题都当章节名。") {
                        NavigationLink {
                            ReaderTitleRegexEditor(regex: config.numberRegex) { value in store.update { $0.numberRegex = value } }
                        } label: {
                            navRow("识别规则", detail: config.numberRegex == ReaderTitleStyleConfig.defaultRegex ? "默认" : "自定义")
                        }
                        .buttonStyle(.plain)
                    }
                case .share:
                    shareSection
                }
            } else {
                simpleSection
            }
        }
        .onAppear {
            fonts = FontStore.list()
            editingDark = settings.effectivePalette(systemDark: systemDark).isDark
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        }
        .alert("保存为我的预设", isPresented: $naming) {
            TextField("预设名称", text: $presetName)
            Button("取消", role: .cancel) {}
            Button("保存") {
                let name = presetName.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { return }
                store.update { config in
                    config.myPresets.append(ReaderTitleMyPreset(name: String(name.prefix(20)), light: config.light, dark: config.dark))
                }
            }
        }
    }

    // MARK: 预览

    private var previewPalette: ReaderPalette {
        if editingDark == settings.effectivePalette(systemDark: systemDark).isDark {
            return settings.effectivePalette(systemDark: systemDark)
        }
        return settings.palette(for: editingDark ? settings.nightTheme : settings.dayTheme)
    }

    private var preview: some View {
        let palette = previewPalette
        let style = settings.layoutStyle(systemDark: systemDark)
        let text: NSAttributedString
        if config.advanced {
            let context = ReaderTitleRenderContext(
                config: config, template: template, fontSize: CGFloat(settings.fontSize), foreground: palette.textColor,
                readingFont: { size, weight in style.font(size: Double(size), weight: weight) })
            text = ReaderTitleRenderer.attributedTitle(previewTitle, context: context)
        } else {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = settings.titleCentered ? .center : .natural
            text = NSAttributedString(string: previewTitle, attributes: [
                .font: style.font(size: settings.fontSize + settings.titleSizeDelta, weight: settings.titleBold ? .bold : style.bodyWeight),
                .foregroundColor: palette.textColor, .paragraphStyle: paragraph
            ])
        }
        return VStack(alignment: .leading, spacing: 8) {
            ReaderTitlePreview(text: text, background: palette.backgroundColor)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(0..<3, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color(uiColor: palette.textColor).opacity(0.16))
                        .frame(height: 6)
                        .padding(.trailing, index == 2 ? 80 : 0)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        // 固定高度：换预设时预览高度不变，下面的内容不会上下跳
        .frame(height: 190, alignment: .top)
        .clipped()
        .background(Color(uiColor: palette.backgroundColor), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }

    // MARK: 简单样式

    private var simpleSection: some View {
        MinePageSection(title: "简单样式", footer: "简单样式用于 TXT；EPUB、MOBI 等保留书里自带的标题。想让所有格式的标题统一，请用组合样式。") {
            ValueSlider(title: "标题字号（比正文大）", value: $settings.titleSizeDelta, range: 0...16, step: 1,
                        format: { "+" + ValueSlider.integer($0) }, unit: "pt")
            MinePageDivider()
            Toggle("标题居中", isOn: $settings.titleCentered).frame(minHeight: 50)
            MinePageDivider()
            Toggle("标题加粗", isOn: $settings.titleBold).frame(minHeight: 50)
        }
    }

    // MARK: 预设

    private var presetSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("预设")
                .font(.themed(.footnote).weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 6)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(ReaderTitlePresets.all) { preset in
                    presetTile(preset.name, icon: preset.icon, selected: config.presetID == preset.id) {
                        store.update { config in
                            config.presetID = preset.id
                            config.light = preset.template
                            config.dark = preset.template
                        }
                    }
                }
                ForEach(config.myPresets) { preset in
                    presetTile(preset.name, icon: "person.crop.square", selected: config.presetID == preset.id) {
                        store.update { config in
                            config.presetID = preset.id
                            config.light = preset.light
                            config.dark = preset.dark
                        }
                    }
                    .contextMenu {
                        Button(role: .destructive) {
                            store.update { $0.myPresets.removeAll { $0.id == preset.id } }
                        } label: { Label("删除预设", systemImage: "trash") }
                    }
                }
                presetTile("存为预设", icon: "plus", selected: false) {
                    presetName = ""
                    naming = true
                }
            }
            if !config.myPresets.isEmpty {
                Text("长按我的预设可以删除。")
                    .font(.themed(.caption))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            }
        }
    }

    private func presetTile(_ title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 17))
                Text(title).font(.themed(.caption)).lineLimit(1)
            }
            .foregroundStyle(selected ? Color.accentColor : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 62)
            .glassPanel(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1.5))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: 元素

    private var elementSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("元素")
                    .font(.themed(.footnote).weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                PopoverMenu(items: ReaderTitleElementKind.allCases.map { kind in
                    PopoverMenuItem(title: kind.title, icon: kind.icon) {
                        updateTemplate { $0.elements.append(ReaderTitleElement(kind: kind)) }
                    }
                }) {
                    Label("添加", systemImage: "plus")
                        .font(.themed(.footnote).weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 6)
            GlassSegmented(options: [(value: false, title: "浅色主题"), (value: true, title: "深色主题")], selection: $editingDark)
            MinePageSection(title: nil, footer: "浅色、深色主题各用一套；从上到下就是标题里的排列顺序。") {
                if template.elements.isEmpty {
                    Text("还没有元素，点右上角「添加」。")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                ForEach(Array(template.elements.enumerated()), id: \.element.id) { index, element in
                    if index > 0 { MinePageDivider() }
                    elementRow(element, index: index)
                }
                MinePageDivider()
                Button {
                    let source = config.template(dark: editingDark)
                    store.update { $0.setTemplate(source, dark: !editingDark) }
                    message = editingDark ? "已同步到浅色主题" : "已同步到深色主题"
                } label: {
                    Label(editingDark ? "同步到浅色主题" : "同步到深色主题", systemImage: "arrow.left.arrow.right")
                        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func elementRow(_ element: ReaderTitleElement, index: Int) -> some View {
        HStack(spacing: 10) {
            Button {
                updateTemplate { $0.elements[index].hidden.toggle() }
            } label: {
                Image(systemName: element.hidden ? "eye.slash" : "eye")
                    .foregroundStyle(element.hidden ? Color.secondary : Color.accentColor)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(element.hidden ? "显示" : "隐藏")
            NavigationLink {
                ReaderTitleElementEditor(elementID: element.id, dark: editingDark)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: element.kind.icon).frame(width: 22).foregroundStyle(.secondary)
                    Text(element.layerTitle).lineLimit(1).foregroundStyle(element.hidden ? .secondary : .primary)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .frame(minHeight: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: 间距 / 字体 / 分享

    private var spacingSection: some View {
        MinePageSection(title: "间距") {
            ValueSlider(title: "标题上方", value: Binding(get: { template.topSpacing },
                                                      set: { value in updateTemplate { $0.topSpacing = value } }),
                        range: 0...120, step: 1, format: ValueSlider.integer, unit: "pt")
            MinePageDivider()
            ValueSlider(title: "与正文间距", value: Binding(get: { template.bottomSpacing },
                                                       set: { value in updateTemplate { $0.bottomSpacing = value } }),
                        range: 0...120, step: 1, format: ValueSlider.integer, unit: "pt")
        }
    }

    private var fontOptions: [(value: String, title: String)] {
        [("reading", "跟随正文"), ("system", "系统字体"), ("serif", "宋体")]
            + fonts.map { ($0.postScriptName, $0.displayName) }
    }

    private var fontSection: some View {
        MinePageSection(title: "字体") {
            PopoverPickerRow(title: "章节名", options: fontOptions,
                             selection: Binding(get: { config.nameFont }, set: { value in store.update { $0.nameFont = value } }))
            MinePageDivider()
            PopoverPickerRow(title: "章节数与文本", options: fontOptions,
                             selection: Binding(get: { config.numberFont }, set: { value in store.update { $0.numberFont = value } }))
        }
    }

    private var shareSection: some View {
        MinePageSection(title: "分享", footer: "导出会把标题样式（含图片）复制成一段文字；别人复制后点「导入」。") {
            actionRow("导出到剪贴板", icon: "square.and.arrow.up") {
                if let text = store.exportText() {
                    UIPasteboard.general.string = text
                    message = "已复制标题样式"
                }
            }
            MinePageDivider()
            actionRow("从剪贴板导入", icon: "square.and.arrow.down") {
                guard let text = UIPasteboard.general.string, store.importText(text) else {
                    message = "剪贴板里不是标题样式"
                    return
                }
                message = "已导入"
            }
            MinePageDivider()
            actionRow("恢复默认", icon: "arrow.counterclockwise") {
                store.update { config in
                    let presets = config.myPresets
                    config = ReaderTitleStyleConfig()
                    config.advanced = true
                    config.myPresets = presets
                }
            }
        }
    }

    private func actionRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func navRow(_ title: String, detail: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(detail).foregroundStyle(.secondary)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }
}

// MARK: - 元素编辑

private struct ReaderTitleElementEditor: View {
    let elementID: String
    let dark: Bool
    @ObservedObject private var store = ReaderTitleStyleStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var photo: PhotosPickerItem?
    @State private var textDraft = ""

    private var elements: [ReaderTitleElement] { store.config.template(dark: dark).elements }
    private var index: Int? { elements.firstIndex { $0.id == elementID } }

    private func update(_ change: @escaping (inout ReaderTitleElement) -> Void) {
        store.update { config in
            var template = config.template(dark: dark)
            guard let index = template.elements.firstIndex(where: { $0.id == elementID }) else { return }
            change(&template.elements[index])
            config.setTemplate(template, dark: dark)
            config.presetID = "custom"
        }
    }

    private func binding<T>(_ path: WritableKeyPath<ReaderTitleElement, T>, _ fallback: T) -> Binding<T> {
        Binding(get: { index.map { elements[$0][keyPath: path] } ?? fallback },
                set: { value in update { $0[keyPath: path] = value } })
    }

    private func colorBinding(_ path: WritableKeyPath<ReaderTitleElement, String>) -> Binding<Color> {
        Binding(get: { Color(uiColor: UIColor(readerHex: index.map { elements[$0][keyPath: path] } ?? "") ?? .label) },
                set: { value in update { $0[keyPath: path] = "#" + UIColor(value).readerHex } })
    }

    var body: some View {
        Group {
            if let index {
                content(elements[index], index: index)
            } else {
                Color.clear.onAppear { dismiss() }
            }
        }
    }

    private func content(_ element: ReaderTitleElement, index: Int) -> some View {
        MinePage(title: element.kind.title) {
            if element.kind == .text {
                MinePageSection(title: "文字") {
                    TextField("例如：◇ ◆ ◇", text: $textDraft)
                        .submitLabel(.done)
                        .onSubmit { let value = textDraft; update { $0.text = value } }
                        .frame(minHeight: 50)
                }
                .onAppear { textDraft = element.text }
                .onDisappear { let value = textDraft; update { $0.text = value } }
            }
            MinePageSection(title: "位置") {
                HStack {
                    Text("对齐")
                    Spacer()
                    GlassSegmented(options: [(value: 0, title: "左"), (value: 1, title: "中"), (value: 2, title: "右")],
                                   selection: binding(\.align, 1))
                        .frame(width: 180)
                }
                .frame(minHeight: 50)
                MinePageDivider()
                ValueSlider(title: "上边距", value: binding(\.marginTop, 0), range: 0...80, step: 1,
                            format: ValueSlider.integer, unit: "pt")
                MinePageDivider()
                ValueSlider(title: "下边距", value: binding(\.marginBottom, 0), range: 0...80, step: 1,
                            format: ValueSlider.integer, unit: "pt")
            }
            if element.kind.isTextual {
                MinePageSection(title: "文字样式") {
                    ValueSlider(title: "字号", value: binding(\.fontScale, 1), range: 0.4...3, step: 0.05,
                                format: ValueSlider.decimals(2), unit: "×")
                    MinePageDivider()
                    PopoverPickerRow(title: "字重", options: [(300, "细"), (400, "常规"), (500, "中等"), (600, "半粗"), (700, "粗"), (900, "特粗")],
                                     selection: binding(\.weight, 400))
                    MinePageDivider()
                    ValueSlider(title: "字间距", value: binding(\.letterSpacing, 0), range: 0...20, step: 0.5,
                                format: ValueSlider.decimals(1), unit: "pt")
                    MinePageDivider()
                    Toggle("斜体", isOn: binding(\.italic, false)).frame(minHeight: 50)
                    MinePageDivider()
                    Toggle("下划线", isOn: binding(\.underline, false)).frame(minHeight: 50)
                    MinePageDivider()
                    Toggle("前面加竖线", isOn: binding(\.leadingBar, false)).frame(minHeight: 50)
                    MinePageDivider()
                    ValueSlider(title: "描边", value: binding(\.strokeWidth, 0), range: 0...4, step: 0.5,
                                format: ValueSlider.decimals(1), unit: "pt")
                    if element.strokeWidth > 0 {
                        MinePageDivider()
                        ColorPicker("描边颜色", selection: colorBinding(\.strokeHex), supportsOpacity: false).frame(minHeight: 50)
                    }
                }
            } else {
                MinePageSection(title: "尺寸") {
                    ValueSlider(title: "宽度", value: binding(\.width, 60), range: 4...400, step: 1,
                                format: ValueSlider.integer, unit: "pt")
                    MinePageDivider()
                    ValueSlider(title: element.kind == .image ? "高度" : "粗细", value: binding(\.height, 1),
                                range: element.kind == .image ? 8...200 : 0.5...40, step: 0.5,
                                format: ValueSlider.decimals(1), unit: "pt")
                    if element.kind == .line || element.kind == .block {
                        MinePageDivider()
                        ValueSlider(title: "圆角", value: binding(\.cornerRadius, 0), range: 0...20, step: 0.5,
                                    format: ValueSlider.decimals(1), unit: "pt")
                    }
                }
            }
            if element.kind == .image {
                MinePageSection(title: "图片") {
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label(element.imageName.isEmpty ? "选择图片" : "更换图片", systemImage: "photo")
                            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .onChange(of: photo) { _, item in
                    guard let item else { return }
                    Task {
                        if let data = try? await item.loadTransferable(type: Data.self),
                           let name = ReaderTitleStyleStore.saveAsset(data) {
                            update { $0.imageName = name }
                        }
                        photo = nil
                    }
                }
            }
            MinePageSection(title: "颜色") {
                if element.kind != .image {
                    Toggle(element.kind == .block ? "跟随文字颜色" : "跟随正文颜色",
                           isOn: Binding(get: { (element.kind == .block ? element.backgroundHex : element.colorHex).isEmpty },
                                         set: { follow in
                                             update { value in
                                                 let hex = follow ? "" : "#E0563B"
                                                 if value.kind == .block { value.backgroundHex = hex } else { value.colorHex = hex }
                                             }
                                         }))
                        .frame(minHeight: 50)
                    if !(element.kind == .block ? element.backgroundHex : element.colorHex).isEmpty {
                        MinePageDivider()
                        ColorPicker("颜色", selection: colorBinding(element.kind == .block ? \.backgroundHex : \.colorHex),
                                    supportsOpacity: false)
                            .frame(minHeight: 50)
                    }
                    MinePageDivider()
                }
                ValueSlider(title: "不透明度", value: binding(\.opacity, 1), range: 0.05...1, step: 0.05,
                            format: ValueSlider.percent, unit: "%", inputScale: 100)
            }
            MinePageSection(title: "顺序") {
                Button {
                    move(index, by: -1)
                } label: {
                    Label("上移", systemImage: "arrow.up").frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(index == 0)
                MinePageDivider()
                Button {
                    move(index, by: 1)
                } label: {
                    Label("下移", systemImage: "arrow.down").frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(index >= elements.count - 1)
                MinePageDivider()
                Button(role: .destructive) {
                    store.update { config in
                        var template = config.template(dark: dark)
                        template.elements.removeAll { $0.id == elementID }
                        config.setTemplate(template, dark: dark)
                        config.presetID = "custom"
                    }
                    dismiss()
                } label: {
                    Label("删除这个元素", systemImage: "trash").frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                        .foregroundStyle(.red)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func move(_ index: Int, by delta: Int) {
        store.update { config in
            var template = config.template(dark: dark)
            let target = index + delta
            guard template.elements.indices.contains(index), template.elements.indices.contains(target) else { return }
            template.elements.swapAt(index, target)
            config.setTemplate(template, dark: dark)
            config.presetID = "custom"
        }
    }
}

// MARK: - 章节数识别正则

struct ReaderTitleRegexEditor: View {
    @State var regex: String
    let onSave: (String) -> Void
    @State private var sample = "第一百二十三章 江湖夜雨"

    private var valid: Bool { (try? NSRegularExpression(pattern: regex)) != nil }
    private var result: (number: String, name: String) { ReaderTitleRenderer.split(sample, regex: regex) }

    var body: some View {
        MinePage(title: "章节数识别") {
            MinePageSection(title: "正则", footer: valid ? "第一个括号是章节数，第二个括号是章节名。" : "正则写法有误，不会保存。") {
                TextField("正则", text: $regex, axis: .vertical)
                    .font(.system(.footnote, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.vertical, 12)
            }
            MinePageSection(title: "试一试") {
                TextField("章节标题", text: $sample).frame(minHeight: 50)
                MinePageDivider()
                HStack { Text("章节数"); Spacer(); Text(result.number.isEmpty ? "（无）" : result.number).foregroundStyle(.secondary) }
                    .frame(minHeight: 50)
                MinePageDivider()
                HStack { Text("章节名"); Spacer(); Text(result.name.isEmpty ? "（无）" : result.name).foregroundStyle(.secondary) }
                    .frame(minHeight: 50)
            }
            MinePageSection(title: nil) {
                Button("恢复默认规则") { regex = ReaderTitleStyleConfig.defaultRegex }
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
        }
        .onDisappear { if valid { onSave(regex) } }
    }
}


// MARK: - 画布设计（参照 主流阅读软件 标题样式的可视化设计：点选元素，拖动排序 / 对齐，直接调大小与间距）

private struct ReaderTitleCanvasPage: View {
    @ObservedObject var settings: ReaderSettings
    let systemDark: Bool
    let dark: Bool
    @ObservedObject private var store = ReaderTitleStyleStore.shared
    @State private var selectedID: String?
    @State private var dragOffset: CGSize = .zero

    private var template: ReaderTitleTemplate { store.config.template(dark: dark) }
    private var selectedIndex: Int? { selectedID.flatMap { id in template.elements.firstIndex { $0.id == id } } }

    private var palette: ReaderPalette {
        if dark == settings.effectivePalette(systemDark: systemDark).isDark { return settings.effectivePalette(systemDark: systemDark) }
        return settings.palette(for: dark ? settings.nightTheme : settings.dayTheme)
    }

    private func update(_ change: (inout ReaderTitleTemplate) -> Void) {
        store.update { config in
            var value = config.template(dark: dark)
            change(&value)
            config.setTemplate(value, dark: dark)
            config.presetID = "custom"
        }
    }

    /// 单个元素单独排版，画布上一块一块可以点选
    private func render(_ element: ReaderTitleElement) -> NSAttributedString {
        var single = element
        single.hidden = false
        let style = settings.layoutStyle(systemDark: systemDark)
        let context = ReaderTitleRenderContext(
            config: store.config, template: ReaderTitleTemplate(elements: [single], topSpacing: 0, bottomSpacing: 0),
            fontSize: CGFloat(settings.fontSize), foreground: palette.textColor,
            readingFont: { size, weight in style.font(size: Double(size), weight: weight) })
        return ReaderTitleRenderer.attributedTitle("第一章 江湖夜雨", context: context)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear.frame(height: CGFloat(template.topSpacing))
                    if template.elements.isEmpty {
                        Text("还没有元素，点下方「添加」。")
                            .foregroundStyle(Color(uiColor: palette.textColor).opacity(0.5))
                            .frame(maxWidth: .infinity, minHeight: 80)
                    }
                    ForEach(Array(template.elements.enumerated()), id: \.element.id) { index, element in
                        canvasItem(element, index: index)
                    }
                    Color.clear.frame(height: CGFloat(template.bottomSpacing))
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(0..<4, id: \.self) { line in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color(uiColor: palette.textColor).opacity(0.14))
                                .frame(height: 6)
                                .padding(.trailing, line == 3 ? 90 : 0)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
                .background(Color(uiColor: palette.backgroundColor), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
                .padding(16)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.snappy) { selectedID = nil } }
                Text(selectedIndex == nil ? "点选标题里的元素开始调整；上下拖动换位置，左右拖动换对齐。" : "拖动：上下换位置，左右换对齐。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
            }
            toolbar
        }
        .themePage(.settings)
        .navigationTitle("画布设计 · " + (dark ? "深色" : "浅色"))
        .navigationBarTitleDisplayMode(.inline)
        .hidesRootTabBar()
    }

    private func canvasItem(_ element: ReaderTitleElement, index: Int) -> some View {
        let selected = element.id == selectedID
        return ReaderTitlePreview(text: render(element), background: .clear)
            .opacity(element.hidden ? 0.3 : 1)
            .padding(.vertical, 2)
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(selected ? Color.accentColor : Color.clear, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
            .offset(selected ? dragOffset : .zero)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.snappy) { selectedID = selected ? nil : element.id } }
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        if selectedID != element.id { selectedID = element.id }
                        dragOffset = value.translation
                    }
                    .onEnded { value in
                        let dx = value.translation.width
                        let dy = value.translation.height
                        withAnimation(.snappy) {
                            dragOffset = .zero
                            if abs(dy) > abs(dx) {
                                let steps = Int((dy / 36).rounded())
                                if steps != 0 { move(element.id, by: steps) }
                            } else if abs(dx) > 40 {
                                update { template in
                                    guard let i = template.elements.firstIndex(where: { $0.id == element.id }) else { return }
                                    template.elements[i].align = min(2, max(0, template.elements[i].align + (dx > 0 ? 1 : -1)))
                                }
                            }
                        }
                    }
            )
    }

    private func move(_ id: String, by steps: Int) {
        update { template in
            guard let from = template.elements.firstIndex(where: { $0.id == id }) else { return }
            let to = min(max(from + steps, 0), template.elements.count - 1)
            guard to != from else { return }
            let item = template.elements.remove(at: from)
            template.elements.insert(item, at: to)
        }
    }

    private func edit(_ change: @escaping (inout ReaderTitleElement) -> Void) {
        guard let id = selectedID else { return }
        update { template in
            guard let i = template.elements.firstIndex(where: { $0.id == id }) else { return }
            change(&template.elements[i])
        }
    }

    // MARK: 底部工具条

    private var toolbar: some View {
        VStack(spacing: 10) {
            if let index = selectedIndex {
                let element = template.elements[index]
                HStack {
                    Label(element.layerTitle, systemImage: element.kind.icon)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    NavigationLink {
                        ReaderTitleElementEditor(elementID: element.id, dark: dark)
                    } label: {
                        Text("全部属性").font(.subheadline.weight(.medium))
                    }
                }
                GlassSegmented(options: [(value: 0, title: "左"), (value: 1, title: "中"), (value: 2, title: "右")],
                               selection: Binding(get: { element.align }, set: { value in edit { $0.align = value } }))
                HStack(spacing: 8) {
                    stepper(element.kind.isTextual ? "字号" : "宽度",
                            value: element.kind.isTextual ? String(format: "%.2f×", element.fontScale) : "\(Int(element.width))") { delta in
                        edit { item in
                            if item.kind.isTextual { item.fontScale = min(3, max(0.4, item.fontScale + 0.05 * delta)) }
                            else { item.width = min(400, max(4, item.width + 10 * delta)) }
                        }
                    }
                    stepper("上边距", value: "\(Int(element.marginTop))") { delta in
                        edit { $0.marginTop = min(80, max(0, $0.marginTop + 2 * delta)) }
                    }
                    stepper("下边距", value: "\(Int(element.marginBottom))") { delta in
                        edit { $0.marginBottom = min(80, max(0, $0.marginBottom + 2 * delta)) }
                    }
                }
                HStack(spacing: 0) {
                    toolButton("上移", "arrow.up") { move(element.id, by: -1) }
                    toolButton("下移", "arrow.down") { move(element.id, by: 1) }
                    toolButton(element.hidden ? "显示" : "隐藏", element.hidden ? "eye" : "eye.slash") { edit { $0.hidden.toggle() } }
                    toolButton("复制", "plus.square.on.square") {
                        var copy = element
                        copy.id = "qr-" + UUID().uuidString.prefix(8).lowercased()
                        update { $0.elements.insert(copy, at: min(index + 1, $0.elements.count)) }
                        selectedID = copy.id
                    }
                    toolButton("删除", "trash", destructive: true) {
                        update { $0.elements.removeAll { $0.id == element.id } }
                        selectedID = nil
                    }
                }
            } else {
                HStack(spacing: 8) {
                    stepper("标题上方", value: "\(Int(template.topSpacing))") { delta in
                        update { $0.topSpacing = min(120, max(0, $0.topSpacing + 4 * delta)) }
                    }
                    stepper("与正文", value: "\(Int(template.bottomSpacing))") { delta in
                        update { $0.bottomSpacing = min(120, max(0, $0.bottomSpacing + 4 * delta)) }
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ReaderTitleElementKind.allCases) { kind in
                            Button {
                                let item = ReaderTitleElement(kind: kind)
                                update { $0.elements.append(item) }
                                selectedID = item.id
                            } label: {
                                Label(kind.title, systemImage: kind.icon)
                                    .font(.subheadline)
                                    .padding(.horizontal, 12)
                                    .frame(height: 34)
                                    .background(Color.primary.opacity(0.07), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(14)
        .glassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .animation(.snappy, value: selectedID)
    }

    private func stepper(_ title: String, value: String, change: @escaping (Double) -> Void) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            HStack(spacing: 0) {
                Button { change(-1) } label: { Image(systemName: "minus").frame(width: 30, height: 28) }
                Text(value).font(.caption.monospacedDigit()).frame(minWidth: 36)
                Button { change(1) } label: { Image(systemName: "plus").frame(width: 30, height: 28) }
            }
            .buttonStyle(.plain)
            .background(Color.primary.opacity(0.07), in: Capsule())
        }
        .frame(maxWidth: .infinity)
    }

    private func toolButton(_ title: String, _ icon: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 16))
                Text(title).font(.system(size: 11))
            }
            .foregroundStyle(destructive ? Color.red : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 源码编辑（参照 主流阅读软件 标题样式的源码模式：整套样式以文字编辑，校验通过才应用）

private struct ReaderTitleSourceEditor: View {
    let dark: Bool
    @ObservedObject private var store = ReaderTitleStyleStore.shared
    @State private var source = ""
    @State private var error: String?
    @State private var notice: String?

    private static func encode(_ template: ReaderTitleTemplate) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(template)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    private func parse() -> ReaderTitleTemplate? {
        guard let data = source.data(using: .utf8) else { return nil }
        do {
            let object = try JSONSerialization.jsonObject(with: data)
            guard object is [String: Any] else { error = "最外层要是 { } 包起来的一段"; return nil }
            let value = try JSONDecoder().decode(ReaderTitleTemplate.self, from: data)
            error = nil
            return value
        } catch {
            self.error = "格式有误：" + (error as NSError).localizedDescription
            return nil
        }
    }

    var body: some View {
        MinePage(title: "源码编辑 · " + (dark ? "深色" : "浅色")) {
            MinePageSection(title: nil, footer: error ?? "elements 是从上到下的元素；kind 可选 chapterNumber、chapterName、text、ornament、line、block、image；align 0 左、1 中、2 右。缺少的字段按默认值处理。") {
                TextEditor(text: $source)
                    .font(.system(size: 13, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 360)
                    .padding(.vertical, 8)
            }
            MinePageSection(title: nil) {
                row("应用", icon: "checkmark.circle") {
                    guard let value = parse() else { return }
                    store.update { config in
                        config.setTemplate(value, dark: dark)
                        config.presetID = "custom"
                        config.advanced = true
                    }
                    source = Self.encode(value)
                    notice = "已应用"
                }
                MinePageDivider()
                row("检查格式", icon: "text.magnifyingglass") {
                    if let value = parse() { source = Self.encode(value); notice = "格式正确，共 \(value.elements.count) 个元素" }
                }
                MinePageDivider()
                row("复制源码", icon: "doc.on.doc") {
                    UIPasteboard.general.string = source
                    notice = "已复制"
                }
                MinePageDivider()
                row("粘贴替换", icon: "doc.on.clipboard") {
                    guard let text = UIPasteboard.general.string, !text.isEmpty else { notice = "剪贴板是空的"; return }
                    source = text
                    _ = parse()
                }
                MinePageDivider()
                row("还原为当前样式", icon: "arrow.uturn.backward") {
                    source = Self.encode(store.config.template(dark: dark))
                    error = nil
                }
            }
        }
        .hidesRootTabBar()
        .onAppear { if source.isEmpty { source = Self.encode(store.config.template(dark: dark)) } }
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("好", role: .cancel) {}
        }
    }

    private func row(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
