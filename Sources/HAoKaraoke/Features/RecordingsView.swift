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
            Group {
                if store.recordings.isEmpty {
                    VStack(spacing: 8) {
                        Text("还没有作品，去唱一首吧")
                            .font(.headline)
                        Text("唱完的录音会存在本机")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(store.recordings) { recording in
                        HStack(spacing: 12) {
                            Button {
                                togglePlay(recording)
                            } label: {
                                Image(systemName: playingID == recording.id ? "pause.circle.fill" : "play.circle.fill")
                                    .font(.title2)
                            }
                            .buttonStyle(.plain)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(recording.title)
                                    .font(.headline)
                                    .lineLimit(1)
                                Text("\(recording.artist) · \(recording.qualityLabel) · \(formatDuration(recording.durationSeconds))")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Text(recording.date.formatted(date: .abbreviated, time: .short))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            ShareLink(item: store.fileURL(for: recording)) {
                                Image(systemName: "square.and.arrow.up")
                            }
                            .buttonStyle(.plain)

                            Button(role: .destructive) {
                                deleting = recording
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("作品")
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

    private func formatDuration(_ seconds: Double) -> String {
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
