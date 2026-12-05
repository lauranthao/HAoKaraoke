import Foundation

/// 网易伴奏：EAPI 搜“歌名 伴奏” + 取地址（Phase 1 全链路验通）。
/// 实测天花板是 320k MP3：要 lossless/hires 服务器悄悄降档给 320k，
/// 所以档位一律按返回的 level/br 标，绝不按要的档位标。
enum NetEaseAccompaniment {
    private static let host = "interface.music.163.com"
    private static let deviceIDKey = "karaoke.netease.deviceId"

    /// 搜歌。query 里已经带“伴奏”两个字；accompanimentOnly 为真时结果再按伴奏版本名过滤一次。
    /// 歌词回落原唱时用 accompanimentOnly: false。
    static func search(query: String, accompanimentOnly: Bool = true) async throws -> [AccompanimentTrack] {
        let payload: [String: Any] = [
            "s": query,
            "type": 1,
            "limit": 10,
            "offset": 0,
            "total": true,
        ]
        let dict = try await post(path: "/cloudsearch/pc", payload: payload)
        guard (dict["code"] as? Int) == 200 else { throw AccompanimentError.invalidResponse }
        let songs = (dict["result"] as? [String: Any])?["songs"] as? [[String: Any]] ?? []
        var tracks: [AccompanimentTrack] = []
        for song in songs {
            guard let id = song["id"] as? Int,
                  let name = song["name"] as? String,
                  !accompanimentOnly || isAccompanimentName(name) else { continue }
            let artists = (song["ar"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
            let albumDict = song["al"] as? [String: Any]
            let album = albumDict?["name"] as? String
            let coverURL = (albumDict?["picUrl"] as? String).flatMap(URL.init(string:))
            tracks.append(AccompanimentTrack(
                id: "netease:\(id)",
                source: .netease,
                title: name,
                artist: artists.joined(separator: " / "),
                album: album,
                coverURL: coverURL,
                remoteID: "\(id)",
                albumID: nil,
                hashes: [:]
            ))
        }
        return dedup(tracks)
    }

    /// 伴奏版本名：除了“伴奏”，KTV 版、纯音乐、Instrumental 也是能唱的伴奏，
    /// 只认“伴奏”两个字会漏掉不少歌。
    private static func isAccompanimentName(_ name: String) -> Bool {
        if name.contains("伴奏") || name.contains("KTV") || name.contains("纯音乐") { return true }
        let lower = name.lowercased()
        return lower.contains("instrumental") || lower.contains("(inst") || lower.contains("inst.")
    }

    /// 按 id 去重（第一条为准）：搜索/榜单里同一首歌出现两次时，
    /// SwiftUI ForEach 会因重复 id 闪退，去重是防闪退的底线。
    private static func dedup(_ tracks: [AccompanimentTrack]) -> [AccompanimentTrack] {
        var seen = Set<String>()
        return tracks.filter { seen.insert($0.id).inserted }
    }

    /// 取歌词：行级 lrc + 逐字 yrc。任一为空字符串都算没有。
    /// 端口未在 Phase 1 实测过，v1 按 EAPI 通用格式走，真机上以实际返回为准。
    static func lyrics(trackID: Int) async throws -> (lrc: String, yrc: String)? {
        let payload: [String: Any] = ["id": trackID, "lv": -1, "kv": -1, "tv": -1]
        let dict = try await post(path: "/song/lyric", payload: payload)
        guard (dict["code"] as? Int) == 200 else { return nil }
        let lrc = (dict["lrc"] as? [String: Any])?["lyric"] as? String ?? ""
        let yrc = (dict["yrc"] as? [String: Any])?["lyric"] as? String ?? ""
        guard !lrc.isEmpty || !yrc.isEmpty else { return nil }
        return (lrc, yrc)
    }

    /// 按档位取地址。返回 nil 表示这一档拿不到地址（404 或空地址）。
    static func playableURL(trackID: Int, tier: AudioTier) async throws -> (url: URL, br: Int, level: String, type: String)? {
        let payload: [String: Any] = [
            "ids": "[\(trackID)]",
            "level": tier.neteaseLevel,
            "encodeType": "flac",
        ]
        let dict = try await post(path: "/song/enhance/player/url/v1", payload: payload)
        guard (dict["code"] as? Int) == 200 else { return nil }
        let items = dict["data"] as? [[String: Any]] ?? []
        guard let item = items.first,
              (item["code"] as? Int) == 200,
              let urlString = item["url"] as? String,
              !urlString.isEmpty,
              let url = URL(string: urlString) else { return nil }
        let br = item["br"] as? Int ?? 0
        let level = item["level"] as? String ?? tier.neteaseLevel
        let type = item["type"] as? String ?? ""
        return (url, br, level, type)
    }

    /// 榜单：先拉 /api/toplist 按名字找榜（id 现场发现，不写死），
    /// 找不到或拉不到时用已知的 id 兜底。
    static func charts() async -> [Chart] {
        do {
            let dict = try await post(path: "/toplist", payload: [:])
            guard (dict["code"] as? Int) == 200 else { return fallbackCharts }
            let list = dict["list"] as? [[String: Any]] ?? []
            let wanted = ["飙升榜", "热歌榜", "新歌榜"]
            var found: [Chart] = []
            for name in wanted {
                if let item = list.first(where: { ($0["name"] as? String) == name }),
                   let id = item["id"] as? Int {
                    found.append(Chart(id: id, name: name))
                }
            }
            return found.isEmpty ? fallbackCharts : found
        } catch {
            return fallbackCharts
        }
    }

    /// 兜底榜单 id：公开文档里的常见值，现场发现失败时才用。
    private static let fallbackCharts = [
        Chart(id: 19723756, name: "飙升榜"),
        Chart(id: 3778678, name: "热歌榜"),
        Chart(id: 3779629, name: "新歌榜"),
    ]

    /// 取榜单里的歌（原唱版，点 K 歌时再按歌名找伴奏）。拿不到返回空数组，调用方明说。
    static func chartTracks(chartID: Int) async -> [AccompanimentTrack] {
        do {
            let dict = try await post(path: "/v3/playlist/detail", payload: ["id": chartID])
            guard (dict["code"] as? Int) == 200 else { return [] }
            let playlist = dict["playlist"] as? [String: Any] ?? [:]
            let songs = playlist["tracks"] as? [[String: Any]] ?? []
            let tracks: [AccompanimentTrack] = songs.prefix(20).compactMap { song in
                guard let id = song["id"] as? Int,
                      let name = song["name"] as? String else { return nil }
                let artists = (song["ar"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
                let albumDict = song["al"] as? [String: Any]
                let album = albumDict?["name"] as? String
                let coverURL = (albumDict?["picUrl"] as? String).flatMap(URL.init(string:))
                return AccompanimentTrack(
                    id: "netease:\(id)",
                    source: .netease,
                    title: name,
                    artist: artists.joined(separator: " / "),
                    album: album,
                    coverURL: coverURL,
                    remoteID: "\(id)",
                    albumID: nil,
                    hashes: [:]
                )
            }
            return dedup(tracks)
        } catch {
            return []
        }
    }

    /// 取原唱地址：搜歌名（不带“伴奏”），取第一条名字里不含“伴奏”的原唱，再按档位取地址。
    /// 拿不到就返回 nil——调用方明说，不进假原唱。
    static func resolveOriginalURL(title: String, artist: String) async -> URL? {
        guard let tracks = try? await search(query: title, accompanimentOnly: false) else { return nil }
        let firstArtist = artist.components(separatedBy: " / ").first ?? artist
        let original = tracks.first { track in
            !track.title.contains("伴奏")
                && (firstArtist.isEmpty || track.artist.contains(firstArtist) || firstArtist.contains(track.artist))
        } ?? tracks.first { !$0.title.contains("伴奏") }
        guard let original else { return nil }
        return await resolveBestURL(track: original)?.url
    }

    /// 从高档往低档试，拿到能播的地址就停。全部档位都拿不到时返回 nil。
    static func resolveBestURL(track: AccompanimentTrack) async -> ResolvedAccompaniment? {
        guard let trackID = Int(track.remoteID) else { return nil }
        for tier in AudioTier.tryOrder {
            do {
                if let result = try await playableURL(trackID: trackID, tier: tier) {
                    return ResolvedAccompaniment(
                        track: track,
                        url: result.url,
                        qualityLabel: QualityLabel.label(br: result.br, level: result.level, type: result.type),
                        requestedTier: tier
                    )
                }
            } catch {
                // 这一档失败就试下一档；全部档位失败在最后返回 nil。
                continue
            }
        }
        return nil
    }

    // MARK: - EAPI POST

    private static func post(path: String, payload: [String: Any]) async throws -> [String: Any] {
        var fullPayload = payload
        fullPayload["header"] = [
            "os": "pc",
            "appver": "8.0.0",
            "osver": "16.2",
            "deviceId": deviceID,
            "versioncode": "140",
            "buildver": "1",
            "resolution": "1920x1080",
            "channel": "distribution",
            "requestId": "1_0001",
            "__csrf": "",
        ]
        fullPayload["e_r"] = false
        let apiPath = "/api" + path
        guard let params = EAPICrypto.params(apiPath: apiPath, payload: fullPayload) else {
            throw AccompanimentError.invalidResponse
        }
        var request = URLRequest(url: URL(string: "https://\(host)/eapi\(path)")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36",
            forHTTPHeaderField: "User-Agent"
        )
        let body = "params=\(params)"
        request.httpBody = body.data(using: .utf8)
        let data = try await fetchWithRetry(request: request)
        guard let dict = EAPICrypto.decodeResponse(data) else {
            throw AccompanimentError.invalidResponse
        }
        return dict
    }

    /// 约两成请求会被服务器中途断开（这台服务器出口的常态），带重试。
    private static func fetchWithRetry(request: URLRequest, attempts: Int = 3) async throws -> Data {
        var lastError: Error?
        for attempt in 0..<attempts {
            do {
                let (data, _) = try await URLSession.shared.data(for: request)
                return data
            } catch {
                lastError = error
                if error is URLError, attempt < attempts - 1 {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    continue
                }
                throw AccompanimentError.network(error)
            }
        }
        throw AccompanimentError.network(lastError ?? URLError(.unknown))
    }

    private static var deviceID: String {
        let defaults = UserDefaults.standard
        if let stored = defaults.string(forKey: deviceIDKey), !stored.isEmpty {
            return stored
        }
        let fresh = UUID().uuidString
        defaults.set(fresh, forKey: deviceIDKey)
        return fresh
    }
}
