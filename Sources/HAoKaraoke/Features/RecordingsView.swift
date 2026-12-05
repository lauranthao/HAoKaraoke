import SwiftUI

struct RecordingsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("作品")
                    .font(.system(size: 34, weight: .bold))
                Text("唱完的录音都在这里。")
                    .foregroundStyle(.secondary)
                Text("还没有作品，去唱一首吧。")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
    }
}
