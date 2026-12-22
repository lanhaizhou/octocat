import Foundation
import Observation

enum RepoInteractionError: LocalizedError, Sendable {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text):
            return text
        }
    }
}

@Observable
final class RepoInteractionStore {
    private static let forkedStorageKey = "octocat.forked.repositories.v1"

    private(set) var detailedRepositories: [Int: Repository] = [:]
    private(set) var watchStates: [Int: RepoWatchState] = [:]
    private(set) var watcherCounts: [Int: Int] = [:]
    private(set) var forkCounts: [Int: Int] = [:]
    private(set) var forkedRepositories: [Int: Repository] = [:]
    private(set) var currentUserLogin: String?
    private(set) var pendingWatchRepoIDs: Set<Int> = []
    private(set) var pendingForkRepoIDs: Set<Int> = []

    private var recentlyForkedAt: [Int: Date] = [:]
    private let apiService: GitHubAPIService

    init(apiService: GitHubAPIService = .shared) {
        self.apiService = apiService
        loadForkedFromUserDefaults()
    }

    // MARK: - Read Helpers

    func watchState(for repository: Repository) -> RepoWatchState {
        watchStates[repository.id] ?? .notWatching
    }

    func watcherCount(for repository: Repository) -> Int? {
        watcherCounts[repository.id] ?? detailedRepositories[repository.id]?.subscribersCount ?? repository.subscribersCount
    }

    func forkCount(for repository: Repository) -> Int {
        forkCounts[repository.id] ?? detailedRepositories[repository.id]?.forksCount ?? repository.forksCount
    }

    func forkedRepository(for repository: Repository) -> Repository? {
        forkedRepositories[repository.id]
    }

    func isForked(_ repository: Repository) -> Bool {
        forkedRepositories[repository.id] != nil
    }

    func isOwnRepository(_ repository: Repository) -> Bool {
        guard let login = currentUserLogin else { return false }
        return login.caseInsensitiveCompare(repository.owner.login) == .orderedSame
    }

    func defaultBranch(for repository: Repository) -> String? {
        detailedRepositories[repository.id]?.defaultBranch ?? repository.defaultBranch
    }

    func isUpdatingWatch(_ repository: Repository) -> Bool {
        pendingWatchRepoIDs.contains(repository.id)
    }

    func isForking(_ repository: Repository) -> Bool {
        pendingForkRepoIDs.contains(repository.id)
    }

    // MARK: - Sync & Mutations

    func refreshState(for repository: Repository) async -> Repository? {
        async let detailTask = try? apiService.fetchRepository(fullName: repository.fullName)

        if GitHubAPIService.hasToken {
            async let subscriptionTask = try? apiService.fetchRepositorySubscription(
                owner: repository.owner.login,
                repo: repository.name
            )
            async let loginTask = resolveCurrentUserLogin()

            let (fetchedDetail, fetchedWatchState, resolvedLogin) = await (
                detailTask,
                subscriptionTask,
                loginTask
            )

            guard !Task.isCancelled else { return fetchedDetail }

            if let fetchedDetail {
                recordAuthoritativeDetail(fetchedDetail, for: repository.id)
            }
            if let fetchedWatchState, !pendingWatchRepoIDs.contains(repository.id) {
                watchStates[repository.id] = fetchedWatchState
            }
            if let resolvedLogin,
               resolvedLogin.caseInsensitiveCompare(repository.owner.login) != .orderedSame {
                await refreshForkStatus(for: repository, currentUserLogin: resolvedLogin)
            }

            return fetchedDetail
        } else {
            let fetchedDetail = await detailTask
            guard !Task.isCancelled else { return fetchedDetail }
            if let fetchedDetail {
                recordAuthoritativeDetail(fetchedDetail, for: repository.id)
            }
            return fetchedDetail
        }
    }

    func updateWatchState(for repository: Repository, to newState: RepoWatchState) async throws {
        guard !pendingWatchRepoIDs.contains(repository.id) else { return }
        let previousState = watchState(for: repository)
        guard newState != previousState else { return }

        let previousCount = watcherCounts[repository.id]
        let currentCount = watcherCount(for: repository)

        watchStates[repository.id] = newState
        if let currentCount {
            if previousState != .watching && newState == .watching {
                watcherCounts[repository.id] = currentCount + 1
            } else if previousState == .watching && newState != .watching {
                watcherCounts[repository.id] = max(0, currentCount - 1)
            }
        }

        pendingWatchRepoIDs.insert(repository.id)
        defer { pendingWatchRepoIDs.remove(repository.id) }

        do {
            try await apiService.updateRepositorySubscription(
                owner: repository.owner.login,
                repo: repository.name,
                state: newState
            )
        } catch GitHubAPIError.insufficientPermissions {
            watchStates[repository.id] = previousState
            watcherCounts[repository.id] = previousCount
            throw RepoInteractionError.message("当前 GITHUB_TOKEN 缺少通知订阅权限（403）。请为 Token 开启 Notifications / 仓库订阅写权限后再试。")
        } catch {
            watchStates[repository.id] = previousState
            watcherCounts[repository.id] = previousCount
            throw error
        }
    }

    func forkRepository(_ repository: Repository, defaultBranchOnly: Bool) async throws -> Repository {
        guard !pendingForkRepoIDs.contains(repository.id) else {
            throw RepoInteractionError.message("正在 Fork 中，请稍候。")
        }

        pendingForkRepoIDs.insert(repository.id)
        defer { pendingForkRepoIDs.remove(repository.id) }

        do {
            let created = try await apiService.forkRepository(
                owner: repository.owner.login,
                repo: repository.name,
                defaultBranchOnly: defaultBranchOnly
            )
            forkedRepositories[repository.id] = created
            recentlyForkedAt[repository.id] = .now
            forkCounts[repository.id] = forkCount(for: repository) + 1
            saveForkedToUserDefaults()
            return created
        } catch GitHubAPIError.insufficientPermissions {
            throw RepoInteractionError.message("当前 GITHUB_TOKEN 缺少创建 Fork 权限（403）。请为 Token 开启 Contents / Administration 或使用含 public_repo 权限的 Classic Token。")
        } catch GitHubAPIError.httpError(statusCode: 422) {
            throw RepoInteractionError.message("无法 Fork 该仓库（HTTP 422），可能已存在同名仓库或仓库限制了 Fork。")
        }
    }

    // MARK: - Private Helpers

    private func recordAuthoritativeDetail(_ detail: Repository, for id: Int) {
        detailedRepositories[id] = detail
        if !pendingWatchRepoIDs.contains(id), let subscribers = detail.subscribersCount {
            watcherCounts[id] = subscribers
        }
        if !pendingForkRepoIDs.contains(id) {
            forkCounts[id] = detail.forksCount
        }
    }

    private func resolveCurrentUserLogin() async -> String? {
        if let cached = currentUserLogin {
            return cached
        }
        if let user = try? await apiService.fetchCurrentUser() {
            currentUserLogin = user.login
            return user.login
        }
        return nil
    }

    private func refreshForkStatus(for repository: Repository, currentUserLogin: String) async {
        do {
            let candidate = try await apiService.fetchRepositoryIfExists(
                owner: currentUserLogin,
                repo: repository.name
            )
            guard !Task.isCancelled else { return }

            if let candidate,
               candidate.isFork,
               (candidate.parent?.id == repository.id || candidate.source?.id == repository.id) {
                if forkedRepositories[repository.id] != candidate {
                    forkedRepositories[repository.id] = candidate
                    saveForkedToUserDefaults()
                }
            } else if candidate == nil {
                if let recentDate = recentlyForkedAt[repository.id],
                   Date.now.timeIntervalSince(recentDate) < 60 {
                    return
                }
                if forkedRepositories.removeValue(forKey: repository.id) != nil {
                    saveForkedToUserDefaults()
                }
            }
        } catch {
            // Network/auth error: preserve existing cached state rather than falsely clearing it.
            return
        }
    }

    private func loadForkedFromUserDefaults() {
        guard let data = UserDefaults.standard.data(forKey: Self.forkedStorageKey),
              let decoded = try? JSONDecoder().decode([String: Repository].self, from: data)
        else {
            return
        }
        var mapped: [Int: Repository] = [:]
        for (key, repo) in decoded {
            if let sourceID = Int(key) {
                mapped[sourceID] = repo
            }
        }
        forkedRepositories = mapped
    }

    private func saveForkedToUserDefaults() {
        var stringKeyed: [String: Repository] = [:]
        for (sourceID, repo) in forkedRepositories {
            stringKeyed[String(sourceID)] = repo
        }
        if let data = try? JSONEncoder().encode(stringKeyed) {
            UserDefaults.standard.set(data, forKey: Self.forkedStorageKey)
        }
    }
}
