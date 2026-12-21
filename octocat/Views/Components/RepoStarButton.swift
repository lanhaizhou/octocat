import SwiftUI

struct RepoStarButton: View {
    enum Style {
        case standard
        case card
    }

    let repository: Repository
    var style: Style = .standard

    @Environment(StarStore.self) private var starStore

    var body: some View {
        let isStarred = starStore.isStarred(repository)
        let isPending = starStore.isPending(repository)
        Button {
            starStore.toggleStar(repository)
        } label: {
            switch style {
            case .standard:
                HStack(spacing: 4) {
                    Image(systemName: isStarred ? "star.fill" : "star")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(isStarred ? Color.orange : .secondary)
                        .symbolEffect(.bounce, value: isStarred)
                    Text(starStore.formattedStarCount(for: repository))
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                .contentShape(Rectangle())

            case .card:
                HStack(spacing: 3) {
                    Image(systemName: isStarred ? "star.fill" : "star")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(isStarred ? Color.octocatAccentRed : .secondary)
                        .symbolEffect(.bounce, value: isStarred)
                    Text(starStore.formattedStarCount(for: repository))
                        .font(.system(size: 11, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 6)
                .frame(minHeight: 28, alignment: .trailing)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .disabled(isPending)
        .opacity(isPending ? 0.5 : 1)
        .accessibilityLabel(isStarred ? "取消 Star \(repository.name)" : "Star \(repository.name)")
        .accessibilityValue("GitHub 上有 \(starStore.displayedStarCount(for: repository)) 个 Star")
        .accessibilityHint(starStore.isGitHubSyncEnabled ? "将同步到 GitHub 账号" : "仅保存在本机")
    }
}
