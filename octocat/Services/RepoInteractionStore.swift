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
    private var forkedStorageKey: String {
        "octocat.forked.repositories.v1" + apiService.cacheScope
    }
    private static let commitDateStorageKey = "octocat.repo.commitdates.v1"
    private static let commitDateTTL: TimeInterval = 24 * 60 * 60
    private static let commitDateRetention: TimeInterval = 7 * 24 * 60 * 60

    private struct CachedCommitDate: Codable {
        let date: Date?
        let cachedAt: Date
        // 兼容旧版失败记录，其中的日期只用于展示，不能跳过下次请求。
        var failed: Bool? = nil
    }

    private(set) var detailedRepositories: [Int: Repository] = [:]
    private(set) var watchStates: [Int: RepoWatchState] = [:]
    private(set) var watcherCounts: [Int: Int] = [:]
    private(set) var forkCounts: [Int: Int] = [:]
    private(set) var forkedRepositories: [Int: Repository] = [:]
    private(set) var currentUserLogin: String?
    private(set) var pendingWatchRepoIDs: Set<Int> = []
    private(set) var pendingForkRepoIDs: Set<Int> = []

    private var recentlyForkedAt: [Int: Date] = [:]
    private var commitDateCache: [Int: CachedCommitDate] = [:]
    private let apiService: GitHubAPIService
    private let defaults: UserDefaults

    init(apiService: GitHubAPIService = .shared, defaults: UserDefaults = .standard) {
        self.apiService = apiService
        self.defaults = defaults
        if apiService.hasToken { loadForkedFromUserDefaults() }
        loadCommitDatesFromUserDefaults()
    }

    func handleAuthSessionChanged() {
        watchStates = [:]
        watcherCounts = [:]
        forkedRepositories = [:]
        recentlyForkedAt = [:]
        currentUserLogin = nil
        pendingWatchRepoIDs = []
        pendingForkRepoIDs = []
        if apiService.hasToken {
            loadForkedFromUserDefaults()
        }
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

    func latestUpdateText(for repository: Repository) -> String? {
        if let date = commitDateCache[repository.id]?.date {
            return "更新于 \(Repository.formattedDay(date))"
        }
        return (detailedRepositories[repository.id] ?? repository).formattedPushedDate
    }

    func isUpdatingWatch(_ repository: Repository) -> Bool {
        pendingWatchRepoIDs.contains(repository.id)
    }

    func isForking(_ repository: Repository) -> Bool {
        pendingForkRepoIDs.contains(repository.id)
    }

    var commitDateStorageBytes: Int64 {
        Int64(defaults.data(forKey: Self.commitDateStorageKey)?.count ?? 0)
    }

    func clearCommitDateCache() {
        commitDateCache.removeAll()
        defaults.removeObject(forKey: Self.commitDateStorageKey)
    }

    // MARK: - Sync & Mutations

    func refreshState(for repository: Repository) async -> Repository? {
        let watchBeforeRefresh = watchStates[repository.id]
        let wasUpdatingWatch = isUpdatingWatch(repository)
        let forkBeforeRefresh = recentlyForkedAt[repository.id]
        async let detailTask = try? apiService.fetchRepository(fullName: repository.fullName)
        async let latestCommitTask: Void = fetchLatestCommitDateIfNeeded(for: repository)

        if apiService.hasToken {
            async let subscriptionTask = try? apiService.fetchRepositorySubscription(
                owner: repository.owner.login,
                repo: repository.name
            )
            async let loginTask = resolveCurrentUserLogin()

            let (fetchedDetail, fetchedWatchState, resolvedLogin, _) = await (
                detailTask,
                subscriptionTask,
                loginTask,
                latestCommitTask
            )

            guard !Task.isCancelled else { return fetchedDetail }

            // 详情页加载期间，用户可能已经完成一次订阅或 Fork 操作。
            let watchUnchanged = !wasUpdatingWatch && !isUpdatingWatch(repository)
                && watchBeforeRefresh == watchStates[repository.id]
            if let fetchedDetail {
                detailedRepositories[repository.id] = fetchedDetail
                if watchUnchanged, let subscribers = fetchedDetail.subscribersCount {
                    watcherCounts[repository.id] = subscribers
                }
                if !isForking(repository), forkBeforeRefresh == recentlyForkedAt[repository.id] {
                    forkCounts[repository.id] = fetchedDetail.forksCount
                }
            }
            if watchUnchanged, let fetchedWatchState {
                watchStates[repository.id] = fetchedWatchState
            }
            if let resolvedLogin,
               resolvedLogin.caseInsensitiveCompare(repository.owner.login) != .orderedSame {
                await refreshForkStatus(for: repository, currentUserLogin: resolvedLogin)
            }

            return fetchedDetail
        } else {
            let (fetchedDetail, _) = await (detailTask, latestCommitTask)
            guard !Task.isCancelled else { return fetchedDetail }
            if let fetchedDetail {
                detailedRepositories[repository.id] = fetchedDetail
            }
            return fetchedDetail
        }
    }

    func updateWatchState(for repository: Repository, to newState: RepoWatchState) async throws {
        guard apiService.hasToken else { throw GitHubAPIError.unauthorized }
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
            throw RepoInteractionError.message("当前账号授权缺少通知订阅权限（403），请重新授权并开启 notifications 权限后再试。")
        } catch {
            watchStates[repository.id] = previousState
            watcherCounts[repository.id] = previousCount
            throw error
        }
    }

    func forkRepository(_ repository: Repository, defaultBranchOnly: Bool) async throws -> Repository {
        guard apiService.hasToken else { throw GitHubAPIError.unauthorized }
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
            throw RepoInteractionError.message("当前账号授权缺少创建 Fork 权限（403），请重新授权并开启 public_repo 权限后再试。")
        } catch GitHubAPIError.httpError(statusCode: 422) {
            throw RepoInteractionError.message("无法 Fork 该仓库（HTTP 422），可能已存在同名仓库或仓库限制了 Fork。")
        }
    }

    // MARK: - Private Helpers

    private func fetchLatestCommitDateIfNeeded(for repository: Repository) async {
        if let cached = commitDateCache[repository.id],
           cached.failed != true,
           Date.now.timeIntervalSince(cached.cachedAt) < Self.commitDateTTL {
            return
        }

        // 失败或没有提交时保留旧日期和原始缓存时间，下次进入详情页重试。
        guard let fetched = try? await apiService.fetchLatestCommitDate(
            owner: repository.owner.login,
            repo: repository.name
        ), !Task.isCancelled else { return }

        commitDateCache[repository.id] = CachedCommitDate(date: fetched, cachedAt: .now)
        saveCommitDatesToUserDefaults()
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
            } else {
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
        guard let data = defaults.data(forKey: forkedStorageKey),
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
            defaults.set(data, forKey: forkedStorageKey)
        }
    }

    private func loadCommitDatesFromUserDefaults() {
        guard let data = defaults.data(forKey: Self.commitDateStorageKey),
              let decoded = try? JSONDecoder().decode([String: CachedCommitDate].self, from: data)
        else {
            return
        }
        var mapped: [Int: CachedCommitDate] = [:]
        let cutoff = Date.now.addingTimeInterval(-Self.commitDateRetention)
        for (key, entry) in decoded {
            if let id = Int(key), entry.date != nil, entry.cachedAt > cutoff {
                mapped[id] = entry
            }
        }
        commitDateCache = mapped
    }

    private func saveCommitDatesToUserDefaults() {
        let cutoff = Date.now.addingTimeInterval(-Self.commitDateRetention)
        var stringKeyed: [String: CachedCommitDate] = [:]
        for (id, entry) in commitDateCache where entry.cachedAt > cutoff {
            stringKeyed[String(id)] = entry
        }
        if let data = try? JSONEncoder().encode(stringKeyed) {
            defaults.set(data, forKey: Self.commitDateStorageKey)
        }
    }
}
