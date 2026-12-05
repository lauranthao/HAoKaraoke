import SwiftUI

/// 封面：有实图（网易 al.picUrl）就显示实图，没有才用标题算出的渐变色块 + 音符。
/// 颜色按标题的 unicode 标量和稳定取，同一首歌每次打开颜色一样。
struct CoverTile: View {
    let title: String
    let size: CGFloat
    var coverURL: URL? = nil

    // 不用紫色系。
    private static let gradients: [(Color, Color)] = [
        (.blue, .cyan),
        (.teal, .green),
        (.orange, .yellow),
        (.red, .orange),
        (.mint, .teal),
        (.cyan, .blue),
    ]

    /// 同一首歌的渐变色对，唱歌页背景复用它，保证封面和背景是同一套颜色。
    static func gradientColors(for title: String) -> (Color, Color) {
        var sum = 0
        for scalar in title.unicodeScalars { sum = sum &+ Int(scalar.value) }
        return gradients[sum % gradients.count]
    }

    private var gradient: LinearGradient {
        let pair = Self.gradientColors(for: title)
        return LinearGradient(colors: [pair.0, pair.1], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// 小图要缩略图（网易 picUrl 支持 ?param=200y200），大图用原图。
    private func displayURL(for url: URL) -> URL {
        guard size <= 100 else { return url }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "param", value: "200y200")]
        return components?.url ?? url
    }

    var body: some View {
        ZStack {
            gradient
            Image(systemName: "music.note")
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
            if let coverURL {
                AsyncImage(url: displayURL(for: coverURL)) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
    }
}
