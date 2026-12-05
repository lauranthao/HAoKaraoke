import Foundation

/// 一首唱完的作品：混音文件 + 干声文件 + 元数据。
struct Recording: Identifiable, Codable, Equatable {
    let id: UUID
    let title: String
    let artist: String
    let qualityLabel: String
    let fileName: String
    let dryFileName: String?
    let date: Date
    let durationSeconds: Double
}

/// 作品存在 Documents/recordings/，元数据存在同目录的 recordings.json。
final class RecordingsStore: ObservableObject {
    @Published private(set) var recordings: [Recording] = []

    static let shared = RecordingsStore()

    private let fileManager = FileManager.default
    private let metadataFileName = "recordings.json"

    var directory: URL {
        let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        return documents.appendingPathComponent("recordings", isDirectory: true)
    }

    private var metadataURL: URL { directory.appendingPathComponent(metadataFileName) }

    init() {
        load()
    }

    func load() {
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? Data(contentsOf: metadataURL),
              let saved = try? JSONDecoder().decode([Recording].self, from: data) else {
            recordings = []
            return
        }
        // 只留文件还在的作品，元数据里残留的删掉。
        recordings = saved.filter { fileManager.fileExists(atPath: directory.appendingPathComponent($0.fileName).path) }
            .sorted { $0.date > $1.date }
    }

    func add(_ recording: Recording) {
        recordings.insert(recording, at: 0)
        save()
    }

    func delete(_ recording: Recording) {
        recordings.removeAll { $0.id == recording.id }
        try? fileManager.removeItem(at: directory.appendingPathComponent(recording.fileName))
        if let dry = recording.dryFileName {
            try? fileManager.removeItem(at: directory.appendingPathComponent(dry))
        }
        save()
    }

    func fileURL(for recording: Recording) -> URL {
        directory.appendingPathComponent(recording.fileName)
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(recordings) else { return }
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: metadataURL)
    }
}
