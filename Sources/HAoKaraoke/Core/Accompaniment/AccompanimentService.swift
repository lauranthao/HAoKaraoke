import Foundation

/// 伴奏搜索入口：只走网易。
/// 酷狗的 play/getdata 接口取不到可播地址（Phase 1 已证实），
/// 酷狗结果永远进不了唱歌页，搜出来也是死路，先不接；
/// 等哪天有能验通的取地址路子再加回来。
enum AccompanimentService {
    /// 搜伴奏：网易搜“歌名 伴奏”，结果标清来源、演唱者、版本名。
    static func search(song: String) async -> [AccompanimentTrack] {
        let query = song.contains("伴奏") ? song : song + " 伴奏"
        return (try? await NetEaseAccompaniment.search(query: query)) ?? []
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
