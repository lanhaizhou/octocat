import Foundation
import Observation

@Observable
final class StarStore {
    private static let storageKey = "octocat.saved.repositories.v1"

    private(set) var repositories: [Repository] = []
    private var starredIDs: Set<Int> = []
    private var starCountOverrides: [Int: Int] = [:]
    private(set) var isSyncing: Bool = false
    private(set) var hasSyncedFromGitHub: Bool = false
    private(set) var syncErrorMessage: String?
    private(set) var pendingRepositoryIDs: Set<Int> = []

    private let apiService: GitHubAPIService

    init(apiService: GitHubAPIService = .shared) {
        self.apiService = apiService
        loadFromUserDefaults()
    }

    var isGitHubSyncEnabled: Bool {
        GitHubAPIService.hasToken
    }

    func isStarred(_ repository: Repository) -> Bool {
        starredIDs.contains(repository.id)
    }

    func isPending(_ repository: Repository) -> Bool {
        pendingRepositoryIDs.contains(repository.id)
    }

    func displayedStarCount(for repository: Repository) -> Int {
        starCountOverrides[repository.id] ?? repository.stargazersCount
    }

    func formattedStarCount(for repository: Repository) -> String {
        Repository.formatCount(displayedStarCount(for: repository))
    }

    func recordAuthoritativeStarCounts(_ repos: [Repository]) {
        for repo in repos where !pendingRepositoryIDs.contains(repo.id) {
            starCountOverrides[repo.id] = repo.stargazersCount
        }
    }

    func clearSyncError() {
        syncErrorMessage = nil
    }

    func syncFromGitHubIfNeeded() async {
        guard isGitHubSyncEnabled, !hasSyncedFromGitHub, !isSyncing else { return }
        await syncFromGitHub()
    }

    func syncFromGitHub() async {
        guard isGitHubSyncEnabled, !isSyncing else { return }
        isSyncing = true
        syncErrorMessage = nil
        defer { isSyncing = false }

        do {
            let remoteRepos = try await apiService.fetchAllAuthenticatedUserStarredRepositories()
            try Task.checkCancellation()

            repositories = remoteRepos
            starredIDs = Set(remoteRepos.map(\.id))
            recordAuthoritativeStarCounts(remoteRepos)
            hasSyncedFromGitHub = true
            saveToUserDefaults()
        } catch is CancellationError {
            return
        } catch let apiError as GitHubAPIError {
            syncErrorMessage = apiError.errorDescription
        } catch {
            syncErrorMessage = error.localizedDescription
        }
    }

    func toggleStar(_ repository: Repository) {
        if !isGitHubSyncEnabled {
            let wasStarred = starredIDs.contains(repository.id)
            let currentCount = displayedStarCount(for: repository)
            if wasStarred {
                starredIDs.remove(repository.id)
                repositories.removeAll { $0.id == repository.id }
                starCountOverrides[repository.id] = max(0, currentCount - 1)
            } else {
                starredIDs.insert(repository.id)
                repositories.insert(repository, at: 0)
                starCountOverrides[repository.id] = currentCount + 1
            }
            saveToUserDefaults()
            return
        }

        guard !pendingRepositoryIDs.contains(repository.id) else { return }
        let wasStarred = starredIDs.contains(repository.id)
        let previousIndex = repositories.firstIndex(where: { $0.id == repository.id })
        let previousOverride = starCountOverrides[repository.id]
        let currentCount = displayedStarCount(for: repository)

        if wasStarred {
            starredIDs.remove(repository.id)
            repositories.removeAll { $0.id == repository.id }
            starCountOverrides[repository.id] = max(0, currentCount - 1)
        } else {
            starredIDs.insert(repository.id)
            repositories.insert(repository, at: 0)
            starCountOverrides[repository.id] = currentCount + 1
        }
        saveToUserDefaults()
        pendingRepositoryIDs.insert(repository.id)
        syncErrorMessage = nil

        Task {
            do {
                if wasStarred {
                    try await apiService.unstarRepository(owner: repository.owner.login, repo: repository.name)
                } else {
                    try await apiService.starRepository(owner: repository.owner.login, repo: repository.name)
                }
            } catch is CancellationError {
                rollbackToggle(
                    repository: repository,
                    wasStarred: wasStarred,
                    previousIndex: previousIndex,
                    previousStarCountOverride: previousOverride
                )
            } catch let apiError as GitHubAPIError {
                rollbackToggle(
                    repository: repository,
                    wasStarred: wasStarred,
                    previousIndex: previousIndex,
                    previousStarCountOverride: previousOverride
                )
                syncErrorMessage = apiError.errorDescription
            } catch {
                rollbackToggle(
                    repository: repository,
                    wasStarred: wasStarred,
                    previousIndex: previousIndex,
                    previousStarCountOverride: previousOverride
                )
                syncErrorMessage = error.localizedDescription
            }
            pendingRepositoryIDs.remove(repository.id)
        }
    }

    private func rollbackToggle(
        repository: Repository,
        wasStarred: Bool,
        previousIndex: Int?,
        previousStarCountOverride: Int?
    ) {
        if wasStarred {
            starredIDs.insert(repository.id)
            if !repositories.contains(where: { $0.id == repository.id }) {
                let targetIndex = min(previousIndex ?? 0, repositories.count)
                repositories.insert(repository, at: targetIndex)
            }
        } else {
            starredIDs.remove(repository.id)
            repositories.removeAll { $0.id == repository.id }
        }
        starCountOverrides[repository.id] = previousStarCountOverride
        saveToUserDefaults()
    }

    private func loadFromUserDefaults() {
        guard let data = UserDefaults.standard.data(forKey: Self.storageKey) else { return }
        if let decoded = try? JSONDecoder().decode([Repository].self, from: data) {
            repositories = decoded
            starredIDs = Set(decoded.map(\.id))
        }
    }

    private func saveToUserDefaults() {
        if let data = try? JSONEncoder().encode(repositories) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}
