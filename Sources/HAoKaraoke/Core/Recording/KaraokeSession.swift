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
    private var mixFormat: AVAudioFormat?
    private var inputFormat: AVAudioFormat?
    private var scheduled = false
    private var timer: AnyCancellable?
    private var recordingStartDate: Date?
    private var resolved: ResolvedAccompaniment?

    private let mixSlot = WriterSlot()
    private let drySlot = WriterSlot()

    // MARK: - 准备

    /// 下伴奏、取歌词、建引擎。下载要花点时间，界面显示“正在加载伴奏”。
    func prepare(resolved: ResolvedAccompaniment) async {
        self.resolved = resolved
        state = .loading
        errorMessage = nil
        do {
            let localURL = try await downloadAccompaniment(from: resolved.url, trackID: resolved.track.id)
            let audioFile = try AVAudioFile(forReading: localURL)
            accompanimentFile = audioFile
            duration = Double(audioFile.length) / audioFile.processingFormat.sampleRate
            lyrics = await LyricsService.fetchLyrics(for: resolved.track)
            if lyrics == nil {
                lyricsMessage = "这首歌没有歌词"
            }
            try setupEngine(audioFormat: audioFile.processingFormat)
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
        let (tmpURL, _) = try await URLSession.shared.download(from: url)
        try? FileManager.default.removeItem(at: localURL)
        try FileManager.default.moveItem(at: tmpURL, to: localURL)
        return localURL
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
        guard let player = playerNode, let file = accompanimentFile else { return }
        if state == .playing {
            player.pause()
            state = .ready
            return
        }
        guard state == .ready else { return }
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

    // MARK: - 录唱

    /// 从头开始唱并录音。录音开始前先要麦克风权限。
    func startRecording() async {
        guard let player = playerNode,
              let file = accompanimentFile,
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
            currentTime = 0
            player.play()
            state = .recording
            startTimer()
        } catch {
            errorMessage = "录音开始失败：\(error.localizedDescription)"
        }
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
        guard let reverb = reverbNode else { return }
        switch reverb {
        case .none:
            reverb.bypass = true
        case .ktv:
            reverb.bypass = false
            reverb.loadFactoryPreset(.mediumRoom)
            reverb.wetDryMix = 40
        case .hall:
            reverb.bypass = false
            reverb.loadFactoryPreset(.largeHall)
            reverb.wetDryMix = 60
        case .theatre:
            reverb.bypass = false
            reverb.loadFactoryPreset(.cathedral)
            reverb.wetDryMix = 70
        }
    }

    private func applyPitch() {
        pitchNode?.pitch = Float(pitchSemitones * 100)
    }

    // MARK: - 杂项

    func teardown() {
        stopTimer()
        playerNode?.stop()
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        mixSlot.set(nil)
        drySlot.set(nil)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        engine = nil
        playerNode = nil
        pitchNode = nil
        reverbNode = nil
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
        timer = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            Task { @MainActor in
                self?.currentTime = self?.playerTime() ?? 0
            }
        }
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
    }

    private func playerTime() -> TimeInterval {
        guard let player = playerNode,
              let nodeTime = player.lastRenderTime,
              let playerTime = player.playerTime(forNodeTime: nodeTime) else { return 0 }
        return TimeInterval(playerTime.sampleTime) / playerTime.sampleRate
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
