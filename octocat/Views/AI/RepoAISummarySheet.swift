import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

struct RepoAISummarySheet: View {
    let repository: Repository
    let primaryReadmeMarkdown: String?
    let supplementaryDocument: ReadmeDocument?

    @Environment(AISettingsStore.self) private var settingsStore
    @Environment(RepoAIStore.self) private var aiStore
    @Environment(AppearanceStore.self) private var appearanceStore
    @Environment(\.dismiss) private var dismiss

    @State private var inputText = ""
    @State private var isShowingSettings = false
    @State private var copiedMessageID: UUID?
    @State private var explicitReasoningExpanded: [UUID: Bool] = [:]
    @FocusState private var isInputFocused: Bool

    private var conversation: RepoAIConversation {
        aiStore.conversation(for: repository.id)
    }

    private var trimmedInput: String {
        inputText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            Group {
                if !settingsStore.isConfigured {
                    unconfiguredView
                } else {
                    chatView
                }
            }
            .background(Color.octocatProfileCanvas)
            .navigationTitle("AI 速览")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        dismiss()
                    }
                    .foregroundStyle(Color.primary)
                }

                #if os(iOS)
                ToolbarItemGroup(placement: .topBarTrailing) {
                    trailingToolbarButtons
                }
                #else
                ToolbarItemGroup(placement: .automatic) {
                    trailingToolbarButtons
                }
                #endif
            }
            .task {
                if settingsStore.isConfigured {
                    aiStore.loadOrGenerateSummary(
                        for: repository,
                        primaryReadme: primaryReadmeMarkdown
                    )
                }
            }
            .onChange(of: settingsStore.configurationRevision) { _, _ in
                if settingsStore.isConfigured {
                    aiStore.loadOrGenerateSummary(
                        for: repository,
                        primaryReadme: primaryReadmeMarkdown
                    )
                }
            }
            .sheet(isPresented: $isShowingSettings) {
                AISettingsSheet {
                    aiStore.loadOrGenerateSummary(
                        for: repository,
                        primaryReadme: primaryReadmeMarkdown
                    )
                }
                .environment(settingsStore)
                .preferredColorScheme(appearanceStore.appearance.colorScheme)
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 620)
        #endif
    }

    // MARK: - Toolbar

    @ViewBuilder
    private var trailingToolbarButtons: some View {
        if settingsStore.isConfigured {
            Button {
                aiStore.loadOrGenerateSummary(
                    for: repository,
                    primaryReadme: primaryReadmeMarkdown,
                    forceRefresh: true
                )
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 14, weight: .medium))
            }
            .disabled(conversation.isGenerating)
            .accessibilityLabel("重新生成速览")
        }

        Button {
            isShowingSettings = true
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 14.5, weight: .medium))
        }
        .accessibilityLabel("AI 模型设置")
    }

    // MARK: - Unconfigured View

    private var unconfiguredView: some View {
        ContentUnavailableView {
            Label("尚未配置 AI 模型", systemImage: "sparkles")
        } description: {
            Text("配置任意 OpenAI 兼容接口（如 OpenAI、DeepSeek、通义千问、Gemini 或本地 Ollama）后，即可一键生成项目速览并继续追问。")
        } actions: {
            Button("前往配置 AI 模型") {
                isShowingSettings = true
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.octocatAccentRed)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Main Chat View

    private var chatView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    repositoryHeaderStrip

                    if conversation.isPreparingContext && conversation.messages.isEmpty {
                        preparingContextCard
                    }

                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(conversation.messages) { message in
                            if message.role == .user {
                                userMessageBubble(message)
                            } else {
                                assistantMessageCard(message)
                            }
                        }
                    }

                    Color.clear
                        .frame(height: 1)
                        .id("ai-chat-bottom")
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 16)
            }
            .onChange(of: conversation.messages.count) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("ai-chat-bottom", anchor: .bottom)
                }
            }
            .onChange(of: conversation.messages.last?.isStreaming) { _, isStreaming in
                if isStreaming == true {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("ai-chat-bottom", anchor: .bottom)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomInputArea
        }
    }

    private var repositoryHeaderStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.octocatAccentRed)

                Text(repository.fullName)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if let model = conversation.modelName ?? settingsStore.activeConfiguration?.trimmedModel {
                    Text(model)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.octocatSurface, in: Capsule())
                }
            }

            if conversation.isFromCache || conversation.usedFallbackManifests {
                HStack(spacing: 6) {
                    if conversation.isFromCache {
                        metaBadge(text: "来自缓存", systemImage: "clock")
                    }
                    if conversation.usedFallbackManifests {
                        metaBadge(text: "已结合目录结构分析", systemImage: "folder")
                    }
                }
            }
        }
    }

    private func metaBadge(text: String, systemImage: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .font(.system(size: 10, weight: .medium))
            Text(text)
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Color.octocatSurface, in: Capsule())
    }

    private var preparingContextCard: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text("正在整理仓库上下文...")
                .font(.system(size: 13.5))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(16)
        .background(
            Color.octocatSurface,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }

    private func userMessageBubble(_ message: RepoAIMessage) -> some View {
        HStack {
            Spacer(minLength: 40)
            Text(message.content)
                .font(.system(size: 14.5))
                .foregroundStyle(Color.primary)
                .lineSpacing(3.5)
                .textSelection(.enabled)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    Color.octocatAccentRed.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
        }
    }

    private func assistantMessageCard(_ message: RepoAIMessage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if message.isSummary {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.octocatAccentRed)
                    Text("项目速览")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.primary)
                    Spacer()
                }
            }

            if !message.reasoning.isEmpty {
                reasoningSection(for: message)
            }

            if !message.content.isEmpty {
                StreamingMarkdownView(markdown: message.content, isStreaming: message.isStreaming)
            } else if message.isStreaming && message.reasoning.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(conversation.isPreparingContext ? "正在整理仓库上下文..." : "正在生成...")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }

            if let errorMessage = message.errorMessage, !errorMessage.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.orange)
                        .padding(.top, 2)
                    Text(errorMessage)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("重试") {
                        aiStore.retryLastTurn(
                            for: repository,
                            primaryReadme: primaryReadmeMarkdown,
                            supplementaryDocument: supplementaryDocument
                        )
                    }
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.octocatAccentRed)
                    .buttonStyle(.plain)
                }
                .padding(10)
                .background(
                    Color.octocatProfileCanvas,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
            }

            if !message.isStreaming && !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HStack {
                    Button {
                        copyMessage(message)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: copiedMessageID == message.id ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 11, weight: .medium))
                            Text(copiedMessageID == message.id ? "已复制" : "复制")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(copiedMessageID == message.id ? Color.green : .secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("复制回答")

                    Spacer()
                }
                .padding(.top, 2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.octocatSurface,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }

    private func reasoningSection(for message: RepoAIMessage) -> some View {
        let isThinking = message.isStreaming && message.content.isEmpty
        let isExpanded = explicitReasoningExpanded[message.id] ?? isThinking

        return VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    explicitReasoningExpanded[message.id] = !isExpanded
                }
            } label: {
                HStack(spacing: 6) {
                    if isThinking {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "cpu")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    Text(isThinking ? "思考中..." : "思考过程")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Text(message.reasoning)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(
            Color.octocatProfileCanvas,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
    }

    // MARK: - Bottom Input Area

    private var bottomInputArea: some View {
        VStack(spacing: 6) {
            Divider()
                .opacity(0.4)

            if let supplementaryDocument,
               let label = supplementaryDocument.path ?? supplementaryDocument.name,
               !label.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 10.5))
                    Text("追问将参考当前打开的文档：\(label)")
                        .font(.system(size: 11))
                        .lineLimit(1)
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
            }

            HStack(alignment: .bottom, spacing: 10) {
                TextField("继续追问这个项目...", text: $inputText, axis: .vertical)
                    .font(.system(size: 14.5))
                    .lineLimit(1...4)
                    .focused($isInputFocused)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        Color.octocatProfileCanvas,
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                    )
                    .onSubmit {
                        if !conversation.isGenerating && !trimmedInput.isEmpty {
                            sendFollowUp()
                        }
                    }

                if conversation.isGenerating {
                    Button {
                        aiStore.stopGeneration(for: repository.id)
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(Color.octocatAccentRed, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("停止生成")
                } else {
                    Button {
                        sendFollowUp()
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(
                                trimmedInput.isEmpty ? Color.secondary.opacity(0.35) : Color.octocatAccentRed,
                                in: Circle()
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(trimmedInput.isEmpty)
                    .accessibilityLabel("发送追问")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .background(Color.octocatSurface)
    }

    // MARK: - Actions

    private func sendFollowUp() {
        let question = trimmedInput
        guard !question.isEmpty, !conversation.isGenerating else { return }
        inputText = ""
        aiStore.sendFollowUp(
            question,
            for: repository,
            primaryReadme: primaryReadmeMarkdown,
            supplementaryDocument: supplementaryDocument
        )
    }

    private func copyMessage(_ message: RepoAIMessage) {
        copyToPasteboard(message.content)
        withAnimation(.easeInOut(duration: 0.15)) {
            copiedMessageID = message.id
        }
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            if copiedMessageID == message.id {
                withAnimation(.easeInOut(duration: 0.15)) {
                    copiedMessageID = nil
                }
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

private struct StreamingMarkdownView: View {
    let markdown: String
    let isStreaming: Bool

    @State private var blocks: [MarkdownBlock] = []
    @State private var lastParsedText = ""
    @State private var lastParseAt = Date.distantPast
    @State private var parseTask: Task<Void, Never>?

    var body: some View {
        Group {
            if !blocks.isEmpty {
                MarkdownView(blocks: blocks)
            } else {
                Text(markdown)
                    .font(.system(size: 14))
                    .foregroundStyle(.primary)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear {
            scheduleParse(immediate: true)
        }
        .onChange(of: markdown) { _, _ in
            scheduleParse(immediate: !isStreaming)
        }
        .onChange(of: isStreaming) { _, streaming in
            if !streaming {
                scheduleParse(immediate: true)
            }
        }
        .onDisappear {
            parseTask?.cancel()
        }
    }

    private func scheduleParse(immediate: Bool) {
        let targetText = markdown
        guard targetText != lastParsedText else { return }
        if targetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parseTask?.cancel()
            blocks = []
            lastParsedText = targetText
            return
        }

        parseTask?.cancel()
        parseTask = Task {
            if !immediate {
                let elapsed = Date.now.timeIntervalSince(lastParseAt)
                if elapsed < 0.12 {
                    try? await Task.sleep(for: .seconds(0.12 - elapsed))
                }
            }
            guard !Task.isCancelled else { return }
            let parsed = await MarkdownParser.parse(targetText)
            guard !Task.isCancelled else { return }
            blocks = parsed
            lastParsedText = targetText
            lastParseAt = .now
        }
    }
}
