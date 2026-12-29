import Foundation
import Observation

@Observable
final class StarStore {
    // 只缓存已登录账号的 GitHub Star，不读写旧版匿名收藏。
    private var storageKey: String? {
        guard apiService.hasToken else { return nil }
        let scope = apiService.cacheScope
        guard !scope.isEmpty else { return nil }
        return "octocat.saved.repositories.v1" + scope
    }
    private let defaults: UserDefaults
    private var changedDuringSync: Set<Int> = []
    private var syncGeneration: Int = 0

    private(set) var repositories: [Repository] = []
    private var starredIDs: Set<Int> = []
    private var starCountOverrides: [Int: Int] = [:]
    private(set) var isSyncing: Bool = false
    private(set) var hasSyncedFromGitHub: Bool = false
    private(set) var syncErrorMessage: String?
    private(set) var pendingRepositoryIDs: Set<Int> = []

    private let apiService: GitHubAPIService

    init(apiService: GitHubAPIService = .shared, defaults: UserDefaults = .standard) {
        self.apiService = apiService
        self.defaults = defaults
        loadFromUserDefaults()
    }

    var isGitHubSyncEnabled: Bool {
        apiService.hasToken
    }

    func handleAuthSessionChanged() async {
        syncGeneration += 1
        repositories = []
        starredIDs = []
        starCountOverrides = [:]
        hasSyncedFromGitHub = false
        isSyncing = false
        syncErrorMessage = nil
        pendingRepositoryIDs = []
        changedDuringSync.removeAll()

        loadFromUserDefaults()
        if isGitHubSyncEnabled {
            await syncFromGitHub()
        }
    }

    func isStarred(_ repository: Repository) -> Bool {
        isGitHubSyncEnabled && starredIDs.contains(repository.id)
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
        guard let scopeKey = storageKey, !isSyncing else { return }
        let generation = syncGeneration
        isSyncing = true
        syncErrorMessage = nil
        changedDuringSync = pendingRepositoryIDs
        defer {
            if syncGeneration == generation {
                isSyncing = false
                changedDuringSync.removeAll()
            }
        }

        do {
            let remoteRepos = try await apiService.fetchAllAuthenticatedUserStarredRepositories()
            try Task.checkCancellation()
            guard syncGeneration == generation, storageKey == scopeKey else { return }

            // 同步快照可能早于用户刚完成的 Star 或取消 Star。
            let recent = repositories.filter { changedDuringSync.contains($0.id) }
            let unchanged = remoteRepos.filter { !changedDuringSync.contains($0.id) }
            repositories = recent + unchanged
            starredIDs = Set(repositories.map(\.id))
            recordAuthoritativeStarCounts(unchanged)
            hasSyncedFromGitHub = true
            saveToUserDefaults()
        } catch is CancellationError {
            return
        } catch let apiError as GitHubAPIError {
            guard syncGeneration == generation, storageKey == scopeKey else { return }
            syncErrorMessage = apiError.errorDescription
        } catch {
            guard syncGeneration == generation, storageKey == scopeKey else { return }
            syncErrorMessage = error.localizedDescription
        }
    }

    func toggleStar(_ repository: Repository) {
        guard let scopeKey = storageKey, !pendingRepositoryIDs.contains(repository.id) else { return }
        let wasStarred = starredIDs.contains(repository.id)
        let previousIndex = repositories.firstIndex(where: { $0.id == repository.id })
        let previousOverride = starCountOverrides[repository.id]
        let currentCount = displayedStarCount(for: repository)

        if wasStarred {
            starredIDs.remove(repository.id)
            repositories.removeAll { $0.id == repository.id }
        } else {
            starredIDs.insert(repository.id)
            repositories.insert(repository, at: 0)
        }
        let generation = syncGeneration
        starCountOverrides[repository.id] = wasStarred ? max(0, currentCount - 1) : currentCount + 1
        if isSyncing { changedDuringSync.insert(repository.id) }
        pendingRepositoryIDs.insert(repository.id)
        syncErrorMessage = nil

        Task {
            guard storageKey == scopeKey, syncGeneration == generation else { return }
            do {
                if wasStarred {
                    try await apiService.unstarRepository(owner: repository.owner.login, repo: repository.name)
                } else {
                    try await apiService.starRepository(owner: repository.owner.login, repo: repository.name)
                }
                guard self.storageKey == scopeKey, self.syncGeneration == generation else { return }
                saveToUserDefaults()
            } catch {
                guard self.storageKey == scopeKey, self.syncGeneration == generation else { return }
                rollbackToggle(
                    repository: repository,
                    wasStarred: wasStarred,
                    previousIndex: previousIndex,
                    previousStarCountOverride: previousOverride
                )
                if !(error is CancellationError) {
                    syncErrorMessage = error.localizedDescription
                }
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
        guard let storageKey, let data = defaults.data(forKey: storageKey) else { return }
        if let decoded = try? JSONDecoder().decode([Repository].self, from: data) {
            repositories = decoded
            starredIDs = Set(decoded.map(\.id))
        }
    }

    private func saveToUserDefaults() {
        if let storageKey, let data = try? JSONEncoder().encode(repositories) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
