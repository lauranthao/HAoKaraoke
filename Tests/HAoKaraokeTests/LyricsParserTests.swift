import XCTest
@testable import HAoKaraoke

final class LyricsParserTests: XCTestCase {
    func testParseLRC() {
        let lrc = """
        [ti:稻香]
        [00:01.00]对这个世界如果你有太多的抱怨
        [00:05.50]跌倒了就不敢继续往前走
        [00:10.123]为什么人要这么的脆弱堕落
        """
        let parsed = LyricsParser.parse(lrc)
        XCTAssertEqual(parsed.lines.count, 3)
        XCTAssertEqual(parsed.lines[0].startMs, 1000)
        XCTAssertEqual(parsed.lines[0].text, "对这个世界如果你有太多的抱怨")
        XCTAssertEqual(parsed.lines[1].startMs, 5500)
        XCTAssertEqual(parsed.lines[2].startMs, 10123)
        XCTAssertFalse(parsed.isWordTimed)
    }

    func testParseYRC() {
        let yrc = "[1000,4000](0,500,对)(500,500,这)(1000,500,个)(1500,500,世)(2000,500,界)"
        let parsed = LyricsParser.parse(yrc)
        XCTAssertEqual(parsed.lines.count, 1)
        XCTAssertEqual(parsed.lines[0].startMs, 1000)
        XCTAssertEqual(parsed.lines[0].text, "对这个世界")
        XCTAssertEqual(parsed.lines[0].words.count, 5)
        XCTAssertEqual(parsed.lines[0].words[1].startMs, 500)
        XCTAssertTrue(parsed.isWordTimed)
    }

    func testLineIndexFollowsPlaybackWithLookahead() {
        let lrc = """
        [00:01.00]第一行
        [00:05.00]第二行
        [00:09.00]第三行
        """
        let parsed = LyricsParser.parse(lrc)
        XCTAssertNil(parsed.lineIndex(at: 0))
        XCTAssertEqual(parsed.lineIndex(at: 800), 0) // 0.2 秒提前量
        XCTAssertEqual(parsed.lineIndex(at: 1000), 0)
        XCTAssertEqual(parsed.lineIndex(at: 4800), 1)
        XCTAssertEqual(parsed.lineIndex(at: 20000), 2)
    }

    func testEmptyAndMetadataLinesAreIgnored() {
        let lrc = """
        [ti:歌名]
        [ar:歌手]
        [00:02.00]只有这一行

        """
        let parsed = LyricsParser.parse(lrc)
        XCTAssertEqual(parsed.lines.count, 1)
        XCTAssertEqual(parsed.lines[0].text, "只有这一行")
    }
}
