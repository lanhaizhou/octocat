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
            return "GitHub 登录凭据无效或已过期（401），请重新登录。"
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

protocol GitHubAuthProviding: Sendable {
    var hasToken: Bool { get }
    var cacheScope: String { get }
    var sessionRevision: UUID { get }
    func validAccessToken() async throws -> String?
    func refreshAfterUnauthorized(failedToken: String) async throws -> String?
}

struct StaticGitHubAuthProvider: GitHubAuthProviding {
    private let token: String
    let cacheScope: String

    var hasToken: Bool { !token.isEmpty }
    let sessionRevision = UUID()

    init(token: String?) {
        let trimmed = token?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.token = trimmed
        // 按凭据隔离远端缓存。Token 本身不写入偏好设置。
        self.cacheScope = trimmed.isEmpty ? "" : "." + Data(SHA256.hash(data: Data(trimmed.utf8))).base64EncodedString()
    }

    func validAccessToken() async throws -> String? {
        token.isEmpty ? nil : token
    }

    func refreshAfterUnauthorized(failedToken: String) async throws -> String? {
        nil
    }
}

struct GitHubAPIService: Sendable {
    static let shared = GitHubAPIService(authProvider: AuthStore.shared)

    private let session: URLSession
    private let authProvider: any GitHubAuthProviding
    var cacheScope: String { authProvider.cacheScope }
    var hasToken: Bool { authProvider.hasToken }

    init(session: URLSession = .shared, token: String?) {
        self.init(session: session, authProvider: StaticGitHubAuthProvider(token: token))
    }

    init(session: URLSession = .shared, authProvider: any GitHubAuthProviding = AuthStore.shared) {
        self.session = session
        self.authProvider = authProvider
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

    func fetchRepositoryRootContents(owner: String, repo: String) async throws -> [RepositoryContentEntry] {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/repos/\(owner)/\(repo)/contents"

        guard let url = components.url else { throw GitHubAPIError.invalidURL }
        do {
            let data = try await performRequest(url: url)
            return try JSONDecoder().decode([RepositoryContentEntry].self, from: data)
        } catch GitHubAPIError.httpError(statusCode: 404) {
            return []
        } catch let error as GitHubAPIError {
            throw error
        } catch {
            throw GitHubAPIError.decodingError
        }
    }

    func fetchTextFile(
        owner: String,
        repo: String,
        path: String,
        ref: String? = nil
    ) async throws -> String? {
        do {
            return try await fetchMarkdownFile(owner: owner, repo: repo, path: path, ref: ref).markdown
        } catch GitHubAPIError.httpError(statusCode: 404), GitHubAPIError.decodingError {
            return nil
        }
    }

    func fetchRepositoryFileTree(
        owner: String,
        repo: String,
        ref: String? = nil
    ) async throws -> [RepositoryTreeEntry] {
        let trimmedRef = ref?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let targetRef = trimmedRef.isEmpty ? "HEAD" : trimmedRef

        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/repos/\(owner)/\(repo)/git/trees/\(targetRef)"
        components.queryItems = [URLQueryItem(name: "recursive", value: "1")]
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")

        guard let url = components.url else { throw GitHubAPIError.invalidURL }
        do {
            let data = try await performRequest(url: url, cachePolicy: .useProtocolCachePolicy)
            return try JSONDecoder().decode(RepositoryTreeResponse.self, from: data).tree
        } catch GitHubAPIError.httpError(statusCode: 404), GitHubAPIError.httpError(statusCode: 409) {
            return []
        } catch let error as GitHubAPIError {
            throw error
        } catch {
            throw GitHubAPIError.decodingError
        }
    }

    func fetchSourceFile(
        owner: String,
        repo: String,
        path: String,
        ref: String? = nil,
        maxBytes: Int = 200_000
    ) async throws -> String? {
        let cleanPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleanPath.isEmpty,
              !cleanPath.split(separator: "/").contains("..")
        else {
            return nil
        }

        let trimmedRef = ref?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let canTryRaw = !trimmedRef.isEmpty
            && trimmedRef != "HEAD"
            && trimmedRef.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
            && !trimmedRef.split(separator: "/").contains("..")

        if canTryRaw {
            var components = URLComponents()
            components.scheme = "https"
            components.host = "raw.githubusercontent.com"
            components.path = "/\(owner)/\(repo)/\(trimmedRef)/\(cleanPath)"
            if let rawURL = components.url {
                var request = URLRequest(url: rawURL)
                request.cachePolicy = .useProtocolCachePolicy
                request.httpMethod = "GET"
                request.timeoutInterval = 15
                request.setValue("text/plain", forHTTPHeaderField: "Accept")
                request.setValue("Octocat-iOS/1.0", forHTTPHeaderField: "User-Agent")

                do {
                    let (data, response) = try await session.data(for: request)
                    if let httpResponse = response as? HTTPURLResponse,
                       (200..<300).contains(httpResponse.statusCode) {
                        guard data.count <= maxBytes, !data.prefix(2048).contains(0) else {
                            return nil
                        }
                        if let text = String(data: data, encoding: .utf8) {
                            return text
                        }
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch let error as URLError where error.code == .cancelled {
                    throw CancellationError()
                } catch {
                    // 公开直链失败时回退到 GitHub contents API。
                }
            }
        }

        guard let fallback = try await fetchTextFile(
            owner: owner,
            repo: repo,
            path: cleanPath,
            ref: trimmedRef.isEmpty ? nil : trimmedRef
        ) else {
            return nil
        }
        guard fallback.utf8.count <= maxBytes, !fallback.utf8.prefix(2048).contains(0) else {
            return nil
        }
        return fallback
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
        let revision = authProvider.sessionRevision
        let token = try await authProvider.validAccessToken()
        let (data, httpResponse) = try await executeRequest(
            url: url,
            method: method,
            body: body,
            cachePolicy: cachePolicy,
            token: token
        )

        // 旧账号的请求不能触发新账号的重试或退出。静默续期不会改变会话版本。
        if httpResponse.statusCode == 401,
           let failedToken = token,
           revision == authProvider.sessionRevision,
           let refreshedToken = try await authProvider.refreshAfterUnauthorized(failedToken: failedToken),
           !refreshedToken.isEmpty {
            let (retryData, retryResponse) = try await executeRequest(
                url: url,
                method: method,
                body: body,
                cachePolicy: cachePolicy,
                token: refreshedToken
            )
            return try handleResponse(data: retryData, httpResponse: retryResponse)
        }

        return try handleResponse(data: data, httpResponse: httpResponse)
    }

    private func executeRequest(
        url: URL,
        method: String,
        body: Data?,
        cachePolicy: URLRequest.CachePolicy,
        token: String?
    ) async throws -> (Data, HTTPURLResponse) {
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

        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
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
        return (data, httpResponse)
    }

    private func handleResponse(data: Data, httpResponse: HTTPURLResponse) throws -> Data {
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
