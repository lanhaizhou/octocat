import CryptoKit
import Foundation

enum GitHubAPIError: LocalizedError, Sendable {
    case invalidURL
    case unauthorized
    case insufficientPermissions
    case rateLimited(resetDate: Date?)
    case httpError(statusCode: Int)
    case decodingError
    case networkError(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "请求地址无效，请检查搜索关键词。"
        case .unauthorized:
            return "GitHub Token 无效或已过期（401），请检查 .env 中的 GITHUB_TOKEN。"
        case .insufficientPermissions:
            return "GitHub 拒绝了请求（403），请检查账号及 Token 的访问权限。"
        case .rateLimited(let resetDate):
            if let resetDate, resetDate > .now, resetDate <= Date.distantFuture {
                let minutes = max(1, Int(ceil(resetDate.timeIntervalSinceNow / 60)))
                return "已触发 GitHub 访问频率限制，请约 \(minutes) 分钟后重试。"
            }
            return "已触发 GitHub 访问频率限制，请稍后重试。"
        case .httpError(let statusCode):
            return "GitHub 服务暂时不可用（HTTP \(statusCode)），请稍后重试。"
        case .decodingError:
            return "数据解析失败，请稍后重试。"
        case .networkError(let message):
            return "网络连接失败：\(message)"
        }
    }

    var isRateLimit: Bool {
        if case .rateLimited = self { return true }
        return false
    }
}

struct ReceivedStars: Sendable {
    let count: Int
    let isPartial: Bool
}

struct GitHubAPIService: Sendable {
    static let shared = GitHubAPIService()

    private let session: URLSession
    private let githubToken: String
    let cacheScope: String
    var hasToken: Bool { !githubToken.isEmpty }

    init(
        session: URLSession = .shared,
        token: String? = AppEnvironment.value(for: "GITHUB_TOKEN") ?? ProcessInfo.processInfo.environment["GITHUB_TOKEN"]
    ) {
        self.session = session
        let trimmed = token?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        githubToken = trimmed
        // 保留原有本机收藏，按凭据隔离远端缓存。Token 本身不写入偏好设置。
        cacheScope = trimmed.isEmpty ? "" : "." + Data(SHA256.hash(data: Data(trimmed.utf8))).base64EncodedString()
    }

    func searchRepositories(
        query: String,
        sort: String = "stars",
        page: Int = 1,
        perPage: Int = 20,
        bypassCache: Bool = false
    ) async throws -> GitHubSearchResponse {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/search/repositories"
        components.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "sort", value: sort),
            URLQueryItem(name: "order", value: "desc"),
            URLQueryItem(name: "page", value: "\(page)"),
            URLQueryItem(name: "per_page", value: "\(perPage)")
        ]

        // GitHub 将查询串里的裸加号当成空格，例如 C++。
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else {
            throw GitHubAPIError.invalidURL
        }

        let data = try await performRequest(
            url: url,
            cachePolicy: bypassCache ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy
        )
        do {
            return try JSONDecoder().decode(GitHubSearchResponse.self, from: data)
        } catch {
            throw GitHubAPIError.decodingError
        }
    }

    func fetchReadme(owner: String, repo: String) async throws -> ReadmeDocument? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/repos/\(owner)/\(repo)/readme"

        guard let url = components.url else {
            throw GitHubAPIError.invalidURL
        }

        do {
            return try await fetchDocument(url: url)
        } catch GitHubAPIError.httpError(statusCode: 404) {
            return nil
        }
    }

    func fetchMarkdownFile(
        owner: String,
        repo: String,
        path: String,
        ref: String? = nil
    ) async throws -> ReadmeDocument {
        let cleanPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleanPath.isEmpty else { throw GitHubAPIError.invalidURL }

        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/repos/\(owner)/\(repo)/contents/\(cleanPath)"
        if let ref, !ref.isEmpty {
            components.queryItems = [URLQueryItem(name: "ref", value: ref)]
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = components.url else { throw GitHubAPIError.invalidURL }
        return try await fetchDocument(url: url)
    }

    private func fetchDocument(url: URL) async throws -> ReadmeDocument {
        let data = try await performRequest(url: url)
        guard let response = try? JSONDecoder().decode(GitHubReadmeResponse.self, from: data),
              let markdown = response.decodedText else {
            throw GitHubAPIError.decodingError
        }
        return ReadmeDocument(
            name: response.name,
            path: response.path,
            markdown: markdown,
            rawBaseURL: response.rawBaseURL,
            webBaseURL: response.webBaseURL
        )
    }

    func fetchCurrentUser() async throws -> GitHubUser {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/user"

        guard let url = components.url else {
            throw GitHubAPIError.invalidURL
        }

        let data = try await performRequest(url: url)
        do {
            return try JSONDecoder().decode(GitHubUser.self, from: data)
        } catch {
            throw GitHubAPIError.decodingError
        }
    }

    func fetchUser(username: String) async throws -> GitHubUser {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/users/\(username)"

        guard let url = components.url else {
            throw GitHubAPIError.invalidURL
        }

        let data = try await performRequest(url: url)
        do {
            return try JSONDecoder().decode(GitHubUser.self, from: data)
        } catch {
            throw GitHubAPIError.decodingError
        }
    }

    func fetchUserRepositories(
        username: String,
        sort: String = "updated",
        page: Int = 1,
        perPage: Int = 30
    ) async throws -> [Repository] {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/users/\(username)/repos"
        components.queryItems = [
            URLQueryItem(name: "type", value: "owner"),
            URLQueryItem(name: "sort", value: sort),
            URLQueryItem(name: "per_page", value: "\(perPage)"),
            URLQueryItem(name: "page", value: "\(page)")
        ]

        guard let url = components.url else {
            throw GitHubAPIError.invalidURL
        }

        let data = try await performRequest(url: url)
        do {
            return try JSONDecoder().decode([Repository].self, from: data)
        } catch {
            throw GitHubAPIError.decodingError
        }
    }

    private struct RepositoryStarEntry: Decodable, Sendable {
        let stargazersCount: Int

        enum CodingKeys: String, CodingKey {
            case stargazersCount = "stargazers_count"
        }
    }

    private func fetchUserRepositoryStarSum(username: String, page: Int, perPage: Int) async throws -> (stars: Int, count: Int) {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/users/\(username)/repos"
        components.queryItems = [
            URLQueryItem(name: "type", value: "owner"),
            URLQueryItem(name: "sort", value: "updated"),
            URLQueryItem(name: "per_page", value: "\(perPage)"),
            URLQueryItem(name: "page", value: "\(page)")
        ]

        guard let url = components.url else {
            throw GitHubAPIError.invalidURL
        }

        let data = try await performRequest(url: url)
        do {
            let entries = try JSONDecoder().decode([RepositoryStarEntry].self, from: data)
            return (entries.reduce(0) { $0 + $1.stargazersCount }, entries.count)
        } catch {
            throw GitHubAPIError.decodingError
        }
    }

    func fetchTotalReceivedStars(
        username: String,
        publicReposCount: Int,
        firstPageRepos: [Repository],
        firstPageSize: Int
    ) async -> ReceivedStars {
        let firstPageSum = firstPageRepos.reduce(0) { $0 + $1.stargazersCount }
        let firstPage = ReceivedStars(count: firstPageSum, isPartial: publicReposCount > firstPageRepos.count)
        guard publicReposCount > firstPageRepos.count,
              firstPageRepos.count >= firstPageSize,
              firstPageSize > 0
        else {
            return firstPage
        }

        if publicReposCount > 1_000 {
            if let searchResponse = try? await searchRepositories(
                query: "user:\(username)",
                sort: "stars",
                page: 1,
                perPage: 100
            ) {
                let searchSum = searchResponse.items.reduce(0) { $0 + $1.stargazersCount }
                return ReceivedStars(count: max(firstPageSum, searchSum), isPartial: true)
            }
            return firstPage
        }

        let totalPages = min((publicReposCount + firstPageSize - 1) / firstPageSize, 10)
        guard totalPages >= 2 else { return firstPage }

        let service = self
        return await withTaskGroup(of: (Int, Int).self) { group in
            for page in 2...totalPages {
                group.addTask {
                    (try? await service.fetchUserRepositoryStarSum(
                        username: username,
                        page: page,
                        perPage: firstPageSize
                    )) ?? (0, 0)
                }
            }

            var sum = firstPageSum
            var count = firstPageRepos.count
            for await (pageSum, pageCount) in group {
                sum += pageSum
                count += pageCount
            }
            return ReceivedStars(count: sum, isPartial: count < publicReposCount)
        }
    }

    func fetchUserStarredRepositories(username: String, perPage: Int = 30) async throws -> [Repository] {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/users/\(username)/starred"
        components.queryItems = [
            URLQueryItem(name: "per_page", value: "\(perPage)")
        ]

        guard let url = components.url else {
            throw GitHubAPIError.invalidURL
        }

        let data = try await performRequest(url: url)
        do {
            return try JSONDecoder().decode([Repository].self, from: data)
        } catch {
            throw GitHubAPIError.decodingError
        }
    }

    func fetchAuthenticatedUserStarredRepositories(page: Int = 1, perPage: Int = 100) async throws -> [Repository] {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/user/starred"
        components.queryItems = [
            URLQueryItem(name: "per_page", value: "\(perPage)"),
            URLQueryItem(name: "page", value: "\(page)")
        ]

        guard let url = components.url else {
            throw GitHubAPIError.invalidURL
        }

        let data = try await performRequest(url: url)
        do {
            return try JSONDecoder().decode([Repository].self, from: data)
        } catch {
            throw GitHubAPIError.decodingError
        }
    }

    func fetchAllAuthenticatedUserStarredRepositories(maxPages: Int = 5) async throws -> [Repository] {
        guard maxPages > 0 else { return [] }
        let perPage = 100
        var all: [Repository] = []
        var seenIDs: Set<Int> = []

        for page in 1...maxPages {
            let pageItems = try await fetchAuthenticatedUserStarredRepositories(page: page, perPage: perPage)
            try Task.checkCancellation()

            for repo in pageItems where seenIDs.insert(repo.id).inserted {
                all.append(repo)
            }

            if pageItems.count < perPage {
                break
            }
        }

        return all
    }

    func starRepository(owner: String, repo: String) async throws {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/user/starred/\(owner)/\(repo)"

        guard let url = components.url else {
            throw GitHubAPIError.invalidURL
        }

        _ = try await performRequest(url: url, method: "PUT")
    }

    func unstarRepository(owner: String, repo: String) async throws {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/user/starred/\(owner)/\(repo)"

        guard let url = components.url else {
            throw GitHubAPIError.invalidURL
        }

        _ = try await performRequest(url: url, method: "DELETE")
    }

    func fetchFollowingUsers(perPage: Int = 100) async throws -> [FollowingUser] {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/user/following"
        components.queryItems = [
            URLQueryItem(name: "per_page", value: "\(perPage)")
        ]

        guard let url = components.url else {
            throw GitHubAPIError.invalidURL
        }

        let data = try await performRequest(url: url)
        do {
            return try JSONDecoder().decode([FollowingUser].self, from: data)
        } catch {
            throw GitHubAPIError.decodingError
        }
    }

    func fetchOrganizationPublicEvents(org: String, perPage: Int = 30) async throws -> [GitHubEvent] {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/orgs/\(org)/events"
        components.queryItems = [
            URLQueryItem(name: "per_page", value: "\(perPage)")
        ]

        guard let url = components.url else {
            throw GitHubAPIError.invalidURL
        }

        let data = try await performRequest(url: url)
        do {
            return try JSONDecoder().decode([GitHubEvent].self, from: data)
        } catch {
            throw GitHubAPIError.decodingError
        }
    }

    func fetchUserPublicEvents(username: String, perPage: Int = 30) async throws -> [GitHubEvent] {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/users/\(username)/events/public"
        components.queryItems = [
            URLQueryItem(name: "per_page", value: "\(perPage)")
        ]

        guard let url = components.url else {
            throw GitHubAPIError.invalidURL
        }

        let data = try await performRequest(url: url)
        do {
            return try JSONDecoder().decode([GitHubEvent].self, from: data)
        } catch {
            throw GitHubAPIError.decodingError
        }
    }

    func fetchLatestCommitDate(owner: String, repo: String) async throws -> Date? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/repos/\(owner)/\(repo)/commits"
        components.queryItems = [URLQueryItem(name: "per_page", value: "1")]

        guard let url = components.url else {
            throw GitHubAPIError.invalidURL
        }

        let data = try await performRequest(url: url)
        let entries: [GitHubCommitEntry]
        do {
            entries = try JSONDecoder().decode([GitHubCommitEntry].self, from: data)
        } catch {
            throw GitHubAPIError.decodingError
        }
        guard let commit = entries.first?.commit else { return nil }
        return Repository.parseISO8601(commit.committer?.date) ?? Repository.parseISO8601(commit.author?.date)
    }

    private struct GitHubCommitEntry: Decodable, Sendable {
        struct Commit: Decodable, Sendable {
            struct Signature: Decodable, Sendable {
                let date: String?
            }

            let committer: Signature?
            let author: Signature?
        }

        let commit: Commit
    }

    func fetchRepository(fullName: String) async throws -> Repository {
        let parts = fullName.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else {
            throw GitHubAPIError.invalidURL
        }

        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/repos/\(parts[0])/\(parts[1])"

        guard let url = components.url else {
            throw GitHubAPIError.invalidURL
        }

        let data = try await performRequest(url: url)
        do {
            return try JSONDecoder().decode(Repository.self, from: data)
        } catch {
            throw GitHubAPIError.decodingError
        }
    }

    func fetchRepositoryIfExists(owner: String, repo: String) async throws -> Repository? {
        do {
            return try await fetchRepository(fullName: "\(owner)/\(repo)")
        } catch GitHubAPIError.httpError(statusCode: 404) {
            return nil
        }
    }

    func fetchRepositorySubscription(owner: String, repo: String) async throws -> RepoWatchState {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/repos/\(owner)/\(repo)/subscription"

        guard let url = components.url else {
            throw GitHubAPIError.invalidURL
        }

        do {
            let data = try await performRequest(url: url)
            let subscription = try JSONDecoder().decode(GitHubRepoSubscription.self, from: data)
            return subscription.watchState
        } catch GitHubAPIError.httpError(statusCode: 404) {
            return .notWatching
        } catch let error as GitHubAPIError {
            throw error
        } catch {
            throw GitHubAPIError.decodingError
        }
    }

    func updateRepositorySubscription(owner: String, repo: String, state: RepoWatchState) async throws {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/repos/\(owner)/\(repo)/subscription"

        guard let url = components.url else {
            throw GitHubAPIError.invalidURL
        }

        switch state {
        case .notWatching:
            _ = try await performRequest(url: url, method: "DELETE")
        case .watching:
            let payload = try JSONSerialization.data(withJSONObject: ["subscribed": true, "ignored": false])
            _ = try await performRequest(url: url, method: "PUT", body: payload)
        case .ignoring:
            let payload = try JSONSerialization.data(withJSONObject: ["subscribed": false, "ignored": true])
            _ = try await performRequest(url: url, method: "PUT", body: payload)
        }
    }

    func forkRepository(owner: String, repo: String, defaultBranchOnly: Bool) async throws -> Repository {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/repos/\(owner)/\(repo)/forks"

        guard let url = components.url else {
            throw GitHubAPIError.invalidURL
        }

        let payload = try JSONSerialization.data(withJSONObject: ["default_branch_only": defaultBranchOnly])
        let data = try await performRequest(url: url, method: "POST", body: payload)
        do {
            return try JSONDecoder().decode(Repository.self, from: data)
        } catch {
            throw GitHubAPIError.decodingError
        }
    }

    private func performRequest(
        url: URL,
        method: String = "GET",
        body: Data? = nil,
        cachePolicy: URLRequest.CachePolicy = .reloadIgnoringLocalCacheData
    ) async throws -> Data {
        var request = URLRequest(url: url)
        request.cachePolicy = cachePolicy
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Octocat-iOS/1.0", forHTTPHeaderField: "User-Agent")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        } else if method == "PUT" {
            request.setValue("0", forHTTPHeaderField: "Content-Length")
        }

        if hasToken {
            request.setValue("Bearer \(githubToken)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw GitHubAPIError.networkError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw GitHubAPIError.networkError("无效的服务器响应")
        }

        switch httpResponse.statusCode {
        case 200..<300:
            return data
        case 401:
            throw GitHubAPIError.unauthorized
        case 429:
            let resetDate = parseRateLimitResetDate(from: httpResponse)
            throw GitHubAPIError.rateLimited(resetDate: resetDate)
        case 403:
            if isRateLimitResponse(httpResponse, data: data) {
                let resetDate = parseRateLimitResetDate(from: httpResponse)
                throw GitHubAPIError.rateLimited(resetDate: resetDate)
            }
            throw GitHubAPIError.insufficientPermissions
        default:
            throw GitHubAPIError.httpError(statusCode: httpResponse.statusCode)
        }
    }

    private func isRateLimitResponse(_ response: HTTPURLResponse, data: Data) -> Bool {
        if response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" {
            return true
        }
        if response.value(forHTTPHeaderField: "Retry-After") != nil {
            return true
        }
        if let body = String(data: data, encoding: .utf8),
           body.localizedCaseInsensitiveContains("rate limit") {
            return true
        }
        return false
    }

    private func parseRateLimitResetDate(from response: HTTPURLResponse) -> Date? {
        if let retry = response.value(forHTTPHeaderField: "Retry-After"),
           let seconds = TimeInterval(retry), seconds.isFinite, seconds >= 0 {
            return Date.now.addingTimeInterval(seconds)
        }
        guard let resetHeader = response.value(forHTTPHeaderField: "X-RateLimit-Reset"),
              let timestamp = TimeInterval(resetHeader), timestamp.isFinite
        else {
            return nil
        }
        return Date(timeIntervalSince1970: timestamp)
    }
}
