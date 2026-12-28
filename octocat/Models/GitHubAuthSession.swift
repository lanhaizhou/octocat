import CryptoKit
import Foundation

enum GitHubAuthMethod: String, Codable, Hashable, Sendable {
    case deviceFlow
    case personalAccessToken
    case environment
}

struct GitHubAuthSession: Codable, Equatable, Sendable {
    let accessToken: String
    let refreshToken: String?
    let accessTokenExpiresAt: Date?
    let refreshTokenExpiresAt: Date?
    let scope: String?
    let clientID: String?
    let method: GitHubAuthMethod
    let userLogin: String?

    func isAccessTokenExpiringSoon(now: Date = .now, leeway: TimeInterval = 300) -> Bool {
        guard let accessTokenExpiresAt else { return false }
        return now.addingTimeInterval(leeway) >= accessTokenExpiresAt
    }

    func isAccessTokenExpired(now: Date = .now) -> Bool {
        guard let accessTokenExpiresAt else { return false }
        return now >= accessTokenExpiresAt
    }

    func canRefresh(now: Date = .now) -> Bool {
        guard method == .deviceFlow,
              let refreshToken = refreshToken?.trimmingCharacters(in: .whitespacesAndNewlines),
              !refreshToken.isEmpty,
              let clientID = clientID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !clientID.isEmpty
        else {
            return false
        }
        return refreshTokenExpiresAt.map { now < $0 } ?? true
    }

    var cacheScope: String {
        if method != .environment,
           let login = userLogin?.trimmingCharacters(in: .whitespacesAndNewlines),
           !login.isEmpty {
            return ".user." + login.lowercased()
        }
        let trimmed = accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return "." + Data(SHA256.hash(data: Data(trimmed.utf8))).base64EncodedString()
    }

    func updatingUserLogin(_ login: String?) -> GitHubAuthSession {
        let trimmed = login?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = (trimmed?.isEmpty == false) ? trimmed : nil
        return GitHubAuthSession(
            accessToken: accessToken,
            refreshToken: refreshToken,
            accessTokenExpiresAt: accessTokenExpiresAt,
            refreshTokenExpiresAt: refreshTokenExpiresAt,
            scope: scope,
            clientID: clientID,
            method: method,
            userLogin: normalized
        )
    }
}

struct GitHubDeviceAuthorization: Equatable, Sendable {
    let deviceCode: String
    let userCode: String
    let verificationURI: URL
    let expiresAt: Date
    let interval: TimeInterval
}

struct GitHubOAuthTokenPayload: Equatable, Sendable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: TimeInterval?
    let refreshTokenExpiresIn: TimeInterval?
    let scope: String?
}

enum GitHubAuthError: LocalizedError, Equatable, Sendable {
    case missingClientID
    case invalidToken
    case accessDenied
    case expiredDeviceCode
    case deviceFlowDisabled
    case sessionExpired
    case storageFailed(String)
    case httpError(statusCode: Int)
    case decodingError
    case networkError(String)
    case oauthError(code: String, description: String?)

    var errorDescription: String? {
        switch self {
        case .missingClientID:
            return "未配置 GitHub OAuth Client ID，请先配置或使用 Personal Access Token 登录。"
        case .invalidToken:
            return "Personal Access Token 无效或已过期，请检查后重试。"
        case .accessDenied:
            return "你已取消本次 GitHub 授权。"
        case .expiredDeviceCode:
            return "验证码已过期，请重新获取授权码。"
        case .deviceFlowDisabled:
            return "该 OAuth App 未开启 Device Flow，请在 GitHub 开发者设置中启用后再试。"
        case .sessionExpired:
            return "GitHub 登录状态已过期，请重新登录。"
        case .storageFailed(let reason):
            return "无法安全保存登录凭据：\(reason)"
        case .httpError(let statusCode):
            return "GitHub 授权服务暂时不可用（HTTP \(statusCode)），请稍后重试。"
        case .decodingError:
            return "GitHub 授权响应解析失败，请稍后重试。"
        case .networkError(let message):
            return "网络连接失败：\(message)"
        case .oauthError(let code, let description):
            if let description, !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "GitHub 授权失败（\(code)）：\(description)"
            }
            return "GitHub 授权失败（\(code)），请稍后重试。"
        }
    }
}
