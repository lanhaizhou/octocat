import SwiftUI

struct AISettingsSheet: View {
    var onSaved: (() -> Void)? = nil

    @Environment(AISettingsStore.self) private var settingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var selectedPreset: AIProviderPreset = .openai
    @State private var baseURL = ""
    @State private var apiKey = ""
    @State private var model = ""
    @State private var customSystemPrompt = ""
    @State private var isAPIKeyVisible = false
    @State private var isPromptExpanded = false
    @State private var didLoadInitial = false
    @State private var testStatus: TestStatus = .idle
    @State private var saveErrorMessage: String?
    @State private var isShowingClearAlert = false

    private enum TestStatus: Equatable {
        case idle
        case testing
        case success
        case failure(String)
    }

    private var draftConfiguration: AIConfiguration {
        settingsStore.buildDraftConfiguration(
            preset: selectedPreset,
            baseURL: baseURL,
            model: model,
            apiKey: apiKey,
            customSystemPrompt: customSystemPrompt
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if settingsStore.isUsingEnvironmentFallback && !settingsStore.hasSavedConfiguration {
                        envFallbackBanner
                    }

                    presetCard

                    connectionCard

                    promptCard

                    actionSection

                    privacyFooter
                }
                .padding(16)
            }
            .background(Color.octocatProfileCanvas)
            .navigationTitle("AI 模型设置")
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
            }
            .alert("清除已保存配置", isPresented: $isShowingClearAlert) {
                Button("清除", role: .destructive) {
                    clearConfiguration()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将移除本机 Keychain 中的 API Key 与自定义模型配置。若 .env 中存在开发配置，将自动回退使用。")
            }
            .onAppear {
                loadInitialValuesIfNeeded()
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 560)
        #endif
    }

    // MARK: - Sections

    private var envFallbackBanner: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(Color.octocatAccentRed)
                .padding(.top, 1)
            Text("当前正在使用 .env 中的开发配置，点击保存后将改用此处的配置。")
                .font(.system(size: 12.5))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            Color.octocatAccentRed.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
    }

    private var presetCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("服务商模板")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.primary)

            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(AIProviderPreset.allCases) { preset in
                    let isSelected = selectedPreset == preset
                    Button {
                        applyPreset(preset)
                    } label: {
                        Text(preset.title)
                            .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? .white : Color.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                isSelected ? Color.octocatAccentRed : Color.octocatProfileCanvas,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.octocatSurface,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("接口配置（OpenAI 兼容）")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.primary)

            fieldGroup(title: "Base URL") {
                TextField("https://api.openai.com/v1", text: $baseURL)
                    .font(.system(size: 13.5))
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .autocorrectionDisabled()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        Color.octocatProfileCanvas,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .onChange(of: baseURL) { _, _ in
                        clearTransientFeedback()
                    }
            }

            fieldGroup(title: "API Key") {
                HStack(spacing: 8) {
                    Group {
                        if isAPIKeyVisible {
                            TextField(apiKeyPlaceholder, text: $apiKey)
                        } else {
                            SecureField(apiKeyPlaceholder, text: $apiKey)
                        }
                    }
                    .font(.system(size: 13.5))
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                    .onChange(of: apiKey) { _, _ in
                        clearTransientFeedback()
                    }

                    Button {
                        isAPIKeyVisible.toggle()
                    } label: {
                        Image(systemName: isAPIKeyVisible ? "eye.slash" : "eye")
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isAPIKeyVisible ? "隐藏 API Key" : "显示 API Key")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    Color.octocatProfileCanvas,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
            }

            fieldGroup(title: "Model") {
                TextField("例如 deepseek-chat / gpt-4.1-mini", text: $model)
                    .font(.system(size: 13.5))
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        Color.octocatProfileCanvas,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .onChange(of: model) { _, _ in
                        clearTransientFeedback()
                    }
            }

            if let endpoint = draftConfiguration.chatCompletionsURL {
                Text("请求地址：\(endpoint.absoluteString)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.octocatSurface,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }

    private var promptCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            DisclosureGroup(isExpanded: $isPromptExpanded) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("留空时使用内置中文四段式模板（一句话定位 / 核心功能与亮点 / 技术栈与适用场景 / 上手方式与注意事项）。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineSpacing(2.5)
                        .fixedSize(horizontal: false, vertical: true)

                    TextEditor(text: $customSystemPrompt)
                        .font(.system(size: 13))
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 120)
                        .padding(8)
                        .background(
                            Color.octocatProfileCanvas,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )

                    HStack(spacing: 16) {
                        Button("填入默认模板") {
                            customSystemPrompt = AIConfiguration.defaultSystemPrompt
                        }
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.primary)
                        .buttonStyle(.plain)

                        Button("恢复默认") {
                            customSystemPrompt = ""
                        }
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.octocatAccentRed)
                        .buttonStyle(.plain)

                        Spacer()
                    }
                }
                .padding(.top, 12)
            } label: {
                HStack(spacing: 8) {
                    Text("自定义系统提示词（高级）")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.primary)
                    Spacer()
                    if !customSystemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("已自定义")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.octocatAccentRed)
                    }
                }
            }
            .tint(Color.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.octocatSurface,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }

    private var actionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if case .success = testStatus {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("连接成功，接口可正常响应。")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 4)
            } else if case .failure(let message) = testStatus {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .padding(.top, 1)
                    Text(message)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 4)
            }

            if let saveErrorMessage {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .padding(.top, 1)
                    Text(saveErrorMessage)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 4)
            }

            Button {
                runConnectionTest()
            } label: {
                HStack(spacing: 8) {
                    if case .testing = testStatus {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(testStatus == .testing ? "正在测试连接..." : "测试连接")
                        .font(.system(size: 14.5, weight: .semibold))
                }
                .foregroundStyle(Color.primary)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(
                    Color.octocatSurface,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .disabled(testStatus == .testing || !draftConfiguration.isValid)
            .opacity(draftConfiguration.isValid ? 1 : 0.55)

            Button {
                saveConfiguration()
            } label: {
                Text("保存配置")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(
                        draftConfiguration.isValid ? Color.octocatAccentRed : Color.secondary.opacity(0.35),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .disabled(!draftConfiguration.isValid)

            if settingsStore.hasSavedConfiguration {
                Button {
                    isShowingClearAlert = true
                } label: {
                    Text("清除已保存配置")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Color.octocatAccentRed)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var privacyFooter: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lock.shield")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .padding(.top, 1)

            Text("API Key 仅加密保存在本机系统 Keychain 中；分析请求会从客户端直连你配置的接口地址，不经过任何第三方中转服务器。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
    }

    // MARK: - Helpers

    private var apiKeyPlaceholder: String {
        draftConfiguration.allowsEmptyAPIKey ? "本地模型可留空" : "输入 API Key（加密存于 Keychain）"
    }

    private func fieldGroup<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func loadInitialValuesIfNeeded() {
        guard !didLoadInitial else { return }
        didLoadInitial = true

        if settingsStore.hasSavedConfiguration {
            selectedPreset = settingsStore.savedPreset
            baseURL = settingsStore.savedBaseURL
            model = settingsStore.savedModel
            apiKey = settingsStore.currentAPIKeyForEditing
            customSystemPrompt = settingsStore.savedCustomSystemPrompt
        } else if let envConfig = settingsStore.activeConfiguration {
            selectedPreset = envConfig.preset
            baseURL = envConfig.baseURL
            model = envConfig.model
            apiKey = envConfig.apiKey
            customSystemPrompt = settingsStore.savedCustomSystemPrompt
        } else {
            selectedPreset = .openai
            baseURL = AIProviderPreset.openai.defaultBaseURL
            model = AIProviderPreset.openai.defaultModel
            apiKey = ""
            customSystemPrompt = ""
        }
    }

    private func applyPreset(_ preset: AIProviderPreset) {
        selectedPreset = preset
        if preset != .custom {
            baseURL = preset.defaultBaseURL
            model = preset.defaultModel
        }
        clearTransientFeedback()
    }

    private func clearTransientFeedback() {
        if testStatus != .idle {
            testStatus = .idle
        }
        saveErrorMessage = nil
    }

    private func runConnectionTest() {
        let draft = draftConfiguration
        testStatus = .testing
        saveErrorMessage = nil

        Task {
            do {
                try await OpenAICompatibleAIService.shared.testConnection(configuration: draft)
                testStatus = .success
            } catch is CancellationError {
                testStatus = .idle
            } catch {
                testStatus = .failure(error.localizedDescription)
            }
        }
    }

    private func saveConfiguration() {
        saveErrorMessage = nil
        do {
            try settingsStore.save(
                preset: selectedPreset,
                baseURL: baseURL,
                model: model,
                apiKey: apiKey,
                customSystemPrompt: customSystemPrompt
            )
            onSaved?()
            dismiss()
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private func clearConfiguration() {
        saveErrorMessage = nil
        do {
            try settingsStore.clearSavedConfiguration()
            selectedPreset = .openai
            baseURL = AIProviderPreset.openai.defaultBaseURL
            model = AIProviderPreset.openai.defaultModel
            apiKey = ""
            customSystemPrompt = ""
            testStatus = .idle
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }
}
