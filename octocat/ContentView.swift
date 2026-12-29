import SwiftUI

struct ContentView: View {
    private enum Section {
        case discover, ranking, profile
    }

    @State private var selection = Section.discover
    @State private var authStore = AuthStore.shared
    @State private var aiSettingsStore = AISettingsStore.shared
    @State private var aiStore = RepoAIStore()
    @State private var starStore = StarStore()
    @State private var interactionStore = RepoInteractionStore()
    @State private var historyStore = BrowsingHistoryStore()
    @State private var appearanceStore = AppearanceStore()
    @State private var channelStore = FeedChannelStore()
    @State private var feedViewModel = FeedViewModel()
    @State private var rankingViewModel = RankingViewModel()
    @State private var profileViewModel = ProfileViewModel()
    @State private var coverStore = ProfileCoverStore()

    var body: some View {
        TabView(selection: $selection) {
            Tab("首页", systemImage: "house", value: Section.discover) {
                navigationStack {
                    FeedView(viewModel: feedViewModel)
                }
            }

            Tab("热榜", systemImage: "flame", value: Section.ranking) {
                navigationStack {
                    RankingView(viewModel: rankingViewModel)
                }
            }

            Tab("我", systemImage: "person", value: Section.profile) {
                navigationStack {
                    ProfileView(viewModel: profileViewModel, coverStore: coverStore) {
                        selection = .discover
                    }
                }
            }
        }
        .environment(authStore)
        .environment(aiSettingsStore)
        .environment(aiStore)
        .environment(starStore)
        .environment(interactionStore)
        .environment(historyStore)
        .environment(appearanceStore)
        .environment(channelStore)
        .preferredColorScheme(appearanceStore.appearance.colorScheme)
        .tint(Color.primary)
        .sheet(
            isPresented: Binding(
                get: { authStore.isShowingLoginSheet },
                set: { if !$0 { authStore.dismissLoginSheet() } }
            )
        ) {
            GitHubLoginSheet()
                .environment(authStore)
                .preferredColorScheme(appearanceStore.appearance.colorScheme)
        }
        .onChange(of: authStore.sessionRevision) { _, _ in
            interactionStore.handleAuthSessionChanged()
            profileViewModel.handleAuthSessionChanged()
            feedViewModel.handleAuthSessionChanged()
            Task {
                await starStore.handleAuthSessionChanged()
            }
        }
        .task {
            await starStore.syncFromGitHubIfNeeded()
        }
        .alert(
            "GitHub Star 同步失败",
            isPresented: Binding(
                get: { starStore.syncErrorMessage != nil },
                set: { isPresented in
                    if !isPresented {
                        starStore.clearSyncError()
                    }
                }
            )
        ) {
            Button("知道了", role: .cancel) {
                starStore.clearSyncError()
            }
        } message: {
            Text(starStore.syncErrorMessage ?? "")
        }
    }

    private func navigationStack<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            content()
                .navigationDestination(for: Repository.self) { repository in
                    RepoDetailView(repository: repository)
                }
                .navigationDestination(for: UserProfileRoute.self) { route in
                    UserProfileView(route: route)
                }
        }
    }
}

#Preview {
    ContentView()
}
