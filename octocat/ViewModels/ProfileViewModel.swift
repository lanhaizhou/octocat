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
            case .repositories: return "仓库"
            case .starred: return "Star"
            case .activity: return "动态"
            }
        }
    }

    var selectedTab: ProfileTab = .repositories
    private(set) var user: GitHubUser?
    private(set) var repositories: [Repository] = []
    private(set) var starredRepositories: [Repository] = []
    private(set) var activities: [UserActivityItem] = []
    private(set) var receivedStars = ReceivedStars(count: 0, isPartial: false)
    private(set) var isLoading = false
    private(set) var isLoadingActivities = false
    private(set) var hasLoadedActivities = false
    private(set) var errorMessage: String?
    private(set) var activityErrorMessage: String?
    private(set) var starredErrorMessage: String?
    private(set) var loadingRepositoryFullName: String?

    private var activeTask: Task<Void, Never>?
    private var starCountTask: Task<Void, Never>?
    private var activityTask: Task<Void, Never>?
    private var repoDetailCache: [String: Repository] = [:]
    private let apiService: GitHubAPIService
    private let login: String?

    // login 为空时加载当前账号，其 Star 列表由全局 StarStore 管理。
    init(login: String? = nil, apiService: GitHubAPIService = .shared) {
        self.login = login
        self.apiService = apiService
    }

    var hasToken: Bool { apiService.hasToken }

    var availableTabs: [ProfileTab] {
        user?.isOrganization == true ? [.repositories, .activity] : ProfileTab.allCases
    }

    var languages: [String] {
        var counts: [String: Int] = [:]
        for repo in repositories {
            if let lang = repo.language?.trimmingCharacters(in: .whitespacesAndNewlines), !lang.isEmpty {
                counts[lang, default: 0] += 1
            }
        }
        return counts.sorted { lhs, rhs in
            lhs.value != rhs.value ? lhs.value > rhs.value : lhs.key < rhs.key
        }.map(\.key)
    }

    func loadInitialIfNeeded() {
        guard user == nil, !isLoading, errorMessage == nil else { return }
        reload()
    }

    func reload() {
        startLoading()
    }

    func refresh() async {
        await startLoading()?.value
    }

    func handleAuthSessionChanged() {
        guard login == nil else { return }
        activeTask?.cancel()
        starCountTask?.cancel()
        activityTask?.cancel()
        user = nil
        repositories = []
        starredRepositories = []
        activities = []
        receivedStars = ReceivedStars(count: 0, isPartial: false)
        isLoading = false
        isLoadingActivities = false
        hasLoadedActivities = false
        errorMessage = nil
        activityErrorMessage = nil
        starredErrorMessage = nil
        loadingRepositoryFullName = nil
        repoDetailCache = [:]
        selectedTab = .repositories
        if hasToken {
            reload()
        }
    }

    @discardableResult
    private func startLoading() -> Task<Void, Never>? {
        guard login != nil || hasToken else { return nil }
        activeTask?.cancel()
        isLoading = true
        errorMessage = nil
        let task = Task {
            guard !Task.isCancelled else { return }
            await fetchProfile()
            if !Task.isCancelled { isLoading = false }
        }
        activeTask = task
        return task
    }

    func loadActivitiesIfNeeded() {
        guard !hasLoadedActivities, !isLoadingActivities else { return }
        reloadActivities()
    }

    func reloadActivities() {
        guard let user else { return }
        activityTask?.cancel()
        isLoadingActivities = true
        activityErrorMessage = nil
        activityTask = Task {
            guard !Task.isCancelled else { return }
            defer { if !Task.isCancelled { isLoadingActivities = false } }
            do {
                let events: [GitHubEvent]
                if user.isOrganization {
                    events = try await apiService.fetchOrganizationPublicEvents(org: user.login, perPage: 50)
                } else {
                    events = try await apiService.fetchUserPublicEvents(username: user.login, perPage: 50)
                }
                try Task.checkCancellation()
                activities = events.compactMap { $0.toActivityItem() }
                hasLoadedActivities = true
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                activityErrorMessage = error.localizedDescription
            }
        }
    }

    func resolveRepository(fullName: String) async -> Repository? {
        let key = fullName.lowercased()
        if let cached = repoDetailCache[key] { return cached }
        guard loadingRepositoryFullName == nil else { return nil }
        loadingRepositoryFullName = fullName
        defer { loadingRepositoryFullName = nil }

        let fetched = try? await apiService.fetchRepository(fullName: fullName)
        repoDetailCache[key] = fetched
        return fetched
    }

    private func fetchProfile() async {
        let pageSize = 100
        do {
            let fetchedUser: GitHubUser
            let repos: [Repository]
            if let login {
                async let profile = apiService.fetchUser(username: login)
                async let owned = apiService.fetchUserRepositories(username: login, perPage: pageSize)
                (fetchedUser, repos) = try await (profile, owned)
            } else {
                fetchedUser = try await apiService.fetchCurrentUser()
                repos = try await apiService.fetchUserRepositories(username: fetchedUser.login, perPage: pageSize)
            }
            try Task.checkCancellation()
            user = fetchedUser
            repositories = repos
            if !availableTabs.contains(selectedTab) { selectedTab = .repositories }
            updateReceivedStars(for: fetchedUser, repos: repos, pageSize: pageSize)

            activityTask?.cancel()
            isLoadingActivities = false
            hasLoadedActivities = false
            if selectedTab == .activity { reloadActivities() }

            starredErrorMessage = nil
            if login != nil && !fetchedUser.isOrganization {
                do {
                    let starred = try await apiService.fetchUserStarredRepositories(username: fetchedUser.login)
                    try Task.checkCancellation()
                    starredRepositories = starred
                } catch {
                    guard !Task.isCancelled, !(error is CancellationError) else { return }
                    starredErrorMessage = error.localizedDescription
                }
            } else {
                starredRepositories = []
            }

            for repo in repos + starredRepositories {
                repoDetailCache[repo.fullName.lowercased()] = repo
            }
            if selectedTab == .activity { await activityTask?.value }
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func updateReceivedStars(for user: GitHubUser, repos: [Repository], pageSize: Int) {
        starCountTask?.cancel()
        receivedStars = ReceivedStars(
            count: repos.reduce(0) { $0 + $1.stargazersCount },
            isPartial: user.publicRepos > repos.count
        )
        guard receivedStars.isPartial else { return }

        let service = apiService
        starCountTask = Task { [weak self] in
            let total = await service.fetchTotalReceivedStars(
                username: user.login,
                publicReposCount: user.publicRepos,
                firstPageRepos: repos,
                firstPageSize: pageSize
            )
            guard !Task.isCancelled else { return }
            self?.receivedStars = total
        }
    }
}
