import Foundation

struct GitHubUser: Identifiable, Codable, Hashable, Sendable {
    let id: Int
    let login: String
    let name: String?
    let avatarUrl: String
    let htmlUrl: String
    let bio: String?
    let company: String?
    let location: String?
    let blog: String?
    let publicRepos: Int
    let followers: Int
    let following: Int
    let type: String?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case login
        case name
        case avatarUrl = "avatar_url"
        case htmlUrl = "html_url"
        case bio
        case company
        case location
        case blog
        case publicRepos = "public_repos"
        case followers
        case following
        case type
        case createdAt = "created_at"
    }

    var isOrganization: Bool {
        type?.caseInsensitiveCompare("Organization") == .orderedSame
    }

    var displayName: String {
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? login : trimmed
    }

    var avatarURL: URL? {
        URL(string: avatarUrl)
    }

    var htmlURL: URL? {
        URL(string: htmlUrl)
    }

    var cleanBio: String? {
        Self.trimmedNonEmpty(bio)
    }

    var cleanCompany: String? {
        Self.trimmedNonEmpty(company)
    }

    var cleanLocation: String? {
        Self.trimmedNonEmpty(location)
    }

    var blogDisplayText: String? {
        Self.trimmedNonEmpty(blog)
    }

    var blogURL: URL? {
        guard let text = blogDisplayText else { return nil }
        if text.hasPrefix("http://") || text.hasPrefix("https://") {
            return URL(string: text)
        }
        return URL(string: "https://\(text)")
    }

    var joinedYearText: String? {
        guard let createdAt else { return nil }
        let formatter = ISO8601DateFormatter()
        guard let date = formatter.date(from: createdAt) else { return nil }
        let year = Calendar.current.component(.year, from: date)
        return "\(year) 年加入 GitHub"
    }

    private static func trimmedNonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else {
            return nil
        }
        return trimmed
    }
}

struct UserProfileRoute: Hashable, Sendable {
    let login: String
    let avatarURL: URL?
}
