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

enum FeedCategory: String, CaseIterable, Identifiable, Hashable, Sendable {
    case recommended
    case typescript
    case python
    case go
    case rust
    case swift

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recommended: return "推荐"
        case .typescript: return "TypeScript"
        case .python: return "Python"
        case .go: return "Go"
        case .rust: return "Rust"
        case .swift: return "Swift"
        }
    }

    var systemImage: String {
        switch self {
        case .recommended: return "sparkles"
        case .typescript: return "curlybraces"
        case .python: return "chevron.left.forwardslash.chevron.right"
        case .go: return "bolt.horizontal"
        case .rust: return "gearshape.2"
        case .swift: return "swift"
        }
    }

    /// 近期活跃仓库查询（限定近期有 Push、未归档，配合 sort=updated）
    var activeSearchQuery: String {
        switch self {
        case .recommended:
            return "stars:>1000 pushed:>=\(Self.daysAgoDateString(30)) archived:false"
        case .typescript:
            return "language:typescript stars:>500 pushed:>=\(Self.daysAgoDateString(45)) archived:false"
        case .python:
            return "language:python stars:>500 pushed:>=\(Self.daysAgoDateString(45)) archived:false"
        case .go:
            return "language:go stars:>500 pushed:>=\(Self.daysAgoDateString(45)) archived:false"
        case .rust:
            return "language:rust stars:>300 pushed:>=\(Self.daysAgoDateString(45)) archived:false"
        case .swift:
            return "language:swift stars:>150 pushed:>=\(Self.daysAgoDateString(60)) archived:false"
        }
    }

    /// 近期新秀仓库查询（近期创建、近期有 Push、未归档，配合 sort=stars）
    var risingSearchQuery: String {
        switch self {
        case .recommended:
            return "created:>=\(Self.daysAgoDateString(90)) pushed:>=\(Self.daysAgoDateString(30)) stars:>200 archived:false"
        case .typescript:
            return "language:typescript created:>=\(Self.daysAgoDateString(90)) pushed:>=\(Self.daysAgoDateString(30)) stars:>80 archived:false"
        case .python:
            return "language:python created:>=\(Self.daysAgoDateString(90)) pushed:>=\(Self.daysAgoDateString(30)) stars:>80 archived:false"
        case .go:
            return "language:go created:>=\(Self.daysAgoDateString(90)) pushed:>=\(Self.daysAgoDateString(30)) stars:>80 archived:false"
        case .rust:
            return "language:rust created:>=\(Self.daysAgoDateString(120)) pushed:>=\(Self.daysAgoDateString(45)) stars:>50 archived:false"
        case .swift:
            return "language:swift created:>=\(Self.daysAgoDateString(180)) pushed:>=\(Self.daysAgoDateString(60)) stars:>30 archived:false"
        }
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
