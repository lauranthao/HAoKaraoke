import SwiftUI

/// 唱歌页：照全民K歌唱歌页的布局做（全屏沉浸 + 大歌词 + 底部五个控制）。
/// 分数条、PERFECT 判定不做——没有参考旋律数据，判不了真分，不出假分数；
/// 音高条只显示用户自己的实时音高曲线。
struct SingView: View {
    let resolved: ResolvedAccompaniment

    @StateObject private var session = KaraokeSession()
    @Environment(\.dismiss) private var dismiss
    @State private var showTuning = false

    var body: some View {
        ZStack {
            background

            VStack(spacing: 0) {
                topBar

                if session.state == .recording {
                    recordingPill
                }

                pitchTrack

                lyricsArea

                Spacer(minLength: 8)

                if session.state == .finished {
                    savedBanner
                }

                if let message = session.originalError {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.bottom, 8)
                }

                if let message = session.errorMessage, session.state != .idle {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.bottom, 8)
                }

                bottomControls

                songProgress
            }
        }
        .task {
            await startSinging()
        }
        .onDisappear {
            session.teardown()
        }
        .sheet(isPresented: $showTuning) {
            tuningSheet
        }
    }

    /// 进唱歌页就开唱（全民K歌就是这样：点一首歌，进来就在唱）：
    /// 伴奏下好立刻开始录；没给麦克风权限就只放伴奏，别静着。
    /// 之前是准备完停在那等用户自己点中间按钮，很多人不知道要点，报“没声音”。
    private func startSinging() async {
        await session.prepare(resolved: resolved)
        guard session.state == .ready else { return }
        await session.startRecording()
        if session.state == .ready {
            session.togglePlay()
        }
    }

    // MARK: - 背景：封面同色渐变 + 大号模糊封面，沉浸感。

    private var background: some View {
        let (c1, c2) = CoverTile.gradientColors(for: resolved.track.title)
        return ZStack {
            LinearGradient(
                colors: [c1.opacity(0.6), Color.black, c2.opacity(0.4)],
                startPoint: .top, endPoint: .bottom
            )
            CoverTile(title: resolved.track.title, size: 420, coverURL: resolved.track.coverURL)
                .blur(radius: 60)
                .opacity(0.25)
        }
        .ignoresSafeArea()
    }

    // MARK: - 顶部：返回 + 歌名/歌手 + 档位徽章。

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.title3)
                    .fontWeight(.semibold)
                    .frame(width: 36, height: 36)
            }
            Spacer()
            VStack(spacing: 2) {
                Text(resolved.track.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(resolved.track.artist)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
            }
            Spacer()
            Text(resolved.qualityLabel)
                .font(.caption2)
                .fontWeight(.semibold)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.white.opacity(0.2), in: Capsule())
                .frame(minWidth: 36)
        }
        .foregroundStyle(.white)
        .padding(.horizontal)
        .padding(.top, 8)
    }

    private var recordingPill: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(.red)
                .frame(width: 8, height: 8)
            Text("录音中 \(formatTime(session.currentTime))")
                .font(.caption)
                .fontWeight(.semibold)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.red.opacity(0.35), in: Capsule())
        .padding(.top, 10)
    }

    // MARK: - 实时音高：只显示自己的音高曲线 + 当前音名，不判分。

    private var pitchTrack: some View {
        VStack(spacing: 6) {
            PitchCurveView(
                history: session.pitchHistory,
                currentHz: session.livePitchHz,
                currentTime: session.currentTime
            )
            .frame(height: 110)
            if let hz = session.livePitchHz {
                Text(PitchTracker.noteName(for: hz))
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.white.opacity(0.85))
            } else {
                Text("唱出声音，这里显示你的实时音高")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .padding(.horizontal)
        .padding(.top, 14)
    }

    // MARK: - 歌词：当前行大字白字，逐字歌词按字点亮已唱的部分。

    @ViewBuilder
    private var lyricsArea: some View {
        switch session.state {
        case .loading:
            VStack(spacing: 12) {
                ProgressView()
                    .tint(.white)
                Text("正在加载伴奏…")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
                Text("伴奏要先下到本机再唱")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.5))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .idle:
            VStack(spacing: 12) {
                Text(session.errorMessage ?? "伴奏加载失败")
                    .foregroundStyle(.white.opacity(0.8))
                Button("重试") {
                    Task { await session.prepare(resolved: resolved) }
                }
                .buttonStyle(.bordered)
                .tint(.white)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        default:
            if let lyrics = session.lyrics {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 24) {
                            ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { index, line in
                                lyricLine(line, index: index, isCurrent: index == session.currentLineIndex)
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
                        .foregroundStyle(.white.opacity(0.7))
                    Text("照样可以唱，录音不受影响")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder
    private func lyricLine(_ line: LyricLine, index: Int, isCurrent: Bool) -> some View {
        if isCurrent, !line.words.isEmpty {
            // 逐字歌词：已唱的字亮白，没唱的字半透明。
            let timeMs = Int(session.currentTime * 1000)
            let sungCount = (session.lyrics?.wordIndex(inLine: index, at: timeMs) ?? -1) + 1
            HStack(spacing: 0) {
                ForEach(Array(line.words.enumerated()), id: \.offset) { wordIndex, word in
                    Text(word.text)
                        .foregroundStyle(wordIndex < sungCount ? Color.white : Color.white.opacity(0.45))
                }
            }
            .font(.system(size: 28, weight: .semibold))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        } else {
            Text(line.text)
                .font(.system(size: isCurrent ? 28 : 17, weight: isCurrent ? .semibold : .regular))
                .foregroundStyle(isCurrent ? Color.white : Color.white.opacity(0.5))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
    }

    // MARK: - 录完横幅。

    private var savedBanner: some View {
        HStack(spacing: 12) {
            Text("已保存，去作品里听吧")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.85))
            Button("再唱一次") {
                Task { await startSinging() }
            }
            .buttonStyle(.bordered)
            .tint(.white)
            .controlSize(.small)
        }
        .padding(.bottom, 10)
    }

    // MARK: - 底部五个控制：原唱 / 调音 / 暂停 / 重录 / 完成。

    private var bottomControls: some View {
        HStack(spacing: 0) {
            sideButton(
                title: session.isOriginalVocal ? "伴唱" : "原唱",
                systemImage: "music.note",
                loading: session.originalLoading,
                disabled: session.state == .loading || session.state == .idle
            ) {
                Task { await session.toggleOriginalVocal() }
            }

            sideButton(title: "调音", systemImage: "slider.horizontal.3", disabled: session.state == .loading || session.state == .idle) {
                showTuning = true
            }

            Button {
                session.togglePlay()
            } label: {
                Image(systemName: session.state == .playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 72, height: 72)
                    .background(.white, in: Circle())
            }
            .disabled(session.state == .loading || session.state == .idle || session.state == .recording || session.state == .finished)
            .frame(width: 96)

            sideButton(title: "重录", systemImage: "arrow.counterclockwise", disabled: session.state == .loading || session.state == .idle || session.state == .finished) {
                Task { await session.restartRecording() }
            }

            sideButton(title: "完成", systemImage: "checkmark.circle", disabled: session.state == .loading) {
                if session.state == .recording {
                    session.stopRecording()
                }
                dismiss()
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
    }

    private func sideButton(title: String, systemImage: String, loading: Bool = false, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                if loading {
                    ProgressView()
                        .tint(.white)
                        .frame(width: 22, height: 22)
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: 22))
                        .frame(width: 22, height: 22)
                }
                Text(title)
                    .font(.caption)
            }
            .frame(width: 60)
        }
        .disabled(disabled || loading)
    }

    // MARK: - 底部：进度条 + 歌名 · 时间。

    private var songProgress: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(.white.opacity(0.25))
                    if session.duration > 0 {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(.white)
                            .frame(width: geo.size.width * CGFloat(min(session.currentTime, session.duration) / session.duration))
                    }
                }
            }
            .frame(height: 4)
            Text("\(resolved.track.title) · \(formatTime(session.currentTime)) / \(formatTime(session.duration))")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
        }
        .padding(.horizontal, 24)
        .padding(.top, 14)
        .padding(.bottom, 20)
    }

    // MARK: - 调音面板：混响 + 变调 + 伴奏音量。

    private var tuningSheet: some View {
        NavigationStack {
            Form {
                Section("混响") {
                    Picker("混响", selection: $session.reverb) {
                        ForEach(ReverbPreset.allCases) { preset in
                            Text(preset.label).tag(preset)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                Section("变调") {
                    Stepper("变调 \(session.pitchSemitones > 0 ? "+" : "")\(session.pitchSemitones)", value: $session.pitchSemitones, in: -6...6)
                }
                Section("伴奏音量") {
                    Slider(value: $session.volume, in: 0...1)
                }
            }
            .navigationTitle("调音")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("完成") {
                    showTuning = false
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// 实时音高曲线：最近 10 秒的用户音高，白色折线 + 当前音高发光点。
/// 没有参考音符轨道——参考数据是 v2 的事，这里只画用户自己的音高。
struct PitchCurveView: View {
    let history: [(time: TimeInterval, hz: Double)]
    let currentHz: Double?
    let currentTime: TimeInterval

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // 淡淡的横线当刻度。
                VStack {
                    ForEach(0..<3) { _ in
                        Rectangle()
                            .fill(.white.opacity(0.12))
                            .frame(height: 1)
                        Spacer()
                    }
                    Rectangle()
                        .fill(.white.opacity(0.12))
                        .frame(height: 1)
                }
                Path { path in
                    let points = history.filter { $0.time <= currentTime && currentTime - $0.time <= 10 }
                    for (index, point) in points.enumerated() {
                        let x = geo.size.width * CGFloat((point.time - (currentTime - 10)) / 10)
                        let y = yPosition(for: point.hz, height: geo.size.height)
                        if index == 0 {
                            path.move(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                }
                .stroke(.white, lineWidth: 2)
                if let hz = currentHz, let last = history.last, last.time <= currentTime {
                    Circle()
                        .fill(.white)
                        .frame(width: 10, height: 10)
                        .shadow(color: .white, radius: 8)
                        .position(
                            x: geo.size.width * CGFloat((last.time - (currentTime - 10)) / 10),
                            y: yPosition(for: hz, height: geo.size.height)
                        )
                }
            }
        }
    }

    /// 80 Hz ~ 1000 Hz 对数映射到上下。
    private func yPosition(for hz: Double, height: CGFloat) -> CGFloat {
        let minLog = log2(80.0)
        let maxLog = log2(1000.0)
        let clamped = max(80, min(1000, hz))
        let t = (log2(clamped) - minLog) / (maxLog - minLog)
        return height * CGFloat(1 - t)
    }
}
