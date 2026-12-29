import Foundation
import Testing
@testable import OctocatCore

private struct Response {
    var status = 200
    var body = ""
    var headers: [String: String] = [:]
}

// 只挂在测试的临时 URLSession 上，所有请求都在进程内处理。
private final class StubProtocol: URLProtocol, @unchecked Sendable {
    @MainActor static var respond: (URLRequest) async throws -> Response = { _ in
        throw URLError(.badURL)
    }
    private var responseTask: Task<Void, Never>?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        responseTask = Task { @MainActor in
            do {
                let result = try await Self.respond(request)
                try Task.checkCancellation()
                let response = try #require(HTTPURLResponse(
                    url: request.url!, statusCode: result.status, httpVersion: nil, headerFields: result.headers
                ))
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(result.body.utf8))
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                if !Task.isCancelled { client?.urlProtocol(self, didFailWithError: error) }
            }
        }
    }

    override func stopLoading() { responseTask?.cancel() }
}

@MainActor
@Suite(.serialized)
struct GitHubTests {
    private func service(token: String? = nil) -> GitHubAPIService {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return GitHubAPIService(session: URLSession(configuration: configuration), token: token)
    }

    private func repo(_ id: Int) -> String {
        #"{"id":\#(id),"name":"r\#(id)","full_name":"u/r\#(id)","owner":{"login":"u","avatar_url":""},"html_url":"https://github.com/u/r\#(id)","forks_count":0,"stargazers_count":7}"#
    }

    private func page(_ ids: Range<Int>, total: Int) -> Response {
        let items = ids.map(repo).joined(separator: ",")
        return Response(body: #"{"total_count":\#(total),"incomplete_results":false,"items":[\#(items)]}"#)
    }

    private func waitUntil(_ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !ready(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(ready())
    }

    @Test func searchEncodingAndCachePolicy() async throws {
        var policies: [URLRequest.CachePolicy] = []
        StubProtocol.respond = { request in
            #expect(request.url?.absoluteString.contains("C%2B%2B") == true)
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            policies.append(request.cachePolicy)
            return page(0..<0, total: 0)
        }
        let api = service(token: "   ")
        _ = try await api.searchRepositories(query: "C++")
        _ = try await api.searchRepositories(query: "C++", bypassCache: true)
        #expect(policies == [.useProtocolCachePolicy, .reloadIgnoringLocalCacheData])
    }

    @Test func missingReadmeAndMissingBranch() async throws {
        var requests = 0
        StubProtocol.respond = { _ in
            requests += 1
            return Response(status: 404)
        }
        let api = service()
        let doc = try await api.fetchReadme(owner: "u", repo: "r")
        #expect(doc == nil)
        do {
            _ = try await api.fetchMarkdownFile(owner: "u", repo: "r", path: "intro.md", ref: "old")
            Issue.record("Missing branch returned a document")
        } catch GitHubAPIError.httpError(statusCode: 404) {}
        #expect(requests == 2)
    }

    @Test func retryAfterTakesPrecedence() async throws {
        StubProtocol.respond = { _ in
            Response(status: 429, headers: ["Retry-After": "120", "X-RateLimit-Reset": "1"])
        }
        do {
            _ = try await service().fetchCurrentUser()
            Issue.record("Expected rate limit")
        } catch GitHubAPIError.rateLimited(let reset) {
            let date = try #require(reset)
            #expect((115...121).contains(date.timeIntervalSinceNow))
        }
    }

    @Test func categoryChangeCancelsPaginationAndRestoresCache() async throws {
        var requestedNext = false
        StubProtocol.respond = { request in
            let url = try #require(request.url)
            if url.absoluteString.contains("language:swift") { return page(90..<91, total: 1) }
            if url.absoluteString.contains("page=2&") {
                requestedNext = true
                try await Task.sleep(for: .milliseconds(100))
                return page(20..<30, total: 30)
            }
            return page(0..<10, total: 30)
        }
        let feed = FeedViewModel(apiService: service())
        feed.loadInitialIfNeeded()
        try await waitUntil { !feed.isLoading }
        let last = try #require(feed.repositories.last)
        feed.loadMoreIfNeeded(currentItem: last)
        try await waitUntil { requestedNext }
        feed.selectCategory(.swift)
        try await waitUntil { !feed.isLoading }
        try await Task.sleep(for: .milliseconds(150))
        #expect(feed.repositories.map(\.id) == [90])
        #expect(!feed.isLoadingMore)
        feed.selectCategory(.recommended)
        #expect(feed.repositories.map(\.id) == Array(0..<10))
        #expect(feed.hasMorePages)
    }

    @Test func refreshIncludesPartialPage() async throws {
        StubProtocol.respond = { request in
            request.url?.absoluteString.contains("page=2&") == true
                ? page(20..<21, total: 21) : page(0..<20, total: 21)
        }
        let feed = FeedViewModel(apiService: service())
        feed.searchText = "Swift"
        feed.submitSearch()
        try await waitUntil { !feed.isLoading }
        await feed.refresh()
        #expect(feed.repositories.map(\.id) == [20])
        #expect(!feed.hasMorePages)
    }

    @Test func guestCannotReadLegacyStarsOrChangeRepositories() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let item = try JSONDecoder().decode(Repository.self, from: Data(repo(1).utf8))
        let key = "octocat.saved.repositories.v1"
        let legacy = try JSONEncoder().encode([item])
        defaults.set(legacy, forKey: key)
        StubProtocol.respond = { _ in
            Issue.record("Guest interaction issued a request")
            throw URLError(.badURL)
        }

        let api = service()
        let stars = StarStore(apiService: api, defaults: defaults)
        #expect(stars.repositories.isEmpty)
        #expect(!stars.isStarred(item))
        stars.toggleStar(item)
        await stars.syncFromGitHub()
        #expect(!stars.isStarred(item))
        #expect(!stars.isPending(item))
        #expect(stars.displayedStarCount(for: item) == 7)
        #expect(defaults.data(forKey: key) == legacy)

        let interactions = RepoInteractionStore(apiService: api, defaults: defaults)
        await #expect(throws: GitHubAPIError.self) {
            try await interactions.updateWatchState(for: item, to: .watching)
        }
        await #expect(throws: GitHubAPIError.self) {
            try await interactions.forkRepository(item, defaultBranchOnly: true)
        }
        #expect(interactions.watchState(for: item) == .notWatching)
        #expect(!interactions.isForking(item))
    }

    @Test func githubStarsStayScopedToSignedInAccountDuringSync() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let item = try JSONDecoder().decode(Repository.self, from: Data(repo(1).utf8))
        let remote = StarStore(apiService: service(token: " demo "), defaults: defaults)
        #expect(!remote.isStarred(item))
        var allowSync = false
        StubProtocol.respond = { request in
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer demo")
            if request.httpMethod == "PUT" { return Response(status: 204) }
            if request.httpMethod == "DELETE" { return Response(status: 403) }
            try await waitUntil { allowSync }
            return Response(body: "[]")
        }
        let sync = Task { await remote.syncFromGitHub() }
        try await waitUntil { remote.isSyncing }
        remote.toggleStar(item)
        try await waitUntil { !remote.isPending(item) }
        allowSync = true
        await sync.value
        #expect(remote.isStarred(item))
        #expect(remote.displayedStarCount(for: item) == 8)
        remote.toggleStar(item)
        try await waitUntil { !remote.isPending(item) }
        #expect(remote.syncErrorMessage != nil)
        #expect(remote.isStarred(item))
        #expect(remote.displayedStarCount(for: item) == 8)
        #expect(StarStore(apiService: service(token: "demo"), defaults: defaults).isStarred(item))
        #expect(!StarStore(apiService: service(), defaults: defaults).isStarred(item))
        #expect(!StarStore(apiService: service(token: "other"), defaults: defaults).isStarred(item))
    }

    @Test func organizationLoadsEventsOnDemandAndSkipsStars() async throws {
        var requests: [String] = []
        StubProtocol.respond = { request in
            let path = try #require(request.url?.path)
            requests.append(path)
            switch path {
            case "/users/team":
                return Response(body: #"{"id":9,"login":"team","avatar_url":"","html_url":"","public_repos":1,"followers":2,"following":0,"type":"Organization"}"#)
            case "/users/team/repos":
                return Response(body: "[\(repo(42))]")
            case "/orgs/team/events":
                return Response(body: "[]")
            default:
                Issue.record("Unexpected request for \(path)")
                return Response(status: 404)
            }
        }
        let model = ProfileViewModel(login: "team", apiService: service())
        await model.refresh()
        #expect(model.errorMessage == nil)
        #expect(model.availableTabs == [.repositories, .activity])
        #expect(model.receivedStars.count == 7)
        #expect(!model.receivedStars.isPartial)
        #expect(requests.count == 2)
        model.loadActivitiesIfNeeded()
        model.loadActivitiesIfNeeded()
        try await waitUntil { model.hasLoadedActivities }
        #expect(requests.count == 3)
        #expect(requests.last == "/orgs/team/events")
    }

    @Test func ownProfileDoesNotDependOnPublicStars() async {
        StubProtocol.respond = { request in
            switch request.url?.path {
            case "/user":
                return Response(body: #"{"id":1,"login":"u","avatar_url":"","html_url":"","public_repos":1,"followers":2,"following":0}"#)
            case "/users/u/repos":
                return Response(body: "[\(repo(11))]")
            default:
                Issue.record("Unexpected request")
                return Response(status: 403)
            }
        }
        let model = ProfileViewModel(apiService: service(token: "demo"))
        await model.refresh()
        #expect(model.repositories.first?.id == 11)
        #expect(!model.isLoading)
        #expect(model.errorMessage == nil)
    }

    @Test func incompleteStarStatisticsAreMarked() async throws {
        let item = try JSONDecoder().decode(Repository.self, from: Data(repo(1).utf8))
        StubProtocol.respond = { _ in Response(status: 503) }
        let result = await service().fetchTotalReceivedStars(
            username: "u", publicReposCount: 2, firstPageRepos: [item], firstPageSize: 1
        )
        #expect(result.count == 7)
        #expect(result.isPartial)
    }

    @Test func commitTimestampsAcceptBothFormats() async throws {
        let plain = try #require(Repository.parseISO8601("2026-01-01T00:00:00Z"))
        let fractional = try #require(Repository.parseISO8601("2026-01-01T00:00:00.500Z"))
        #expect(fractional.timeIntervalSince(plain) == 0.5)
        StubProtocol.respond = { _ in
            Response(body: #"[{"commit":{"author":{"date":"2026-01-01T00:00:00.500Z"},"committer":null}}]"#)
        }
        let date = try await service().fetchLatestCommitDate(owner: "u", repo: "r")
        #expect(date == fractional)
    }

    @Test func followingStopsSchedulingOnRateLimit() async throws {
        var repoRequests = 0
        StubProtocol.respond = { request in
            if request.url?.path == "/user/following" {
                let users = (1...50).map { #"{"id":\#($0),"login":"u\#($0)","avatar_url":""}"# }
                return Response(body: "[" + users.joined(separator: ",") + "]")
            }
            repoRequests += 1
            return Response(status: 429)
        }
        let model = FeedViewModel(apiService: service(token: "demo"))
        await model.refreshFollowing()
        #expect((1...6).contains(repoRequests))
        #expect(model.followingErrorMessage != nil)
        #expect(!model.isLoadingFollowing)
    }

    @Test func commitFailuresAndEmptyResultsRetryOnNextVisit() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let item = try JSONDecoder().decode(Repository.self, from: Data(repo(1).utf8))
        var requests = 0
        StubProtocol.respond = { request in
            guard request.url?.path == "/repos/u/r1/commits" else { return Response(body: repo(1)) }
            requests += 1
            switch requests {
            case 1: return Response(status: 503)
            case 2: return Response(body: "[]")
            default: return Response(body: #"[{"commit":{"committer":{"date":"2026-01-01T12:00:00Z"}}}]"#)
            }
        }
        let store = RepoInteractionStore(apiService: service(), defaults: defaults)
        for expected in 1...2 {
            _ = await store.refreshState(for: item)
            #expect(requests == expected)
            #expect(store.commitDateStorageBytes == 0)
        }
        _ = await store.refreshState(for: item)
        #expect(requests == 3)
        let reloaded = RepoInteractionStore(apiService: service(), defaults: defaults)
        #expect(reloaded.latestUpdateText(for: item) != nil)
        _ = await reloaded.refreshState(for: item)
        #expect(requests == 3)
    }

    @Test func failedCommitRefreshPreservesOldDateWithoutExtendingTTL() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "octocat.repo.commitdates.v1"
        let now = Date.now.timeIntervalSinceReferenceDate
        let original = try JSONSerialization.data(withJSONObject: [
            "1": ["date": now - 100_000, "cachedAt": now - 90_000],
            "2": ["date": now - 100_000, "cachedAt": now, "failed": true],
            "3": ["cachedAt": now]
        ])
        defaults.set(original, forKey: key)
        var requests = 0
        StubProtocol.respond = { request in
            if request.url?.lastPathComponent == "commits" { requests += 1 }
            return Response(status: 503)
        }
        let store = RepoInteractionStore(apiService: service(), defaults: defaults)
        for id in 1...3 {
            let item = try JSONDecoder().decode(Repository.self, from: Data(repo(id).utf8))
            let previous = store.latestUpdateText(for: item)
            if id != 3 { #expect(previous != nil) }
            _ = await store.refreshState(for: item)
            #expect(store.latestUpdateText(for: item) == previous)
            _ = await store.refreshState(for: item)
            #expect(requests == id * 2)
        }
        #expect(defaults.data(forKey: key) == original)
    }

    @Test func lateSubscriptionAndCommitCache() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let item = try JSONDecoder().decode(Repository.self, from: Data(repo(1).utf8))
        var subscriptionStarted = false
        var allowOldResponse = false
        var commitRequests = 0
        StubProtocol.respond = { request in
            switch request.url?.path {
            case "/repos/u/r1/subscription":
                if request.httpMethod == "PUT" { return Response(status: 200) }
                subscriptionStarted = true
                try await waitUntil { allowOldResponse }
                return Response(body: #"{"subscribed":false,"ignored":false}"#)
            case "/repos/u/r1/commits":
                commitRequests += 1
                return Response(body: #"[{"commit":{"committer":{"date":"2026-01-01T12:00:00Z"}}}]"#)
            case "/repos/u/r1":
                return Response(body: repo(1))
            default:
                return Response(status: 404)
            }
        }
        let store = RepoInteractionStore(apiService: service(token: "demo"), defaults: defaults)
        let refresh = Task { await store.refreshState(for: item) }
        try await waitUntil { subscriptionStarted }
        try await store.updateWatchState(for: item, to: .watching)
        allowOldResponse = true
        _ = await refresh.value
        #expect(store.watchState(for: item) == .watching)
        #expect(store.commitDateStorageBytes > 0)
        _ = await store.refreshState(for: item)
        #expect(commitRequests == 1)
        store.clearCommitDateCache()
        #expect(store.commitDateStorageBytes == 0)
        #expect(store.latestUpdateText(for: item) == nil)
    }

    @Test func discoveryPoolsContinueFromTheirOwnRefreshPages() async throws {
        var pages: [String: Int] = [:]
        StubProtocol.respond = { request in
            let url = try #require(request.url)
            let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            let sort = try #require(items.first { $0.name == "sort" }?.value)
            let number = try #require(items.first { $0.name == "page" }?.value.flatMap(Int.init))
            pages[sort] = number
            let active = sort == "updated"
            let start = (active ? 0 : 100) + (number - 1) * 10
            return page(start..<(start + 10), total: active ? 20 : 30)
        }
        let model = FeedViewModel(apiService: service())
        model.loadInitialIfNeeded()
        try await waitUntil { !model.isLoading }
        // 两次刷新会依次覆盖尚未访问的第 2、3 页（顺序随机）。
        await model.refresh()
        if pages["stars"] != 3 { await model.refresh() }
        #expect(pages == ["updated": 1, "stars": 3])
        let last = try #require(model.repositories.last)
        model.loadMoreIfNeeded(currentItem: last)
        try await waitUntil { !model.isLoadingMore }
        #expect(pages == ["updated": 2, "stars": 3])
        #expect(model.repositories.count == 30)
        #expect(!model.hasMorePages)
    }

    @Test func channelStoreDefaultsAndPinnedRecommended() throws {
        let suiteName = "octocat.tests.channels.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = FeedChannelStore(defaults: defaults)
        #expect(!store.channels.contains(.recommended))
        #expect(store.discoverTabs.first == .recommended)
        #expect(store.channels == [.typescript, .python, .go, .rust, .swift])
        #expect(store.discoverTabs == [.recommended, .typescript, .python, .go, .rust, .swift])
        #expect(store.isDefaultConfiguration)
    }

    @Test func channelStoreReorderRemoveAddAndPersistence() throws {
        let suiteName = "octocat.tests.channels.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = FeedChannelStore(defaults: defaults)

        // Reorder: move swift (index 4) to index 0
        store.move(from: 4, to: 0)
        #expect(store.channels == [.swift, .typescript, .python, .go, .rust])
        #expect(!store.isDefaultConfiguration)

        // Move forward: move swift (index 0) to index 2
        store.move(from: 0, to: 2)
        #expect(store.channels == [.typescript, .python, .swift, .go, .rust])

        // Remove & available presets
        store.remove(.go)
        #expect(!store.channels.contains(.go))
        #expect(store.availablePresetChannels.contains(.go))

        // Cannot add .recommended
        #expect(!store.add(.recommended))

        // Add preset back
        #expect(store.add(.go))
        #expect(!store.add(.go))
        #expect(store.channels.last == .go)

        // Custom validation & preset matching
        #expect(store.addCustom(title: "   ", kind: .keyword) == .empty)
        #expect(store.addCustom(title: String(repeating: "a", count: 25), kind: .keyword) == .tooLong)
        #expect(store.addCustom(title: "推荐", kind: .keyword) == .reservedRecommended)
        #expect(store.addCustom(title: "Recommended", kind: .language) == .reservedRecommended)

        #expect(store.addCustom(title: "javascript", kind: .language) == .added(.javascript))
        #expect(store.addCustom(title: "js", kind: .keyword) == .duplicate)
        #expect(store.addCustom(title: "cpp", kind: .language) == .added(.cpp))
        #expect(store.addCustom(title: "C++", kind: .language) == .duplicate)

        // Custom language & multi-word keyword queries
        let rubyResult = store.addCustom(title: "Ruby", kind: .language)
        guard case .added(let ruby) = rubyResult else {
            Issue.record("Expected Ruby custom channel to be added")
            return
        }
        #expect(ruby.isCustom)
        #expect(ruby.activeSearchQuery.hasPrefix("language:Ruby "))
        #expect(ruby.risingSearchQuery.hasPrefix("language:Ruby "))

        let mlResult = store.addCustom(title: "machine  learning", kind: .keyword)
        guard case .added(let ml) = mlResult else {
            Issue.record("Expected machine learning custom channel to be added")
            return
        }
        #expect(ml.title == "machine learning")
        #expect(ml.activeSearchQuery.hasPrefix("\"machine learning\" "))
        #expect(ml.risingSearchQuery.hasPrefix("\"machine learning\" "))
        #expect(store.addCustom(title: "Machine Learning", kind: .keyword) == .duplicate)

        // Reload persistence check
        let reloaded = FeedChannelStore(defaults: defaults)
        #expect(reloaded.channels == store.channels)
        #expect(reloaded.discoverTabs.first == .recommended)

        // Reset to default and verify empty persisted state stays empty
        reloaded.remove(.typescript)
        reloaded.resetToDefault()
        #expect(reloaded.channels == FeedCategory.defaultChannels)

        for channel in reloaded.channels {
            reloaded.remove(channel)
        }
        let emptyReloaded = FeedChannelStore(defaults: defaults)
        #expect(emptyReloaded.channels.isEmpty)
        #expect(emptyReloaded.discoverTabs == [.recommended])
    }

    @Test func feedViewModelFallsBackToRecommendedWhenSelectedChannelRemoved() async throws {
        StubProtocol.respond = { _ in page(0..<2, total: 2) }
        let model = FeedViewModel(apiService: service())
        let custom = FeedCategory.custom(title: "Ruby", kind: .language)

        model.selectCategory(custom)
        try await waitUntil { !model.isLoading }
        #expect(model.selectedCategory == custom)

        model.removeCategoryCache(for: custom)
        model.ensureValidCategory(available: [.recommended])
        try await waitUntil { !model.isLoading }
        #expect(model.selectedCategory == .recommended)
    }

    @Test func profileLanguagesReturnAllSortedByCountDescending() async throws {
        func repoJSON(_ id: Int, language: String?) -> String {
            let langField = language.map { #""language":"\#($0)","# } ?? #""language":null,"#
            return #"{"id":\#(id),"name":"r\#(id)","full_name":"polyglot/r\#(id)","owner":{"login":"polyglot","avatar_url":""},"html_url":"https://github.com/polyglot/r\#(id)",\#(langField)"forks_count":0,"stargazers_count":1}"#
        }
        let entries: [String?] = [
            "Python", " Swift ", "Rust", "Go", "Swift",
            "JavaScript", "Rust", "Swift", nil, "", "   "
        ]
        let reposBody = "[" + entries.enumerated().map { repoJSON($0.offset + 1, language: $0.element) }.joined(separator: ",") + "]"

        StubProtocol.respond = { request in
            switch request.url?.path {
            case "/users/polyglot":
                return Response(body: #"{"id":7,"login":"polyglot","avatar_url":"","html_url":"","public_repos":11,"followers":0,"following":0}"#)
            case "/users/polyglot/repos":
                return Response(body: reposBody)
            case "/users/polyglot/starred":
                return Response(body: "[]")
            default:
                Issue.record("Unexpected request for \(request.url?.path ?? "nil")")
                return Response(status: 404)
            }
        }

        let model = ProfileViewModel(login: "polyglot", apiService: service())
        await model.refresh()
        #expect(model.errorMessage == nil)
        #expect(model.languages == ["Swift", "Rust", "Go", "JavaScript", "Python"])
    }
}
