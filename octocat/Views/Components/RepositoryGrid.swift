import SwiftUI

struct RepositoryGrid: View {
    let repositories: [Repository]
    var onAppearRepository: ((Repository) -> Void)? = nil

    var body: some View {
        let columns = masonryColumns
        HStack(alignment: .top, spacing: 5) {
            column(columns.left)
            column(columns.right)
        }
        .padding(.horizontal, 5)
        .padding(.top, 5)
        .padding(.bottom, 8)
    }

    private func column(_ items: [Repository]) -> some View {
        LazyVStack(spacing: 6) {
            ForEach(items) { repo in
                RepoCardView(repository: repo)
                    .onAppear { onAppearRepository?(repo) }
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity)
    }

    /// 按估算高度均衡分配到左右两列，形成小红书式双列错落瀑布流
    private var masonryColumns: (left: [Repository], right: [Repository]) {
        var left: [Repository] = []
        var right: [Repository] = []
        var leftWeight: Double = 0
        var rightWeight: Double = 0

        for repo in repositories {
            if leftWeight <= rightWeight {
                left.append(repo)
                leftWeight += repo.estimatedLayoutWeight
            } else {
                right.append(repo)
                rightWeight += repo.estimatedLayoutWeight
            }
        }
        return (left, right)
    }
}

struct FollowingFeedGrid: View {
    let items: [FollowingFeedItem]
    var hideActorLogin: Bool = false

    var body: some View {
        let columns = masonryColumns
        HStack(alignment: .top, spacing: 5) {
            column(columns.left)
            column(columns.right)
        }
        .padding(.horizontal, 5)
        .padding(.top, 5)
        .padding(.bottom, 8)
    }

    private func column(_ columnItems: [FollowingFeedItem]) -> some View {
        LazyVStack(spacing: 6) {
            ForEach(columnItems) { item in
                RepoCardView(
                    repository: item.repository,
                    activityBadge: item.badge,
                    hideActorLoginInBadge: hideActorLogin
                )
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity)
    }

    private var masonryColumns: (left: [FollowingFeedItem], right: [FollowingFeedItem]) {
        var left: [FollowingFeedItem] = []
        var right: [FollowingFeedItem] = []
        var leftWeight: Double = 0
        var rightWeight: Double = 0

        for item in items {
            let weight = item.repository.estimatedLayoutWeight + 20.0
            if leftWeight <= rightWeight {
                left.append(item)
                leftWeight += weight
            } else {
                right.append(item)
                rightWeight += weight
            }
        }
        return (left, right)
    }
}
