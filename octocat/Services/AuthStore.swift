import Foundation
import Observation

@Observable
final class AuthStore: GitHubAuthProviding {
    enum ProtectedAction: String {
        case star = "登录后，回到原页再点一次 Star 即可收藏。"
        case watch = "登录后，回到仓库选择 Watch 通知方式。"
        case fork = "登录后，回到仓库确认 Fork。"
        case following = "登录后即可查看关注动态。"
    }

    enum DeviceFlowState: Equatable, Sendable {
        case idle
        case requestingCode
        case awaitingAuthorization(GitHubDeviceAuthorization)
        case verifying
        case failed(String)
    }

    static let shared = AuthStore()

    private let storage: any AuthCredentialStorage
    private let oauthService: GitHubOAuthService
    private let urlSession: URLSession
    private let clientIDProvider: () -> String?
    private let nowProvider: () -> Date
    private let pollSleep: (TimeInterval) async throws -> Void

    private var pollingTask: Task<Void, Never>?
    private var activeDeviceFlowID: UUID?
    private var activeTokenLoginID: UUID?
    private var refreshTask: Task<GitHubAuthSession, Error>?
    private var activeRefreshID: UUID?
    private var sessionGeneration: Int = 0

    private(set) var session: GitHubAuthSession?
    private(set) var sessionRevision = UUID()
    private(set) var isShowingLoginSheet = false
    private(set) var loginNoticeMessage: String?
    private(set) var deviceFlowState: DeviceFlowState = .idle
    var isSigningInWithToken: Bool { activeTokenLoginID != nil }
    private(set) var tokenLoginError: String?

    init(
        storage: any AuthCredentialStorage = KeychainCredentialStorage(),
        oauthService: GitHubOAuthService = .shared,
        urlSession: URLSession = .shared,
        clientIDProvider: @escaping () -> String? = {
            GitHubOAuthConfig.resolvedClientID()
        },
        nowProvider: @escaping () -> Date = { .now },
        pollSleep: @escaping (TimeInterval) async throws -> Void = { seconds in
            try await Task.sleep(for: .seconds(seconds))
        }
    ) {
        self.storage = storage
        self.oauthService = oauthService
        self.urlSession = urlSession
        self.clientIDProvider = clientIDProvider
        self.nowProvider = nowProvider
        self.pollSleep = pollSleep
        self.session = storage.loadSession()
    }

    // MARK: - Derived State

    var isAuthenticated: Bool {
        hasToken
    }

    var hasToken: Bool {
        guard let token = session?.accessToken.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return false
        }
        return !token.isEmpty
    }

    var cacheScope: String {
        session?.cacheScope ?? ""
    }

    var currentUserLogin: String? {
        session?.userLogin
    }

    var configuredClientID: String? {
        guard let raw = clientIDProvider()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty
        else {
            return nil
        }
        return raw
    }

    var isDeviceFlowConfigured: Bool {
        configuredClientID != nil
    }

    // MARK: - Sheet Presentation

    @discardableResult
    func requireAuthentication(for action: ProtectedAction) -> Bool {
        guard !isAuthenticated else { return true }
        presentLoginSheet(notice: action.rawValue)
        return false
    }

    func presentLoginSheet(notice: String? = nil) {
        loginNoticeMessage = notice
        clearLoginErrors()
        isShowingLoginSheet = true
    }

    func clearLoginErrors() {
        tokenLoginError = nil
        if case .failed = deviceFlowState {
            deviceFlowState = .idle
        }
    }

    func dismissLoginSheet() {
        activeTokenLoginID = nil
        cancelDeviceFlow()
        isShowingLoginSheet = false
        tokenLoginError = nil
        loginNoticeMessage = nil
    }

    // MARK: - Device Flow

    func startDeviceFlow(overrideClientID: String? = nil) async {
        cancelDeviceFlow()

        let resolvedClientID: String? = {
            if let override = overrideClientID?.trimmingCharacters(in: .whitespacesAndNewlines),
               !override.isEmpty {
                return override
            }
            return configuredClientID
        }()

        guard let clientID = resolvedClientID else {
            deviceFlowState = .failed(GitHubAuthError.missingClientID.localizedDescription)
            return
        }

        let flowID = UUID()
        activeDeviceFlowID = flowID
        deviceFlowState = .requestingCode
        tokenLoginError = nil

        let authorization: GitHubDeviceAuthorization
        do {
            authorization = try await oauthService.requestDeviceCode(
                clientID: clientID,
                scope: GitHubOAuthConfig.scopes,
                now: nowProvider()
            )
        } catch is CancellationError {
            return
        } catch {
            guard activeDeviceFlowID == flowID else { return }
            activeDeviceFlowID = nil
            deviceFlowState = .failed(error.localizedDescription)
            return
        }

        guard activeDeviceFlowID == flowID else { return }
        deviceFlowState = .awaitingAuthorization(authorization)

        pollingTask = Task { [weak self] in
            guard let self else { return }
            await self.pollDeviceAuthorization(
                flowID: flowID,
                clientID: clientID,
                authorization: authorization
            )
        }
    }

    func cancelDeviceFlow() {
        activeDeviceFlowID = nil
        pollingTask?.cancel()
        pollingTask = nil
        deviceFlowState = .idle
    }

    private func pollDeviceAuthorization(
        flowID: UUID,
        clientID: String,
        authorization: GitHubDeviceAuthorization
    ) async {
        var interval = max(5, authorization.interval)
        var consecutiveTransientErrors = 0

        while !Task.isCancelled, activeDeviceFlowID == flowID {
            do {
                try await pollSleep(interval)
            } catch {
                return
            }

            guard !Task.isCancelled, activeDeviceFlowID == flowID else { return }

            if nowProvider() >= authorization.expiresAt {
                activeDeviceFlowID = nil
                pollingTask = nil
                deviceFlowState = .failed(GitHubAuthError.expiredDeviceCode.localizedDescription)
                return
            }

            do {
                let result = try await oauthService.pollAccessToken(
                    clientID: clientID,
                    deviceCode: authorization.deviceCode
                )
                guard !Task.isCancelled, activeDeviceFlowID == flowID else { return }

                switch result {
                case .pending:
                    consecutiveTransientErrors = 0
                case .slowDown(let newInterval):
                    consecutiveTransientErrors = 0
                    interval = max(interval + 5, newInterval ?? (interval + 5))
                case .authorized(let payload):
                    await finalizeDeviceFlowLogin(
                        flowID: flowID,
                        clientID: clientID,
                        payload: payload
                    )
                    return
                }
            } catch is CancellationError {
                return
            } catch GitHubAuthError.networkError(let message) {
                consecutiveTransientErrors += 1
                if consecutiveTransientErrors >= 3 {
                    activeDeviceFlowID = nil
                    pollingTask = nil
                    deviceFlowState = .failed(GitHubAuthError.networkError(message).localizedDescription)
                    return
                }
            } catch GitHubAuthError.httpError(let statusCode) where statusCode >= 500 {
                consecutiveTransientErrors += 1
                if consecutiveTransientErrors >= 3 {
                    activeDeviceFlowID = nil
                    pollingTask = nil
                    deviceFlowState = .failed(GitHubAuthError.httpError(statusCode: statusCode).localizedDescription)
                    return
                }
            } catch {
                guard activeDeviceFlowID == flowID else { return }
                activeDeviceFlowID = nil
                pollingTask = nil
                deviceFlowState = .failed(error.localizedDescription)
                return
            }
        }
    }

    private func finalizeDeviceFlowLogin(
        flowID: UUID,
        clientID: String,
        payload: GitHubOAuthTokenPayload
    ) async {
        deviceFlowState = .verifying

        var resolvedLogin: String?
        let verificationAPI = GitHubAPIService(session: urlSession, token: payload.accessToken)
        do {
            resolvedLogin = try await verificationAPI.fetchCurrentUser().login
        } catch GitHubAPIError.unauthorized {
            guard activeDeviceFlowID == flowID else { return }
            activeDeviceFlowID = nil
            pollingTask = nil
            deviceFlowState = .failed(GitHubAuthError.invalidToken.localizedDescription)
            return
        } catch is CancellationError {
            return
        } catch {
            // 避免因短暂网络波动丢失已授权的 OAuth Token。
            resolvedLogin = nil
        }

        guard !Task.isCancelled, activeDeviceFlowID == flowID else { return }

        let now = nowProvider()
        let newSession = GitHubAuthSession(
            accessToken: payload.accessToken,
            refreshToken: payload.refreshToken,
            accessTokenExpiresAt: payload.expiresIn.map { now.addingTimeInterval($0) },
            refreshTokenExpiresAt: payload.refreshTokenExpiresIn.map { now.addingTimeInterval($0) },
            scope: payload.scope,
            clientID: clientID,
            method: .deviceFlow,
            userLogin: resolvedLogin
        )

        do {
            try storage.saveSession(newSession)
        } catch {
            activeDeviceFlowID = nil
            pollingTask = nil
            deviceFlowState = .failed(error.localizedDescription)
            return
        }

        applySignedInSession(newSession)
    }

    // MARK: - Personal Access Token Login

    @discardableResult
    func signInWithPersonalAccessToken(_ rawToken: String) async -> Bool {
        let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            tokenLoginError = "请输入 Personal Access Token。"
            return false
        }
        guard !isSigningInWithToken else { return false }

        let attempt = UUID()
        activeTokenLoginID = attempt
        tokenLoginError = nil
        defer {
            if activeTokenLoginID == attempt { activeTokenLoginID = nil }
        }

        let user: GitHubUser
        do {
            let verificationAPI = GitHubAPIService(session: urlSession, token: trimmed)
            user = try await verificationAPI.fetchCurrentUser()
        } catch GitHubAPIError.unauthorized {
            guard activeTokenLoginID == attempt else { return false }
            tokenLoginError = GitHubAuthError.invalidToken.localizedDescription
            return false
        } catch is CancellationError {
            return false
        } catch {
            guard activeTokenLoginID == attempt else { return false }
            tokenLoginError = error.localizedDescription
            return false
        }
        guard activeTokenLoginID == attempt, !Task.isCancelled else { return false }

        let newSession = GitHubAuthSession(
            accessToken: trimmed,
            refreshToken: nil,
            accessTokenExpiresAt: nil,
            refreshTokenExpiresAt: nil,
            scope: nil,
            clientID: nil,
            method: .personalAccessToken,
            userLogin: user.login
        )

        do {
            try storage.saveSession(newSession)
        } catch {
            tokenLoginError = error.localizedDescription
            return false
        }

        applySignedInSession(newSession)
        return true
    }

    // MARK: - Sign Out

    func signOut() {
        sessionGeneration += 1
        activeTokenLoginID = nil
        activeDeviceFlowID = nil
        pollingTask?.cancel()
        pollingTask = nil
        activeRefreshID = nil
        refreshTask?.cancel()
        refreshTask = nil

        try? storage.deleteSession()

        session = nil
        deviceFlowState = .idle
        tokenLoginError = nil
        loginNoticeMessage = nil
        sessionRevision = UUID()
    }

    // MARK: - GitHubAuthProviding

    func validAccessToken() async throws -> String? {
        guard let current = session else { return nil }
        let now = nowProvider()
        guard current.isAccessTokenExpiringSoon(now: now) else {
            return current.accessToken
        }
        if current.canRefresh(now: now) {
            return try await performCoalescedRefresh(for: current).accessToken
        }
        if current.isAccessTokenExpired(now: now) {
            handleSessionExpired()
            throw GitHubAPIError.unauthorized
        }
        return current.accessToken
    }

    func refreshAfterUnauthorized(failedToken: String) async throws -> String? {
        guard let current = session else { return nil }
        if current.accessToken != failedToken {
            return current.accessToken
        }
        guard current.canRefresh(now: nowProvider()) else {
            // 个人令牌等无法续期的凭据被 GitHub 拒绝后，回到应用内登录页。
            handleSessionExpired()
            return nil
        }
        return try await performCoalescedRefresh(for: current).accessToken
    }

    // MARK: - Private Session Management

    private func applySignedInSession(_ newSession: GitHubAuthSession) {
        sessionGeneration += 1
        activeTokenLoginID = nil
        activeDeviceFlowID = nil
        pollingTask?.cancel()
        pollingTask = nil
        activeRefreshID = nil
        refreshTask?.cancel()
        refreshTask = nil

        session = newSession
        deviceFlowState = .idle
        tokenLoginError = nil
        loginNoticeMessage = nil
        isShowingLoginSheet = false
        sessionRevision = UUID()
    }

    private func handleSessionExpired() {
        sessionGeneration += 1
        activeRefreshID = nil
        refreshTask?.cancel()
        refreshTask = nil

        try? storage.deleteSession()

        session = nil
        loginNoticeMessage = GitHubAuthError.sessionExpired.localizedDescription
        sessionRevision = UUID()
    }

    private func performCoalescedRefresh(for current: GitHubAuthSession) async throws -> GitHubAuthSession {
        if let existingTask = refreshTask {
            return try await existingTask.value
        }

        guard let clientID = current.clientID,
              let refreshToken = current.refreshToken
        else {
            handleSessionExpired()
            throw GitHubAPIError.unauthorized
        }

        let refreshID = UUID()
        let generation = sessionGeneration
        activeRefreshID = refreshID

        // 使用独立 Task 防止单个视图取消导致一次性 refresh_token 刷新中断。
        let task = Task<GitHubAuthSession, Error> { [weak self] in
            defer {
                if let self, self.activeRefreshID == refreshID {
                    self.refreshTask = nil
                    self.activeRefreshID = nil
                }
            }

            guard let self else { throw CancellationError() }

            let payload: GitHubOAuthTokenPayload
            do {
                payload = try await self.oauthService.refreshAccessToken(
                    clientID: clientID,
                    refreshToken: refreshToken
                )
            } catch GitHubAuthError.sessionExpired {
                if self.sessionGeneration == generation {
                    self.handleSessionExpired()
                }
                throw GitHubAPIError.unauthorized
            }

            guard self.sessionGeneration == generation else {
                throw CancellationError()
            }

            let now = self.nowProvider()
            let updated = GitHubAuthSession(
                accessToken: payload.accessToken,
                refreshToken: payload.refreshToken ?? current.refreshToken,
                accessTokenExpiresAt: payload.expiresIn.map { now.addingTimeInterval($0) },
                refreshTokenExpiresAt: payload.refreshTokenExpiresIn.map { now.addingTimeInterval($0) }
                    ?? (payload.refreshToken == nil ? current.refreshTokenExpiresAt : nil),
                scope: payload.scope ?? current.scope,
                clientID: current.clientID,
                method: .deviceFlow,
                userLogin: current.userLogin
            )

            // 必须先持久化新的 refresh_token 再对外返回新 access_token。
            try self.storage.saveSession(updated)
            self.session = updated
            return updated
        }

        refreshTask = task
        return try await task.value
    }
}
