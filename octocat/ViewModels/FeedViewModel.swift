import Foundation
import Observation

@Observable
final class FeedViewModel {
    var selectedTopTab: HomeFeedTab = .discover
    var selectedCategory: FeedCategory = .recommended
    var searchText: String = ""
    private(set) var activeSearchKeyword: String = ""

    private(set) var repositories: [Repository] = []
    private(set) var isLoading: Bool = false
    private(set) var isLoadingMore: Bool = false
    private(set) var hasMorePages: Bool = true
    private(set) var errorMessage: String?
    private(set) var isRateLimited: Bool = false
    private(set) var refreshBannerMessage: String?

    // MARK: - Following Feed State

    private(set) var followingUsers: [FollowingUser] = []
    var selectedFollowingLogin: String? = nil
    private(set) var followingItems: [FollowingFeedItem] = []
    private(set) var isLoadingFollowing: Bool = false
    private(set) var isLoadingSelectedUser: Bool = false
    private(set) var followingErrorMessage: String?
    private(set) var hasLoadedFollowing: Bool = false

    var hasGitHubToken: Bool {
        GitHubAPIService.hasToken
    }

    var displayedFollowingItems: [FollowingFeedItem] {
        guard let login = selectedFollowingLogin else {
            return followingItems
        }
        if let cached = userFollowingItemsCache[login.lowercased()] {
            return cached
        }
        return followingItems.filter {
            $0.badge.actorLogin.caseInsensitiveCompare(login) == .orderedSame
        }
    }

    private struct CachedCategoryState {
        let repositories: [Repository]
        let currentPage: Int
        let lastTotalCount: Int
        let visitedRefreshPages: Set<Int>
        let hasMorePages: Bool
    }

    private var currentPage: Int = 1
    private var lastTotalCount: Int = 0
    private var visitedRefreshPages: Set<Int> = []
    private var categoryCache: [FeedCategory: CachedCategoryState] = [:]
    private let pageSize: Int = 20
    private var activeTask: Task<Void, Never>?
    private var bannerDismissTask: Task<Void, Never>?
    private var currentUserLogin: String?
    private var hydratedRepoCache: [String: Repository] = [:]
    private var userFollowingItemsCache: [String: [FollowingFeedItem]] = [:]
    private var followingTask: Task<Void, Never>?
    private var userFilterTask: Task<Void, Never>?
    private let apiService: GitHubAPIService

    init(apiService: GitHubAPIService = .shared) {
        self.apiService = apiService
    }

    var isSearching: Bool {
        !activeSearchKeyword.isEmpty
    }

    func loadInitialIfNeeded() {
        guard repositories.isEmpty, !isLoading, errorMessage == nil else { return }
        reloadFeed()
    }

    func selectTopTab(_ tab: HomeFeedTab) {
        guard selectedTopTab != tab || isSearching else { return }
        let wasSearching = isSearching
        if !wasSearching && selectedTopTab == .discover {
            saveCurrentCategoryCache()
        }
        selectedTopTab = tab
        searchText = ""
        activeSearchKeyword = ""
        if tab == .discover {
            if wasSearching {
                if !restoreCategoryCache(for: selectedCategory) {
                    resetRefreshState()
                    reloadFeed()
                }
            } else if repositories.isEmpty {
                reloadFeed()
            }
        } else if tab == .following {
            loadFollowingIfNeeded()
        }
    }

    // MARK: - Following Feed Actions

    func loadFollowingIfNeeded() {
        guard hasGitHubToken, !hasLoadedFollowing, !isLoadingFollowing else { return }
        reloadFollowing()
    }

    func reloadFollowing() {
        followingTask?.cancel()
        followingTask = Task {
            await fetchFollowingFeed(isPullToRefresh: false)
        }
    }

    func refreshFollowing() async {
        followingTask?.cancel()
        userFilterTask?.cancel()
        userFollowingItemsCache.removeAll()

        let task = Task {
            await fetchFollowingFeed(isPullToRefresh: true)
            if let selected = selectedFollowingLogin {
                await fetchFeedForFollowedUser(login: selected)
            }
        }
        followingTask = task
        await task.value
    }

    func selectFollowingUser(_ login: String?) {
        if let login,
           let current = selectedFollowingLogin,
           current.caseInsensitiveCompare(login) == .orderedSame {
            selectedFollowingLogin = nil
        } else {
            selectedFollowingLogin = login
        }

        userFilterTask?.cancel()
        if let target = selectedFollowingLogin,
           userFollowingItemsCache[target.lowercased()] == nil {
            userFilterTask = Task {
                await fetchFeedForFollowedUser(login: target)
            }
        }
    }

    func selectCategory(_ category: FeedCategory) {
        guard selectedCategory != category || selectedTopTab != .discover || isSearching else { return }
        if !isSearching && selectedTopTab == .discover {
            saveCurrentCategoryCache()
        }
        selectedTopTab = .discover
        selectedCategory = category
        searchText = ""
        activeSearchKeyword = ""
        if restoreCategoryCache(for: category) {
            return
        }
        resetRefreshState()
        reloadFeed()
    }

    func submitSearch() {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !isSearching && selectedTopTab == .discover {
            saveCurrentCategoryCache()
        }
        activeSearchKeyword = trimmed
        resetRefreshState()
        reloadFeed()
    }

    func clearSearch() {
        searchText = ""
        guard !activeSearchKeyword.isEmpty else { return }
        activeSearchKeyword = ""
        if restoreCategoryCache(for: selectedCategory) {
            return
        }
        resetRefreshState()
        reloadFeed()
    }

    func reloadFeed() {
        activeTask?.cancel()
        activeTask = Task {
            await fetchFirstPage()
        }
    }

    func refresh() async {
        activeTask?.cancel()
        let task = Task {
            await fetchRefreshBatch()
        }
        activeTask = task
        await task.value
    }

    func loadMoreIfNeeded(currentItem: Repository) {
        guard !isLoading, !isLoadingMore, hasMorePages, errorMessage == nil else { return }
        let thresholdIndex = max(0, repositories.count - 4)
        guard let currentIndex = repositories.firstIndex(where: { $0.id == currentItem.id }),
              currentIndex >= thresholdIndex
        else {
            return
        }

        Task {
            await fetchNextPage()
        }
    }

    private var currentQuery: String {
        if !activeSearchKeyword.isEmpty {
            return activeSearchKeyword
        }
        return selectedCategory.searchQuery
    }

    private func saveCurrentCategoryCache() {
        guard !isSearching, !repositories.isEmpty else { return }
        categoryCache[selectedCategory] = CachedCategoryState(
            repositories: repositories,
            currentPage: currentPage,
            lastTotalCount: lastTotalCount,
            visitedRefreshPages: visitedRefreshPages,
            hasMorePages: hasMorePages
        )
    }

    private func restoreCategoryCache(for category: FeedCategory) -> Bool {
        guard let cached = categoryCache[category] else { return false }
        activeTask?.cancel()
        isLoading = false
        isLoadingMore = false
        errorMessage = nil
        isRateLimited = false
        repositories = cached.repositories
        currentPage = cached.currentPage
        lastTotalCount = cached.lastTotalCount
        visitedRefreshPages = cached.visitedRefreshPages
        hasMorePages = cached.hasMorePages
        bannerDismissTask?.cancel()
        refreshBannerMessage = nil
        return true
    }

    private func resetRefreshState() {
        lastTotalCount = 0
        visitedRefreshPages.removeAll()
        bannerDismissTask?.cancel()
        refreshBannerMessage = nil
    }

    private func showRefreshBanner(_ message: String) {
        bannerDismissTask?.cancel()
        refreshBannerMessage = message
        bannerDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            self?.refreshBannerMessage = nil
        }
    }

    private func fetchFirstPage(isPullToRefresh: Bool = false) async {
        if !isPullToRefresh {
            isLoading = true
        }
        errorMessage = nil
        isRateLimited = false
        currentPage = 1
        hasMorePages = true

        do {
            let response = try await apiService.searchRepositories(
                query: currentQuery,
                page: 1,
                perPage: pageSize
            )
            try Task.checkCancellation()

            repositories = response.items
            lastTotalCount = response.totalCount
            visitedRefreshPages = [1]
            hasMorePages = response.items.count >= pageSize && currentPage * pageSize < min(response.totalCount, 1000)
            saveCurrentCategoryCache()
        } catch is CancellationError {
            return
        } catch let apiError as GitHubAPIError {
            errorMessage = apiError.errorDescription
            isRateLimited = apiError.isRateLimit
        } catch {
            errorMessage = error.localizedDescription
            isRateLimited = false
        }

        isLoading = false
    }

    private func fetchRefreshBatch() async {
        errorMessage = nil
        isRateLimited = false

        let fallbackMax = isSearching ? 1 : 5
        let maxRefreshPage = lastTotalCount == 0
            ? fallbackMax
            : max(1, min(lastTotalCount / pageSize, 25))

        var candidates = (1...maxRefreshPage).filter {
            !visitedRefreshPages.contains($0) && $0 != currentPage
        }
        if candidates.isEmpty && maxRefreshPage > 1 {
            visitedRefreshPages = [currentPage]
            candidates = (1...maxRefreshPage).filter { $0 != currentPage }
        }
        let targetPage = candidates.randomElement() ?? 1

        do {
            let response = try await apiService.searchRepositories(
                query: currentQuery,
                page: targetPage,
                perPage: pageSize,
                bypassCache: true
            )
            try Task.checkCancellation()

            if !response.items.isEmpty {
                lastTotalCount = response.totalCount
                currentPage = targetPage
                visitedRefreshPages.insert(targetPage)
                repositories = response.items.shuffled()
                hasMorePages = response.items.count >= pageSize && currentPage * pageSize < min(response.totalCount, 1000)
                saveCurrentCategoryCache()
                showRefreshBanner("已为你推荐 \(response.items.count) 个新项目")
            }
        } catch is CancellationError {
            return
        } catch let apiError as GitHubAPIError {
            errorMessage = apiError.errorDescription
            isRateLimited = apiError.isRateLimit
        } catch {
            errorMessage = error.localizedDescription
            isRateLimited = false
        }
    }

    private func fetchNextPage() async {
        guard !isLoadingMore, hasMorePages else { return }
        isLoadingMore = true
        let nextPage = currentPage + 1

        do {
            let response = try await apiService.searchRepositories(
                query: currentQuery,
                page: nextPage,
                perPage: pageSize
            )
            try Task.checkCancellation()

            let existingIDs = Set(repositories.map(\.id))
            let newItems = response.items.filter { !existingIDs.contains($0.id) }
            repositories.append(contentsOf: newItems)
            lastTotalCount = response.totalCount
            currentPage = nextPage
            hasMorePages = response.items.count >= pageSize && nextPage * pageSize < min(response.totalCount, 1000)
            saveCurrentCategoryCache()
        } catch is CancellationError {
            isLoadingMore = false
            return
        } catch let apiError as GitHubAPIError {
            errorMessage = apiError.errorDescription
            isRateLimited = apiError.isRateLimit
        } catch {
            errorMessage = error.localizedDescription
        }

        isLoadingMore = false
    }

    // MARK: - Following Feed Fetching

    private func fetchFollowingFeed(isPullToRefresh: Bool) async {
        guard hasGitHubToken else {
            isLoadingFollowing = false
            followingErrorMessage = nil
            return
        }

        if !isPullToRefresh {
            isLoadingFollowing = true
        }
        followingErrorMessage = nil

        do {
            let login: String
            let fetchedFollowing: [FollowingUser]
            if let existingLogin = currentUserLogin {
                login = existingLogin
                fetchedFollowing = try await apiService.fetchFollowingUsers()
            } else {
                async let userTask = apiService.fetchCurrentUser()
                async let followingTask = apiService.fetchFollowingUsers()
                let (currentUser, following) = try await (userTask, followingTask)
                login = currentUser.login
                currentUserLogin = login
                fetchedFollowing = following
            }
            try Task.checkCancellation()

            followingUsers = fetchedFollowing
            if let selected = selectedFollowingLogin,
               !fetchedFollowing.contains(where: { $0.login.caseInsensitiveCompare(selected) == .orderedSame }) {
                selectedFollowingLogin = nil
            }

            guard !fetchedFollowing.isEmpty else {
                followingItems = []
                hasLoadedFollowing = true
                isLoadingFollowing = false
                return
            }

            let rawEvents = try await apiService.fetchReceivedEvents(username: login, perPage: 60)
            try Task.checkCancellation()

            let followingSet = Set(fetchedFollowing.map { $0.login.lowercased() })
            let followingByLogin = Dictionary(
                uniqueKeysWithValues: fetchedFollowing.map { ($0.login.lowercased(), $0) }
            )

            let validEvents = rawEvents.filter { $0.activityActionText != nil }
            let prioritizedEvents = validEvents.filter { followingSet.contains($0.actor.login.lowercased()) }
            let candidateEvents = prioritizedEvents.isEmpty ? validEvents : prioritizedEvents

            var seenRepoNames: Set<String> = []
            var selectedEvents: [GitHubEvent] = []
            for event in candidateEvents {
                let key = event.repo.name.lowercased()
                if seenRepoNames.insert(key).inserted {
                    selectedEvents.append(event)
                    if selectedEvents.count >= 18 {
                        break
                    }
                }
            }

            let hydrated = await hydrateRepositories(fullNames: selectedEvents.map(\.repo.name))
            try Task.checkCancellation()

            var items: [FollowingFeedItem] = []
            var includedRepoIDs: Set<Int> = []
            for event in selectedEvents {
                guard let actionText = event.activityActionText,
                      let repo = hydrated[event.repo.name.lowercased()],
                      includedRepoIDs.insert(repo.id).inserted
                else {
                    continue
                }
                let avatarURL = followingByLogin[event.actor.login.lowercased()]?.avatarURL
                    ?? URL(string: event.actor.avatarUrl)
                let badge = FollowingActivityBadge(
                    actorLogin: event.actor.login,
                    actorAvatarURL: avatarURL,
                    actionText: actionText,
                    createdAt: event.createdDate
                )
                items.append(FollowingFeedItem(repository: repo, badge: badge))
            }

            if items.count < 6 {
                let supplementary = await fetchSupplementaryItems(for: Array(fetchedFollowing.prefix(4)))
                try Task.checkCancellation()
                for item in supplementary where includedRepoIDs.insert(item.repository.id).inserted {
                    items.append(item)
                }
            }

            followingItems = items
            hasLoadedFollowing = true
        } catch is CancellationError {
            return
        } catch let apiError as GitHubAPIError {
            followingErrorMessage = apiError.errorDescription
        } catch {
            followingErrorMessage = error.localizedDescription
        }

        isLoadingFollowing = false
    }

    private func fetchFeedForFollowedUser(login: String) async {
        isLoadingSelectedUser = true
        defer { isLoadingSelectedUser = false }

        let matchedUser = followingUsers.first {
            $0.login.caseInsensitiveCompare(login) == .orderedSame
        }

        let service = self.apiService
        async let eventsResult = try? service.fetchUserPublicEvents(username: login, perPage: 30)
        async let starredResult = try? service.fetchUserStarredRepositories(username: login, perPage: 12)
        async let ownedResult = try? service.fetchUserRepositories(username: login, perPage: 10)

        let events = await eventsResult ?? []
        let starred = await starredResult ?? []
        let owned = await ownedResult ?? []
        guard !Task.isCancelled else { return }

        var seenRepoNames: Set<String> = []
        var selectedEvents: [GitHubEvent] = []
        for event in events where event.activityActionText != nil {
            let key = event.repo.name.lowercased()
            if seenRepoNames.insert(key).inserted {
                selectedEvents.append(event)
                if selectedEvents.count >= 10 {
                    break
                }
            }
        }

        let hydrated = await hydrateRepositories(fullNames: selectedEvents.map(\.repo.name))
        guard !Task.isCancelled else { return }

        var items: [FollowingFeedItem] = []
        var includedRepoIDs: Set<Int> = []

        for event in selectedEvents {
            guard let actionText = event.activityActionText,
                  let repo = hydrated[event.repo.name.lowercased()],
                  includedRepoIDs.insert(repo.id).inserted
            else {
                continue
            }
            let badge = FollowingActivityBadge(
                actorLogin: matchedUser?.login ?? event.actor.login,
                actorAvatarURL: matchedUser?.avatarURL ?? URL(string: event.actor.avatarUrl),
                actionText: actionText,
                createdAt: event.createdDate
            )
            items.append(FollowingFeedItem(repository: repo, badge: badge))
        }

        let displayLogin = matchedUser?.login ?? login
        let avatarURL = matchedUser?.avatarURL

        for repo in starred where includedRepoIDs.insert(repo.id).inserted {
            let badge = FollowingActivityBadge(
                actorLogin: displayLogin,
                actorAvatarURL: avatarURL,
                actionText: "Star 了",
                createdAt: nil
            )
            items.append(FollowingFeedItem(repository: repo, badge: badge))
        }

        for repo in owned where includedRepoIDs.insert(repo.id).inserted {
            let badge = FollowingActivityBadge(
                actorLogin: displayLogin,
                actorAvatarURL: avatarURL,
                actionText: "的项目",
                createdAt: nil
            )
            items.append(FollowingFeedItem(repository: repo, badge: badge))
        }

        userFollowingItemsCache[login.lowercased()] = items
    }

    private func fetchSupplementaryItems(for users: [FollowingUser]) async -> [FollowingFeedItem] {
        guard !users.isEmpty else { return [] }
        let service = self.apiService

        let fetchedPerUser: [(Int, FollowingUser, [Repository], [Repository])] = await withTaskGroup(
            of: (Int, FollowingUser, [Repository], [Repository]).self
        ) { group in
            for (index, user) in users.enumerated() {
                group.addTask {
                    async let starred = try? service.fetchUserStarredRepositories(username: user.login, perPage: 6)
                    async let owned = try? service.fetchUserRepositories(username: user.login, perPage: 4)
                    return (index, user, await starred ?? [], await owned ?? [])
                }
            }

            var collected: [(Int, FollowingUser, [Repository], [Repository])] = []
            for await entry in group {
                collected.append(entry)
            }
            return collected.sorted { $0.0 < $1.0 }
        }

        let perUserLists: [[FollowingFeedItem]] = fetchedPerUser.map { _, user, starredRepos, ownedRepos in
            var userItems: [FollowingFeedItem] = []
            var seenIDs: Set<Int> = []

            for repo in starredRepos where seenIDs.insert(repo.id).inserted {
                let badge = FollowingActivityBadge(
                    actorLogin: user.login,
                    actorAvatarURL: user.avatarURL,
                    actionText: "Star 了",
                    createdAt: nil
                )
                userItems.append(FollowingFeedItem(repository: repo, badge: badge))
            }
            for repo in ownedRepos where seenIDs.insert(repo.id).inserted {
                let badge = FollowingActivityBadge(
                    actorLogin: user.login,
                    actorAvatarURL: user.avatarURL,
                    actionText: "的项目",
                    createdAt: nil
                )
                userItems.append(FollowingFeedItem(repository: repo, badge: badge))
            }
            return userItems
        }

        var interleaved: [FollowingFeedItem] = []
        let maxCount = perUserLists.map(\.count).max() ?? 0
        for row in 0..<maxCount {
            for list in perUserLists where row < list.count {
                interleaved.append(list[row])
            }
        }
        return interleaved
    }

    private func hydrateRepositories(fullNames: [String]) async -> [String: Repository] {
        var result: [String: Repository] = [:]
        var missingNames: [String] = []
        var seenMissing: Set<String> = []

        for fullName in fullNames {
            let key = fullName.lowercased()
            if let cached = hydratedRepoCache[key] {
                result[key] = cached
            } else if seenMissing.insert(key).inserted {
                missingNames.append(fullName)
            }
        }

        guard !missingNames.isEmpty else { return result }
        let service = self.apiService

        let fetched: [(String, Repository)] = await withTaskGroup(of: (String, Repository?).self) { group in
            for fullName in missingNames {
                group.addTask {
                    let repo = try? await service.fetchRepository(fullName: fullName)
                    return (fullName.lowercased(), repo)
                }
            }

            var pairs: [(String, Repository)] = []
            for await (key, repo) in group {
                if let repo {
                    pairs.append((key, repo))
                }
            }
            return pairs
        }

        for (key, repo) in fetched {
            hydratedRepoCache[key] = repo
            result[key] = repo
        }

        return result
    }
}
