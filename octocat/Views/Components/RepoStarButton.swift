import SwiftUI

struct RepoStarButton: View {
    let repository: Repository

    @Environment(AuthStore.self) private var authStore
    @Environment(StarStore.self) private var starStore

    var body: some View {
        let isStarred = starStore.isStarred(repository)
        let isPending = starStore.isPending(repository)
        Button {
            guard authStore.requireAuthentication(for: .star) else { return }
            starStore.toggleStar(repository)
        } label: {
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
        .buttonStyle(.plain)
        .disabled(isPending)
        .opacity(isPending ? 0.5 : 1)
        .accessibilityLabel(isStarred ? "取消 Star \(repository.name)" : "Star \(repository.name)")
        .accessibilityValue("GitHub 上有 \(starStore.displayedStarCount(for: repository)) 个 Star")
        .accessibilityHint(authStore.isAuthenticated ? "将同步到 GitHub 账号" : "打开 GitHub 登录页")
    }
}
