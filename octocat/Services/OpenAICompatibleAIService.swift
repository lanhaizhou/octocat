import Foundation

struct OpenAISSEParser: Sendable {
    private var buffer = Data()

    mutating func feed(_ data: Data) -> [String] {
        guard !data.isEmpty else { return [] }
        buffer.append(data)

        var payloads: [String] = []
        while let newlineIndex = buffer.firstIndex(of: 0x0A) {
            var lineData = buffer[buffer.startIndex..<newlineIndex]
            buffer.removeSubrange(buffer.startIndex...newlineIndex)
            if lineData.last == 0x0D {
                lineData = lineData.dropLast()
            }
            let line = String(decoding: lineData, as: UTF8.self)
            if let payload = Self.extractDataPayload(from: line) {
                payloads.append(payload)
            }
        }
        return payloads
    }

    mutating func finish() -> [String] {
        guard !buffer.isEmpty else { return [] }
        var lineData = buffer[...]
        buffer.removeAll(keepingCapacity: false)
        if lineData.last == 0x0D {
            lineData = lineData.dropLast()
        }
        let line = String(decoding: lineData, as: UTF8.self)
        guard let payload = Self.extractDataPayload(from: line) else { return [] }
        return [payload]
    }

    static func decodeDelta(from payload: String) -> Result<AIStreamDelta?, AIServiceError> {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "[DONE]" else {
            return .success(nil)
        }
        guard let data = trimmed.data(using: .utf8),
              let chunk = try? JSONDecoder().decode(StreamChunkResponse.self, from: data)
        else {
            return .failure(.decodingError)
        }

        if let error = chunk.error {
            return .failure(.httpError(statusCode: 0, message: error.message))
        }

        guard let choice = chunk.choices?.first else {
            return .success(AIStreamDelta(content: nil, reasoning: nil, finishReason: nil))
        }
        let reasoning = choice.delta?.reasoningContent ?? choice.delta?.reasoning
        return .success(
            AIStreamDelta(
                content: choice.delta?.content,
                reasoning: reasoning,
                finishReason: choice.finishReason
            )
        )
    }

    private static func extractDataPayload(from line: String) -> String? {
        guard line.hasPrefix("data:") else { return nil }
        var value = line.dropFirst(5)
        if value.first == " " {
            value = value.dropFirst()
        }
        return String(value)
    }

    private struct StreamChunkResponse: Decodable, Sendable {
        struct ErrorBody: Decodable, Sendable {
            let message: String?
        }

        struct Choice: Decodable, Sendable {
            struct Delta: Decodable, Sendable {
                let content: String?
                let reasoningContent: String?
                let reasoning: String?

                enum CodingKeys: String, CodingKey {
                    case content
                    case reasoningContent = "reasoning_content"
                    case reasoning
                }
            }

            let delta: Delta?
            let finishReason: String?

            enum CodingKeys: String, CodingKey {
                case delta
                case finishReason = "finish_reason"
            }
        }

        let choices: [Choice]?
        let error: ErrorBody?
    }
}

struct OpenAICompatibleAIService: Sendable {
    static let shared = OpenAICompatibleAIService()

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func streamChat(
        configuration: AIConfiguration,
        messages: [AIChatMessagePayload],
        maxTokens: Int? = nil
    ) -> AsyncThrowingStream<AIStreamDelta, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard configuration.isValid else {
                        throw configuration.chatCompletionsURL == nil
                            ? AIServiceError.invalidBaseURL
                            : AIServiceError.notConfigured
                    }
                    guard let url = configuration.chatCompletionsURL else {
                        throw AIServiceError.invalidBaseURL
                    }

                    let request = try Self.makeRequest(
                        url: url,
                        configuration: configuration,
                        messages: messages,
                        stream: true,
                        maxTokens: maxTokens,
                        timeout: 60
                    )

                    let (bytes, response) = try await session.bytes(for: request)
                    guard let httpResponse = response as? HTTPURLResponse else {
                        throw AIServiceError.networkError("无效的服务器响应")
                    }

                    guard (200..<300).contains(httpResponse.statusCode) else {
                        let errorData = try await Self.readPrefix(from: bytes, limit: 8_192)
                        throw Self.mapHTTPError(statusCode: httpResponse.statusCode, data: errorData)
                    }

                    let contentType = httpResponse.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
                    if contentType.contains("application/json") {
                        let data = try await Self.readAll(from: bytes, limit: 512_000)
                        let delta = try Self.decodeNonStreamingDelta(from: data)
                        continuation.yield(delta)
                        continuation.finish()
                        return
                    }

                    var parser = OpenAISSEParser()
                    var lineBuffer = Data()
                    var sawDone = false

                    for try await byte in bytes {
                        try Task.checkCancellation()
                        lineBuffer.append(byte)
                        if byte == 0x0A {
                            let payloads = parser.feed(lineBuffer)
                            lineBuffer.removeAll(keepingCapacity: true)
                            if try Self.emitPayloads(payloads, to: continuation) {
                                sawDone = true
                                break
                            }
                        }
                    }

                    if !sawDone {
                        if !lineBuffer.isEmpty {
                            let payloads = parser.feed(lineBuffer)
                            sawDone = try Self.emitPayloads(payloads, to: continuation)
                        }
                        if !sawDone {
                            let remaining = parser.finish()
                            _ = try Self.emitPayloads(remaining, to: continuation)
                        }
                    }

                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch let error as URLError where error.code == .cancelled {
                    continuation.finish()
                } catch let error as AIServiceError {
                    continuation.finish(throwing: error)
                } catch {
                    continuation.finish(throwing: AIServiceError.networkError(error.localizedDescription))
                }
            }

            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }

    func completeChat(
        configuration: AIConfiguration,
        messages: [AIChatMessagePayload],
        maxTokens: Int? = 256,
        timeout: TimeInterval = 25
    ) async throws -> String {
        guard configuration.isValid else {
            throw configuration.chatCompletionsURL == nil
                ? AIServiceError.invalidBaseURL
                : AIServiceError.notConfigured
        }
        guard let url = configuration.chatCompletionsURL else {
            throw AIServiceError.invalidBaseURL
        }

        let request = try Self.makeRequest(
            url: url,
            configuration: configuration,
            messages: messages,
            stream: false,
            maxTokens: maxTokens,
            timeout: timeout
        )

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw AIServiceError.networkError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw AIServiceError.networkError("无效的服务器响应")
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            throw Self.mapHTTPError(statusCode: httpResponse.statusCode, data: data)
        }

        let contentType = httpResponse.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        if contentType.contains("text/event-stream") {
            var parser = OpenAISSEParser()
            let payloads = parser.feed(data) + parser.finish()
            var content = ""
            for payload in payloads {
                switch OpenAISSEParser.decodeDelta(from: payload) {
                case .success(let delta):
                    if let chunk = delta?.content {
                        content += chunk
                    }
                case .failure(let error):
                    throw error
                }
            }
            return content
        }

        let delta = try Self.decodeNonStreamingDelta(from: data)
        return delta.content ?? ""
    }

    func testConnection(configuration: AIConfiguration) async throws {
        guard configuration.chatCompletionsURL != nil else {
            throw AIServiceError.invalidBaseURL
        }
        guard configuration.isValid, let url = configuration.chatCompletionsURL else {
            throw AIServiceError.notConfigured
        }

        let request = try Self.makeRequest(
            url: url,
            configuration: configuration,
            messages: [AIChatMessagePayload(role: "user", content: "Reply with OK.")],
            stream: false,
            maxTokens: 16,
            timeout: 20
        )

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw AIServiceError.networkError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw AIServiceError.networkError("无效的服务器响应")
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            throw Self.mapHTTPError(statusCode: httpResponse.statusCode, data: data)
        }

        let contentType = httpResponse.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        if contentType.contains("text/event-stream") {
            var parser = OpenAISSEParser()
            let payloads = parser.feed(data) + parser.finish()
            var sawValidEvent = false
            for payload in payloads {
                switch OpenAISSEParser.decodeDelta(from: payload) {
                case .success(let delta):
                    if delta != nil || payload.trimmingCharacters(in: .whitespacesAndNewlines) == "[DONE]" {
                        sawValidEvent = true
                    }
                case .failure(let error):
                    throw error
                }
            }
            guard sawValidEvent else { throw AIServiceError.decodingError }
            return
        }

        _ = try Self.decodeNonStreamingDelta(from: data)
    }

    // MARK: - Private Helpers

    private static func emitPayloads(
        _ payloads: [String],
        to continuation: AsyncThrowingStream<AIStreamDelta, Error>.Continuation
    ) throws -> Bool {
        for payload in payloads {
            let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed == "[DONE]" {
                return true
            }
            switch OpenAISSEParser.decodeDelta(from: payload) {
            case .success(let delta):
                if let delta {
                    let hasContent = delta.content?.isEmpty == false
                    let hasReasoning = delta.reasoning?.isEmpty == false
                    let hasFinish = delta.finishReason?.isEmpty == false
                    if hasContent || hasReasoning || hasFinish {
                        continuation.yield(delta)
                    }
                }
            case .failure(let error):
                throw error
            }
        }
        return false
    }

    private static func makeRequest(
        url: URL,
        configuration: AIConfiguration,
        messages: [AIChatMessagePayload],
        stream: Bool,
        maxTokens: Int?,
        timeout: TimeInterval
    ) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(stream ? "text/event-stream" : "application/json", forHTTPHeaderField: "Accept")
        request.setValue("Octocat-iOS/1.0", forHTTPHeaderField: "User-Agent")

        let apiKey = configuration.trimmedAPIKey
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let body = ChatCompletionRequest(
            model: configuration.trimmedModel,
            messages: messages,
            stream: stream,
            maxTokens: maxTokens
        )
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    private static func readPrefix(from bytes: URLSession.AsyncBytes, limit: Int) async throws -> Data {
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count >= limit { break }
        }
        return data
    }

    private static func readAll(from bytes: URLSession.AsyncBytes, limit: Int) async throws -> Data {
        var data = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            data.append(byte)
            if data.count >= limit { break }
        }
        return data
    }

    private static func mapHTTPError(statusCode: Int, data: Data) -> AIServiceError {
        let message = parseErrorMessage(from: data)
        switch statusCode {
        case 401:
            return .unauthorized
        case 429:
            return .rateLimited
        default:
            return .httpError(statusCode: statusCode, message: message)
        }
    }

    private static func parseErrorMessage(from data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        if let decoded = try? JSONDecoder().decode(ErrorEnvelope.self, from: data) {
            if let message = decoded.error?.message?.trimmingCharacters(in: .whitespacesAndNewlines),
               !message.isEmpty {
                return message
            }
            if let message = decoded.message?.trimmingCharacters(in: .whitespacesAndNewlines),
               !message.isEmpty {
                return message
            }
        }
        let raw = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        return String(raw.prefix(240))
    }

    private static func decodeNonStreamingDelta(from data: Data) throws -> AIStreamDelta {
        guard let response = try? JSONDecoder().decode(NonStreamingResponse.self, from: data) else {
            throw AIServiceError.decodingError
        }
        if let error = response.error {
            throw AIServiceError.httpError(statusCode: 0, message: error.message)
        }
        guard let choice = response.choices?.first, let message = choice.message else {
            throw AIServiceError.emptyResponse
        }
        let reasoning = message.reasoningContent ?? message.reasoning
        if (message.content?.isEmpty ?? true) && (reasoning?.isEmpty ?? true) {
            throw AIServiceError.emptyResponse
        }
        return AIStreamDelta(
            content: message.content,
            reasoning: reasoning,
            finishReason: choice.finishReason
        )
    }

    private struct ChatCompletionRequest: Encodable, Sendable {
        let model: String
        let messages: [AIChatMessagePayload]
        let stream: Bool
        let maxTokens: Int?

        enum CodingKeys: String, CodingKey {
            case model
            case messages
            case stream
            case maxTokens = "max_tokens"
        }
    }

    private struct ErrorEnvelope: Decodable, Sendable {
        struct ErrorBody: Decodable, Sendable {
            let message: String?
        }

        let error: ErrorBody?
        let message: String?
    }

    private struct NonStreamingResponse: Decodable, Sendable {
        struct ErrorBody: Decodable, Sendable {
            let message: String?
        }

        struct Choice: Decodable, Sendable {
            struct Message: Decodable, Sendable {
                let content: String?
                let reasoningContent: String?
                let reasoning: String?

                enum CodingKeys: String, CodingKey {
                    case content
                    case reasoningContent = "reasoning_content"
                    case reasoning
                }
            }

            let message: Message?
            let finishReason: String?

            enum CodingKeys: String, CodingKey {
                case message
                case finishReason = "finish_reason"
            }
        }

        let choices: [Choice]?
        let error: ErrorBody?
    }
}
