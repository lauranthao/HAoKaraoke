import XCTest
@testable import HAoKaraoke

final class TierLabelTests: XCTestCase {
    func testLabelComesFromReturnedBitrateNotRequestedTier() {
        // 要无损，服务器给 320k：标 320k，绝不标无损。
        XCTAssertEqual(QualityLabel.label(br: 320_000, level: "exhigh", type: "mp3"), "320k MP3")
        XCTAssertEqual(QualityLabel.label(br: 320_000, level: "lossless", type: "mp3"), "320k MP3")
    }

    func testLosslessLabelNeedsRealBitrate() {
        XCTAssertEqual(QualityLabel.label(br: 999_000, level: "lossless", type: "flac"), "无损 FLAC")
        XCTAssertEqual(QualityLabel.label(br: 1_411_000, level: "hires", type: "flac"), "无损 FLAC")
    }

    func testLowerTiers() {
        XCTAssertEqual(QualityLabel.label(br: 192_000, level: "higher", type: "mp3"), "192k MP3")
        XCTAssertEqual(QualityLabel.label(br: 128_000, level: "standard", type: "mp3"), "128k MP3")
    }

    func testMissingBitrateFallsBackToReturnedLevel() {
        XCTAssertEqual(QualityLabel.label(br: nil, level: "exhigh", type: "mp3"), "320k MP3")
        XCTAssertEqual(QualityLabel.label(br: 0, level: "standard", type: nil), "128k")
    }

    func testTierTryOrderIsTopDown() {
        XCTAssertEqual(AudioTier.tryOrder, [.hires, .lossless, .exhigh, .higher, .standard])
    }
}
