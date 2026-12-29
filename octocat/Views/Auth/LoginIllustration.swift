import SwiftUI

/// 应用图标的两层原稿，左右两侧延续 GitHub 贡献图的七行方格。
struct LoginIllustration: View {
    var compact: Bool

    var body: some View {
        ZStack {
            if !compact {
                contributionPattern
            }

            ZStack {
                Image("LoginOctocat")
                    .renderingMode(.template)
                    .resizable()
                    .foregroundStyle(.primary)
                Image("LoginStar")
                    .renderingMode(.template)
                    .resizable()
                    .foregroundStyle(Color.octocatAccentRed)
            }
            .aspectRatio(1, contentMode: .fit)
        }
        .frame(maxWidth: 480)
        .frame(height: compact ? 84 : 164)
        .accessibilityHidden(true)
    }

    private var contributionPattern: some View {
        Canvas { context, size in
            let step: CGFloat = 14
            let side: CGFloat = 10
            let columns = Int(size.width / (2 * step))
            // 留出中间的标志和间距。固定每格的色阶，避免键盘或窗口变化时闪动。
            for column in -columns...columns where abs(column) >= 6 {
                let x = size.width / 2 + CGFloat(column) * step
                let fade = min(1, min(x, size.width - x) / 54)
                for row in -3...3 {
                    let y = size.height / 2 + CGFloat(row) * step
                    let rect = CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side)
                    let index = abs(column) * (13 + row) + 7 * row + column.signum() * 3
                    let highlighted = index.isMultiple(of: 9)
                    let tint: Color = highlighted ? .octocatAccentRed : .primary
                    let opacity = highlighted ? [0.10, 0.16, 0.22, 0.28, 0.42][index % 5] : [0.05, 0.08, 0.10][index % 3]
                    context.fill(Path(roundedRect: rect, cornerRadius: 2.5),
                                 with: .color(tint.opacity(opacity * fade)))
                }
            }
        }
    }
}
