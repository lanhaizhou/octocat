import Foundation
import Observation

struct BrowsingHistoryEntry: Identifiable, Codable, Hashable, Sendable {
    let repository: Repository
    let viewedAt: Date

    var id: Int { repository.id }
}

@Observable
final class BrowsingHistoryStore {
    private static let storageKey = "octocat.browsing.history.v1"
    private static let maxEntries = 50

    private(set) var entries: [BrowsingHistoryEntry] = []

    var repositories: [Repository] {
        entries.map(\.repository)
    }

    var storageByteCount: Int64 {
        guard let data = UserDefaults.standard.data(forKey: Self.storageKey) else {
            return 0
        }
        return Int64(data.count)
    }

    init() {
        loadFromUserDefaults()
    }

    func record(_ repository: Repository) {
        entries.removeAll { $0.repository.id == repository.id }
        entries.insert(BrowsingHistoryEntry(repository: repository, viewedAt: .now), at: 0)
        if entries.count > Self.maxEntries {
            entries = Array(entries.prefix(Self.maxEntries))
        }
        saveToUserDefaults()
    }

    func clear() {
        entries.removeAll()
        UserDefaults.standard.removeObject(forKey: Self.storageKey)
    }

    private func loadFromUserDefaults() {
        guard let data = UserDefaults.standard.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([BrowsingHistoryEntry].self, from: data)
        else {
            return
        }
        entries = decoded
    }

    private func saveToUserDefaults() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }
}
