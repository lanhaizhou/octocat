import Foundation
import Observation

enum AddCustomChannelResult: Equatable, Sendable {
    case added(FeedCategory)
    case empty
    case tooLong
    case reservedRecommended
    case duplicate
}

@Observable
final class FeedChannelStore {
    private static let storageKey = "octocat.feed.channels.v1"
    static let maxCustomTitleLength = 24

    private let defaults: UserDefaults
    private(set) var channels: [FeedCategory]

    var discoverTabs: [FeedCategory] {
        [.recommended] + channels
    }

    var availablePresetChannels: [FeedCategory] {
        let activeIDs = Set(channels.map(\.id))
        return FeedCategory.selectablePresets.filter { !activeIDs.contains($0.id) }
    }

    var isDefaultConfiguration: Bool {
        channels == FeedCategory.defaultChannels
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([FeedCategory].self, from: data) {
            var seenIDs: Set<String> = []
            var loaded: [FeedCategory] = []
            for item in decoded where !item.isRecommended {
                let hydrated = FeedCategory.presetsByID[item.id] ?? item
                if seenIDs.insert(hydrated.id).inserted {
                    loaded.append(hydrated)
                }
            }
            self.channels = loaded
        } else {
            self.channels = FeedCategory.defaultChannels
        }
    }

    @discardableResult
    func add(_ category: FeedCategory) -> Bool {
        guard !category.isRecommended else { return false }
        let isDuplicate = channels.contains {
            $0.id == category.id || $0.title.caseInsensitiveCompare(category.title) == .orderedSame
        }
        guard !isDuplicate else { return false }
        channels.append(category)
        save()
        return true
    }

    @discardableResult
    func addCustom(title rawTitle: String, kind: FeedChannelKind) -> AddCustomChannelResult {
        let cleaned = rawTitle
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")

        guard !cleaned.isEmpty else {
            return .empty
        }
        guard cleaned.count <= Self.maxCustomTitleLength else {
            return .tooLong
        }

        let lowered = cleaned.lowercased()
        guard lowered != "推荐" && lowered != "recommended" else {
            return .reservedRecommended
        }

        if let matchedPreset = Self.matchingPreset(for: lowered) {
            if channels.contains(where: { $0.id == matchedPreset.id }) {
                return .duplicate
            }
            channels.append(matchedPreset)
            save()
            return .added(matchedPreset)
        }

        let isDuplicate = channels.contains {
            $0.title.caseInsensitiveCompare(cleaned) == .orderedSame
        }
        guard !isDuplicate else {
            return .duplicate
        }

        let resolvedKind: FeedChannelKind = kind == .recommended ? .keyword : kind
        let created = FeedCategory.custom(title: cleaned, kind: resolvedKind)
        channels.append(created)
        save()
        return .added(created)
    }

    func remove(_ category: FeedCategory) {
        let originalCount = channels.count
        channels.removeAll { $0.id == category.id }
        if channels.count != originalCount {
            save()
        }
    }

    func move(from sourceIndex: Int, to destinationIndex: Int) {
        guard sourceIndex != destinationIndex,
              channels.indices.contains(sourceIndex),
              channels.indices.contains(destinationIndex)
        else { return }

        let moved = channels.remove(at: sourceIndex)
        channels.insert(moved, at: destinationIndex)
        save()
    }

    func resetToDefault() {
        channels = FeedCategory.defaultChannels
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(channels) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    private static func matchingPreset(for loweredInput: String) -> FeedCategory? {
        switch loweredInput {
        case "cpp":
            return .cpp
        case "golang":
            return .go
        case "js":
            return .javascript
        case "ts":
            return .typescript
        default:
            break
        }

        return FeedCategory.selectablePresets.first {
            $0.title.lowercased() == loweredInput || $0.queryValue.lowercased() == loweredInput
        }
    }
}
