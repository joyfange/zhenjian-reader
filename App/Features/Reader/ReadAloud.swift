import SwiftUI
import AVFoundation
import MediaPlayer

/// 听书：系统语音逐句朗读，当前句在页面上标出，读到哪页翻到哪页，读完一章自动接下一章
@MainActor
final class ReadAloudController: NSObject, ObservableObject {
    enum State { case idle, playing, paused }

    @Published private(set) var state: State = .idle
    /// 语速倍数 0.5–2.0
    @Published var speed: Double {
        didSet {
            UserDefaults.standard.set(speed, forKey: Keys.speed)
            restartCurrentSentence()
        }
    }
    /// 空字符串 = 系统默认中文语音
    @Published var voiceID: String {
        didSet {
            UserDefaults.standard.set(voiceID, forKey: Keys.voice)
            restartCurrentSentence()
        }
    }
    /// 定时：0 关闭，-1 读完本章，其余为分钟
    @Published private(set) var sleepMode = 0
    @Published private(set) var sleepRemaining = 0

    private enum Keys {
        static let speed = "tts.speed"
        static let voice = "tts.voice"
    }

    private let synthesizer = AVSpeechSynthesizer()
    private weak var vm: ReaderViewModel?
    private var chapter = 0
    /// 本章下一句开始的位置
    private var cursor = 0
    /// 已交给系统、还没读完的句子
    private var pending: [ObjectIdentifier: (chapter: Int, range: NSRange)] = [:]
    private var current: (chapter: Int, range: NSRange)?
    private var timer: Timer?
    private var remoteReady = false
    private var restarting = false

    override init() {
        let storedSpeed = UserDefaults.standard.double(forKey: Keys.speed)
        speed = storedSpeed > 0 ? storedSpeed : 1.0
        voiceID = UserDefaults.standard.string(forKey: Keys.voice) ?? ""
        super.init()
        synthesizer.delegate = self
    }

    static var chineseVoices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("zh") }
            .sorted { ($0.quality.rawValue, $0.name) > ($1.quality.rawValue, $1.name) }
    }

    var chapterTitle: String {
        guard let vm, let current, vm.chapters.indices.contains(current.chapter) else {
            return vm.map { $0.chapters.indices.contains($0.position.chapter) ? $0.chapters[$0.position.chapter].title : "" } ?? ""
        }
        return vm.chapters[current.chapter].title
    }

    // MARK: - 控制

    /// 从当前页开头开始读
    func start(with vm: ReaderViewModel) {
        self.vm = vm
        resetQueue()
        let start = vm.currentPageStart
        chapter = start.chapter
        cursor = start.offset
        activateSession()
        setupRemoteCommands()
        state = .playing
        enqueue()
        updateNowPlaying()
    }

    func togglePlay(with vm: ReaderViewModel) {
        switch state {
        case .idle:
            start(with: vm)
        case .playing:
            synthesizer.pauseSpeaking(at: .word)
            state = .paused
            updateNowPlaying()
        case .paused:
            if synthesizer.isPaused {
                synthesizer.continueSpeaking()
                state = .playing
            } else {
                state = .playing
                enqueue()
            }
            updateNowPlaying()
        }
    }

    func stop() {
        guard state != .idle else { return }
        resetQueue()
        state = .idle
        current = nil
        setSleep(0)
        vm?.clearSpeechMark()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func skipChapter(forward: Bool) {
        guard let vm else { return }
        let target = (current?.chapter ?? chapter) + (forward ? 1 : -1)
        guard vm.chapters.indices.contains(target) else { return }
        resetQueue()
        chapter = target
        cursor = 0
        if state == .idle { activateSession() }
        state = .playing
        enqueue()
        updateNowPlaying()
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

    // MARK: - 排队朗读

    private func resetQueue() {
        restarting = true
        synthesizer.stopSpeaking(at: .immediate)
        pending.removeAll()
        restarting = false
    }

    /// 语速、语音改了：从当前句重新读
    private func restartCurrentSentence() {
        guard state == .playing, let current else { return }
        resetQueue()
        chapter = current.chapter
        cursor = current.range.location
        enqueue()
    }

    /// 保持系统里排着 3 句，读完一句补一句
    private func enqueue() {
        guard let vm, state == .playing else { return }
        var text = vm.speechText(chapter: chapter)
        while pending.count < 3 {
            if cursor >= text.length {
                if sleepMode == -1 && !pending.isEmpty { return }
                if sleepMode == -1 {
                    stop()
                    return
                }
                guard vm.chapters.indices.contains(chapter + 1) else {
                    if pending.isEmpty { stop() }
                    return
                }
                chapter += 1
                cursor = 0
                text = vm.speechText(chapter: chapter)
                continue
            }
            guard let range = Self.nextSentence(in: text, from: cursor) else {
                cursor = text.length
                continue
            }
            cursor = NSMaxRange(range)
            let spoken = text.substring(with: range)
                .replacingOccurrences(of: "\u{FFFC}", with: " ")
                .replacingOccurrences(of: "\u{2028}", with: " ")
            let utterance = AVSpeechUtterance(string: spoken)
            let base = Double(AVSpeechUtteranceDefaultSpeechRate)
            utterance.rate = Float(min(max(base * speed, Double(AVSpeechUtteranceMinimumSpeechRate)), Double(AVSpeechUtteranceMaximumSpeechRate)))
            if !voiceID.isEmpty, let voice = AVSpeechSynthesisVoice(identifier: voiceID) {
                utterance.voice = voice
            } else {
                utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
            }
            utterance.postUtteranceDelay = 0.05
            pending[ObjectIdentifier(utterance)] = (chapter, range)
            synthesizer.speak(utterance)
        }
    }

    static func nextSentence(in text: NSString, from start: Int) -> NSRange? {
        var location = start
        while location < text.length, let scalar = UnicodeScalar(text.character(at: location)),
              ReaderViewModel.skippable.contains(scalar) || scalar == "\u{2028}" {
            location += 1
        }
        guard location < text.length else { return nil }
        var end = location
        while end < text.length {
            let character = text.character(at: end)
            if character == 0x0A || character == 0x2028 { break }
            end += 1
            if ReaderViewModel.sentenceEnds.contains(character) {
                while end < text.length, "”」』\"'）)".utf16.contains(text.character(at: end)) { end += 1 }
                break
            }
            if end - location >= 160 { break }
        }
        return NSRange(location: location, length: end - location)
    }

    fileprivate func didStart(_ id: ObjectIdentifier) {
        guard let item = pending[id] else { return }
        current = item
        vm?.followSpeech(chapter: item.chapter, range: item.range)
        updateNowPlaying()
    }

    fileprivate func didFinish(_ id: ObjectIdentifier) {
        guard !restarting, pending.removeValue(forKey: id) != nil else { return }
        if state == .playing { enqueue() }
    }

    // MARK: - 后台与锁屏

    private func activateSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [])
        try? session.setActive(true)
    }

    private func setupRemoteCommands() {
        guard !remoteReady else { return }
        remoteReady = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, let vm = self.vm, self.state != .playing else { return }
                self.togglePlay(with: vm)
            }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, let vm = self.vm, self.state == .playing else { return }
                self.togglePlay(with: vm)
            }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, let vm = self.vm else { return }
                self.togglePlay(with: vm)
            }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skipChapter(forward: true) }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skipChapter(forward: false) }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard state != .idle, let vm else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: chapterTitle,
            MPMediaItemPropertyArtist: vm.book.title,
            MPNowPlayingInfoPropertyPlaybackRate: state == .playing ? 1.0 : 0.0,
        ]
    }
}

extension ReadAloudController: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.didStart(id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.didFinish(id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.didFinish(id) }
    }
}

// MARK: - 听书面板

struct ReadAloudSheet: View {
    @ObservedObject var vm: ReaderViewModel
    @ObservedObject var speech: ReadAloudController
    @Environment(\.dismiss) private var dismiss

    private let sleepOptions: [(String, Int)] = [("关闭", 0), ("15 分钟", 15), ("30 分钟", 30), ("60 分钟", 60), ("90 分钟", 90), ("读完本章", -1)]

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                VStack(spacing: 4) {
                    Text(speech.chapterTitle)
                        .font(.headline)
                        .lineLimit(1)
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 34) {
                    controlButton("backward.end.fill", size: 22) { speech.skipChapter(forward: false) }
                    Button {
                        speech.togglePlay(with: vm)
                    } label: {
                        Image(systemName: speech.state == .playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 30, weight: .semibold))
                            .frame(width: 72, height: 72)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glassPanel(in: Circle(), interactive: true)
                    controlButton("forward.end.fill", size: 22) { speech.skipChapter(forward: true) }
                }

                HStack(spacing: 12) {
                    Button {
                        speech.start(with: vm)
                    } label: {
                        Label("从本页开始", systemImage: "text.line.first.and.arrowtriangle.forward")
                            .font(.subheadline)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                    }
                    .buttonStyle(.plain)
                    .glassPanel(in: Capsule(), interactive: true)
                    if speech.state != .idle {
                        Button {
                            speech.stop()
                        } label: {
                            Label("停止", systemImage: "stop.fill")
                                .font(.subheadline)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                        }
                        .buttonStyle(.plain)
                        .glassPanel(in: Capsule(), interactive: true)
                    }
                }

                VStack(spacing: 14) {
                    HStack {
                        Text("语速")
                        Slider(value: $speech.speed, in: 0.5...2.0, step: 0.1)
                        Text(String(format: "%.1fx", speech.speed))
                            .font(.callout.monospacedDigit())
                            .frame(width: 42, alignment: .trailing)
                    }
                    HStack {
                        Text("语音")
                        Spacer()
                        Picker("语音", selection: $speech.voiceID) {
                            Text("系统默认").tag("")
                            ForEach(ReadAloudController.chineseVoices, id: \.identifier) { voice in
                                Text(voiceName(voice)).tag(voice.identifier)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                    HStack {
                        Text("定时关闭")
                        Spacer()
                        Menu {
                            ForEach(sleepOptions.indices, id: \.self) { index in
                                Button(sleepOptions[index].0) { speech.setSleep(sleepOptions[index].1) }
                            }
                        } label: {
                            Text(sleepText)
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
                .padding(16)
                .glassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous))

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .navigationTitle("听书")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private var statusText: String {
        switch speech.state {
        case .idle: return "未开始"
        case .playing: return "正在朗读"
        case .paused: return "已暂停"
        }
    }

    private var sleepText: String {
        switch speech.sleepMode {
        case 0: return "关闭"
        case -1: return "读完本章"
        default:
            let minutes = speech.sleepRemaining / 60
            let seconds = speech.sleepRemaining % 60
            return String(format: "%d:%02d", minutes, seconds)
        }
    }

    private func voiceName(_ voice: AVSpeechSynthesisVoice) -> String {
        let region: String
        switch voice.language {
        case "zh-CN": region = "普通话"
        case "zh-TW": region = "台湾"
        case "zh-HK": region = "粤语"
        default: region = voice.language
        }
        let quality = voice.quality == .premium ? " · 高级" : (voice.quality == .enhanced ? " · 增强" : "")
        return "\(voice.name)（\(region)\(quality)）"
    }

    private func controlButton(_ icon: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size))
                .frame(width: 48, height: 48)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}
