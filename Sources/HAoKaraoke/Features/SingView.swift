import SwiftUI

struct SingView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("唱歌")
                    .font(.system(size: 34, weight: .bold))
                Text("点歌、伴奏、录唱都在这里。")
                    .foregroundStyle(.secondary)
                Text("正在做：搜歌找伴奏，唱完混音存本地。")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
    }
}
