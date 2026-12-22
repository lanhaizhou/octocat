import SwiftUI

struct FeedView: View {
    @Bindable var viewModel: FeedViewModel
    @State private var isSearchBarPresented = false
    @State private var isShowingChannelSheet = false
    @State private var discoverScrollPosition = ScrollPosition(edge: .top)
    @State private var followingScrollPosition = ScrollPosition(edge: .top)

    @FocusState private var isSearchFocused: Bool
    @Namespace private var tabNamespace

    private var isSearchMode: Bool {
        isSearchBarPresented || viewModel.isSearching
    }

    private var shouldShowFollowingUsersBar: Bool {
        guard viewModel.selectedTopTab == .following, !isSearchMode, viewModel.hasGitHubToken else {
            return false
        }
        if !viewModel.followingUsers.isEmpty {
            return true
        }
        return viewModel.isLoadingFollowing || (!viewModel.hasLoadedFollowing && viewModel.followingErrorMessage == nil)
    }

    var body: some View {
        VStack(spacing: 0) {
            topNavigationHeader

            if viewModel.selectedTopTab == .discover && !isSearchMode {
                categoryTabBar
            } else if shouldShowFollowingUsersBar {
                followingUsersBar
            }

            Divider().opacity(0.35)
            feedBody
        }
        .background(Color.octocatProfileCanvas.ignoresSafeArea())
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .sheet(isPresented: $isShowingChannelSheet) {
            channelPickerSheet
                .presentationDetents([.medium])
        }
        .onAppear {
            viewModel.loadInitialIfNeeded()
        }
        .onChange(of: viewModel.selectedTopTab) { _, _ in
            scrollFeedToTop()
        }
        .onChange(of: viewModel.selectedCategory) { _, _ in
            scrollFeedToTop()
        }
        .onChange(of: viewModel.activeSearchKeyword) { _, _ in
            scrollFeedToTop()
        }
        .onChange(of: viewModel.selectedFollowingLogin) { _, _ in
            followingScrollPosition.scrollTo(edge: .top)
        }
    }

    // MARK: - Top Navigation Header

    private var topNavigationHeader: some View {
        Group {
            if isSearchMode {
                expandedSearchBar
            } else {
                xiaohongshuTopBar
            }
        }
        .frame(height: 44)
        .padding(.horizontal, 12)
        .background(Color.octocatSurface)
    }

    private var xiaohongshuTopBar: some View {
        ZStack {
            HStack(spacing: 26) {
                ForEach(HomeFeedTab.allCases) { tab in
                    let isSelected = viewModel.selectedTopTab == tab
                    Button {
                        if viewModel.selectedTopTab == tab && !viewModel.isSearching {
                            scrollFeedToTop()
                        } else {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                viewModel.selectTopTab(tab)
                            }
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Text(tab.title)
                                .font(.system(size: isSelected ? 16.5 : 16, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? Color.primary : Color.secondary)

                            if isSelected {
                                Capsule()
                                    .fill(Color.octocatAccentRed)
                                    .frame(width: 24, height: 2.5)
                                    .matchedGeometryEffect(id: "TopTabUnderline", in: tabNamespace)
                            } else {
                                Color.clear
                                    .frame(width: 24, height: 2.5)
                            }
                        }
                        .padding(.top, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }

            HStack {
                Spacer()

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isSearchBarPresented = true
                    }
                    isSearchFocused = true
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 19, weight: .regular))
                        .foregroundStyle(.primary)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("搜索开源项目")
            }
        }
    }

    private var expandedSearchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)

                TextField("搜索 GitHub 开源项目", text: $viewModel.searchText)
                    .font(.system(size: 14))
                    .focused($isSearchFocused)
                    .submitLabel(.search)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                    .onSubmit {
                        viewModel.submitSearch()
                    }

                if !viewModel.searchText.isEmpty || viewModel.isSearching {
                    Button {
                        viewModel.clearSearch()
                        isSearchFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索关键词")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.octocatProfileCanvas, in: Capsule())

            Button("取消") {
                isSearchFocused = false
                withAnimation(.easeInOut(duration: 0.2)) {
                    isSearchBarPresented = false
                    viewModel.clearSearch()
                }
            }
            .font(.system(size: 14.5, weight: .regular))
            .foregroundStyle(.secondary)
            .buttonStyle(.plain)
        }
    }

    // MARK: - Secondary Channel Bar

    private var categoryTabBar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 20) {
                    ForEach(FeedCategory.allCases) { category in
                        let isSelected = viewModel.selectedCategory == category
                        Button {
                            if viewModel.selectedCategory == category && viewModel.selectedTopTab == .discover && !viewModel.isSearching {
                                scrollFeedToTop()
                            } else {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    viewModel.selectCategory(category)
                                }
                            }
                        } label: {
                            Text(category.title)
                                .font(.system(size: 14.5, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                                .frame(minHeight: 38)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(category)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.leading, 14)
                .padding(.trailing, 46)
            }
            .frame(height: 38)
            .background(Color.octocatSurface)
            .overlay(alignment: .trailing) {
                HStack(spacing: 0) {
                    LinearGradient(
                        colors: [Color.octocatSurface.opacity(0), Color.octocatSurface],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 22)
                    .allowsHitTesting(false)

                    Button {
                        isShowingChannelSheet = true
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 36, height: 38)
                            .background(Color.octocatSurface)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("展开全部频道")
                }
            }
            .onChange(of: viewModel.selectedCategory) { _, newValue in
                withAnimation(.easeInOut(duration: 0.25)) {
                    proxy.scrollTo(newValue, anchor: .center)
                }
            }
        }
    }

    // MARK: - Channel Picker Sheet

    private var channelPickerSheet: some View {
        let columns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10)
        ]

        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("选择感兴趣的开源频道")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(FeedCategory.allCases) { category in
                            let isSelected = viewModel.selectedTopTab == .discover
                                && viewModel.selectedCategory == category
                            Button {
                                isSearchFocused = false
                                isSearchBarPresented = false
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    viewModel.selectCategory(category)
                                }
                                isShowingChannelSheet = false
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: category.systemImage)
                                        .font(.system(size: 12, weight: .medium))
                                    Text(category.title)
                                        .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(isSelected ? Color.octocatAccentRed : Color.primary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(
                                    isSelected
                                        ? Color.octocatAccentRed.opacity(0.10)
                                        : Color.octocatProfileCanvas,
                                    in: Capsule()
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
            }
            .background(Color.octocatSurface)
            .navigationTitle("全部频道")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        isShowingChannelSheet = false
                    }
                    .foregroundStyle(Color.octocatAccentRed)
                }
            }
        }
    }

    // MARK: - Main Feed Content

    @ViewBuilder
    private var feedBody: some View {
        if viewModel.selectedTopTab == .following && !viewModel.isSearching {
            followingBody
        } else if viewModel.isLoading && viewModel.repositories.isEmpty {
            skeletonMasonryView
        } else if let errorMessage = viewModel.errorMessage, viewModel.repositories.isEmpty {
            errorStateView(message: errorMessage, isRateLimited: viewModel.isRateLimited)
        } else if viewModel.repositories.isEmpty {
            emptyStateView
        } else {
            masonryScrollView
        }
    }

    @ViewBuilder
    private var followingBody: some View {
        let repos = viewModel.displayedFollowingRepositories
        let activeError = viewModel.selectedFollowingLogin != nil
            ? viewModel.selectedUserErrorMessage
            : viewModel.followingErrorMessage
        if !viewModel.hasGitHubToken {
            ContentUnavailableView {
                Label("未配置 GitHub Token", systemImage: "key")
            } description: {
                Text("在 .env 中配置 GITHUB_TOKEN 后即可查看关注开发者的原创仓库")
            } actions: {
                Button("去发现") {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        viewModel.selectTopTab(.discover)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.octocatAccentRed)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if (viewModel.isLoadingFollowing || viewModel.isLoadingSelectedUser) && repos.isEmpty {
            skeletonMasonryView
        } else if let errorMessage = activeError, repos.isEmpty {
            ContentUnavailableView {
                Label("关注内容加载失败", systemImage: "exclamationmark.triangle")
            } description: {
                Text(errorMessage)
            } actions: {
                Button("重试") {
                    if viewModel.selectedFollowingLogin != nil {
                        viewModel.retrySelectedFollowingUser()
                    } else {
                        viewModel.reloadFollowing()
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.octocatAccentRed)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.followingUsers.isEmpty && viewModel.followingRepositories.isEmpty {
            ContentUnavailableView {
                Label("还没有关注的开发者", systemImage: "person.2")
            } description: {
                Text("在 GitHub 关注开发者后，这里会按最近 Push 时间展示他们的原创仓库")
            } actions: {
                Button("去发现") {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        viewModel.selectTopTab(.discover)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.octocatAccentRed)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if repos.isEmpty {
            if viewModel.selectedFollowingLogin != nil {
                ContentUnavailableView {
                    Label("暂无原创仓库", systemImage: "tray")
                } description: {
                    Text("TA 目前还没有公开的原创仓库")
                } actions: {
                    Button("查看全部") {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            viewModel.selectFollowingUser(nil)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.octocatAccentRed)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label("暂无原创仓库", systemImage: "tray")
                } description: {
                    Text("你关注的开发者目前还没有公开的原创仓库")
                } actions: {
                    Button("刷新") {
                        viewModel.reloadFollowing()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.octocatAccentRed)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            ScrollView {
                RepositoryGrid(repositories: repos)
                    .padding(.bottom, 20)
            }
            .scrollPosition($followingScrollPosition)
            .refreshable {
                await viewModel.refreshFollowing()
            }
        }
    }

    private var followingUsersBar: some View {
        let hasUserFilter = viewModel.selectedFollowingLogin != nil
        return ScrollView(.horizontal, showsIndicators: false) {
            if viewModel.followingUsers.isEmpty {
                FollowingUsersSkeletonRow()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
            } else {
                HStack(spacing: 12) {
                    ForEach(viewModel.followingUsers) { user in
                        let isSelected = viewModel.selectedFollowingLogin?.caseInsensitiveCompare(user.login) == .orderedSame
                        let isDimmed = hasUserFilter && !isSelected
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                viewModel.selectFollowingUser(user.login)
                            }
                        } label: {
                            VStack(spacing: 5) {
                                ZStack {
                                    if isSelected {
                                        Circle()
                                            .stroke(Color.primary.opacity(0.45), lineWidth: 1.5)
                                            .frame(width: 50, height: 50)
                                    }

                                    AsyncImage(url: user.avatarURL) { phase in
                                        switch phase {
                                        case .success(let image):
                                            image
                                                .resizable()
                                                .scaledToFill()
                                        default:
                                            Circle()
                                                .fill(Color.gray.opacity(0.18))
                                                .overlay {
                                                    Text(String(user.login.prefix(1)).uppercased())
                                                        .font(.system(size: 15, weight: .bold))
                                                        .foregroundStyle(.secondary)
                                                }
                                        }
                                    }
                                    .frame(width: 44, height: 44)
                                    .clipShape(Circle())
                                    .overlay {
                                        if !isSelected {
                                            Circle()
                                                .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
                                        }
                                    }
                                    .saturation(isDimmed ? 0.45 : 1)
                                    .opacity(isDimmed ? 0.35 : 1)
                                }
                                .frame(width: 50, height: 50)

                                Text(user.login)
                                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? Color.primary : .secondary)
                                    .opacity(isDimmed ? 0.55 : 1)
                                    .lineLimit(1)
                                    .frame(width: 56, height: 14)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
        }
        .background(Color.octocatSurface)
    }

    private struct FollowingUsersSkeletonRow: View {
        @State private var isAnimating = false

        private var shimmerColor: Color {
            Color.gray.opacity(isAnimating ? 0.14 : 0.24)
        }

        var body: some View {
            HStack(spacing: 12) {
                ForEach(0..<5, id: \.self) { _ in
                    VStack(spacing: 5) {
                        Circle()
                            .fill(shimmerColor)
                            .frame(width: 44, height: 44)
                            .frame(width: 50, height: 50)

                        RoundedRectangle(cornerRadius: 3)
                            .fill(shimmerColor)
                            .frame(width: 38, height: 10)
                            .frame(width: 56, height: 14)
                    }
                }
            }
            .onAppear {
                withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                    isAnimating = true
                }
            }
        }
    }

    private var masonryScrollView: some View {
        ScrollView {
            VStack(spacing: 8) {
                if viewModel.isSearching {
                    searchStatusBanner
                }

                if let errorMessage = viewModel.errorMessage {
                    inlineErrorBanner(message: errorMessage)
                }

                RepositoryGrid(repositories: viewModel.repositories) { repo in
                    viewModel.loadMoreIfNeeded(currentItem: repo)
                }

                paginationFooter
            }
            .padding(.bottom, 20)
        }
        .scrollPosition($discoverScrollPosition)
        #if os(iOS)
        .scrollDismissesKeyboard(.immediately)
        #endif
        .refreshable {
            await viewModel.refresh()
        }
        .overlay(alignment: .top) {
            if let message = viewModel.refreshBannerMessage {
                Text(message)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Color.octocatAccentRed.opacity(0.92), in: Capsule())
                    .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
                    .padding(.top, 10)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: viewModel.refreshBannerMessage)
    }

    private var searchStatusBanner: some View {
        HStack {
            Label("搜索 “\(viewModel.activeSearchKeyword)” 的热门项目", systemImage: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer()
            Button("返回分类") {
                isSearchFocused = false
                withAnimation(.easeInOut(duration: 0.2)) {
                    isSearchBarPresented = false
                    viewModel.clearSearch()
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.octocatAccentRed)
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private func inlineErrorBanner(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: viewModel.isRateLimited ? "hourglass.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("重试") {
                viewModel.reloadFeed()
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.octocatAccentRed)
        }
        .padding(12)
        .background(Color.octocatSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 8)
        .padding(.top, 6)
    }

    @ViewBuilder
    private var paginationFooter: some View {
        if viewModel.isLoadingMore {
            SkeletonMasonryGrid(rowCount: 1)
        } else if !viewModel.hasMorePages {
            Text("— 已经到底啦 —")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .padding(.vertical, 16)
        }
    }

    private var skeletonMasonryView: some View {
        ScrollView {
            SkeletonMasonryGrid(rowCount: 3)
        }
    }

    private var emptyStateView: some View {
        ContentUnavailableView {
            Label("没有找到相关项目", systemImage: "tray")
        } description: {
            Text(viewModel.isSearching ? "换个关键词试试，或切回热门分类浏览。" : "当前分类暂无可展示的开源项目。")
        } actions: {
            if viewModel.isSearching {
                Button("返回推荐") {
                    isSearchFocused = false
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isSearchBarPresented = false
                        viewModel.clearSearch()
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.octocatAccentRed)
            } else {
                Button("重新加载") {
                    viewModel.reloadFeed()
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.octocatAccentRed)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func scrollFeedToTop(animated: Bool = true) {
        if animated {
            withAnimation(.easeOut(duration: 0.22)) {
                discoverScrollPosition.scrollTo(edge: .top)
                followingScrollPosition.scrollTo(edge: .top)
            }
        } else {
            discoverScrollPosition.scrollTo(edge: .top)
            followingScrollPosition.scrollTo(edge: .top)
        }
    }

    private func errorStateView(message: String, isRateLimited: Bool) -> some View {
        ContentUnavailableView {
            Label(
                isRateLimited ? "触发 GitHub 访问限流" : "加载失败",
                systemImage: isRateLimited ? "clock.badge.exclamationmark" : "wifi.exclamationmark"
            )
        } description: {
            Text(message)
        } actions: {
            Button("重新加载") {
                viewModel.reloadFeed()
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.octocatAccentRed)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
