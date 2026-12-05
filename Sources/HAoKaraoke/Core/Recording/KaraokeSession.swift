import AVFoundation
import Combine
import Foundation

/// 混响预设。
enum ReverbPreset: String, CaseIterable, Identifiable {
    case none
    case ktv
    case hall
    case theatre

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return "无"
        case .ktv: return "KTV"
        case .hall: return "大厅"
        case .theatre: return "剧场"
        }
    }
}

/// 唱歌会话：伴奏播放 + 录唱混音，都在本机完成。
///
/// 信号链：伴奏 playerNode → 变调 → 主混音（能听见）+ 录音混音；
/// 人声 inputNode → 混响 → 录音混音；录音混音 → sink 节点写混音文件。
/// 人声不进主混音，所以默认不返听、不啸叫，戴耳机唱最好。
/// 干声另外从 inputNode 的 tap 单独存一份，方便以后重混。
@MainActor
final class KaraokeSession: ObservableObject {
    enum State {
        case idle
        case loading
        case ready
        case playing
        case recording
        case finished
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var lyrics: ParsedLyrics?
    @Published private(set) var lyricsMessage: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var savedRecording: Recording?
    /// 实时音高（Hz）：只显示用户自己的音高，不判分。
    @Published private(set) var livePitchHz: Double?
    /// 最近 10 秒的音高轨迹：(播放位置秒, 频率 Hz)。
    @Published private(set) var pitchHistory: [(time: TimeInterval, hz: Double)] = []
    /// 是否正在播原唱（false = 伴奏）。原唱是同一首歌的原唱版，按当前进度切过去。
    @Published private(set) var isOriginalVocal = false
    @Published private(set) var originalLoading = false
    @Published private(set) var originalError: String?
    @Published var volume: Double = 1.0 {
        didSet { playerNode?.volume = Float(volume) }
    }
    @Published var reverb: ReverbPreset = .none {
        didSet { applyReverb() }
    }
    @Published var pitchSemitones: Int = 0 {
        didSet { applyPitch() }
    }

    var currentLineIndex: Int? {
        lyrics?.lineIndex(at: Int(currentTime * 1000))
    }

    private var engine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var pitchNode: AVAudioUnitTimePitch?
    private var reverbNode: AVAudioUnitReverb?
    private var accompanimentFile: AVAudioFile?
    /// 原唱文件（懒加载，点“原唱”时才取）；nil 表示还没取到。
    private var originalFile: AVAudioFile?
    /// 当前在播的文件：伴奏或原唱。切歌/切原唱时一起换。
    private var playingFile: AVAudioFile?
    private var mixFormat: AVAudioFormat?
    private var inputFormat: AVAudioFormat?
    private var scheduled = false
    private var timer: AnyCancellable?
    private var recordingStartDate: Date?
    private var resolved: ResolvedAccompaniment?
    /// 播放计时用 wall-clock：伴奏/原唱切换时节点时间线会变，wall-clock 不受影响。
    private var playStartDate: Date?
    private var playStartOffset: TimeInterval = 0

    private let pitchTracker = PitchTracker()
    private let mixSlot = WriterSlot()
    private let drySlot = WriterSlot()

    // MARK: - 准备

    /// 下伴奏、取歌词、建引擎。下载要花点时间，界面显示“正在加载伴奏”。
    func prepare(resolved: ResolvedAccompaniment) async {
        self.resolved = resolved
        state = .loading
        errorMessage = nil
        isOriginalVocal = false
        originalFile = nil
        originalError = nil
        pitchTracker.reset()
        pitchHistory = []
        livePitchHz = nil
        do {
            let localURL = try await downloadAccompaniment(from: resolved.url, trackID: resolved.track.id)
            let audioFile = try AVAudioFile(forReading: localURL)
            accompanimentFile = audioFile
            playingFile = audioFile
            duration = Double(audioFile.length) / audioFile.processingFormat.sampleRate
            lyrics = await LyricsService.fetchLyrics(for: resolved.track)
            if lyrics == nil {
                lyricsMessage = "这首歌没有歌词"
            }
            tearDownEngine()
            try setupEngine(audioFormat: audioFile.processingFormat)
            pitchTracker.setCurrentTimeProvider { [weak self] in self?.currentTime ?? 0 }
            state = .ready
        } catch {
            state = .idle
            errorMessage = "伴奏加载失败：\(error.localizedDescription)"
        }
    }

    private func downloadAccompaniment(from url: URL, trackID: String) async throws -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let fileName = "accompaniment-\(trackID.replacingOccurrences(of: ":", with: "-")).m4a"
        let localURL = caches.appendingPathComponent(fileName)
        if FileManager.default.fileExists(atPath: localURL.path) {
            return localURL
        }
        // 音频文件下载也会被服务器中途断开（和 EAPI 一样的毛病），重试 3 次。
        // 没重试时约两成的歌第一次下不到，表现就是“有些歌唱不了”。
        var lastError: Error?
        for attempt in 0..<3 {
            do {
                let (tmpURL, _) = try await URLSession.shared.download(from: url)
                try? FileManager.default.removeItem(at: localURL)
                try FileManager.default.moveItem(at: tmpURL, to: localURL)
                return localURL
            } catch {
                lastError = error
                if attempt < 2 {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
            }
        }
        throw lastError ?? URLError(.unknown)
    }

    private func setupEngine(audioFormat: AVAudioFormat) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth, .allowBluetoothA2DP])
        try session.setActive(true)

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let pitch = AVAudioUnitTimePitch()
        let reverb = AVAudioUnitReverb()
        let recordMixer = AVAudioMixerNode()
        let inputFormat = engine.inputNode.outputFormat(forBus: 0)
        self.inputFormat = inputFormat
        let mixFormat = recordMixer.outputFormat(forBus: 0)
        self.mixFormat = mixFormat

        let sink = AVAudioSinkNode { [weak self] _, _, bufferList in
            guard let self = self else { return 0 }
            guard let format = self.mixFormat,
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: bufferList) else { return 0 }
            self.mixSlot.write(buffer)
            return 0
        }

        engine.attach(player)
        engine.attach(pitch)
        engine.attach(reverb)
        engine.attach(recordMixer)
        engine.attach(sink)
        engine.connect(player, to: pitch, format: audioFormat)
        engine.connect(pitch, to: engine.mainMixerNode, format: audioFormat)
        engine.connect(pitch, to: recordMixer, format: audioFormat)
        engine.connect(engine.inputNode, to: reverb, format: inputFormat)
        engine.connect(reverb, to: recordMixer, format: inputFormat)
        engine.connect(recordMixer, to: sink, format: mixFormat)

        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { [weak self] buffer, _ in
            self?.drySlot.write(buffer)
            self?.pitchTracker.feed(buffer: buffer)
        }

        engine.prepare()
        try engine.start()

        self.engine = engine
        self.playerNode = player
        self.pitchNode = pitch
        self.reverbNode = reverb
        applyReverb()
        applyPitch()
    }

    // MARK: - 播放

    func togglePlay() {
        guard let player = playerNode, let file = playingFile else { return }
        if state == .playing {
            player.pause()
            state = .ready
            stopTimer()
            return
        }
        guard state == .ready else { return }
        if let engine, !engine.isRunning {
            do {
                try engine.start()
            } catch {
                errorMessage = "播放启动失败：\(error.localizedDescription)"
                return
            }
        }
        if !scheduled {
            player.scheduleFile(file, at: nil) { [weak self] in
                Task { @MainActor in self?.songDidFinish() }
            }
            scheduled = true
        }
        player.play()
        state = .playing
        startTimer()
    }

    private func songDidFinish() {
        stopTimer()
        if state == .recording {
            stopRecording()
            return
        }
        if state == .playing {
            state = .ready
            currentTime = 0
            scheduled = false
        }
    }

    // MARK: - 原唱 / 伴唱切换

    /// 原唱和伴奏来回切：按当前进度切，歌词位置不动。
    /// 原唱第一次点时才去取地址（要多下一份原唱音频），拿不到就明说、不切。
    func toggleOriginalVocal() async {
        guard state == .playing || state == .recording || state == .ready else { return }
        if isOriginalVocal {
            switchToFile(accompanimentFile, original: false)
            return
        }
        if originalFile == nil {
            originalLoading = true
            originalError = nil
            var fetchedURL: URL?
            if let track = resolved?.track {
                fetchedURL = await NetEaseAccompaniment.resolveOriginalURL(title: track.title, artist: track.artist)
            }
            if let url = fetchedURL, let track = resolved?.track {
                do {
                    let localURL = try await downloadAccompaniment(from: url, trackID: track.id + "-orig")
                    originalFile = try AVAudioFile(forReading: localURL)
                } catch {
                    originalLoading = false
                    originalError = "这首歌拿不到原唱，先唱伴奏"
                    return
                }
            } else {
                originalLoading = false
                originalError = "这首歌拿不到原唱，先唱伴奏"
                return
            }
            originalLoading = false
        }
        switchToFile(originalFile, original: true)
    }

    /// 切到另一份音频的同一进度。原唱和伴奏是不同版本，长度可能差一点，
    /// 进度按伴奏的总时长显示，播完以实际那份音频的结尾为准。
    private func switchToFile(_ file: AVAudioFile?, original: Bool) {
        guard let player = playerNode, let file else { return }
        let now = currentTime
        player.stop()
        player.reset()
        scheduled = false
        let startFrame = AVAudioFramePosition(now * file.processingFormat.sampleRate)
        let remaining = AVAudioFrameCount(max(0, Int64(file.length) - startFrame))
        guard remaining > 0 else {
            songDidFinish()
            return
        }
        player.scheduleSegment(file, startingFrame: startFrame, frameCount: remaining, at: nil) { [weak self] in
            Task { @MainActor in self?.songDidFinish() }
        }
        scheduled = true
        playingFile = file
        isOriginalVocal = original
        // 换了音源，计时从当前点续上（wall-clock，不依赖节点时间线）。
        playStartOffset = now
        playStartDate = Date()
        if state == .playing || state == .recording {
            player.play()
        }
    }

    // MARK: - 录唱

    /// 从头开始唱并录音。录音开始前先要麦克风权限。
    func startRecording() async {
        guard let player = playerNode,
              let file = playingFile,
              let resolved = resolved,
              state == .ready || state == .playing else { return }
        let granted = await requestRecordPermission()
        guard granted else {
            errorMessage = "没有麦克风权限，去系统设置里打开才能录唱"
            return
        }
        guard let mixFormat = mixFormat, let inputFormat = inputFormat else { return }
        do {
            let store = RecordingsStore.shared
            try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
            let recordingID = UUID()
            let mixURL = store.directory.appendingPathComponent("\(recordingID.uuidString).m4a")
            let dryURL = store.directory.appendingPathComponent("\(recordingID.uuidString)-dry.m4a")
            let mixFile = try AVAudioFile(forWriting: mixURL, settings: aacSettings(format: mixFormat))
            let dryFile = try AVAudioFile(forWriting: dryURL, settings: aacSettings(format: inputFormat))
            mixSlot.set(FileWriter(file: mixFile))
            drySlot.set(FileWriter(file: dryFile))
            self.recordingID = recordingID
            self.mixURL = mixURL
            self.dryURL = dryURL

            player.stop()
            player.reset()
            scheduled = false
            player.scheduleFile(file, at: nil) { [weak self] in
                Task { @MainActor in self?.songDidFinish() }
            }
            scheduled = true
            recordingStartDate = Date()
            stopTimer()
            currentTime = 0
            pitchTracker.reset()
            pitchHistory = []
            livePitchHz = nil
            player.play()
            state = .recording
            startTimer()
        } catch {
            errorMessage = "录音开始失败：\(error.localizedDescription)"
        }
    }

    /// 重录：丢掉正在录的这一遍（文件还没进作品库，直接删），从头再唱。
    func restartRecording() async {
        guard state == .recording else {
            await startRecording()
            return
        }
        playerNode?.stop()
        playerNode?.reset()
        scheduled = false
        stopTimer()
        mixSlot.flush()
        drySlot.flush()
        mixSlot.set(nil)
        drySlot.set(nil)
        if let mixURL { try? FileManager.default.removeItem(at: mixURL) }
        if let dryURL { try? FileManager.default.removeItem(at: dryURL) }
        recordingID = nil
        mixURL = nil
        dryURL = nil
        recordingStartDate = nil
        currentTime = 0
        state = .ready
        await startRecording()
    }

    func stopRecording() {
        guard state == .recording,
              let resolved = resolved,
              let recordingID = recordingID,
              let mixURL = mixURL,
              let dryURL = dryURL,
              let startDate = recordingStartDate else { return }
        playerNode?.stop()
        playerNode?.reset()
        scheduled = false
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        mixSlot.flush()
        drySlot.flush()
        mixSlot.set(nil)
        drySlot.set(nil)
        stopTimer()
        let durationSeconds = Date().timeIntervalSince(startDate)
        let recording = Recording(
            id: recordingID,
            title: resolved.track.title,
            artist: resolved.track.artist,
            qualityLabel: resolved.qualityLabel,
            fileName: mixURL.lastPathComponent,
            dryFileName: dryURL.lastPathComponent,
            date: Date(),
            durationSeconds: durationSeconds
        )
        RecordingsStore.shared.add(recording)
        savedRecording = recording
        state = .finished
        currentTime = 0
    }

    private var recordingID: UUID?
    private var mixURL: URL?
    private var dryURL: URL?

    // MARK: - 效果

    private func applyReverb() {
        guard let node = reverbNode else { return }
        switch reverb {
        case .none:
            node.bypass = true
        case .ktv:
            node.bypass = false
            node.loadFactoryPreset(.mediumRoom)
            node.wetDryMix = 40
        case .hall:
            node.bypass = false
            node.loadFactoryPreset(.largeHall)
            node.wetDryMix = 60
        case .theatre:
            node.bypass = false
            node.loadFactoryPreset(.cathedral)
            node.wetDryMix = 70
        }
    }

    private func applyPitch() {
        pitchNode?.pitch = Float(pitchSemitones * 100)
    }

    // MARK: - 杂项

    /// 停掉当前引擎（再唱一次/重进唱歌页时先拆旧引擎再建新的，
    /// 不然两个引擎两个麦克风 tap 同时跑）。
    private func tearDownEngine() {
        stopTimer()
        playerNode?.stop()
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        mixSlot.set(nil)
        drySlot.set(nil)
        pitchTracker.isActive = false
        engine = nil
        playerNode = nil
        pitchNode = nil
        reverbNode = nil
    }

    func teardown() {
        tearDownEngine()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func requestRecordPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    private func startTimer() {
        if timer != nil { return }
        playStartOffset = currentTime
        playStartDate = Date()
        pitchTracker.isActive = true
        timer = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
        playStartDate = nil
        pitchTracker.isActive = false
    }

    /// 0.1 秒一跳：wall-clock 推进度（切原唱/暂停都不受节点时间线影响），顺带抄一份音高。
    private func tick() {
        if let start = playStartDate {
            currentTime = min(playStartOffset + Date().timeIntervalSince(start), duration)
        }
        livePitchHz = pitchTracker.currentHz
        pitchHistory = pitchTracker.history
    }

    private func aacSettings(format: AVAudioFormat) -> [String: Any] {
        [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: Int(format.channelCount),
            AVEncoderBitRateKey: 256_000,
        ]
    }
}

// MARK: - 录音写文件

/// 音频线程来的 buffer 只能在回调里用：先复制一份，再排队写文件。
private final class FileWriter {
    private let file: AVAudioFile
    private let queue = DispatchQueue(label: "karaoke.filewriter")

    init(file: AVAudioFile) {
        self.file = file
    }

    func write(_ buffer: AVAudioPCMBuffer) {
        guard let copy = FileWriter.copy(buffer) else { return }
        queue.async { [weak self] in
            try? self?.file.write(from: copy)
        }
    }

    /// 等排队的写操作全部落盘（停录音时调用）。
    func flush() {
        queue.sync {}
    }

    private static func copy(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let channels = buffer.floatChannelData,
              let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else { return nil }
        let bytes = Int(buffer.frameLength) * MemoryLayout<Float>.size
        for channel in 0..<Int(buffer.format.channelCount) {
            memcpy(copy.floatChannelData![channel], channels[channel], bytes)
        }
        copy.frameLength = buffer.frameLength
        return copy
    }
}

/// 主线程和音频线程共用的写文件槽。
private final class WriterSlot {
    private let lock = NSLock()
    private var writer: FileWriter?

    func set(_ writer: FileWriter?) {
        lock.withLock { self.writer = writer }
    }

    func write(_ buffer: AVAudioPCMBuffer) {
        let current = lock.withLock { writer }
        current?.write(buffer)
    }

    func flush() {
        let current = lock.withLock { writer }
        current?.flush()
    }
}
