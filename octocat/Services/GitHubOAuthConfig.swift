import Foundation

enum GitHubOAuthConfig {
    /// 仅配置公开的 OAuth App Client ID，也可通过 Info.plist 提供。不要在客户端保存 Client Secret。
    static let defaultClientID: String = ""

    /// 最小权限范围：读取用户资料与关注列表、读写公开仓库 Star / Fork、管理仓库 Watch 订阅。
    nonisolated static let scopes: String = "read:user public_repo notifications"

    static let newOAuthAppURL = URL(string: "https://github.com/settings/applications/new")!
    static let newPersonalTokenURL = URL(string: "https://github.com/settings/tokens/new?description=Octocat&scopes=read:user,public_repo,notifications")!

    static func resolvedClientID() -> String? {
        let candidates: [String?] = [
            Bundle.main.object(forInfoDictionaryKey: "GITHUB_OAUTH_CLIENT_ID") as? String,
            defaultClientID
        ]
        for candidate in candidates {
            if let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
               !trimmed.isEmpty {
                return trimmed
            }
        }
        return nil
    }
}
