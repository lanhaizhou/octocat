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
            return "GitHub Token 无效或已过期（401），请检查 .env 中的 GITHUB_TOKEN 配置。"
        case .insufficientPermissions:
            return "当前 GITHUB_TOKEN 缺少 Star 写权限（403）。请在 GitHub 中为 Fine-Grained Token 开启 Account permissions → Starring (Read and write)，或使用含 public_repo 权限的 Classic Token。"
        case .rateLimited(let resetDate):
            if let resetDate {
                let minutes = max(1, Int(ceil(resetDate.timeIntervalSinceNow / 60)))
                return "已触发 GitHub 匿名访问频率限制（403），约 \(minutes) 分钟后恢复。可在 .env 中配置 GITHUB_TOKEN 解除限流。"
            }
            return "已触发 GitHub 访问频率限制（403），请稍后再试，或在 .env 中配置 GITHUB_TOKEN。"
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

struct GitHubAPIService: Sendable {
    /// GitHub Personal Access Token（如 `ghp_xxx` 或 `github_pat_xxx`），从项目根目录的 `.env` 读取 `GITHUB_TOKEN`
    /// 留空时使用匿名公共 API（每小时约 60 次请求，搜索接口每分钟 10 次）
    static let githubToken: String = AppEnvironment.value(for: "GITHUB_TOKEN") ?? ""

    static var hasToken: Bool {
        !githubToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static let shared = GitHubAPIService()

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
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

        guard let url = components.url else {
            throw GitHubAPIError.invalidURL
        }

        let data = try await performRequest(url: url)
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

        let data = try await performRequest(url: url)
        let response = try JSONDecoder().decode(GitHubReadmeResponse.self, from: data)
        return response.decodedText.map {
            ReadmeDocument(
                name: response.name,
                path: response.path,
                markdown: $0,
                rawBaseURL: response.rawBaseURL,
                webBaseURL: response.webBaseURL
            )
        }
    }

    func fetchMarkdownFile(
        owner: String,
        repo: String,
        path: String,
        ref: String? = nil
    ) async throws -> ReadmeDocument? {
        let cleanPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleanPath.isEmpty else {
            throw GitHubAPIError.invalidURL
        }

        func requestDocument(withRef queryRef: String?) async throws -> ReadmeDocument? {
            var components = URLComponents()
            components.scheme = "https"
            components.host = "api.github.com"
            components.path = "/repos/\(owner)/\(repo)/contents/\(cleanPath)"
            if let queryRef, !queryRef.isEmpty {
                components.queryItems = [URLQueryItem(name: "ref", value: queryRef)]
            }

            guard let url = components.url else {
                throw GitHubAPIError.invalidURL
            }

            let data = try await performRequest(url: url)
            let response = try JSONDecoder().decode(GitHubReadmeResponse.self, from: data)
            return response.decodedText.map {
                ReadmeDocument(
                    name: response.name,
                    path: response.path,
                    markdown: $0,
                    rawBaseURL: response.rawBaseURL,
                    webBaseURL: response.webBaseURL
                )
            }
        }

        do {
            return try await requestDocument(withRef: ref)
        } catch GitHubAPIError.httpError(statusCode: 404) where ref != nil {
            return try await requestDocument(withRef: nil)
        }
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

    func fetchUserRepositoryStarSum(username: String, page: Int, perPage: Int = 100) async throws -> Int {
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
            return entries.reduce(0) { $0 + $1.stargazersCount }
        } catch {
            throw GitHubAPIError.decodingError
        }
    }

    func fetchTotalReceivedStars(
        username: String,
        publicReposCount: Int,
        firstPageRepos: [Repository],
        firstPageSize: Int
    ) async -> Int {
        let firstPageSum = firstPageRepos.reduce(0) { $0 + $1.stargazersCount }
        guard publicReposCount > firstPageRepos.count,
              firstPageRepos.count >= firstPageSize,
              firstPageSize > 0
        else {
            return firstPageSum
        }

        if publicReposCount > 1_000 {
            if let searchResponse = try? await searchRepositories(
                query: "user:\(username)",
                sort: "stars",
                page: 1,
                perPage: 100
            ) {
                let searchSum = searchResponse.items.reduce(0) { $0 + $1.stargazersCount }
                return max(firstPageSum, searchSum)
            }
            return firstPageSum
        }

        let totalPages = min((publicReposCount + firstPageSize - 1) / firstPageSize, 10)
        guard totalPages >= 2 else { return firstPageSum }

        let service = self
        let remainingSum = await withTaskGroup(of: Int.self) { group in
            for page in 2...totalPages {
                group.addTask {
                    (try? await service.fetchUserRepositoryStarSum(
                        username: username,
                        page: page,
                        perPage: firstPageSize
                    )) ?? 0
                }
            }

            var sum = 0
            for await pageSum in group {
                sum += pageSum
            }
            return sum
        }

        return firstPageSum + remainingSum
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

    private func performRequest(url: URL, method: String = "GET", body: Data? = nil) async throws -> Data {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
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

        let trimmedToken = Self.githubToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedToken.isEmpty {
            request.setValue("Bearer \(trimmedToken)", forHTTPHeaderField: "Authorization")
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
        guard let resetHeader = response.value(forHTTPHeaderField: "X-RateLimit-Reset"),
              let timestamp = TimeInterval(resetHeader)
        else {
            return nil
        }
        return Date(timeIntervalSince1970: timestamp)
    }
}
