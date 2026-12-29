import Foundation
import Observation

struct RepoAIMessage: Identifiable, Equatable, Sendable {
    enum Role: String, Codable, Equatable, Sendable {
        case user
        case assistant
    }

    let id: UUID
    let role: Role
    var content: String
    var reasoning: String
    var isStreaming: Bool
    var isSummary: Bool
    var errorMessage: String?
    var referencedFiles: [String]

    init(
        id: UUID = UUID(),
        role: Role,
        content: String,
        reasoning: String = "",
        isStreaming: Bool = false,
        isSummary: Bool = false,
        errorMessage: String? = nil,
        referencedFiles: [String] = []
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.reasoning = reasoning
        self.isStreaming = isStreaming
        self.isSummary = isSummary
        self.errorMessage = errorMessage
        self.referencedFiles = referencedFiles
    }
}

struct RepoAIConversation: Equatable, Sendable {
    var messages: [RepoAIMessage] = []
    var contextPrompt: String? = nil
    var usedFallbackManifests: Bool = false
    var fileTreePaths: [String] = []
    var compactTreeText: String? = nil
    var loadedSourceFiles: [String: String] = [:]
    var statusMessage: String? = nil
    var modelName: String? = nil
    var promptDigest: String? = nil
    var summaryCacheKey: String? = nil
    var isPreparingContext: Bool = false
    var isGenerating: Bool = false
    var isFromCache: Bool = false
    var errorMessage: String? = nil
}

struct CachedRepoSummary: Codable, Equatable, Sendable {
    let cacheKey: String
    let repositoryID: Int
    let model: String
    let content: String
    let reasoning: String?
    let usedFallbackManifests: Bool
    let usedSourceFiles: [String]?
    let cachedAt: Date
}

@Observable
final class RepoAIStore {
    private static let storageKey = "octocat.ai.summaries.v1"
    private static let maxCachedSummaries = 50
    private static let maxFollowUpHistoryMessages = 10
    private static let maxFollowUpHistoryCharacters = 16_000

    private let settingsStore: AISettingsStore
    private let aiService: OpenAICompatibleAIService
    private let githubService: GitHubAPIService
    private let defaults: UserDefaults
    private let nowProvider: () -> Date

    private(set) var conversations: [Int: RepoAIConversation] = [:]
    private var cachedSummaries: [String: CachedRepoSummary] = [:]
    private var activeTasks: [Int: Task<Void, Never>] = [:]
    private var activeTaskIDs: [Int: UUID] = [:]

    init(
        settingsStore: AISettingsStore = .shared,
        aiService: OpenAICompatibleAIService = .shared,
        githubService: GitHubAPIService = .shared,
        defaults: UserDefaults = .standard,
        nowProvider: @escaping () -> Date = { .now }
    ) {
        self.settingsStore = settingsStore
        self.aiService = aiService
        self.githubService = githubService
        self.defaults = defaults
        self.nowProvider = nowProvider
        loadCacheFromUserDefaults()
    }

    var cacheStorageBytes: Int64 {
        Int64(defaults.data(forKey: Self.storageKey)?.count ?? 0)
    }

    func conversation(for repositoryID: Int) -> RepoAIConversation {
        conversations[repositoryID] ?? RepoAIConversation()
    }

    static func summaryCacheKey(repository: Repository, configuration: AIConfiguration) -> String {
        let revision = (repository.pushedAt ?? repository.updatedAt ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(repository.id)|\(revision)|\(configuration.trimmedModel)|\(configuration.promptDigest)"
    }

    func clearSummaryCache() {
        cachedSummaries.removeAll()
        defaults.removeObject(forKey: Self.storageKey)
        conversations = conversations.filter { _, conversation in
            conversation.isGenerating
        }
    }

    func stopGeneration(for repositoryID: Int) {
        activeTaskIDs.removeValue(forKey: repositoryID)
        activeTasks.removeValue(forKey: repositoryID)?.cancel()

        guard var conv = conversations[repositoryID] else { return }
        conv.isGenerating = false
        conv.isPreparingContext = false
        conv.statusMessage = nil
        for index in conv.messages.indices where conv.messages[index].isStreaming {
            conv.messages[index].isStreaming = false
        }
        conversations[repositoryID] = conv
    }

    func loadOrGenerateSummary(
        for repository: Repository,
        primaryReadme: String?,
        forceRefresh: Bool = false
    ) {
        guard let config = settingsStore.activeConfiguration else { return }
        let repoID = repository.id
        let cacheKey = Self.summaryCacheKey(repository: repository, configuration: config)

        if !forceRefresh {
            if let existing = conversations[repoID],
               existing.summaryCacheKey == cacheKey {
                if existing.isGenerating {
                    return
                }
                if let summary = existing.messages.first(where: { $0.role == .assistant && $0.isSummary }),
                   !summary.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   summary.errorMessage == nil {
                    return
                }
            }

            if let cached = cachedSummaries[cacheKey] {
                cancelActiveTask(for: repoID)
                conversations[repoID] = RepoAIConversation(
                    messages: [
                        RepoAIMessage(
                            role: .assistant,
                            content: RepoContextBuilder.stripDecorativeEmoji(cached.content),
                            reasoning: cached.reasoning ?? "",
                            isStreaming: false,
                            isSummary: true,
                            referencedFiles: cached.usedSourceFiles ?? []
                        )
                    ],
                    contextPrompt: nil,
                    usedFallbackManifests: cached.usedFallbackManifests,
                    statusMessage: nil,
                    modelName: cached.model,
                    promptDigest: config.promptDigest,
                    summaryCacheKey: cacheKey,
                    isPreparingContext: false,
                    isGenerating: false,
                    isFromCache: true,
                    errorMessage: nil
                )
                return
            }
        }

        cancelActiveTask(for: repoID)

        let taskID = UUID()
        activeTaskIDs[repoID] = taskID
        conversations[repoID] = RepoAIConversation(
            messages: [],
            contextPrompt: nil,
            usedFallbackManifests: false,
            statusMessage: "正在整理仓库上下文...",
            modelName: config.trimmedModel,
            promptDigest: config.promptDigest,
            summaryCacheKey: cacheKey,
            isPreparingContext: true,
            isGenerating: true,
            isFromCache: false,
            errorMessage: nil
        )

        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.activeTaskIDs[repoID] == taskID {
                    self.activeTaskIDs.removeValue(forKey: repoID)
                    self.activeTasks.removeValue(forKey: repoID)
                }
            }

            let context = await RepoContextBuilder.buildContext(
                repository: repository,
                primaryReadmeMarkdown: primaryReadme,
                apiService: self.githubService
            )
            guard !Task.isCancelled, self.activeTaskIDs[repoID] == taskID else { return }

            let assistantID = UUID()
            let placeholder = RepoAIMessage(
                id: assistantID,
                role: .assistant,
                content: "",
                reasoning: "",
                isStreaming: true,
                isSummary: true,
                referencedFiles: context.usedSourceFiles
            )

            self.updateConversation(for: repoID) { conv in
                conv.contextPrompt = context.promptText
                conv.usedFallbackManifests = context.usedFallbackManifests
                conv.fileTreePaths = context.fileTreePaths
                conv.compactTreeText = context.compactTreeText
                conv.isPreparingContext = false
                conv.statusMessage = nil
                conv.messages = [placeholder]
            }

            let messages = [
                AIChatMessagePayload(role: "system", content: config.effectiveSystemPrompt),
                AIChatMessagePayload(
                    role: "user",
                    content: "请结合以下仓库信息，为我生成一份清晰简洁的「AI 速览」。请使用纯文字 Markdown 排版，不要包含任何 Emoji、勾选图标或警告图标：\n\n\(context.promptText)"
                )
            ]

            await self.streamResponse(
                repositoryID: repoID,
                taskID: taskID,
                messageID: assistantID,
                configuration: config,
                messages: messages,
                cacheTarget: (
                    cacheKey: cacheKey,
                    usedFallbackManifests: context.usedFallbackManifests,
                    usedSourceFiles: context.usedSourceFiles
                )
            )
        }

        activeTasks[repoID] = task
    }

    func sendFollowUp(
        _ rawQuestion: String,
        for repository: Repository,
        primaryReadme: String?,
        supplementaryDocument: ReadmeDocument?
    ) {
        let question = rawQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty,
              let config = settingsStore.activeConfiguration
        else {
            return
        }

        let repoID = repository.id
        guard !(conversations[repoID]?.isGenerating ?? false) else { return }

        let priorMessages = conversations[repoID]?.messages ?? []
        let existingContext = conversations[repoID]?.contextPrompt

        let userMessage = RepoAIMessage(role: .user, content: question)
        let assistantID = UUID()
        let assistantPlaceholder = RepoAIMessage(
            id: assistantID,
            role: .assistant,
            content: "",
            reasoning: "",
            isStreaming: true,
            isSummary: false
        )

        let taskID = UUID()
        activeTaskIDs[repoID] = taskID

        updateConversation(for: repoID) { conv in
            conv.messages.append(userMessage)
            conv.messages.append(assistantPlaceholder)
            conv.isGenerating = true
            conv.isPreparingContext = (existingContext == nil)
            conv.statusMessage = (existingContext == nil) ? "正在整理仓库上下文..." : nil
            conv.errorMessage = nil
            conv.modelName = config.trimmedModel
            conv.promptDigest = config.promptDigest
        }

        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.activeTaskIDs[repoID] == taskID {
                    self.activeTaskIDs.removeValue(forKey: repoID)
                    self.activeTasks.removeValue(forKey: repoID)
                }
            }

            let resolvedContext: String
            if let existingContext {
                resolvedContext = existingContext
            } else {
                let context = await RepoContextBuilder.buildContext(
                    repository: repository,
                    primaryReadmeMarkdown: primaryReadme,
                    apiService: self.githubService
                )
                guard !Task.isCancelled, self.activeTaskIDs[repoID] == taskID else { return }
                resolvedContext = context.promptText
                self.updateConversation(for: repoID) { conv in
                    conv.contextPrompt = context.promptText
                    conv.fileTreePaths = context.fileTreePaths
                    conv.compactTreeText = context.compactTreeText
                    if !conv.isFromCache {
                        conv.usedFallbackManifests = context.usedFallbackManifests
                    }
                    conv.isPreparingContext = false
                    conv.statusMessage = nil
                }
            }

            var sourceFilesSection: String? = nil
            let fileTreePaths = self.conversations[repoID]?.fileTreePaths ?? []
            if !fileTreePaths.isEmpty {
                self.updateConversation(for: repoID) { conv in
                    conv.isPreparingContext = true
                    conv.statusMessage = "正在定位相关源码文件..."
                }

                let cachedPaths = Array((self.conversations[repoID]?.loadedSourceFiles ?? [:]).keys).sorted()
                let pickerMessages = RepoContextBuilder.buildSourceFileSelectionMessages(
                    repository: repository,
                    question: question,
                    fileTreePaths: fileTreePaths,
                    alreadyLoadedPaths: cachedPaths
                )

                let pickerOutput: String
                do {
                    pickerOutput = try await self.aiService.completeChat(
                        configuration: config,
                        messages: pickerMessages,
                        maxTokens: 256,
                        timeout: 20
                    )
                } catch is CancellationError {
                    guard self.activeTaskIDs[repoID] == taskID else { return }
                    self.finishStopped(repositoryID: repoID, messageID: assistantID)
                    return
                } catch {
                    pickerOutput = ""
                }
                guard !Task.isCancelled, self.activeTaskIDs[repoID] == taskID else { return }

                var selectedPaths = RepoContextBuilder.parseSelectedFilePaths(
                    from: pickerOutput,
                    allowedPaths: fileTreePaths
                )
                if selectedPaths.isEmpty {
                    selectedPaths = RepoContextBuilder.extractMentionedFilePaths(
                        from: question,
                        allowedPaths: fileTreePaths
                    )
                }

                if !selectedPaths.isEmpty {
                    let cachedMap = self.conversations[repoID]?.loadedSourceFiles ?? [:]
                    let missingPaths = selectedPaths.filter { cachedMap[$0] == nil }

                    if !missingPaths.isEmpty {
                        self.updateConversation(for: repoID) { conv in
                            conv.statusMessage = "正在读取 \(selectedPaths.count) 个源码文件..."
                        }

                        let owner = repository.owner.login
                        let repo = repository.name
                        let ref = repository.defaultBranch
                        let github = self.githubService
                        let fetched = await withTaskGroup(of: (String, String?).self) { group in
                            for path in missingPaths {
                                group.addTask {
                                    guard !Task.isCancelled else { return (path, nil) }
                                    do {
                                        let content = try await github.fetchSourceFile(
                                            owner: owner,
                                            repo: repo,
                                            path: path,
                                            ref: ref,
                                            maxBytes: RepoContextBuilder.maxSourceFileBytes
                                        )
                                        return (path, content)
                                    } catch {
                                        return (path, nil)
                                    }
                                }
                            }
                            var results: [String: String] = [:]
                            for await (path, content) in group {
                                if let content, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    results[path] = content
                                }
                            }
                            return results
                        }

                        guard !Task.isCancelled, self.activeTaskIDs[repoID] == taskID else { return }
                        if !fetched.isEmpty {
                            self.updateConversation(for: repoID) { conv in
                                for (path, content) in fetched {
                                    conv.loadedSourceFiles[path] = content
                                }
                            }
                        }
                    }

                    let finalCache = self.conversations[repoID]?.loadedSourceFiles ?? [:]
                    let loadedForTurn = selectedPaths.compactMap { path -> (path: String, content: String)? in
                        guard let content = finalCache[path] else { return nil }
                        return (path: path, content: content)
                    }
                    if !loadedForTurn.isEmpty {
                        let pathsUsed = loadedForTurn.map(\.path)
                        self.updateMessage(id: assistantID, in: repoID) { message in
                            message.referencedFiles = pathsUsed
                        }
                        sourceFilesSection = RepoContextBuilder.formatSourceFilesSection(loadedForTurn)
                    }
                }

                self.updateConversation(for: repoID) { conv in
                    conv.isPreparingContext = false
                    conv.statusMessage = nil
                }
            }

            let payloads = Self.buildFollowUpPayloads(
                systemPrompt: config.effectiveSystemPrompt,
                contextPrompt: resolvedContext,
                supplementaryDocument: supplementaryDocument,
                sourceFilesSection: sourceFilesSection,
                priorMessages: priorMessages,
                question: question
            )

            await self.streamResponse(
                repositoryID: repoID,
                taskID: taskID,
                messageID: assistantID,
                configuration: config,
                messages: payloads,
                cacheTarget: nil
            )
        }

        activeTasks[repoID] = task
    }

    func retryLastTurn(
        for repository: Repository,
        primaryReadme: String?,
        supplementaryDocument: ReadmeDocument?
    ) {
        let repoID = repository.id
        let conv = conversation(for: repoID)
        guard !conv.isGenerating else { return }

        guard let lastUserIndex = conv.messages.lastIndex(where: { $0.role == .user }) else {
            loadOrGenerateSummary(for: repository, primaryReadme: primaryReadme, forceRefresh: true)
            return
        }

        let lastQuestion = conv.messages[lastUserIndex].content
        updateConversation(for: repoID) { current in
            current.messages.removeSubrange(lastUserIndex...)
            current.errorMessage = nil
        }

        sendFollowUp(
            lastQuestion,
            for: repository,
            primaryReadme: primaryReadme,
            supplementaryDocument: supplementaryDocument
        )
    }

    // MARK: - Private Streaming & Payload Helpers

    private func streamResponse(
        repositoryID: Int,
        taskID: UUID,
        messageID: UUID,
        configuration: AIConfiguration,
        messages: [AIChatMessagePayload],
        cacheTarget: (cacheKey: String, usedFallbackManifests: Bool, usedSourceFiles: [String])?
    ) async {
        let stream = aiService.streamChat(configuration: configuration, messages: messages)
        do {
            for try await delta in stream {
                guard !Task.isCancelled, activeTaskIDs[repositoryID] == taskID else { return }
                updateMessage(id: messageID, in: repositoryID) { message in
                    if let reasoning = delta.reasoning, !reasoning.isEmpty {
                        message.reasoning += reasoning
                    }
                    if let content = delta.content, !content.isEmpty {
                        message.content += content
                    }
                }
            }

            guard !Task.isCancelled, activeTaskIDs[repositoryID] == taskID else { return }

            var finalizedContent = ""
            var finalizedReasoning = ""
            updateConversation(for: repositoryID) { conv in
                conv.isGenerating = false
                conv.isPreparingContext = false
                conv.statusMessage = nil
                if let index = conv.messages.firstIndex(where: { $0.id == messageID }) {
                    conv.messages[index].isStreaming = false
                    let sanitized = RepoContextBuilder.stripDecorativeEmoji(conv.messages[index].content)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    conv.messages[index].content = sanitized
                    finalizedContent = sanitized
                    finalizedReasoning = conv.messages[index].reasoning
                    if finalizedContent.isEmpty {
                        let errorText = AIServiceError.emptyResponse.localizedDescription
                        conv.messages[index].errorMessage = errorText
                        conv.errorMessage = errorText
                    }
                }
            }

            if let cacheTarget, !finalizedContent.isEmpty {
                saveSummaryToCache(
                    CachedRepoSummary(
                        cacheKey: cacheTarget.cacheKey,
                        repositoryID: repositoryID,
                        model: configuration.trimmedModel,
                        content: finalizedContent,
                        reasoning: finalizedReasoning.isEmpty ? nil : finalizedReasoning,
                        usedFallbackManifests: cacheTarget.usedFallbackManifests,
                        usedSourceFiles: cacheTarget.usedSourceFiles.isEmpty ? nil : cacheTarget.usedSourceFiles,
                        cachedAt: nowProvider()
                    )
                )
            }
        } catch is CancellationError {
            guard activeTaskIDs[repositoryID] == taskID else { return }
            finishStopped(repositoryID: repositoryID, messageID: messageID)
        } catch {
            guard !Task.isCancelled, activeTaskIDs[repositoryID] == taskID else { return }
            let message = error.localizedDescription
            updateConversation(for: repositoryID) { conv in
                conv.isGenerating = false
                conv.isPreparingContext = false
                conv.statusMessage = nil
                conv.errorMessage = message
                if let index = conv.messages.firstIndex(where: { $0.id == messageID }) {
                    conv.messages[index].isStreaming = false
                    conv.messages[index].errorMessage = message
                }
            }
        }
    }

    private static func buildFollowUpPayloads(
        systemPrompt: String,
        contextPrompt: String,
        supplementaryDocument: ReadmeDocument?,
        sourceFilesSection: String?,
        priorMessages: [RepoAIMessage],
        question: String
    ) -> [AIChatMessagePayload] {
        var payloads: [AIChatMessagePayload] = [
            AIChatMessagePayload(role: "system", content: systemPrompt)
        ]

        var combinedContext = "以下是当前讨论的 GitHub 仓库上下文：\n\n\(contextPrompt)"
        if let supplementaryDocument,
           let formatted = RepoContextBuilder.formatSupplementaryDocument(supplementaryDocument) {
            combinedContext += "\n\n\(formatted)"
        }
        payloads.append(AIChatMessagePayload(role: "user", content: combinedContext))

        if let summary = priorMessages.first(where: { $0.role == .assistant && $0.isSummary }),
           !summary.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payloads.append(AIChatMessagePayload(role: "assistant", content: summary.content))
        }

        let followUps = priorMessages.filter { message in
            if message.role == .assistant && message.isSummary { return false }
            let trimmed = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmed.isEmpty && (message.role == .user || message.errorMessage == nil)
        }

        var selected: [AIChatMessagePayload] = []
        var totalChars = 0
        for message in followUps.reversed() {
            if selected.count >= maxFollowUpHistoryMessages { break }
            let count = message.content.count
            if totalChars + count > maxFollowUpHistoryCharacters && !selected.isEmpty { break }
            selected.append(AIChatMessagePayload(role: message.role.rawValue, content: message.content))
            totalChars += count
        }
        payloads.append(contentsOf: selected.reversed())
        let finalUserContent: String
        if let sourceFilesSection, !sourceFilesSection.isEmpty {
            finalUserContent = "\(sourceFilesSection)\n\n用户问题：\(question)"
        } else {
            finalUserContent = question
        }
        payloads.append(AIChatMessagePayload(role: "user", content: finalUserContent))
        return payloads
    }

    private func cancelActiveTask(for repositoryID: Int) {
        activeTaskIDs.removeValue(forKey: repositoryID)
        activeTasks.removeValue(forKey: repositoryID)?.cancel()
    }

    private func finishStopped(repositoryID: Int, messageID: UUID) {
        updateConversation(for: repositoryID) { conv in
            conv.isGenerating = false
            conv.isPreparingContext = false
            conv.statusMessage = nil
            if let index = conv.messages.firstIndex(where: { $0.id == messageID }) {
                conv.messages[index].isStreaming = false
            }
        }
    }

    private func updateConversation(for repositoryID: Int, _ mutate: (inout RepoAIConversation) -> Void) {
        var conv = conversations[repositoryID] ?? RepoAIConversation()
        mutate(&conv)
        conversations[repositoryID] = conv
    }

    private func updateMessage(id: UUID, in repositoryID: Int, _ mutate: (inout RepoAIMessage) -> Void) {
        guard var conv = conversations[repositoryID],
              let index = conv.messages.firstIndex(where: { $0.id == id })
        else {
            return
        }
        mutate(&conv.messages[index])
        conversations[repositoryID] = conv
    }

    // MARK: - Persistence (LRU Max 50)

    private func saveSummaryToCache(_ summary: CachedRepoSummary) {
        cachedSummaries[summary.cacheKey] = summary
        if cachedSummaries.count > Self.maxCachedSummaries {
            let sortedKeys = cachedSummaries.values
                .sorted { $0.cachedAt > $1.cachedAt }
                .prefix(Self.maxCachedSummaries)
                .map(\.cacheKey)
            let keep = Set(sortedKeys)
            cachedSummaries = cachedSummaries.filter { keep.contains($0.key) }
        }
        persistCacheToUserDefaults()
    }

    private func loadCacheFromUserDefaults() {
        guard let data = defaults.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([CachedRepoSummary].self, from: data)
        else {
            return
        }
        var map: [String: CachedRepoSummary] = [:]
        for entry in decoded {
            map[entry.cacheKey] = entry
        }
        cachedSummaries = map
    }

    private func persistCacheToUserDefaults() {
        let entries = Array(cachedSummaries.values)
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
