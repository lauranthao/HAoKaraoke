import Foundation

/// 已点曲目：点过 K 歌的歌，存本机，下次打开还在。
/// 只存歌名/歌手这些展示信息，进唱歌页时重新找伴奏地址（地址会过期，不存）。
final class PickedQueue: ObservableObject {
    static let shared = PickedQueue()

    @Published private(set) var tracks: [AccompanimentTrack] = []

    private let key = "karaoke.pickedQueue.v1"
    private let maxCount = 50

    private init() {
        load()
    }

    var last: AccompanimentTrack? { tracks.first }

    /// 点过就排到最前面，重复点不重复记。
    func add(_ track: AccompanimentTrack) {
        tracks.removeAll { $0.id == track.id }
        tracks.insert(track, at: 0)
        if tracks.count > maxCount {
            tracks.removeLast(tracks.count - maxCount)
        }
        save()
    }

    func clear() {
        tracks = []
        save()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([StoredTrack].self, from: data) else { return }
        tracks = decoded.map { $0.track }
    }

    private func save() {
        let stored = tracks.map { StoredTrack(track: $0) }
        if let data = try? JSONEncoder().encode(stored) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// 只存展示字段：现在全是网易的歌，来源不用存。
    private struct StoredTrack: Codable {
        let id: String
        let title: String
        let artist: String
        let album: String?
        let coverURL: String?
        let remoteID: String

        init(track: AccompanimentTrack) {
            id = track.id
            title = track.title
            artist = track.artist
            album = track.album
            coverURL = track.coverURL?.absoluteString
            remoteID = track.remoteID
        }

        var track: AccompanimentTrack {
            AccompanimentTrack(
                id: id, source: .netease, title: title, artist: artist, album: album,
                coverURL: coverURL.flatMap(URL.init(string:)),
                remoteID: remoteID, albumID: nil, hashes: [:]
            )
        }
    }
}
