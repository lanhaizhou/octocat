import SwiftUI

struct UserActivityTimelineView: View {
    let activities: [UserActivityItem]
    let showActor: Bool
    var loadingRepositoryFullName: String? = nil
    let onSelectRepository: (UserActivityItem) -> Void

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(activities.enumerated(), id: \.element.id) { index, item in
                timelineRow(
                    item: item,
                    isFirst: index == 0,
                    isLast: index == activities.count - 1
                )
            }
        }
        .background(
            Color.octocatSurface,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .padding(.horizontal, 12)
        .padding(.top, 10)
    }

    private func timelineRow(item: UserActivityItem, isFirst: Bool, isLast: Bool) -> some View {
        let style = iconStyle(for: item.kind)
        let isLoadingRepo = loadingRepositoryFullName?.caseInsensitiveCompare(item.repoFullName) == .orderedSame

        return HStack(alignment: .top, spacing: 10) {
            iconBadge(style: style)
                .padding(.top, 12)

            VStack(alignment: .leading, spacing: 7) {
                headerRow(item: item)
                repositoryCardButton(item: item, isLoading: isLoadingRepo)
            }
            .padding(.top, 12)
            .padding(.bottom, isLast ? 14 : 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 12)
        .padding(.trailing, 12)
        .background(alignment: .leading) {
            VStack(spacing: 0) {
                Color.primary.opacity(isFirst ? 0 : 0.09)
                    .frame(width: 1.5, height: 24)
                Color.primary.opacity(isLast ? 0 : 0.09)
                    .frame(width: 1.5)
                    .frame(maxHeight: .infinity)
            }
            .padding(.leading, 23.25)
        }
        .overlay(alignment: .bottom) {
            if !isLast {
                Divider()
                    .opacity(0.35)
                    .padding(.leading, 46)
            }
        }
    }

    private func iconBadge(style: (symbol: String, color: Color)) -> some View {
        ZStack {
            Circle()
                .fill(Color.octocatSurface)
            Circle()
                .fill(style.color.opacity(0.14))
            Image(systemName: style.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(style.color)
        }
        .frame(width: 24, height: 24)
    }

    private func headerRow(item: UserActivityItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if showActor {
                NavigationLink(
                    value: UserProfileRoute(
                        login: item.actorLogin,
                        avatarURL: item.actorAvatarURL
                    )
                ) {
                    HStack(spacing: 4) {
                        actorAvatar(url: item.actorAvatarURL, login: item.actorLogin)
                        Text(item.actorLogin)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Text(item.actionText)
                .font(.system(size: 12.5, weight: showActor ? .regular : .medium))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            Spacer(minLength: 6)

            if let relativeTime = item.relativeTimeText {
                Text(relativeTime)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .layoutPriority(1)
            }
        }
    }

    private func repositoryCardButton(item: UserActivityItem, isLoading: Bool) -> some View {
        Button {
            onSelectRepository(item)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(item.repoFullName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 6)

                    if isLoading {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                }

                if let detail = item.detailText, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .lineSpacing(2)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            Color.octocatProfileCanvas,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(loadingRepositoryFullName != nil)
    }

    private func actorAvatar(url: URL?, login: String) -> some View {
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
        .frame(width: 16, height: 16)
        .clipShape(Circle())
    }

    private func iconStyle(for kind: UserActivityKind) -> (symbol: String, color: Color) {
        switch kind {
        case .push:
            return ("arrow.up.circle.fill", Color(red: 0.16, green: 0.56, blue: 0.90))
        case .star:
            return ("star.fill", Color(red: 0.94, green: 0.67, blue: 0.12))
        case .fork:
            return ("tuningfork", Color(red: 0.34, green: 0.62, blue: 0.72))
        case .create:
            return ("plus.circle.fill", Color(red: 0.18, green: 0.68, blue: 0.42))
        case .delete:
            return ("minus.circle.fill", Color(red: 0.88, green: 0.32, blue: 0.32))
        case .release:
            return ("tag.fill", Color(red: 0.95, green: 0.42, blue: 0.22))
        case .pullRequest:
            return ("arrow.triangle.branch", Color(red: 0.18, green: 0.68, blue: 0.42))
        case .pullRequestMerged:
            return ("arrow.triangle.merge", Color(red: 0.56, green: 0.36, blue: 0.86))
        case .pullRequestReview:
            return ("checkmark.bubble.fill", Color(red: 0.56, green: 0.36, blue: 0.86))
        case .issue:
            return ("exclamationmark.circle.fill", Color(red: 0.20, green: 0.66, blue: 0.46))
        case .comment:
            return ("bubble.left.fill", Color(red: 0.42, green: 0.48, blue: 0.58))
        case .publicize:
            return ("globe", Color(red: 0.12, green: 0.62, blue: 0.76))
        case .member:
            return ("person.badge.plus", Color(red: 0.90, green: 0.50, blue: 0.20))
        case .wiki:
            return ("book.pages", Color(red: 0.44, green: 0.50, blue: 0.60))
        }
    }
}

struct ActivityTimelineSkeletonView: View {
    @State private var isAnimating = false

    private let headerWidths: [CGFloat] = [132, 96, 148, 112, 128, 104]
    private let repoWidths: [CGFloat] = [176, 152, 198, 164, 184, 142]

    private var shimmerColor: Color {
        Color.gray.opacity(isAnimating ? 0.14 : 0.24)
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<6, id: \.self) { index in
                skeletonRow(index: index, isFirst: index == 0, isLast: index == 5)
            }
        }
        .background(
            Color.octocatSurface,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                isAnimating = true
            }
        }
    }

    private func skeletonRow(index: Int, isFirst: Bool, isLast: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(shimmerColor)
                .frame(width: 24, height: 24)
                .padding(.top, 12)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(shimmerColor)
                        .frame(width: headerWidths[index % headerWidths.count], height: 11)
                    Spacer()
                    RoundedRectangle(cornerRadius: 3)
                        .fill(shimmerColor)
                        .frame(width: 38, height: 10)
                }

                RoundedRectangle(cornerRadius: 4)
                    .fill(shimmerColor)
                    .frame(width: repoWidths[index % repoWidths.count], height: 14)

                if index.isMultiple(of: 2) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(shimmerColor.opacity(0.6))
                        .frame(height: 32)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.top, 12)
            .padding(.bottom, isLast ? 14 : 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 12)
        .padding(.trailing, 12)
        .background(alignment: .leading) {
            VStack(spacing: 0) {
                Color.primary.opacity(isFirst ? 0 : 0.09)
                    .frame(width: 1.5, height: 24)
                Color.primary.opacity(isLast ? 0 : 0.09)
                    .frame(width: 1.5)
                    .frame(maxHeight: .infinity)
            }
            .padding(.leading, 23.25)
        }
        .overlay(alignment: .bottom) {
            if !isLast {
                Divider()
                    .opacity(0.35)
                    .padding(.leading, 46)
            }
        }
    }
}
