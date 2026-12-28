import Foundation

enum HomeFeedTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case following
    case discover

    var id: String { rawValue }

    var title: String {
        switch self {
        case .following: return "关注"
        case .discover: return "发现"
        }
    }
}

enum FeedChannelKind: String, Codable, Hashable, Sendable {
    case recommended
    case language
    case topic
    case keyword
}

struct FeedCategory: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let title: String
    let systemImage: String
    let kind: FeedChannelKind
    let queryValue: String
    let activeMinStars: Int
    let activePushedDays: Int
    let risingMinStars: Int
    let risingCreatedDays: Int
    let risingPushedDays: Int

    var isRecommended: Bool {
        kind == .recommended
    }

    var isCustom: Bool {
        id.hasPrefix("custom.")
    }

    // MARK: - Built-in Channels

    static let recommended = FeedCategory(
        id: "recommended",
        title: "推荐",
        systemImage: "sparkles",
        kind: .recommended,
        queryValue: "",
        activeMinStars: 1000,
        activePushedDays: 30,
        risingMinStars: 200,
        risingCreatedDays: 90,
        risingPushedDays: 30
    )

    static let typescript = FeedCategory(
        id: "typescript",
        title: "TypeScript",
        systemImage: "curlybraces",
        kind: .language,
        queryValue: "typescript",
        activeMinStars: 500,
        activePushedDays: 45,
        risingMinStars: 80,
        risingCreatedDays: 90,
        risingPushedDays: 30
    )

    static let python = FeedCategory(
        id: "python",
        title: "Python",
        systemImage: "chevron.left.forwardslash.chevron.right",
        kind: .language,
        queryValue: "python",
        activeMinStars: 500,
        activePushedDays: 45,
        risingMinStars: 80,
        risingCreatedDays: 90,
        risingPushedDays: 30
    )

    static let go = FeedCategory(
        id: "go",
        title: "Go",
        systemImage: "bolt.horizontal",
        kind: .language,
        queryValue: "go",
        activeMinStars: 500,
        activePushedDays: 45,
        risingMinStars: 80,
        risingCreatedDays: 90,
        risingPushedDays: 30
    )

    static let rust = FeedCategory(
        id: "rust",
        title: "Rust",
        systemImage: "gearshape.2",
        kind: .language,
        queryValue: "rust",
        activeMinStars: 300,
        activePushedDays: 45,
        risingMinStars: 50,
        risingCreatedDays: 120,
        risingPushedDays: 45
    )

    static let swift = FeedCategory(
        id: "swift",
        title: "Swift",
        systemImage: "swift",
        kind: .language,
        queryValue: "swift",
        activeMinStars: 150,
        activePushedDays: 60,
        risingMinStars: 30,
        risingCreatedDays: 180,
        risingPushedDays: 60
    )

    // MARK: - Additional Selectable Presets

    static let javascript = FeedCategory(
        id: "javascript",
        title: "JavaScript",
        systemImage: "curlybraces.square",
        kind: .language,
        queryValue: "javascript",
        activeMinStars: 500,
        activePushedDays: 45,
        risingMinStars: 80,
        risingCreatedDays: 90,
        risingPushedDays: 30
    )

    static let java = FeedCategory(
        id: "java",
        title: "Java",
        systemImage: "cup.and.saucer",
        kind: .language,
        queryValue: "java",
        activeMinStars: 500,
        activePushedDays: 45,
        risingMinStars: 80,
        risingCreatedDays: 90,
        risingPushedDays: 30
    )

    static let kotlin = FeedCategory(
        id: "kotlin",
        title: "Kotlin",
        systemImage: "hexagon",
        kind: .language,
        queryValue: "kotlin",
        activeMinStars: 200,
        activePushedDays: 60,
        risingMinStars: 40,
        risingCreatedDays: 150,
        risingPushedDays: 60
    )

    static let cpp = FeedCategory(
        id: "cpp",
        title: "C++",
        systemImage: "cpu",
        kind: .language,
        queryValue: "c++",
        activeMinStars: 400,
        activePushedDays: 45,
        risingMinStars: 60,
        risingCreatedDays: 120,
        risingPushedDays: 45
    )

    static let c = FeedCategory(
        id: "c",
        title: "C",
        systemImage: "memorychip",
        kind: .language,
        queryValue: "c",
        activeMinStars: 300,
        activePushedDays: 60,
        risingMinStars: 50,
        risingCreatedDays: 120,
        risingPushedDays: 60
    )

    static let vue = FeedCategory(
        id: "vue",
        title: "Vue",
        systemImage: "square.stack.3d.up",
        kind: .language,
        queryValue: "vue",
        activeMinStars: 200,
        activePushedDays: 60,
        risingMinStars: 40,
        risingCreatedDays: 150,
        risingPushedDays: 60
    )

    static let dart = FeedCategory(
        id: "dart",
        title: "Dart",
        systemImage: "paperplane",
        kind: .language,
        queryValue: "dart",
        activeMinStars: 150,
        activePushedDays: 60,
        risingMinStars: 30,
        risingCreatedDays: 180,
        risingPushedDays: 60
    )

    static let zig = FeedCategory(
        id: "zig",
        title: "Zig",
        systemImage: "bolt",
        kind: .language,
        queryValue: "zig",
        activeMinStars: 100,
        activePushedDays: 60,
        risingMinStars: 25,
        risingCreatedDays: 180,
        risingPushedDays: 60
    )

    static let shell = FeedCategory(
        id: "shell",
        title: "Shell",
        systemImage: "terminal",
        kind: .language,
        queryValue: "shell",
        activeMinStars: 200,
        activePushedDays: 60,
        risingMinStars: 40,
        risingCreatedDays: 150,
        risingPushedDays: 60
    )

    static let ai = FeedCategory(
        id: "ai",
        title: "AI",
        systemImage: "brain",
        kind: .topic,
        queryValue: "ai",
        activeMinStars: 300,
        activePushedDays: 45,
        risingMinStars: 80,
        risingCreatedDays: 90,
        risingPushedDays: 30
    )

    static let llm = FeedCategory(
        id: "llm",
        title: "LLM",
        systemImage: "bubble.left.and.text.bubble.right",
        kind: .topic,
        queryValue: "llm",
        activeMinStars: 200,
        activePushedDays: 45,
        risingMinStars: 60,
        risingCreatedDays: 90,
        risingPushedDays: 30
    )

    static let ios = FeedCategory(
        id: "ios",
        title: "iOS",
        systemImage: "iphone",
        kind: .topic,
        queryValue: "ios",
        activeMinStars: 150,
        activePushedDays: 60,
        risingMinStars: 30,
        risingCreatedDays: 180,
        risingPushedDays: 60
    )

    // MARK: - Collections & Factory

    static let defaultChannels: [FeedCategory] = [
        .typescript, .python, .go, .rust, .swift
    ]

    static let selectablePresets: [FeedCategory] = [
        .typescript, .python, .go, .rust, .swift,
        .javascript, .java, .kotlin, .cpp, .c,
        .vue, .dart, .zig, .shell,
        .ai, .llm, .ios
    ]

    static let presetsByID: [String: FeedCategory] = Dictionary(
        uniqueKeysWithValues: selectablePresets.map { ($0.id, $0) }
    )

    static func custom(title: String, kind: FeedChannelKind) -> FeedCategory {
        let resolvedKind: FeedChannelKind = kind == .recommended ? .keyword : kind
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedQuery: String = {
            if resolvedKind == .topic {
                return trimmed.hasPrefix("#") ? String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces) : trimmed
            }
            return trimmed
        }()
        let normalizedKey = normalizedQuery
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: "-")
        let icon = resolvedKind == .language ? "chevron.left.forwardslash.chevron.right" : "tag"

        return FeedCategory(
            id: "custom.\(resolvedKind.rawValue).\(normalizedKey)",
            title: trimmed,
            systemImage: icon,
            kind: resolvedKind,
            queryValue: normalizedQuery,
            activeMinStars: 100,
            activePushedDays: 60,
            risingMinStars: 20,
            risingCreatedDays: 180,
            risingPushedDays: 60
        )
    }

    // MARK: - GitHub Search Queries

    /// 近期活跃仓库查询（限定近期有 Push、未归档，配合 sort=updated）
    var activeSearchQuery: String {
        let suffix = "stars:>\(activeMinStars) pushed:>=\(Self.daysAgoDateString(activePushedDays)) archived:false"
        return queryPrefix + suffix
    }

    /// 近期新秀仓库查询（近期创建、近期有 Push、未归档，配合 sort=stars）
    var risingSearchQuery: String {
        let suffix = "created:>=\(Self.daysAgoDateString(risingCreatedDays)) pushed:>=\(Self.daysAgoDateString(risingPushedDays)) stars:>\(risingMinStars) archived:false"
        return queryPrefix + suffix
    }

    private var queryPrefix: String {
        switch kind {
        case .recommended:
            return ""
        case .language:
            return "language:\(Self.formatQueryTerm(queryValue)) "
        case .topic:
            return "topic:\(Self.formatTopicTerm(queryValue)) "
        case .keyword:
            return "\(Self.formatQueryTerm(queryValue)) "
        }
    }

    private static func formatQueryTerm(_ raw: String) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "\"", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.contains(where: \.isWhitespace) {
            return "\"\(cleaned)\""
        }
        return cleaned
    }

    private static func formatTopicTerm(_ raw: String) -> String {
        let stripped = raw
            .replacingOccurrences(of: "\"", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutHash = stripped.hasPrefix("#") ? String(stripped.dropFirst()) : stripped
        return withoutHash
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: "-")
    }

    private static func daysAgoDateString(_ days: Int) -> String {
        let targetDate = Date.now.addingTimeInterval(-Double(days) * 86_400)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: targetDate)
    }
}
