import Foundation

/// 取歌词：先取伴奏曲目自己的歌词，没有就按歌名回落到原唱歌词。
/// 还没有就返回 nil，界面明说“这首歌没有歌词”，不转圈。
enum LyricsService {
    static func fetchLyrics(for track: AccompanimentTrack) async -> ParsedLyrics? {
        // 1. 伴奏曲目自己的歌词（网易）。
        if track.source == .netease, let id = Int(track.remoteID),
           let pair = try? await NetEaseAccompaniment.lyrics(trackID: id),
           let parsed = parsePair(pair) {
            return parsed
        }
        // 2. 回落：按歌名搜原唱（去掉“伴奏”），取第一首的歌词。
        let name = track.title
            .replacingOccurrences(of: "(伴奏)", with: "")
            .replacingOccurrences(of: "（伴奏）", with: "")
            .replacingOccurrences(of: "伴奏", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        guard let originals = try? await NetEaseAccompaniment.search(query: name, accompanimentOnly: false),
              let first = originals.first,
              let id = Int(first.remoteID),
              let pair = try? await NetEaseAccompaniment.lyrics(trackID: id) else { return nil }
        return parsePair(pair)
    }

    /// 逐字优先：yrc 有就用 yrc，没有再用 lrc。
    private static func parsePair(_ pair: (lrc: String, yrc: String)) -> ParsedLyrics? {
        if !pair.yrc.isEmpty {
            let parsed = LyricsParser.parse(pair.yrc)
            if !parsed.lines.isEmpty { return parsed }
        }
        if !pair.lrc.isEmpty {
            let parsed = LyricsParser.parse(pair.lrc)
            if !parsed.lines.isEmpty { return parsed }
        }
        return nil
    }
}
