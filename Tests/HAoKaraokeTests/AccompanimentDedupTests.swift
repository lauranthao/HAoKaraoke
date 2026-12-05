import XCTest
@testable import HAoKaraoke

final class AccompanimentDedupTests: XCTestCase {
    private func kugouTrack(hash: String, sqhash: String? = nil, singer: String) -> AccompanimentTrack {
        var hashes = ["hash": hash]
        if let sqhash = sqhash { hashes["sqhash"] = sqhash }
        return AccompanimentTrack(
            id: "kugou:\(hash)",
            source: .kugou,
            title: "稻香 (伴奏)",
            artist: singer,
            album: nil,
            coverURL: nil,
            remoteID: hash,
            albumID: nil,
            hashes: hashes
        )
    }

    func testSameHashUnderDifferentSingersDedupsToOne() {
        // 同一组 hash 挂在不同演唱者名下：去重要按 hash，不按歌名。
        let a = kugouTrack(hash: "abc123", sqhash: "sq999", singer: "周杰伦")
        let b = kugouTrack(hash: "abc123", sqhash: "sq999", singer: "网络歌手")
        XCTAssertEqual(KugouAccompaniment.dedup([a, b]).count, 1)
    }

    func testDifferentHashesStaySeparate() {
        let a = kugouTrack(hash: "abc123", singer: "周杰伦")
        let b = kugouTrack(hash: "def456", singer: "周杰伦")
        XCTAssertEqual(KugouAccompaniment.dedup([a, b]).count, 2)
    }
}
