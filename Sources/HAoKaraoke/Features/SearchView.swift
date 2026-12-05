import SwiftUI

extension ResolvedAccompaniment: Identifiable {
    var id: String { track.id }
}

@MainActor
final class SearchViewModel: ObservableObject {
    @Published var query = ""
    @Published var results: [AccompanimentTrack] = []
    @Published var isSearching = false
    @Published var errorMessage: String?
    @Published var resolvingTrackID: String?
    @Published var singTarget: ResolvedAccompaniment?
    @Published var charts: [Chart] = []
    @Published var selectedChart: Chart?
    @Published var chartTracks: [AccompanimentTrack] = []
    @Published var isLoadingCharts = false
    @Published var chartsError: String?

    func search() async {
        let keyword = query.trimmingCharacters(in: .whitespaces)
        guard !keyword.isEmpty else { return }
        isSearching = true
        errorMessage = nil
        results = []
        let found = await AccompanimentService.search(song: keyword)
        results = found
        isSearching = false
        if found.isEmpty {
            errorMessage = "没有搜到“\(keyword)”的伴奏，换个歌名试试"
        }
    }

    /// 取能播的地址再进唱歌页。拿不到就明说，不进空页面。
    func sing(track: AccompanimentTrack) async {
        resolvingTrackID = track.id
        errorMessage = nil
        let resolved = await AccompanimentService.resolve(track: track)
        resolvingTrackID = nil
        if let resolved {
            PickedQueue.shared.add(resolved.track)
            singTarget = resolved
        } else {
            errorMessage = "“\(track.title)”暂时拿不到可播的伴奏地址"
        }
    }

    /// 榜单里的歌是原唱版：按歌名找伴奏，拿到就进唱歌页。
    func singChartSong(_ track: AccompanimentTrack) async {
        resolvingTrackID = track.id
        errorMessage = nil
        let found = await AccompanimentService.search(song: track.title)
        var resolved: ResolvedAccompaniment?
        if let first = found.first {
            resolved = await AccompanimentService.resolve(track: first)
        }
        resolvingTrackID = nil
        if let resolved {
            PickedQueue.shared.add(resolved.track)
            singTarget = resolved
        } else {
            errorMessage = "“\(track.title)”暂时拿不到可播的伴奏地址"
        }
    }

    /// 首页榜单：只拉一次，拉不到就明说，搜歌不受影响。
    func loadCharts() async {
        guard charts.isEmpty else { return }
        isLoadingCharts = true
        let found = await NetEaseAccompaniment.charts()
        charts = found
        isLoadingCharts = false
        if let first = found.first {
            await selectChart(first)
        } else {
            chartsError = "榜单暂时拉不到，搜歌一样能唱"
        }
    }

    func selectChart(_ chart: Chart) async {
        selectedChart = chart
        chartTracks = []
        chartsError = nil
        let tracks = await NetEaseAccompaniment.chartTracks(chartID: chart.id)
        chartTracks = tracks
        if tracks.isEmpty {
            chartsError = "“\(chart.name)”暂时拉不到，搜歌一样能唱"
        }
    }
}

/// 点歌首页：照全民K歌曲库页的结构做——搜索 + 已点 + 榜单 + 歌曲行。
/// 动态/歌房/消息/合唱/AI 写歌/VIP 都不做，一个人用。
struct SearchView: View {
    @StateObject private var viewModel = SearchViewModel()
    @StateObject private var pickedQueue = PickedQueue.shared

    private let examples = ["海阔天空", "孤勇者", "晴天"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("点歌")
                        .font(.system(size: 34, weight: .bold))
                        .padding(.horizontal)
                        .padding(.top, 8)

                    searchBar

                    if viewModel.isSearching {
                        ProgressView("正在找伴奏…")
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    } else if !viewModel.results.isEmpty {
                        resultsList
                    } else {
                        homeContent
                    }
                }
            }
            .fullScreenCover(item: $viewModel.singTarget) { resolved in
                SingView(resolved: resolved)
            }
            .alert("拿不到伴奏", isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { _ in viewModel.errorMessage = nil }
            )) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text(viewModel.errorMessage ?? "")
            }
            .task {
                await viewModel.loadCharts()
            }
        }
    }

    private var searchBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜歌名，找伴奏", text: $viewModel.query)
                        .submitLabel(.search)
                        .onSubmit {
                            Task { await viewModel.search() }
                        }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Button("搜") {
                    Task { await viewModel.search() }
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .disabled(viewModel.query.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if viewModel.results.isEmpty {
                HStack(spacing: 8) {
                    ForEach(examples, id: \.self) { name in
                        Button(name) {
                            viewModel.query = name
                            Task { await viewModel.search() }
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                    }
                }
            }
        }
        .padding()
    }

    // MARK: - 首页：已点 + 榜单。

    private var homeContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            if !pickedQueue.tracks.isEmpty {
                pickedCard
            }
            chartSection
        }
        .padding(.horizontal)
        .padding(.top, 4)
    }

    private var pickedCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("已点曲目 \(pickedQueue.tracks.count)")
                    .font(.headline)
                Spacer()
                Button("清空") {
                    pickedQueue.clear()
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            if let last = pickedQueue.last {
                Button {
                    Task { await viewModel.sing(track: last) }
                } label: {
                    HStack(spacing: 12) {
                        CoverTile(title: last.title, size: 56, coverURL: last.coverURL)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(last.title)
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text("\(last.artist) · 上次点的歌")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if viewModel.resolvingTrackID == last.id {
                            ProgressView()
                        } else {
                            Text("K 歌")
                                .font(.subheadline)
                                .fontWeight(.semibold)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(Color.accentColor, in: Capsule())
                                .foregroundStyle(.white)
                        }
                    }
                }
            }
        }
    }

    private var chartSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 20) {
                ForEach(viewModel.charts) { chart in
                    Button {
                        Task { await viewModel.selectChart(chart) }
                    } label: {
                        Text(chart.name)
                            .font(.system(size: 17, weight: viewModel.selectedChart?.id == chart.id ? .bold : .regular))
                            .foregroundStyle(viewModel.selectedChart?.id == chart.id ? .primary : .secondary)
                    }
                }
            }
            if viewModel.isLoadingCharts {
                ProgressView("榜单加载中…")
                    .frame(maxWidth: .infinity)
                    .padding(.top, 24)
            } else if let message = viewModel.chartsError, viewModel.chartTracks.isEmpty {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
            } else {
                chartRows
            }
        }
    }

    private var chartRows: some View {
        VStack(spacing: 0) {
            ForEach(Array(viewModel.chartTracks.enumerated()), id: \.element.id) { index, track in
                songRow(track: track, rank: index + 1, isChart: true)
                if track.id != viewModel.chartTracks.last?.id {
                    Divider()
                        .padding(.leading, 44)
                }
            }
        }
    }

    // MARK: - 搜索结果。

    private var resultsList: some View {
        VStack(spacing: 0) {
            ForEach(viewModel.results) { track in
                songRow(track: track, rank: nil)
                if track.id != viewModel.results.last?.id {
                    Divider()
                        .padding(.leading, 44)
                }
            }
        }
        .padding(.horizontal)
    }

    // MARK: - 歌曲行：封面 + 歌名/歌手 + K 歌按钮。

    private func songRow(track: AccompanimentTrack, rank: Int? = nil, isChart: Bool = false) -> some View {
        Button {
            Task {
                if isChart {
                    await viewModel.singChartSong(track)
                } else {
                    await viewModel.sing(track: track)
                }
            }
        } label: {
            HStack(spacing: 12) {
                if let rank {
                    Text("\(rank)")
                        .font(.headline)
                        .foregroundStyle(rank <= 3 ? .red : .secondary)
                        .frame(width: 20)
                }
                CoverTile(title: track.title, size: 56, coverURL: track.coverURL)
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(track.album.map { "\(track.artist) · \($0)" } ?? track.artist)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if viewModel.resolvingTrackID == track.id {
                    ProgressView()
                } else {
                    Text("K 歌")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color.accentColor, in: Capsule())
                        .foregroundStyle(.white)
                }
            }
            .padding(.vertical, 8)
        }
    }
}
