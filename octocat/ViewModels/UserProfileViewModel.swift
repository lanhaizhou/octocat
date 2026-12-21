import Foundation
import Observation

@Observable
final class UserProfileViewModel {
    enum Tab: String, CaseIterable, Identifiable {
        case repositories
        case starred

        var id: String { rawValue }

        var title: String {
            switch self {
            case .repositories:
                return "仓库"
            case .starred:
                return "Star"
            }
        }
    }

    let login: String
    var selectedTab: Tab = .repositories
    private(set) var user: GitHubUser?
    private(set) var repositories: [Repository] = []
    private(set) var starredRepositories: [Repository] = []
    private(set) var totalReceivedStars: Int = 0
    private(set) var isLoading: Bool = false
    private(set) var errorMessage: String?

    private var activeTask: Task<Void, Never>?
    private var starCountTask: Task<Void, Never>?
    private let apiService: GitHubAPIService

    init(login: String, apiService: GitHubAPIService = .shared) {
        self.login = login
        self.apiService = apiService
    }

    var availableTabs: [Tab] {
        if user?.isOrganization == true {
            return [.repositories]
        }
        return [.repositories, .starred]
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
        guard user == nil, !isLoading, errorMessage == nil else { return }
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
        let task = Task {
            await fetchProfile(isPullToRefresh: true)
        }
        activeTask = task
        await task.value
    }

    private func fetchProfile(isPullToRefresh: Bool) async {
        if !isPullToRefresh {
            isLoading = true
        }
        errorMessage = nil

        let service = self.apiService
        let username = self.login
        let repoPageSize = 100

        do {
            async let userTask = service.fetchUser(username: username)
            async let reposTask = service.fetchUserRepositories(
                username: username,
                page: 1,
                perPage: repoPageSize
            )
            async let starredTask = try? service.fetchUserStarredRepositories(username: username, perPage: 30)

            let (fetchedUser, fetchedRepos, fetchedStarred) = try await (userTask, reposTask, starredTask)
            try Task.checkCancellation()

            user = fetchedUser
            repositories = fetchedRepos
            starredRepositories = fetchedUser.isOrganization ? [] : (fetchedStarred ?? [])
            if fetchedUser.isOrganization {
                selectedTab = .repositories
            }
            totalReceivedStars = fetchedRepos.reduce(0) { $0 + $1.stargazersCount }

            starCountTask?.cancel()
            if fetchedUser.publicRepos > fetchedRepos.count {
                starCountTask = Task { [weak self] in
                    let total = await service.fetchTotalReceivedStars(
                        username: username,
                        publicReposCount: fetchedUser.publicRepos,
                        firstPageRepos: fetchedRepos,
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
