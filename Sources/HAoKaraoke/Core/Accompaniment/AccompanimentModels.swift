import Foundation

/// 伴奏档位：只表示“想要”的档位。实际播的是哪一档，以服务器返回的为准。
enum AudioTier: String, CaseIterable {
    case standard
    case higher
    case exhigh
    case lossless
    case hires

    /// 从高往低试的顺序。
    static let tryOrder: [AudioTier] = [.hires, .lossless, .exhigh, .higher, .standard]

    /// 发给网易的 level 参数。
    var neteaseLevel: String { rawValue }

    /// 酷狗取地址用的 hash 字段。
    var kugouHashKey: String {
        switch self {
        case .lossless, .hires: return "sqhash"
        case .exhigh: return "320hash"
        case .standard, .higher: return "hash"
        }
    }
}

/// 榜单：名字 + 网易歌单 id。id 现场从 /api/toplist 按名字发现，不写死——网易改过 id。
struct Chart: Identifiable, Equatable {
    let id: Int
    let name: String
}

/// 伴奏曲目：一条可唱的伴奏。来源、演唱者、版本名都要标清。
struct AccompanimentTrack: Identifiable, Equatable {
    enum Source: String {
        case netease
        case kugou
    }

    let id: String
    let source: Source
    let title: String
    let artist: String
    let album: String?
    /// 专辑封面实图（网易 al.picUrl）：有就显示实图，没有才用渐变占位。
    let coverURL: URL?
    /// 网易曲目 id / 酷狗 hash，取地址时用。
    let remoteID: String
    /// 酷狗：专辑 id，取地址时用。
    let albumID: String?
    /// 酷狗：各档位 hash。
    let hashes: [String: String]

    static func == (lhs: AccompanimentTrack, rhs: AccompanimentTrack) -> Bool {
        lhs.id == rhs.id
    }
}

/// 已解析出可播地址的伴奏。qualityLabel 是按服务器返回算出来的诚实档位。
struct ResolvedAccompaniment {
    let track: AccompanimentTrack
    let url: URL
    let qualityLabel: String
    let requestedTier: AudioTier
}

/// 按服务器返回算诚实档位，绝不按“想要”的档位标。
enum QualityLabel {
    static func label(br: Int?, level: String?, type: String?) -> String {
        let format = (type ?? "").uppercased()
        let formatSuffix = format.isEmpty ? "" : " \(format)"
        if let br, br > 0 {
            if br >= 900_000 { return "无损\(formatSuffix)" }
            if br >= 300_000 { return "320k\(formatSuffix)" }
            if br >= 180_000 { return "192k\(formatSuffix)" }
            return "\(br / 1000)k\(formatSuffix)"
        }
        switch level {
        case "lossless", "hires": return "无损\(formatSuffix)"
        case "exhigh": return "320k\(formatSuffix)"
        case "higher": return "192k\(formatSuffix)"
        case "standard": return "128k\(formatSuffix)"
        default: return "标准\(formatSuffix)"
        }
    }
}

enum AccompanimentError: Error, LocalizedError {
    case noResults
    case noPlayableURL(trackTitle: String)
    case network(Error)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .noResults:
            return "没有搜到这首歌的伴奏"
        case .noPlayableURL(let trackTitle):
            return "“\(trackTitle)”没有拿到可播的伴奏地址"
        case .network(let error):
            return error.localizedDescription
        case .invalidResponse:
            return "服务器返回的内容看不懂"
        }
    }
}
