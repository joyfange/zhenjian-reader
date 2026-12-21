import UIKit
import CoreText

// MARK: - 标题字体

/// 标题可用的字体：跟随正文、系统字体、iOS 自带字体、可下载的苹果中文字体、自己导入的字体
enum TitleFonts {
    static let reading = "reading"
    /// 首字下沉用：跟随章名字体
    static let followName = "title"
    static let system = "system"
    static let serif = "serif"
    static let rounded = "rounded"
    static let mono = "mono"

    struct Entry: Identifiable, Hashable {
        let id: String
        let name: String
    }

    static let basics: [Entry] = [
        Entry(id: reading, name: "跟随正文"),
        Entry(id: system, name: "苹方（系统）"),
        Entry(id: rounded, name: "系统圆体"),
        Entry(id: serif, name: "系统衬线"),
        Entry(id: mono, name: "等宽"),
    ]

    /// iOS 自带、不用下载
    static let builtIn: [Entry] = [
        Entry(id: "HiraMinProN-W3", name: "明朝 细"),
        Entry(id: "HiraMinProN-W6", name: "明朝 粗"),
        Entry(id: "HiraginoSans-W3", name: "角黑 细"),
        Entry(id: "HiraginoSans-W6", name: "角黑 粗"),
        Entry(id: "Georgia", name: "Georgia"),
        Entry(id: "Georgia-Bold", name: "Georgia Bold"),
        Entry(id: "Baskerville", name: "Baskerville"),
        Entry(id: "Didot", name: "Didot"),
        Entry(id: "BodoniSvtyTwoITCTT-Book", name: "Bodoni"),
        Entry(id: "Palatino-Roman", name: "Palatino"),
        Entry(id: "Optima-Regular", name: "Optima"),
        Entry(id: "Futura-Medium", name: "Futura"),
        Entry(id: "AvenirNext-DemiBold", name: "Avenir Next"),
        Entry(id: "Copperplate", name: "Copperplate"),
        Entry(id: "SnellRoundhand", name: "Snell Roundhand"),
        Entry(id: "Zapfino", name: "Zapfino"),
        Entry(id: "AmericanTypewriter", name: "American Typewriter"),
        Entry(id: "Noteworthy-Bold", name: "Noteworthy"),
    ]

    /// 苹果提供、第一次使用时下载的中文字体
    static let downloadable: [Entry] = [
        Entry(id: "STSongti-SC-Regular", name: "宋体"),
        Entry(id: "STSongti-SC-Bold", name: "宋体 粗"),
        Entry(id: "STKaiti-SC-Regular", name: "楷体"),
        Entry(id: "STKaiti-SC-Bold", name: "楷体 粗"),
        Entry(id: "STLibian-SC-Regular", name: "隶变"),
        Entry(id: "STXingkai-SC-Light", name: "行楷"),
        Entry(id: "STYuanti-SC-Regular", name: "圆体"),
        Entry(id: "STBaoli-SC-Regular", name: "报隶"),
        Entry(id: "Weibei-SC-Bold", name: "魏碑"),
        Entry(id: "HanziPenSC-W3", name: "翩翩体"),
        Entry(id: "HannotateSC-W5", name: "手札体"),
        Entry(id: "DFWaWaSC-W5", name: "娃娃体"),
    ]

    static func weight(_ value: Int) -> UIFont.Weight {
        switch value {
        case ..<150: return .ultraLight
        case ..<250: return .thin
        case ..<350: return .light
        case ..<450: return .regular
        case ..<550: return .medium
        case ..<650: return .semibold
        case ..<750: return .bold
        case ..<850: return .heavy
        default: return .black
        }
    }

    static func font(_ key: String, size: CGFloat, weight: Int, body: (CGFloat, UIFont.Weight) -> UIFont) -> UIFont {
        let uiWeight = self.weight(weight)
        switch key {
        case reading, followName, "":
            return body(size, uiWeight)
        case system:
            return UIFont.systemFont(ofSize: size, weight: uiWeight)
        case mono:
            return UIFont.monospacedSystemFont(ofSize: size, weight: uiWeight)
        case serif, rounded:
            let base = UIFont.systemFont(ofSize: size, weight: uiWeight)
            let design: UIFontDescriptor.SystemDesign = key == serif ? .serif : .rounded
            guard let descriptor = base.fontDescriptor.withDesign(design) else { return base }
            return UIFont(descriptor: descriptor, size: size)
        default:
            guard let named = UIFont(name: key, size: size) else { return UIFont.systemFont(ofSize: size, weight: uiWeight) }
            // 只有一个字重的字体：600 以上加粗体特征（字体没有粗体时保持原样）
            if weight >= 600, !named.fontDescriptor.symbolicTraits.contains(.traitBold),
               let bold = named.fontDescriptor.withSymbolicTraits(named.fontDescriptor.symbolicTraits.union(.traitBold)) {
                return UIFont(descriptor: bold, size: size)
            }
            return named
        }
    }

    static func displayName(_ key: String) -> String {
        if let entry = (basics + builtIn + downloadable).first(where: { $0.id == key }) { return entry.name }
        if key == followName { return "跟随章名" }
        if let imported = FontStore.list().first(where: { $0.postScriptName == key }) { return imported.displayName }
        return key
    }

    static func isAvailable(_ key: String) -> Bool {
        if basics.contains(where: { $0.id == key }) || key == followName { return true }
        return UIFont(name: key, size: 12) != nil
    }
}

/// 下载苹果提供的中文字体（宋体、楷体、隶变…），下载过的在启动时重新激活
final class TitleFontDownloader: ObservableObject {
    static let shared = TitleFontDownloader()
    private static let key = "reader.chapterTitle.downloadedFonts"

    @Published private(set) var progress: [String: Double] = [:]
    @Published private(set) var failed: Set<String> = []
    /// 有字体可用了就加一，让界面刷新
    @Published private(set) var revision = 0

    private var saved: [String] {
        get { UserDefaults.standard.stringArray(forKey: Self.key) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: Self.key) }
    }

    func activateSaved() {
        for name in saved where UIFont(name: name, size: 12) == nil { download(name) }
    }

    func isDownloading(_ name: String) -> Bool { progress[name] != nil }

    func download(_ name: String) {
        guard UIFont(name: name, size: 12) == nil, progress[name] == nil else { return }
        progress[name] = 0
        failed.remove(name)
        let attributes = [kCTFontNameAttribute as String: name] as CFDictionary
        let descriptor = CTFontDescriptorCreateWithAttributes(attributes)
        _ = CTFontDescriptorMatchFontDescriptorsWithProgressHandler([descriptor] as CFArray, nil) { [weak self] state, parameter in
            let info = parameter as NSDictionary
            switch state {
            case .downloading:
                let percent = (info[kCTFontDescriptorMatchingPercentage as String] as? NSNumber)?.doubleValue ?? 0
                DispatchQueue.main.async { self?.progress[name] = percent / 100 }
            case .didFailWithError:
                DispatchQueue.main.async {
                    self?.progress[name] = nil
                    self?.failed.insert(name)
                }
            case .didFinish:
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.progress[name] = nil
                    if UIFont(name: name, size: 12) != nil {
                        if !self.saved.contains(name) { self.saved.append(name) }
                        self.revision += 1
                    } else {
                        self.failed.insert(name)
                    }
                }
            default:
                break
            }
            return true
        }
    }
}
