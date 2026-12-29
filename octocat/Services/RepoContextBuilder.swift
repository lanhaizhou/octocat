import Foundation

struct RepoAIContext: Equatable, Sendable {
    let promptText: String
    let usedFallbackManifests: Bool
    let usedSourceFiles: [String]
    let fileTreePaths: [String]
    let compactTreeText: String?
    let readmeCharacterCount: Int
}

enum RepoContextBuilder {
    static let maxReadmeCharacters = 12_000
    static let minimumMeaningfulReadmeCharacters = 200
    static let maxManifestFiles = 2
    static let maxManifestCharacters = 2_500
    static let maxFallbackEntrySourceFiles = 2
    static let maxFollowUpSourceFiles = 4
    static let maxSourceFileCharacters = 5_000
    static let maxTotalFollowUpSourceCharacters = 14_000
    static let maxSelectableTreePaths = 300
    static let maxSummaryTreePaths = 100
    static let maxSummaryTreeCharacters = 2_800
    static let maxPickerTreePaths = 200
    static let maxPickerTreeCharacters = 6_000
    static let maxSourceFileBytes = 200_000
    static let maxSupplementaryDocumentCharacters = 6_000

    static let priorityManifestNames: [String] = [
        "Package.swift",
        "package.json",
        "Cargo.toml",
        "pyproject.toml",
        "go.mod",
        "pom.xml",
        "build.gradle.kts",
        "build.gradle",
        "Gemfile",
        "composer.json",
        "CMakeLists.txt",
        "Makefile",
        "Dockerfile"
    ]

    private static let excludedDirectoryNames: Set<String> = [
        ".git", "node_modules", "vendor", "pods", ".build", "build", "dist", "out",
        "target", ".next", ".nuxt", ".cache", ".gradle", ".idea", ".vscode",
        "__pycache__", ".venv", "venv", "coverage", "deriveddata", ".swiftpm",
        "carthage", "bower_components", "third_party", "3rdparty", "xcuserdata"
    ]

    private static let excludedDirectorySuffixes: [String] = [
        ".xcodeproj", ".xcworkspace", ".xcassets", ".icon", ".framework", ".xcframework"
    ]

    private static let excludedFileNames: Set<String> = [
        "package-lock.json", "yarn.lock", "pnpm-lock.yaml", "cargo.lock",
        "podfile.lock", "package.resolved", "poetry.lock", "composer.lock",
        "gemfile.lock", "go.sum", "uv.lock", "bun.lock", "bun.lockb", ".ds_store"
    ]

    private static let excludedFileExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "ico", "svg", "icns", "pdf",
        "mp4", "mov", "mp3", "wav", "zip", "tar", "gz", "7z", "rar",
        "jar", "war", "wasm", "ttf", "otf", "woff", "woff2", "eot",
        "dmg", "pkg", "exe", "dll", "so", "dylib", "a", "o", "pyc", "class",
        "db", "sqlite", "sqlite3", "pbxproj", "storyboard", "xib", "nib", "map"
    ]

    private static let secondaryDirectoryNames: Set<String> = [
        "test", "tests", "__tests__", "spec", "specs", "fixtures", "fixture",
        "mocks", "mock", "examples", "example", "docs", "doc"
    ]

    private static let entryBaseNames: [String] = [
        "main", "app", "myapp", "index", "lib", "__init__", "mod", "cli", "server", "contentview"
    ]

    private static let sourceCodeExtensions: Set<String> = [
        "swift", "ts", "tsx", "js", "jsx", "py", "go", "rs", "java", "kt",
        "rb", "php", "c", "cpp", "h", "cs", "dart", "sh", "zig", "ex", "vue", "svelte"
    ]

    private static let badgeHostHints: [String] = [
        "img.shields.io",
        "shields.io",
        "badgen.net",
        "codecov.io",
        "coveralls.io",
        "travis-ci.",
        "circleci.com",
        "badge",
        "actions/workflows"
    ]

    static func buildContext(
        repository: Repository,
        primaryReadmeMarkdown: String?,
        apiService: GitHubAPIService
    ) async -> RepoAIContext {
        let owner = repository.owner.login
        let repo = repository.name
        let ref = repository.defaultBranch

        async let readmeFetch: String? = {
            if let primaryReadmeMarkdown {
                return primaryReadmeMarkdown
            }
            return try? await apiService.fetchReadme(owner: owner, repo: repo)?.markdown
        }()

        async let treeFetch: ([RepositoryTreeEntry], [RepositoryContentEntry]) = {
            if let tree = try? await apiService.fetchRepositoryFileTree(owner: owner, repo: repo, ref: ref),
               !tree.isEmpty {
                return (tree, [])
            }
            let rootEntries = (try? await apiService.fetchRepositoryRootContents(owner: owner, repo: repo)) ?? []
            return ([], rootEntries)
        }()

        let (rawReadme, rawTreeResult) = await (readmeFetch, treeFetch)
        let treeEntries: [RepositoryTreeEntry]
        let rootFallbackDirs: [String]
        if !rawTreeResult.0.isEmpty {
            treeEntries = rawTreeResult.0
            rootFallbackDirs = []
        } else {
            treeEntries = rawTreeResult.1.map { entry in
                RepositoryTreeEntry(
                    path: entry.path,
                    type: entry.isDirectory ? "tree" : "blob",
                    size: entry.size
                )
            }
            rootFallbackDirs = rawTreeResult.1
                .filter(\.isDirectory)
                .map(\.name)
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }
        let cleanedReadme = rawReadme.map { cleanMarkdown($0, maxChars: maxReadmeCharacters) } ?? ""
        var sections: [String] = [formatMetadata(repository)]

        if !cleanedReadme.isEmpty {
            sections.append("## README\n\(cleanedReadme)")
        } else {
            sections.append("## README\n（该仓库暂无可用 README）")
        }

        let allFileCount = treeEntries.filter(\.isFile).count
        let fileTreePaths = filterReadableFilePaths(from: treeEntries)
        let summaryLines = rootFallbackDirs.map { "\($0)/" } + fileTreePaths
        let totalDisplayCount = rootFallbackDirs.isEmpty
            ? allFileCount
            : rootFallbackDirs.count + allFileCount
        let compactTreeText = formatCompactTree(
            paths: summaryLines,
            totalCount: totalDisplayCount,
            maxPaths: maxSummaryTreePaths,
            maxChars: maxSummaryTreeCharacters
        )

        if let compactTreeText {
            sections.append("## 仓库目录结构\n\(compactTreeText)")
        }

        let manifestPaths = selectPriorityManifestPaths(from: treeEntries)
        let manifestContents = await fetchFilesConcurrently(
            paths: manifestPaths,
            owner: owner,
            repo: repo,
            ref: ref,
            apiService: apiService
        )

        var manifestSections: [String] = []
        for path in manifestPaths {
            guard let content = manifestContents[path] else { continue }
            let trimmed = truncate(normalizeLineEndings(content), maxChars: maxManifestCharacters)
            if !trimmed.isEmpty {
                let lang = codeFenceLanguage(for: path)
                manifestSections.append("## 关键清单文件：\(path)\n```\(lang)\n\(trimmed)\n```")
            }
        }
        sections.append(contentsOf: manifestSections)

        var usedSourceFiles: [String] = []
        if cleanedReadme.count < minimumMeaningfulReadmeCharacters {
            let entryPaths = selectEntrySourceFiles(
                from: fileTreePaths,
                excluding: Set(manifestPaths),
                limit: maxFallbackEntrySourceFiles
            )
            let entryContents = await fetchFilesConcurrently(
                paths: entryPaths,
                owner: owner,
                repo: repo,
                ref: ref,
                apiService: apiService
            )
            for path in entryPaths {
                guard let content = entryContents[path] else { continue }
                let trimmed = truncate(normalizeLineEndings(content), maxChars: maxSourceFileCharacters)
                if !trimmed.isEmpty {
                    let lang = codeFenceLanguage(for: path)
                    sections.append("## 关键入口源码：\(path)\n```\(lang)\n\(trimmed)\n```")
                    usedSourceFiles.append(path)
                }
            }
        }

        let usedFallbackManifests = !manifestSections.isEmpty || !usedSourceFiles.isEmpty || compactTreeText != nil
        return RepoAIContext(
            promptText: sections.joined(separator: "\n\n"),
            usedFallbackManifests: usedFallbackManifests,
            usedSourceFiles: usedSourceFiles,
            fileTreePaths: fileTreePaths,
            compactTreeText: compactTreeText,
            readmeCharacterCount: cleanedReadme.count
        )
    }

    static func filterReadableFilePaths(from entries: [RepositoryTreeEntry]) -> [String] {
        var seen: Set<String> = []
        var filtered: [String] = []

        for entry in entries where entry.isFile {
            if let size = entry.size, size > maxSourceFileBytes {
                continue
            }
            let normalizedPath = entry.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !normalizedPath.isEmpty, shouldIncludePath(normalizedPath) else {
                continue
            }
            if seen.insert(normalizedPath).inserted {
                filtered.append(normalizedPath)
            }
        }

        let sorted = filtered.sorted { lhs, rhs in
            let lhsSecondary = isSecondaryPath(lhs)
            let rhsSecondary = isSecondaryPath(rhs)
            if lhsSecondary != rhsSecondary {
                return !lhsSecondary
            }
            let lhsDepth = pathDepth(lhs)
            let rhsDepth = pathDepth(rhs)
            if lhsDepth != rhsDepth {
                return lhsDepth < rhsDepth
            }
            return lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
        }

        return Array(sorted.prefix(maxSelectableTreePaths))
    }

    static func formatCompactTree(
        paths: [String],
        totalCount: Int,
        maxPaths: Int,
        maxChars: Int
    ) -> String? {
        guard !paths.isEmpty, maxPaths > 0, maxChars > 0 else { return nil }
        var lines: [String] = []
        var currentLength = 0

        for path in paths.prefix(maxPaths) {
            let line = "- \(path)"
            let addedLength = lines.isEmpty ? line.count : line.count + 1
            if !lines.isEmpty && currentLength + addedLength > maxChars {
                break
            }
            lines.append(line)
            currentLength += addedLength
        }

        guard !lines.isEmpty else { return nil }
        if totalCount > lines.count {
            lines.append("...（共 \(totalCount) 个文件，已展示前 \(lines.count) 项）")
        }
        return lines.joined(separator: "\n")
    }

    static func buildSourceFileSelectionMessages(
        repository: Repository,
        question: String,
        fileTreePaths: [String],
        alreadyLoadedPaths: [String]
    ) -> [AIChatMessagePayload] {
        let systemPrompt = """
        你是一个代码检索助手。请根据用户的追问，从候选文件路径列表中挑选最需要读取源码的 0 到 \(maxFollowUpSourceFiles) 个文件。
        规则：
        1. 仅返回 JSON 字符串数组，例如 ["src/auth.ts", "src/api.ts"]；不要输出任何解释或多余文字。
        2. 文件路径必须与候选列表中的路径完全一致。
        3. 如果已有信息足够回答、无需读取源码，请返回 []。
        4. 优先选择核心实现文件，避免无关文件。
        """

        let treeList = formatCompactTree(
            paths: fileTreePaths,
            totalCount: fileTreePaths.count,
            maxPaths: maxPickerTreePaths,
            maxChars: maxPickerTreeCharacters
        ) ?? ""

        var userParts: [String] = ["仓库：\(repository.fullName)"]
        if let description = repository.displayDescription {
            userParts.append("简介：\(description)")
        }
        if !alreadyLoadedPaths.isEmpty {
            userParts.append("当前对话已缓存的源码文件：\n" + alreadyLoadedPaths.map { "- \($0)" }.joined(separator: "\n"))
        }
        userParts.append("候选文件路径：\n\(treeList)")
        userParts.append("用户追问：\(question)")

        return [
            AIChatMessagePayload(role: "system", content: systemPrompt),
            AIChatMessagePayload(role: "user", content: userParts.joined(separator: "\n\n"))
        ]
    }

    static func parseSelectedFilePaths(
        from rawText: String,
        allowedPaths: [String],
        maxCount: Int = maxFollowUpSourceFiles
    ) -> [String] {
        guard maxCount > 0, !allowedPaths.isEmpty else { return [] }
        let cleaned = stripThinkBlocks(rawText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }

        let candidates = decodePathArray(from: cleaned)
        guard !candidates.isEmpty else { return [] }

        let exactSet = Set(allowedPaths)
        var lowerMap: [String: String] = [:]
        for path in allowedPaths {
            let lower = path.lowercased()
            if lowerMap[lower] == nil {
                lowerMap[lower] = path
            }
        }

        var result: [String] = []
        var seen: Set<String> = []
        for rawCandidate in candidates {
            let normalized = normalizeCandidatePath(rawCandidate)
            guard !normalized.isEmpty else { continue }
            let matched: String?
            if exactSet.contains(normalized) {
                matched = normalized
            } else {
                matched = lowerMap[normalized.lowercased()]
            }
            if let matched, seen.insert(matched).inserted {
                result.append(matched)
                if result.count >= maxCount {
                    break
                }
            }
        }
        return result
    }

    static func extractMentionedFilePaths(
        from question: String,
        allowedPaths: [String],
        maxCount: Int = maxFollowUpSourceFiles
    ) -> [String] {
        guard maxCount > 0, !allowedPaths.isEmpty else { return [] }
        let lowerQuestion = question.lowercased()
        var matched: [String] = []
        var seen: Set<String> = []

        // 先匹配完整路径，再按文件名匹配。
        for path in allowedPaths where lowerQuestion.contains(path.lowercased()) {
            if seen.insert(path).inserted {
                matched.append(path)
                if matched.count >= maxCount {
                    return matched
                }
            }
        }

        let byName = Dictionary(grouping: allowedPaths) {
            ($0.split(separator: "/").last.map(String.init) ?? $0).lowercased()
        }
        for path in allowedPaths {
            guard !seen.contains(path) else { continue }
            let fileName = (path.split(separator: "/").last.map(String.init) ?? path).lowercased()
            guard fileName.contains("."), fileName.count >= 4, byName[fileName]?.count == 1 else {
                continue
            }
            if lowerQuestion.contains(fileName), seen.insert(path).inserted {
                matched.append(path)
                if matched.count >= maxCount {
                    break
                }
            }
        }
        return matched
    }

    static func formatSourceFilesSection(
        _ files: [(path: String, content: String)],
        maxPerFile: Int = maxSourceFileCharacters,
        maxTotal: Int = maxTotalFollowUpSourceCharacters
    ) -> String? {
        guard !files.isEmpty, maxPerFile > 0, maxTotal > 0 else { return nil }
        var blocks: [String] = ["## 本轮按需读取的仓库源码"]
        var usedChars = blocks[0].count

        for file in files {
            let remaining = maxTotal - usedChars
            guard remaining > 120 else { break }
            let normalized = normalizeLineEndings(file.content)
            guard !normalized.isEmpty else { continue }

            let lang = codeFenceLanguage(for: file.path)
            let header = "### 源码文件：`\(file.path)`\n```\(lang)\n"
            let footer = "\n```"
            let allowance = min(maxPerFile, max(0, remaining - header.count - footer.count - 2))
            guard allowance >= 80 else { break }

            let trimmed = truncate(normalized, maxChars: allowance)
            let block = header + trimmed + footer
            blocks.append(block)
            usedChars += block.count + 2
        }

        return blocks.count > 1 ? blocks.joined(separator: "\n\n") : nil
    }

    static func codeFenceLanguage(for path: String) -> String {
        let lower = path.lowercased()
        if lower.hasSuffix("/dockerfile") || lower == "dockerfile" { return "dockerfile" }
        if lower.hasSuffix("/makefile") || lower == "makefile" { return "makefile" }

        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        switch ext {
        case "swift": return "swift"
        case "ts": return "ts"
        case "tsx": return "tsx"
        case "js", "mjs", "cjs": return "js"
        case "jsx": return "jsx"
        case "py": return "python"
        case "go": return "go"
        case "rs": return "rust"
        case "java": return "java"
        case "kt", "kts": return "kotlin"
        case "rb": return "ruby"
        case "php": return "php"
        case "c": return "c"
        case "cpp", "cc", "cxx": return "cpp"
        case "h", "hpp": return "cpp"
        case "cs": return "csharp"
        case "dart": return "dart"
        case "sh", "bash", "zsh": return "bash"
        case "json": return "json"
        case "yaml", "yml": return "yaml"
        case "toml": return "toml"
        case "md", "markdown": return "markdown"
        case "sql": return "sql"
        case "html", "htm": return "html"
        case "css", "scss": return "css"
        case "vue": return "vue"
        case "svelte": return "svelte"
        case "xml", "plist": return "xml"
        default: return ""
        }
    }

    static func formatSupplementaryDocument(_ document: ReadmeDocument) -> String? {
        let cleaned = cleanMarkdown(document.markdown, maxChars: maxSupplementaryDocumentCharacters)
        guard !cleaned.isEmpty else { return nil }
        let label = document.path ?? document.name ?? "补充文档"
        return "## 用户当前正在查看的补充文档（\(label)）\n\(cleaned)"
    }

    static func cleanMarkdown(_ raw: String, maxChars: Int = maxReadmeCharacters) -> String {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let withoutComments = stripHTMLCommentsOutsideFences(normalized)
        let lines = withoutComments.components(separatedBy: "\n")

        var outputLines: [String] = []
        outputLines.reserveCapacity(lines.count)
        var inFence = false
        var activeFenceMarker: Character?

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let fenceMarker = detectFenceMarker(in: trimmed) {
                if !inFence {
                    inFence = true
                    activeFenceMarker = fenceMarker
                } else if activeFenceMarker == fenceMarker {
                    inFence = false
                    activeFenceMarker = nil
                }
                outputLines.append(line)
                continue
            }

            if !inFence && isBadgeOnlyLine(trimmed) {
                continue
            }

            outputLines.append(line)
        }

        let collapsed = collapseBlankLines(outputLines)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return truncate(collapsed, maxChars: maxChars)
    }

    // MARK: - Private Helpers

    private static func formatMetadata(_ repository: Repository) -> String {
        var lines: [String] = ["## 仓库元信息", "- 仓库全名：\(repository.fullName)"]
        if let description = repository.displayDescription {
            lines.append("- 简介：\(description)")
        }
        if let language = repository.language?.trimmingCharacters(in: .whitespacesAndNewlines),
           !language.isEmpty {
            lines.append("- 主要语言：\(language)")
        }
        if !repository.displayTopics.isEmpty {
            lines.append("- Topics：\(repository.displayTopics.joined(separator: ", "))")
        }
        lines.append("- Stars：\(repository.stargazersCount) / Forks：\(repository.forksCount)")
        if let defaultBranch = repository.defaultBranch, !defaultBranch.isEmpty {
            lines.append("- 默认分支：\(defaultBranch)")
        }
        if let updatedText = repository.formattedPushedDate {
            lines.append("- \(updatedText)")
        }
        if !repository.htmlUrl.isEmpty {
            lines.append("- 链接：\(repository.htmlUrl)")
        }
        return lines.joined(separator: "\n")
    }

    private static func selectPriorityManifestPaths(from entries: [RepositoryTreeEntry]) -> [String] {
        let rootFiles = entries.filter { $0.isFile && !$0.path.contains("/") }
        var selected: [String] = []
        for targetName in priorityManifestNames {
            if let match = rootFiles.first(where: { $0.fileName.caseInsensitiveCompare(targetName) == .orderedSame }) {
                selected.append(match.path)
                if selected.count >= maxManifestFiles {
                    break
                }
            }
        }
        return selected
    }

    private static func selectEntrySourceFiles(
        from paths: [String],
        excluding: Set<String>,
        limit: Int
    ) -> [String] {
        guard limit > 0 else { return [] }
        let candidates = paths.filter { path in
            guard !excluding.contains(path), !isSecondaryPath(path) else { return false }
            let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
            return sourceCodeExtensions.contains(ext)
        }

        let preferred = candidates.filter { path in
            let url = URL(fileURLWithPath: path)
            let base = url.deletingPathExtension().lastPathComponent.lowercased()
            let fileName = url.lastPathComponent.lowercased()
            return entryBaseNames.contains(base) || fileName == "__init__.py"
        }

        var selected: [String] = []
        var seen: Set<String> = []
        for path in preferred + candidates {
            if seen.insert(path).inserted {
                selected.append(path)
                if selected.count >= limit {
                    break
                }
            }
        }
        return selected
    }

    private static func fetchFilesConcurrently(
        paths: [String],
        owner: String,
        repo: String,
        ref: String?,
        apiService: GitHubAPIService
    ) async -> [String: String] {
        guard !paths.isEmpty else { return [:] }
        return await withTaskGroup(of: (String, String?).self) { group in
            for path in paths {
                group.addTask {
                    let content = try? await apiService.fetchSourceFile(
                        owner: owner,
                        repo: repo,
                        path: path,
                        ref: ref,
                        maxBytes: maxSourceFileBytes
                    )
                    return (path, content)
                }
            }
            var result: [String: String] = [:]
            for await (path, content) in group {
                if let content, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    result[path] = content
                }
            }
            return result
        }
    }

    private static func shouldIncludePath(_ path: String) -> Bool {
        let segments = path.split(separator: "/").map(String.init)
        guard let fileName = segments.last else { return false }
        let lowerFileName = fileName.lowercased()

        for segment in segments.dropLast() {
            let lower = segment.lowercased()
            if excludedDirectoryNames.contains(lower) {
                return false
            }
            if excludedDirectorySuffixes.contains(where: { lower.hasSuffix($0) }) {
                return false
            }
        }

        if excludedFileNames.contains(lowerFileName) {
            return false
        }
        if lowerFileName.hasSuffix(".min.js") || lowerFileName.hasSuffix(".min.css") {
            return false
        }
        let ext = URL(fileURLWithPath: lowerFileName).pathExtension
        if !ext.isEmpty && excludedFileExtensions.contains(ext) {
            return false
        }
        return true
    }

    private static func isSecondaryPath(_ path: String) -> Bool {
        let segments = path.split(separator: "/").map { $0.lowercased() }
        for segment in segments.dropLast() where secondaryDirectoryNames.contains(segment) {
            return true
        }
        guard let fileName = segments.last else { return false }
        return fileName.contains(".test.")
            || fileName.contains(".spec.")
            || fileName.contains("_test.")
            || fileName.hasSuffix("tests.swift")
            || fileName.hasSuffix("test.swift")
    }

    private static func pathDepth(_ path: String) -> Int {
        path.reduce(0) { count, ch in ch == "/" ? count + 1 : count }
    }

    private static func normalizeLineEndings(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripThinkBlocks(_ input: String) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: #"<think>[\s\S]*?</think>"#,
            options: [.caseInsensitive]
        ) else {
            return input
        }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        return regex.stringByReplacingMatches(in: input, options: [], range: range, withTemplate: "")
    }

    private static func decodePathArray(from text: String) -> [String] {
        struct Wrapper: Decodable {
            let files: [String]?
            let paths: [String]?
        }

        if let data = text.data(using: .utf8) {
            if let array = try? JSONDecoder().decode([String].self, from: data) {
                return array
            }
            if let wrapper = try? JSONDecoder().decode(Wrapper.self, from: data),
               let items = wrapper.files ?? wrapper.paths {
                return items
            }
        }

        if let start = text.firstIndex(of: "["),
           let end = text.lastIndex(of: "]"),
           start <= end {
            let slice = String(text[start...end])
            if let data = slice.data(using: .utf8),
               let array = try? JSONDecoder().decode([String].self, from: data) {
                return array
            }
        }

        if let start = text.firstIndex(of: "{"),
           let end = text.lastIndex(of: "}"),
           start <= end {
            let slice = String(text[start...end])
            if let data = slice.data(using: .utf8),
               let wrapper = try? JSONDecoder().decode(Wrapper.self, from: data),
               let items = wrapper.files ?? wrapper.paths {
                return items
            }
        }

        return []
    }

    private static func normalizeCandidatePath(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "`\"'"))
        while cleaned.hasPrefix("./") {
            cleaned.removeFirst(2)
        }
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return cleaned
    }

    private static func stripHTMLCommentsOutsideFences(_ input: String) -> String {
        let lines = input.components(separatedBy: "\n")
        var result: [String] = []
        result.reserveCapacity(lines.count)
        var inFence = false
        var activeFenceMarker: Character?
        var inComment = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !inComment, let fenceMarker = detectFenceMarker(in: trimmed) {
                if !inFence {
                    inFence = true
                    activeFenceMarker = fenceMarker
                } else if activeFenceMarker == fenceMarker {
                    inFence = false
                    activeFenceMarker = nil
                }
                result.append(line)
                continue
            }

            if inFence {
                result.append(line)
                continue
            }

            var remaining = line
            var cleaned = ""
            while !remaining.isEmpty {
                if inComment {
                    if let endRange = remaining.range(of: "-->") {
                        inComment = false
                        remaining = String(remaining[endRange.upperBound...])
                    } else {
                        remaining = ""
                    }
                } else if let startRange = remaining.range(of: "<!--") {
                    cleaned += remaining[..<startRange.lowerBound]
                    let afterStart = remaining[startRange.upperBound...]
                    if let endRange = afterStart.range(of: "-->") {
                        remaining = String(afterStart[endRange.upperBound...])
                    } else {
                        inComment = true
                        remaining = ""
                    }
                } else {
                    cleaned += remaining
                    remaining = ""
                }
            }
            result.append(cleaned)
        }

        return result.joined(separator: "\n")
    }

    private static func detectFenceMarker(in trimmedLine: String) -> Character? {
        if trimmedLine.hasPrefix("```") { return "`" }
        if trimmedLine.hasPrefix("~~~") { return "~" }
        return nil
    }

    private static func isBadgeOnlyLine(_ trimmed: String) -> Bool {
        guard !trimmed.isEmpty else { return false }
        let lower = trimmed.lowercased()
        guard lower.contains("![") || lower.contains("<img") else { return false }
        guard badgeHostHints.contains(where: { lower.contains($0) }) else { return false }

        var stripped = trimmed
        let patterns = [
            #"\[!\[[^\]]*\]\([^\)]*\)\]\([^\)]*\)"#,
            #"!\[[^\]]*\]\([^\)]*\)"#,
            #"<img\b[^>]*>"#,
            #"<a\b[^>]*>|</a>"#,
            #"<p\b[^>]*>|</p>"#,
            #"<br\s*/?>"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(stripped.startIndex..<stripped.endIndex, in: stripped)
                stripped = regex.stringByReplacingMatches(in: stripped, options: [], range: range, withTemplate: "")
            }
        }
        return stripped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func collapseBlankLines(_ lines: [String]) -> String {
        var result: [String] = []
        result.reserveCapacity(lines.count)
        var consecutiveBlank = 0

        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                consecutiveBlank += 1
                if consecutiveBlank <= 1 {
                    result.append("")
                }
            } else {
                consecutiveBlank = 0
                result.append(line)
            }
        }
        return result.joined(separator: "\n")
    }

    private static func truncate(_ text: String, maxChars: Int) -> String {
        guard maxChars > 0, text.count > maxChars else { return text }
        let cutIndex = text.index(text.startIndex, offsetBy: maxChars)
        let prefix = text[..<cutIndex]
        let lowerBound = text.index(text.startIndex, offsetBy: Int(Double(maxChars) * 0.8))
        let safePrefix: Substring
        if let newlineIndex = prefix.lastIndex(of: "\n"), newlineIndex >= lowerBound {
            safePrefix = prefix[..<newlineIndex]
        } else {
            safePrefix = prefix
        }
        return safePrefix.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n[内容较长，已截断]"
    }

    static func stripDecorativeEmoji(_ raw: String) -> String {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var outputLines: [String] = []
        outputLines.reserveCapacity(lines.count)
        var inFence = false
        var activeFenceMarker: Character?

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let fenceMarker = detectFenceMarker(in: trimmed) {
                if !inFence {
                    inFence = true
                    activeFenceMarker = fenceMarker
                } else if activeFenceMarker == fenceMarker {
                    inFence = false
                    activeFenceMarker = nil
                }
                outputLines.append(line)
                continue
            }

            if inFence {
                outputLines.append(line)
            } else {
                outputLines.append(stripEmojiFromLine(line))
            }
        }

        return outputLines.joined(separator: "\n")
    }

    private static func stripEmojiFromLine(_ line: String) -> String {
        var result = ""
        result.reserveCapacity(line.count)
        var index = line.startIndex
        var inlineFenceLength = 0
        var skipNextSpace = false

        while index < line.endIndex {
            let ch = line[index]
            if ch == "`" {
                var end = index
                var count = 0
                while end < line.endIndex && line[end] == "`" {
                    count += 1
                    end = line.index(after: end)
                }
                if inlineFenceLength == 0 {
                    inlineFenceLength = count
                } else if inlineFenceLength == count {
                    inlineFenceLength = 0
                }
                result.append(contentsOf: line[index..<end])
                skipNextSpace = false
                index = end
                continue
            }

            if inlineFenceLength > 0 {
                result.append(ch)
                skipNextSpace = false
                index = line.index(after: index)
                continue
            }

            if skipNextSpace && ch == " " {
                skipNextSpace = false
                index = line.index(after: index)
                continue
            }
            skipNextSpace = false

            if ch.unicodeScalars.contains(where: { $0.value == 0x20E3 }) {
                for scalar in ch.unicodeScalars where scalar.value != 0x20E3 && scalar.value != 0xFE0F {
                    result.unicodeScalars.append(scalar)
                }
                index = line.index(after: index)
                continue
            }

            if isDecorativeEmoji(ch) {
                let prev = result.last
                skipNextSpace = (prev == nil || prev == " " || prev == "*" || prev == "_" || prev == "(" || prev == "[" || prev == "「")
                index = line.index(after: index)
                continue
            }

            result.append(ch)
            index = line.index(after: index)
        }

        return result
    }

    private static func isDecorativeEmoji(_ character: Character) -> Bool {
        if character.isASCII { return false }
        let scalars = Array(character.unicodeScalars)
        guard let first = scalars.first else { return false }
        if scalars.contains(where: { $0.properties.isEmojiPresentation }) {
            return true
        }
        if scalars.contains(where: { $0.value == 0xFE0F }) && scalars.contains(where: { $0.properties.isEmoji }) {
            return true
        }
        let value = first.value
        return (0x2600...0x27BF).contains(value) || (0x1F000...0x1FAFF).contains(value)
    }
}
