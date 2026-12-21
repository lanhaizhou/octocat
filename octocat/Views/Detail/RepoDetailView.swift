import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

struct RepoDetailView: View {
    let repository: Repository

    @Environment(StarStore.self) private var starStore
    @Environment(BrowsingHistoryStore.self) private var historyStore

    private let collapsedBlockLimit = 10

    @State private var readmeDocument: ReadmeDocument?
    @State private var readmeBlocks: [MarkdownBlock] = []
    @State private var isLoadingReadme = false
    @State private var readmeError: String?
    @State private var isReadmeExpanded = false
    @State private var defaultDocumentKey: String?
    @State private var activeDocumentKey: String?
    @State private var isSwitchingDocument = false
    @State private var documentSwitchError: String?
    @State private var documentCache: [String: (document: ReadmeDocument, blocks: [MarkdownBlock])] = [:]
    @State private var switchTask: Task<Void, Never>?
    @State private var didCopyRepoName = false

    private enum InRepoMarkdownTarget {
        case file(path: String, ref: String?)
        case defaultReadme
    }

    private var isViewingAlternateDocument: Bool {
        guard let activeDocumentKey, let defaultDocumentKey else { return false }
        return activeDocumentKey != defaultDocumentKey
    }

    private var isStarred: Bool {
        starStore.isStarred(repository)
    }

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
                starToolbarButton

                if let url = repository.htmlURL {
                    shareButton(url: url)
                }
            }
            #else
            ToolbarItemGroup(placement: .automatic) {
                starToolbarButton

                if let url = repository.htmlURL {
                    shareButton(url: url)
                }
            }
            #endif
        }
        .task(id: repository.id) {
            historyStore.record(repository)
            await loadReadme()
        }
        .onDisappear {
            switchTask?.cancel()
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

    private var starToolbarButton: some View {
        Button {
            starStore.toggleStar(repository)
        } label: {
            Image(systemName: isStarred ? "star.fill" : "star")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(isStarred ? Color.orange : .primary)
                .symbolEffect(.bounce, value: isStarred)
        }
        .disabled(starStore.isPending(repository))
        .opacity(starStore.isPending(repository) ? 0.5 : 1)
        .accessibilityLabel(isStarred ? "取消 Star" : "Star")
        .accessibilityHint(starStore.isGitHubSyncEnabled ? "将同步到 GitHub 账号" : "仅保存在本机")
    }

    private func shareButton(url: URL) -> some View {
        ShareLink(item: url) {
            Image(systemName: "arrowshape.turn.up.right")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.primary)
        }
        .accessibilityLabel("分享仓库链接")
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

            Text(repository.displayDescription)
                .font(.system(size: 15))
                .foregroundStyle(.primary)
                .lineSpacing(5)
                .textSelection(.enabled)

            if !repository.displayTopics.isEmpty {
                topicsSection
            }

            metaRow

            statsStrip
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

            if let updatedDate = repository.formattedUpdatedDate {
                Text(updatedDate)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary.opacity(0.85))
                    .lineLimit(1)
            }
        }
    }

    private var statsStrip: some View {
        HStack(spacing: 0) {
            statColumn(value: starStore.formattedStarCount(for: repository), label: "Stars")

            statDivider

            statColumn(value: repository.formattedForks, label: "Forks")

            if let issues = repository.openIssuesCount {
                statDivider
                statColumn(value: Repository.formatCount(issues), label: "Issues")
            }

            if let language = repository.language, !language.isEmpty {
                statDivider
                VStack(spacing: 3) {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(languageTheme.badgeColor)
                            .frame(width: 6.5, height: 6.5)
                        Text(language)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    Text("语言")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 4)
            }
        }
        .padding(.vertical, 12)
        .background(
            Color.octocatProfileCanvas,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
    }

    private func statColumn(value: String, label: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 15, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var statDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(width: 0.5, height: 22)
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

                if isViewingAlternateDocument, let activeLabel = readmeDocument?.name ?? activeDocumentKey {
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
                    MarkdownView(
                        blocks: visibleBlocks,
                        webBaseURL: readmeDocument?.webBaseURL
                    )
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

    private func loadReadme() async {
        isLoadingReadme = true
        readmeError = nil
        documentSwitchError = nil
        do {
            let doc = try await GitHubAPIService.shared.fetchReadme(
                owner: repository.owner.login,
                repo: repository.name
            )
            if let doc {
                let parsed = MarkdownParser.parse(
                    doc.markdown,
                    rawBaseURL: doc.rawBaseURL,
                    webBaseURL: doc.webBaseURL
                )
                let key = normalizedDocKey(doc.path ?? doc.name ?? "README.md")
                documentCache[key] = (document: doc, blocks: parsed)
                defaultDocumentKey = key
                activeDocumentKey = key
                readmeDocument = doc
                readmeBlocks = parsed
            } else {
                readmeDocument = nil
                readmeBlocks = []
                defaultDocumentKey = nil
                activeDocumentKey = nil
            }
        } catch is CancellationError {
            return
        } catch let error as GitHubAPIError {
            readmeError = error.errorDescription
        } catch {
            readmeError = "暂时无法加载 README。"
        }
        isLoadingReadme = false
    }

    private func handleReadmeLink(_ url: URL) -> OpenURLAction.Result {
        guard let target = extractInRepoMarkdownTarget(from: url) else {
            return .systemAction
        }
        switchTask?.cancel()
        switchTask = Task {
            await switchToMarkdownTarget(target)
        }
        return .handled
    }

    private func extractInRepoMarkdownTarget(from url: URL) -> InRepoMarkdownTarget? {
        let normalized = url.standardized
        guard let host = normalized.host?.lowercased() else { return nil }
        let components = normalized.pathComponents

        if host == "github.com" {
            guard components.count >= 3,
                  components[1].caseInsensitiveCompare(repository.owner.login) == .orderedSame,
                  components[2].caseInsensitiveCompare(repository.name) == .orderedSame
            else {
                return nil
            }

            if components.count >= 6, components[3] == "blob" || components[3] == "raw" {
                let ref = components[4]
                let filePath = components[5...].joined(separator: "/")
                if isMarkdownPath(filePath) {
                    return .file(path: filePath, ref: ref)
                }
            }

            if isViewingAlternateDocument,
               components.count == 3 || (components.count == 5 && components[3] == "tree") {
                return .defaultReadme
            }
        } else if host == "raw.githubusercontent.com" {
            guard components.count >= 5,
                  components[1].caseInsensitiveCompare(repository.owner.login) == .orderedSame,
                  components[2].caseInsensitiveCompare(repository.name) == .orderedSame
            else {
                return nil
            }

            let ref = components[3]
            let filePath = components[4...].joined(separator: "/")
            if isMarkdownPath(filePath) {
                return .file(path: filePath, ref: ref)
            }
        }

        return nil
    }

    private func switchToMarkdownTarget(_ target: InRepoMarkdownTarget) async {
        switch target {
        case .defaultReadme:
            documentSwitchError = nil
            if let defaultDocumentKey, let cached = documentCache[defaultDocumentKey] {
                withAnimation(.easeInOut(duration: 0.18)) {
                    readmeDocument = cached.document
                    readmeBlocks = cached.blocks
                    activeDocumentKey = defaultDocumentKey
                }
            } else {
                await loadReadme()
            }

        case .file(let path, let ref):
            let cacheKey = normalizedDocKey(path)
            if activeDocumentKey == cacheKey {
                documentSwitchError = nil
                return
            }

            if let cached = documentCache[cacheKey] {
                documentSwitchError = nil
                withAnimation(.easeInOut(duration: 0.18)) {
                    readmeDocument = cached.document
                    readmeBlocks = cached.blocks
                    activeDocumentKey = cacheKey
                }
                return
            }

            isSwitchingDocument = true
            documentSwitchError = nil
            defer { isSwitchingDocument = false }

            do {
                guard let doc = try await GitHubAPIService.shared.fetchMarkdownFile(
                    owner: repository.owner.login,
                    repo: repository.name,
                    path: path,
                    ref: ref
                ) else {
                    documentSwitchError = "未能解析目标文档内容。"
                    return
                }
                try Task.checkCancellation()

                let parsed = MarkdownParser.parse(
                    doc.markdown,
                    rawBaseURL: doc.rawBaseURL,
                    webBaseURL: doc.webBaseURL
                )
                documentCache[cacheKey] = (document: doc, blocks: parsed)
                withAnimation(.easeInOut(duration: 0.18)) {
                    readmeDocument = doc
                    readmeBlocks = parsed
                    activeDocumentKey = cacheKey
                }
            } catch is CancellationError {
                return
            } catch let error as GitHubAPIError {
                documentSwitchError = error.errorDescription
            } catch {
                documentSwitchError = "暂时无法切换文档。"
            }
        }
    }

    private func isMarkdownPath(_ path: String) -> Bool {
        let lower = path.lowercased()
        return lower.hasSuffix(".md") || lower.hasSuffix(".markdown")
    }

    private func normalizedDocKey(_ path: String) -> String {
        path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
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
