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
            .background(Color.octocatSurface)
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
            Label("尚未配置 AI 模型", systemImage: "slider.horizontal.3")
        } description: {
            Text("配置任意 OpenAI 兼容接口后，即可生成项目速览并继续追问。")
        } actions: {
            Button("前往配置") {
                isShowingSettings = true
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.octocatAccentRed)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Main Reading & Chat Flow

    private var chatView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if conversation.isPreparingContext && conversation.messages.isEmpty {
                        AISummarySkeletonView(statusText: conversation.statusMessage ?? "正在分析仓库...")
                    }

                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(conversation.messages.enumerated(), id: \.element.id) { index, message in
                            if message.role == .user {
                                VStack(alignment: .leading, spacing: 16) {
                                    if index > 0 {
                                        Divider()
                                            .opacity(0.3)
                                            .padding(.top, 8)
                                    }
                                    userMessageBubble(message)
                                }
                            } else {
                                assistantMessageSection(message)
                            }
                        }
                    }

                    Color.clear
                        .frame(height: 1)
                        .id("ai-chat-bottom")
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 20)
            }
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            #endif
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

    private func userMessageBubble(_ message: RepoAIMessage) -> some View {
        HStack {
            Spacer(minLength: 48)
            Text(message.content)
                .font(.system(size: 15))
                .foregroundStyle(Color.primary)
                .lineSpacing(4)
                .textSelection(.enabled)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    Color.octocatProfileCanvas,
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )
        }
    }

    private func assistantMessageSection(_ message: RepoAIMessage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !message.reasoning.isEmpty {
                reasoningSection(for: message)
            }

            if !message.content.isEmpty {
                StreamingMarkdownView(markdown: message.content, isStreaming: message.isStreaming)
            } else if message.isStreaming && message.reasoning.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.mini)
                    Text(conversation.statusMessage ?? (conversation.isPreparingContext ? "正在分析仓库..." : "正在生成..."))
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }

            if let errorMessage = message.errorMessage, !errorMessage.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    Text(errorMessage)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("重试") {
                        aiStore.retryLastTurn(
                            for: repository,
                            primaryReadme: primaryReadmeMarkdown,
                            supplementaryDocument: supplementaryDocument
                        )
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.octocatAccentRed)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    Color.octocatProfileCanvas,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
            }

            if !message.isStreaming && !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                assistantFooter(message)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func assistantFooter(_ message: RepoAIMessage) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if !message.referencedFiles.isEmpty {
                let fileNames = message.referencedFiles.map {
                    $0.split(separator: "/").last.map(String.init) ?? $0
                }
                Text("参考源码：\(fileNames.joined(separator: "、"))")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .help(message.referencedFiles.joined(separator: "\n"))
                    .accessibilityLabel("参考源码：\(message.referencedFiles.joined(separator: "、"))")
            }

            Spacer(minLength: 8)

            Button(copiedMessageID == message.id ? "已复制" : "复制") {
                copyMessage(message)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(copiedMessageID == message.id ? Color.primary : .secondary)
            .buttonStyle(.plain)
            .accessibilityLabel(copiedMessageID == message.id ? "已复制回答" : "复制回答")
        }
        .padding(.top, 6)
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
                HStack(spacing: 5) {
                    Text(isThinking ? "思考中..." : "思考过程")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Text(message.reasoning)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(Color.primary.opacity(0.12))
                            .frame(width: 2)
                    }
            }
        }
    }

    // MARK: - Bottom Input Area

    private var bottomInputArea: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
                .opacity(0.25)

            VStack(alignment: .leading, spacing: 6) {
                if let supplementaryDocument,
                   let label = supplementaryDocument.path ?? supplementaryDocument.name,
                   !label.isEmpty {
                    Text("参考当前文档：\(label)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .padding(.horizontal, 4)
                }

                HStack(alignment: .bottom, spacing: 8) {
                    TextField("追问实现细节、架构或用法...", text: $inputText, axis: .vertical)
                        .font(.system(size: 15))
                        .lineLimit(1...4)
                        .focused($isInputFocused)
                        .padding(.leading, 10)
                        .padding(.vertical, 6)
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
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                                .background(Color.octocatAccentRed, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("停止生成")
                    } else {
                        Button {
                            sendFollowUp()
                        } label: {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                                .background(
                                    trimmedInput.isEmpty ? Color.secondary.opacity(0.28) : Color.octocatAccentRed,
                                    in: Circle()
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(trimmedInput.isEmpty)
                        .accessibilityLabel("发送追问")
                    }
                }
                .padding(6)
                .background(
                    Color.octocatProfileCanvas,
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                )
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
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

private struct AISummarySkeletonView: View {
    let statusText: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isAnimating = false

    private var shimmerColor: Color {
        Color.primary.opacity(isAnimating ? 0.05 : 0.10)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(statusText)
                .font(.system(size: 13.5))
                .foregroundStyle(.secondary)

            skeletonGroup(titleWidth: 96, lineWidths: [1.0, 0.72])
            skeletonGroup(titleWidth: 124, lineWidths: [0.95, 0.88, 0.64])
            skeletonGroup(titleWidth: 112, lineWidths: [0.9, 0.58])
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                isAnimating = true
            }
        }
    }

    private func skeletonGroup(titleWidth: CGFloat, lineWidths: [CGFloat]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(shimmerColor)
                .frame(width: titleWidth, height: 15)

            ForEach(lineWidths.indices, id: \.self) { index in
                GeometryReader { proxy in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(shimmerColor)
                        .frame(width: proxy.size.width * lineWidths[index], height: 12)
                }
                .frame(height: 12)
            }
        }
    }
}

private struct StreamingMarkdownView: View {
    let markdown: String
    let isStreaming: Bool

    @State private var blocks: [MarkdownBlock] = []
    @State private var lastParsedText = ""
    @State private var lastParseAt = Date.distantPast
    @State private var parseTask: Task<Void, Never>?

    private var sanitizedMarkdown: String {
        RepoContextBuilder.stripDecorativeEmoji(markdown)
    }

    var body: some View {
        Group {
            if !blocks.isEmpty {
                MarkdownView(blocks: blocks, style: .editorial)
            } else {
                Text(sanitizedMarkdown)
                    .font(.system(size: 15))
                    .foregroundStyle(.primary)
                    .lineSpacing(5.5)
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
        let targetText = sanitizedMarkdown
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
