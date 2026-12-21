import Foundation
import Observation

@Observable
final class ProfileViewModel {
    enum ProfileTab: String, CaseIterable, Identifiable {
        case repositories
        case starred

        var id: String { rawValue }

        var title: String {
            switch self {
            case .repositories:
                return "我的仓库"
            case .starred:
                return "Star"
            }
        }
    }

    var selectedTab: ProfileTab = .repositories
    private(set) var user: GitHubUser?
    private(set) var repositories: [Repository] = []
    private(set) var starredRepositories: [Repository] = []
    private(set) var totalReceivedStars: Int = 0
    private(set) var isLoading: Bool = false
    private(set) var errorMessage: String?

    private var activeTask: Task<Void, Never>?
    private var starCountTask: Task<Void, Never>?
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
        }
    }

    func loadInitialIfNeeded() {
        guard hasToken, user == nil, !isLoading, errorMessage == nil else { return }
        reload()
    }

    func reload() {
        activeTask?.cancel()
        starCountTask?.cancel()
        activeTask = Task {
            await fetchProfile(isPullToRefresh: false)
        }
    }

    func refresh() async {
        activeTask?.cancel()
        starCountTask?.cancel()
        await fetchProfile(isPullToRefresh: true)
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
        } catch is CancellationError {
            return
        } catch let apiError as GitHubAPIError {
            errorMessage = apiError.errorDescription
        } catch {
            errorMessage = error.localizedDescription
        }

        isLoading = false
    }
}
