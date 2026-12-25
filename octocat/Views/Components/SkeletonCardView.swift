import SwiftUI

/// 首次加载或切换分类时展示的双列瀑布流骨架卡片
struct SkeletonCardView: View {
    var coverHeight: CGFloat = 160
    @State private var isAnimating = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(shimmerColor)
                .frame(height: coverHeight)

            VStack(alignment: .leading, spacing: 7) {
                VStack(alignment: .leading, spacing: 4) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(shimmerColor)
                        .frame(height: 13)
                        .frame(maxWidth: .infinity)

                    RoundedRectangle(cornerRadius: 3)
                        .fill(shimmerColor)
                        .frame(width: 96, height: 12)
                }

                HStack(spacing: 5) {
                    Circle()
                        .fill(shimmerColor)
                        .frame(width: 16, height: 16)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(shimmerColor)
                        .frame(width: 52, height: 10)
                    Spacer()
                    RoundedRectangle(cornerRadius: 3)
                        .fill(shimmerColor)
                        .frame(width: 32, height: 10)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 9)
        }
        .background(Color.octocatSurface)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .shadow(color: .black.opacity(0.03), radius: 2, x: 0, y: 1)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                isAnimating = true
            }
        }
    }

    private var shimmerColor: Color {
        Color.gray.opacity(isAnimating ? 0.14 : 0.24)
    }
}

/// 可复用的双列瀑布流骨架网格
struct SkeletonMasonryGrid: View {
    var rowCount: Int = 3

    private let leftHeights: [CGFloat] = [210, 126, 178]
    private let rightHeights: [CGFloat] = [146, 204, 152]

    var body: some View {
        HStack(alignment: .top, spacing: 5) {
            VStack(spacing: 6) {
                ForEach(0..<rowCount, id: \.self) { row in
                    SkeletonCardView(coverHeight: leftHeights[row % leftHeights.count])
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity)

            VStack(spacing: 6) {
                ForEach(0..<rowCount, id: \.self) { row in
                    SkeletonCardView(coverHeight: rightHeights[row % rightHeights.count])
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity)
        }
        .padding(.horizontal, 5)
        .padding(.top, 5)
        .padding(.bottom, 8)
    }
}

/// 小红书风格个人主页骨架屏（「我」与发布者主页共用）
struct ProfileSkeletonView<Backdrop: View>: View {
    var showTopActionPlaceholders: Bool = false
    @ViewBuilder var backdrop: () -> Backdrop

    @State private var isAnimating = false

    private var lightShimmer: Color {
        Color.white.opacity(isAnimating ? 0.14 : 0.24)
    }

    private var darkShimmer: Color {
        Color.gray.opacity(isAnimating ? 0.14 : 0.24)
    }

    private var sheetShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 20,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: 20,
            style: .continuous
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                // Header skeleton
                VStack(alignment: .leading, spacing: 14) {
                    if showTopActionPlaceholders {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(lightShimmer)
                                .frame(width: 32, height: 32)
                            Spacer()
                            Capsule()
                                .fill(lightShimmer)
                                .frame(width: 84, height: 32)
                            Circle()
                                .fill(lightShimmer)
                                .frame(width: 32, height: 32)
                        }
                    }

                    HStack(spacing: 14) {
                        Circle()
                            .fill(lightShimmer)
                            .frame(width: 76, height: 76)

                        VStack(alignment: .leading, spacing: 8) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(lightShimmer)
                                .frame(width: 124, height: 20)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(lightShimmer)
                                .frame(width: 148, height: 12)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(lightShimmer)
                                .frame(width: 72, height: 11)
                        }

                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 18) {
                        ForEach([54, 54, 48, 52].enumerated(), id: \.offset) { _, width in
                            RoundedRectangle(cornerRadius: 3)
                                .fill(lightShimmer)
                                .frame(width: CGFloat(width), height: 15)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 4)

                    RoundedRectangle(cornerRadius: 3)
                        .fill(lightShimmer)
                        .frame(height: 13)
                        .frame(maxWidth: 240, alignment: .leading)

                    HStack(spacing: 8) {
                        ForEach([62, 54, 68], id: \.self) { width in
                            Capsule()
                                .fill(lightShimmer)
                                .frame(width: CGFloat(width), height: 22)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, showTopActionPlaceholders ? 6 : 10)
                .padding(.bottom, 22)

                // Content sheet skeleton
                VStack(spacing: 0) {
                    HStack(spacing: 26) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(darkShimmer)
                            .frame(width: 58, height: 16)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(darkShimmer)
                            .frame(width: 48, height: 16)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 18)
                    .frame(minHeight: 46)
                    .background(Color.octocatSurface)

                    Divider().opacity(0.4)

                    SkeletonMasonryGrid(rowCount: 2)
                        .padding(.bottom, 28)
                        .frame(maxWidth: .infinity, minHeight: 520, alignment: .top)
                        .background(Color.octocatProfileCanvas)
                }
                .clipShape(sheetShape)
            }
        }
        .background(alignment: .top) {
            backdrop()
                .frame(height: 520)
                .frame(maxWidth: .infinity)
                .clipped()
                .ignoresSafeArea(edges: .top)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                isAnimating = true
            }
        }
    }
}

/// 详情页 README 区域骨架屏
struct ReadmeSkeletonView: View {
    @State private var isAnimating = false

    private var shimmerColor: Color {
        Color.gray.opacity(isAnimating ? 0.14 : 0.24)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RoundedRectangle(cornerRadius: 4)
                .fill(shimmerColor)
                .frame(width: 150, height: 18)

            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(shimmerColor)
                    .frame(height: 13)
                    .frame(maxWidth: .infinity)
                RoundedRectangle(cornerRadius: 3)
                    .fill(shimmerColor)
                    .frame(height: 13)
                    .frame(maxWidth: .infinity)
                RoundedRectangle(cornerRadius: 3)
                    .fill(shimmerColor)
                    .frame(width: 220, height: 13)
            }

            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(shimmerColor)
                .frame(height: 96)
                .frame(maxWidth: .infinity)

            RoundedRectangle(cornerRadius: 4)
                .fill(shimmerColor)
                .frame(width: 110, height: 16)
                .padding(.top, 4)

            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(shimmerColor)
                    .frame(height: 13)
                    .frame(maxWidth: .infinity)
                RoundedRectangle(cornerRadius: 3)
                    .fill(shimmerColor)
                    .frame(width: 180, height: 13)
            }
        }
        .padding(.vertical, 6)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                isAnimating = true
            }
        }
    }
}
