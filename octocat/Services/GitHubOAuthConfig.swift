import Foundation

enum GitHubOAuthConfig {
    /// 可在此填入公开的 GitHub OAuth App Client ID（不含 Client Secret）。
    /// Release 构建会排除 `.env`，对外分发前可通过此处或 Info.plist 的 `GITHUB_OAUTH_CLIENT_ID` 提供。
    static let defaultClientID: String = ""

    /// 最小权限范围：读取用户资料与关注列表、读写公开仓库 Star / Fork、管理仓库 Watch 订阅。
    static let scopes: String = "read:user public_repo notifications"

    static let newOAuthAppURL = URL(string: "https://github.com/settings/applications/new")!
    static let newPersonalTokenURL = URL(string: "https://github.com/settings/tokens/new?description=Octocat&scopes=read:user,public_repo,notifications")!

    static func resolvedClientID() -> String? {
        let candidates: [String?] = [
            AppEnvironment.value(for: "GITHUB_OAUTH_CLIENT_ID"),
            ProcessInfo.processInfo.environment["GITHUB_OAUTH_CLIENT_ID"],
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
