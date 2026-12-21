import Foundation

struct FollowingUser: Identifiable, Codable, Hashable, Sendable {
    let id: Int
    let login: String
    let avatarUrl: String
    let htmlUrl: String?

    enum CodingKeys: String, CodingKey {
        case id
        case login
        case avatarUrl = "avatar_url"
        case htmlUrl = "html_url"
    }

    var avatarURL: URL? {
        URL(string: avatarUrl)
    }
}

struct GitHubEvent: Identifiable, Codable, Sendable {
    let id: String
    let type: String
    let actor: GitHubEventActor
    let repo: GitHubEventRepo
    let payload: GitHubEventPayload?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case type
        case actor
        case repo
        case payload
        case createdAt = "created_at"
    }

    struct GitHubEventActor: Codable, Sendable {
        let id: Int
        let login: String
        let avatarUrl: String

        enum CodingKeys: String, CodingKey {
            case id
            case login
            case avatarUrl = "avatar_url"
        }
    }

    struct GitHubEventRepo: Codable, Sendable {
        let id: Int
        let name: String
        let url: String?
    }

    struct GitHubEventPayload: Codable, Sendable {
        let action: String?
        let refType: String?
        let release: GitHubEventRelease?

        enum CodingKeys: String, CodingKey {
            case action
            case refType = "ref_type"
            case release
        }
    }

    struct GitHubEventRelease: Codable, Sendable {
        let tagName: String?
        let name: String?

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case name
        }
    }

    var activityActionText: String? {
        switch type {
        case "WatchEvent":
            return "Star 了"
        case "ForkEvent":
            return "Fork 了"
        case "PublicEvent":
            return "开源了"
        case "CreateEvent":
            return payload?.refType == "repository" ? "新建了" : nil
        case "ReleaseEvent":
            if let tag = payload?.release?.tagName?.trimmingCharacters(in: .whitespacesAndNewlines),
               !tag.isEmpty {
                return "发布了 \(tag)"
            }
            return "发布了新版本"
        default:
            return nil
        }
    }

    var createdDate: Date? {
        guard let createdAt else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: createdAt) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: createdAt)
    }
}

struct FollowingActivityBadge: Hashable, Sendable {
    let actorLogin: String
    let actorAvatarURL: URL?
    let actionText: String
    let createdAt: Date?

    var relativeTimeText: String? {
        guard let createdAt else { return nil }
        let seconds = max(0, Date.now.timeIntervalSince(createdAt))
        if seconds < 60 {
            return "刚刚"
        } else if seconds < 3_600 {
            return "\(Int(seconds / 60))分钟前"
        } else if seconds < 86_400 {
            return "\(Int(seconds / 3_600))小时前"
        } else if seconds < 86_400 * 30 {
            return "\(Int(seconds / 86_400))天前"
        } else {
            let formatter = DateFormatter()
            formatter.dateFormat = "MM-dd"
            return formatter.string(from: createdAt)
        }
    }
}

struct FollowingFeedItem: Identifiable, Hashable, Sendable {
    let id: String
    let repository: Repository
    let badge: FollowingActivityBadge

    init(repository: Repository, badge: FollowingActivityBadge) {
        self.id = "\(repository.id)-\(badge.actorLogin.lowercased())-\(badge.actionText)"
        self.repository = repository
        self.badge = badge
    }
}
