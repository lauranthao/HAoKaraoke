import SwiftUI

/// 唱歌页：歌词同步 + 伴奏播放 + 边唱边录。
/// 人声默认不返听（不啸叫），建议戴耳机唱。
struct SingView: View {
    let resolved: ResolvedAccompaniment

    @StateObject private var session = KaraokeSession()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            header

            Divider()

            if session.duration > 0 {
                progressBar

                Divider()
            }

            lyricsArea

            Divider()

            effectsRow

            controls
        }
        .task {
            await session.prepare(resolved: resolved)
        }
        .onDisappear {
            session.teardown()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            CoverTile(title: resolved.track.title, size: 64)
            VStack(alignment: .leading, spacing: 2) {
                Text(resolved.track.title)
                    .font(.headline)
                    .lineLimit(1)
                Text("\(resolved.track.artist) · \(resolved.qualityLabel)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
    }

    private var progressBar: some View {
        VStack(spacing: 4) {
            ProgressView(value: min(session.currentTime, session.duration), total: session.duration)
                .progressViewStyle(.linear)
            HStack {
                Text(formatTime(session.currentTime))
                Spacer()
                Text("-\(formatTime(max(0, session.duration - session.currentTime)))")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal)
        .padding(.top, 8)
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    @ViewBuilder
    private var lyricsArea: some View {
        switch session.state {
            case .loading:
                VStack(spacing: 12) {
                    ProgressView("正在加载伴奏…")
                    Text("伴奏要先下到本机再唱")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .idle:
                VStack(spacing: 12) {
                    Text(session.errorMessage ?? "伴奏加载失败")
                        .foregroundStyle(.secondary)
                    Button("重试") {
                        Task { await session.prepare(resolved: resolved) }
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            default:
                if let lyrics = session.lyrics {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(spacing: 24) {
                                ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { index, line in
                                    lyricLine(line, isCurrent: index == session.currentLineIndex)
                                        .id(index)
                                }
                            }
                            .padding(.vertical, 120)
                            .padding(.horizontal)
                        }
                        .onChange(of: session.currentLineIndex) { index in
                            if let index {
                                withAnimation(.easeInOut(duration: 0.3)) {
                                    proxy.scrollTo(index, anchor: .center)
                                }
                            }
                        }
                    }
                } else {
                    VStack(spacing: 8) {
                        Text(session.lyricsMessage ?? "这首歌没有歌词")
                            .foregroundStyle(.secondary)
                        Text("照样可以唱，录音不受影响")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
    }

    private func lyricLine(_ line: LyricLine, isCurrent: Bool) -> some View {
        Text(line.text)
            .font(.system(size: isCurrent ? 28 : 17, weight: isCurrent ? .semibold : .regular))
            .foregroundStyle(isCurrent ? .primary : .secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    private var effectsRow: some View {
        VStack(spacing: 8) {
            Picker("混响", selection: $session.reverb) {
                ForEach(ReverbPreset.allCases) { preset in
                    Text(preset.label).tag(preset)
                }
            }
            .pickerStyle(.segmented)
            Stepper("变调 \(session.pitchSemitones > 0 ? "+" : "")\(session.pitchSemitones)", value: $session.pitchSemitones, in: -6...6)
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal)
        .disabled(session.state == .loading || session.state == .idle)
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 24) {
                Button {
                    session.togglePlay()
                } label: {
                    Image(systemName: session.state == .playing ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 56))
                }
                .disabled(session.state == .loading || session.state == .idle || session.state == .recording)

                Button {
                    if session.state == .recording {
                        session.stopRecording()
                    } else {
                        Task { await session.startRecording() }
                    }
                } label: {
                    HStack {
                        Image(systemName: session.state == .recording ? "stop.fill" : "record.circle")
                        Text(session.state == .recording ? "停止并保存" : "开始录音")
                    }
                    .font(.headline)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(session.state == .recording ? .red : .accentColor, in: Capsule())
                    .foregroundStyle(.white)
                }
                .disabled(session.state == .loading || session.state == .idle || session.state == .finished)
            }

            if session.state == .recording {
                Text("正在录音 \(formatTime(session.currentTime))")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if session.state == .finished, let recording = session.savedRecording {
                Text("已保存，去作品里听吧")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button("再唱一次") {
                    Task { await session.prepare(resolved: resolved) }
                }
                .buttonStyle(.bordered)
            } else {
                Text("建议戴耳机演唱，人声不返听")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let message = session.errorMessage, session.state != .idle {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.red)
            }
        }
        .padding(.bottom, 24)
    }
}
