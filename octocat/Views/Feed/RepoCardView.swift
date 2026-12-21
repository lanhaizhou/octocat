import SwiftUI

/// 小红书风格双列瀑布流单张仓库卡片
struct RepoCardView: View {
    let repository: Repository
    var activityBadge: FollowingActivityBadge? = nil
    var hideActorLoginInBadge: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NavigationLink(value: repository) {
                VStack(alignment: .leading, spacing: 0) {
                    RepoCoverView(repository: repository, style: .feedCard)

                    VStack(alignment: .leading, spacing: 7) {
                        if let badge = activityBadge {
                            activityBadgeRow(badge)
                        }

                        Text(repository.cardHeadline)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineSpacing(2)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 4) {
                NavigationLink(
                    value: UserProfileRoute(
                        login: repository.owner.login,
                        avatarURL: repository.owner.avatarURL
                    )
                ) {
                    HStack(spacing: 5) {
                        authorAvatar
                        Text(repository.owner.login)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("查看发布者主页")

                Spacer(minLength: 4)

                RepoStarButton(repository: repository, style: .card)
            }
            .padding(.leading, 8)
            .padding(.trailing, 6)
            .padding(.bottom, 4)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .background(Color.octocatSurface)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .shadow(color: .black.opacity(0.03), radius: 2, x: 0, y: 1)
    }

    private func activityBadgeRow(_ badge: FollowingActivityBadge) -> some View {
        HStack(spacing: 4) {
            if !hideActorLoginInBadge {
                badgeActorAvatar(url: badge.actorAvatarURL, login: badge.actorLogin)
                Text("\(badge.actorLogin) \(badge.actionText)")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text(badge.actionText)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if let timeText = badge.relativeTimeText {
                Text("· \(timeText)")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .layoutPriority(1)
            }

            Spacer(minLength: 0)
        }
    }

    private func badgeActorAvatar(url: URL?, login: String) -> some View {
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
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: 13, height: 13)
        .clipShape(Circle())
    }

    private var authorAvatar: some View {
        AsyncImage(url: repository.owner.avatarURL) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFill()
            default:
                Circle()
                    .fill(Color.gray.opacity(0.18))
                    .overlay {
                        Text(String(repository.owner.login.prefix(1)).uppercased())
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: 16, height: 16)
        .clipShape(Circle())
    }
}
