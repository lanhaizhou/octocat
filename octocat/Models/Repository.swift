import Foundation

struct GitHubSearchResponse: Codable, Sendable {
    let totalCount: Int
    let incompleteResults: Bool
    let items: [Repository]

    enum CodingKeys: String, CodingKey {
        case totalCount = "total_count"
        case incompleteResults = "incomplete_results"
        case items
    }
}

struct RepositoryReference: Codable, Hashable, Sendable {
    let id: Int
    let fullName: String

    enum CodingKeys: String, CodingKey {
        case id
        case fullName = "full_name"
    }
}

struct Repository: Identifiable, Codable, Hashable, Sendable {
    let id: Int
    let name: String
    let fullName: String
    let owner: RepositoryOwner
    let htmlUrl: String
    let description: String?
    let stargazersCount: Int
    let forksCount: Int
    let language: String?
    let topics: [String]?
    let openIssuesCount: Int?
    let subscribersCount: Int?
    let defaultBranch: String?
    let fork: Bool?
    let parent: RepositoryReference?
    let source: RepositoryReference?
    let pushedAt: String?
    let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case fullName = "full_name"
        case owner
        case htmlUrl = "html_url"
        case description
        case stargazersCount = "stargazers_count"
        case forksCount = "forks_count"
        case language
        case topics
        case openIssuesCount = "open_issues_count"
        case subscribersCount = "subscribers_count"
        case defaultBranch = "default_branch"
        case fork
        case parent
        case source
        case pushedAt = "pushed_at"
        case updatedAt = "updated_at"
    }

    /// GitHub 官方 Open Graph 预览图链接
    var openGraphImageURL: URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "opengraph.githubassets.com"
        components.path = "/1/\(owner.login)/\(name)"
        return components.url
    }

    var htmlURL: URL? {
        URL(string: htmlUrl)
    }

    var displayDescription: String? {
        let trimmed = (description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var displayTopics: [String] {
        topics ?? []
    }

    var formattedStars: String {
        Self.formatCount(stargazersCount)
    }

    var isFork: Bool {
        fork ?? false
    }

    var updatedDate: Date? {
        Self.parseISO8601(updatedAt)
    }

    var pushedDate: Date? {
        Self.parseISO8601(pushedAt)
    }

    var recentPushDate: Date {
        pushedDate ?? updatedDate ?? .distantPast
    }

    var formattedPushedDate: String? {
        if let dateText = Self.formattedDayString(date: pushedDate, raw: pushedAt) {
            return "更新于 \(dateText)"
        }
        if let dateText = Self.formattedDayString(date: updatedDate, raw: updatedAt) {
            return "更新于 \(dateText)"
        }
        return nil
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func formattedDay(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }

    private static func formattedDayString(date: Date?, raw: String?) -> String? {
        if let date {
            return formattedDay(date)
        }
        guard let raw, raw.count >= 10 else { return nil }
        let prefix = String(raw.prefix(10))
        return prefix.contains("-") ? prefix : nil
    }

    static func parseISO8601(_ value: String?) -> Date? {
        guard let value else { return nil }
        return try? Date.ISO8601FormatStyle(includingFractionalSeconds: value.contains(".")).parse(value)
    }

    // MARK: - Feed Cover Layout Metadata

    enum FeedCoverVariant: Sendable, Equatable {
        case pastelQuote(paletteIndex: Int)
        case darkPoster(accentIndex: Int)
        case openGraph
    }

    private var coverLayoutBucket: Int {
        let hash = UInt(bitPattern: id &* 2654435761)
        return Int(hash % 6)
    }

    var feedCoverVariant: FeedCoverVariant {
        let absID = UInt(bitPattern: id)
        switch coverLayoutBucket {
        case 0:
            return .pastelQuote(paletteIndex: Int(absID % 5))
        case 1:
            return .openGraph
        case 2:
            return .darkPoster(accentIndex: Int(absID % 4))
        case 3:
            return .openGraph
        case 4:
            return .pastelQuote(paletteIndex: Int((absID / 3) % 5))
        default:
            return .darkPoster(accentIndex: Int((absID / 5) % 4))
        }
    }

    var feedCoverAspectRatio: Double {
        switch coverLayoutBucket {
        case 0: return 0.78
        case 1: return 2.0
        case 2: return 0.95
        case 3: return 2.0
        case 4: return 0.85
        default: return 0.82
        }
    }

    /// 小红书卡片下方简洁标题（1～2 行）
    var cardHeadline: String {
        let trimmedDesc = (description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch feedCoverVariant {
        case .pastelQuote:
            if let language, !language.isEmpty, name.count <= 18 {
                return "\(name) · \(language)"
            }
            return name
        case .openGraph, .darkPoster:
            return trimmedDesc.isEmpty ? name : "\(name)｜\(trimmedDesc)"
        }
    }

    /// 根据封面宽高比估算卡片总高度，用于双列瀑布流均衡分配与错落感
    var estimatedLayoutWeight: Double {
        let coverHeight = 180.0 / feedCoverAspectRatio
        let titleLines = cardHeadline.count > 16 ? 2.0 : 1.0
        return coverHeight + titleLines * 18.0 + 36.0
    }

    static func formatCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fm", Double(count) / 1_000_000.0)
        } else if count >= 1_000 {
            let value = Double(count) / 1_000.0
            return value >= 100
                ? String(format: "%.0fk", value)
                : String(format: "%.1fk", value)
        } else {
            return "\(count)"
        }
    }
}

struct RepositoryOwner: Codable, Hashable, Sendable {
    let login: String
    let avatarUrl: String

    enum CodingKeys: String, CodingKey {
        case login
        case avatarUrl = "avatar_url"
    }

    var avatarURL: URL? {
        URL(string: avatarUrl)
    }
}

struct GitHubReadmeResponse: Codable, Sendable {
    let name: String?
    let path: String?
    let content: String?
    let encoding: String?
    let downloadUrl: String?
    let htmlUrl: String?

    enum CodingKeys: String, CodingKey {
        case name
        case path
        case content
        case encoding
        case downloadUrl = "download_url"
        case htmlUrl = "html_url"
    }

    var rawBaseURL: URL? {
        downloadUrl.flatMap(URL.init(string:))?.deletingLastPathComponent()
    }

    var webBaseURL: URL? {
        htmlUrl.flatMap(URL.init(string:))?.deletingLastPathComponent()
    }

    var decodedText: String? {
        guard let content else { return nil }
        if encoding == "base64" {
            let cleaned = content
                .replacingOccurrences(of: "\n", with: "")
                .replacingOccurrences(of: "\r", with: "")
            guard let data = Data(base64Encoded: cleaned) else { return nil }
            return String(data: data, encoding: .utf8)
        }
        return content
    }
}

struct ReadmeDocument: Sendable {
    let name: String?
    let path: String?
    let markdown: String
    let rawBaseURL: URL?
    let webBaseURL: URL?
}

enum RepoWatchState: String, Hashable, Sendable {
    case notWatching
    case watching
    case ignoring

    var title: String {
        switch self {
        case .notWatching:
            return "未关注"
        case .watching:
            return "全部动态"
        case .ignoring:
            return "忽略通知"
        }
    }

    var systemImage: String {
        switch self {
        case .notWatching:
            return "eye"
        case .watching:
            return "eye.fill"
        case .ignoring:
            return "eye.slash.fill"
        }
    }
}

struct GitHubRepoSubscription: Decodable, Sendable {
    let subscribed: Bool
    let ignored: Bool

    var watchState: RepoWatchState {
        if ignored {
            return .ignoring
        }
        return subscribed ? .watching : .notWatching
    }
}

struct RepositoryContentEntry: Codable, Hashable, Sendable {
    let name: String
    let path: String
    let type: String
    let size: Int?

    var isDirectory: Bool { type == "dir" }
    var isFile: Bool { type == "file" }
}

struct RepositoryTreeEntry: Codable, Hashable, Sendable {
    let path: String
    let type: String
    let size: Int?

    var isFile: Bool { type == "blob" }
    var isDirectory: Bool { type == "tree" }
    var fileName: String {
        path.split(separator: "/").last.map(String.init) ?? path
    }
}

struct RepositoryTreeResponse: Decodable, Sendable {
    let tree: [RepositoryTreeEntry]
    let truncated: Bool?
}
