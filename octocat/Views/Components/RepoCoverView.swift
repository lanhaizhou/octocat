import SwiftUI

enum RepoCoverStyle {
    case detailBanner
    case feedCard
}

/// 仓库封面图：详情页保持 2:1 Open Graph 横幅；首页瀑布流按确定性变体呈现小红书式错落封面
struct RepoCoverView: View {
    let repository: Repository
    var cornerRadius: CGFloat = 0
    var style: RepoCoverStyle = .detailBanner

    @Environment(\.colorScheme) private var colorScheme
    @State private var isShimmering = false

    private var theme: LanguageTheme {
        LanguageTheme.theme(for: repository.language)
    }

    var body: some View {
        switch style {
        case .detailBanner:
            detailBannerContent
        case .feedCard:
            feedCardContent
        }
    }

    // MARK: - Detail 2:1 Banner (unchanged for RepoDetailView)

    private var detailBannerContent: some View {
        Color.clear
            .aspectRatio(2, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay {
                AsyncImage(url: repository.openGraphImageURL, transaction: Transaction(animation: .easeInOut(duration: 0.25))) { phase in
                    switch phase {
                    case .empty:
                        skeletonPlaceholder
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFit()
                            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                            .clipped()
                    case .failure:
                        fallbackTypographyCover
                    @unknown default:
                        fallbackTypographyCover
                    }
                }
            }
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    // MARK: - Xiaohongshu Feed Card Covers

    private var feedCardContent: some View {
        Color.clear
            .aspectRatio(repository.feedCoverAspectRatio, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay {
                switch repository.feedCoverVariant {
                case .pastelQuote(let paletteIndex):
                    pastelQuoteCover(paletteIndex: paletteIndex)
                case .darkPoster(let accentIndex):
                    darkPosterCover(accentIndex: accentIndex)
                case .openGraph:
                    openGraphFeedCover
                }
            }
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private func pastelQuoteCover(paletteIndex: Int) -> some View {
        let palette = pastelPalette(at: paletteIndex)
        let quoteText: String = {
            let trimmed = (repository.description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? repository.name : trimmed
        }()
        let highlightLabel: String = {
            if let language = repository.language, !language.isEmpty {
                return language
            }
            return repository.name
        }()

        return ZStack(alignment: .topLeading) {
            palette.background

            VStack(alignment: .leading, spacing: 0) {
                Text("“")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .foregroundStyle(palette.accent.opacity(colorScheme == .dark ? 0.50 : 0.36))
                    .offset(x: -2, y: -6)
                    .frame(height: 28, alignment: .topLeading)

                Spacer(minLength: 6)

                Text(quoteText)
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.92) : Color(red: 0.16, green: 0.17, blue: 0.21))
                    .lineSpacing(4.5)
                    .lineLimit(5)
                    .minimumScaleFactor(0.78)
                    .multilineTextAlignment(.leading)

                // 小红书笔记式柔和荧光笔底纹标签
                Text(highlightLabel)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.86) : Color(red: 0.22, green: 0.23, blue: 0.27))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(palette.highlighter)
                            .frame(height: 7)
                    }
                    .padding(.top, 10)

                Spacer(minLength: 8)

                HStack {
                    Spacer()
                    Text(repository.owner.login)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(palette.accent.opacity(colorScheme == .dark ? 0.65 : 0.55))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 12)
        }
    }

    private func darkPosterCover(accentIndex: Int) -> some View {
        let glowColor = darkPosterAccent(at: accentIndex)

        return ZStack(alignment: .topLeading) {
            Color(red: 0.09, green: 0.10, blue: 0.13)

            // 柔和径向光晕
            RadialGradient(
                colors: [glowColor.opacity(0.38), Color.clear],
                center: .topTrailing,
                startRadius: 10,
                endRadius: 170
            )

            RadialGradient(
                colors: [theme.secondary.opacity(0.18), Color.clear],
                center: .bottomLeading,
                startRadius: 10,
                endRadius: 140
            )

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Spacer()
                    cornerBadgePill(
                        text: repository.language ?? repository.formattedStars,
                        dotColor: repository.language != nil ? theme.badgeColor : .orange,
                        fillOpacity: 0.16
                    )
                }

                Spacer(minLength: 4)

                Text(repository.name)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)

                if let description = repository.displayDescription {
                    Text(description)
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(.white.opacity(0.76))
                        .lineSpacing(2.5)
                        .lineLimit(3)
                }

                Spacer(minLength: 6)

                Text(repository.fullName)
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.48))
                    .lineLimit(1)
            }
            .padding(12)
        }
    }

    private var openGraphFeedCover: some View {
        ZStack(alignment: .topTrailing) {
            Color.octocatSurface

            AsyncImage(url: repository.openGraphImageURL, transaction: Transaction(animation: .easeInOut(duration: 0.25))) { phase in
                switch phase {
                case .empty:
                    skeletonPlaceholder
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFit()
                case .failure:
                    darkPosterCover(accentIndex: abs(repository.id) % 4)
                @unknown default:
                    darkPosterCover(accentIndex: abs(repository.id) % 4)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            if let language = repository.language, !language.isEmpty {
                cornerBadgePill(
                    text: language,
                    dotColor: theme.badgeColor,
                    fillOpacity: 0.44
                )
                .padding(6)
            }
        }
    }

    private func cornerBadgePill(text: String, dotColor: Color, fillOpacity: Double) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(dotColor)
                .frame(width: 5.5, height: 5.5)
            Text(text)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .padding(.horizontal, 6.5)
        .padding(.vertical, 3)
        .background(Color.black.opacity(fillOpacity), in: Capsule())
    }

    // MARK: - Palettes

    private struct PastelPalette {
        let background: Color
        let accent: Color
        let highlighter: Color
    }

    private func pastelPalette(at index: Int) -> PastelPalette {
        if colorScheme == .dark {
            let darkPalettes: [PastelPalette] = [
                PastelPalette(
                    background: Color(red: 0.16, green: 0.17, blue: 0.24),
                    accent: Color(red: 0.67, green: 0.69, blue: 0.90),
                    highlighter: Color(red: 0.44, green: 0.56, blue: 0.30).opacity(0.65)
                ),
                PastelPalette(
                    background: Color(red: 0.22, green: 0.18, blue: 0.14),
                    accent: Color(red: 0.88, green: 0.68, blue: 0.48),
                    highlighter: Color(red: 0.68, green: 0.49, blue: 0.25).opacity(0.65)
                ),
                PastelPalette(
                    background: Color(red: 0.14, green: 0.20, blue: 0.18),
                    accent: Color(red: 0.52, green: 0.78, blue: 0.66),
                    highlighter: Color(red: 0.28, green: 0.54, blue: 0.43).opacity(0.65)
                ),
                PastelPalette(
                    background: Color(red: 0.14, green: 0.19, blue: 0.24),
                    accent: Color(red: 0.54, green: 0.74, blue: 0.92),
                    highlighter: Color(red: 0.28, green: 0.48, blue: 0.68).opacity(0.65)
                ),
                PastelPalette(
                    background: Color(red: 0.22, green: 0.16, blue: 0.19),
                    accent: Color(red: 0.88, green: 0.60, blue: 0.68),
                    highlighter: Color(red: 0.65, green: 0.34, blue: 0.44).opacity(0.65)
                )
            ]
            return darkPalettes[index % darkPalettes.count]
        }

        let lightPalettes: [PastelPalette] = [
            // Soft lavender (#ECEFF9)
            PastelPalette(
                background: Color(red: 0.925, green: 0.937, blue: 0.976),
                accent: Color(red: 0.56, green: 0.55, blue: 0.75),
                highlighter: Color(red: 0.80, green: 0.92, blue: 0.62)
            ),
            // Warm cream (#FBF4EC)
            PastelPalette(
                background: Color(red: 0.984, green: 0.957, blue: 0.925),
                accent: Color(red: 0.75, green: 0.58, blue: 0.42),
                highlighter: Color(red: 0.98, green: 0.86, blue: 0.55)
            ),
            // Soft mint (#ECF6F1)
            PastelPalette(
                background: Color(red: 0.925, green: 0.965, blue: 0.945),
                accent: Color(red: 0.38, green: 0.64, blue: 0.52),
                highlighter: Color(red: 0.74, green: 0.92, blue: 0.80)
            ),
            // Pale sky (#ECF3FA)
            PastelPalette(
                background: Color(red: 0.925, green: 0.953, blue: 0.980),
                accent: Color(red: 0.38, green: 0.57, blue: 0.76),
                highlighter: Color(red: 0.74, green: 0.87, blue: 0.99)
            ),
            // Soft rose (#FAF0F3)
            PastelPalette(
                background: Color(red: 0.980, green: 0.941, blue: 0.953),
                accent: Color(red: 0.76, green: 0.46, blue: 0.56),
                highlighter: Color(red: 0.98, green: 0.79, blue: 0.85)
            )
        ]
        return lightPalettes[index % lightPalettes.count]
    }

    private func darkPosterAccent(at index: Int) -> Color {
        let accents: [Color] = [
            theme.primary,
            Color(red: 0.34, green: 0.62, blue: 0.96),
            Color(red: 0.24, green: 0.78, blue: 0.56),
            Color(red: 0.92, green: 0.52, blue: 0.26)
        ]
        return accents[index % accents.count]
    }

    // MARK: - Placeholders

    private var skeletonPlaceholder: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color.gray.opacity(isShimmering ? 0.14 : 0.22),
                    Color.gray.opacity(isShimmering ? 0.24 : 0.12),
                    Color.gray.opacity(isShimmering ? 0.14 : 0.22)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "photo")
                .font(.title3)
                .foregroundStyle(.gray.opacity(0.35))
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                isShimmering = true
            }
        }
    }

    private var fallbackTypographyCover: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: [theme.primary, theme.secondary],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Circle()
                .fill(.white.opacity(0.14))
                .frame(width: 110, height: 110)
                .offset(x: 90, y: -60)

            Circle()
                .fill(.black.opacity(0.08))
                .frame(width: 72, height: 72)
                .offset(x: -24, y: 24)

            VStack(alignment: .leading, spacing: 6) {
                Spacer(minLength: 4)

                Text(repository.owner.login)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(1)

                Text(repository.name)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .padding(12)
        }
    }
}
