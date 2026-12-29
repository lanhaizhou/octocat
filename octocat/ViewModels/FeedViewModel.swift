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
    var hasMorePages: Bool { active.hasMore || rising.hasMore }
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
        apiService.hasToken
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

    private struct SearchPool {
        var page = 0
        var total = 0
        var hasMore = true

        mutating func record(_ response: GitHubSearchResponse?, page: Int, size: Int) {
            guard let response else {
                hasMore = false
                return
            }
            self.page = page
            total = response.totalCount
            hasMore = response.items.count >= size && page * size < min(total, 1000)
        }

        func refreshPageCount(size: Int) -> Int {
            max(1, min((min(total, 1000) + size - 1) / size, 25))
        }
    }

    private struct CachedCategoryState {
        let repositories: [Repository]
        let active: SearchPool
        let rising: SearchPool
        let visitedRefreshPages: Set<Int>
    }

    private var active = SearchPool()
    private var rising = SearchPool()
    private var currentPage: Int { max(active.page, rising.page) }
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
        guard selectedTopTab == .discover, repositories.isEmpty, !isLoading, errorMessage == nil else { return }
        reloadFeed()
    }

    func selectTopTab(_ tab: HomeFeedTab) {
        guard tab != .following || hasGitHubToken else { return }
        guard selectedTopTab != tab || isSearching else { return }
        if isSearching {
            clearSearch()
        }
        selectedTopTab = tab
        searchText = ""
        activeSearchKeyword = ""
        if tab == .discover {
            loadInitialIfNeeded()
        } else {
            loadFollowingIfNeeded()
        }
    }

    // MARK: - Following Feed Actions

    func loadFollowingIfNeeded() {
        guard hasGitHubToken, !hasLoadedFollowing, !isLoadingFollowing else { return }
        reloadFollowing()
    }

    func handleAuthSessionChanged() {
        followingTask?.cancel()
        userFilterTask?.cancel()
        followingUsers = []
        selectedFollowingLogin = nil
        followingRepositories = []
        userFollowingReposCache = [:]
        isLoadingFollowing = false
        isLoadingSelectedUser = false
        followingErrorMessage = nil
        selectedUserErrorMessage = nil
        hasLoadedFollowing = false

        if selectedTopTab == .following {
            if hasGitHubToken {
                reloadFollowing()
            } else {
                selectTopTab(.discover)
            }
        } else if selectedTopTab == .discover && repositories.isEmpty && isRateLimited && hasGitHubToken {
            reloadFeed()
        }
    }

    func reloadFollowing() {
        followingTask?.cancel()
        followingTask = Task {
            guard !Task.isCancelled else { return }
            await fetchFollowingFeed(isPullToRefresh: false)
        }
    }

    func refreshFollowing() async {
        followingTask?.cancel()
        userFilterTask?.cancel()
        isLoadingSelectedUser = false
        userFollowingReposCache.removeAll()
        selectedUserErrorMessage = nil

        let task = Task {
            guard !Task.isCancelled else { return }
            await fetchFollowingFeed(isPullToRefresh: true)
            guard !Task.isCancelled, followingErrorMessage == nil, let selected = selectedFollowingLogin else { return }
            if !isLoadingSelectedUser && userFollowingReposCache[selected.lowercased()] == nil {
                retrySelectedFollowingUser()
            }
            await userFilterTask?.value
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

    func removeCategoryCache(for category: FeedCategory) {
        categoryCache.removeValue(forKey: category)
    }

    func ensureValidCategory(available: [FeedCategory]) {
        guard !available.contains(selectedCategory) else { return }
        if selectedTopTab == .discover && !isSearching {
            selectCategory(.recommended)
        } else {
            selectedCategory = .recommended
        }
    }

    func submitSearch() {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            clearSearch()
            return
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
        startLoad(.initial)
    }

    func refresh() async {
        await startLoad(.refresh).value
    }

    func loadMoreIfNeeded(currentItem: Repository) {
        guard !isLoading, !isLoadingMore, hasMorePages, errorMessage == nil,
              repositories.suffix(4).contains(where: { $0.id == currentItem.id })
        else { return }
        startLoad(.next)
    }

    private enum LoadMode { case initial, refresh, next }

    // 翻页、刷新、首屏共享任务，切换分类时旧请求不能写回当前列表。
    @discardableResult
    private func startLoad(_ mode: LoadMode) -> Task<Void, Never> {
        activeTask?.cancel()
        isLoading = mode != .next
        isLoadingMore = mode == .next
        errorMessage = nil
        isRateLimited = false
        let task = Task {
            guard !Task.isCancelled else { return }
            await fetchPage(mode)
            guard !Task.isCancelled else { return }
            isLoading = false
            isLoadingMore = false
        }
        activeTask = task
        return task
    }

    private func restoreCategoryCache(for category: FeedCategory) -> Bool {
        guard let cached = categoryCache[category] else { return false }
        activeTask?.cancel()
        isLoading = false
        isLoadingMore = false
        errorMessage = nil
        isRateLimited = false
        repositories = cached.repositories
        active = cached.active
        rising = cached.rising
        visitedRefreshPages = cached.visitedRefreshPages
        bannerDismissTask?.cancel()
        refreshBannerMessage = nil
        return true
    }

    private func resetRefreshState() {
        repositories = []
        active = SearchPool()
        rising = SearchPool()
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

    private func refreshPage(upTo limit: Int) -> Int {
        let candidates = (1...limit).filter { $0 != currentPage }
        if let page = candidates.filter({ !visitedRefreshPages.contains($0) }).randomElement() {
            return page
        }
        visitedRefreshPages = [currentPage]
        return candidates.randomElement() ?? 1
    }

    private func fetchPage(_ mode: LoadMode) async {
        let size = isSearching ? pageSize : perPoolSize
        let activePage: Int
        let risingPage: Int
        switch mode {
        case .initial:
            activePage = 1
            risingPage = 1
        case .next:
            activePage = active.page + 1
            risingPage = rising.page + 1
        case .refresh:
            let activeMax = active.refreshPageCount(size: size)
            let risingMax = isSearching ? 1 : rising.refreshPageCount(size: size)
            let page = refreshPage(upTo: max(activeMax, risingMax))
            activePage = (page - 1) % activeMax + 1
            risingPage = (page - 1) % risingMax + 1
        }

        do {
            let items: [Repository]
            if isSearching {
                let response = try await apiService.searchRepositories(
                    query: activeSearchKeyword,
                    sort: "stars",
                    page: activePage,
                    perPage: size,
                    bypassCache: mode == .refresh
                )
                try Task.checkCancellation()
                items = response.items
                active.record(response, page: activePage, size: size)
                rising = SearchPool(hasMore: false)
            } else {
                let batch = try await fetchDiscoverBatch(
                    activePage: mode != .next || active.hasMore ? activePage : nil,
                    risingPage: mode != .next || rising.hasMore ? risingPage : nil,
                    bypassCache: mode == .refresh
                )
                try Task.checkCancellation()
                items = batch.items
                if mode == .initial {
                    active = SearchPool()
                    rising = SearchPool()
                }
                active.record(batch.activeResponse, page: activePage, size: size)
                rising.record(batch.risingResponse, page: risingPage, size: size)
            }

            switch mode {
            case .initial:
                repositories = items
                visitedRefreshPages = [1]
            case .refresh:
                visitedRefreshPages.insert(currentPage)
                repositories = items.shuffled()
                if !items.isEmpty {
                    showRefreshBanner("已为你推荐 \(items.count) 个项目")
                }
            case .next:
                var seen = Set(repositories.map(\.id))
                repositories.append(contentsOf: items.filter { seen.insert($0.id).inserted })
            }
            if !isSearching {
                categoryCache[selectedCategory] = CachedCategoryState(
                    repositories: repositories,
                    active: active,
                    rising: rising,
                    visitedRefreshPages: visitedRefreshPages
                )
            }
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            errorMessage = error.localizedDescription
            isRateLimited = (error as? GitHubAPIError)?.isRateLimit == true
        }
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
                selectFollowingUser(nil)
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

            let (collectedRepos, firstError) = await withTaskGroup(
                of: Result<[Repository], Error>.self
            ) { group -> ([Repository], Error?) in
                var users = targetUsers.makeIterator()
                var seenIDs: Set<Int> = []
                var originalRepos: [Repository] = []
                var capturedError: Error?
                var succeeded = false

                func enqueueNext() {
                    guard !group.isCancelled, let username = users.next()?.login else { return }
                    group.addTask {
                        do {
                            let repos = try await service.fetchUserRepositories(
                                username: username,
                                sort: "pushed",
                                perPage: 20
                            )
                            return .success(repos)
                        } catch {
                            return .failure(error)
                        }
                    }
                }

                for _ in 0..<min(maxConcurrency, targetUsers.count) { enqueueNext() }
                for await result in group {
                    switch result {
                    case .success(let repos):
                        succeeded = true
                        for repo in repos where !repo.isFork && seenIDs.insert(repo.id).inserted {
                            originalRepos.append(repo)
                        }
                    case .failure(let error):
                        if (error as? GitHubAPIError)?.isRateLimit == true {
                            capturedError = error
                            group.cancelAll()
                        } else if capturedError == nil && !(error is CancellationError) {
                            capturedError = error
                        }
                    }
                    enqueueNext()
                }
                return (originalRepos, succeeded ? nil : capturedError)
            }
            try Task.checkCancellation()
            if let firstError { throw firstError }

            let sortedRepos = Self.sortByRecentPush(collectedRepos)
            followingRepositories = Array(sortedRepos.prefix(120))
            hasLoadedFollowing = true
        } catch {
            guard !Task.isCancelled else { return }
            if !(error is CancellationError) { followingErrorMessage = error.localizedDescription }
        }

        isLoadingFollowing = false
    }

    private func fetchRepositoriesForFollowedUser(login: String) async {
        guard !Task.isCancelled else { return }
        isLoadingSelectedUser = true
        selectedUserErrorMessage = nil
        defer {
            if !Task.isCancelled, selectedFollowingLogin?.caseInsensitiveCompare(login) == .orderedSame {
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
        } catch {
            guard !Task.isCancelled, !(error is CancellationError),
                  selectedFollowingLogin?.caseInsensitiveCompare(login) == .orderedSame else { return }
            selectedUserErrorMessage = error.localizedDescription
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
