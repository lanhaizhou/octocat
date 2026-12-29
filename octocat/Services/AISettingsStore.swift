import Foundation
import Observation

@Observable
final class AISettingsStore {
    static let shared = AISettingsStore()

    private static let storageKey = "octocat.ai.settings.v1"

    private struct StoredSettings: Codable {
        let preset: AIProviderPreset
        let baseURL: String
        let model: String
        let customSystemPrompt: String
    }

    private let credentialStorage: any AICredentialStorage
    private let defaults: UserDefaults
    private let environmentProvider: (String) -> String?

    private(set) var savedPreset: AIProviderPreset = .openai
    private(set) var savedBaseURL: String = ""
    private(set) var savedModel: String = ""
    private(set) var savedCustomSystemPrompt: String = ""
    private(set) var hasSavedAPIKey: Bool = false
    private(set) var hasSavedConfiguration: Bool = false
    private(set) var configurationRevision = UUID()

    init(
        credentialStorage: any AICredentialStorage = KeychainAICredentialStorage(),
        defaults: UserDefaults = .standard,
        environmentProvider: @escaping (String) -> String? = { key in
            AppEnvironment.value(for: key) ?? ProcessInfo.processInfo.environment[key]
        }
    ) {
        self.credentialStorage = credentialStorage
        self.defaults = defaults
        self.environmentProvider = environmentProvider

        loadSavedSettings()
    }

    // MARK: - Computed Configuration

    var activeConfiguration: AIConfiguration? {
        if hasSavedConfiguration {
            let config = AIConfiguration(
                preset: savedPreset,
                baseURL: savedBaseURL,
                apiKey: credentialStorage.loadAPIKey() ?? "",
                model: savedModel,
                systemPrompt: savedCustomSystemPrompt,
                source: .saved
            )
            return config.isValid ? config : nil
        }

        let envBaseURL = environmentProvider("AI_API_BASE_URL")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let envModel = environmentProvider("AI_MODEL")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let envAPIKey = environmentProvider("AI_API_KEY")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !envBaseURL.isEmpty, !envModel.isEmpty else {
            return nil
        }

        let config = AIConfiguration(
            preset: AIProviderPreset.infer(from: envBaseURL),
            baseURL: envBaseURL,
            apiKey: envAPIKey,
            model: envModel,
            systemPrompt: savedCustomSystemPrompt,
            source: .environment
        )
        return config.isValid ? config : nil
    }

    var isConfigured: Bool {
        activeConfiguration != nil
    }

    var isUsingEnvironmentFallback: Bool {
        activeConfiguration?.source == .environment
    }

    var currentAPIKeyForEditing: String {
        credentialStorage.loadAPIKey() ?? ""
    }

    func buildDraftConfiguration(
        preset: AIProviderPreset,
        baseURL: String,
        model: String,
        apiKey: String,
        customSystemPrompt: String
    ) -> AIConfiguration {
        AIConfiguration(
            preset: preset,
            baseURL: baseURL,
            apiKey: apiKey,
            model: model,
            systemPrompt: customSystemPrompt,
            source: .saved
        )
    }

    // MARK: - Mutations

    func save(
        preset: AIProviderPreset,
        baseURL: String,
        model: String,
        apiKey: String,
        customSystemPrompt: String
    ) throws {
        let draft = buildDraftConfiguration(
            preset: preset,
            baseURL: baseURL,
            model: model,
            apiKey: apiKey,
            customSystemPrompt: customSystemPrompt
        )

        guard draft.chatCompletionsURL != nil else {
            throw AIServiceError.invalidBaseURL
        }
        guard draft.isValid else {
            throw AIServiceError.notConfigured
        }

        let trimmedKey = draft.trimmedAPIKey
        if trimmedKey.isEmpty {
            try credentialStorage.deleteAPIKey()
        } else {
            try credentialStorage.saveAPIKey(trimmedKey)
        }

        let stored = StoredSettings(
            preset: preset,
            baseURL: draft.trimmedBaseURL,
            model: draft.trimmedModel,
            customSystemPrompt: customSystemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        if let data = try? JSONEncoder().encode(stored) {
            defaults.set(data, forKey: Self.storageKey)
        }

        savedPreset = stored.preset
        savedBaseURL = stored.baseURL
        savedModel = stored.model
        savedCustomSystemPrompt = stored.customSystemPrompt
        hasSavedAPIKey = !trimmedKey.isEmpty
        hasSavedConfiguration = true
        configurationRevision = UUID()
    }

    func clearSavedConfiguration() throws {
        try credentialStorage.deleteAPIKey()
        defaults.removeObject(forKey: Self.storageKey)

        savedPreset = .openai
        savedBaseURL = ""
        savedModel = ""
        savedCustomSystemPrompt = ""
        hasSavedAPIKey = false
        hasSavedConfiguration = false
        configurationRevision = UUID()
    }

    // MARK: - Private

    private func loadSavedSettings() {
        hasSavedAPIKey = credentialStorage.loadAPIKey() != nil
        guard let data = defaults.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode(StoredSettings.self, from: data)
        else {
            return
        }
        savedPreset = decoded.preset
        savedBaseURL = decoded.baseURL
        savedModel = decoded.model
        savedCustomSystemPrompt = decoded.customSystemPrompt
        hasSavedConfiguration = true
    }
}
