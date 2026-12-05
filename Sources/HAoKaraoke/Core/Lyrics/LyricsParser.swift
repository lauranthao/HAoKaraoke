import Foundation

/// 一行歌词。words 为空表示只有行级时间戳。
struct LyricLine: Equatable {
    let startMs: Int
    let text: String
    let words: [LyricWord]
}

/// 一个逐字：从 startMs 开始唱 durationMs。
struct LyricWord: Equatable {
    let startMs: Int
    let durationMs: Int
    let text: String
}

/// 解析后的歌词：行级 LRC + 逐字 YRC 都能吃。
struct ParsedLyrics {
    let lines: [LyricLine]

    var isWordTimed: Bool {
        lines.contains { !$0.words.isEmpty }
    }

    /// 当前行：最后一个开始时间 <= 播放位置 + 0.2 秒提前量的行。
    func lineIndex(at timeMs: Int) -> Int? {
        let target = timeMs + 200
        var found: Int?
        for (index, line) in lines.enumerated() {
            if line.startMs <= target {
                found = index
            } else {
                break
            }
        }
        return found
    }

    /// 当前字：行内最后一个开始时间 <= 播放位置的字。
    func wordIndex(inLine lineIndex: Int, at timeMs: Int) -> Int? {
        guard lines.indices.contains(lineIndex) else { return nil }
        let words = lines[lineIndex].words
        var found: Int?
        for (index, word) in words.enumerated() {
            if word.startMs <= timeMs {
                found = index
            } else {
                break
            }
        }
        return found
    }
}

/// LRC 行级 + YRC 逐字解析（自己写的解析器，只复用思路）。
/// LRC：`[mm:ss.xx]歌词`；YRC：`[开始毫秒,持续毫秒](字开始,字持续,字)...`。
enum LyricsParser {
    static func parse(_ text: String) -> ParsedLyrics {
        var lines: [LyricLine] = []
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if let parsed = parseYRCLine(line) {
                lines.append(parsed)
            } else if let parsed = parseLRCLine(line) {
                lines.append(parsed)
            }
        }
        lines.sort { $0.startMs < $1.startMs }
        return ParsedLyrics(lines: lines)
    }

    private static func parseLRCLine(_ line: String) -> LyricLine? {
        // [mm:ss.xx] 或 [mm:ss.xxx]，只取第一个时间戳。
        guard line.hasPrefix("["),
              let close = line.firstIndex(of: "]") else { return nil }
        let tag = String(line[line.index(after: line.startIndex)..<close])
        let parts = tag.split(separator: ":")
        guard parts.count == 2,
              let minutes = Int(parts[0]),
              let secondsText = parts[1].split(separator: ".").first,
              let seconds = Int(secondsText) else { return nil }
        let fractionText = parts[1].split(separator: ".").dropFirst().first.map(String.init) ?? "0"
        let fraction = Double("0." + fractionText) ?? 0
        let startMs = Int((Double(minutes * 60 + seconds) + fraction) * 1000)
        let text = String(line[line.index(after: close)...]).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return LyricLine(startMs: startMs, text: text, words: [])
    }

    private static func parseYRCLine(_ line: String) -> LyricLine? {
        // [开始毫秒,持续毫秒](字开始,字持续,字)(字开始,字持续,字)...
        guard line.hasPrefix("["),
              let close = line.firstIndex(of: "]") else { return nil }
        let header = String(line[line.index(after: line.startIndex)..<close])
        let headerParts = header.split(separator: ",")
        guard headerParts.count == 2,
              let startMs = Int(headerParts[0]) else { return nil }
        let rest = String(line[line.index(after: close)...])
        guard rest.contains("(") else { return nil }
        var words: [LyricWord] = []
        var text = ""
        var cursor = rest.startIndex
        while let open = rest[cursor...].firstIndex(of: "("),
              let shut = rest[open...].firstIndex(of: ")") {
            let tuple = String(rest[rest.index(after: open)..<shut])
            let fields = tuple.split(separator: ",", maxSplits: 2)
            if fields.count == 3,
               let wordStart = Int(fields[0]),
               let wordDuration = Int(fields[1]) {
                let wordText = String(fields[2])
                words.append(LyricWord(startMs: wordStart, durationMs: wordDuration, text: wordText))
                text += wordText
            }
            cursor = rest.index(after: shut)
            if cursor >= rest.endIndex { break }
        }
        guard !words.isEmpty else { return nil }
        return LyricLine(startMs: startMs, text: text, words: words)
    }
}
