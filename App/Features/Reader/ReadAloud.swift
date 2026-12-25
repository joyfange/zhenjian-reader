import SwiftUI
import AVFoundation
import MediaPlayer

// MARK: - 朗读引擎

/// 听书：按段落朗读（长段再按句切开），正在读的段落在页面上改用高亮色文字，读到哪页翻到哪页，
/// 读完一章接着下一章。支持语速档位与微调、语音选择、对白换声（引号里的话用另一种声音）、
/// 段间停顿、定时停止、后台与锁屏控制、来电等打断后自动恢复。
@MainActor
final class ReadAloudController: NSObject, ObservableObject {
    enum State { case idle, playing, paused }

    /// 全局唯一：退出阅读页、切到后台、锁屏都继续读（参考 主流阅读软件），书架底部显示迷你播放条
    static let shared = ReadAloudController()

    static let speedPresets: [Double] = [0.8, 1.0, 1.25, 1.5, 2.0, 3.0]
    /// 语速 0.5× - 5×（主流阅读软件）：系统语音最快 2×（iOS 限制），微软在线最快 3×，朗读源和云端语音按各自上限
    static let speedRange: ClosedRange<Double> = 0.5...5.0
    static let sleepMinutes = [15, 30, 45, 60, 90]
    static let defaultLightHighlight = "#D0312D"
    static let defaultDarkHighlight = "#FF8A65"

    private enum Keys {
        static let speed = "tts.speed"
        static let voice = "tts.voice"
        static let highlight = "tts.highlight"
        static let lightColor = "tts.lightColor"
        static let darkColor = "tts.darkColor"
        static let wakeLock = "tts.wakeLock"
        static let dialogue = "tts.dialogue"
        static let dialogueVoice = "tts.dialogueVoice"
        static let dialoguePitch = "tts.dialoguePitch"
        static let pause = "tts.paragraphPause"
        static let continues = "tts.continues"
        static let followPage = "tts.followPage"
        static let pitch = "tts.pitch"
        static let mix = "tts.mixWithOthers"
        static let remoteParagraph = "tts.remoteParagraph"
        static let defaultSleep = "tts.defaultSleep"
        static let skipPromotions = "tts.skipPromotions"
        static let blockWords = "tts.blockWords"
        static let pronunciations = "tts.pronunciations"
        static let highlightStyle = "tts.highlightStyle"
        static let preload = "tts.preload"
        static let concurrency = "tts.concurrency"
        static let bookVoices = "tts.bookVoices"
    }

    /// 朗读高亮样式（参照 主流阅读软件 的朗读底色框）
    enum HighlightStyle: Int, CaseIterable {
        case text, box, both
        var title: String {
            switch self {
            case .text: return "文字变色"
            case .box: return "底色框"
            case .both: return "文字变色 + 底色框"
            }
        }
    }

    /// 读音修正：把读错的字词换成正确读法再读（参照 主流阅读软件）
    struct Pronunciation: Codable, Hashable, Identifiable {
        var id = UUID()
        var from: String
        var to: String
    }

    @Published private(set) var state: State = .idle
    /// 正在读的章节、段落序号与本章段落数（面板显示「段落 x / y」）
    @Published private(set) var chapter = 0
    @Published private(set) var segmentIndex = 0
    @Published private(set) var segmentCount = 0
    /// 正在读的位置占本章的比例（进度条用，跟到句子）
    @Published private(set) var chapterFraction: Double = 0
    private var chapterLength = 0
    /// 定时：0 关闭，-1 读完本章停止，其余为剩余秒数倒计时
    @Published private(set) var sleepMode = 0
    @Published private(set) var sleepRemaining = 0

    @Published var speed: Double { didSet { save(speed, Keys.speed); restartCurrentSegment() } }
    @Published var voiceID: String { didSet { save(voiceID, Keys.voice); restartCurrentSegment() } }
    @Published var highlightEnabled: Bool { didSet { save(highlightEnabled, Keys.highlight); vm?.speechStyleChanged() } }
    @Published var lightHighlightHex: String { didSet { save(lightHighlightHex, Keys.lightColor); vm?.speechStyleChanged() } }
    @Published var darkHighlightHex: String { didSet { save(darkHighlightHex, Keys.darkColor); vm?.speechStyleChanged() } }
    @Published var highlightStyle: HighlightStyle {
        didSet { save(highlightStyle.rawValue, Keys.highlightStyle); vm?.speechStyleChanged() }
    }
    /// 在线语音预先下载后面几段（参照 主流阅读软件「预下载段数」）
    @Published var preloadCount: Int { didSet { save(preloadCount, Keys.preload); mixed.preload = preloadCount } }
    /// 在线语音同时合成的段数（主流阅读软件 的预合成并行数）
    @Published var concurrency: Int { didSet { save(concurrency, Keys.concurrency); mixed.concurrency = concurrency } }
    /// 每本书单独指定的旁白语音（主流阅读软件：单本书可以单独指定朗读源）；书 ID → 语音
    @Published private(set) var bookVoices: [String: String]
    /// 在线语音出错时的提示（面板上显示一会儿）
    @Published var onlineError: String?
    @Published var wakeLock: Bool { didSet { save(wakeLock, Keys.wakeLock); applyIdleTimer() } }
    @Published var dialogueEnabled: Bool { didSet { save(dialogueEnabled, Keys.dialogue); restartCurrentSegment() } }
    @Published var dialogueVoiceID: String { didSet { save(dialogueVoiceID, Keys.dialogueVoice); restartCurrentSegment() } }
    @Published var dialoguePitch: Double { didSet { save(dialoguePitch, Keys.dialoguePitch); restartCurrentSegment() } }
    @Published var paragraphPause: Double { didSet { save(paragraphPause, Keys.pause) } }
    @Published var continuesChapters: Bool { didSet { save(continuesChapters, Keys.continues) } }
    @Published var followsPage: Bool { didSet { save(followsPage, Keys.followPage) } }
    /// 旁白音调（0.5 低沉 ~ 2.0 高亮）
    @Published var pitch: Double { didSet { save(pitch, Keys.pitch); restartCurrentSegment() } }
    /// 与其他应用同时播放（关闭时朗读独占音频）
    @Published var mixWithOthers: Bool { didSet { save(mixWithOthers, Keys.mix); if isActive { activateSession() } } }
    /// 耳机 / 锁屏的上一首、下一首：true 切换段落，false 切换章节
    @Published var remoteSkipsParagraph: Bool { didSet { save(remoteSkipsParagraph, Keys.remoteParagraph) } }
    /// 每次开始朗读时自动开启的定时：0 不定时，-1 读完本章，其余为分钟
    @Published var defaultSleep: Int { didSet { save(defaultSleep, Keys.defaultSleep) } }
    /// 跳过推广语和网址
    @Published var skipPromotions: Bool { didSet { save(skipPromotions, Keys.skipPromotions); restartCurrentSegment() } }
    /// 朗读屏蔽词：含有这些词的句子直接略过
    @Published var blockWords: [String] { didSet { save(blockWords, Keys.blockWords); restartCurrentSegment() } }
    /// 读音修正
    @Published var pronunciations: [Pronunciation] {
        didSet {
            if let data = try? JSONEncoder().encode(pronunciations) { save(data, Keys.pronunciations) }
            restartCurrentSegment()
        }
    }

    /// 阅读设置里「屏幕常亮」的值；停止朗读后恢复成它
    var screenBaseline: () -> Bool = { false }

    private let synthesizer = AVSpeechSynthesizer()
    /// 正在朗读的那本书的阅读模型；朗读期间强引用，退出阅读页也不释放，停止后放开
    private(set) var vm: ReaderViewModel?
    /// 阅读页是否在屏幕上（「朗读时常亮」只在阅读页生效）
    private var readerVisible = false
    /// 每段语音的编号（不用对象地址，免得取消回调晚到时认错新排进去的语音）
    private var nextToken = 0
    private var segments: [NSRange] = []
    /// 下一个要交给系统的段落
    private var nextIndex = 0
    private var queuedSegments = 0

    private struct Item {
        let chapter: Int
        let segment: Int
        let segmentCount: Int
        let segmentRange: NSRange
        /// 这一句在章节文本里的起点（朗读进度用它换算位置）
        let base: Int
        let isFirst: Bool
        let isLast: Bool
        /// 朗读文字与正文一致（没被过滤改动）：逐字跟读定位才可靠
        var exact = true
    }

    private var pending: [Int: Item] = [:]
    /// 开始朗读时切出来的第一句的结尾（它和后半段之间不加段落停顿）
    private var joinedSegmentEnd: Int?
    /// 语音对象缓存：以前每一句都重新按 identifier 查一次系统语音（第一次查要加载语音列表）
    private var voiceCache: [String: AVSpeechSynthesisVoice] = [:]
    /// 预热用的合成器：只合成到内存（write），不出声、不动音频会话
    private var warmSynthesizer: AVSpeechSynthesizer?
    private var warmedVoices: Set<String> = []
    private var current: Item?
    private var timer: Timer?
    private var remoteReady = false
    private var observersReady = false
    private var resumeAfterInterruption = false

    private override init() {
        let defaults = UserDefaults.standard
        let storedSpeed = defaults.double(forKey: Keys.speed)
        speed = storedSpeed > 0 ? min(max(storedSpeed, Self.speedRange.lowerBound), Self.speedRange.upperBound) : 1.0
        voiceID = defaults.string(forKey: Keys.voice) ?? ""
        highlightEnabled = defaults.object(forKey: Keys.highlight) as? Bool ?? true
        lightHighlightHex = defaults.string(forKey: Keys.lightColor) ?? Self.defaultLightHighlight
        darkHighlightHex = defaults.string(forKey: Keys.darkColor) ?? Self.defaultDarkHighlight
        wakeLock = defaults.object(forKey: Keys.wakeLock) as? Bool ?? false
        dialogueEnabled = defaults.object(forKey: Keys.dialogue) as? Bool ?? false
        dialogueVoiceID = defaults.string(forKey: Keys.dialogueVoice) ?? ""
        let storedPitch = defaults.double(forKey: Keys.dialoguePitch)
        dialoguePitch = storedPitch > 0 ? storedPitch : 1.15
        paragraphPause = defaults.object(forKey: Keys.pause) as? Double ?? 0.25
        continuesChapters = defaults.object(forKey: Keys.continues) as? Bool ?? true
        followsPage = defaults.object(forKey: Keys.followPage) as? Bool ?? true
        highlightStyle = HighlightStyle(rawValue: defaults.integer(forKey: Keys.highlightStyle)) ?? .text
        let storedPreload = defaults.integer(forKey: Keys.preload)
        preloadCount = storedPreload > 0 ? min(storedPreload, 10) : 3
        let storedConcurrency = defaults.integer(forKey: Keys.concurrency)
        concurrency = storedConcurrency > 0 ? min(storedConcurrency, 5) : 2
        bookVoices = (defaults.dictionary(forKey: Keys.bookVoices) as? [String: String]) ?? [:]
        let storedNarratorPitch = defaults.double(forKey: Keys.pitch)
        pitch = storedNarratorPitch > 0 ? min(max(storedNarratorPitch, 0.5), 2.0) : 1.0
        mixWithOthers = defaults.object(forKey: Keys.mix) as? Bool ?? false
        remoteSkipsParagraph = defaults.object(forKey: Keys.remoteParagraph) as? Bool ?? false
        defaultSleep = defaults.integer(forKey: Keys.defaultSleep)
        skipPromotions = defaults.object(forKey: Keys.skipPromotions) as? Bool ?? true
        blockWords = defaults.stringArray(forKey: Keys.blockWords) ?? []
        pronunciations = defaults.data(forKey: Keys.pronunciations)
            .flatMap { try? JSONDecoder().decode([Pronunciation].self, from: $0) } ?? []
        super.init()
        synthesizer.delegate = self
        mixed.preload = preloadCount
        mixed.concurrency = concurrency
        mixed.onStart = { [weak self] token in self?.didStart(token) }
        mixed.onFinish = { [weak self] token in self?.didFinish(token) }
        mixed.onError = { [weak self] message in
            self?.onlineError = "在线语音出错，已改用系统语音：\(message)"
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { self?.onlineError = nil }
        }
    }

    /// 用到在线语音时由它按顺序播放
    private let mixed = MixedSpeechPlayer()
    private var mixedMode = false

    /// 正在读的这本书用的旁白语音：本书单独指定的优先，否则用默认
    var narratorVoice: String {
        guard let id = vm?.book.id.uuidString, let voice = bookVoices[id] else { return voiceID }
        return voice
    }

    func bookVoice(_ book: UUID) -> String? { bookVoices[book.uuidString] }

    /// 给一本书单独指定旁白语音；nil 表示跟随默认
    func setBookVoice(_ voice: String?, for book: UUID) {
        bookVoices[book.uuidString] = voice
        save(bookVoices, Keys.bookVoices)
        if vm?.book.id == book { restartCurrentSegment() }
    }

    /// 当前设置里有没有在线语音（旁白、对白、AI 角色）
    private var usesOnlineVoice: Bool {
        if VoiceRef(narratorVoice).isOnline { return true }
        if dialogueEnabled, VoiceRef(dialogueVoiceID).isOnline { return true }
        let ai = AIRoleStore.shared
        if ai.enabled, ai.allVoices.contains(where: { VoiceRef($0).isOnline }) { return true }
        return false
    }

    /// 角色语音等设置改了：从当前段重新读
    func voiceSettingsChanged() { restartCurrentSegment() }

    /// 正在朗读（或暂停）的书名
    var currentBookTitle: String? { vm?.book.title }

    /// AI 多角色：重新分析正在读的这一章
    func reanalyzeCurrentChapter() {
        guard let vm else { return }
        let index = current?.chapter ?? chapter
        AIRoleStore.shared.analyze(book: vm.book.id, chapter: index, text: vm.speechText(chapter: index))
    }

    private func save(_ value: Any, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
    }

    var isActive: Bool { state != .idle }

    /// 打开阅读页时：这本书正在后台朗读就沿用同一个阅读模型，页面直接停在读到的地方
    func readerModel(for book: Book) -> ReaderViewModel? {
        guard isActive, let vm, vm.book.id == book.id else { return nil }
        return vm
    }

    var isReaderVisible: Bool { readerVisible }

    func setReaderVisible(_ visible: Bool) {
        readerVisible = visible
        applyIdleTimer()
    }

    var bookTitle: String { vm?.book.title ?? "" }
    var bookID: UUID? { vm?.book.id }
    var coverImage: UIImage? { vm?.coverImage }

    var chapterTitle: String {
        guard let vm else { return "" }
        let index = isActive ? chapter : vm.position.chapter
        return vm.chapters.indices.contains(index) ? vm.chapters[index].title : ""
    }

    /// 页面上正在读的段落用的文字颜色；关掉高亮返回 nil
    func highlightColor(dark: Bool) -> UIColor? {
        guard highlightEnabled else { return nil }
        let hex = dark ? darkHighlightHex : lightHighlightHex
        return UIColor(readAloudHex: hex)
            ?? UIColor(readAloudHex: dark ? Self.defaultDarkHighlight : Self.defaultLightHighlight)
    }

    /// 文字变色用的颜色（样式含「文字变色」时）
    func textHighlightColor(dark: Bool) -> UIColor? {
        highlightStyle == .box ? nil : highlightColor(dark: dark)
    }

    /// 底色框用的颜色（样式含「底色框」时，半透明）
    func boxHighlightColor(dark: Bool) -> UIColor? {
        guard highlightStyle != .text, let color = highlightColor(dark: dark) else { return nil }
        return color.withAlphaComponent(dark ? 0.28 : 0.18)
    }

    // MARK: 语音列表

    struct VoiceOption: Identifiable, Hashable {
        let id: String
        let title: String
        let group: String
    }

    /// 系统语音列表（v0.64.3 起缓存）：以前每画一次朗读面板就要调用 4 次 AVSpeechSynthesisVoice.speechVoices()
    /// （两行「默认语音」「本书语音」的弹出菜单各算一遍全部语音，每遍又取两次列表），朗读时面板每读一段刷新一次，
    /// 点「朗读设置」弹出面板时主线程被它卡住，面板滑上来一顿一顿的。现在只取一次：呼出菜单时在后台预先取好，
    /// 系统语音增删（下载新语音、个人语音授权）时清掉重取
    private static var cachedVoiceOptions: [VoiceOption]?
    private static var voiceLoadStarted = false
    private static var voiceObserver: NSObjectProtocol?
    /// 系统语音 id → 名称（voiceTitle 用，免得每次 AVSpeechSynthesisVoice(identifier:)）
    private static var systemVoiceNames: [String: String] = [:]

    static var voiceOptions: [VoiceOption] {
        observeVoiceChanges()
        if let cached = cachedVoiceOptions { return cached }
        let list = buildVoiceOptions()
        cachedVoiceOptions = list
        return list
    }

    /// 在后台把系统语音列表取好（呼出阅读菜单时调用；已经有缓存就什么都不做）
    static func preloadVoiceOptions() {
        observeVoiceChanges()
        guard cachedVoiceOptions == nil, !voiceLoadStarted else { return }
        voiceLoadStarted = true
        Task.detached(priority: .utility) {
            let list = ReadAloudController.buildVoiceOptions()
            await MainActor.run {
                if ReadAloudController.cachedVoiceOptions == nil { ReadAloudController.cachedVoiceOptions = list }
                ReadAloudController.voiceLoadStarted = false
            }
        }
    }

    /// 系统语音有变化：清掉缓存，下次用到时重取
    static func invalidateVoiceCache() {
        cachedVoiceOptions = nil
        systemVoiceNames.removeAll()
    }

    private static func observeVoiceChanges() {
        guard voiceObserver == nil else { return }
        voiceObserver = NotificationCenter.default.addObserver(
            forName: AVSpeechSynthesizer.availableVoicesDidChangeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in ReadAloudController.invalidateVoiceCache() }
        }
    }

    nonisolated private static func buildVoiceOptions() -> [VoiceOption] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("zh") || isPersonalVoice($0) }
            .sorted { ($0.language, -$0.quality.rawValue, $0.name) < ($1.language, -$1.quality.rawValue, $1.name) }
            .map { voice in
                let quality = voice.quality == .premium ? " · 高级" : (voice.quality == .enhanced ? " · 增强" : "")
                let group = isPersonalVoice(voice) ? "个人语音" : (isNoveltyVoice(voice) ? "趣味音色" : regionName(voice.language))
                return VoiceOption(id: voice.identifier, title: voice.name + quality, group: group)
            }
    }

    nonisolated static func isNoveltyVoice(_ voice: AVSpeechSynthesisVoice) -> Bool {
        if #available(iOS 17.0, *) { return voice.voiceTraits.contains(.isNoveltyVoice) }
        return false
    }

    nonisolated static func isPersonalVoice(_ voice: AVSpeechSynthesisVoice) -> Bool {
        if #available(iOS 17.0, *) { return voice.voiceTraits.contains(.isPersonalVoice) }
        return false
    }

    /// 个人语音授权（iOS 17 起，参照 主流阅读软件）：授权后用户录制的个人语音出现在语音列表里
    static var personalVoiceStatus: String {
        if #available(iOS 17.0, *) {
            switch AVSpeechSynthesizer.personalVoiceAuthorizationStatus {
            case .authorized: return "已允许"
            case .denied: return "已拒绝"
            case .unsupported: return "此设备不支持"
            default: return "未设置"
            }
        }
        return "需要 iOS 17"
    }

    static func requestPersonalVoice(_ completion: @escaping @MainActor (String) -> Void) {
        if #available(iOS 17.0, *) {
            AVSpeechSynthesizer.requestPersonalVoiceAuthorization { _ in
                Task { @MainActor in
                    // 授权后个人语音才出现在系统语音列表里：清掉缓存重取（v0.64.3）
                    invalidateVoiceCache()
                    completion(personalVoiceStatus)
                }
            }
        } else {
            Task { @MainActor in completion(personalVoiceStatus) }
        }
    }

    nonisolated static func regionName(_ language: String) -> String {
        switch language {
        case "zh-CN": return "普通话"
        case "zh-TW": return "台湾国语"
        case "zh-HK": return "粤语"
        default: return language
        }
    }

    static func voiceTitle(_ id: String, fallback: String = "系统默认") -> String {
        switch VoiceRef(id) {
        case .edge(let name): return "微软 · " + EdgeVoice.title(for: name)
        case .http(let sourceID): return HTTPTTSStore.shared.source(sourceID).map { "朗读源 · " + $0.name } ?? fallback
        case .azure(let name): return "Azure · " + (CloudTTSStore.shared.azureVoice(name)?.title ?? name)
        case .openai(let name): return "语音接口 · " + name
        case .system:
            guard !id.isEmpty else { return fallback }
            if let name = systemVoiceNames[id] { return name }
            guard let voice = AVSpeechSynthesisVoice(identifier: id) else { return fallback }
            observeVoiceChanges()
            systemVoiceNames[id] = voice.name
            return voice.name
        }
    }

    /// 所有可选语音（系统、微软在线、朗读源），按分组
    static var allVoiceGroups: [(String, [VoiceOption])] {
        var order: [String] = []
        var map: [String: [VoiceOption]] = [:]
        let personal = voiceOptions.filter { $0.group == "个人语音" }
        let system = voiceOptions.filter { $0.group != "个人语音" }
        for item in personal + system {
            let group = item.group == "个人语音" ? "个人语音" : "系统 · " + item.group
            if map[group] == nil { order.append(group) }
            map[group, default: []].append(item)
        }
        for voice in EdgeVoice.builtIn {
            let group = "微软在线 · " + voice.group
            if map[group] == nil { order.append(group) }
            map[group, default: []].append(VoiceOption(id: voice.id, title: voice.title, group: group))
        }
        // 在「微软在线语音」页里收藏的其他音色
        let builtInNames = Set(EdgeVoice.builtIn.map(\.name))
        let favorites = EdgeVoiceFavorites.names.filter { !builtInNames.contains($0) }
        if !favorites.isEmpty {
            order.append("微软在线 · 收藏")
            map["微软在线 · 收藏"] = favorites.map { VoiceOption(id: VoiceRef.edgeID($0), title: EdgeVoice.title(for: $0), group: "微软在线 · 收藏") }
        }
        let sources = HTTPTTSStore.shared.sources
        if !sources.isEmpty {
            order.append("朗读源")
            map["朗读源"] = sources.map { VoiceOption(id: VoiceRef.httpID($0.id), title: $0.name, group: "朗读源") }
        }
        let cloud = CloudTTSStore.shared
        if cloud.hasAzureKey {
            let azure = cloud.azureVoices.filter { $0.locale.hasPrefix("zh") }
            if !azure.isEmpty {
                order.append("Azure 语音")
                map["Azure 语音"] = azure.map { VoiceOption(id: $0.id, title: $0.title, group: "Azure 语音") }
            }
        }
        if cloud.hasOpenAIKey {
            order.append("语音接口")
            map["语音接口"] = CloudTTSStore.openAIVoices.map { VoiceOption(id: VoiceRef.openAIID($0), title: $0, group: "语音接口") }
        }
        return order.map { ($0, map[$0] ?? []) }
    }

    // MARK: 控制

    /// 从当前页开头开始读
    func start(with vm: ReaderViewModel) {
        if let old = self.vm, old !== vm { old.clearSpeechMark() }
        self.vm = vm
        vm.stopAutoPage()
        resetQueue()
        vm.clearSpeechMark()
        let start = vm.currentPageStart
        load(chapter: start.chapter)
        nextIndex = segments.firstIndex { NSMaxRange($0) > start.offset } ?? segments.count
        // 本页第一段是从上一页接过来的：只读本页这一半，不从上一页末尾读起（参考 主流阅读软件「从本页开始读」）
        if nextIndex < segments.count, segments[nextIndex].location < start.offset {
            let paragraph = segments[nextIndex]
            let text = vm.speechText(chapter: start.chapter)
            var location = start.offset
            let end = NSMaxRange(paragraph)
            while location < end, Self.isSkippable(text.character(at: location)) { location += 1 }
            let rest = NSRange(location: location, length: end - location)
            if rest.length > 0,
               text.substring(with: rest).unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) {
                segments[nextIndex] = rest
            } else {
                nextIndex += 1
            }
        }
        // v0.61.1：第一句单独先读（见 splitLeadingSentence），点「听书」后很快就有声音
        splitLeadingSentence(at: nextIndex, text: vm.speechText(chapter: start.chapter))
        begin()
        if sleepMode == 0, defaultSleep != 0 { setSleep(defaultSleep) }
    }

    /// 开始朗读时把第一段的第一句（或第一个逗号前）切出来单独排队（v0.61.1）。
    /// 以前第一段整段交给系统朗读 / 在线语音：系统要先把整段（最长 300 字）合成好才出声，在线语音要等整段音频下载完，
    /// 点了「听书」要好几秒才开始。现在第一份只有一句，后面的照常按段读；两份之间不加段落停顿，听起来是连着的
    private func splitLeadingSentence(at index: Int, text: NSString) {
        joinedSegmentEnd = nil
        guard segments.indices.contains(index) else { return }
        let range = segments[index]
        guard range.length > 40, NSMaxRange(range) <= text.length else { return }
        let limit = min(range.length - 8, 60)
        func character(_ offset: Int) -> unichar { text.character(at: range.location + offset) }
        var cut: Int?
        var probe = 6
        while probe < limit {
            if ReaderViewModel.sentenceEnds.contains(character(probe - 1)) { cut = probe; break }
            probe += 1
        }
        if cut == nil {
            probe = 10
            while probe < limit {
                let value = character(probe - 1)
                // ，、；, 
                if value == 0xFF0C || value == 0x3001 || value == 0xFF1B || value == 0x2C { cut = probe; break }
                probe += 1
            }
        }
        guard var end = cut else { return }
        // 紧跟的引号、括号一起留在第一句里
        while end < range.length, "”」』\"'）)".utf16.contains(character(end)) { end += 1 }
        guard range.length - end >= 4 else { return }
        let first = NSRange(location: range.location, length: end)
        let rest = NSRange(location: range.location + end, length: range.length - end)
        segments.replaceSubrange(index...index, with: [first, rest])
        segmentCount = segments.count
        joinedSegmentEnd = NSMaxRange(first)
    }

    func togglePlay(with vm: ReaderViewModel) {
        self.vm = vm
        switch state {
        case .idle:
            start(with: vm)
        case .playing:
            pause()
        case .paused:
            resume()
        }
    }

    func pause() {
        guard state == .playing else { return }
        if mixedMode { mixed.pause() } else { synthesizer.pauseSpeaking(at: .word) }
        state = .paused
        ReadingStatsStore.shared.endListening()
        updateNowPlaying()
    }

    func resume() {
        guard state == .paused else { return }
        activateSession()
        state = .playing
        if mixedMode, !mixed.isEmpty {
            mixed.resume()
        } else if !mixedMode, synthesizer.isPaused {
            synthesizer.continueSpeaking()
        } else {
            enqueue()
        }
        updateNowPlaying()
    }

    func stop() {
        guard state != .idle else { return }
        ReadingStatsStore.shared.endListening()
        resetQueue()
        state = .idle
        current = nil
        timer?.invalidate()
        timer = nil
        sleepMode = 0
        sleepRemaining = 0
        vm?.clearSpeechMark()
        vm = nil
        applyIdleTimer()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    /// 拖动进度条：从本章 fraction 处所在的那一句读起（不必退回段首）
    func seek(toFraction fraction: Double) {
        guard let vm, !segments.isEmpty, chapterLength > 0 else { return }
        self.vm = vm
        resetQueue()
        let text = vm.speechText(chapter: chapter)
        let offset = min(max(Int(Double(chapterLength) * fraction), 0), max(chapterLength - 1, 0))
        nextIndex = segments.firstIndex { NSMaxRange($0) > offset } ?? (segments.count - 1)
        let paragraph = segments[nextIndex]
        if paragraph.location < offset {
            // 往回找句子开头：上一个句末标点之后
            var location = offset
            while location > paragraph.location, !Self.isSentenceEnd(text.character(at: location - 1)) { location -= 1 }
            while location < NSMaxRange(paragraph), Self.isSkippable(text.character(at: location)) { location += 1 }
            let rest = NSRange(location: location, length: NSMaxRange(paragraph) - location)
            if location > paragraph.location, rest.length > 0 { segments[nextIndex] = rest }
        }
        noteProgress(segments[nextIndex].location)
        begin()
    }

    private static func isSentenceEnd(_ character: unichar) -> Bool {
        switch character {
        case 0x3002, 0xFF01, 0xFF1F, 0xFF1B, 0x2026, 0x21, 0x3F, 0x3B, 0x2E: return true // 。！？；… ! ? ; .
        default: return false
        }
    }

    func skipChapter(forward: Bool) {
        guard let vm else { return }
        let target = (isActive ? chapter : vm.position.chapter) + (forward ? 1 : -1)
        guard vm.chapters.indices.contains(target) else { return }
        resetQueue()
        load(chapter: target)
        nextIndex = 0
        begin()
    }

    /// 上一段 / 下一段
    func skipSegment(forward: Bool) {
        guard let vm, isActive else { return }
        let base = current ?? Item(chapter: chapter, segment: max(segmentIndex, 0), segmentCount: segments.count,
                                   segmentRange: NSRange(location: 0, length: 0), base: 0, isFirst: true, isLast: true)
        resetQueue()
        load(chapter: base.chapter)
        var target = base.segment + (forward ? 1 : -1)
        if target < 0 {
            if vm.chapters.indices.contains(base.chapter - 1) {
                load(chapter: base.chapter - 1)
                target = max(segments.count - 1, 0)
            } else {
                target = 0
            }
        } else if target >= segments.count {
            guard vm.chapters.indices.contains(base.chapter + 1) else {
                stop()
                return
            }
            load(chapter: base.chapter + 1)
            target = 0
        }
        nextIndex = min(target, segments.count)
        begin()
    }

    func canSkip(forward: Bool) -> Bool {
        guard let vm else { return false }
        let target = (isActive ? chapter : vm.position.chapter) + (forward ? 1 : -1)
        return vm.chapters.indices.contains(target)
    }

    func setSleep(_ mode: Int) {
        timer?.invalidate()
        timer = nil
        sleepMode = mode
        sleepRemaining = mode > 0 ? mode * 60 : 0
        guard mode > 0 else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard sleepMode > 0 else { return }
        if state == .playing { sleepRemaining -= 1 }
        if sleepRemaining <= 0 { stop() }
    }

    // MARK: 排队

    private func begin() {
        activateSession()
        setupRemoteCommands()
        observeSession()
        state = .playing
        applyIdleTimer()
        enqueue()
        updateNowPlaying()
    }

    private func load(chapter index: Int) {
        guard let vm else { return }
        joinedSegmentEnd = nil
        chapter = index
        let text = vm.speechText(chapter: index)
        chapterLength = text.length
        segments = Self.segments(in: text)
        segmentCount = segments.count
        segmentIndex = 0
        chapterFraction = 0
        // AI 多角色：本章和下一章没分析过就在后台分析
        let ai = AIRoleStore.shared
        if ai.enabled {
            ai.ensureAnalysis(book: vm.book.id, chapter: index, text: text)
            if vm.chapters.indices.contains(index + 1) {
                ai.ensureAnalysis(book: vm.book.id, chapter: index + 1, text: vm.speechText(chapter: index + 1))
            }
        }
    }

    private func noteProgress(_ offset: Int) {
        guard chapterLength > 0 else { return }
        let value = min(max(Double(offset) / Double(chapterLength), 0), 1)
        if abs(value - chapterFraction) > 0.001 { chapterFraction = value }
    }

    private func resetQueue() {
        pending.removeAll()
        queuedSegments = 0
        synthesizer.stopSpeaking(at: .immediate)
        mixed.cancelAll()
    }

    /// 语速、语音、对白设置改了：从当前段重新读
    private func restartCurrentSegment() {
        guard state == .playing, let current, vm != nil else { return }
        resetQueue()
        if current.chapter != chapter { load(chapter: current.chapter) }
        nextIndex = current.segment
        enqueue()
    }

    /// 系统里保持排着两段，读完一段补一段
    private func enqueue() {
        guard let vm, state == .playing else { return }
        // 队列空时决定这一轮用系统朗读还是混合播放器（中途改设置会重新开始，所以队列里不会混着两种）
        if queuedSegments == 0 { mixedMode = usesOnlineVoice }
        while queuedSegments < (mixedMode ? max(2, preloadCount) : 2) {
            if nextIndex >= segments.count {
                let stopsHere = sleepMode == -1 || !continuesChapters || !vm.chapters.indices.contains(chapter + 1)
                if stopsHere {
                    if queuedSegments == 0 { stop() }
                    return
                }
                load(chapter: chapter + 1)
                nextIndex = 0
                if segments.isEmpty { continue }
            }
            let index = nextIndex
            nextIndex += 1
            speak(segment: index)
        }
    }

    private func speak(segment index: Int) {
        guard let vm else { return }
        let text = vm.speechText(chapter: chapter)
        let range = segments[index]
        let ai = AIRoleStore.shared
        let splitsDialogue = dialogueEnabled || ai.enabled
        let parts = splitsDialogue ? Self.dialogueParts(in: text, range: range) : [(range, false)]
        // 朗读过滤：屏蔽词、推广语、网址、读音修正（只影响朗读，不改变正文显示）
        let spokenParts: [(range: NSRange, dialogue: Bool, text: String, exact: Bool)] = parts.compactMap { part in
            let original = text.substring(with: part.0)
                .replacingOccurrences(of: "\u{FFFC}", with: " ")
                .replacingOccurrences(of: "\u{2028}", with: " ")
            let spoken = Self.filtered(original, blockWords: blockWords, pronunciations: pronunciations,
                                       skipPromotions: skipPromotions)
            guard spoken.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) else { return nil }
            return (part.0, part.1, spoken, spoken == original)
        }
        guard !spokenParts.isEmpty else { return }
        queuedSegments += 1
        let base = Double(AVSpeechUtteranceDefaultSpeechRate)
        let rate = Float(min(max(base * speed, Double(AVSpeechUtteranceMinimumSpeechRate)),
                             Double(AVSpeechUtteranceMaximumSpeechRate)))
        let narrator = narratorVoice
        let defaultDialogue = dialogueEnabled && !dialogueVoiceID.isEmpty ? dialogueVoiceID : narrator
        for (offset, part) in spokenParts.enumerated() {
            nextToken += 1
            let token = nextToken
            // 这一句用的语音：AI 角色 → 对白语音 → 旁白语音
            var voiceRef = narrator
            var pitchFactor = 1.0
            var style: String?
            if part.dialogue {
                voiceRef = ai.voice(book: vm.book.id, chapter: chapter, location: part.range.location) ?? defaultDialogue
                pitchFactor = ai.pitchFactor(book: vm.book.id, chapter: chapter, location: part.range.location)
                style = ai.emotion(book: vm.book.id, chapter: chapter, location: part.range.location)
            }
            let usesDialoguePitch = part.dialogue && dialogueEnabled
            let partPitch = Float(min(max((usesDialoguePitch ? dialoguePitch : pitch) * pitchFactor, 0.5), 2.0))
            let isLast = offset == spokenParts.count - 1
            let joinsNext = isLast && joinedSegmentEnd == NSMaxRange(range)
            pending[token] = Item(chapter: chapter, segment: index, segmentCount: segments.count,
                                  segmentRange: range, base: part.range.location,
                                  isFirst: offset == 0, isLast: isLast, exact: part.exact)
            if mixedMode {
                mixed.enqueue(MixedSpeechPlayer.Job(token: token, text: part.text, voice: voiceRef, rate: rate,
                                                    pitch: partPitch, speed: speed,
                                                    postDelay: isLast && !joinsNext ? paragraphPause : 0, style: style))
            } else {
                let utterance = TokenUtterance(string: part.text)
                utterance.token = token
                utterance.rate = rate
                utterance.voice = voice(for: voiceRef)
                utterance.pitchMultiplier = partPitch
                utterance.postUtteranceDelay = isLast && !joinsNext ? paragraphPause : 0
                synthesizer.speak(utterance)
            }
        }
    }

    private func voice(for id: String) -> AVSpeechSynthesisVoice? {
        let key = !id.isEmpty && !VoiceRef(id).isOnline ? id : ""
        if let cached = voiceCache[key] { return cached }
        if !key.isEmpty, let found = AVSpeechSynthesisVoice(identifier: key) {
            voiceCache[key] = found
            return found
        }
        // 找不到的语音（比如还没下载）不记下来，下次再查
        if let fallback = voiceCache[""] { return fallback }
        let fallback = AVSpeechSynthesisVoice(language: "zh-CN")
        if let fallback { voiceCache[""] = fallback }
        return fallback
    }

    /// 预热系统朗读（v0.61.1）：阅读页打开、呼出菜单时把这本书要用的系统语音先在后台合成一个字（只写到内存，不出声、
    /// 不启用音频会话、不打断别的 App 的声音），语音引擎和语音数据提前载入，点「听书」时第一句马上能读。
    /// 每种语音每次启动只预热一次；在线语音、正在朗读时不预热
    func prewarm(with vm: ReaderViewModel) {
        // 朗读面板的语音菜单要用的系统语音列表也在后台先取好（v0.64.3）
        Self.preloadVoiceOptions()
        guard state == .idle else { return }
        let id = bookVoices[vm.book.id.uuidString] ?? voiceID
        guard !VoiceRef(id).isOnline, !warmedVoices.contains(id) else { return }
        warmedVoices.insert(id)
        let synthesizer = warmSynthesizer ?? AVSpeechSynthesizer()
        warmSynthesizer = synthesizer
        let utterance = AVSpeechUtterance(string: "嗯。")
        utterance.voice = voice(for: id)
        utterance.volume = 0
        synthesizer.write(utterance) { @Sendable _ in }
    }

    // MARK: 朗读过滤

    private static let urlPattern = try? NSRegularExpression(
        pattern: "(https?://|www\\.)[A-Za-z0-9._~:/?#\\[\\]@!$&'()*+,;=%-]+", options: [.caseInsensitive])
    private static let promotionKeywords = [
        "请收藏", "收藏本站", "记住本站", "本站网址", "最新章节", "手机阅读", "手机版阅读", "天才一秒",
        "无弹窗", "免费阅读", "本章未完", "点击下一页", "百度搜索", "笔趣阁", "首发网址", "最快更新"
    ]
    private static let sentenceEndCharacters: Set<Character> = ["。", "！", "？", "!", "?", "；", ";", "…"]

    /// 只影响朗读的文字处理：去网址、略过推广短句和含屏蔽词的句子，再做读音修正
    static func filtered(_ raw: String, blockWords: [String], pronunciations: [Pronunciation],
                         skipPromotions: Bool) -> String {
        var text = raw
        if skipPromotions, let regex = urlPattern {
            text = regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length),
                                                  withTemplate: "")
        }
        let words = blockWords.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if skipPromotions || !words.isEmpty {
            var sentences: [String] = []
            var currentSentence = ""
            for character in text {
                currentSentence.append(character)
                if sentenceEndCharacters.contains(character) {
                    sentences.append(currentSentence)
                    currentSentence = ""
                }
            }
            if !currentSentence.isEmpty { sentences.append(currentSentence) }
            let kept = sentences.filter { sentence in
                if words.contains(where: { sentence.contains($0) }) { return false }
                if skipPromotions, sentence.count <= 40,
                   promotionKeywords.contains(where: { sentence.contains($0) }) { return false }
                return true
            }
            if kept.count != sentences.count { text = kept.joined() }
        }
        for item in pronunciations where !item.from.isEmpty {
            text = text.replacingOccurrences(of: item.from, with: item.to)
        }
        return text
    }

    // MARK: 试听、恢复默认

    private let previewSynthesizer = AVSpeechSynthesizer()

    /// 试听当前语音、语速、音调（朗读中不试听）
    func previewVoice(_ id: String? = nil, sample: String = "你好，这是朗读试听。选一本喜欢的书，开始聆听吧。") {
        guard !isActive else { return }
        previewSynthesizer.stopSpeaking(at: .immediate)
        OnlineVoicePreview.shared.stop()
        let target = id ?? narratorVoice
        if VoiceRef(target).isOnline {
            OnlineVoicePreview.shared.play(voice: target, text: sample, speed: speed, pitch: pitch) { [weak self] message in
                self?.onlineError = "试听失败：\(message)"
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) { self?.onlineError = nil }
            }
            return
        }
        // 没激活播放会话时，静音开关打开就听不到声音（看起来像「点了没反应」）
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? session.setActive(true)
        let utterance = AVSpeechUtterance(string: sample)
        utterance.voice = voice(for: target)
        let base = Double(AVSpeechUtteranceDefaultSpeechRate)
        utterance.rate = Float(min(max(base * speed, Double(AVSpeechUtteranceMinimumSpeechRate)),
                                   Double(AVSpeechUtteranceMaximumSpeechRate)))
        utterance.pitchMultiplier = Float(min(max(pitch, 0.5), 2.0))
        previewSynthesizer.speak(utterance)
    }

    func stopPreview() {
        OnlineVoicePreview.shared.stop()
        guard previewSynthesizer.isSpeaking else { return }
        previewSynthesizer.stopSpeaking(at: .immediate)
        if !isActive { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    /// 朗读设置恢复默认（屏蔽词、读音修正保留）
    func resetSettings() {
        speed = 1.0
        voiceID = ""
        pitch = 1.0
        highlightEnabled = true
        highlightStyle = .text
        lightHighlightHex = Self.defaultLightHighlight
        darkHighlightHex = Self.defaultDarkHighlight
        wakeLock = false
        dialogueEnabled = false
        dialogueVoiceID = ""
        dialoguePitch = 1.15
        paragraphPause = 0.25
        continuesChapters = true
        followsPage = true
        mixWithOthers = false
        remoteSkipsParagraph = false
        defaultSleep = 0
        skipPromotions = true
        preloadCount = 3
        concurrency = 2
    }

    // MARK: 切分

    /// 本章的朗读段落：按换行切；超过 300 字的长段在句末再切开
    static func segments(in text: NSString) -> [NSRange] {
        var result: [NSRange] = []
        var start = 0
        let length = text.length
        while start < length {
            var end = start
            while end < length {
                let character = text.character(at: end)
                if character == 0x0A || character == 0x2028 { break }
                end += 1
            }
            appendTrimmed(NSRange(location: start, length: end - start), in: text, to: &result)
            start = end + 1
        }
        return result
    }

    private static func appendTrimmed(_ raw: NSRange, in text: NSString, to result: inout [NSRange]) {
        var location = raw.location
        var end = NSMaxRange(raw)
        while location < end, isSkippable(text.character(at: location)) { location += 1 }
        while end > location, isSkippable(text.character(at: end - 1)) { end -= 1 }
        guard end > location else { return }
        let paragraph = NSRange(location: location, length: end - location)
        let content = text.substring(with: paragraph)
        guard content.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) else { return }
        var cursor = location
        while end - cursor > 300 {
            var cut = cursor + 300
            var probe = cursor + 300
            while probe > cursor + 60 {
                if ReaderViewModel.sentenceEnds.contains(text.character(at: probe - 1)) {
                    cut = probe
                    break
                }
                probe -= 1
            }
            result.append(NSRange(location: cursor, length: cut - cursor))
            cursor = cut
        }
        if end > cursor { result.append(NSRange(location: cursor, length: end - cursor)) }
    }

    private static func isSkippable(_ character: unichar) -> Bool {
        guard let scalar = UnicodeScalar(character) else { return false }
        return ReaderViewModel.skippable.contains(scalar)
    }

    private static let openQuotes: Set<unichar> = Set("「『“‘﹁﹃".utf16)
    private static let closeQuotes: Set<unichar> = Set("」』”’﹂﹄".utf16)

    /// 把一段拆成旁白和对白：引号里的话（含引号）算对白
    static func dialogueParts(in text: NSString, range: NSRange) -> [(NSRange, Bool)] {
        var parts: [(NSRange, Bool)] = []
        var start = range.location
        var depth = 0
        var asciiOpen = false
        let end = NSMaxRange(range)

        func flush(to position: Int, dialogue: Bool) {
            guard position > start else { return }
            let part = NSRange(location: start, length: position - start)
            let content = text.substring(with: part)
            if content.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) {
                parts.append((part, dialogue))
            } else if let last = parts.popLast() {
                // 只有标点的碎片并进前一部分，免得单独读出一个停顿
                parts.append((NSUnionRange(last.0, part), last.1))
            }
            start = position
        }

        var index = range.location
        while index < end {
            let character = text.character(at: index)
            if character == 0x22 {
                if asciiOpen {
                    flush(to: index + 1, dialogue: true)
                    asciiOpen = false
                } else if depth == 0 {
                    flush(to: index, dialogue: false)
                    asciiOpen = true
                }
            } else if openQuotes.contains(character) {
                if depth == 0 && !asciiOpen { flush(to: index, dialogue: false) }
                depth += 1
            } else if closeQuotes.contains(character), depth > 0 {
                depth -= 1
                if depth == 0 && !asciiOpen { flush(to: index + 1, dialogue: true) }
            }
            index += 1
        }
        flush(to: end, dialogue: depth > 0 || asciiOpen)
        return parts
    }

    // MARK: 回调

    func didStart(_ id: Int) {
        guard let item = pending[id] else { return }
        current = item
        guard item.isFirst else { return }
        if chapter != item.chapter, let vm {
            // 跨章时进度条显示正在读的那章
            chapter = item.chapter
            let text = vm.speechText(chapter: item.chapter)
            chapterLength = text.length
            segments = Self.segments(in: text)
        }
        segmentIndex = item.segment
        segmentCount = item.segmentCount
        noteProgress(item.segmentRange.location)
        if !readerVisible, let id = vm?.book.id { ReadingStatsStore.shared.noteListening(id) }
        vm?.setSpeechMark(chapter: item.chapter, range: item.segmentRange, follow: followsPage)
        updateNowPlaying()
    }

    fileprivate func willSpeak(_ id: Int, location: Int) {
        guard let item = pending[id], item.exact else { return }
        if item.chapter == chapter { noteProgress(item.base + location) }
        guard followsPage else { return }
        vm?.followSpeech(chapter: item.chapter, offset: item.base + location)
    }

    func didFinish(_ id: Int) {
        guard let item = pending.removeValue(forKey: id) else { return }
        if item.isLast { queuedSegments = max(queuedSegments - 1, 0) }
        if state == .playing { enqueue() }
    }

    // MARK: 后台、锁屏、打断

    private func activateSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: mixWithOthers ? [.mixWithOthers] : [])
        try? session.setActive(true)
    }

    private func applyIdleTimer() {
        guard readerVisible else { return }
        UIApplication.shared.isIdleTimerDisabled = (isActive && wakeLock) || screenBaseline()
    }

    private func observeSession() {
        guard !observersReady else { return }
        observersReady = true
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { @MainActor in self?.handleInterruption(type: type, options: options) }
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor in
                // 拔掉耳机：暂停，不外放
                if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { self?.pause() }
            }
        }
    }

    private func handleInterruption(type: UInt?, options: UInt?) {
        guard let type, let kind = AVAudioSession.InterruptionType(rawValue: type) else { return }
        switch kind {
        case .began:
            resumeAfterInterruption = state == .playing
            pause()
        case .ended:
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: options ?? 0).contains(.shouldResume)
            if resumeAfterInterruption && shouldResume { resume() }
            resumeAfterInterruption = false
        @unknown default:
            break
        }
    }

    private func setupRemoteCommands() {
        guard !remoteReady else { return }
        remoteReady = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.state == .playing { self.pause() } else { self.resume() }
            }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.remoteSkipsParagraph { self.skipSegment(forward: true) } else { self.skipChapter(forward: true) }
            }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.remoteSkipsParagraph { self.skipSegment(forward: false) } else { self.skipChapter(forward: false) }
            }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard state != .idle, let vm else { return }
        // v0.63.1（A3）：私密书在锁屏、控制中心只显示「私密书籍」，不露书名、章节名和封面（锁屏谁都看得见，解没解锁都一样）
        let masked = PrivateShelf.shared.masks(vm.book.id)
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: masked ? "私密书籍" : chapterTitle,
            MPMediaItemPropertyArtist: masked ? "枕简" : vm.book.title,
            MPNowPlayingInfoPropertyPlaybackRate: state == .playing ? 1.0 : 0.0,
        ]
        if !masked, let cover = vm.coverImage {
            info[MPMediaItemPropertyArtwork] = Self.makeArtwork(cover)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// 锁屏封面的回调由系统在后台线程调用，不能继承主线程隔离
    nonisolated private static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}

/// 带编号的语音
final class TokenUtterance: AVSpeechUtterance {
    var token = 0
}

extension ReadAloudController: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        guard let id = (utterance as? TokenUtterance)?.token else { return }
        Task { @MainActor in self.didStart(id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange,
                                       utterance: AVSpeechUtterance) {
        guard let id = (utterance as? TokenUtterance)?.token else { return }
        let location = characterRange.location
        Task { @MainActor in self.willSpeak(id, location: location) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        guard let id = (utterance as? TokenUtterance)?.token else { return }
        Task { @MainActor in self.didFinish(id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        guard let id = (utterance as? TokenUtterance)?.token else { return }
        Task { @MainActor in self.didFinish(id) }
    }
}

extension UIColor {
    convenience init?(readAloudHex hex: String) {
        var value = hex.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6, let number = UInt32(value, radix: 16) else { return nil }
        self.init(red: CGFloat((number >> 16) & 0xFF) / 255, green: CGFloat((number >> 8) & 0xFF) / 255,
                  blue: CGFloat(number & 0xFF) / 255, alpha: 1)
    }

    var readAloudHex: String {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return "" }
        func byte(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
    }
}

// MARK: - 朗读面板

/// 从底部浮起的圆角玻璃卡片：封面、章节名、「书名 · 段落 x / y」、完成；段落进度条；上一章 / 播放 / 下一章；
/// 语速档位与微调；定时停止、语音、对白配音、高亮与屏幕、更多朗读设置（后三项在卡片内滑入二级页）。
struct ReadAloudPanel: View {
    @Environment(\.appTheme) private var panelTheme
    @ObservedObject var vm: ReaderViewModel
    @ObservedObject var speech: ReadAloudController
    let onClose: () -> Void

    private enum Page { case main, dialogue, highlight, more }
    @State private var page: Page = .main
    @State private var dragOffset: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.secondary.opacity(0.45))
                .frame(width: 38, height: 5)
                .frame(maxWidth: .infinity)
                .frame(height: 22)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 2)
                    .onChanged { dragOffset = max($0.translation.height, 0) }
                    .onEnded { value in
                        if value.translation.height > 90 || value.predictedEndTranslation.height > 220 { onClose() }
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { dragOffset = 0 }
                    })
            ZStack {
                switch page {
                case .main:
                    mainPage.transition(.move(edge: .leading).combined(with: .opacity))
                case .dialogue:
                    ReadAloudDialoguePage(speech: speech) { setPage(.main) }
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                case .highlight:
                    ReadAloudHighlightPage(speech: speech) { setPage(.main) }
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                case .more:
                    ReadAloudMorePage(speech: speech) { setPage(.main) }
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .clipped()
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .frame(maxWidth: 560)
        .glassPanel(in: RoundedRectangle(cornerRadius: 34, style: .continuous))
        // 面板自己吃掉点按：点按钮之间的空白不会落到后面的遮罩上把面板关掉
        .contentShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
        .onTapGesture {}
        .shadow(color: .black.opacity(0.16), radius: 24, y: 8)
        .offset(y: dragOffset)
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }

    private func setPage(_ value: Page) {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) { page = value }
    }

    private var paragraphText: String {
        guard speech.isActive, speech.segmentCount > 0 else { return "" }
        return "段落 \(min(speech.segmentIndex + 1, speech.segmentCount)) / \(speech.segmentCount)"
    }

    private var mainPage: some View {
        VStack(spacing: 14) {
            header
            ReadAloudScrubBar(progress: speech.chapterFraction,
                              enabled: speech.isActive && speech.segmentCount > 0) { speech.seek(toFraction: $0) }
            transport
            rateCard
            if let error = speech.onlineError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 13))
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            settingsCard
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ReadAloudCover(image: vm.coverImage, title: vm.book.title)
                .frame(width: 40, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(speech.chapterTitle.isEmpty ? "听书" : speech.chapterTitle)
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(1)
                Text(paragraphText.isEmpty ? vm.book.title : "\(vm.book.title) · \(paragraphText)")
                    .font(.system(size: 13))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button(action: onClose) {
                Image(systemName: "checkmark")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 50, height: 50)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassPanel(in: Circle(), interactive: true)
        }
    }

    private var transport: some View {
        HStack {
            Spacer()
            chapterButton("上一章", symbol: "backward.fill", enabled: speech.canSkip(forward: false)) {
                speech.skipChapter(forward: false)
            }
            Spacer()
            chapterButton("上一段", symbol: "chevron.backward.2", enabled: speech.isActive) {
                speech.skipSegment(forward: false)
            }
            Spacer()
            Button {
                speech.togglePlay(with: vm)
            } label: {
                Image(systemName: speech.state == .playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(ThemeTint.onFill(panelTheme))
                    .frame(width: 64, height: 64)
                    // 外观主题下跟随强调色（经典主题保持原样）
                    .background(Circle().fill(ThemeTint.fill(panelTheme)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            Spacer()
            chapterButton("下一段", symbol: "chevron.forward.2", enabled: speech.isActive) {
                speech.skipSegment(forward: true)
            }
            Spacer()
            chapterButton("下一章", symbol: "forward.fill", enabled: speech.canSkip(forward: true)) {
                speech.skipChapter(forward: true)
            }
            Spacer()
        }
    }

    private func chapterButton(_ title: String, symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 20))
                Text(title).font(.system(size: 11))
            }
            .frame(minWidth: 44, minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
    }

    /// 1× / 1.25× / 1.5×：最多两位小数、去掉末尾的 0，始终带 ×
    private func speedLabel(_ value: Double) -> String {
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text + "×"
    }

    private var rateCard: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Text("语速").font(.system(size: 16, weight: .semibold))
                Spacer(minLength: 4)
                Text(speedLabel(speech.speed))
                    .font(.system(size: 16, weight: .semibold))
                    .monospacedDigit()
                HStack(spacing: 0) {
                    stepButton("minus", direction: -1, enabled: speech.speed > ReadAloudController.speedRange.lowerBound + 0.01)
                    Rectangle().fill(Color.secondary.opacity(0.3)).frame(width: 1, height: 18)
                    stepButton("plus", direction: 1, enabled: speech.speed < ReadAloudController.speedRange.upperBound - 0.01)
                }
                .background(Capsule().fill(Color.primary.opacity(0.07)))
            }
            HStack(spacing: 0) {
                ForEach(ReadAloudController.speedPresets, id: \.self) { preset in
                    let selected = abs(preset - speech.speed) < 0.05
                    Button {
                        speech.speed = preset
                    } label: {
                        Text(speedLabel(preset))
                            .font(.system(size: 13, weight: selected ? .semibold : .regular))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, minHeight: 32)
                            .background {
                                if selected {
                                    Capsule().fill(Color(uiColor: .systemBackground).opacity(0.9))
                                        .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
            if speech.speed > 2.01, !VoiceRef(speech.narratorVoice).isOnline {
                Text("系统语音最快 2×（iOS 限制），需要更快请改用在线语音")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private func stepButton(_ symbol: String, direction: Double, enabled: Bool) -> some View {
        Button {
            let next = ((speech.speed + direction * 0.1) * 10).rounded() / 10
            speech.speed = min(max(next, ReadAloudController.speedRange.lowerBound), ReadAloudController.speedRange.upperBound)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 42, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
    }

    private var timerValue: String {
        switch speech.sleepMode {
        case 0: return "关闭"
        case -1: return "本章结束"
        default:
            let minutes = (speech.sleepRemaining + 59) / 60
            return "\(minutes) 分钟后"
        }
    }

    private var settingsCard: some View {
        CardStack(style: .tinted, cornerRadius: 18, horizontalPadding: 14, minHeight: 50) {
            PopoverMenu(items: [PopoverMenuItem(title: "本章结束", checked: speech.sleepMode == -1) { speech.setSleep(-1) }]
                        + ReadAloudController.sleepMinutes.map { minutes in
                            PopoverMenuItem(title: "\(minutes) 分钟", checked: speech.sleepMode == minutes) { speech.setSleep(minutes) }
                        }
                        + [PopoverMenuItem(title: "关闭", checked: speech.sleepMode == 0) { speech.setSleep(0) }]) {
                settingRow("定时停止", value: timerValue, accessory: "chevron.up.chevron.down")
            }
            divider
            PopoverMenu(items: ReadAloudController.voiceMenuItems(selection: speech.voiceID, noneTitle: "系统默认") {
                speech.voiceID = $0
            }) {
                settingRow("默认语音", value: ReadAloudController.voiceTitle(speech.voiceID), accessory: "chevron.up.chevron.down")
            }
            divider
            PopoverMenu(items: [PopoverMenuItem(title: "跟随默认语音", checked: speech.bookVoice(vm.book.id) == nil) {
                speech.setBookVoice(nil, for: vm.book.id)
            }] + ReadAloudController.voiceMenuItems(selection: speech.bookVoice(vm.book.id) ?? "\u{0}", noneTitle: "系统默认") {
                speech.setBookVoice($0, for: vm.book.id)
            }) {
                settingRow("本书语音", value: speech.bookVoice(vm.book.id).map { ReadAloudController.voiceTitle($0) } ?? "跟随默认",
                           accessory: "chevron.up.chevron.down")
            }
            divider
            Button { setPage(.dialogue) } label: {
                settingRow("对白配音", value: speech.dialogueEnabled ? "已开启" : "关闭", accessory: "chevron.right")
            }
            .buttonStyle(.plain)
            divider
            Button { setPage(.highlight) } label: {
                settingRow("高亮与屏幕", value: speech.highlightEnabled ? "朗读高亮" : "关闭", accessory: "chevron.right")
            }
            .buttonStyle(.plain)
            divider
            Button { setPage(.more) } label: {
                settingRow("更多朗读设置", value: "", accessory: "chevron.right")
            }
            .buttonStyle(.plain)
        }
    }

    private var groupedVoices: [(String, [ReadAloudController.VoiceOption])] {
        var order: [String] = []
        var map: [String: [ReadAloudController.VoiceOption]] = [:]
        for item in ReadAloudController.voiceOptions {
            if map[item.group] == nil { order.append(item.group) }
            map[item.group, default: []].append(item)
        }
        return order.map { ($0, map[$0] ?? []) }
    }

    private var divider: some View {
        MinePageDivider()
    }

    private func settingRow(_ title: String, value: String, accessory: String) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 16)).foregroundStyle(Color.primary)
            Spacer(minLength: 8)
            Text(value).font(.system(size: 15)).foregroundStyle(.secondary).lineLimit(1)
            Image(systemName: accessory)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }

    @ViewBuilder private func check(_ title: String, _ selected: Bool) -> some View {
        if selected { Label(title, systemImage: "checkmark") } else { Text(title) }
    }
}

/// 二级页的标题栏：返回箭头 + 居中标题
private struct ReadAloudSubpageHeader: View {
    let title: String
    let onBack: () -> Void

    var body: some View {
        ZStack {
            Text(title).font(.system(size: 16, weight: .semibold))
            HStack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
            }
        }
    }
}

private struct ReadAloudCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        CardStack(style: .tinted, cornerRadius: 18, horizontalPadding: 14, minHeight: 50) { content() }
            .font(.system(size: 16))
    }
}

private func readAloudFootnote(_ text: String) -> some View {
    Text(text)
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
        .padding(.top, -6)
}

/// 对白配音：引号里的对白换一种声音、音调来读，和旁白区分开（按引号识别，不需要联网）
struct ReadAloudDialoguePage: View {
    @ObservedObject var speech: ReadAloudController
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            ReadAloudSubpageHeader(title: "对白配音", onBack: onBack)
            ReadAloudCard {
                Toggle("对白换声朗读", isOn: $speech.dialogueEnabled).frame(minHeight: 50)
                if speech.dialogueEnabled {
                    MinePageDivider()
                    HStack {
                        Text("对白语音")
                        Spacer()
                        PopoverMenu(items: ReadAloudController.voiceMenuItems(selection: speech.dialogueVoiceID,
                                                                              noneTitle: "与旁白相同") {
                            speech.dialogueVoiceID = $0
                        }) {
                            HStack(spacing: 4) {
                                Text(ReadAloudController.voiceTitle(speech.dialogueVoiceID, fallback: "与旁白相同"))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(minHeight: 50)
                    MinePageDivider()
                    ValueSlider(title: "对白音调", value: $speech.dialoguePitch, range: 0.7...1.5, step: 0.05,
                                format: ValueSlider.decimals(2), note: "范围 0.7 - 1.5")
                }
            }
            readAloudFootnote("「」“”『』和英文引号里的话按对白处理，其余是旁白。旁白用「语音源」里选的声音。")
        }
    }
}

/// 高亮与屏幕：正在读的段落改用高亮色文字（浅色、深色主题各一种颜色），以及朗读时保持亮屏
struct ReadAloudHighlightPage: View {
    @ObservedObject var speech: ReadAloudController
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            ReadAloudSubpageHeader(title: "高亮与屏幕", onBack: onBack)
            ReadAloudCard {
                Toggle("朗读高亮", isOn: $speech.highlightEnabled).frame(minHeight: 50)
                if speech.highlightEnabled {
                    MinePageDivider()
                    ColorPicker("高亮颜色（浅色主题）", selection: colorBinding(\.lightHighlightHex,
                                                                          fallback: ReadAloudController.defaultLightHighlight),
                                supportsOpacity: false)
                        .frame(minHeight: 50)
                    MinePageDivider()
                    ColorPicker("高亮颜色（深色主题）", selection: colorBinding(\.darkHighlightHex,
                                                                          fallback: ReadAloudController.defaultDarkHighlight),
                                supportsOpacity: false)
                        .frame(minHeight: 50)
                }
            }
            readAloudFootnote("正在朗读的段落改用这个颜色的文字显示，翻页和滚动模式都一样。")
            ReadAloudCard {
                Toggle("朗读时保持屏幕常亮", isOn: $speech.wakeLock).frame(minHeight: 50)
            }
            readAloudFootnote("只防止自动锁屏；按电源键锁屏后朗读在后台继续。")
        }
    }

    private func colorBinding(_ keyPath: ReferenceWritableKeyPath<ReadAloudController, String>, fallback: String) -> Binding<Color> {
        Binding(
            get: { Color(uiColor: UIColor(readAloudHex: speech[keyPath: keyPath]) ?? UIColor(readAloudHex: fallback) ?? .systemRed) },
            set: { newValue in
                let hex = UIColor(newValue).readAloudHex
                speech[keyPath: keyPath] = hex.isEmpty ? fallback : hex
            }
        )
    }
}

/// 更多朗读设置：段间停顿、自动读下一章、翻页跟随
struct ReadAloudMorePage: View {
    @ObservedObject var speech: ReadAloudController
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            ReadAloudSubpageHeader(title: "更多朗读设置", onBack: onBack)
            ReadAloudCard {
                ValueSlider(title: "段间停顿", value: $speech.paragraphPause, range: 0...1.5, step: 0.05,
                            format: ValueSlider.decimals(2), unit: "秒", note: "范围 0 - 1.5 秒")
                MinePageDivider()
                Toggle("读完自动读下一章", isOn: $speech.continuesChapters).frame(minHeight: 50)
                MinePageDivider()
                Toggle("翻页跟随朗读", isOn: $speech.followsPage).frame(minHeight: 50)
            }
            readAloudFootnote("关闭翻页跟随后可以边听边自由翻看，正在读的段落仍会标色。锁屏上可以暂停、切换上一章和下一章。")
        }
    }
}

/// 段落进度：拖动松手后从那一段读起，两端是「章节开始」「章节结尾」
struct ReadAloudScrubBar: View {
    let progress: Double
    let enabled: Bool
    let onSeek: (Double) -> Void
    @State private var scrub: Double?
    @Environment(\.appTheme) private var appTheme

    private var fraction: Double {
        if let scrub { return scrub }
        return min(max(progress, 0), 1)
    }

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { proxy in
                let knob: CGFloat = 36
                let travel = max(proxy.size.width - knob, 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.12)).frame(height: 6)
                    Capsule().fill(ThemeTint.fill(appTheme))
                        .frame(width: knob / 2 + travel * fraction, height: 6)
                    Capsule()
                        .fill(Color.white)
                        .frame(width: knob, height: 24)
                        .shadow(color: .black.opacity(0.18), radius: 4, y: 1)
                        .offset(x: travel * fraction)
                }
                .frame(height: proxy.size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard enabled else { return }
                        scrub = min(max(Double((value.location.x - knob / 2) / travel), 0), 1)
                    }
                    .onEnded { _ in
                        guard enabled, let scrub else { self.scrub = nil; return }
                        onSeek(scrub)
                        self.scrub = nil
                    })
            }
            .frame(height: 28)
            .opacity(enabled ? 1 : 0.45)
            HStack {
                Text("章节开始")
                Spacer()
                Text("章节结尾")
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
    }
}

// MARK: - 悬浮胶囊

/// 阅读页上的朗读胶囊：转动的圆形封面（暂停时停住）、暂停 / 继续、停止、收起到屏幕边。
/// 轻点封面打开朗读面板；整条可拖动，收起后只在屏幕边留一个小把手。
struct ReadAloudCapsule: View {
    @ObservedObject var vm: ReaderViewModel
    @ObservedObject var speech: ReadAloudController
    /// 阅读菜单显示中：胶囊抬到底栏上方
    let barsVisible: Bool

    @State private var offset = CGSize.zero
    @State private var dragStart: CGSize?
    @State private var lastDragEnded = Date.distantPast
    @State private var dockedSide: Int?

    private static let width: CGFloat = 200
    private static let height: CGFloat = 62

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if speech.isActive && !vm.showReadAloud && vm.selection == nil {
                    if let side = dockedSide {
                        handle(side)
                            .position(CGPoint(x: side < 0 ? 22 : proxy.size.width - 22, y: centerY(in: proxy.size)))
                            .transition(.move(edge: side < 0 ? .leading : .trailing).combined(with: .opacity))
                    } else {
                        capsule(in: proxy.size)
                            .position(CGPoint(x: 16 + Self.width / 2 + offset.width, y: centerY(in: proxy.size)))
                            .transition(.scale(scale: 0.9).combined(with: .opacity))
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.86), value: barsVisible)
        .animation(.spring(response: 0.36, dampingFraction: 0.86), value: speech.isActive)
    }

    private func restingY(in size: CGSize) -> CGFloat { size.height - 120 - Self.height / 2 }

    private func centerY(in size: CGSize) -> CGFloat {
        let y = restingY(in: size) + offset.height
        guard barsVisible else { return y }
        return min(y, size.height - 250 - Self.height / 2)
    }

    private func clamped(_ proposed: CGSize, in size: CGSize) -> CGSize {
        let minX = 10 + Self.width / 2
        let maxX = max(size.width - 10 - Self.width / 2, minX)
        let minY = Self.height / 2 + 30
        let maxY = max(size.height - Self.height / 2 - 20, minY)
        let baseX = 16 + Self.width / 2
        let baseY = restingY(in: size)
        return CGSize(width: min(max(baseX + proposed.width, minX), maxX) - baseX,
                      height: min(max(baseY + proposed.height, minY), maxY) - baseY)
    }

    private func nearestSide(in size: CGSize) -> Int { 16 + Self.width / 2 + offset.width < size.width / 2 ? -1 : 1 }

    private func capsule(in size: CGSize) -> some View {
        HStack(spacing: 8) {
            Button { tap { vm.showReadAloud = true } } label: {
                ReadAloudSpinningCover(isPlaying: speech.state == .playing) {
                    ReadAloudCover(image: vm.coverImage, title: vm.book.title)
                }
                .frame(width: 52, height: 52)
            }
            .buttonStyle(.plain)
            Button { tap { speech.togglePlay(with: vm) } } label: {
                Image(systemName: speech.state == .playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .overlay(Circle().stroke(Color.secondary.opacity(0.4), lineWidth: 2))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            Button { tap { speech.stop() } } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                tap {
                    let side = nearestSide(in: size)
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { dockedSide = side }
                }
            } label: {
                Image(systemName: nearestSide(in: size) < 0 ? "chevron.left" : "chevron.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 5)
        .padding(.trailing, 8)
        .frame(width: Self.width, height: Self.height)
        .glassPanel(in: Capsule())
        .shadow(color: .black.opacity(0.16), radius: 14, y: 6)
        .contentShape(Capsule())
        .simultaneousGesture(DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { value in
                if dragStart == nil { dragStart = offset }
                let start = dragStart ?? .zero
                offset = clamped(CGSize(width: start.width + value.translation.width,
                                        height: start.height + value.translation.height), in: size)
            }
            .onEnded { _ in
                dragStart = nil
                lastDragEnded = Date()
            })
    }

    private func handle(_ side: Int) -> some View {
        Button {
            withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { dockedSide = nil }
        } label: {
            ZStack {
                Color.clear
                    .frame(width: 44, height: 56)
                    .glassPanel(in: Capsule())
                    .offset(x: side < 0 ? -22 : 22)
                Image(systemName: side < 0 ? "chevron.right" : "chevron.left")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .offset(x: side < 0 ? -11 : 11)
            }
            .frame(width: 44, height: 56)
            .clipped()
            .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 刚拖完时的松手不当作轻点
    private func tap(_ action: () -> Void) {
        guard Date().timeIntervalSince(lastDragEnded) > 0.2 else { return }
        action()
    }
}

/// 书的封面；没有封面时用书名首字
struct ReadAloudCover: View {
    let image: UIImage?
    let title: String

    var body: some View {
        if let image {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            ZStack {
                LinearGradient(colors: [Color(red: 0.42, green: 0.36, blue: 0.62), Color(red: 0.25, green: 0.22, blue: 0.4)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Text(String(title.prefix(1)))
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
    }
}

/// 圆形封面，朗读时像唱片一样慢慢转（十秒一圈），暂停时停在当前角度
struct ReadAloudSpinningCover<Face: View>: View {
    let isPlaying: Bool
    @ViewBuilder var face: () -> Face
    @State private var accumulated: Double = 0
    @State private var startedAt = Date()
    private let degreesPerSecond = 36.0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isPlaying)) { context in
            let angle = isPlaying ? accumulated + context.date.timeIntervalSince(startedAt) * degreesPerSecond : accumulated
            disc.rotationEffect(.degrees(angle))
        }
        .onAppear { startedAt = Date() }
        .onChange(of: isPlaying) { _, playing in
            if playing {
                startedAt = Date()
            } else {
                accumulated += Date().timeIntervalSince(startedAt) * degreesPerSecond
            }
        }
    }

    private var disc: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            face()
                .frame(width: side, height: side)
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.black.opacity(0.16), lineWidth: 1))
                .overlay(
                    Circle()
                        .fill(.regularMaterial)
                        .frame(width: side * 0.22, height: side * 0.22)
                        .overlay(Circle().stroke(Color.black.opacity(0.14), lineWidth: 0.5))
                )
        }
    }
}

/// 阅读菜单里的「听书」按钮：没在读时开始朗读（出现悬浮胶囊），正在读时打开朗读面板
struct ReadAloudMenuButton: View {
    @ObservedObject var vm: ReaderViewModel
    @ObservedObject var speech: ReadAloudController
    /// 外观主题 › 阅读界面 › 工具栏图标大小与自定义图标
    var iconSize: CGFloat = 19
    var customIcon: UIImage? = nil
    /// 打开朗读面板时先让菜单快速淡出、下一轮再开面板（v0.64.3，见 ReaderMenu.handOff）
    var handOff: ((@escaping () -> Void) -> Void)? = nil

    var body: some View {
        Button {
            if speech.isActive {
                let open = {
                    vm.showMenu = false
                    vm.showReadAloud = true
                }
                if let handOff { handOff(open) } else { open() }
            } else {
                vm.showMenu = false
                speech.start(with: vm)
            }
        } label: {
            VStack(spacing: 5) {
                Group {
                    if !speech.isActive, let customIcon {
                        Image(uiImage: customIcon).resizable().scaledToFit().frame(width: iconSize + 4, height: iconSize + 4)
                    } else {
                        Image(systemName: speech.isActive ? "waveform" : "speaker.wave.2").font(.system(size: iconSize))
                    }
                }
                    .frame(width: 44, height: max(26, iconSize + 4))
                    .background {
                        if speech.isActive { Capsule().fill(Color.primary.opacity(0.1)) }
                    }
                Text("听书").font(.caption)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 朗读时翻到别的页：底部浮出「回到朗读位置 / 从本页开始读」
struct ReadAloudFollowPrompt: View {
    @ObservedObject var vm: ReaderViewModel
    @ObservedObject var speech: ReadAloudController

    private var visible: Bool {
        vm.speechFollowSuspended && speech.isActive && !vm.showReadAloud && !vm.showMenu && vm.selection == nil
    }

    var body: some View {
        VStack {
            Spacer()
            if visible {
                HStack(spacing: 0) {
                    Button {
                        vm.resumeSpeechFollow()
                    } label: {
                        Label("回到朗读位置", systemImage: "arrow.uturn.backward")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 14)
                            .frame(height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Rectangle().fill(Color.secondary.opacity(0.3)).frame(width: 1, height: 18)
                    Button {
                        speech.start(with: vm)
                    } label: {
                        Label("从本页开始读", systemImage: "headphones")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 14)
                            .frame(height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .glassPanel(in: Capsule())
                .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
                .padding(.bottom, vm.bottomChromeClearance)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.2), value: visible)
    }
}

/// 书架底部的迷你播放条（参考 主流阅读软件）：退出阅读页后继续朗读时显示；点按回到那本书
struct ReadAloudMiniBar: View {
    @ObservedObject var speech: ReadAloudController
    let onOpen: () -> Void
    @ObservedObject private var privacy = PrivateShelf.shared

    /// v0.63.1（A3）：私密书架藏着这本书时，只显示「私密书籍」和一把锁（点按先验证再打开，见 RootView.openSpeakingBook）
    private var masked: Bool { speech.bookID.map { privacy.isHidden($0) } ?? false }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onOpen) {
                HStack(spacing: 10) {
                    Group {
                        if masked {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color.secondary.opacity(0.15))
                        } else if let cover = speech.coverImage {
                            Image(uiImage: cover).resizable().scaledToFill()
                        } else {
                            Image(systemName: "book.closed.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color.secondary.opacity(0.15))
                        }
                    }
                    .frame(width: 36, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(masked ? "私密书籍" : speech.bookTitle)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(masked ? "正在朗读 · 点按验证后打开" : speech.chapterTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                if speech.state == .playing { speech.pause() } else { speech.resume() }
            } label: {
                Image(systemName: speech.state == .playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                speech.skipChapter(forward: true)
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 36, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!speech.canSkip(forward: true))
            Button {
                speech.stop()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .glassPanel(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        .padding(.horizontal, 14)
    }
}


// MARK: - 语音弹出菜单

extension ReadAloudController {
    /// 选语音的弹出菜单项：系统、个人语音、微软在线、朗读源（副标题是分组）
    static func voiceMenuItems(selection: String, noneTitle: String, set: @escaping (String) -> Void) -> [PopoverMenuItem] {
        var items = [PopoverMenuItem(title: noneTitle, checked: selection.isEmpty) { set("") }]
        for (group, voices) in allVoiceGroups {
            for voice in voices {
                items.append(PopoverMenuItem(title: voice.title, subtitle: group, checked: voice.id == selection) { set(voice.id) })
            }
        }
        return items
    }
}
