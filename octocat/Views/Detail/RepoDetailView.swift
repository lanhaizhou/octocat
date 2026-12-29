import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

struct RepoDetailView: View {
    let repository: Repository

    @Environment(AuthStore.self) private var authStore
    @Environment(StarStore.self) private var starStore
    @Environment(RepoInteractionStore.self) private var interactionStore
    @Environment(BrowsingHistoryStore.self) private var historyStore
    @Environment(AppearanceStore.self) private var appearanceStore
    @Environment(AISettingsStore.self) private var aiSettingsStore
    @Environment(RepoAIStore.self) private var aiStore

    private let collapsedBlockLimit = 10

    @State private var readmeDocument: ReadmeDocument?
    @State private var readmeBlocks: [MarkdownBlock] = []
    @State private var isLoadingReadme = false
    @State private var readmeError: String?
    @State private var isReadmeExpanded = false
    @State private var activeDocumentKey: InRepoMarkdownTarget = .defaultReadme
    @State private var isSwitchingDocument = false
    @State private var documentSwitchError: String?
    @State private var documentCache: [InRepoMarkdownTarget: (document: ReadmeDocument, blocks: [MarkdownBlock])] = [:]
    @State private var switchTask: Task<Void, Never>?
    @State private var didCopyRepoName = false

    // Transient UI state
    @State private var isShowingAISummarySheet = false
    @State private var isShowingForkSheet = false
    @State private var forkDefaultBranchOnly = true
    @State private var forkSheetError: String?
    @State private var navigatedForkRepository: Repository?
    @State private var actionErrorMessage: String?
    @State private var toastMessage: String?
    @State private var toastActionTitle: String?
    @State private var toastForkTarget: Repository?
    @State private var toastDismissTask: Task<Void, Never>?

    private enum InRepoMarkdownTarget: Hashable {
        case file(path: String, ref: String?)
        case defaultReadme
    }

    private var isViewingAlternateDocument: Bool {
        activeDocumentKey != .defaultReadme
    }

    private var isStarred: Bool {
        starStore.isStarred(repository)
    }

    private var watchState: RepoWatchState {
        interactionStore.watchState(for: repository)
    }

    private var displayedWatchersCount: Int? {
        interactionStore.watcherCount(for: repository)
    }

    private var displayedForksCount: Int {
        interactionStore.forkCount(for: repository)
    }

    private var isForked: Bool {
        interactionStore.isForked(repository)
    }

    private var existingFork: Repository? {
        interactionStore.forkedRepository(for: repository)
    }

    private var isOwnRepository: Bool {
        interactionStore.isOwnRepository(repository)
    }

    private var isUpdatingWatch: Bool {
        interactionStore.isUpdatingWatch(repository)
    }

    private var isForking: Bool {
        interactionStore.isForking(repository)
    }

    private var resolvedDefaultBranch: String? {
        interactionStore.defaultBranch(for: repository)
    }

    private static let forkedAccentColor = Color(red: 0.14, green: 0.65, blue: 0.39)

    private var languageTheme: LanguageTheme {
        LanguageTheme.theme(for: repository.language)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heroCoverSection

                overviewSection

                Color.octocatProfileCanvas
                    .frame(height: 6)

                readmeSection
            }
            .background(Color.octocatSurface)
        }
        .background(Color.octocatSurface.ignoresSafeArea())
        .navigationTitle("")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        #endif
        .toolbar {
            ToolbarItem(placement: .principal) {
                NavigationLink(
                    value: UserProfileRoute(
                        login: repository.owner.login,
                        avatarURL: repository.owner.avatarURL
                    )
                ) {
                    toolbarAuthorPill
                }
                .buttonStyle(.plain)
                .accessibilityHint("查看发布者主页")
            }

            #if os(iOS)
            ToolbarItemGroup(placement: .topBarTrailing) {
                aiSummaryButton
                if let url = repository.htmlURL {
                    shareButton(url: url)
                }
            }
            #else
            ToolbarItemGroup(placement: .automatic) {
                aiSummaryButton
                if let url = repository.htmlURL {
                    shareButton(url: url)
                }
            }
            #endif
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomInteractionArea
        }
        .sheet(isPresented: $isShowingAISummarySheet) {
            RepoAISummarySheet(
                repository: repository,
                primaryReadmeMarkdown: documentCache[.defaultReadme]?.document.markdown,
                supplementaryDocument: isViewingAlternateDocument ? readmeDocument : nil
            )
            .environment(aiSettingsStore)
            .environment(aiStore)
            .environment(appearanceStore)
            .presentationDetents([.fraction(0.88), .large])
            .presentationDragIndicator(.visible)
            .preferredColorScheme(appearanceStore.appearance.colorScheme)
        }
        .sheet(isPresented: $isShowingForkSheet) {
            forkConfirmationSheet
        }
        .alert(
            "操作失败",
            isPresented: Binding(
                get: { actionErrorMessage != nil },
                set: { if !$0 { actionErrorMessage = nil } }
            )
        ) {
            Button("知道了", role: .cancel) {
                actionErrorMessage = nil
            }
        } message: {
            Text(actionErrorMessage ?? "")
        }
        .navigationDestination(item: $navigatedForkRepository) { repo in
            RepoDetailView(repository: repo)
        }
        .task(id: repository.id) {
            historyStore.record(repository)
            async let readmeTask: Void = loadReadme()
            async let interactionTask: Void = loadInteractionState()
            _ = await (readmeTask, interactionTask)
        }
        .onChange(of: authStore.sessionRevision) { _, _ in
            Task {
                await loadInteractionState()
            }
        }
        .onDisappear {
            switchTask?.cancel()
            isSwitchingDocument = false
            toastDismissTask?.cancel()
            toastMessage = nil
        }
    }

    // MARK: - Toolbar

    private var toolbarAuthorPill: some View {
        HStack(spacing: 7) {
            AsyncImage(url: repository.owner.avatarURL) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFill()
                default:
                    Circle()
                        .fill(Color.gray.opacity(0.18))
                        .overlay {
                            Text(String(repository.owner.login.prefix(1)).uppercased())
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                }
            }
            .frame(width: 26, height: 26)
            .clipShape(Circle())
            .overlay {
                Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
            }

            Text(repository.owner.login)
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
    }

    private var aiSummaryButton: some View {
        Button {
            isShowingAISummarySheet = true
        } label: {
            Image(systemName: "sparkles")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.primary)
        }
        .tint(Color.primary)
        .accessibilityLabel("AI 速览")
    }

    private func shareButton(url: URL) -> some View {
        ShareLink(item: url) {
            Image(systemName: "arrowshape.turn.up.right")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.primary)
        }
        .tint(Color.primary)
        .accessibilityLabel("分享仓库链接")
    }

    // MARK: - Bottom Interaction Bar

    private var bottomInteractionArea: some View {
        VStack(spacing: 10) {
            if let message = toastMessage {
                toastBanner(message: message, actionTitle: toastActionTitle)
                    .padding(.horizontal, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            floatingGlassButtons
                .frame(maxWidth: 380)
                .padding(.horizontal, 20)
                .padding(.top, 6)
                .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity)
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: toastMessage)
    }

    @ViewBuilder
    private var floatingGlassButtons: some View {
        #if !os(visionOS)
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                bottomWatchControl
                bottomForkButton
                bottomStarButton
            }
        }
        #else
        HStack(spacing: 10) {
            bottomWatchControl
            bottomForkButton
            bottomStarButton
        }
        #endif
    }

    private func glassCapsuleSurface<Content: View>(
        tintColor: Color? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let base = content()
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .contentShape(Capsule())

        #if !os(visionOS)
        if let tintColor {
            return base.glassEffect(.regular.tint(tintColor.opacity(0.18)).interactive(), in: .capsule)
        }
        return base.glassEffect(.regular.interactive(), in: .capsule)
        #else
        return base
            .background(.ultraThinMaterial, in: Capsule())
            .overlay {
                if let tintColor {
                    Capsule()
                        .fill(tintColor.opacity(0.14))
                        .allowsHitTesting(false)
                }
            }
        #endif
    }

    private var bottomStarButton: some View {
        let activeColor: Color? = isStarred ? .orange : nil
        let foreground = activeColor ?? Color.primary

        return Button {
            guard authStore.requireAuthentication(for: .star) else { return }
            starStore.toggleStar(repository)
        } label: {
            glassCapsuleSurface(tintColor: activeColor) {
                HStack(spacing: 5) {
                    Image(systemName: isStarred ? "star.fill" : "star")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(foreground)
                        .symbolEffect(.bounce, value: isStarred)

                    Text(starStore.formattedStarCount(for: repository))
                        .font(.system(size: 13.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(foreground)
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
        .tint(foreground)
        .disabled(starStore.isPending(repository))
        .opacity(starStore.isPending(repository) ? 0.55 : 1)
        .animation(.easeInOut(duration: 0.2), value: isStarred)
        .accessibilityLabel(isStarred ? "取消 Star" : "Star")
        .accessibilityHint(authStore.isAuthenticated ? "将同步到 GitHub 账号" : "打开 GitHub 登录页")
    }

    private var bottomForkButton: some View {
        let activeColor: Color? = isForked ? Self.forkedAccentColor : nil
        let foreground = activeColor ?? Color.primary

        return Button {
            handleForkButtonTap()
        } label: {
            glassCapsuleSurface(tintColor: activeColor) {
                HStack(spacing: 5) {
                    if isForking {
                        ProgressView()
                            .controlSize(.mini)
                            .frame(width: 15, height: 15)
                    } else {
                        Image(systemName: "tuningfork")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(foreground)
                    }

                    Text(Repository.formatCount(displayedForksCount))
                        .font(.system(size: 13.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(foreground)
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
        .tint(foreground)
        .disabled(isForking)
        .opacity(isOwnRepository ? 0.5 : 1)
        .animation(.easeInOut(duration: 0.2), value: isForked)
        .accessibilityLabel(isForked ? "已 Fork，查看我的 Fork" : "Fork 仓库")
    }

    @ViewBuilder
    private var bottomWatchControl: some View {
        let tintColor: Color = {
            switch watchState {
            case .watching:
                return Color.blue
            case .ignoring:
                return Color.secondary
            case .notWatching:
                return Color.primary
            }
        }()

        if authStore.isAuthenticated {
            Menu {
                Section("通知订阅") {
                    watchMenuOption(
                        state: .watching,
                        title: "全部动态",
                        subtitle: "接收此仓库的所有通知"
                    )
                    watchMenuOption(
                        state: .ignoring,
                        title: "忽略通知",
                        subtitle: "静音此仓库的所有通知"
                    )
                    watchMenuOption(
                        state: .notWatching,
                        title: "取消关注",
                        subtitle: "仅在被 @ 提及或参与时接收"
                    )
                }
            } label: {
                watchControlLabel
            }
            .tint(tintColor)
            #if os(macOS)
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            #endif
            .disabled(isUpdatingWatch)
            .animation(.easeInOut(duration: 0.2), value: watchState)
            .accessibilityLabel("Watch 订阅设置：\(watchState.title)")
        } else {
            Button {
                authStore.requireAuthentication(for: .watch)
            } label: {
                watchControlLabel
            }
            .buttonStyle(.plain)
            .tint(Color.primary)
            .accessibilityLabel("Watch 订阅设置")
        }
    }

    private var watchControlLabel: some View {
        let glassTint: Color? = {
            switch watchState {
            case .watching:
                return Color.blue
            case .ignoring:
                return Color.gray
            case .notWatching:
                return nil
            }
        }()
        let foreground: Color = {
            switch watchState {
            case .watching:
                return Color.blue
            case .ignoring:
                return Color.secondary
            case .notWatching:
                return Color.primary
            }
        }()

        return glassCapsuleSurface(tintColor: glassTint) {
            HStack(spacing: 5) {
                if isUpdatingWatch {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 16, height: 16)
                } else {
                    Image(systemName: watchState.systemImage)
                        .font(.system(size: 15.5, weight: .medium))
                        .foregroundStyle(foreground)
                }

                Text(displayedWatchersCount.map { Repository.formatCount($0) } ?? "Watch")
                    .font(.system(size: 13.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(foreground)
                    .lineLimit(1)
            }
        }
    }

    private func watchMenuOption(state: RepoWatchState, title: String, subtitle: String) -> some View {
        Button {
            updateWatchState(to: state)
        } label: {
            if watchState == state {
                Image(systemName: "checkmark")
            }
            Text(title)
            Text(subtitle)
        }
    }

    @ViewBuilder
    private func toastBanner(message: String, actionTitle: String?) -> some View {
        let content = HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14))
                .foregroundStyle(.green)

            Text(message)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.primary)
                .lineLimit(1)

            if let actionTitle, let target = toastForkTarget {
                Spacer(minLength: 4)
                Button(actionTitle) {
                    toastDismissTask?.cancel()
                    toastMessage = nil
                    toastActionTitle = nil
                    toastForkTarget = nil
                    navigatedForkRepository = target
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.octocatAccentRed)
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)

        #if !os(visionOS)
        content.glassEffect(.regular, in: .capsule)
        #else
        content.background(.ultraThinMaterial, in: Capsule())
        #endif
    }

    // MARK: - Fork Confirmation Sheet

    private var forkConfirmationSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                if let existingFork {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(Self.forkedAccentColor)
                            Text("已 Fork 到你的账号")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Self.forkedAccentColor)
                        }

                        Text(existingFork.fullName)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if let description = existingFork.displayDescription {
                            Text(description)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(
                        Color.octocatProfileCanvas,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )

                    Spacer(minLength: 0)

                    Button {
                        isShowingForkSheet = false
                        navigatedForkRepository = existingFork
                    } label: {
                        Text("查看我的 Fork")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(Self.forkedAccentColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(repository.fullName)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if let description = repository.displayDescription {
                            Text(description)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(
                        Color.octocatProfileCanvas,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )

                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("仅复制默认分支", isOn: $forkDefaultBranchOnly)
                            .font(.system(size: 14, weight: .medium))
                            .tint(Color.octocatAccentRed)

                        if let branch = resolvedDefaultBranch, !branch.isEmpty {
                            Text("开启后仅将 \(branch) 分支复制到你的账号下。")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        } else {
                            Text("开启后仅复制默认分支到你的账号下。")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let error = forkSheetError {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.orange)
                            Text(error)
                                .font(.system(size: 12))
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Spacer(minLength: 0)

                    Button {
                        Task {
                            await confirmFork()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if isForking {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.white)
                            }
                            Text(isForking ? "正在 Fork..." : "确认 Fork")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(Color.octocatAccentRed, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isForking)
                }
            }
            .padding(16)
            .background(Color.octocatSurface)
            .navigationTitle("Fork 仓库")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(existingFork != nil ? "关闭" : "取消") {
                        isShowingForkSheet = false
                    }
                    .foregroundStyle(Color.primary)
                    .disabled(isForking)
                }
            }
        }
        .presentationDetents([.height(existingFork != nil ? 230 : 290)])
        #if os(macOS)
        .frame(minWidth: 380)
        #endif
    }

    // MARK: - Hero Cover

    private var heroCoverSection: some View {
        VStack(spacing: 0) {
            RepoCoverView(repository: repository, cornerRadius: 0, style: .detailBanner)
                .overlay(alignment: .bottomTrailing) {
                    if let language = repository.language, !language.isEmpty {
                        HStack(spacing: 4.5) {
                            Circle()
                                .fill(languageTheme.badgeColor)
                                .frame(width: 6, height: 6)
                            Text(language)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.45), in: Capsule())
                        .padding(10)
                    }
                }

            Divider()
                .opacity(0.25)
        }
    }

    // MARK: - Editorial Note Overview

    private var overviewSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(repository.name)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.primary)
                .textSelection(.enabled)

            if let description = repository.displayDescription {
                Text(description)
                    .font(.system(size: 15))
                    .foregroundStyle(.primary)
                    .lineSpacing(5)
                    .textSelection(.enabled)
            }

            if !repository.displayTopics.isEmpty {
                topicsSection
            }

            metaRow
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.octocatSurface)
    }

    private var topicsSection: some View {
        FlowLayout(spacing: 8, lineSpacing: 8) {
            ForEach(repository.displayTopics, id: \.self) { topic in
                Text("# \(topic)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.octocatAccentRed)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.octocatAccentRed.opacity(0.08), in: Capsule())
            }
        }
    }

    private var metaRow: some View {
        HStack(spacing: 8) {
            Button {
                copyRepoName()
            } label: {
                HStack(spacing: 4) {
                    Text(repository.fullName)
                        .lineLimit(1)
                    Image(systemName: didCopyRepoName ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(didCopyRepoName ? Color.green : .secondary)
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(didCopyRepoName ? "已复制仓库名称" : "复制仓库名称")

            Spacer(minLength: 8)

            if let displayDate = interactionStore.latestUpdateText(for: repository) {
                Text(displayDate)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary.opacity(0.85))
                    .lineLimit(1)
            }
        }
    }

    // MARK: - Full-Width README Section

    private var readmeSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 7) {
                Capsule()
                    .fill(Color.octocatAccentRed)
                    .frame(width: 3, height: 14)

                Text("README")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)

                if isViewingAlternateDocument,
                   let activeLabel = readmeDocument?.name ?? readmeDocument?.path,
                   !activeLabel.isEmpty {
                    Text(activeLabel)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Color.octocatProfileCanvas, in: Capsule())
                }

                Spacer()

                if isReadmeExpanded && readmeBlocks.count > collapsedBlockLimit {
                    Button("收起") {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isReadmeExpanded = false
                        }
                    }
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.octocatAccentRed)
                    .buttonStyle(.plain)
                }
            }

            if let switchError = documentSwitchError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                    Text(switchError)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        documentSwitchError = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭提示")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.octocatProfileCanvas, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if isLoadingReadme || isSwitchingDocument {
                ReadmeSkeletonView()
            } else if !readmeBlocks.isEmpty {
                let visibleBlocks = isReadmeExpanded
                    ? readmeBlocks
                    : Array(readmeBlocks.prefix(collapsedBlockLimit))

                VStack(alignment: .leading, spacing: 16) {
                    MarkdownView(blocks: visibleBlocks)
                        .id(activeDocumentKey)
                        .environment(\.openURL, OpenURLAction { url in
                            handleReadmeLink(url)
                        })

                    if !isReadmeExpanded && readmeBlocks.count > collapsedBlockLimit {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isReadmeExpanded = true
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text("展开全部内容")
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.octocatAccentRed)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(Color.octocatProfileCanvas, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else if let readmeError {
                HStack(spacing: 10) {
                    Text(readmeError)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button("重试") {
                        Task {
                            await loadReadme()
                        }
                    }
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.octocatAccentRed)
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 6)
            } else {
                Text("该仓库未提供 README。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.octocatSurface)
    }

    // MARK: - Helpers

    private func loadInteractionState() async {
        if let fetchedDetail = await interactionStore.refreshState(for: repository), !Task.isCancelled {
            starStore.recordAuthoritativeStarCounts([fetchedDetail])
        }
    }

    private func handleForkButtonTap() {
        guard authStore.requireAuthentication(for: .fork) else { return }
        if isOwnRepository {
            actionErrorMessage = "这是你自己的仓库，无需 Fork。"
        } else {
            forkSheetError = nil
            isShowingForkSheet = true
        }
    }

    private func confirmFork() async {
        guard !isForking else { return }
        forkSheetError = nil

        do {
            let created = try await interactionStore.forkRepository(
                repository,
                defaultBranchOnly: forkDefaultBranchOnly
            )
            isShowingForkSheet = false
            showToast("已 Fork 至 \(created.fullName)", actionTitle: "查看", forkTarget: created, duration: 5.0)
        } catch let error as RepoInteractionError {
            forkSheetError = error.errorDescription
        } catch let apiError as GitHubAPIError {
            forkSheetError = apiError.errorDescription
        } catch {
            forkSheetError = error.localizedDescription
        }
    }

    private func updateWatchState(to newState: RepoWatchState) {
        guard authStore.requireAuthentication(for: .watch) else { return }
        guard !isUpdatingWatch, newState != watchState else { return }
        Task {
            do {
                try await interactionStore.updateWatchState(for: repository, to: newState)
                switch newState {
                case .watching:
                    showToast("已开启全部动态提醒", duration: 2.0)
                case .ignoring:
                    showToast("已忽略此仓库通知", duration: 2.0)
                case .notWatching:
                    showToast("已取消关注", duration: 2.0)
                }
            } catch let error as RepoInteractionError {
                actionErrorMessage = error.errorDescription
            } catch let apiError as GitHubAPIError {
                actionErrorMessage = apiError.errorDescription
            } catch {
                actionErrorMessage = error.localizedDescription
            }
        }
    }

    private func showToast(
        _ message: String,
        actionTitle: String? = nil,
        forkTarget: Repository? = nil,
        duration: Double
    ) {
        toastDismissTask?.cancel()
        toastMessage = message
        toastActionTitle = actionTitle
        toastForkTarget = forkTarget
        toastDismissTask = Task {
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            toastMessage = nil
            toastActionTitle = nil
            toastForkTarget = nil
        }
    }

    private func loadReadme() async {
        guard readmeDocument == nil else { return }
        isLoadingReadme = true
        defer { isLoadingReadme = false }
        readmeError = nil
        documentSwitchError = nil
        do {
            let doc = try await GitHubAPIService.shared.fetchReadme(
                owner: repository.owner.login,
                repo: repository.name
            )
            try Task.checkCancellation()
            if let doc {
                let parsed = await MarkdownParser.parse(
                    doc.markdown,
                    rawBaseURL: doc.rawBaseURL,
                    webBaseURL: doc.webBaseURL
                )
                try Task.checkCancellation()
                documentCache[.defaultReadme] = (document: doc, blocks: parsed)
                activeDocumentKey = .defaultReadme
                readmeDocument = doc
                readmeBlocks = parsed
            }
        } catch is CancellationError {
            return
        } catch let error as GitHubAPIError {
            readmeError = error.errorDescription
        } catch {
            readmeError = "暂时无法加载 README。"
        }
    }

    private func handleReadmeLink(_ url: URL) -> OpenURLAction.Result {
        guard let scheme = url.scheme?.lowercased(), ["https", "http", "mailto"].contains(scheme) else {
            return .discarded
        }
        guard let target = extractInRepoMarkdownTarget(from: url) else {
            return .systemAction
        }
        switchDocument(to: target)
        return .handled
    }

    private func extractInRepoMarkdownTarget(from url: URL) -> InRepoMarkdownTarget? {
        let normalized = url.standardized
        guard let host = normalized.host?.lowercased() else { return nil }
        let components = normalized.pathComponents

        guard components.count >= 3,
              components[1].caseInsensitiveCompare(repository.owner.login) == .orderedSame,
              components[2].caseInsensitiveCompare(repository.name) == .orderedSame
        else { return nil }

        let referenceIndex: Int
        switch host {
        case "github.com":
            if isViewingAlternateDocument, components.count == 3 ||
                (components.count == 5 && components[3] == "tree" && components[4] == resolvedDefaultBranch) {
                return .defaultReadme
            }
            guard components.count >= 6, ["blob", "raw"].contains(components[3]) else { return nil }
            referenceIndex = 4
        case "raw.githubusercontent.com":
            guard components.count >= 5 else { return nil }
            referenceIndex = 3
        default:
            return nil
        }

        let tail = components[referenceIndex...].joined(separator: "/")
        let ref: String
        if let branch = resolvedDefaultBranch, tail.hasPrefix(branch + "/") {
            ref = branch
        } else {
            ref = components[referenceIndex]
        }
        let path = String(tail.dropFirst(ref.count + 1))
        guard ["md", "markdown"].contains(normalized.pathExtension.lowercased()) else { return nil }
        if ref == resolvedDefaultBranch, path == documentCache[.defaultReadme]?.document.path {
            return .defaultReadme
        }
        return .file(path: path, ref: ref)
    }

    private func switchDocument(to target: InRepoMarkdownTarget) {
        switchTask?.cancel()
        documentSwitchError = nil
        isSwitchingDocument = false
        guard target != activeDocumentKey else { return }
        if let cached = documentCache[target] {
            displayDocument(cached.document, blocks: cached.blocks, target: target)
            return
        }

        guard case .file(let path, let ref) = target else { return }
        isSwitchingDocument = true
        switchTask = Task {
            defer { if !Task.isCancelled { isSwitchingDocument = false } }
            do {
                let doc = try await GitHubAPIService.shared.fetchMarkdownFile(
                    owner: repository.owner.login,
                    repo: repository.name,
                    path: path,
                    ref: ref
                )
                try Task.checkCancellation()
                let parsed = await MarkdownParser.parse(
                    doc.markdown,
                    rawBaseURL: doc.rawBaseURL,
                    webBaseURL: doc.webBaseURL
                )
                try Task.checkCancellation()
                documentCache[target] = (document: doc, blocks: parsed)
                displayDocument(doc, blocks: parsed, target: target)
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                documentSwitchError = error.localizedDescription
            }
        }
    }

    private func displayDocument(_ doc: ReadmeDocument, blocks: [MarkdownBlock], target: InRepoMarkdownTarget) {
        withAnimation(.easeInOut(duration: 0.18)) {
            readmeDocument = doc
            readmeBlocks = blocks
            activeDocumentKey = target
        }
    }

    private func copyRepoName() {
        copyToPasteboard(repository.fullName)
        withAnimation(.easeInOut(duration: 0.15)) {
            didCopyRepoName = true
        }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            withAnimation(.easeInOut(duration: 0.15)) {
                didCopyRepoName = false
            }
        }
    }

    private func copyToPasteboard(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}
