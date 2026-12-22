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
    private(set) var followingRepositories: [Repository] = []
    private(set) var isLoadingFollowing: Bool = false
    private(set) var isLoadingSelectedUser: Bool = false
    private(set) var followingErrorMessage: String?
    private(set) var selectedUserErrorMessage: String?
    private(set) var hasLoadedFollowing: Bool = false

    var hasGitHubToken: Bool {
        GitHubAPIService.hasToken
    }

    var displayedFollowingRepositories: [Repository] {
        guard let login = selectedFollowingLogin else {
            return followingRepositories
        }
        if let cached = userFollowingReposCache[login.lowercased()] {
            return cached
        }
        return followingRepositories.filter {
            $0.owner.login.caseInsensitiveCompare(login) == .orderedSame
        }
    }

    private struct CachedCategoryState {
        let repositories: [Repository]
        let currentPage: Int
        let activeTotalCount: Int
        let risingTotalCount: Int
        let activeHasMorePages: Bool
        let risingHasMorePages: Bool
        let visitedRefreshPages: Set<Int>
        let hasMorePages: Bool
    }

    private var currentPage: Int = 1
    private var activeTotalCount: Int = 0
    private var risingTotalCount: Int = 0
    private var activeHasMorePages: Bool = true
    private var risingHasMorePages: Bool = true
    private var visitedRefreshPages: Set<Int> = []
    private var categoryCache: [FeedCategory: CachedCategoryState] = [:]
    private let pageSize: Int = 20
    private let perPoolSize: Int = 10
    private var activeTask: Task<Void, Never>?
    private var bannerDismissTask: Task<Void, Never>?
    private var userFollowingReposCache: [String: [Repository]] = [:]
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
        userFollowingReposCache.removeAll()
        selectedUserErrorMessage = nil

        let task = Task {
            await fetchFollowingFeed(isPullToRefresh: true)
            if let selected = selectedFollowingLogin {
                await fetchRepositoriesForFollowedUser(login: selected)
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

        selectedUserErrorMessage = nil
        userFilterTask?.cancel()
        if let target = selectedFollowingLogin {
            if userFollowingReposCache[target.lowercased()] == nil {
                isLoadingSelectedUser = true
                userFilterTask = Task {
                    await fetchRepositoriesForFollowedUser(login: target)
                }
            } else {
                isLoadingSelectedUser = false
            }
        } else {
            isLoadingSelectedUser = false
        }
    }

    func retrySelectedFollowingUser() {
        selectedUserErrorMessage = nil
        userFilterTask?.cancel()
        if let target = selectedFollowingLogin {
            isLoadingSelectedUser = true
            userFilterTask = Task {
                await fetchRepositoriesForFollowedUser(login: target)
            }
        } else {
            reloadFollowing()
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

    private func saveCurrentCategoryCache() {
        guard !isSearching, !repositories.isEmpty else { return }
        categoryCache[selectedCategory] = CachedCategoryState(
            repositories: repositories,
            currentPage: currentPage,
            activeTotalCount: activeTotalCount,
            risingTotalCount: risingTotalCount,
            activeHasMorePages: activeHasMorePages,
            risingHasMorePages: risingHasMorePages,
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
        activeTotalCount = cached.activeTotalCount
        risingTotalCount = cached.risingTotalCount
        activeHasMorePages = cached.activeHasMorePages
        risingHasMorePages = cached.risingHasMorePages
        visitedRefreshPages = cached.visitedRefreshPages
        hasMorePages = cached.hasMorePages
        bannerDismissTask?.cancel()
        refreshBannerMessage = nil
        return true
    }

    private func resetRefreshState() {
        activeTotalCount = 0
        risingTotalCount = 0
        activeHasMorePages = true
        risingHasMorePages = true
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

    private func fetchDiscoverBatch(
        activePage: Int?,
        risingPage: Int?,
        bypassCache: Bool
    ) async throws -> (items: [Repository], activeResponse: GitHubSearchResponse?, risingResponse: GitHubSearchResponse?) {
        let activeQuery = selectedCategory.activeSearchQuery
        let risingQuery = selectedCategory.risingSearchQuery
        let perPool = perPoolSize

        async let activeResult: Result<GitHubSearchResponse, Error>? = {
            guard let activePage else { return nil }
            do {
                let response = try await apiService.searchRepositories(
                    query: activeQuery,
                    sort: "updated",
                    page: activePage,
                    perPage: perPool,
                    bypassCache: bypassCache
                )
                return .success(response)
            } catch {
                return .failure(error)
            }
        }()

        async let risingResult: Result<GitHubSearchResponse, Error>? = {
            guard let risingPage else { return nil }
            do {
                let response = try await apiService.searchRepositories(
                    query: risingQuery,
                    sort: "stars",
                    page: risingPage,
                    perPage: perPool,
                    bypassCache: bypassCache
                )
                return .success(response)
            } catch {
                return .failure(error)
            }
        }()

        let (resolvedActive, resolvedRising) = await (activeResult, risingResult)
        try Task.checkCancellation()

        var activeResponse: GitHubSearchResponse?
        var risingResponse: GitHubSearchResponse?
        var capturedErrors: [Error] = []

        if let resolvedActive {
            switch resolvedActive {
            case .success(let response):
                activeResponse = response
            case .failure(let error as CancellationError):
                throw error
            case .failure(let error):
                capturedErrors.append(error)
            }
        }

        if let resolvedRising {
            switch resolvedRising {
            case .success(let response):
                risingResponse = response
            case .failure(let error as CancellationError):
                throw error
            case .failure(let error):
                capturedErrors.append(error)
            }
        }

        if activeResponse == nil && risingResponse == nil {
            if let rateLimitError = capturedErrors.first(where: { ($0 as? GitHubAPIError)?.isRateLimit == true }) {
                throw rateLimitError
            }
            if let firstError = capturedErrors.first {
                throw firstError
            }
        }

        let merged = Self.interleave(activeResponse?.items ?? [], risingResponse?.items ?? [])
        return (merged, activeResponse, risingResponse)
    }

    private static func interleave(_ first: [Repository], _ second: [Repository]) -> [Repository] {
        var result: [Repository] = []
        var seenIDs: Set<Int> = []
        let maxCount = max(first.count, second.count)
        for index in 0..<maxCount {
            if index < first.count, seenIDs.insert(first[index].id).inserted {
                result.append(first[index])
            }
            if index < second.count, seenIDs.insert(second[index].id).inserted {
                result.append(second[index])
            }
        }
        return result
    }

    private func fetchFirstPage(isPullToRefresh: Bool = false) async {
        if !isPullToRefresh {
            isLoading = true
        }
        errorMessage = nil
        isRateLimited = false
        currentPage = 1
        activeHasMorePages = true
        risingHasMorePages = true
        hasMorePages = true

        do {
            if isSearching {
                let response = try await apiService.searchRepositories(
                    query: activeSearchKeyword,
                    sort: "stars",
                    page: 1,
                    perPage: pageSize,
                    bypassCache: isPullToRefresh
                )
                try Task.checkCancellation()

                repositories = response.items
                activeTotalCount = response.totalCount
                risingTotalCount = 0
                activeHasMorePages = response.items.count >= pageSize && currentPage * pageSize < min(response.totalCount, 1000)
                risingHasMorePages = false
                hasMorePages = activeHasMorePages
                visitedRefreshPages = [1]
            } else {
                let batch = try await fetchDiscoverBatch(
                    activePage: 1,
                    risingPage: 1,
                    bypassCache: isPullToRefresh
                )

                repositories = batch.items
                if let active = batch.activeResponse {
                    activeTotalCount = active.totalCount
                    activeHasMorePages = active.items.count >= perPoolSize && currentPage * perPoolSize < min(active.totalCount, 1000)
                } else {
                    activeHasMorePages = false
                }
                if let rising = batch.risingResponse {
                    risingTotalCount = rising.totalCount
                    risingHasMorePages = rising.items.count >= perPoolSize && currentPage * perPoolSize < min(rising.totalCount, 1000)
                } else {
                    risingHasMorePages = false
                }
                hasMorePages = activeHasMorePages || risingHasMorePages
                visitedRefreshPages = [1]
                saveCurrentCategoryCache()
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

        isLoading = false
    }

    private func fetchRefreshBatch() async {
        errorMessage = nil
        isRateLimited = false

        do {
            if isSearching {
                let maxRefreshPage = activeTotalCount == 0
                    ? 1
                    : max(1, min(activeTotalCount / pageSize, 25))
                var candidates = (1...maxRefreshPage).filter {
                    !visitedRefreshPages.contains($0) && $0 != currentPage
                }
                if candidates.isEmpty && maxRefreshPage > 1 {
                    visitedRefreshPages = [currentPage]
                    candidates = (1...maxRefreshPage).filter { $0 != currentPage }
                }
                let targetPage = candidates.randomElement() ?? 1

                let response = try await apiService.searchRepositories(
                    query: activeSearchKeyword,
                    sort: "stars",
                    page: targetPage,
                    perPage: pageSize,
                    bypassCache: true
                )
                try Task.checkCancellation()

                if !response.items.isEmpty {
                    activeTotalCount = response.totalCount
                    currentPage = targetPage
                    visitedRefreshPages.insert(targetPage)
                    repositories = response.items.shuffled()
                    activeHasMorePages = response.items.count >= pageSize && currentPage * pageSize < min(response.totalCount, 1000)
                    risingHasMorePages = false
                    hasMorePages = activeHasMorePages
                    showRefreshBanner("已为你推荐 \(response.items.count) 个新项目")
                }
            } else {
                let activeMax = activeTotalCount > 0 ? max(1, min(activeTotalCount / perPoolSize, 25)) : 5
                let risingMax = risingTotalCount > 0 ? max(1, min(risingTotalCount / perPoolSize, 25)) : 5
                let maxRefreshPage = max(activeMax, risingMax)

                var candidates = (1...maxRefreshPage).filter {
                    !visitedRefreshPages.contains($0) && $0 != currentPage
                }
                if candidates.isEmpty && maxRefreshPage > 1 {
                    visitedRefreshPages = [currentPage]
                    candidates = (1...maxRefreshPage).filter { $0 != currentPage }
                }
                let targetPage = candidates.randomElement() ?? 1
                let activePage = ((targetPage - 1) % activeMax) + 1
                let risingPage = ((targetPage - 1) % risingMax) + 1

                let batch = try await fetchDiscoverBatch(
                    activePage: activePage,
                    risingPage: risingPage,
                    bypassCache: true
                )

                if !batch.items.isEmpty {
                    if let active = batch.activeResponse {
                        activeTotalCount = active.totalCount
                        activeHasMorePages = active.items.count >= perPoolSize && activePage * perPoolSize < min(active.totalCount, 1000)
                    } else {
                        activeHasMorePages = false
                    }
                    if let rising = batch.risingResponse {
                        risingTotalCount = rising.totalCount
                        risingHasMorePages = rising.items.count >= perPoolSize && risingPage * perPoolSize < min(rising.totalCount, 1000)
                    } else {
                        risingHasMorePages = false
                    }
                    currentPage = targetPage
                    visitedRefreshPages.insert(targetPage)
                    repositories = batch.items.shuffled()
                    hasMorePages = activeHasMorePages || risingHasMorePages
                    saveCurrentCategoryCache()
                    showRefreshBanner("已为你推荐 \(batch.items.count) 个新项目")
                }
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
            if isSearching {
                let response = try await apiService.searchRepositories(
                    query: activeSearchKeyword,
                    sort: "stars",
                    page: nextPage,
                    perPage: pageSize
                )
                try Task.checkCancellation()

                let existingIDs = Set(repositories.map(\.id))
                let newItems = response.items.filter { !existingIDs.contains($0.id) }
                repositories.append(contentsOf: newItems)
                activeTotalCount = response.totalCount
                currentPage = nextPage
                activeHasMorePages = response.items.count >= pageSize && nextPage * pageSize < min(response.totalCount, 1000)
                risingHasMorePages = false
                hasMorePages = activeHasMorePages
            } else {
                let batch = try await fetchDiscoverBatch(
                    activePage: activeHasMorePages ? nextPage : nil,
                    risingPage: risingHasMorePages ? nextPage : nil,
                    bypassCache: false
                )

                let existingIDs = Set(repositories.map(\.id))
                let newItems = batch.items.filter { !existingIDs.contains($0.id) }
                repositories.append(contentsOf: newItems)
                if let active = batch.activeResponse {
                    activeTotalCount = active.totalCount
                    activeHasMorePages = active.items.count >= perPoolSize && nextPage * perPoolSize < min(active.totalCount, 1000)
                } else if activeHasMorePages {
                    activeHasMorePages = false
                }
                if let rising = batch.risingResponse {
                    risingTotalCount = rising.totalCount
                    risingHasMorePages = rising.items.count >= perPoolSize && nextPage * perPoolSize < min(rising.totalCount, 1000)
                } else if risingHasMorePages {
                    risingHasMorePages = false
                }
                currentPage = nextPage
                hasMorePages = activeHasMorePages || risingHasMorePages
                saveCurrentCategoryCache()
            }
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
            let fetchedFollowing = try await apiService.fetchFollowingUsers()
            try Task.checkCancellation()

            followingUsers = fetchedFollowing
            if let selected = selectedFollowingLogin,
               !fetchedFollowing.contains(where: { $0.login.caseInsensitiveCompare(selected) == .orderedSame }) {
                selectedFollowingLogin = nil
                selectedUserErrorMessage = nil
            }

            guard !fetchedFollowing.isEmpty else {
                followingRepositories = []
                hasLoadedFollowing = true
                isLoadingFollowing = false
                return
            }

            let targetUsers = Array(fetchedFollowing.prefix(50))
            let service = self.apiService
            let maxConcurrency = 6

            let (collectedRepos, failedCount, firstError) = await withTaskGroup(
                of: Result<[Repository], Error>.self
            ) { group -> ([Repository], Int, Error?) in
                var nextIndex = 0
                let initialCount = min(maxConcurrency, targetUsers.count)
                for _ in 0..<initialCount {
                    let username = targetUsers[nextIndex].login
                    nextIndex += 1
                    group.addTask {
                        do {
                            let repos = try await service.fetchUserRepositories(
                                username: username,
                                sort: "pushed",
                                page: 1,
                                perPage: 20
                            )
                            return .success(repos)
                        } catch {
                            return .failure(error)
                        }
                    }
                }

                var seenIDs: Set<Int> = []
                var originalRepos: [Repository] = []
                var failures = 0
                var capturedError: Error?

                for await result in group {
                    switch result {
                    case .success(let repos):
                        for repo in repos where !repo.isFork && seenIDs.insert(repo.id).inserted {
                            originalRepos.append(repo)
                        }
                    case .failure(let error):
                        failures += 1
                        if capturedError == nil && !(error is CancellationError) {
                            capturedError = error
                        }
                    }

                    if nextIndex < targetUsers.count && !Task.isCancelled {
                        let username = targetUsers[nextIndex].login
                        nextIndex += 1
                        group.addTask {
                            do {
                                let repos = try await service.fetchUserRepositories(
                                    username: username,
                                    sort: "pushed",
                                    page: 1,
                                    perPage: 20
                                )
                                return .success(repos)
                            } catch {
                                return .failure(error)
                            }
                        }
                    }
                }

                return (originalRepos, failures, capturedError)
            }
            try Task.checkCancellation()

            if collectedRepos.isEmpty && failedCount == targetUsers.count, let firstError {
                if let apiError = firstError as? GitHubAPIError {
                    followingErrorMessage = apiError.errorDescription
                } else {
                    followingErrorMessage = firstError.localizedDescription
                }
                isLoadingFollowing = false
                return
            }

            let sortedRepos = Self.sortByRecentPush(collectedRepos)
            followingRepositories = Array(sortedRepos.prefix(120))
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

    private func fetchRepositoriesForFollowedUser(login: String) async {
        isLoadingSelectedUser = true
        selectedUserErrorMessage = nil
        defer {
            if selectedFollowingLogin?.caseInsensitiveCompare(login) == .orderedSame {
                isLoadingSelectedUser = false
            }
        }

        do {
            let repos = try await apiService.fetchUserRepositories(
                username: login,
                sort: "pushed",
                page: 1,
                perPage: 100
            )
            try Task.checkCancellation()

            var seenIDs: Set<Int> = []
            let originalRepos = repos.filter { !$0.isFork && seenIDs.insert($0.id).inserted }
            userFollowingReposCache[login.lowercased()] = Self.sortByRecentPush(originalRepos)
        } catch is CancellationError {
            return
        } catch let apiError as GitHubAPIError {
            if selectedFollowingLogin?.caseInsensitiveCompare(login) == .orderedSame {
                selectedUserErrorMessage = apiError.errorDescription
            }
        } catch {
            if selectedFollowingLogin?.caseInsensitiveCompare(login) == .orderedSame {
                selectedUserErrorMessage = error.localizedDescription
            }
        }
    }

    private static func sortByRecentPush(_ repos: [Repository]) -> [Repository] {
        repos
            .map { (repo: $0, date: $0.recentPushDate) }
            .sorted { lhs, rhs in
                if lhs.date != rhs.date {
                    return lhs.date > rhs.date
                }
                if lhs.repo.stargazersCount != rhs.repo.stargazersCount {
                    return lhs.repo.stargazersCount > rhs.repo.stargazersCount
                }
                return lhs.repo.id > rhs.repo.id
            }
            .map(\.repo)
    }
}
