import Foundation
import Testing
@testable import OctocatCore

private struct AuthResponse {
    var status = 200
    var body = ""
    var headers: [String: String] = [:]
}

private final class AuthStubProtocol: URLProtocol, @unchecked Sendable {
    @MainActor static var respond: (URLRequest, String) async throws -> AuthResponse = { _, _ in
        throw URLError(.badURL)
    }
    private var responseTask: Task<Void, Never>?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let capturedRequest = request
        let bodyText = Self.readBody(from: request)
        responseTask = Task { @MainActor in
            do {
                let result = try await Self.respond(capturedRequest, bodyText)
                try Task.checkCancellation()
                let response = try #require(HTTPURLResponse(
                    url: capturedRequest.url!,
                    statusCode: result.status,
                    httpVersion: nil,
                    headerFields: result.headers
                ))
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(result.body.utf8))
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                if !Task.isCancelled {
                    client?.urlProtocol(self, didFailWithError: error)
                }
            }
        }
    }

    override func stopLoading() {
        responseTask?.cancel()
    }

    private static func readBody(from request: URLRequest) -> String {
        if let body = request.httpBody, !body.isEmpty {
            return String(decoding: body, as: UTF8.self)
        }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return String(decoding: data, as: UTF8.self)
    }
}

@MainActor
@Suite(.serialized)
struct AuthTests {
    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AuthStubProtocol.self]
        return URLSession(configuration: configuration)
    }

    private func waitUntil(_ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !ready(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(ready())
    }

    private func userJSON(login: String, id: Int = 1) -> String {
        #"{"id":\#(id),"login":"\#(login)","avatar_url":"","html_url":"https://github.com/\#(login)","public_repos":1,"followers":2,"following":3}"#
    }

    private func repoJSON(_ id: Int) -> String {
        #"{"id":\#(id),"name":"r\#(id)","full_name":"u/r\#(id)","owner":{"login":"u","avatar_url":""},"html_url":"https://github.com/u/r\#(id)","forks_count":0,"stargazers_count":5}"#
    }

    @Test func deviceFlowCompletesWithBackoffAndStableCacheScope() async throws {
        let urlSession = makeSession()
        let storage = InMemoryCredentialStorage()
        let baseDate = Date(timeIntervalSince1970: 1_800_000_000)
        var sleepIntervals: [TimeInterval] = []
        var pollCount = 0
        var deviceCodeBody = ""

        AuthStubProtocol.respond = { request, body in
            switch request.url?.path {
            case "/login/device/code":
                deviceCodeBody = body
                return AuthResponse(
                    body: #"{"device_code":"dev_123","user_code":"ABCD-EFGH","verification_uri":"https://github.com/login/device","expires_in":900,"interval":5}"#
                )
            case "/login/oauth/access_token":
                #expect(!body.contains("client_secret"))
                pollCount += 1
                switch pollCount {
                case 1:
                    return AuthResponse(body: #"{"error":"authorization_pending"}"#)
                case 2:
                    return AuthResponse(body: #"{"error":"slow_down","interval":10}"#)
                default:
                    return AuthResponse(
                        body: #"{"access_token":"ghu_new","refresh_token":"ghr_new","expires_in":28800,"refresh_token_expires_in":15897600,"scope":""}"#
                    )
                }
            case "/user":
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer ghu_new")
                return AuthResponse(body: userJSON(login: "OctoUser"))
            default:
                Issue.record("Unexpected URL: \(request.url?.absoluteString ?? "nil")")
                return AuthResponse(status: 404)
            }
        }

        let authStore = AuthStore(
            storage: storage,
            oauthService: GitHubOAuthService(session: urlSession),
            urlSession: urlSession,
            clientIDProvider: { "cid_test" },
            nowProvider: { baseDate },
            pollSleep: { interval in sleepIntervals.append(interval) }
        )
        authStore.presentLoginSheet(notice: "test")

        await authStore.startDeviceFlow()
        try await waitUntil { authStore.session != nil && authStore.deviceFlowState == .idle }

        #expect(deviceCodeBody.contains("client_id=cid_test"))
        #expect(!deviceCodeBody.contains("client_secret"))
        #expect(!deviceCodeBody.contains(" "))
        #expect(sleepIntervals == [5, 5, 10])
        #expect(pollCount == 3)
        #expect(!authStore.isShowingLoginSheet)
        #expect(authStore.loginNoticeMessage == nil)
        #expect(authStore.session?.method == .deviceFlow)
        #expect(authStore.session?.userLogin == "OctoUser")
        #expect(authStore.session?.refreshToken == "ghr_new")
        #expect(authStore.cacheScope == ".user.octouser")
        #expect(storage.storedSession == authStore.session)
        let restarted = AuthStore(storage: storage, clientIDProvider: { nil }, nowProvider: { baseDate })
        #expect(restarted.isAuthenticated)
        #expect(restarted.session == authStore.session)
        #expect(restarted.session?.clientID == "cid_test")
    }

    @Test func deviceFlowErrorPaths() async throws {
        let urlSession = makeSession()
        let storage = InMemoryCredentialStorage()

        let missingClientStore = AuthStore(
            storage: storage,
            oauthService: GitHubOAuthService(session: urlSession),
            urlSession: urlSession,
            clientIDProvider: { nil }
        )
        await missingClientStore.startDeviceFlow()
        #expect(missingClientStore.deviceFlowState == .failed(GitHubAuthError.missingClientID.localizedDescription))

        AuthStubProtocol.respond = { _, _ in
            AuthResponse(body: #"{"error":"device_flow_disabled"}"#)
        }
        let disabledStore = AuthStore(
            storage: storage,
            oauthService: GitHubOAuthService(session: urlSession),
            urlSession: urlSession,
            clientIDProvider: { "cid_test" }
        )
        await disabledStore.startDeviceFlow()
        #expect(disabledStore.deviceFlowState == .failed(GitHubAuthError.deviceFlowDisabled.localizedDescription))

        for (code, expectedError) in [
            ("access_denied", GitHubAuthError.accessDenied),
            ("expired_token", GitHubAuthError.expiredDeviceCode)
        ] {
            AuthStubProtocol.respond = { request, _ in
                if request.url?.path == "/login/device/code" {
                    return AuthResponse(
                        body: #"{"device_code":"dev_1","user_code":"WXYZ-1234","verification_uri":"https://github.com/login/device","expires_in":900,"interval":5}"#
                    )
                }
                return AuthResponse(body: #"{"error":"\#(code)"}"#)
            }
            let store = AuthStore(
                storage: storage,
                oauthService: GitHubOAuthService(session: urlSession),
                urlSession: urlSession,
                clientIDProvider: { "cid_test" },
                pollSleep: { _ in }
            )
            await store.startDeviceFlow()
            try await waitUntil {
                if case .failed = store.deviceFlowState { return true }
                return false
            }
            #expect(store.deviceFlowState == .failed(expectedError.localizedDescription))
            #expect(store.session == nil)
        }
    }

    @Test func protectedActionsPresentLoginAndAllowCancellation() {
        let store = AuthStore(storage: InMemoryCredentialStorage())
        let revision = store.sessionRevision
        let actions: [AuthStore.ProtectedAction] = [.star, .watch, .fork, .following]
        for action in actions {
            #expect(!store.requireAuthentication(for: action))
            #expect(store.isShowingLoginSheet)
            #expect(store.loginNoticeMessage == action.rawValue)
            store.dismissLoginSheet()
            #expect(!store.isShowingLoginSheet)
            #expect(store.loginNoticeMessage == nil)
            #expect(store.sessionRevision == revision)
        }
    }

    @Test func starLoginKeepsSearchResultsAndDoesNotReplayWrite() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = makeSession()
        let store = AuthStore(storage: InMemoryCredentialStorage(), urlSession: session)
        let api = GitHubAPIService(session: session, authProvider: store)
        let feed = FeedViewModel(apiService: api)
        let stars = StarStore(apiService: api, defaults: defaults)
        var searchCount = 0
        AuthStubProtocol.respond = { request, _ in
            #expect(request.httpMethod == "GET")
            switch request.url?.path {
            case "/search/repositories":
                searchCount += 1
                return AuthResponse(body: #"{"total_count":1,"incomplete_results":false,"items":[\#(repoJSON(42))]}"#)
            case "/user":
                return AuthResponse(body: userJSON(login: "Alice"))
            case "/user/starred":
                return AuthResponse(body: "[]")
            default:
                Issue.record("Unexpected request")
                return AuthResponse(status: 404)
            }
        }
        feed.searchText = "Swift"
        feed.submitSearch()
        try await waitUntil { !feed.isLoading }
        let item = try #require(feed.repositories.first)
        #expect(!store.requireAuthentication(for: .star))
        try #require(await store.signInWithPersonalAccessToken("ghp_valid"))
        feed.handleAuthSessionChanged()
        await stars.handleAuthSessionChanged()
        #expect(!store.isShowingLoginSheet)
        #expect(feed.activeSearchKeyword == "Swift")
        #expect(feed.repositories.map(\.id) == [42])
        #expect(searchCount == 1)
        #expect(!stars.isStarred(item))
        #expect(store.requireAuthentication(for: .star))
        #expect(!store.isShowingLoginSheet)
    }

    @Test func dismissingLoginIgnoresLateTokenVerification() async throws {
        let storage = InMemoryCredentialStorage()
        let store = AuthStore(storage: storage, urlSession: makeSession())
        AuthStubProtocol.respond = { _, _ in
            store.dismissLoginSheet()
            #expect(!store.requireAuthentication(for: .watch))
            return AuthResponse(body: userJSON(login: "Alice"))
        }
        #expect(!store.requireAuthentication(for: .star))
        #expect(await store.signInWithPersonalAccessToken("ghp_old") == false)
        #expect(store.isShowingLoginSheet)
        #expect(store.loginNoticeMessage == AuthStore.ProtectedAction.watch.rawValue)
        #expect(!store.isAuthenticated)
        #expect(storage.storedSession == nil)
    }

    @Test func inlineLoginCanSwitchMethodsAndRetryWithoutPresentingSheet() async {
        let urlSession = makeSession()
        let store = AuthStore(
            storage: InMemoryCredentialStorage(),
            oauthService: GitHubOAuthService(session: urlSession),
            urlSession: urlSession,
            clientIDProvider: { nil }
        )
        AuthStubProtocol.respond = { _, _ in AuthResponse(body: userJSON(login: "Alice")) }

        await store.startDeviceFlow()
        #expect(store.deviceFlowState == .failed(GitHubAuthError.missingClientID.localizedDescription))
        store.clearLoginErrors()
        #expect(store.deviceFlowState == .idle)
        #expect(!(await store.signInWithPersonalAccessToken(" ")))
        #expect(store.tokenLoginError != nil)
        store.clearLoginErrors()
        #expect(store.tokenLoginError == nil)
        #expect(!store.isShowingLoginSheet)

        #expect(await store.signInWithPersonalAccessToken("ghp_test"))
        #expect(store.isAuthenticated)
        #expect(store.currentUserLogin == "Alice")
        store.signOut()
        #expect(!store.isAuthenticated)
        #expect(!store.isShowingLoginSheet)
    }

    @Test func personalAccessTokenLoginValidationAndPersistence() async {
        let urlSession = makeSession()
        let storage = InMemoryCredentialStorage()
        let authStore = AuthStore(
            storage: storage,
            oauthService: GitHubOAuthService(session: urlSession),
            urlSession: urlSession,
            clientIDProvider: { nil }
        )

        var requests = 0
        AuthStubProtocol.respond = { request, _ in
            requests += 1
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer bad" {
                return AuthResponse(status: 401)
            }
            return AuthResponse(body: userJSON(login: "Alice"))
        }

        #expect(!(await authStore.signInWithPersonalAccessToken("   ")))
        #expect(requests == 0)
        #expect(authStore.tokenLoginError != nil)

        #expect(!(await authStore.signInWithPersonalAccessToken("bad")))
        #expect(authStore.tokenLoginError == GitHubAuthError.invalidToken.localizedDescription)
        #expect(authStore.session == nil)

        authStore.presentLoginSheet()
        #expect(await authStore.signInWithPersonalAccessToken("  ghp_good  "))
        #expect(authStore.session?.method == .personalAccessToken)
        #expect(authStore.session?.accessToken == "ghp_good")
        #expect(authStore.session?.userLogin == "Alice")
        #expect(authStore.cacheScope == ".user.alice")
        #expect(!authStore.isShowingLoginSheet)
        #expect(storage.storedSession == authStore.session)
        let restarted = AuthStore(storage: storage)
        #expect(restarted.isAuthenticated)
        #expect(restarted.currentUserLogin == "Alice")
        #expect(restarted.session == authStore.session)
    }

    @Test func personalTokenSurvivesTimeoutAndForbiddenButNotUnauthorized() async throws {
        let urlSession = makeSession()
        let storage = InMemoryCredentialStorage()
        let store = AuthStore(storage: storage, urlSession: urlSession)
        #expect(!store.isAuthenticated)
        AuthStubProtocol.respond = { _, _ in AuthResponse(body: userJSON(login: "Alice")) }
        try #require(await store.signInWithPersonalAccessToken("ghp_valid"))
        let api = GitHubAPIService(session: urlSession, authProvider: store)

        AuthStubProtocol.respond = { _, _ in throw URLError(.timedOut) }
        await #expect(throws: GitHubAPIError.self) { try await api.fetchCurrentUser() }
        #expect(store.isAuthenticated)
        #expect(storage.storedSession?.userLogin == "Alice")

        AuthStubProtocol.respond = { _, _ in AuthResponse(status: 403) }
        await #expect(throws: GitHubAPIError.self) { try await api.fetchCurrentUser() }
        #expect(store.isAuthenticated)
        #expect(storage.storedSession?.userLogin == "Alice")

        AuthStubProtocol.respond = { _, _ in AuthResponse(status: 401) }
        await #expect(throws: GitHubAPIError.self) { try await api.fetchCurrentUser() }
        #expect(!store.isAuthenticated)
        #expect(store.loginNoticeMessage == GitHubAuthError.sessionExpired.localizedDescription)
        #expect(storage.storedSession == nil)
        #expect(!AuthStore(storage: storage).isAuthenticated)
    }

    @Test func delayedUnauthorizedDoesNotRetryWithAnotherAccount() async throws {
        let urlSession = makeSession()
        let storage = InMemoryCredentialStorage()
        let store = AuthStore(storage: storage, urlSession: urlSession)
        let api = GitHubAPIService(session: urlSession, authProvider: store)
        AuthStubProtocol.respond = { _, _ in AuthResponse(body: userJSON(login: "Alice")) }
        try #require(await store.signInWithPersonalAccessToken("ghp_alice"))

        var requestCount = 0
        AuthStubProtocol.respond = { request, _ in
            requestCount += 1
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer ghp_alice" {
                try #require(await store.signInWithPersonalAccessToken("ghp_bob"))
                return AuthResponse(status: 401)
            }
            return AuthResponse(body: userJSON(login: "Bob"))
        }
        defer { AuthStubProtocol.respond = { _, _ in throw URLError(.badURL) } }

        await #expect(throws: GitHubAPIError.self) { try await api.fetchCurrentUser() }
        #expect(requestCount == 2)
        #expect(store.currentUserLogin == "Bob")
        #expect(storage.storedSession?.userLogin == "Bob")
    }

    @Test func proactiveRefreshCoalescesAndSavesBeforeReturning() async throws {
        let urlSession = makeSession()
        let baseDate = Date(timeIntervalSince1970: 1_800_000_000)
        let expiring = GitHubAuthSession(
            accessToken: "ghu_old",
            refreshToken: "ghr_old",
            accessTokenExpiresAt: baseDate.addingTimeInterval(60),
            refreshTokenExpiresAt: baseDate.addingTimeInterval(10_000),
            scope: "",
            clientID: "cid_test",
            method: .deviceFlow,
            userLogin: "OctoUser"
        )
        let storage = InMemoryCredentialStorage(initialSession: expiring)
        let authStore = AuthStore(
            storage: storage,
            oauthService: GitHubOAuthService(session: urlSession),
            urlSession: urlSession,
            clientIDProvider: { "cid_test" },
            nowProvider: { baseDate }
        )
        let api = GitHubAPIService(session: urlSession, authProvider: authStore)

        var refreshCount = 0
        AuthStubProtocol.respond = { request, body in
            if request.url?.path == "/login/oauth/access_token" {
                refreshCount += 1
                #expect(body.contains("grant_type=refresh_token"))
                #expect(body.contains("client_id=cid_test"))
                #expect(body.contains("refresh_token=ghr_old"))
                #expect(!body.contains("client_secret"))
                try await Task.sleep(for: .milliseconds(80))
                return AuthResponse(
                    body: #"{"access_token":"ghu_refreshed","refresh_token":"ghr_refreshed","expires_in":28800,"refresh_token_expires_in":15897600}"#
                )
            }
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer ghu_refreshed")
            return AuthResponse(body: userJSON(login: "OctoUser"))
        }

        async let first = api.fetchCurrentUser()
        async let second = api.fetchCurrentUser()
        let (u1, u2) = try await (first, second)

        #expect(u1.login == "OctoUser")
        #expect(u2.login == "OctoUser")
        #expect(refreshCount == 1)
        #expect(authStore.session?.accessToken == "ghu_refreshed")
        #expect(authStore.session?.refreshToken == "ghr_refreshed")
        #expect(storage.storedSession?.refreshToken == "ghr_refreshed")
        #expect(authStore.cacheScope == ".user.octouser")

        // 保存新凭据失败时不得更新内存中的 Token。
        let failingStorage = InMemoryCredentialStorage(initialSession: expiring)
        failingStorage.saveError = GitHubAuthError.storageFailed("disk full")
        let failStore = AuthStore(
            storage: failingStorage,
            oauthService: GitHubOAuthService(session: urlSession),
            urlSession: urlSession,
            clientIDProvider: { "cid_test" },
            nowProvider: { baseDate }
        )
        do {
            _ = try await failStore.validAccessToken()
            Issue.record("Expected storage error")
        } catch let error as GitHubAuthError {
            #expect(error == .storageFailed("disk full"))
        }
        #expect(failStore.session?.accessToken == "ghu_old")
    }

    @Test func unauthorizedTriggersSingleRefreshRetry() async throws {
        let urlSession = makeSession()
        let baseDate = Date(timeIntervalSince1970: 1_800_000_000)
        let session = GitHubAuthSession(
            accessToken: "ghu_stale",
            refreshToken: "ghr_1",
            accessTokenExpiresAt: baseDate.addingTimeInterval(3_600),
            refreshTokenExpiresAt: baseDate.addingTimeInterval(10_000),
            scope: "",
            clientID: "cid_test",
            method: .deviceFlow,
            userLogin: "OctoUser"
        )
        let storage = InMemoryCredentialStorage(initialSession: session)
        let authStore = AuthStore(
            storage: storage,
            oauthService: GitHubOAuthService(session: urlSession),
            urlSession: urlSession,
            clientIDProvider: { "cid_test" },
            nowProvider: { baseDate }
        )
        let api = GitHubAPIService(session: urlSession, authProvider: authStore)

        var userRequests = 0
        var refreshRequests = 0
        AuthStubProtocol.respond = { request, _ in
            if request.url?.path == "/login/oauth/access_token" {
                refreshRequests += 1
                return AuthResponse(
                    body: #"{"access_token":"ghu_fresh","refresh_token":"ghr_2","expires_in":28800,"refresh_token_expires_in":15897600}"#
                )
            }
            userRequests += 1
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer ghu_stale" {
                return AuthResponse(status: 401)
            }
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer ghu_fresh")
            return AuthResponse(body: userJSON(login: "OctoUser"))
        }

        let user = try await api.fetchCurrentUser()
        #expect(user.login == "OctoUser")
        #expect(userRequests == 2)
        #expect(refreshRequests == 1)
    }

    @Test func refreshErrorDistinguishesExpiredFromTransientFailure() async {
        let urlSession = makeSession()
        let baseDate = Date(timeIntervalSince1970: 1_800_000_000)
        let expiring = GitHubAuthSession(
            accessToken: "ghu_old",
            refreshToken: "ghr_old",
            accessTokenExpiresAt: baseDate.addingTimeInterval(30),
            refreshTokenExpiresAt: baseDate.addingTimeInterval(10_000),
            scope: "",
            clientID: "cid_test",
            method: .deviceFlow,
            userLogin: "OctoUser"
        )
        let storage = InMemoryCredentialStorage(initialSession: expiring)
        let authStore = AuthStore(
            storage: storage,
            oauthService: GitHubOAuthService(session: urlSession),
            urlSession: urlSession,
            clientIDProvider: { "cid_test" },
            nowProvider: { baseDate }
        )

        AuthStubProtocol.respond = { _, _ in AuthResponse(status: 500) }
        do {
            _ = try await authStore.validAccessToken()
            Issue.record("Expected HTTP 500 error")
        } catch let error as GitHubAuthError {
            #expect(error == .httpError(statusCode: 500))
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(authStore.session?.refreshToken == "ghr_old")
        #expect(storage.storedSession?.refreshToken == "ghr_old")

        AuthStubProtocol.respond = { _, _ in
            AuthResponse(body: #"{"error":"bad_refresh_token"}"#)
        }
        do {
            _ = try await authStore.validAccessToken()
            Issue.record("Expected unauthorized after expired refresh token")
        } catch GitHubAPIError.unauthorized {
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(authStore.session == nil)
        #expect(storage.storedSession == nil)
        #expect(authStore.loginNoticeMessage == GitHubAuthError.sessionExpired.localizedDescription)
    }

    @Test func signOutPersistsAcrossRestartsAndResetsStores() async throws {
        let suite = "octocat.tests.auth.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let urlSession = makeSession()
        let savedSession = GitHubAuthSession(
            accessToken: "ghp_saved",
            refreshToken: nil,
            accessTokenExpiresAt: nil,
            refreshTokenExpiresAt: nil,
            scope: nil,
            clientID: nil,
            method: .personalAccessToken,
            userLogin: "SavedUser"
        )
        let storage = InMemoryCredentialStorage(initialSession: savedSession)
        let authStore = AuthStore(
            storage: storage,
            oauthService: GitHubOAuthService(session: urlSession),
            urlSession: urlSession,
            clientIDProvider: { nil }
        )
        #expect(authStore.session?.accessToken == "ghp_saved")

        let api = GitHubAPIService(session: urlSession, authProvider: authStore)
        let starStore = StarStore(apiService: api, defaults: defaults)
        let interactionStore = RepoInteractionStore(apiService: api, defaults: defaults)
        let profileVM = ProfileViewModel(apiService: api)
        let feedVM = FeedViewModel(apiService: api)

        let item = try JSONDecoder().decode(Repository.self, from: Data(repoJSON(7).utf8))
        AuthStubProtocol.respond = { request, _ in
            switch request.url?.path {
            case "/user/starred":
                return AuthResponse(body: "[\(repoJSON(7))]")
            case "/user":
                return AuthResponse(body: userJSON(login: "SavedUser"))
            case "/users/SavedUser/repos":
                return AuthResponse(body: "[\(repoJSON(7))]")
            case "/user/following":
                return AuthResponse(body: "[]")
            default:
                return AuthResponse(status: 404)
            }
        }

        await starStore.syncFromGitHub()
        await profileVM.refresh()
        await feedVM.refreshFollowing()
        #expect(starStore.isStarred(item))
        #expect(profileVM.user?.login == "SavedUser")
        #expect(feedVM.hasLoadedFollowing)

        let oldRevision = authStore.sessionRevision
        authStore.signOut()
        #expect(authStore.session == nil)
        #expect(storage.storedSession == nil)
        #expect(authStore.sessionRevision != oldRevision)

        interactionStore.handleAuthSessionChanged()
        profileVM.handleAuthSessionChanged()
        feedVM.handleAuthSessionChanged()
        await starStore.handleAuthSessionChanged()

        #expect(!starStore.isStarred(item))
        #expect(!starStore.isGitHubSyncEnabled)
        #expect(interactionStore.currentUserLogin == nil)
        #expect(profileVM.user == nil)
        #expect(!feedVM.hasLoadedFollowing)

        let restarted = AuthStore(storage: storage)
        #expect(!restarted.isAuthenticated)
        #expect(restarted.session == nil)
        #expect(try await restarted.validAccessToken() == nil)
    }
}
