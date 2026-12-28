import Foundation

enum GitHubDevicePollResult: Equatable, Sendable {
    case authorized(GitHubOAuthTokenPayload)
    case pending
    case slowDown(newInterval: TimeInterval?)
}

struct GitHubOAuthService: Sendable {
    static let shared = GitHubOAuthService()

    private static let deviceCodeURL = URL(string: "https://github.com/login/device/code")!
    private static let accessTokenURL = URL(string: "https://github.com/login/oauth/access_token")!
    private static let formUnreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func requestDeviceCode(
        clientID: String,
        scope: String = GitHubOAuthConfig.scopes,
        now: Date = .now
    ) async throws -> GitHubDeviceAuthorization {
        let trimmedClientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedClientID.isEmpty else {
            throw GitHubAuthError.missingClientID
        }

        var params: [(String, String)] = [("client_id", trimmedClientID)]
        let trimmedScope = scope.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedScope.isEmpty {
            params.append(("scope", trimmedScope))
        }

        let (data, statusCode) = try await performFormPost(url: Self.deviceCodeURL, parameters: params)
        if statusCode >= 500 {
            throw GitHubAuthError.httpError(statusCode: statusCode)
        }

        let decoded: DeviceCodeResponse
        do {
            decoded = try JSONDecoder().decode(DeviceCodeResponse.self, from: data)
        } catch {
            if !(200..<300).contains(statusCode) {
                throw GitHubAuthError.httpError(statusCode: statusCode)
            }
            throw GitHubAuthError.decodingError
        }

        if let errorCode = Self.nonEmpty(decoded.error) {
            switch errorCode {
            case "unauthorized_client", "device_flow_disabled", "unsupported_grant_type":
                throw GitHubAuthError.deviceFlowDisabled
            default:
                throw GitHubAuthError.oauthError(code: errorCode, description: decoded.errorDescription)
            }
        }

        guard (200..<300).contains(statusCode) else {
            throw GitHubAuthError.httpError(statusCode: statusCode)
        }

        guard let deviceCode = Self.nonEmpty(decoded.deviceCode),
              let userCode = Self.nonEmpty(decoded.userCode),
              let verificationString = Self.nonEmpty(decoded.verificationURI),
              let verificationURI = URL(string: verificationString),
              let expiresIn = decoded.expiresIn,
              expiresIn > 0
        else {
            throw GitHubAuthError.decodingError
        }

        let interval = max(5, TimeInterval(decoded.interval ?? 5))
        return GitHubDeviceAuthorization(
            deviceCode: deviceCode,
            userCode: userCode,
            verificationURI: verificationURI,
            expiresAt: now.addingTimeInterval(TimeInterval(expiresIn)),
            interval: interval
        )
    }

    func pollAccessToken(clientID: String, deviceCode: String) async throws -> GitHubDevicePollResult {
        let params: [(String, String)] = [
            ("client_id", clientID.trimmingCharacters(in: .whitespacesAndNewlines)),
            ("device_code", deviceCode),
            ("grant_type", "urn:ietf:params:oauth:grant-type:device_code")
        ]

        let (data, statusCode) = try await performFormPost(url: Self.accessTokenURL, parameters: params)
        if statusCode >= 500 {
            throw GitHubAuthError.httpError(statusCode: statusCode)
        }

        let decoded: TokenResponse
        do {
            decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
        } catch {
            if !(200..<300).contains(statusCode) {
                throw GitHubAuthError.httpError(statusCode: statusCode)
            }
            throw GitHubAuthError.decodingError
        }

        // GitHub 在设备码轮询阶段会返回 HTTP 200 并附带 error 字段。
        if let errorCode = Self.nonEmpty(decoded.error) {
            switch errorCode {
            case "authorization_pending":
                return .pending
            case "slow_down":
                return .slowDown(newInterval: decoded.interval.map { TimeInterval($0) })
            case "access_denied":
                throw GitHubAuthError.accessDenied
            case "expired_token":
                throw GitHubAuthError.expiredDeviceCode
            case "device_flow_disabled", "unauthorized_client":
                throw GitHubAuthError.deviceFlowDisabled
            default:
                throw GitHubAuthError.oauthError(code: errorCode, description: decoded.errorDescription)
            }
        }

        guard (200..<300).contains(statusCode) else {
            throw GitHubAuthError.httpError(statusCode: statusCode)
        }

        guard let payload = decoded.toPayload() else {
            throw GitHubAuthError.decodingError
        }
        return .authorized(payload)
    }

    func refreshAccessToken(clientID: String, refreshToken: String) async throws -> GitHubOAuthTokenPayload {
        // Device Flow 获取的 Token 刷新时无需传递 client_secret。
        let params: [(String, String)] = [
            ("client_id", clientID.trimmingCharacters(in: .whitespacesAndNewlines)),
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken)
        ]

        let (data, statusCode) = try await performFormPost(url: Self.accessTokenURL, parameters: params)
        if statusCode >= 500 {
            throw GitHubAuthError.httpError(statusCode: statusCode)
        }

        let decoded: TokenResponse
        do {
            decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
        } catch {
            if statusCode == 400 || statusCode == 401 {
                throw GitHubAuthError.sessionExpired
            }
            if !(200..<300).contains(statusCode) {
                throw GitHubAuthError.httpError(statusCode: statusCode)
            }
            throw GitHubAuthError.decodingError
        }

        if let errorCode = Self.nonEmpty(decoded.error) {
            switch errorCode {
            case "bad_refresh_token", "invalid_grant", "incorrect_client_credentials", "expired_token", "access_denied":
                throw GitHubAuthError.sessionExpired
            default:
                if statusCode == 400 || statusCode == 401 {
                    throw GitHubAuthError.sessionExpired
                }
                throw GitHubAuthError.oauthError(code: errorCode, description: decoded.errorDescription)
            }
        }

        if statusCode == 400 || statusCode == 401 {
            throw GitHubAuthError.sessionExpired
        }
        guard (200..<300).contains(statusCode) else {
            throw GitHubAuthError.httpError(statusCode: statusCode)
        }

        guard let payload = decoded.toPayload() else {
            throw GitHubAuthError.decodingError
        }
        return payload
    }

    // MARK: - Private Helpers

    private func performFormPost(url: URL, parameters: [(String, String)]) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("Octocat-iOS/1.0", forHTTPHeaderField: "User-Agent")
        request.httpBody = Self.encodeForm(parameters)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw GitHubAuthError.networkError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw GitHubAuthError.networkError("无效的服务器响应")
        }
        return (data, httpResponse.statusCode)
    }

    private static func encodeForm(_ items: [(String, String)]) -> Data {
        let encoded = items.map { key, value in
            let encodedKey = key.addingPercentEncoding(withAllowedCharacters: formUnreserved) ?? key
            let encodedValue = value.addingPercentEncoding(withAllowedCharacters: formUnreserved) ?? value
            return "\(encodedKey)=\(encodedValue)"
        }.joined(separator: "&")
        return Data(encoded.utf8)
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else {
            return nil
        }
        return trimmed
    }

    private struct DeviceCodeResponse: Decodable, Sendable {
        let deviceCode: String?
        let userCode: String?
        let verificationURI: String?
        let expiresIn: Int?
        let interval: Int?
        let error: String?
        let errorDescription: String?

        enum CodingKeys: String, CodingKey {
            case deviceCode = "device_code"
            case userCode = "user_code"
            case verificationURI = "verification_uri"
            case expiresIn = "expires_in"
            case interval
            case error
            case errorDescription = "error_description"
        }
    }

    private struct TokenResponse: Decodable, Sendable {
        let accessToken: String?
        let refreshToken: String?
        let expiresIn: Int?
        let refreshTokenExpiresIn: Int?
        let scope: String?
        let interval: Int?
        let error: String?
        let errorDescription: String?

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case refreshToken = "refresh_token"
            case expiresIn = "expires_in"
            case refreshTokenExpiresIn = "refresh_token_expires_in"
            case scope
            case interval
            case error
            case errorDescription = "error_description"
        }

        func toPayload() -> GitHubOAuthTokenPayload? {
            guard let token = GitHubOAuthService.nonEmpty(accessToken) else {
                return nil
            }
            return GitHubOAuthTokenPayload(
                accessToken: token,
                refreshToken: GitHubOAuthService.nonEmpty(refreshToken),
                expiresIn: expiresIn.map { TimeInterval($0) },
                refreshTokenExpiresIn: refreshTokenExpiresIn.map { TimeInterval($0) },
                scope: GitHubOAuthService.nonEmpty(scope)
            )
        }
    }
}
