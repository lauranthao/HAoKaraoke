import XCTest
@testable import HAoKaraoke

/// 音高检测：自相关法对合成正弦波的检出。
final class PitchTrackerTests: XCTestCase {
    /// 440 Hz 正弦波（A4）应该检出约 440 Hz。
    func testDetectsSine440Hz() {
        let sampleRate = 44_100.0
        var samples: [Float] = []
        for i in 0..<2048 {
            samples.append(Float(sin(2 * Double.pi * 440 * Double(i) / sampleRate)))
        }
        let hz = PitchTracker.detectPitch(samples: samples, sampleRate: sampleRate)
        XCTAssertNotNil(hz)
        if let hz {
            XCTAssertEqual(hz, 440, accuracy: 15)
        }
    }

    /// 220 Hz 正弦波应该检出约 220 Hz。
    func testDetectsSine220Hz() {
        let sampleRate = 44_100.0
        var samples: [Float] = []
        for i in 0..<2048 {
            samples.append(Float(sin(2 * Double.pi * 220 * Double(i) / sampleRate)))
        }
        let hz = PitchTracker.detectPitch(samples: samples, sampleRate: sampleRate)
        XCTAssertNotNil(hz)
        if let hz {
            XCTAssertEqual(hz, 220, accuracy: 10)
        }
    }

    /// 全静音返回 nil，不报假音高。
    func testSilenceReturnsNil() {
        let samples = [Float](repeating: 0, count: 2048)
        XCTAssertNil(PitchTracker.detectPitch(samples: samples, sampleRate: 44_100))
    }

    /// 音名换算：440 Hz 是 A4。
    func testNoteName() {
        XCTAssertEqual(PitchTracker.noteName(for: 440), "A4")
        XCTAssertEqual(PitchTracker.noteName(for: 261.63), "C4")
    }
}
