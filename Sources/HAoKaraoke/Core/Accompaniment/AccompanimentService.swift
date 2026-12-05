import Foundation

/// 伴奏搜索入口：网易 + 酷狗并行搜“歌名 伴奏”。
/// QQ 在本机服务器上被挡，v1 不接，接入后单独再验。
enum AccompanimentService {
    /// 搜伴奏：两个平台并行，各自去重；结果标清来源、演唱者、版本名。
    /// 一个平台挂了不影响另一个。
    static func search(song: String) async -> [AccompanimentTrack] {
        let query = song.contains("伴奏") ? song : song + " 伴奏"
        async let netease = try? NetEaseAccompaniment.search(query: query)
        async let kugou = try? KugouAccompaniment.search(query: query)
        let neteaseTracks = await netease ?? []
        let kugouTracks = await kugou ?? []
        return neteaseTracks + kugouTracks
    }

    /// 给一条伴奏取能播的地址：按来源走对应的档位逻辑。
    /// 全部档位都拿不到时返回 nil，调用方要明说哪一级失败。
    static func resolve(track: AccompanimentTrack) async -> ResolvedAccompaniment? {
        switch track.source {
        case .netease:
            return await NetEaseAccompaniment.resolveBestURL(track: track)
        case .kugou:
            return await KugouAccompaniment.resolveBestURL(track: track)
        }
    }
}
