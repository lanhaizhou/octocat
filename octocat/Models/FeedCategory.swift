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

    /// 对应 GitHub Search API 的查询语句
    var searchQuery: String {
        switch self {
        case .recommended:
            return "stars:>5000"
        case .typescript:
            return "language:typescript stars:>2000"
        case .python:
            return "language:python stars:>2000"
        case .go:
            return "language:go stars:>2000"
        case .rust:
            return "language:rust stars:>800"
        case .swift:
            return "language:swift stars:>500"
        }
    }
}
