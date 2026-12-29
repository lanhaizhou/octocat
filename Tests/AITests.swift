import Foundation
import Testing
@testable import OctocatCore

private struct AIStubResponse {
    var status = 200
    var headers: [String: String] = ["Content-Type": "application/json"]
    var chunks: [Data] = []
    var hangAfterFirstChunk = false

    init(status: Int = 200, body: String = "", headers: [String: String] = ["Content-Type": "application/json"]) {
        self.status = status
        self.headers = headers
        self.chunks = body.isEmpty ? [] : [Data(body.utf8)]
        self.hangAfterFirstChunk = false
    }

    init(
        status: Int = 200,
        chunks: [Data],
        headers: [String: String] = ["Content-Type": "text/event-stream"],
        hangAfterFirstChunk: Bool = false
    ) {
        self.status = status
        self.headers = headers
        self.chunks = chunks
        self.hangAfterFirstChunk = hangAfterFirstChunk
    }
}

private final class AIStubProtocol: URLProtocol, @unchecked Sendable {
    @MainActor static var respond: (URLRequest, String) async throws -> AIStubResponse = { _, _ in
        throw URLError(.badURL)
    }
    private var responseTask: Task<Void, Never>?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let capturedRequest = request
        let bodyText = Self.readBody(from: request)
        responseTask = Task { @MainActor in
            do {
                let result = try await Self.respond(capturedRequest, bodyText)
                try Task.checkCancellation()
                let response = try #require(HTTPURLResponse(
                    url: capturedRequest.url!,
                    statusCode: result.status,
                    httpVersion: nil,
                    headerFields: result.headers
                ))
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                for (index, chunk) in result.chunks.enumerated() {
                    try Task.checkCancellation()
                    client?.urlProtocol(self, didLoad: chunk)
                    if result.hangAfterFirstChunk && index == 0 {
                        try await Task.sleep(for: .seconds(5))
                    } else if result.chunks.count > 1 {
                        try await Task.sleep(for: .milliseconds(5))
                    }
                }
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                if !Task.isCancelled {
                    client?.urlProtocol(self, didFailWithError: error)
                }
            }
        }
    }

    override func stopLoading() {
        responseTask?.cancel()
    }

    private static func readBody(from request: URLRequest) -> String {
        if let body = request.httpBody, !body.isEmpty {
            return String(decoding: body, as: UTF8.self)
        }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return String(decoding: data, as: UTF8.self)
    }
}

@MainActor
@Suite(.serialized)
struct AITests {
    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AIStubProtocol.self]
        return URLSession(configuration: configuration)
    }

    private func waitUntil(_ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !ready(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(ready())
    }

    private func sampleRepository(id: Int = 101, pushedAt: String = "2026-12-01T00:00:00Z") -> Repository {
        Repository(
            id: id,
            name: "octocat",
            fullName: "lanhaizhou/octocat",
            owner: RepositoryOwner(login: "lanhaizhou", avatarUrl: "https://example.com/avatar.png"),
            htmlUrl: "https://github.com/lanhaizhou/octocat",
            description: "像刷小红书一样刷 GitHub",
            stargazersCount: 120,
            forksCount: 15,
            language: "Swift",
            topics: ["swiftui", "github"],
            openIssuesCount: 3,
            subscribersCount: 10,
            defaultBranch: "main",
            fork: false,
            parent: nil,
            source: nil,
            pushedAt: pushedAt,
            updatedAt: pushedAt
        )
    }

    private func base64JSON(_ text: String, name: String, path: String) -> String {
        let encoded = Data(text.utf8).base64EncodedString()
        return #"{"name":"\#(name)","path":"\#(path)","content":"\#(encoded)","encoding":"base64"}"#
    }

    @Test func sseParserHandlesChunkedUTF8CommentsReasoningAndDone() {
        var parser = OpenAISSEParser()

        // 故意在多字节中文 UTF-8 字符中间切片，并混入 CRLF 与 keep-alive 注释。
        let line1 = "data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"先想\"}}]}\r\n\r\n"
        let line2 = ": keep-alive\n"
        let line3 = "data: {\"choices\":[{\"delta\":{\"content\":\"你好世界\"}}]}\n"
        let line4 = "data: {\"choices\":[{\"delta\":{\"reasoning\":\"补充\"}}]}\n"
        let line5 = "data: [DONE]\n"

        let fullData = Data((line1 + line2 + line3 + line4 + line5).utf8)
        let splitPoint = fullData.index(fullData.startIndex, offsetBy: 50)
        let chineseSplitPoint = fullData.index(fullData.startIndex, offsetBy: 120)

        var payloads: [String] = []
        payloads.append(contentsOf: parser.feed(fullData[..<splitPoint]))
        payloads.append(contentsOf: parser.feed(fullData[splitPoint..<chineseSplitPoint]))
        payloads.append(contentsOf: parser.feed(fullData[chineseSplitPoint...]))
        payloads.append(contentsOf: parser.finish())

        #expect(payloads.count == 4)

        guard case .success(let d1) = OpenAISSEParser.decodeDelta(from: payloads[0]) else {
            Issue.record("Expected reasoning delta")
            return
        }
        #expect(d1?.reasoning == "先想")
        #expect(d1?.content == nil)

        guard case .success(let d2) = OpenAISSEParser.decodeDelta(from: payloads[1]) else {
            Issue.record("Expected UTF-8 content delta")
            return
        }
        #expect(d2?.content == "你好世界")

        guard case .success(let d3) = OpenAISSEParser.decodeDelta(from: payloads[2]) else {
            Issue.record("Expected reasoning fallback delta")
            return
        }
        #expect(d3?.reasoning == "补充")

        guard case .success(let d4) = OpenAISSEParser.decodeDelta(from: payloads[3]) else {
            Issue.record("Expected nil for [DONE]")
            return
        }
        #expect(d4 == nil)
    }

    @Test func aiConfigurationNormalizationAndValidation() {
        let trailingSlash = AIConfiguration(
            preset: .openai,
            baseURL: "https://api.openai.com/v1///",
            apiKey: "sk-test",
            model: "gpt-4.1-mini",
            systemPrompt: "",
            source: .saved
        )
        #expect(trailingSlash.chatCompletionsURL?.absoluteString == "https://api.openai.com/v1/chat/completions")
        #expect(trailingSlash.isValid)

        let fullEndpoint = AIConfiguration(
            preset: .custom,
            baseURL: "https://proxy.example.com/openai/chat/completions",
            apiKey: "sk-proxy",
            model: "custom-model",
            systemPrompt: "custom",
            source: .saved
        )
        #expect(fullEndpoint.chatCompletionsURL?.absoluteString == "https://proxy.example.com/openai/chat/completions")
        #expect(fullEndpoint.isValid)
        #expect(fullEndpoint.promptDigest != trailingSlash.promptDigest)

        let cloudNoKey = AIConfiguration(
            preset: .deepseek,
            baseURL: "https://api.deepseek.com/v1",
            apiKey: "   ",
            model: "deepseek-chat",
            systemPrompt: "",
            source: .saved
        )
        #expect(!cloudNoKey.isValid)

        let ollamaNoKey = AIConfiguration(
            preset: .ollama,
            baseURL: "http://localhost:11434/v1",
            apiKey: "",
            model: "qwen2.5:7b",
            systemPrompt: "",
            source: .saved
        )
        #expect(ollamaNoKey.allowsEmptyAPIKey)
        #expect(ollamaNoKey.isValid)

        let localhostCustomNoKey = AIConfiguration(
            preset: .custom,
            baseURL: "http://127.0.0.1:8080/v1",
            apiKey: "",
            model: "local-llm",
            systemPrompt: "",
            source: .saved
        )
        #expect(localhostCustomNoKey.allowsEmptyAPIKey)
        #expect(localhostCustomNoKey.isValid)

        let invalidScheme = AIConfiguration(
            preset: .custom,
            baseURL: "ftp://example.com/v1",
            apiKey: "sk-1",
            model: "m",
            systemPrompt: "",
            source: .saved
        )
        #expect(invalidScheme.chatCompletionsURL == nil)
        #expect(!invalidScheme.isValid)
    }

    @Test func settingsStorePersistenceAndEnvironmentFallback() throws {
        let suite = "octocat.tests.ai.settings.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let keychain = InMemoryAICredentialStorage()
        let env: [String: String] = [
            "AI_API_BASE_URL": "https://api.deepseek.com/v1",
            "AI_API_KEY": "sk-env-key",
            "AI_MODEL": "deepseek-chat"
        ]

        let store = AISettingsStore(
            credentialStorage: keychain,
            defaults: defaults,
            environmentProvider: { env[$0] }
        )
        #expect(store.isUsingEnvironmentFallback)
        #expect(store.activeConfiguration?.source == .environment)
        #expect(store.activeConfiguration?.preset == .deepseek)
        #expect(store.activeConfiguration?.trimmedAPIKey == "sk-env-key")

        let initialRevision = store.configurationRevision
        try store.save(
            preset: .qwen,
            baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1",
            model: "qwen-plus",
            apiKey: "sk-saved-key",
            customSystemPrompt: "仅用三句话总结。"
        )

        #expect(store.configurationRevision != initialRevision)
        #expect(store.activeConfiguration?.source == .saved)
        #expect(store.activeConfiguration?.preset == .qwen)
        #expect(store.activeConfiguration?.trimmedModel == "qwen-plus")
        #expect(keychain.storedAPIKey == "sk-saved-key")
        #expect(!store.isUsingEnvironmentFallback)

        let reloaded = AISettingsStore(
            credentialStorage: keychain,
            defaults: defaults,
            environmentProvider: { env[$0] }
        )
        #expect(reloaded.activeConfiguration?.source == .saved)
        #expect(reloaded.activeConfiguration?.trimmedModel == "qwen-plus")
        #expect(reloaded.savedCustomSystemPrompt == "仅用三句话总结。")

        try reloaded.clearSavedConfiguration()
        #expect(keychain.storedAPIKey == nil)
        #expect(reloaded.activeConfiguration?.source == .environment)
        #expect(reloaded.isUsingEnvironmentFallback)
    }

    @Test func openAIServiceStreamingFallbackErrorsAndConnectionTest() async throws {
        let session = makeSession()
        let service = OpenAICompatibleAIService(session: session)
        let config = AIConfiguration(
            preset: .deepseek,
            baseURL: "https://api.deepseek.com/v1",
            apiKey: "sk-demo",
            model: "deepseek-reasoner",
            systemPrompt: "",
            source: .saved
        )

        // 1. 多片 SSE 流式输出（含思考过程）
        AIStubProtocol.respond = { request, body in
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-demo")
            #expect(body.contains(#""stream":true"#))
            return AIStubResponse(
                chunks: [
                    Data("data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"分析中\"}}]}\n\n".utf8),
                    Data("data: {\"choices\":[{\"delta\":{\"content\":\"第一段\"}}]}\n\n".utf8),
                    Data("data: {\"choices\":[{\"delta\":{\"content\":\"第二段\"}}]}\n\n".utf8),
                    Data("data: [DONE]\n\n".utf8)
                ]
            )
        }

        var reasoning = ""
        var content = ""
        for try await delta in service.streamChat(
            configuration: config,
            messages: [AIChatMessagePayload(role: "user", content: "hi")]
        ) {
            reasoning += delta.reasoning ?? ""
            content += delta.content ?? ""
        }
        #expect(reasoning == "分析中")
        #expect(content == "第一段第二段")

        // 2. 非流式 JSON 兼容回退
        AIStubProtocol.respond = { _, _ in
            AIStubResponse(body: #"{"choices":[{"message":{"content":"整包返回"}}]}"#)
        }
        var fallbackContent = ""
        for try await delta in service.streamChat(
            configuration: config,
            messages: [AIChatMessagePayload(role: "user", content: "hi")]
        ) {
            fallbackContent += delta.content ?? ""
        }
        #expect(fallbackContent == "整包返回")

        // 3. HTTP 错误映射（保留上游错误信息）
        for (status, body, expected) in [
            (401, "", AIServiceError.unauthorized),
            (429, "", AIServiceError.rateLimited),
            (400, #"{"error":{"message":"bad model"}}"#, AIServiceError.httpError(statusCode: 400, message: "bad model"))
        ] {
            AIStubProtocol.respond = { _, _ in AIStubResponse(status: status, body: body) }
            do {
                for try await _ in service.streamChat(
                    configuration: config,
                    messages: [AIChatMessagePayload(role: "user", content: "hi")]
                ) {}
                Issue.record("Expected error for HTTP \(status)")
            } catch let error as AIServiceError {
                #expect(error == expected)
            }
        }

        // 4. 测试连接成功
        AIStubProtocol.respond = { _, body in
            #expect(body.contains(#""stream":false"#))
            return AIStubResponse(body: #"{"choices":[{"message":{"content":"OK"}}]}"#)
        }
        try await service.testConnection(configuration: config)
    }

    @Test func openAIServiceCompleteChatJSONAndSSE() async throws {
        let session = makeSession()
        let service = OpenAICompatibleAIService(session: session)
        let config = AIConfiguration(
            preset: .openai,
            baseURL: "https://api.openai.com/v1",
            apiKey: "sk-demo",
            model: "gpt-4.1-mini",
            systemPrompt: "",
            source: .saved
        )

        AIStubProtocol.respond = { _, body in
            #expect(body.contains(#""stream":false"#))
            return AIStubResponse(body: #"{"choices":[{"message":{"content":"[\"src/main.swift\"]"}}]}"#)
        }
        let jsonReply = try await service.completeChat(
            configuration: config,
            messages: [AIChatMessagePayload(role: "user", content: "pick")]
        )
        #expect(jsonReply == #"["src/main.swift"]"#)

        AIStubProtocol.respond = { _, _ in
            AIStubResponse(
                chunks: [
                    Data("data: {\"choices\":[{\"delta\":{\"content\":\"[\\\"a.swift\\\"\"}}]}\n\n".utf8),
                    Data("data: {\"choices\":[{\"delta\":{\"content\":\"]\"}}]}\n\n".utf8),
                    Data("data: [DONE]\n\n".utf8)
                ]
            )
        }
        let sseReply = try await service.completeChat(
            configuration: config,
            messages: [AIChatMessagePayload(role: "user", content: "pick")]
        )
        #expect(sseReply == #"["a.swift"]"#)
    }

    @Test func sourceFileSelectionParsingAndMentionFallback() {
        let allowed = [
            "Package.swift",
            "octocat/Services/AuthStore.swift",
            "octocat/Services/StarStore.swift",
            "octocat/Views/Detail/RepoDetailView.swift",
            "octocat/Services/RepoAIStore.swift",
            "octocat/Services/FeedChannelStore.swift"
        ]

        let rawWithThinkAndFence = """
        <think>用户问登录逻辑，选择 AuthStore.swift 和 StarStore.swift</think>
        ```json
        ["./octocat/services/authstore.swift", "octocat/Services/AuthStore.swift", "nonexistent/Secret.swift", "Package.swift", "octocat/Services/StarStore.swift", "octocat/Services/RepoAIStore.swift", "octocat/Services/FeedChannelStore.swift"]
        ```
        """
        let parsed = RepoContextBuilder.parseSelectedFilePaths(from: rawWithThinkAndFence, allowedPaths: allowed)
        #expect(parsed == [
            "octocat/Services/AuthStore.swift",
            "Package.swift",
            "octocat/Services/StarStore.swift",
            "octocat/Services/RepoAIStore.swift"
        ])

        let wrapperParsed = RepoContextBuilder.parseSelectedFilePaths(
            from: #"{"files":["octocat/Services/RepoAIStore.swift"]}"#,
            allowedPaths: allowed
        )
        #expect(wrapperParsed == ["octocat/Services/RepoAIStore.swift"])

        let mentioned = RepoContextBuilder.extractMentionedFilePaths(
            from: "请问 AuthStore.swift 和 octocat/Services/StarStore.swift 里是怎么同步的？",
            allowedPaths: allowed
        )
        #expect(mentioned == [
            "octocat/Services/StarStore.swift",
            "octocat/Services/AuthStore.swift"
        ])
    }

    @Test func stripDecorativeEmojiPreservesCodeAndPunctuation() {
        let input = """
        ## ✅ 快速上手
        ✅ 快速运行：执行 `echo "✅"` 查看结果
        - ⚠️ 注意：App → 填 `GITHUB_OAUTH_CLIENT_ID`
          - 🚀 缩进保留 — 还有中文标点。
        1️⃣ 第一步：点击按钮
        **✨ 亮点**：1. 简洁 • 2. 快速 ≥ 90%

        ```swift
        // 代码块里的 ✅ ⚠️ 🚀 必须保留
        let flag = "✨"
        ```
        """
        let expected = """
        ## 快速上手
        快速运行：执行 `echo "✅"` 查看结果
        - 注意：App → 填 `GITHUB_OAUTH_CLIENT_ID`
          - 缩进保留 — 还有中文标点。
        1 第一步：点击按钮
        **亮点**：1. 简洁 • 2. 快速 ≥ 90%

        ```swift
        // 代码块里的 ✅ ⚠️ 🚀 必须保留
        let flag = "✨"
        ```
        """
        #expect(RepoContextBuilder.stripDecorativeEmoji(input) == expected)
    }

    @Test func githubSourceFilePrefersRawAndRejectsBinary() async throws {
        let session = makeSession()
        let github = GitHubAPIService(session: session, token: nil)
        var requestedHostsAndPaths: [String] = []

        AIStubProtocol.respond = { request, _ in
            let host = request.url?.host ?? ""
            let path = request.url?.path ?? ""
            requestedHostsAndPaths.append("\(host)\(path)")
            if host == "raw.githubusercontent.com" && path.hasSuffix("/Sources/App.swift") {
                return AIStubResponse(body: "let app = 1", headers: ["Content-Type": "text/plain"])
            }
            if host == "raw.githubusercontent.com" && path.hasSuffix("/Sources/Fallback.swift") {
                return AIStubResponse(status: 404)
            }
            if host == "api.github.com" && path.hasSuffix("/contents/Sources/Fallback.swift") {
                return AIStubResponse(body: self.base64JSON("let fallback = true", name: "Fallback.swift", path: "Sources/Fallback.swift"))
            }
            if host == "raw.githubusercontent.com" && path.hasSuffix("/Assets/blob.dat") {
                return AIStubResponse(chunks: [Data([0x61, 0x00, 0x62])], headers: ["Content-Type": "application/octet-stream"])
            }
            return AIStubResponse(status: 404)
        }

        let rawContent = try await github.fetchSourceFile(
            owner: "lanhaizhou",
            repo: "octocat",
            path: "Sources/App.swift",
            ref: "main"
        )
        #expect(rawContent == "let app = 1")
        #expect(requestedHostsAndPaths == ["raw.githubusercontent.com/lanhaizhou/octocat/main/Sources/App.swift"])

        requestedHostsAndPaths.removeAll()
        let fallbackContent = try await github.fetchSourceFile(
            owner: "lanhaizhou",
            repo: "octocat",
            path: "Sources/Fallback.swift",
            ref: "main"
        )
        #expect(fallbackContent == "let fallback = true")
        #expect(requestedHostsAndPaths == [
            "raw.githubusercontent.com/lanhaizhou/octocat/main/Sources/Fallback.swift",
            "api.github.com/repos/lanhaizhou/octocat/contents/Sources/Fallback.swift"
        ])

        requestedHostsAndPaths.removeAll()
        let binaryContent = try await github.fetchSourceFile(
            owner: "lanhaizhou",
            repo: "octocat",
            path: "Assets/blob.dat",
            ref: "main"
        )
        #expect(binaryContent == nil)
        #expect(requestedHostsAndPaths == ["raw.githubusercontent.com/lanhaizhou/octocat/main/Assets/blob.dat"])
    }

    @Test func repoContextBuilderCleansAndFallsBackToManifests() async {
        let session = makeSession()
        let github = GitHubAPIService(session: session, token: nil)
        let repo = sampleRepository()

        // 1. 长 README：仍拉取精简目录树 + 根清单，过滤无关文件，不读取入口源码文件
        var requestedPaths: [String] = []
        AIStubProtocol.respond = { request, _ in
            let host = request.url?.host ?? ""
            let path = request.url?.path ?? ""
            requestedPaths.append("\(host)\(path)")
            if host == "api.github.com" && path == "/repos/lanhaizhou/octocat/git/trees/main" {
                return AIStubResponse(
                    body: #"{"truncated":false,"tree":[{"path":"Sources","type":"tree"},{"path":"Package.swift","type":"blob","size":120},{"path":"Sources/main.swift","type":"blob","size":200},{"path":"node_modules/pkg/index.js","type":"blob","size":50},{"path":"package-lock.json","type":"blob","size":500},{"path":"docs/logo.png","type":"blob","size":1000}]}"#
                )
            }
            if host == "raw.githubusercontent.com" && path == "/lanhaizhou/octocat/main/Package.swift" {
                return AIStubResponse(body: "// swift-tools-version: 6.2", headers: ["Content-Type": "text/plain"])
            }
            return AIStubResponse(status: 404)
        }

        let longReadme = """
        <!-- hidden comment -->
        [![Build](https://img.shields.io/badge/build-passing-green)](https://example.com)
        # Octocat
        \(String(repeating: "原生 SwiftUI 打造的开源发现客户端。", count: 20))
        ```swift
        // <!-- 保留代码块中的注释 -->
        let value = 1
        ```
        """
        let longContext = await RepoContextBuilder.buildContext(
            repository: repo,
            primaryReadmeMarkdown: longReadme,
            apiService: github
        )
        #expect(longContext.usedFallbackManifests)
        #expect(longContext.usedSourceFiles.isEmpty)
        #expect(longContext.fileTreePaths == ["Package.swift", "Sources/main.swift"])
        #expect(longContext.compactTreeText?.contains("Sources/main.swift") == true)
        #expect(longContext.promptText.contains("swift-tools-version"))
        #expect(!longContext.promptText.contains("node_modules"))
        #expect(!longContext.promptText.contains("package-lock.json"))
        #expect(!longContext.promptText.contains("logo.png"))
        #expect(!longContext.promptText.contains("hidden comment"))
        #expect(!longContext.promptText.contains("img.shields.io"))
        #expect(longContext.promptText.contains("保留代码块中的注释"))
        #expect(!requestedPaths.contains(where: { $0.contains("Sources/main.swift") }))

        // 2. 短/缺失 README：额外自动读取入口源码文件
        requestedPaths.removeAll()
        AIStubProtocol.respond = { request, _ in
            let host = request.url?.host ?? ""
            let path = request.url?.path ?? ""
            requestedPaths.append("\(host)\(path)")
            if host == "api.github.com" && path == "/repos/lanhaizhou/octocat/git/trees/main" {
                return AIStubResponse(
                    body: #"{"truncated":false,"tree":[{"path":"Package.swift","type":"blob","size":120},{"path":"Sources/main.swift","type":"blob","size":200}]}"#
                )
            }
            if host == "raw.githubusercontent.com" && path == "/lanhaizhou/octocat/main/Package.swift" {
                return AIStubResponse(body: "// swift-tools-version: 6.2", headers: ["Content-Type": "text/plain"])
            }
            if host == "raw.githubusercontent.com" && path == "/lanhaizhou/octocat/main/Sources/main.swift" {
                return AIStubResponse(body: "print(\"hello octocat\")", headers: ["Content-Type": "text/plain"])
            }
            return AIStubResponse(status: 404)
        }

        let shortContext = await RepoContextBuilder.buildContext(
            repository: repo,
            primaryReadmeMarkdown: "Short intro.",
            apiService: github
        )
        #expect(shortContext.usedFallbackManifests)
        #expect(shortContext.usedSourceFiles == ["Sources/main.swift"])
        #expect(shortContext.promptText.contains("hello octocat"))

        // 3. git/trees 返回 404 时回退到根目录 /contents
        requestedPaths.removeAll()
        AIStubProtocol.respond = { request, _ in
            let host = request.url?.host ?? ""
            let path = request.url?.path ?? ""
            requestedPaths.append("\(host)\(path)")
            switch path {
            case "/repos/lanhaizhou/octocat/git/trees/main":
                return AIStubResponse(status: 404)
            case "/repos/lanhaizhou/octocat/contents":
                return AIStubResponse(
                    body: #"[{"name":"src","path":"src","type":"dir","size":0},{"name":"Makefile","path":"Makefile","type":"file","size":10},{"name":"package.json","path":"package.json","type":"file","size":30},{"name":"Package.swift","path":"Package.swift","type":"file","size":40}]"#
                )
            case "/lanhaizhou/octocat/main/Package.swift":
                return AIStubResponse(body: "// swift-tools-version: 6.2", headers: ["Content-Type": "text/plain"])
            case "/lanhaizhou/octocat/main/package.json":
                return AIStubResponse(body: #"{"name":"octocat"}"#, headers: ["Content-Type": "text/plain"])
            default:
                return AIStubResponse(status: 404)
            }
        }

        let fallbackTreeContext = await RepoContextBuilder.buildContext(
            repository: repo,
            primaryReadmeMarkdown: "Short intro.",
            apiService: github
        )
        #expect(fallbackTreeContext.usedFallbackManifests)
        #expect(requestedPaths.contains("api.github.com/repos/lanhaizhou/octocat/contents"))
        #expect(fallbackTreeContext.promptText.contains("src/"))
        #expect(fallbackTreeContext.promptText.contains("swift-tools-version"))
        #expect(fallbackTreeContext.promptText.contains(#""name":"octocat""#))
        #expect(!requestedPaths.contains(where: { $0.contains("Makefile") }))
    }

    @Test func repoAIStoreStreamingCachingFollowUpSupplementaryAndStop() async throws {
        let suite = "octocat.tests.ai.store.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let session = makeSession()
        let keychain = InMemoryAICredentialStorage()
        let settings = AISettingsStore(
            credentialStorage: keychain,
            defaults: defaults,
            environmentProvider: { _ in nil }
        )
        try settings.save(
            preset: .openai,
            baseURL: "https://api.openai.com/v1",
            model: "gpt-4.1-mini",
            apiKey: "sk-store-test",
            customSystemPrompt: ""
        )

        let github = GitHubAPIService(session: session, token: nil)
        let aiService = OpenAICompatibleAIService(session: session)
        let store = RepoAIStore(
            settingsStore: settings,
            aiService: aiService,
            githubService: github,
            defaults: defaults
        )

        let repo = sampleRepository(id: 202, pushedAt: "2026-12-01T00:00:00Z")
        let longReadme = String(repeating: "这是一个用于快速发现 GitHub 项目的 SwiftUI 客户端。", count: 15)
        let supplementary = ReadmeDocument(
            name: "GUIDE.md",
            path: "docs/GUIDE.md",
            markdown: "补充文档里提到使用 swift test 运行离线测试。",
            rawBaseURL: nil,
            webBaseURL: nil
        )

        var aiStreamRequests = 0
        var aiPickerRequests = 0
        var pickerShouldFail = false
        var authStoreFetchCount = 0
        var lastStreamRequestBody = ""

        AIStubProtocol.respond = { request, body in
            let host = request.url?.host ?? ""
            let path = request.url?.path ?? ""

            if host == "api.github.com" && path == "/repos/lanhaizhou/octocat/git/trees/main" {
                return AIStubResponse(
                    body: #"{"truncated":false,"tree":[{"path":"README.md","type":"blob","size":1200},{"path":"Package.swift","type":"blob","size":300},{"path":"octocat/Services/AuthStore.swift","type":"blob","size":800}]}"#
                )
            }
            if host == "raw.githubusercontent.com" && path == "/lanhaizhou/octocat/main/Package.swift" {
                return AIStubResponse(body: "// swift-tools-version: 6.2", headers: ["Content-Type": "text/plain"])
            }
            if host == "raw.githubusercontent.com" && path == "/lanhaizhou/octocat/main/octocat/Services/AuthStore.swift" {
                authStoreFetchCount += 1
                return AIStubResponse(body: "final class AuthStore { func requireAuthentication() {} }", headers: ["Content-Type": "text/plain"])
            }

            if body.contains(#""stream":false"#) {
                aiPickerRequests += 1
                if pickerShouldFail {
                    return AIStubResponse(status: 500, body: #"{"error":{"message":"boom"}}"#)
                }
                return AIStubResponse(body: #"{"choices":[{"message":{"content":"[\"octocat/Services/AuthStore.swift\"]"}}]}"#)
            }

            aiStreamRequests += 1
            lastStreamRequestBody = body
            return AIStubResponse(
                chunks: [
                    Data("data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"梳理结构\"}}]}\n\n".utf8),
                    Data("data: {\"choices\":[{\"delta\":{\"content\":\"## ✅ 一句话定位\\nOctocat 客户端\"}}]}\n\n".utf8),
                    Data("data: [DONE]\n\n".utf8)
                ]
            )
        }

        // 1. 首次生成速览（不携带 supplementary 文档，也不触发选文件调用）
        store.loadOrGenerateSummary(for: repo, primaryReadme: longReadme)
        try await waitUntil { !store.conversation(for: repo.id).isGenerating }

        #expect(aiStreamRequests == 1)
        #expect(aiPickerRequests == 0)
        #expect(authStoreFetchCount == 0)
        #expect(!lastStreamRequestBody.contains("GUIDE.md"))
        #expect(store.conversation(for: repo.id).fileTreePaths.contains("octocat/Services/AuthStore.swift"))
        #expect(store.conversation(for: repo.id).messages.first?.reasoning == "梳理结构")
        #expect(store.conversation(for: repo.id).messages.first?.content == "## 一句话定位\nOctocat 客户端")
        #expect(store.cacheStorageBytes > 0)

        // 2. 新建 Store 实例应直接命中持久化缓存，零额外请求
        let reloadedStore = RepoAIStore(
            settingsStore: settings,
            aiService: aiService,
            githubService: github,
            defaults: defaults
        )
        reloadedStore.loadOrGenerateSummary(for: repo, primaryReadme: longReadme)
        let cachedConv = reloadedStore.conversation(for: repo.id)
        #expect(cachedConv.isFromCache)
        #expect(aiStreamRequests == 1)

        // 3. 追问阶段触发选文件并按需拉取 AuthStore.swift，同时携带补充文档
        reloadedStore.sendFollowUp(
            "怎么运行测试？登录鉴权在哪里？",
            for: repo,
            primaryReadme: longReadme,
            supplementaryDocument: supplementary
        )
        try await waitUntil { !reloadedStore.conversation(for: repo.id).isGenerating }
        #expect(aiPickerRequests == 1)
        #expect(aiStreamRequests == 2)
        #expect(authStoreFetchCount == 1)
        #expect(lastStreamRequestBody.contains("GUIDE.md"))
        #expect(lastStreamRequestBody.contains("swift test"))
        #expect(lastStreamRequestBody.contains("requireAuthentication"))
        #expect(reloadedStore.conversation(for: repo.id).messages.last?.referencedFiles == ["octocat/Services/AuthStore.swift"])

        // 4. 再次追问选中同一文件时命中内存缓存，不重复请求 GitHub
        reloadedStore.sendFollowUp(
            "requireAuthentication 怎么调用？",
            for: repo,
            primaryReadme: longReadme,
            supplementaryDocument: nil
        )
        try await waitUntil { !reloadedStore.conversation(for: repo.id).isGenerating }
        #expect(aiPickerRequests == 2)
        #expect(aiStreamRequests == 3)
        #expect(authStoreFetchCount == 1)

        // 5. 选文件接口失败时自动降级，追问仍可正常完成
        pickerShouldFail = true
        reloadedStore.sendFollowUp(
            "总结一下整体架构",
            for: repo,
            primaryReadme: longReadme,
            supplementaryDocument: nil
        )
        try await waitUntil { !reloadedStore.conversation(for: repo.id).isGenerating }
        #expect(aiPickerRequests == 3)
        #expect(aiStreamRequests == 4)
        #expect(reloadedStore.conversation(for: repo.id).errorMessage == nil)
        #expect(reloadedStore.conversation(for: repo.id).messages.last?.referencedFiles.isEmpty == true)

        // 6. pushedAt 变更应使缓存失效并重新生成
        let updatedRepo = sampleRepository(id: 202, pushedAt: "2026-12-02T00:00:00Z")
        reloadedStore.loadOrGenerateSummary(for: updatedRepo, primaryReadme: longReadme)
        try await waitUntil { !reloadedStore.conversation(for: updatedRepo.id).isGenerating }
        #expect(aiStreamRequests == 5)

        // 7. stopGeneration 停止流式输出且不写入持久化缓存
        let stopRepo = sampleRepository(id: 303, pushedAt: "2026-12-03T00:00:00Z")
        AIStubProtocol.respond = { request, _ in
            if request.url?.host == "api.github.com" {
                return AIStubResponse(body: #"{"truncated":false,"tree":[]}"#)
            }
            return AIStubResponse(
                chunks: [
                    Data("data: {\"choices\":[{\"delta\":{\"content\":\"半截内容\"}}]}\n\n".utf8)
                ],
                hangAfterFirstChunk: true
            )
        }
        reloadedStore.loadOrGenerateSummary(for: stopRepo, primaryReadme: longReadme)
        try await waitUntil {
            reloadedStore.conversation(for: stopRepo.id).messages.first?.content == "半截内容"
        }
        let bytesBeforeStop = reloadedStore.cacheStorageBytes
        reloadedStore.stopGeneration(for: stopRepo.id)
        #expect(!reloadedStore.conversation(for: stopRepo.id).isGenerating)
        #expect(reloadedStore.conversation(for: stopRepo.id).messages.first?.isStreaming == false)
        #expect(reloadedStore.cacheStorageBytes == bytesBeforeStop)

        // 8. clearSummaryCache 清空持久化字节数
        reloadedStore.clearSummaryCache()
        #expect(reloadedStore.cacheStorageBytes == 0)
    }
}
