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
            singTarget = resolved
        } else {
            errorMessage = "“\(track.title)”暂时拿不到可播的伴奏地址"
        }
    }
}

/// 唱歌入口：搜歌找伴奏，点一首就进唱歌页。
struct SearchView: View {
    @StateObject private var viewModel = SearchViewModel()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    TextField("搜歌名，找伴奏", text: $viewModel.query)
                        .textFieldStyle(.roundedBorder)
                        .submitLabel(.search)
                        .onSubmit {
                            Task { await viewModel.search() }
                        }
                    Button("搜") {
                        Task { await viewModel.search() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.query.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding()

                if viewModel.isSearching {
                    ProgressView("正在找伴奏…")
                        .padding(.top, 40)
                } else if viewModel.results.isEmpty {
                    VStack(spacing: 8) {
                        Text("搜一首歌，唱它的伴奏")
                            .font(.headline)
                        Text("伴奏来自网易和酷狗，点一首就开唱")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if let message = viewModel.errorMessage {
                            Text(message)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .padding(.top, 8)
                        }
                    }
                    .padding(.top, 40)
                } else {
                    List(viewModel.results) { track in
                        Button {
                            Task { await viewModel.sing(track: track) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(track.title)
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Text(track.artist)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if viewModel.resolvingTrackID == track.id {
                                    ProgressView()
                                } else {
                                    Text(track.source == .netease ? "网易" : "酷狗")
                                        .font(.caption)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(.quaternary, in: Capsule())
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("唱歌")
            .fullScreenCover(item: $viewModel.singTarget) { resolved in
                SingView(resolved: resolved)
            }
            .alert("拿不到伴奏", isPresented: Binding(
                get: { viewModel.errorMessage != nil && !viewModel.results.isEmpty },
                set: { _ in viewModel.errorMessage = nil }
            )) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text(viewModel.errorMessage ?? "")
            }
        }
    }
}
