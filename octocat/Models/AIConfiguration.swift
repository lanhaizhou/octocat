import CryptoKit
import Foundation

enum AIProviderPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case openai
    case deepseek
    case qwen
    case gemini
    case openrouter
    case ollama
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openai: return "OpenAI"
        case .deepseek: return "DeepSeek"
        case .qwen: return "通义千问"
        case .gemini: return "Gemini"
        case .openrouter: return "OpenRouter"
        case .ollama: return "Ollama（本地）"
        case .custom: return "自定义"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .openai: return "https://api.openai.com/v1"
        case .deepseek: return "https://api.deepseek.com/v1"
        case .qwen: return "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .openrouter: return "https://openrouter.ai/api/v1"
        case .ollama: return "http://localhost:11434/v1"
        case .custom: return ""
        }
    }

    var defaultModel: String {
        switch self {
        case .openai: return "gpt-4.1-mini"
        case .deepseek: return "deepseek-chat"
        case .qwen: return "qwen-plus"
        case .gemini: return "gemini-2.5-flash"
        case .openrouter: return "openai/gpt-4.1-mini"
        case .ollama: return "qwen2.5:7b"
        case .custom: return ""
        }
    }

    var allowsEmptyAPIKey: Bool {
        self == .ollama
    }

    static func infer(from baseURL: String) -> AIProviderPreset {
        let lower = baseURL.lowercased()
        if lower.contains("api.openai.com") { return .openai }
        if lower.contains("api.deepseek.com") { return .deepseek }
        if lower.contains("dashscope.aliyuncs.com") { return .qwen }
        if lower.contains("generativelanguage.googleapis.com") { return .gemini }
        if lower.contains("openrouter.ai") { return .openrouter }
        if lower.contains("11434") || lower.contains("localhost") || lower.contains("127.0.0.1") { return .ollama }
        return .custom
    }
}

enum AIConfigurationSource: String, Sendable, Equatable {
    case saved
    case environment
}

struct AIConfiguration: Equatable, Sendable {
    static let defaultSystemPrompt = """
    你是一位资深的开源项目分析师。请严格依据用户提供的仓库元信息、README、目录结构、清单文件与源码内容进行回答；未提及或未读到的信息直接说明未知，不要编造安装命令、参数、性能数据或未出现的特性。

    排版与风格要求：
    - 严禁在标题、列表项或正文中使用任何 Emoji、颜文字、勾选符号、警告符号或其他装饰性小图标。
    - 严禁使用 Markdown 任务复选框（不要输出 `- [x]` 或 `- [ ]`），统一使用普通无序列表（`- `）或有序列表（`1. `）。
    - 合理使用 Markdown 标题层级、加粗关键词、行内代码与代码块组织内容；每段保持简短、重点前置、留白清晰，便于移动端快速阅读。

    在生成首次「AI 速览」时，请使用简洁清晰的中文 Markdown 输出，并严格包含以下四个二级标题（保持纯文字标题，不要添加任何图标或多余符号）：
    ## 一句话定位
    ## 核心功能与亮点
    （用 3～5 条精炼要点概括，每条先加粗核心词再简述说明）
    ## 技术栈与适用场景
    ## 上手方式与注意事项

    在回答后续追问时，请结合上述仓库上下文、已提供的源码文件与已有对话，直接、简洁、准确地解答，无需重复上述四段模板。若依据源码解释实现细节，请明确指出对应的文件路径及关键类型或函数名。
    """

    let preset: AIProviderPreset
    let baseURL: String
    let apiKey: String
    let model: String
    let systemPrompt: String
    let source: AIConfigurationSource

    var trimmedBaseURL: String {
        baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedAPIKey: String {
        apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedModel: String {
        model.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var effectiveSystemPrompt: String {
        let trimmed = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? Self.defaultSystemPrompt : trimmed
    }

    var promptDigest: String {
        SHA256.hash(data: Data(effectiveSystemPrompt.utf8))
            .prefix(6)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    var chatCompletionsURL: URL? {
        var cleaned = trimmedBaseURL
        while cleaned.hasSuffix("/") {
            cleaned.removeLast()
        }
        guard !cleaned.isEmpty,
              let parsed = URL(string: cleaned),
              var components = URLComponents(url: parsed, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty
        else {
            return nil
        }

        if components.path.lowercased().hasSuffix("/chat/completions") {
            return components.url
        }

        var path = components.path
        while path.hasSuffix("/") {
            path.removeLast()
        }
        components.path = path + "/chat/completions"
        return components.url
    }

    var allowsEmptyAPIKey: Bool {
        if preset.allowsEmptyAPIKey { return true }
        guard let host = chatCompletionsURL?.host?.lowercased() else { return false }
        return host == "localhost"
            || host == "127.0.0.1"
            || host == "::1"
            || host == "[::1]"
            || host.hasSuffix(".local")
    }

    var isValid: Bool {
        chatCompletionsURL != nil
            && !trimmedModel.isEmpty
            && (!trimmedAPIKey.isEmpty || allowsEmptyAPIKey)
    }
}

struct AIChatMessagePayload: Codable, Equatable, Sendable {
    let role: String
    let content: String
}

struct AIStreamDelta: Equatable, Sendable {
    let content: String?
    let reasoning: String?
    let finishReason: String?
}

enum AIServiceError: LocalizedError, Equatable, Sendable {
    case notConfigured
    case invalidBaseURL
    case unauthorized
    case rateLimited
    case httpError(statusCode: Int, message: String?)
    case decodingError
    case emptyResponse
    case networkError(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "尚未完整配置 AI 模型，请检查 Base URL、API Key 和 Model。"
        case .invalidBaseURL:
            return "Base URL 无效，请填写以 http:// 或 https:// 开头的接口地址。"
        case .unauthorized:
            return "API Key 无效或无权访问（401），请在 AI 设置中检查。"
        case .rateLimited:
            return "请求过于频繁或额度不足（429），请稍后重试。"
        case .httpError(let statusCode, let message):
            let trimmed = message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if statusCode > 0 {
                return trimmed.isEmpty
                    ? "AI 服务请求失败（HTTP \(statusCode)），请稍后重试。"
                    : "AI 服务错误（HTTP \(statusCode)）：\(trimmed)"
            }
            return trimmed.isEmpty ? "AI 服务返回了未知错误。" : "AI 服务错误：\(trimmed)"
        case .decodingError:
            return "AI 响应解析失败，请确认接口兼容 OpenAI Chat Completions 格式。"
        case .emptyResponse:
            return "AI 服务未返回有效内容，请重试。"
        case .networkError(let message):
            return "网络连接失败：\(message)"
        }
    }
}
