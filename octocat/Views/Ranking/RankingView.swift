import SwiftUI

struct RankingView: View {
    private enum RankingPeriod: Int, CaseIterable, Identifiable {
        case week = 7
        case month = 30

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .week: return "近 7 天"
            case .month: return "近 30 天"
            }
        }
    }

    @Bindable var viewModel: RankingViewModel
    @State private var scrollPosition = ScrollPosition(edge: .top)
    @Namespace private var tabNamespace

    var body: some View {
        let days = viewModel.selectedDays
        VStack(spacing: 0) {
            topPeriodBar
            Divider().opacity(0.35)
            rankingBody(for: days)
        }
        .background(Color.octocatProfileCanvas.ignoresSafeArea())
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #else
        .navigationTitle("热榜")
        #endif
        .task(id: viewModel.selectedDays) {
            await viewModel.loadIfNeeded(for: days)
        }
        .onChange(of: viewModel.selectedDays) { _, _ in
            scrollPosition.scrollTo(edge: .top)
        }
    }

    // MARK: - Top Period Tab Bar

    private var topPeriodBar: some View {
        HStack(spacing: 28) {
            ForEach(RankingPeriod.allCases) { period in
                let isSelected = viewModel.selectedDays == period.rawValue
                Button {
                    if isSelected {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            scrollPosition.scrollTo(edge: .top)
                        }
                    } else {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                            viewModel.selectedDays = period.rawValue
                        }
                    }
                } label: {
                    VStack(spacing: 4) {
                        Text(period.title)
                            .font(.system(size: isSelected ? 16.5 : 16, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? Color.primary : Color.secondary)

                        if isSelected {
                            Capsule()
                                .fill(Color.octocatAccentRed)
                                .frame(width: 24, height: 2.5)
                                .matchedGeometryEffect(id: "RankingTabUnderline", in: tabNamespace)
                        } else {
                            Color.clear
                                .frame(width: 24, height: 2.5)
                        }
                    }
                    .padding(.top, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 44)
        .background(Color.octocatSurface)
    }

    // MARK: - Body

    @ViewBuilder
    private func rankingBody(for days: Int) -> some View {
        Group {
            if let repositories = viewModel.repositories(for: days) {
                if repositories.isEmpty {
                    ContentUnavailableView {
                        Label("暂无上榜项目", systemImage: "flame")
                    } description: {
                        Text(viewModel.errorMessage(for: days) ?? "稍后再来看看")
                    } actions: {
                        Button("刷新") { Task { await viewModel.refresh(for: days) } }
                    }
                } else {
                    ScrollView {
                        if let message = viewModel.errorMessage(for: days) {
                            Label(message, systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding()
                        }
                        LazyVStack(spacing: 0) {
                            ForEach(repositories.enumerated(), id: \.element.id) { index, repo in
                                if index > 0 {
                                    Divider()
                                        .opacity(0.45)
                                        .padding(.leading, 46)
                                }
                                row(repository: repo, rank: index + 1)
                            }
                        }
                        .background(
                            Color.octocatSurface,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .padding(.horizontal, 12)
                        .padding(.top, 10)
                        .padding(.bottom, 20)
                    }
                    .scrollPosition($scrollPosition)
                    .refreshable {
                        await viewModel.refresh(for: days)
                    }
                }
            } else if let errorMessage = viewModel.errorMessage(for: days) {
                ContentUnavailableView {
                    Label("热榜加载失败", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("重试") {
                        Task { await viewModel.retry(for: days) }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.octocatAccentRed)
                }
            } else {
                RankingSkeletonListView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Ranking Row

    private func row(repository: Repository, rank: Int) -> some View {
        let trimmedDescription = repository.description?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasDescription = !(trimmedDescription?.isEmpty ?? true)

        return HStack(alignment: .top, spacing: 8) {
            NavigationLink(value: repository) {
                rankLabel(rank)
                    .frame(width: 28)
                    .padding(.top, 1)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 5) {
                NavigationLink(value: repository) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(repository.name)
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if hasDescription, let description = trimmedDescription {
                            Text(description)
                                .font(.system(size: 13.5))
                                .foregroundStyle(.secondary)
                                .lineSpacing(2)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                HStack(spacing: 6) {
                    NavigationLink(
                        value: UserProfileRoute(
                            login: repository.owner.login,
                            avatarURL: repository.owner.avatarURL
                        )
                    ) {
                        HStack(spacing: 4) {
                            authorAvatar(url: repository.owner.avatarURL, login: repository.owner.login)
                            Text(repository.owner.login)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("查看发布者主页")

                    if let language = repository.language, !language.isEmpty {
                        HStack(spacing: 3.5) {
                            Circle()
                                .fill(LanguageTheme.theme(for: language).badgeColor)
                                .frame(width: 6.5, height: 6.5)
                            Text(language)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 8)

                    RepoStarButton(repository: repository)
                }
                .padding(.top, hasDescription ? 2 : 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 10)
        .padding(.trailing, 10)
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    private func rankLabel(_ rank: Int) -> some View {
        let color: Color
        let fontSize: CGFloat
        let weight: Font.Weight

        switch rank {
        case 1:
            color = Color.octocatAccentRed
            fontSize = 17
            weight = .heavy
        case 2:
            color = Color(red: 1.0, green: 0.45, blue: 0.14)
            fontSize = 17
            weight = .heavy
        case 3:
            color = Color(red: 0.94, green: 0.67, blue: 0.14)
            fontSize = 17
            weight = .heavy
        default:
            color = .secondary.opacity(0.75)
            fontSize = 15
            weight = .semibold
        }

        return Text("\(rank)")
            .font(.system(size: fontSize, weight: weight, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(color)
    }

    private func authorAvatar(url: URL?, login: String) -> some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFill()
            default:
                Circle()
                    .fill(Color.gray.opacity(0.18))
                    .overlay {
                        Text(String(login.prefix(1)).uppercased())
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: 15, height: 15)
        .clipShape(Circle())
    }
}

// MARK: - Skeleton

private struct RankingSkeletonListView: View {
    @State private var isAnimating = false

    private let titleWidths: [CGFloat] = [132, 108, 156, 120, 144, 102, 138, 118]
    private let descSecondWidths: [CGFloat] = [184, 142, 204, 158, 174, 126, 192, 148]

    private var shimmerColor: Color {
        Color.gray.opacity(isAnimating ? 0.14 : 0.24)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(0..<8, id: \.self) { index in
                    if index > 0 {
                        Divider()
                            .opacity(0.45)
                            .padding(.leading, 46)
                    }
                    skeletonRow(index: index)
                }
            }
            .background(
                Color.octocatSurface,
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 20)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                isAnimating = true
            }
        }
    }

    private func skeletonRow(index: Int) -> some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 4)
                .fill(shimmerColor)
                .frame(width: 18, height: 17)
                .frame(width: 28)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 6) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(shimmerColor)
                    .frame(width: titleWidths[index % titleWidths.count], height: 15)

                VStack(alignment: .leading, spacing: 5) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(shimmerColor)
                        .frame(height: 12)
                        .frame(maxWidth: .infinity)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(shimmerColor)
                        .frame(width: descSecondWidths[index % descSecondWidths.count], height: 12)
                }

                HStack(spacing: 6) {
                    Circle()
                        .fill(shimmerColor)
                        .frame(width: 15, height: 15)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(shimmerColor)
                        .frame(width: 64, height: 10)
                    Circle()
                        .fill(shimmerColor)
                        .frame(width: 6.5, height: 6.5)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(shimmerColor)
                        .frame(width: 44, height: 10)

                    Spacer(minLength: 8)

                    RoundedRectangle(cornerRadius: 3)
                        .fill(shimmerColor)
                        .frame(width: 42, height: 12)
                }
                .padding(.top, 4)
                .padding(.bottom, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 10)
        .padding(.trailing, 10)
        .padding(.top, 12)
        .padding(.bottom, 6)
    }
}
