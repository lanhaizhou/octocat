import Foundation
import Observation

@Observable
final class ProfileViewModel {
    enum ProfileTab: String, CaseIterable, Identifiable {
        case repositories
        case starred
        case activity

        var id: String { rawValue }

        var title: String {
            switch self {
            case .repositories:
                return "我的仓库"
            case .starred:
                return "Star"
            case .activity:
                return "动态"
            }
        }
    }

    var selectedTab: ProfileTab = .repositories
    private(set) var user: GitHubUser?
    private(set) var repositories: [Repository] = []
    private(set) var starredRepositories: [Repository] = []
    private(set) var activities: [UserActivityItem] = []
    private(set) var totalReceivedStars: Int = 0
    private(set) var isLoading: Bool = false
    private(set) var isLoadingActivities: Bool = false
    private(set) var hasLoadedActivities: Bool = false
    private(set) var errorMessage: String?
    private(set) var activityErrorMessage: String?
    private(set) var loadingRepositoryFullName: String?

    private var activeTask: Task<Void, Never>?
    private var starCountTask: Task<Void, Never>?
    private var activityTask: Task<Void, Never>?
    private var repoDetailCache: [String: Repository] = [:]
    private let apiService: GitHubAPIService

    init(apiService: GitHubAPIService = .shared) {
        self.apiService = apiService
    }

    var hasToken: Bool {
        GitHubAPIService.hasToken
    }

    var displayedRepositories: [Repository] {
        switch selectedTab {
        case .repositories:
            return repositories
        case .starred:
            return starredRepositories
        case .activity:
            return []
        }
    }

    func loadInitialIfNeeded() {
        guard hasToken, user == nil, !isLoading, errorMessage == nil else { return }
        reload()
    }

    func reload() {
        activeTask?.cancel()
        starCountTask?.cancel()
        activityTask?.cancel()
        activeTask = Task {
            await fetchProfile(isPullToRefresh: false)
        }
    }

    func refresh() async {
        activeTask?.cancel()
        starCountTask?.cancel()
        activityTask?.cancel()
        await fetchProfile(isPullToRefresh: true)
    }

    func loadActivitiesIfNeeded() {
        guard let user, !hasLoadedActivities, !isLoadingActivities else { return }
        activityTask?.cancel()
        activityTask = Task {
            await fetchActivities(for: user, isPullToRefresh: false)
        }
    }

    func reloadActivities() {
        guard let user else { return }
        activityTask?.cancel()
        activityTask = Task {
            await fetchActivities(for: user, isPullToRefresh: false)
        }
    }

    func resolveRepository(fullName: String) async -> Repository? {
        let key = fullName.lowercased()
        if let cached = repoDetailCache[key] {
            return cached
        }
        guard loadingRepositoryFullName == nil else { return nil }
        loadingRepositoryFullName = fullName
        defer { loadingRepositoryFullName = nil }

        if let fetched = try? await apiService.fetchRepository(fullName: fullName) {
            repoDetailCache[key] = fetched
            return fetched
        }
        return nil
    }

    private func fetchProfile(isPullToRefresh: Bool) async {
        guard hasToken else {
            isLoading = false
            errorMessage = nil
            return
        }

        if !isPullToRefresh {
            isLoading = true
        }
        errorMessage = nil

        let repoPageSize = 100
        do {
            let fetchedUser = try await apiService.fetchCurrentUser()
            async let fetchedRepos = apiService.fetchUserRepositories(
                username: fetchedUser.login,
                page: 1,
                perPage: repoPageSize
            )
            async let fetchedStarred = apiService.fetchUserStarredRepositories(username: fetchedUser.login)
            let (repos, starred) = try await (fetchedRepos, fetchedStarred)
            try Task.checkCancellation()

            user = fetchedUser
            repositories = repos
            starredRepositories = starred
            totalReceivedStars = repos.reduce(0) { $0 + $1.stargazersCount }

            for repo in repos {
                repoDetailCache[repo.fullName.lowercased()] = repo
            }
            for repo in starred {
                repoDetailCache[repo.fullName.lowercased()] = repo
            }

            starCountTask?.cancel()
            if fetchedUser.publicRepos > repos.count {
                let service = self.apiService
                starCountTask = Task { [weak self] in
                    let total = await service.fetchTotalReceivedStars(
                        username: fetchedUser.login,
                        publicReposCount: fetchedUser.publicRepos,
                        firstPageRepos: repos,
                        firstPageSize: repoPageSize
                    )
                    guard !Task.isCancelled else { return }
                    self?.totalReceivedStars = total
                }
            }

            activityTask?.cancel()
            if isPullToRefresh && selectedTab == .activity {
                await fetchActivities(for: fetchedUser, isPullToRefresh: true)
            } else {
                activityTask = Task { [weak self] in
                    await self?.fetchActivities(for: fetchedUser, isPullToRefresh: isPullToRefresh)
                }
            }
        } catch is CancellationError {
            return
        } catch let apiError as GitHubAPIError {
            errorMessage = apiError.errorDescription
        } catch {
            errorMessage = error.localizedDescription
        }

        isLoading = false
    }

    private func fetchActivities(for user: GitHubUser, isPullToRefresh: Bool) async {
        if !isPullToRefresh {
            isLoadingActivities = true
        }
        activityErrorMessage = nil

        do {
            let events = try await apiService.fetchUserPublicEvents(username: user.login, perPage: 50)
            try Task.checkCancellation()

            activities = events.compactMap { $0.toActivityItem() }
            hasLoadedActivities = true
        } catch is CancellationError {
            return
        } catch let apiError as GitHubAPIError {
            activityErrorMessage = apiError.errorDescription
        } catch {
            activityErrorMessage = error.localizedDescription
        }

        isLoadingActivities = false
    }
}
