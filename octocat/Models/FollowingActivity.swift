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

struct GitHubEvent: Identifiable, Decodable, Sendable {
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

    struct GitHubEventActor: Decodable, Sendable {
        let id: Int
        let login: String
        let avatarUrl: String

        enum CodingKeys: String, CodingKey {
            case id
            case login
            case avatarUrl = "avatar_url"
        }
    }

    struct GitHubEventRepo: Decodable, Sendable {
        let id: Int
        let name: String
        let url: String?
    }

    struct GitHubEventCommit: Decodable, Sendable {
        let sha: String?
        let message: String?
    }

    struct GitHubEventRelease: Decodable, Sendable {
        let tagName: String?
        let name: String?
        let body: String?
        let htmlUrl: String?

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case name
            case body
            case htmlUrl = "html_url"
        }
    }

    struct GitHubEventPullRequest: Decodable, Sendable {
        let number: Int?
        let title: String?
        let merged: Bool?
        let htmlUrl: String?

        enum CodingKeys: String, CodingKey {
            case number
            case title
            case merged
            case htmlUrl = "html_url"
        }
    }

    struct GitHubEventIssue: Decodable, Sendable {
        struct PullRequestMarker: Codable, Sendable {}

        let number: Int?
        let title: String?
        let htmlUrl: String?
        let pullRequest: PullRequestMarker?

        enum CodingKeys: String, CodingKey {
            case number
            case title
            case htmlUrl = "html_url"
            case pullRequest = "pull_request"
        }

        var isPullRequest: Bool {
            pullRequest != nil
        }
    }

    struct GitHubEventComment: Decodable, Sendable {
        let body: String?
        let htmlUrl: String?

        enum CodingKeys: String, CodingKey {
            case body
            case htmlUrl = "html_url"
        }
    }

    struct GitHubEventReview: Decodable, Sendable {
        let state: String?
        let body: String?
        let htmlUrl: String?

        enum CodingKeys: String, CodingKey {
            case state
            case body
            case htmlUrl = "html_url"
        }
    }

    struct GitHubEventForkee: Decodable, Sendable {
        let fullName: String?
        let htmlUrl: String?

        enum CodingKeys: String, CodingKey {
            case fullName = "full_name"
            case htmlUrl = "html_url"
        }
    }

    struct GitHubEventMember: Decodable, Sendable {
        let login: String?
    }

    struct GitHubEventPayload: Decodable, Sendable {
        let action: String?
        let ref: String?
        let refType: String?
        let description: String?
        let size: Int?
        let distinctSize: Int?
        let number: Int?
        let commits: [GitHubEventCommit]?
        let release: GitHubEventRelease?
        let pullRequest: GitHubEventPullRequest?
        let issue: GitHubEventIssue?
        let comment: GitHubEventComment?
        let review: GitHubEventReview?
        let forkee: GitHubEventForkee?
        let member: GitHubEventMember?

        enum CodingKeys: String, CodingKey {
            case action
            case ref
            case refType = "ref_type"
            case description
            case size
            case distinctSize = "distinct_size"
            case number
            case commits
            case release
            case pullRequest = "pull_request"
            case issue
            case comment
            case review
            case forkee
            case member
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            action = try? container.decodeIfPresent(String.self, forKey: .action)
            ref = try? container.decodeIfPresent(String.self, forKey: .ref)
            refType = try? container.decodeIfPresent(String.self, forKey: .refType)
            description = try? container.decodeIfPresent(String.self, forKey: .description)
            size = try? container.decodeIfPresent(Int.self, forKey: .size)
            distinctSize = try? container.decodeIfPresent(Int.self, forKey: .distinctSize)
            number = try? container.decodeIfPresent(Int.self, forKey: .number)
            commits = try? container.decodeIfPresent([GitHubEventCommit].self, forKey: .commits)
            release = try? container.decodeIfPresent(GitHubEventRelease.self, forKey: .release)
            pullRequest = try? container.decodeIfPresent(GitHubEventPullRequest.self, forKey: .pullRequest)
            issue = try? container.decodeIfPresent(GitHubEventIssue.self, forKey: .issue)
            comment = try? container.decodeIfPresent(GitHubEventComment.self, forKey: .comment)
            review = try? container.decodeIfPresent(GitHubEventReview.self, forKey: .review)
            forkee = try? container.decodeIfPresent(GitHubEventForkee.self, forKey: .forkee)
            member = try? container.decodeIfPresent(GitHubEventMember.self, forKey: .member)
        }
    }

    var createdDate: Date? {
        Repository.parseISO8601(createdAt)
    }

    func toActivityItem() -> UserActivityItem? {
        let fallbackURL = URL(string: "https://github.com/\(repo.name)")
        let mapped: (kind: UserActivityKind, action: String, detail: String?, urlString: String?)?

        switch type {
        case "PushEvent":
            let branch = payload?.ref.map { ref -> String in
                ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : ref
            }.flatMap(Self.trimmedNonEmpty)
            let count = payload?.size ?? payload?.distinctSize ?? payload?.commits?.count
            let action: String
            if let count, count > 0, let branch {
                action = "推送了 \(count) 个提交到 \(branch)"
            } else if let branch {
                action = "推送代码到 \(branch)"
            } else if let count, count > 0 {
                action = "推送了 \(count) 个提交"
            } else {
                action = "推送了新代码"
            }
            let commitMessages = (payload?.commits ?? []).compactMap { Self.firstNonEmptyLine($0.message) }
            let detail: String?
            if let latest = commitMessages.last {
                detail = commitMessages.count > 1 ? "\(latest) 等 \(commitMessages.count) 条提交" : latest
            } else {
                detail = nil
            }
            mapped = (.push, action, detail, nil)

        case "WatchEvent":
            mapped = (.star, "Star 了项目", nil, nil)

        case "ForkEvent":
            let detail = payload?.forkee?.fullName.flatMap(Self.trimmedNonEmpty).map { "派生至 \($0)" }
            mapped = (.fork, "Fork 了项目", detail, payload?.forkee?.htmlUrl)

        case "CreateEvent":
            let refName = Self.trimmedNonEmpty(payload?.ref)
            let action: String
            let detail: String?
            switch payload?.refType {
            case "repository":
                action = "创建了新仓库"
                detail = Self.firstNonEmptyLine(payload?.description)
            case "branch":
                action = refName.map { "创建了分支 \($0)" } ?? "创建了分支"
                detail = nil
            case "tag":
                action = refName.map { "创建了标签 \($0)" } ?? "创建了标签"
                detail = nil
            default:
                return nil
            }
            mapped = (.create, action, detail, nil)

        case "DeleteEvent":
            let refName = Self.trimmedNonEmpty(payload?.ref)
            let action: String
            switch payload?.refType {
            case "branch":
                action = refName.map { "删除了分支 \($0)" } ?? "删除了分支"
            case "tag":
                action = refName.map { "删除了标签 \($0)" } ?? "删除了标签"
            default:
                return nil
            }
            mapped = (.delete, action, nil, nil)

        case "ReleaseEvent":
            let tag = Self.trimmedNonEmpty(payload?.release?.tagName)
            let action = tag.map { "发布了版本 \($0)" } ?? "发布了新版本"
            let releaseName = Self.trimmedNonEmpty(payload?.release?.name)
            let detail: String?
            if let releaseName, releaseName != tag {
                detail = releaseName
            } else {
                detail = Self.firstNonEmptyLine(payload?.release?.body)
            }
            mapped = (.release, action, detail, payload?.release?.htmlUrl)

        case "PullRequestEvent":
            let numberSuffix = (payload?.pullRequest?.number ?? payload?.number).map { " #\($0)" } ?? ""
            let isMerged = payload?.pullRequest?.merged == true
            let kind: UserActivityKind
            let action: String
            switch payload?.action {
            case "opened":
                kind = .pullRequest
                action = "发起了 PR\(numberSuffix)"
            case "closed" where isMerged:
                kind = .pullRequestMerged
                action = "合并了 PR\(numberSuffix)"
            case "closed":
                kind = .pullRequest
                action = "关闭了 PR\(numberSuffix)"
            case "reopened":
                kind = .pullRequest
                action = "重新打开了 PR\(numberSuffix)"
            default:
                kind = .pullRequest
                action = "更新了 PR\(numberSuffix)"
            }
            mapped = (kind, action, Self.firstNonEmptyLine(payload?.pullRequest?.title), payload?.pullRequest?.htmlUrl)

        case "PullRequestReviewEvent":
            let numberSuffix = (payload?.pullRequest?.number ?? payload?.number).map { " #\($0)" } ?? ""
            let isApproved = payload?.review?.state?.lowercased() == "approved"
            let action = isApproved ? "批准了 PR\(numberSuffix)" : "评审了 PR\(numberSuffix)"
            let detail = Self.firstNonEmptyLine(payload?.review?.body)
                ?? Self.firstNonEmptyLine(payload?.pullRequest?.title)
            mapped = (.pullRequestReview, action, detail, payload?.review?.htmlUrl ?? payload?.pullRequest?.htmlUrl)

        case "PullRequestReviewCommentEvent":
            let numberSuffix = (payload?.pullRequest?.number ?? payload?.number).map { " #\($0)" } ?? ""
            let detail = Self.firstNonEmptyLine(payload?.comment?.body)
                ?? Self.firstNonEmptyLine(payload?.pullRequest?.title)
            mapped = (.comment, "评论了 PR\(numberSuffix)", detail, payload?.comment?.htmlUrl ?? payload?.pullRequest?.htmlUrl)

        case "IssuesEvent":
            let numberSuffix = (payload?.issue?.number ?? payload?.number).map { " #\($0)" } ?? ""
            let action: String
            switch payload?.action {
            case "opened":
                action = "提出了 Issue\(numberSuffix)"
            case "closed":
                action = "关闭了 Issue\(numberSuffix)"
            case "reopened":
                action = "重新打开了 Issue\(numberSuffix)"
            default:
                action = "更新了 Issue\(numberSuffix)"
            }
            mapped = (.issue, action, Self.firstNonEmptyLine(payload?.issue?.title), payload?.issue?.htmlUrl)

        case "IssueCommentEvent":
            let numberSuffix = (payload?.issue?.number ?? payload?.number).map { " #\($0)" } ?? ""
            let isPR = payload?.issue?.isPullRequest == true
            let action = isPR ? "评论了 PR\(numberSuffix)" : "评论了 Issue\(numberSuffix)"
            let detail = Self.firstNonEmptyLine(payload?.comment?.body)
                ?? Self.firstNonEmptyLine(payload?.issue?.title)
            mapped = (.comment, action, detail, payload?.comment?.htmlUrl ?? payload?.issue?.htmlUrl)

        case "PublicEvent":
            mapped = (.publicize, "开源了仓库", nil, nil)

        case "CommitCommentEvent":
            mapped = (.comment, "评论了提交", Self.firstNonEmptyLine(payload?.comment?.body), payload?.comment?.htmlUrl)

        case "MemberEvent":
            let login = Self.trimmedNonEmpty(payload?.member?.login)
            let action = login.map { "添加了协作者 \($0)" } ?? "更新了仓库成员"
            mapped = (.member, action, nil, nil)

        case "GollumEvent":
            mapped = (.wiki, "更新了 Wiki", nil, nil)

        default:
            mapped = nil
        }

        guard let mapped else { return nil }
        return UserActivityItem(
            id: id,
            kind: mapped.kind,
            actorLogin: actor.login,
            actorAvatarURL: URL(string: actor.avatarUrl),
            repoFullName: repo.name,
            actionText: mapped.action,
            detailText: mapped.detail,
            createdAt: createdDate,
            webURL: mapped.urlString.flatMap(URL.init(string:)) ?? fallbackURL
        )
    }

    private nonisolated static func trimmedNonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else {
            return nil
        }
        return trimmed
    }

    private nonisolated static func firstNonEmptyLine(_ value: String?) -> String? {
        guard let value else { return nil }
        return value
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })
    }
}

enum UserActivityKind: String, Hashable, Sendable {
    case push
    case star
    case fork
    case create
    case delete
    case release
    case pullRequest
    case pullRequestMerged
    case pullRequestReview
    case issue
    case comment
    case publicize
    case member
    case wiki
}

struct UserActivityItem: Identifiable, Hashable, Sendable {
    let id: String
    let kind: UserActivityKind
    let actorLogin: String
    let actorAvatarURL: URL?
    let repoFullName: String
    let actionText: String
    let detailText: String?
    let createdAt: Date?
    let webURL: URL?

    var relativeTimeText: String? {
        guard let createdAt else { return nil }
        let now = Date.now
        let seconds = max(0, now.timeIntervalSince(createdAt))
        if seconds < 60 {
            return "刚刚"
        } else if seconds < 3_600 {
            return "\(Int(seconds / 60))分钟前"
        } else if seconds < 86_400 {
            return "\(Int(seconds / 3_600))小时前"
        } else if seconds < 86_400 * 30 {
            return "\(Int(seconds / 86_400))天前"
        } else {
            let calendar = Calendar.current
            let formatter = DateFormatter()
            if calendar.isDate(createdAt, equalTo: now, toGranularity: .year) {
                formatter.dateFormat = "MM-dd"
            } else {
                formatter.dateFormat = "yyyy-MM-dd"
            }
            return formatter.string(from: createdAt)
        }
    }
}
