import SwiftUI

/// 我的：作品统计 + 关于。一个人用，不登录，录音只存本机。
struct ProfileView: View {
    @StateObject private var store = RecordingsStore.shared

    var body: some View {
        NavigationStack {
            List {
                Section("作品") {
                    HStack {
                        Text("作品")
                        Spacer()
                        Text("\(store.recordings.count) 首")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("总时长")
                        Spacer()
                        Text(totalDurationText)
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    HStack {
                        Text("版本")
                        Spacer()
                        Text("0.1.0 (2)")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("伴奏来源")
                        Spacer()
                        Text("网易音乐、酷狗音乐")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("关于")
                } footer: {
                    Text("一个人用，不登录、不上传，录音只存在本机。")
                }
            }
            .navigationTitle("我的")
        }
    }

    private var totalDurationText: String {
        let total = store.recordings.reduce(0) { $0 + $1.durationSeconds }
        return String(format: "%d:%02d", Int(total) / 60, Int(total) % 60)
    }
}
