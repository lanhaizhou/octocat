import Foundation
import Observation

@Observable
final class RankingViewModel {
    var selectedDays: Int = 7
    private(set) var cacheByDays: [Int: [Repository]] = [:]
    private(set) var loadingDays: Set<Int> = []
    private(set) var errorByDays: [Int: String] = [:]

    private let apiService: GitHubAPIService

    init(apiService: GitHubAPIService = .shared) {
        self.apiService = apiService
    }

    func repositories(for days: Int) -> [Repository]? {
        cacheByDays[days]
    }

    func isLoading(for days: Int) -> Bool {
        loadingDays.contains(days)
    }

    func errorMessage(for days: Int) -> String? {
        errorByDays[days]
    }

    func loadIfNeeded(for days: Int) async {
        guard cacheByDays[days] == nil,
              !loadingDays.contains(days),
              errorByDays[days] == nil
        else { return }
        await fetch(days: days, isPullToRefresh: false)
    }

    func refresh(for days: Int) async {
        await fetch(days: days, isPullToRefresh: true)
    }

    func retry(for days: Int) async {
        await fetch(days: days, isPullToRefresh: false)
    }

    private func fetch(days: Int, isPullToRefresh: Bool) async {
        if !isPullToRefresh {
            loadingDays.insert(days)
        }
        errorByDays[days] = nil
        defer { loadingDays.remove(days) }

        let since = Date.now.addingTimeInterval(-Double(days) * 86_400).ISO8601Format()
        do {
            let response = try await apiService.searchRepositories(
                query: "created:>=\(since) archived:false stars:>0",
                perPage: 20,
                bypassCache: isPullToRefresh
            )
            try Task.checkCancellation()
            cacheByDays[days] = response.items
        } catch is CancellationError {
            return
        } catch {
            errorByDays[days] = error.localizedDescription
        }
    }
}
