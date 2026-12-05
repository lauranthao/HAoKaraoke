import Foundation

/// 酷狗伴奏：搜索的元数据已核实（sqhash 无损确实存在），
/// 但公开取地址接口在本机服务器上返回空地址，可播地址未核实。
/// v1 的做法：搜到元数据，有地址的才进结果；没地址的直接丢掉，不展示假条目。
enum KugouAccompaniment {
    /// 搜伴奏。query 里已经带“伴奏”两个字；结果再按名字里含“伴奏”过滤一次。
    static func search(query: String) async throws -> [AccompanimentTrack] {
        var components = URLComponents(string: "https://mobilecdn.kugou.com/api/v3/search/song")!
        components.queryItems = [
            URLQueryItem(name: "keyword", value: query),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "pagesize", value: "10"),
            URLQueryItem(name: "showtype", value: "1"),
        ]
        guard let url = components.url else { throw AccompanimentError.invalidResponse }
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let json = try? JSONSerialization.jsonObject(with: data, options: []),
              let dict = json as? [String: Any],
              let info = (dict["data"] as? [String: Any])?["info"] as? [[String: Any]] else {
            throw AccompanimentError.invalidResponse
        }
        var tracks: [AccompanimentTrack] = []
        for song in info {
            guard let name = song["songname"] as? String,
                  name.contains("伴奏"),
                  let hash = song["hash"] as? String, !hash.isEmpty else { continue }
            var hashes: [String: String] = ["hash": hash]
            if let h320 = song["320hash"] as? String, !h320.isEmpty { hashes["320hash"] = h320 }
            if let sq = song["sqhash"] as? String, !sq.isEmpty { hashes["sqhash"] = sq }
            let albumID = song["album_id"].map { "\($0)" }
            tracks.append(AccompanimentTrack(
                id: "kugou:\(hash)",
                source: .kugou,
                title: name,
                artist: (song["singername"] as? String) ?? "",
                album: nil,
                coverURL: nil,
                remoteID: hash,
                albumID: albumID,
                hashes: hashes
            ))
        }
        return dedup(tracks)
    }

    /// 按档位取地址。返回 nil 表示这一档拿不到地址。
    static func playableURL(track: AccompanimentTrack, tier: AudioTier) async throws -> (url: URL, br: Int, level: String, type: String)? {
        guard let hash = track.hashes[tier.kugouHashKey] ?? track.hashes["hash"],
              !hash.isEmpty else { return nil }
        var components = URLComponents(string: "https://wwwapi.kugou.com/yy/index.php")!
        var items = [
            URLQueryItem(name: "r", value: "play/getdata"),
            URLQueryItem(name: "hash", value: hash),
        ]
        if let albumID = track.albumID {
            items.append(URLQueryItem(name: "album_id", value: albumID))
        }
        components.queryItems = items
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let json = try? JSONSerialization.jsonObject(with: data, options: []),
              let dict = json as? [String: Any],
              (dict["status"] as? Int) == 1,
              let dataDict = dict["data"] as? [String: Any],
              let urlString = dataDict["play_url"] as? String,
              !urlString.isEmpty,
              let playURL = URL(string: urlString) else { return nil }
        let br = (dataDict["bitrate"] as? Int ?? 0) * 1000
        return (playURL, br, tier.rawValue, "")
    }

    /// 从高档往低档试，拿到能播的地址就停。全部档位都拿不到时返回 nil。
    static func resolveBestURL(track: AccompanimentTrack) async -> ResolvedAccompaniment? {
        for tier in AudioTier.tryOrder {
            do {
                if let result = try await playableURL(track: track, tier: tier) {
                    return ResolvedAccompaniment(
                        track: track,
                        url: result.url,
                        qualityLabel: QualityLabel.label(br: result.br, level: result.level, type: result.type),
                        requestedTier: tier
                    )
                }
            } catch {
                continue
            }
        }
        return nil
    }

    /// 同一组 hash 会挂在不同演唱者名下：去重要按 hash，不按歌名。
    static func dedup(_ tracks: [AccompanimentTrack]) -> [AccompanimentTrack] {
        var seen: Set<String> = []
        var result: [AccompanimentTrack] = []
        for track in tracks {
            let key = track.hashes["sqhash"] ?? track.hashes["320hash"] ?? track.hashes["hash"] ?? track.id
            if seen.contains(key) { continue }
            seen.insert(key)
            result.append(track)
        }
        return result
    }
}
