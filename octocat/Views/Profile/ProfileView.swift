import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

struct ProfileView: View {
    var viewModel: ProfileViewModel
    var coverStore: ProfileCoverStore
    var showDiscover: () -> Void = {}

    @State private var isShowingCoverPicker = false
    @State private var isShowingSidebar = false
    @State private var isShowingBrowsingHistory = false
    @State private var isShowingClearCacheAlert = false
    @State private var isShowingSignOutAlert = false
    @State private var isShowingAISettings = false
    @State private var cacheSizeText = ""
    @State private var didClearCache = false
    @State private var didCopyGitHubID = false
    @State private var selectedActivityRepository: Repository?
    @State private var coverHeaderHeight: CGFloat = 0

    @Environment(AuthStore.self) private var authStore
    @Environment(AISettingsStore.self) private var aiSettingsStore
    @Environment(RepoAIStore.self) private var aiStore
    @Environment(StarStore.self) private var starStore
    @Environment(RepoInteractionStore.self) private var interactionStore
    @Environment(BrowsingHistoryStore.self) private var historyStore
    @Environment(AppearanceStore.self) private var appearanceStore
    @Environment(\.openURL) private var openURL
    @Namespace private var tabNamespace

    var body: some View {
        Group {
            if !viewModel.hasToken {
                noTokenLayout
            } else if viewModel.isLoading && viewModel.user == nil {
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
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(isShowingSidebar ? .hidden : .automatic, for: .tabBar)
        #endif
        .overlay {
            if isShowingSidebar {
                sidebarOverlay
            }
        }
        .sheet(isPresented: $isShowingCoverPicker) {
            ProfileCoverPickerSheet(coverStore: coverStore)
                .presentationDetents([.medium, .large])
                .preferredColorScheme(appearanceStore.appearance.colorScheme)
        }
        .sheet(isPresented: $isShowingAISettings) {
            AISettingsSheet()
                .environment(aiSettingsStore)
                .preferredColorScheme(appearanceStore.appearance.colorScheme)
        }
        .navigationDestination(isPresented: $isShowingBrowsingHistory) {
            BrowsingHistoryView()
        }
        .navigationDestination(item: $selectedActivityRepository) { repository in
            RepoDetailView(repository: repository)
        }
        .alert("清除缓存", isPresented: $isShowingClearCacheAlert) {
            Button("清除", role: .destructive) {
                clearLocalCache()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清理浏览记录、网络缓存、仓库更新日期和 AI 速览缓存，不影响已保存的 Star、封面设置与 AI 模型配置。")
        }
        .alert("退出登录", isPresented: $isShowingSignOutAlert) {
            Button("退出", role: .destructive) {
                closeSidebar()
                authStore.signOut()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("退出后将移除本机保存的 GitHub 登录凭据，并切换回匿名浏览模式。")
        }
        .onChange(of: isShowingSidebar) { _, isShowing in
            if isShowing {
                cacheSizeText = calculateCacheSize()
            }
        }
        .task {
            viewModel.loadInitialIfNeeded()
            await starStore.syncFromGitHubIfNeeded()
        }
        .onChange(of: viewModel.selectedTab) { _, newTab in
            if newTab == .activity {
                viewModel.loadActivitiesIfNeeded()
            }
        }
    }

    // MARK: - Computed Helpers

    private var sheetShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 20,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: 20,
            style: .continuous
        )
    }

    // MARK: - Loading / Error / No Token Layouts

    private var loadingLayout: some View {
        ProfileSkeletonView(showTopActionPlaceholders: true) {
            ProfileCoverBackdrop(coverStore: coverStore)
        }
    }

    private func errorStateView(message: String) -> some View {
        ContentUnavailableView {
            Label("个人信息加载失败", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            VStack(spacing: 10) {
                Button("重试") {
                    viewModel.reload()
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.octocatAccentRed)

                Button("重新登录") {
                    authStore.presentLoginSheet()
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var noTokenLayout: some View {
        ScrollView {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        sidebarMenuButton
                        Spacer()
                        changeCoverButton
                    }

                    HStack(spacing: 14) {
                        Circle()
                            .fill(Color.white.opacity(0.18))
                            .frame(width: 76, height: 76)
                            .overlay {
                                Image(systemName: "person.fill")
                                    .font(.system(size: 32))
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                            .overlay {
                                Circle().stroke(Color.white.opacity(0.35), lineWidth: 1.5)
                            }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("未登录 GitHub 账号")
                                .font(.system(size: 21, weight: .bold))
                                .foregroundStyle(.white)
                            Text("登录 GitHub 账号后即可展示个人资料、仓库并同步 Star。")
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.78))
                                .fixedSize(horizontal: false, vertical: true)
                            Button {
                                authStore.presentLoginSheet()
                            } label: {
                                Text("登录 GitHub")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(Color.octocatAccentRed)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 6)
                                    .background(Color.white, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 2)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 22)

                VStack(spacing: 0) {
                    HStack {
                        Text("本机 Star (\(starStore.repositories.count))")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.primary)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .background(Color.octocatSurface)

                    Divider().opacity(0.4)

                    Group {
                        if starStore.repositories.isEmpty {
                            ContentUnavailableView {
                                Label("暂无 Star 项目", systemImage: "star")
                            } description: {
                                Text("轻点星标，将项目保存到本机。")
                            } actions: {
                                Button("去发现", action: showDiscover)
                                    .controlSize(.large)
                                    .buttonStyle(.borderedProminent)
                                    .tint(Color.octocatAccentRed)
                            }
                            .padding(.vertical, 36)
                            .frame(maxWidth: .infinity)
                            .background(Color.octocatSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .padding(12)
                        } else {
                            RepositoryGrid(repositories: starStore.repositories)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 520, alignment: .top)
                    .background(Color.octocatProfileCanvas)
                }
                .clipShape(sheetShape)
            }
        }
        .background(alignment: .top) {
            coverBackdropLayer
        }
    }

    // MARK: - Authenticated Xiaohongshu-Style Profile Layout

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
            await refreshAll()
        }
        .background(alignment: .top) {
            coverBackdropLayer
        }
    }

    private var coverBackdropLayer: some View {
        ProfileCoverBackdrop(coverStore: coverStore)
            .frame(height: max(520, coverHeaderHeight + 140))
            .frame(maxWidth: .infinity)
            .clipped()
            .ignoresSafeArea(edges: .top)
    }

    private func coverHeader(user: GitHubUser) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            // Top floating actions
            HStack(spacing: 8) {
                sidebarMenuButton
                Spacer()
                changeCoverButton

                if let url = user.htmlURL {
                    ShareLink(item: url) {
                        Image(systemName: "arrowshape.turn.up.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(.white.opacity(0.13), in: Circle())
                            .overlay {
                                Circle().stroke(.white.opacity(0.26), lineWidth: 0.5)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("分享 GitHub 主页")
                }
            }

            // Avatar + Identity
            HStack(spacing: 14) {
                AsyncImage(url: user.avatarURL) { phase in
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
                    Text(user.displayName)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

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

            // Inline horizontal stats row
            HStack(spacing: 18) {
                inlineStat(value: user.following, label: "关注")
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

            // Bio
            if let bio = user.cleanBio {
                Text(bio)
                    .font(.system(size: 13.5))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineSpacing(3)
                    .textSelection(.enabled)
            }

            // Frosted metadata & language pills
            metadataTags(user: user)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 22)
    }

    private var sidebarMenuButton: some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                isShowingSidebar = true
            }
        } label: {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(.white.opacity(0.13), in: Circle())
                .overlay {
                    Circle().stroke(.white.opacity(0.26), lineWidth: 0.5)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("打开侧边栏")
    }

    private var changeCoverButton: some View {
        Button {
            isShowingCoverPicker = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "photo")
                    .font(.system(size: 11, weight: .semibold))
                Text("更换封面")
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.white.opacity(0.13), in: Capsule())
            .overlay {
                Capsule().stroke(.white.opacity(0.26), lineWidth: 0.5)
            }
        }
        .buttonStyle(.plain)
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

    // MARK: - Overlapping Rounded Content Sheet

    private var contentSheet: some View {
        let displayedRepos = viewModel.selectedTab == .repositories
            ? viewModel.repositories
            : starStore.repositories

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
                } else if viewModel.selectedTab == .starred && starStore.isSyncing && displayedRepos.isEmpty {
                    SkeletonMasonryGrid(rowCount: 2)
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
            ContentUnavailableView {
                Label("暂无公开动态", systemImage: "clock.arrow.circlepath")
            } description: {
                Text("你最近还没有公开的 GitHub 动态。")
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
                    showActor: false,
                    loadingRepositoryFullName: viewModel.loadingRepositoryFullName
                ) { item in
                    Task {
                        if let starredMatch = starStore.repositories.first(where: {
                            $0.fullName.caseInsensitiveCompare(item.repoFullName) == .orderedSame
                        }) {
                            selectedActivityRepository = starredMatch
                        } else if let repo = await viewModel.resolveRepository(fullName: item.repoFullName) {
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
            return starStore.repositories.count
        case .activity:
            return viewModel.hasLoadedActivities ? viewModel.activities.count : nil
        }
    }

    private var profileTabSwitcher: some View {
        HStack(spacing: 26) {
            ForEach(ProfileViewModel.ProfileTab.allCases) { tab in
                let isSelected = viewModel.selectedTab == tab
                let count = tabCount(for: tab)

                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        viewModel.selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(tab == .repositories ? "我的仓库" : tab.title)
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
                                .matchedGeometryEffect(id: "ProfileTabUnderline", in: tabNamespace)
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
            Text(isReposTab ? "你在 GitHub 上还没有公开仓库。" : "轻点星标，项目将同步到你的 GitHub 账号。")
        } actions: {
            if !isReposTab {
                Button("去发现", action: showDiscover)
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                    .tint(Color.octocatAccentRed)
            }
        }
        .padding(.vertical, 32)
        .frame(maxWidth: .infinity)
        .background(Color.octocatSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Left Sidebar Drawer

    private var sidebarOverlay: some View {
        ZStack(alignment: .leading) {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .transition(.opacity)
                .onTapGesture {
                    closeSidebar()
                }

            sidebarPanel
                .transition(.move(edge: .leading))
                .gesture(
                    DragGesture(minimumDistance: 20)
                        .onEnded { value in
                            if value.translation.width < -60 {
                                closeSidebar()
                            }
                        }
                )
        }
    }

    private var sidebarPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    // 1. Browsing History
                    Button {
                        closeSidebar()
                        isShowingBrowsingHistory = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 16, weight: .regular))
                                .foregroundStyle(.primary)
                                .frame(width: 22)
                            Text("浏览记录")
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundStyle(.primary)
                            Spacer()
                            if !historyStore.entries.isEmpty {
                                Text("\(historyStore.entries.count)")
                                    .font(.system(size: 12))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    // 2. AI Model Settings
                    Button {
                        closeSidebar()
                        isShowingAISettings = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 16, weight: .regular))
                                .foregroundStyle(.primary)
                                .frame(width: 22)
                            Text("AI 模型设置")
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(aiSettingsStore.activeConfiguration?.trimmedModel ?? "未配置")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .frame(maxWidth: 96, alignment: .trailing)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    // 3. Inline Appearance Mode Switcher
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            Image(systemName: "paintbrush")
                                .font(.system(size: 16, weight: .regular))
                                .foregroundStyle(.primary)
                                .frame(width: 22)
                            Text("外观模式")
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundStyle(.primary)
                            Spacer()
                        }

                        HStack(spacing: 4) {
                            ForEach(AppAppearance.allCases) { option in
                                let isSelected = appearanceStore.appearance == option
                                Button {
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                        appearanceStore.appearance = option
                                    }
                                } label: {
                                    Text(option.title)
                                        .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 7)
                                        .background {
                                            if isSelected {
                                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                    .fill(Color.octocatSurface)
                                                    .shadow(color: .black.opacity(0.06), radius: 2, x: 0, y: 1)
                                            }
                                        }
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                            }
                        }
                        .padding(3)
                        .background(
                            Color.octocatProfileCanvas,
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)

                    Divider()
                        .opacity(0.45)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 8)

                    // 3. Clear Cache
                    Button {
                        isShowingClearCacheAlert = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "xmark.bin")
                                .font(.system(size: 16, weight: .regular))
                                .foregroundStyle(.primary)
                                .frame(width: 22)
                            Text("清除缓存")
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundStyle(.primary)
                            Spacer()
                            if didClearCache {
                                Text("已清理")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.green)
                            } else if !cacheSizeText.isEmpty {
                                Text(cacheSizeText)
                                    .font(.system(size: 12))
                                    .monospacedDigit()
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Divider()
                        .opacity(0.45)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 8)

                    // 4. Account
                    if authStore.isAuthenticated {
                        if let login = viewModel.user?.login ?? authStore.currentUserLogin {
                            HStack(spacing: 12) {
                                Image(systemName: "person.circle")
                                    .font(.system(size: 16, weight: .regular))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22)
                                Text("@\(login)")
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer()
                                if authStore.authMethod == .environment {
                                    Text(".env")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.octocatProfileCanvas, in: Capsule())
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                        } else if authStore.authMethod == .environment {
                            HStack(spacing: 12) {
                                Image(systemName: "person.circle")
                                    .font(.system(size: 16, weight: .regular))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22)
                                Text("通过 .env 凭据登录")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                        }

                        Button {
                            closeSidebar()
                            authStore.presentLoginSheet()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "person.2")
                                    .font(.system(size: 16, weight: .regular))
                                    .foregroundStyle(.primary)
                                    .frame(width: 22)
                                Text("切换账号")
                                    .font(.system(size: 14.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            isShowingSignOutAlert = true
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "rectangle.portrait.and.arrow.right")
                                    .font(.system(size: 16, weight: .regular))
                                    .foregroundStyle(Color.octocatAccentRed)
                                    .frame(width: 22)
                                Text("退出登录")
                                    .font(.system(size: 14.5, weight: .medium))
                                    .foregroundStyle(Color.octocatAccentRed)
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button {
                            closeSidebar()
                            authStore.presentLoginSheet()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "person.crop.circle.badge.plus")
                                    .font(.system(size: 16, weight: .regular))
                                    .foregroundStyle(Color.octocatAccentRed)
                                    .frame(width: 22)
                                Text("登录 GitHub")
                                    .font(.system(size: 14.5, weight: .medium))
                                    .foregroundStyle(Color.octocatAccentRed)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 16)
                .padding(.bottom, 12)
            }

            Spacer(minLength: 0)
        }
        .frame(width: 272)
        .frame(maxHeight: .infinity)
        .background(Color.octocatSurface.ignoresSafeArea(edges: .vertical))
        .shadow(color: .black.opacity(0.14), radius: 14, x: 4, y: 0)
    }

    private func closeSidebar() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
            isShowingSidebar = false
        }
    }

    // MARK: - Actions

    private func calculateCacheSize() -> String {
        var totalBytes: Int64 = Int64(URLCache.shared.currentDiskUsage + URLCache.shared.currentMemoryUsage)
        totalBytes += historyStore.storageByteCount + interactionStore.commitDateStorageBytes + aiStore.cacheStorageBytes

        if totalBytes < 1024 && historyStore.entries.isEmpty && aiStore.cacheStorageBytes == 0 {
            return "0 KB"
        }

        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: max(totalBytes, 0))
    }

    private func clearLocalCache() {
        historyStore.clear()
        interactionStore.clearCommitDateCache()
        aiStore.clearSummaryCache()
        URLCache.shared.removeAllCachedResponses()

        cacheSizeText = calculateCacheSize()
        withAnimation(.easeInOut(duration: 0.15)) {
            didClearCache = true
        }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            withAnimation(.easeInOut(duration: 0.15)) {
                didClearCache = false
            }
        }
    }

    private func refreshAll() async {
        async let profileRefresh: Void = viewModel.refresh()
        async let starRefresh: Void = starStore.syncFromGitHub()
        _ = await (profileRefresh, starRefresh)
        starStore.recordAuthoritativeStarCounts(viewModel.repositories)
    }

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
