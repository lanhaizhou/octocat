import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

struct UserProfileView: View {
    let route: UserProfileRoute

    @State private var viewModel: ProfileViewModel
    @State private var didCopyGitHubID = false
    @State private var selectedActivityRepository: Repository?
    @State private var coverHeaderHeight: CGFloat = 0

    @Environment(\.openURL) private var openURL
    @Namespace private var tabNamespace

    init(route: UserProfileRoute) {
        self.route = route
        self._viewModel = State(initialValue: ProfileViewModel(login: route.login))
    }

    private var preset: ProfileCoverPreset {
        ProfileCoverPreset.preset(for: route.login)
    }

    private var sheetShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 20,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: 20,
            style: .continuous
        )
    }

    private var profileShareURL: URL? {
        viewModel.user?.htmlURL ?? URL(string: "https://github.com/\(route.login)")
    }

    var body: some View {
        Group {
            if viewModel.isLoading && viewModel.user == nil {
                loadingLayout
            } else if let errorMessage = viewModel.errorMessage, viewModel.user == nil {
                errorStateView(message: errorMessage)
            } else if let user = viewModel.user {
                profileLayout(user: user)
            } else {
                loadingLayout
            }
        }
        .background(Color.octocatBackground.ignoresSafeArea())
        .navigationTitle("")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(
            viewModel.errorMessage != nil && viewModel.user == nil ? nil : .dark,
            for: .navigationBar
        )
        #endif
        .toolbar {
            if let url = profileShareURL {
                #if os(iOS)
                ToolbarItem(placement: .topBarTrailing) {
                    shareButton(url: url)
                }
                #else
                ToolbarItem(placement: .automatic) {
                    shareButton(url: url)
                }
                #endif
            }
        }
        .task(id: route.login) {
            viewModel.loadInitialIfNeeded()
        }
        .onChange(of: viewModel.selectedTab) { _, newTab in
            if newTab == .activity {
                viewModel.loadActivitiesIfNeeded()
            }
        }
        .navigationDestination(item: $selectedActivityRepository) { repository in
            RepoDetailView(repository: repository)
        }
    }

    // MARK: - Toolbar

    private func shareButton(url: URL) -> some View {
        ShareLink(item: url) {
            Image(systemName: "arrowshape.turn.up.right")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
        }
        .tint(.white)
        .accessibilityLabel("分享 GitHub 主页")
    }

    // MARK: - Backdrop

    private var coverBackdrop: some View {
        ZStack {
            LinearGradient(
                colors: preset.gradientColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [
                    preset.glowColor.opacity(0.30),
                    .clear
                ],
                center: .topTrailing,
                startRadius: 20,
                endRadius: 340
            )

            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.08), location: 0.0),
                    .init(color: .clear, location: 0.45),
                    .init(color: .black.opacity(0.14), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .clipped()
    }

    private var coverBackdropLayer: some View {
        coverBackdrop
            .frame(height: max(520, coverHeaderHeight + 140))
            .frame(maxWidth: .infinity)
            .clipped()
            .ignoresSafeArea(edges: .top)
    }

    // MARK: - Loading / Error Layouts

    private var loadingLayout: some View {
        ProfileSkeletonView(showTopActionPlaceholders: false) {
            coverBackdrop
        }
    }

    private func errorStateView(message: String) -> some View {
        ContentUnavailableView {
            Label("主页加载失败", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("重试") {
                viewModel.reload()
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.octocatAccentRed)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Profile Layout

    private func profileLayout(user: GitHubUser) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                coverHeader(user: user)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.height
                    } action: { newHeight in
                        coverHeaderHeight = newHeight
                    }
                contentSheet
            }
        }
        .refreshable {
            await viewModel.refresh()
        }
        .background(alignment: .top) {
            coverBackdropLayer
        }
    }

    private func coverHeader(user: GitHubUser) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                AsyncImage(url: user.avatarURL ?? route.avatarURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    default:
                        Circle()
                            .fill(Color.white.opacity(0.20))
                            .overlay {
                                Text(String(user.login.prefix(1)).uppercased())
                                    .font(.system(size: 28, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                    }
                }
                .frame(width: 76, height: 76)
                .clipShape(Circle())
                .overlay {
                    Circle().stroke(Color.white.opacity(0.55), lineWidth: 1.5)
                }
                .shadow(color: .black.opacity(0.10), radius: 6, x: 0, y: 2)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(user.displayName)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        if user.isOrganization {
                            Text("组织")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.white.opacity(0.9))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.white.opacity(0.16), in: Capsule())
                        }
                    }

                    Button {
                        copyGitHubID(user.login)
                    } label: {
                        HStack(spacing: 4) {
                            Text("GitHub ID: \(user.login)")
                            Image(systemName: didCopyGitHubID ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 10, weight: .medium))
                        }
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.72))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(didCopyGitHubID ? "已复制 GitHub ID" : "复制 GitHub ID")

                    if let location = user.cleanLocation {
                        Text(location)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)
            }

            // Stats row
            HStack(spacing: 18) {
                if !user.isOrganization {
                    inlineStat(value: user.following, label: "关注")
                }

                inlineStat(value: user.followers, label: "粉丝")

                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        viewModel.selectedTab = .repositories
                    }
                } label: {
                    inlineStat(value: user.publicRepos, label: "仓库")
                }
                .buttonStyle(.plain)

                if viewModel.receivedStars.count > 0 {
                    inlineStat(value: viewModel.receivedStars.count, label: viewModel.receivedStars.isPartial ? "Star（部分）" : "Star")
                }

                Spacer(minLength: 0)
            }
            .padding(.top, 4)

            if let bio = user.cleanBio {
                Text(bio)
                    .font(.system(size: 13.5))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineSpacing(3)
                    .textSelection(.enabled)
            }

            metadataTags(user: user)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 22)
    }

    private func inlineStat(value: Int, label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(Repository.formatCount(value))
                .font(.system(size: 15, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.75))
        }
    }

    @ViewBuilder
    private func metadataTags(user: GitHubUser) -> some View {
        let languages = viewModel.languages
        let hasAny = !languages.isEmpty
            || user.cleanCompany != nil
            || user.blogDisplayText != nil

        if hasAny {
            FlowLayout(spacing: 8, lineSpacing: 6) {
                ForEach(languages, id: \.self) { lang in
                    HStack(spacing: 5) {
                        Circle()
                            .fill(LanguageTheme.theme(for: lang).badgeColor.opacity(0.88))
                            .frame(width: 6, height: 6)
                        Text(lang)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.88))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.white.opacity(0.13), in: Capsule())
                    .overlay {
                        Capsule().stroke(.white.opacity(0.14), lineWidth: 0.5)
                    }
                }

                if let company = user.cleanCompany {
                    frostedPill(text: company, systemImage: "building.2")
                }

                if let blogText = user.blogDisplayText, let blogURL = user.blogURL {
                    Button {
                        openURL(blogURL)
                    } label: {
                        frostedPill(text: blogText, systemImage: "link")
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func frostedPill(text: String, systemImage: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .font(.system(size: 9.5))
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(.white.opacity(0.88))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.white.opacity(0.13), in: Capsule())
        .overlay {
            Capsule().stroke(.white.opacity(0.14), lineWidth: 0.5)
        }
    }

    // MARK: - Content Sheet

    private var contentSheet: some View {
        let displayedRepos = viewModel.selectedTab == .repositories ? viewModel.repositories : viewModel.starredRepositories

        return VStack(spacing: 0) {
            VStack(spacing: 0) {
                profileTabSwitcher
                Divider().opacity(0.4)
            }
            .background(Color.octocatSurface)

            VStack(spacing: 12) {
                if let errorMessage = viewModel.errorMessage {
                    inlineErrorBanner(message: errorMessage)
                        .padding(.top, 10)
                }

                if viewModel.selectedTab == .activity {
                    activityTabContent
                } else if viewModel.selectedTab == .starred && viewModel.isLoading && displayedRepos.isEmpty {
                    SkeletonMasonryGrid(rowCount: 2)
                } else if viewModel.selectedTab == .starred, let message = viewModel.starredErrorMessage {
                    inlineErrorBanner(message: message)
                    if !displayedRepos.isEmpty { RepositoryGrid(repositories: displayedRepos) }
                } else if displayedRepos.isEmpty {
                    emptyTabView
                        .padding(.horizontal, 12)
                        .padding(.top, 16)
                } else {
                    RepositoryGrid(repositories: displayedRepos)
                }
            }
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, minHeight: 520, alignment: .top)
            .background(Color.octocatProfileCanvas)
        }
        .clipShape(sheetShape)
    }

    @ViewBuilder
    private var activityTabContent: some View {
        if viewModel.isLoadingActivities && viewModel.activities.isEmpty {
            ActivityTimelineSkeletonView()
        } else if let errorMessage = viewModel.activityErrorMessage, viewModel.activities.isEmpty {
            ContentUnavailableView {
                Label("动态加载失败", systemImage: "exclamationmark.triangle")
            } description: {
                Text(errorMessage)
            } actions: {
                Button("重试") {
                    viewModel.reloadActivities()
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.octocatAccentRed)
            }
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity)
            .background(Color.octocatSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.top, 16)
        } else if viewModel.activities.isEmpty {
            let isOrg = viewModel.user?.isOrganization == true
            ContentUnavailableView {
                Label("暂无公开动态", systemImage: "clock.arrow.circlepath")
            } description: {
                Text(isOrg ? "该组织最近没有公开动态。" : "该账号最近没有公开动态。")
            }
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity)
            .background(Color.octocatSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.top, 16)
        } else {
            VStack(spacing: 10) {
                if let errorMessage = viewModel.activityErrorMessage {
                    inlineActivityErrorBanner(message: errorMessage)
                        .padding(.top, 10)
                }

                UserActivityTimelineView(
                    activities: viewModel.activities,
                    showActor: viewModel.user?.isOrganization == true,
                    loadingRepositoryFullName: viewModel.loadingRepositoryFullName
                ) { item in
                    Task {
                        if let repo = await viewModel.resolveRepository(fullName: item.repoFullName) {
                            selectedActivityRepository = repo
                        } else if let fallbackURL = item.webURL {
                            openURL(fallbackURL)
                        }
                    }
                }
            }
        }
    }

    private func inlineActivityErrorBanner(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("重试") {
                viewModel.reloadActivities()
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.octocatAccentRed)
        }
        .padding(12)
        .background(Color.octocatSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 12)
    }

    private func tabCount(for tab: ProfileViewModel.ProfileTab) -> Int? {
        switch tab {
        case .repositories:
            return viewModel.repositories.count
        case .starred:
            return viewModel.starredRepositories.count
        case .activity:
            return viewModel.hasLoadedActivities ? viewModel.activities.count : nil
        }
    }

    private var profileTabSwitcher: some View {
        HStack(spacing: 26) {
            ForEach(viewModel.availableTabs) { tab in
                let isSelected = viewModel.selectedTab == tab
                let count = tabCount(for: tab)

                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        viewModel.selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(tab.title)
                                .font(.system(size: 15, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                            if let count {
                                Text("\(count)")
                                    .font(.system(size: 11.5, weight: .regular))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary.opacity(0.7))
                            }
                        }

                        if isSelected {
                            Capsule()
                                .fill(Color.octocatAccentRed)
                                .frame(width: 22, height: 2.5)
                                .matchedGeometryEffect(id: "UserProfileTabUnderline", in: tabNamespace)
                        } else {
                            Color.clear
                                .frame(width: 22, height: 2.5)
                        }
                    }
                    .frame(minHeight: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
    }

    private func inlineErrorBanner(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("重试") {
                viewModel.reload()
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.octocatAccentRed)
        }
        .padding(12)
        .background(Color.octocatSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 12)
    }

    private var emptyTabView: some View {
        let isReposTab = viewModel.selectedTab == .repositories
        return ContentUnavailableView {
            Label(
                isReposTab ? "暂无公开仓库" : "暂无 Star 项目",
                systemImage: isReposTab ? "folder" : "star"
            )
        } description: {
            Text(isReposTab ? "该账号目前没有公开仓库。" : "该账号目前没有公开的 Star 项目。")
        }
        .padding(.vertical, 32)
        .frame(maxWidth: .infinity)
        .background(Color.octocatSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Helpers

    private func copyGitHubID(_ login: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = login
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(login, forType: .string)
        #endif

        withAnimation(.easeInOut(duration: 0.15)) {
            didCopyGitHubID = true
        }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            withAnimation(.easeInOut(duration: 0.15)) {
                didCopyGitHubID = false
            }
        }
    }
}
