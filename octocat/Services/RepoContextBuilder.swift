import Foundation

struct RepoAIContext: Equatable, Sendable {
    let promptText: String
    let usedFallbackManifests: Bool
    let readmeCharacterCount: Int
}

enum RepoContextBuilder {
    static let maxReadmeCharacters = 12_000
    static let minimumMeaningfulReadmeCharacters = 200
    static let maxManifestFiles = 2
    static let maxManifestCharacters = 3_500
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
        let rawReadme: String?
        if let primaryReadmeMarkdown {
            rawReadme = primaryReadmeMarkdown
        } else {
            rawReadme = try? await apiService.fetchReadme(
                owner: repository.owner.login,
                repo: repository.name
            )?.markdown
        }

        let cleanedReadme = rawReadme.map { cleanMarkdown($0, maxChars: maxReadmeCharacters) } ?? ""
        var sections: [String] = [formatMetadata(repository)]

        if !cleanedReadme.isEmpty {
            sections.append("## README\n\(cleanedReadme)")
        } else {
            sections.append("## README\n（该仓库暂无可用 README）")
        }

        var usedFallbackManifests = false
        if cleanedReadme.count < minimumMeaningfulReadmeCharacters {
            let entries = (try? await apiService.fetchRepositoryRootContents(
                owner: repository.owner.login,
                repo: repository.name
            )) ?? []

            let sortedEntries = entries.sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory {
                    return lhs.isDirectory
                }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }

            if !sortedEntries.isEmpty {
                usedFallbackManifests = true
                let preview = sortedEntries.prefix(40).map { entry in
                    entry.isDirectory ? "- \(entry.name)/" : "- \(entry.name)"
                }.joined(separator: "\n")
                sections.append("## 根目录文件结构\n\(preview)")

                let matchedManifests = selectPriorityManifests(from: sortedEntries)
                for manifest in matchedManifests {
                    if let content = try? await apiService.fetchTextFile(
                        owner: repository.owner.login,
                        repo: repository.name,
                        path: manifest.path
                    ) {
                        let trimmed = truncate(
                            content.replacingOccurrences(of: "\r\n", with: "\n")
                                .replacingOccurrences(of: "\r", with: "\n")
                                .trimmingCharacters(in: .whitespacesAndNewlines),
                            maxChars: maxManifestCharacters
                        )
                        if !trimmed.isEmpty {
                            sections.append("## 关键清单文件：\(manifest.path)\n```\n\(trimmed)\n```")
                        }
                    }
                }
            }
        }

        return RepoAIContext(
            promptText: sections.joined(separator: "\n\n"),
            usedFallbackManifests: usedFallbackManifests,
            readmeCharacterCount: cleanedReadme.count
        )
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

    private static func selectPriorityManifests(from entries: [RepositoryContentEntry]) -> [RepositoryContentEntry] {
        let files = entries.filter(\.isFile)
        var selected: [RepositoryContentEntry] = []
        for targetName in priorityManifestNames {
            if let match = files.first(where: { $0.name.caseInsensitiveCompare(targetName) == .orderedSame }) {
                selected.append(match)
                if selected.count >= maxManifestFiles {
                    break
                }
            }
        }
        return selected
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
}
