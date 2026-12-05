import AVFoundation
import Foundation

/// 实时音高检测：自相关法，从麦克风输入里估基频。
///
/// 只显示用户自己的实时音高，不判分、不打分——没有参考旋律数据，判不了真分。
/// v2 参考数据管线（分离原唱 → 转录旋律 → 参考曲线）有了之后，判定与分数再接这里。
final class PitchTracker {
    /// 最近 10 秒的音高轨迹：(播放位置秒, 频率 Hz)。只在主线程读写。
    private(set) var history: [(time: TimeInterval, hz: Double)] = []
    /// 当前音高（Hz），没声或检测不到时为 nil。只在主线程读写。
    private(set) var currentHz: Double?

    /// 只有唱歌进行中才记轨迹；暂停/没开始时不记，免得轨迹在同一时间点堆起来。
    var isActive = false

    private let workQueue = DispatchQueue(label: "karaoke.pitchtracker")
    private var lastProcessDate = Date.distantPast
    /// 读歌的当前进度：@MainActor，因为进度是会话的状态。
    private var currentTimeProvider: (@MainActor () -> TimeInterval)?

    /// 轨迹保留多久（秒）。
    private let windowSeconds: TimeInterval = 10
    /// 轨迹最多保留多少点。
    private let maxPoints = 200

    func setCurrentTimeProvider(_ provider: @escaping @MainActor () -> TimeInterval) {
        currentTimeProvider = provider
    }

    /// 新的一遍开始时清掉上一遍的轨迹。
    func reset() {
        history = []
        currentHz = nil
    }

    /// 音频线程调用：只复制需要的采样，计算放后台队列，最多 10 Hz。
    func feed(buffer: AVAudioPCMBuffer) {
        let now = Date()
        guard now.timeIntervalSince(lastProcessDate) >= 0.1 else { return }
        lastProcessDate = now
        guard let channel = buffer.floatChannelData?[0] else { return }
        let count = min(2048, Int(buffer.frameLength))
        guard count >= 1024 else { return }
        var samples = [Float](repeating: 0, count: count)
        samples.withUnsafeMutableBufferPointer { dest in
            dest.baseAddress?.update(from: channel, count: count)
        }
        let sampleRate = buffer.format.sampleRate
        let active = isActive
        workQueue.async { [weak self] in
            let hz = Self.detectPitch(samples: samples, sampleRate: sampleRate)
            Task { @MainActor in
                guard let self else { return }
                self.currentHz = hz
                if active, let hz, let time = self.currentTimeProvider?() {
                    self.history.append((time: time, hz: hz))
                    let cutoff = time - self.windowSeconds
                    self.history.removeAll { $0.time < cutoff }
                    if self.history.count > self.maxPoints {
                        self.history.removeFirst(self.history.count - self.maxPoints)
                    }
                }
            }
        }
    }

    /// 自相关找基频。返回 nil 表示太安静或不是稳定的周期信号。
    static func detectPitch(samples: [Float], sampleRate: Double) -> Double? {
        let n = samples.count
        guard n >= 1024, sampleRate > 0 else { return nil }
        var mean: Float = 0
        for sample in samples { mean += sample }
        mean /= Float(n)
        var energy: Float = 0
        for i in 0..<n {
            let d = samples[i] - mean
            energy += d * d
        }
        // 太安静：没声。
        guard energy > 1e-4 else { return nil }
        // 80 Hz ~ 1000 Hz 对应的 lag 范围。
        let minLag = max(1, Int(sampleRate / 1000))
        let maxLag = min(n - 1, Int(sampleRate / 80))
        guard maxLag > minLag else { return nil }
        var bestLag = 0
        var bestCorr: Float = 0
        for lag in minLag...maxLag {
            var corr: Float = 0
            for i in 0..<(n - lag) {
                corr += (samples[i] - mean) * (samples[i + lag] - mean)
            }
            corr /= energy
            if corr > bestCorr {
                bestCorr = corr
                bestLag = lag
            }
        }
        // 周期性不够强：噪声或说话声，不报音高。
        guard bestCorr > 0.45, bestLag > 0 else { return nil }
        return sampleRate / Double(bestLag)
    }

    /// 频率换音名（A4 = 440 Hz），只作显示。
    static func noteName(for hz: Double) -> String {
        let midi = 69 + 12 * log2(hz / 440)
        let rounded = Int(round(midi))
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        let index = (rounded % 12 + 12) % 12
        let octave = rounded / 12 - 1
        return "\(names[index])\(octave)"
    }
}
