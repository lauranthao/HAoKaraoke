import SwiftUI

/// 封面占位：搜索结果没有封面图，用标题算出的渐变色块 + 音符。
/// 颜色按标题的 unicode 标量和稳定取，同一首歌每次打开颜色一样。
struct CoverTile: View {
    let title: String
    let size: CGFloat

    // 不用紫色系。
    private static let gradients: [(Color, Color)] = [
        (.blue, .cyan),
        (.teal, .green),
        (.orange, .yellow),
        (.red, .orange),
        (.mint, .teal),
        (.cyan, .blue),
    ]

    private var gradient: LinearGradient {
        var sum = 0
        for scalar in title.unicodeScalars { sum = sum &+ Int(scalar.value) }
        let pair = Self.gradients[sum % Self.gradients.count]
        return LinearGradient(colors: [pair.0, pair.1], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var body: some View {
        ZStack {
            gradient
            Image(systemName: "music.note")
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
    }
}
