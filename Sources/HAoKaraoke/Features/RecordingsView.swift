import AVFoundation
import SwiftUI

/// 作品列表：回放、分享、删除。
struct RecordingsView: View {
    @StateObject private var store = RecordingsStore.shared
    @State private var player: AVAudioPlayer?
    @State private var playingID: UUID?
    @State private var deleting: Recording?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                Text("作品")
                    .font(.system(size: 34, weight: .bold))
                    .padding(.horizontal)
                    .padding(.top, 8)

                if store.recordings.isEmpty {
                    VStack(spacing: 16) {
                        ZStack {
                            Circle()
                                .fill(.quaternary)
                                .frame(width: 96, height: 96)
                            Image(systemName: "music.note.list")
                                .font(.system(size: 40))
                                .foregroundStyle(.secondary)
                        }
                        VStack(spacing: 6) {
                            Text("还没有作品，去唱一首吧")
                                .font(.headline)
                            Text("唱完的录音会存在本机")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        Section {
                            ForEach(store.recordings) { recording in
                                RecordingRow(
                                    recording: recording,
                                    isPlaying: playingID == recording.id,
                                    fileURL: store.fileURL(for: recording),
                                    onTogglePlay: { togglePlay(recording) },
                                    onDelete: { deleting = recording }
                                )
                            }
                        } header: {
                            Text("共 \(store.recordings.count) 首 · 总时长 \(totalDurationText)")
                        }
                    }
                    .listStyle(.plain)
                }
            }
        }
        .confirmationDialog(
            "删除这首作品？",
            isPresented: Binding(
                get: { deleting != nil },
                set: { _ in deleting = nil }
            )
        ) {
            Button("删除", role: .destructive) {
                if let recording = deleting {
                    if playingID == recording.id {
                        player?.stop()
                        playingID = nil
                    }
                    store.delete(recording)
                }
                deleting = nil
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("混音和干声都会一起删掉")
        }
        .onReceive(Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()) { _ in
            if let current = player, !current.isPlaying {
                playingID = nil
            }
        }
    }

    private func togglePlay(_ recording: Recording) {
        if playingID == recording.id {
            player?.stop()
            playingID = nil
            return
        }
        do {
            let newPlayer = try AVAudioPlayer(contentsOf: store.fileURL(for: recording))
            player?.stop()
            player = newPlayer
            newPlayer.play()
            playingID = recording.id
        } catch {
            playingID = nil
        }
    }

    private var totalDurationText: String {
        let total = store.recordings.reduce(0) { $0 + $1.durationSeconds }
        return String(format: "%d:%02d", Int(total) / 60, Int(total) % 60)
    }
}

/// 一行作品。单独成 View，避免 List 行内容太复杂导致类型推断失败。
private struct RecordingRow: View {
    let recording: Recording
    let isPlaying: Bool
    let fileURL: URL
    let onTogglePlay: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            CoverTile(title: recording.title, size: 52)

            VStack(alignment: .leading, spacing: 2) {
                Text(recording.title)
                    .font(.headline)
                    .lineLimit(1)
                Text("\(recording.artist) · \(recording.qualityLabel) · \(formatDuration(recording.durationSeconds))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(recording.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(action: onTogglePlay) {
                Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.title2)
            }
            .buttonStyle(.plain)

            ShareLink(item: fileURL) {
                Image(systemName: "square.and.arrow.up")
            }
            .buttonStyle(.plain)

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
            }
            .buttonStyle(.plain)
        }
    }

    private func formatDuration(_ seconds: Double) -> String {
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
