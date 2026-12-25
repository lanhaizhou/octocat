import Foundation

// MARK: - Markdown Block Model

enum MarkdownAlert: String, Sendable, Equatable {
    case note
    case tip
    case important
    case warning
    case caution

    var title: String {
        switch self {
        case .note: return "Note"
        case .tip: return "Tip"
        case .important: return "Important"
        case .warning: return "Warning"
        case .caution: return "Caution"
        }
    }

    var systemImage: String {
        switch self {
        case .note: return "info.circle.fill"
        case .tip: return "lightbulb.fill"
        case .important: return "exclamationmark.bubble.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .caution: return "exclamationmark.octagon.fill"
        }
    }
}

enum MarkdownListKind: Sendable, Equatable {
    case bullet
    case ordered(Int)
    case task(checked: Bool)
}

struct MarkdownListItem: Identifiable, Sendable, Equatable {
    let id: Int
    let indent: Int
    let kind: MarkdownListKind
    let text: String
}

enum MarkdownTableAlignment: Sendable, Equatable {
    case leading
    case center
    case trailing
}

struct MarkdownImageItem: Identifiable, Sendable, Equatable {
    let id: Int
    let alt: String
    let url: URL
    let linkURL: URL?
    let isBadgeOrSVG: Bool
}

enum MarkdownBlock: Identifiable, Sendable, Equatable {
    case heading(id: Int, level: Int, text: String)
    case paragraph(id: Int, text: String)
    case codeBlock(id: Int, language: String?, code: String)
    case blockquote(id: Int, alert: MarkdownAlert?, lines: [String])
    case list(id: Int, items: [MarkdownListItem])
    case table(id: Int, headers: [String], alignments: [MarkdownTableAlignment], rows: [[String]])
    case image(id: Int, item: MarkdownImageItem)
    case imageRow(id: Int, items: [MarkdownImageItem])
    case thematicBreak(id: Int)

    var id: Int {
        switch self {
        case .heading(let id, _, _),
             .paragraph(let id, _),
             .codeBlock(let id, _, _),
             .blockquote(let id, _, _),
             .list(let id, _),
             .table(let id, _, _, _),
             .image(let id, _),
             .imageRow(let id, _),
             .thematicBreak(let id):
            return id
        }
    }
}

// MARK: - Parser

nonisolated struct MarkdownParser: Sendable {
    private enum Segment {
        case text(String)
        case code(language: String?, code: String)
    }

    private struct RawImageToken {
        let alt: String
        let imageURLString: String
        let linkURLString: String?
    }

    @concurrent
    static func parse(
        _ rawMarkdown: String,
        rawBaseURL: URL? = nil,
        webBaseURL: URL? = nil
    ) async -> [MarkdownBlock] {
        let normalized = rawMarkdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let segments = splitByCodeFences(normalized)

        // First pass: strip comments & collect reference definitions across non-code segments
        var references: [String: String] = [:]
        var commentStrippedSegments: [Segment] = []
        commentStrippedSegments.reserveCapacity(segments.count)

        for segment in segments {
            switch segment {
            case .code:
                commentStrippedSegments.append(segment)
            case .text(let text):
                let withoutComments = stripHTMLComments(in: text)
                let withoutRefs = extractReferenceDefinitions(from: withoutComments, into: &references)
                commentStrippedSegments.append(.text(withoutRefs))
            }
        }

        // Second pass: normalize HTML & resolve reference links, then parse blocks
        var blocks: [MarkdownBlock] = []
        var nextBlockID = 0
        var nextItemID = 0

        func makeBlockID() -> Int {
            defer { nextBlockID += 1 }
            return nextBlockID
        }

        func makeItemID() -> Int {
            defer { nextItemID += 1 }
            return nextItemID
        }

        for segment in commentStrippedSegments {
            switch segment {
            case .code(let language, let code):
                let cleanLang = language?.trimmingCharacters(in: .whitespacesAndNewlines)
                blocks.append(
                    .codeBlock(
                        id: makeBlockID(),
                        language: (cleanLang?.isEmpty == false) ? cleanLang : nil,
                        code: code
                    )
                )

            case .text(let text):
                let preprocessed = preprocessHTMLAndEntities(in: text)
                let resolved = resolveReferences(in: preprocessed, references: references)
                let parsed = parseBlocks(
                    from: resolved,
                    rawBaseURL: rawBaseURL,
                    webBaseURL: webBaseURL,
                    nextBlockID: makeBlockID,
                    nextItemID: makeItemID
                )
                blocks.append(contentsOf: parsed)
            }
        }

        return blocks
    }

    private static func prepareInlineMarkdown(
        _ raw: String,
        webBaseURL: URL? = nil
    ) -> String {
        let withInlineImagesHandled = replaceInlineImagesWithLinks(in: raw)
        return resolveRelativeInlineLinks(in: withInlineImagesHandled, webBaseURL: webBaseURL)
    }

    // MARK: - Code Fence Splitting

    private static func splitByCodeFences(_ input: String) -> [Segment] {
        let lines = input.components(separatedBy: "\n")
        var segments: [Segment] = []
        var textBuffer: [String] = []
        var codeBuffer: [String] = []
        var activeFenceChar: Character?
        var activeFenceLength = 0
        var activeLanguage: String?

        func flushText() {
            guard !textBuffer.isEmpty else { return }
            segments.append(.text(textBuffer.joined(separator: "\n")))
            textBuffer.removeAll(keepingCapacity: true)
        }

        for line in lines {
            if let fenceChar = activeFenceChar {
                if isClosingFence(line, char: fenceChar, minLength: activeFenceLength) {
                    segments.append(.code(language: activeLanguage, code: codeBuffer.joined(separator: "\n")))
                    codeBuffer.removeAll(keepingCapacity: true)
                    activeFenceChar = nil
                    activeFenceLength = 0
                    activeLanguage = nil
                } else {
                    codeBuffer.append(line)
                }
            } else if let opening = parseOpeningFence(line) {
                flushText()
                activeFenceChar = opening.char
                activeFenceLength = opening.length
                activeLanguage = opening.language
            } else {
                textBuffer.append(line)
            }
        }

        if activeFenceChar != nil {
            segments.append(.code(language: activeLanguage, code: codeBuffer.joined(separator: "\n")))
        } else {
            flushText()
        }

        return segments
    }

    private static func parseOpeningFence(_ line: String) -> (char: Character, length: Int, language: String?)? {
        var leadingSpaces = 0
        var index = line.startIndex
        while index < line.endIndex, line[index] == " " {
            leadingSpaces += 1
            index = line.index(after: index)
        }
        guard leadingSpaces <= 3, index < line.endIndex else { return nil }

        let ch = line[index]
        guard ch == "`" || ch == "~" else { return nil }

        var count = 0
        while index < line.endIndex, line[index] == ch {
            count += 1
            index = line.index(after: index)
        }
        guard count >= 3 else { return nil }

        let info = String(line[index...]).trimmingCharacters(in: .whitespaces)
        // Per CommonMark, backtick info strings cannot contain backticks
        if ch == "`", info.contains("`") {
            return nil
        }
        let langToken = info.split(whereSeparator: { $0.isWhitespace }).first.map(String.init)
        return (ch, count, langToken)
    }

    private static func isClosingFence(_ line: String, char: Character, minLength: Int) -> Bool {
        var leadingSpaces = 0
        var index = line.startIndex
        while index < line.endIndex, line[index] == " " {
            leadingSpaces += 1
            index = line.index(after: index)
        }
        guard leadingSpaces <= 3 else { return false }

        var count = 0
        while index < line.endIndex, line[index] == char {
            count += 1
            index = line.index(after: index)
        }
        guard count >= minLength else { return false }

        let remainder = line[index...]
        return remainder.allSatisfy { $0 == " " || $0 == "\t" }
    }

    // MARK: - Comments & Reference Definitions

    private static func stripHTMLComments(in text: String) -> String {
        replaceRegex(pattern: "<!--[\\s\\S]*?-->", in: text, with: "")
    }

    private static func extractReferenceDefinitions(
        from text: String,
        into references: inout [String: String]
    ) -> String {
        let lines = text.components(separatedBy: "\n")
        var output: [String] = []
        output.reserveCapacity(lines.count)

        let pattern = "^\\s{0,3}\\[([^\\]]+)\\]:\\s*<?(\\S+?)>?(?:\\s+(?:\"[^\"]*\"|'[^']*'|\\([^)]*\\)))?\\s*$"
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text
        }

        for line in lines {
            let nsRange = NSRange(line.startIndex..<line.endIndex, in: line)
            if let match = regex.firstMatch(in: line, range: nsRange),
               let labelRange = Range(match.range(at: 1), in: line),
               let urlRange = Range(match.range(at: 2), in: line) {
                let label = String(line[labelRange]).trimmingCharacters(in: .whitespaces).lowercased()
                let url = String(line[urlRange]).trimmingCharacters(in: .whitespaces)
                if !label.isEmpty, !url.isEmpty {
                    references[label] = url
                    continue
                }
            }
            output.append(line)
        }

        return output.joined(separator: "\n")
    }

    // MARK: - HTML Preprocessing & Entities

    private static func preprocessHTMLAndEntities(in input: String) -> String {
        // Protect inline code spans so literal tags/entities inside `...` are untouched
        var placeholders: [String] = []
        var text = protectInlineCodeSpans(in: input, placeholders: &placeholders)

        // Convert Markdown autolinks <https://...> / <http://...> before HTML stripping
        text = replaceRegexWithClosure(
            pattern: "<(https?://[^\\s<>]+)>",
            in: text
        ) { groups in
            let url = groups[1]
            return "[\(url)](\(url))"
        }

        // Remove <source ...> elements (e.g. dark/light variants inside <picture>)
        text = replaceRegex(
            pattern: "<source\\b[^>]*>",
            in: text,
            with: "",
            options: [.caseInsensitive]
        )

        // Convert linked images: <a href="LINK"><img src="SRC" alt="ALT"></a>
        text = replaceRegexWithClosure(
            pattern: "<a\\b([^>]*)>\\s*<img\\b([^>]*)>\\s*</a>",
            in: text,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) { groups in
            let aAttrs = groups[1]
            let imgAttrs = groups[2]
            guard let src = extractHTMLAttribute("src", from: imgAttrs), !src.isEmpty else {
                return ""
            }
            let alt = extractHTMLAttribute("alt", from: imgAttrs) ?? ""
            if let href = extractHTMLAttribute("href", from: aAttrs), !href.isEmpty {
                return "[![\(alt)](\(src))](\(href))"
            }
            return "![\(alt)](\(src))"
        }

        // Convert standalone <img> tags
        text = replaceRegexWithClosure(
            pattern: "<img\\b([^>]*)>",
            in: text,
            options: [.caseInsensitive]
        ) { groups in
            let imgAttrs = groups[1]
            guard let src = extractHTMLAttribute("src", from: imgAttrs), !src.isEmpty else {
                return ""
            }
            let alt = extractHTMLAttribute("alt", from: imgAttrs) ?? ""
            return "![\(alt)](\(src))"
        }

        // Convert <h1..h6>...</h1..h6>
        text = replaceRegexWithClosure(
            pattern: "<h([1-6])\\b[^>]*>([\\s\\S]*?)</h\\1>",
            in: text,
            options: [.caseInsensitive]
        ) { groups in
            let level = Int(groups[1]) ?? 1
            let inner = stripRemainingHTMLTags(in: groups[2])
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !inner.isEmpty else { return "" }
            return "\n\n\(String(repeating: "#", count: level)) \(inner)\n\n"
        }

        // Convert <hr> and <br>
        text = replaceRegex(pattern: "<hr\\b[^>]*>", in: text, with: "\n\n---\n\n", options: [.caseInsensitive])
        text = replaceRegex(pattern: "<br\\s*/?>", in: text, with: "\n", options: [.caseInsensitive])

        // Convert <summary>...</summary>
        text = replaceRegexWithClosure(
            pattern: "<summary\\b[^>]*>([\\s\\S]*?)</summary>",
            in: text,
            options: [.caseInsensitive]
        ) { groups in
            let inner = stripRemainingHTMLTags(in: groups[1])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !inner.isEmpty else { return "" }
            return "\n\n**\(inner)**\n\n"
        }

        // Convert <a href="URL">TEXT</a>
        text = replaceRegexWithClosure(
            pattern: "<a\\b([^>]*)>([\\s\\S]*?)</a>",
            in: text,
            options: [.caseInsensitive]
        ) { groups in
            let attrs = groups[1]
            let rawInner = groups[2].trimmingCharacters(in: .whitespacesAndNewlines)
            let href = extractHTMLAttribute("href", from: attrs)
            if rawInner.isEmpty { return "" }
            if let href, !href.isEmpty {
                return "[\(rawInner)](\(href))"
            }
            return rawInner
        }

        // Convert inline formatting tags
        let inlineTagReplacements: [(tag: String, wrapper: String)] = [
            ("strong", "**"),
            ("b", "**"),
            ("em", "*"),
            ("i", "*"),
            ("code", "`"),
            ("kbd", "`"),
            ("del", "~~"),
            ("s", "~~")
        ]
        for (tag, wrapper) in inlineTagReplacements {
            text = replaceRegexWithClosure(
                pattern: "<\(tag)\\b[^>]*>([\\s\\S]*?)</\(tag)>",
                in: text,
                options: [.caseInsensitive]
            ) { groups in
                let inner = groups[1].trimmingCharacters(in: .whitespacesAndNewlines)
                return inner.isEmpty ? "" : "\(wrapper)\(inner)\(wrapper)"
            }
        }

        // Insert block boundaries for common container closing tags before stripping
        text = replaceRegex(
            pattern: "</(p|div|center|section|article|header|footer|details|table|tr|li|blockquote)>",
            in: text,
            with: "\n",
            options: [.caseInsensitive]
        )

        // Strip remaining HTML tags
        text = stripRemainingHTMLTags(in: text)

        // Decode HTML entities
        text = decodeHTMLEntities(in: text)

        // 一次恢复所有占位符，避免每个代码片段都扫描整篇文档。
        guard !placeholders.isEmpty else { return text }
        return replaceRegexWithClosure(pattern: "\u{0000}CODE([0-9]+)\u{0000}", in: text) { groups in
            guard let index = Int(groups[1]), placeholders.indices.contains(index) else { return groups[0] }
            return placeholders[index]
        }
    }

    private static func protectInlineCodeSpans(in input: String, placeholders: inout [String]) -> String {
        var result = ""
        result.reserveCapacity(input.count)
        var index = input.startIndex

        while index < input.endIndex {
            if input[index] == "`" {
                var tickEnd = index
                while tickEnd < input.endIndex, input[tickEnd] == "`" {
                    tickEnd = input.index(after: tickEnd)
                }
                let tickCount = input.distance(from: index, to: tickEnd)
                let delimiter = String(repeating: "`", count: tickCount)

                if let closeRange = findClosingBackticks(delimiter, in: input, startingAt: tickEnd) {
                    let span = String(input[index..<closeRange.upperBound])
                    let token = "\u{0000}CODE\(placeholders.count)\u{0000}"
                    placeholders.append(span)
                    result.append(token)
                    index = closeRange.upperBound
                    continue
                } else {
                    result.append(delimiter)
                    index = tickEnd
                    continue
                }
            }
            result.append(input[index])
            index = input.index(after: index)
        }

        return result
    }

    private static func findClosingBackticks(
        _ delimiter: String,
        in input: String,
        startingAt start: String.Index
    ) -> Range<String.Index>? {
        var searchStart = start
        while searchStart < input.endIndex,
              let candidate = input.range(of: delimiter, range: searchStart..<input.endIndex) {
            // Do not cross paragraph break
            if input[start..<candidate.lowerBound].contains("\n\n") {
                return nil
            }
            let beforeOK = candidate.lowerBound == input.startIndex
                || input[input.index(before: candidate.lowerBound)] != "`"
            let afterOK = candidate.upperBound == input.endIndex
                || input[candidate.upperBound] != "`"
            if beforeOK && afterOK {
                return candidate
            }
            searchStart = candidate.upperBound
        }
        return nil
    }

    private static func stripRemainingHTMLTags(in text: String) -> String {
        replaceRegex(
            pattern: "</?[A-Za-z][A-Za-z0-9-]*(?:\\s[^>]*)?/?>",
            in: text,
            with: ""
        )
    }

    private static func extractHTMLAttribute(_ name: String, from attributes: String) -> String? {
        let pattern = "\\b\(NSRegularExpression.escapedPattern(for: name))\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'=<>`]+))"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(attributes.startIndex..<attributes.endIndex, in: attributes)
        guard let match = regex.firstMatch(in: attributes, range: range) else {
            return nil
        }
        for group in 1...3 {
            if let r = Range(match.range(at: group), in: attributes) {
                return decodeHTMLEntities(in: String(attributes[r]).trimmingCharacters(in: .whitespaces))
            }
        }
        return nil
    }

    private static func decodeHTMLEntities(in text: String) -> String {
        guard text.contains("&") else { return text }
        var output = text
        let namedEntities: [(String, String)] = [
            ("&nbsp;", " "),
            ("&quot;", "\""),
            ("&#39;", "'"),
            ("&apos;", "'"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&mdash;", "—"),
            ("&ndash;", "–"),
            ("&hellip;", "…"),
            ("&copy;", "©"),
            ("&reg;", "®"),
            ("&trade;", "™"),
            ("&amp;", "&")
        ]
        for (entity, replacement) in namedEntities {
            output = output.replacingOccurrences(of: entity, with: replacement)
        }

        // Hex numeric entities &#xHHH;
        output = replaceRegexWithClosure(pattern: "&#[xX]([0-9A-Fa-f]+);", in: output) { groups in
            if let value = UInt32(groups[1], radix: 16), let scalar = Unicode.Scalar(value) {
                return String(scalar)
            }
            return groups[0]
        }

        // Decimal numeric entities &#NNN;
        output = replaceRegexWithClosure(pattern: "&#([0-9]+);", in: output) { groups in
            if let value = UInt32(groups[1]), let scalar = Unicode.Scalar(value) {
                return String(scalar)
            }
            return groups[0]
        }

        return output
    }

    // MARK: - Reference Link Resolution

    private static func resolveReferences(in input: String, references: [String: String]) -> String {
        guard !references.isEmpty else { return input }
        var text = input

        // [![alt][imgRef]][linkRef]
        text = replaceRegexWithClosure(
            pattern: "\\[!\\[([^\\]]*)\\]\\[([^\\]]*)\\]\\]\\[([^\\]]*)\\]",
            in: text
        ) { groups in
            let alt = groups[1]
            let imgKey = (groups[2].isEmpty ? alt : groups[2]).trimmingCharacters(in: .whitespaces).lowercased()
            let linkKey = groups[3].trimmingCharacters(in: .whitespaces).lowercased()
            guard let imgURL = references[imgKey] else { return groups[0] }
            if let linkURL = references[linkKey] {
                return "[![\(alt)](\(imgURL))](\(linkURL))"
            }
            return "![\(alt)](\(imgURL))"
        }

        // [![alt](imgUrl)][linkRef]
        text = replaceRegexWithClosure(
            pattern: "\\[!\\[([^\\]]*)\\]\\(([^)]+)\\)\\]\\[([^\\]]*)\\]",
            in: text
        ) { groups in
            let alt = groups[1]
            let imgURL = groups[2]
            let linkKey = (groups[3].isEmpty ? alt : groups[3]).trimmingCharacters(in: .whitespaces).lowercased()
            guard let linkURL = references[linkKey] else { return groups[0] }
            return "[![\(alt)](\(imgURL))](\(linkURL))"
        }

        // [![alt][imgRef]](linkUrl)
        text = replaceRegexWithClosure(
            pattern: "\\[!\\[([^\\]]*)\\]\\[([^\\]]*)\\]\\]\\(([^)]+)\\)",
            in: text
        ) { groups in
            let alt = groups[1]
            let imgKey = (groups[2].isEmpty ? alt : groups[2]).trimmingCharacters(in: .whitespaces).lowercased()
            let linkURL = groups[3]
            guard let imgURL = references[imgKey] else { return groups[0] }
            return "[![\(alt)](\(imgURL))](\(linkURL))"
        }

        // ![alt][ref] or ![alt][]
        text = replaceRegexWithClosure(
            pattern: "!\\[([^\\]]*)\\]\\[([^\\]]*)\\]",
            in: text
        ) { groups in
            let alt = groups[1]
            let key = (groups[2].isEmpty ? alt : groups[2]).trimmingCharacters(in: .whitespaces).lowercased()
            guard let url = references[key] else { return groups[0] }
            return "![\(alt)](\(url))"
        }

        // [text][ref] or [text][]
        text = replaceRegexWithClosure(
            pattern: "(?<!!)\\[([^\\]]+)\\]\\[([^\\]]*)\\]",
            in: text
        ) { groups in
            let label = groups[1]
            let key = (groups[2].isEmpty ? label : groups[2]).trimmingCharacters(in: .whitespaces).lowercased()
            guard let url = references[key] else { return groups[0] }
            return "[\(label)](\(url))"
        }

        return text
    }

    // MARK: - Block Parsing

    private static func parseBlocks(
        from text: String,
        rawBaseURL: URL?,
        webBaseURL: URL?,
        nextBlockID: () -> Int,
        nextItemID: () -> Int
    ) -> [MarkdownBlock] {
        let lines = text.components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var pendingBadgeRow: [MarkdownImageItem] = []
        var i = 0

        func flushPendingBadges() {
            guard !pendingBadgeRow.isEmpty else { return }
            blocks.append(.imageRow(id: nextBlockID(), items: pendingBadgeRow))
            pendingBadgeRow.removeAll(keepingCapacity: true)
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Blank line
            if trimmed.isEmpty {
                i += 1
                continue
            }

            // Setext heading (current line + next line of === or ---)
            if i + 1 < lines.count,
               let level = parseSetextUnderline(lines[i + 1]),
               !isSpecialBlockStart(line, nextLine: lines[i + 1]) {
                flushPendingBadges()
                let headingText = prepareInlineMarkdown(trimmed, webBaseURL: webBaseURL)
                blocks.append(.heading(id: nextBlockID(), level: level, text: headingText))
                i += 2
                continue
            }

            // ATX heading
            if let (level, headingText) = parseATXHeading(line) {
                flushPendingBadges()
                blocks.append(
                    .heading(
                        id: nextBlockID(),
                        level: level,
                        text: prepareInlineMarkdown(headingText, webBaseURL: webBaseURL)
                    )
                )
                i += 1
                continue
            }

            // Thematic break
            if isThematicBreak(line) {
                flushPendingBadges()
                blocks.append(.thematicBreak(id: nextBlockID()))
                i += 1
                continue
            }

            // Standalone image / badge line
            if let tokens = parseStandaloneImageLine(trimmed) {
                let items = tokens.compactMap { token -> MarkdownImageItem? in
                    guard let imageURL = resolveImageURL(token.imageURLString, rawBaseURL: rawBaseURL) else {
                        return nil
                    }
                    let linkURL = token.linkURLString.flatMap { resolveLinkURL($0, webBaseURL: webBaseURL) }
                    return MarkdownImageItem(
                        id: nextItemID(),
                        alt: token.alt.trimmingCharacters(in: .whitespacesAndNewlines),
                        url: imageURL,
                        linkURL: linkURL,
                        isBadgeOrSVG: isBadgeOrSVGURL(imageURL)
                    )
                }

                if !items.isEmpty {
                    let shouldGroupAsRow = items.count > 1 || items.allSatisfy(\.isBadgeOrSVG)
                    if shouldGroupAsRow {
                        pendingBadgeRow.append(contentsOf: items)
                    } else {
                        flushPendingBadges()
                        for item in items {
                            blocks.append(.image(id: nextBlockID(), item: item))
                        }
                    }
                    i += 1
                    continue
                }
            }

            // Any non-image block flushes accumulated badge rows
            flushPendingBadges()

            // GFM Table
            if i + 1 < lines.count,
               line.contains("|"),
               let alignments = parseTableSeparator(lines[i + 1]) {
                let headers = parseTableRow(line)
                let columnCount = max(headers.count, alignments.count)
                let normalizedHeaders = normalizeRow(headers, count: columnCount)
                    .map { prepareInlineMarkdown($0, webBaseURL: webBaseURL) }
                let normalizedAlignments = alignments + Array(
                    repeating: .leading,
                    count: max(0, columnCount - alignments.count)
                )

                var rows: [[String]] = []
                i += 2
                while i < lines.count {
                    let rowLine = lines[i]
                    let rowTrimmed = rowLine.trimmingCharacters(in: .whitespaces)
                    if rowTrimmed.isEmpty || !rowTrimmed.contains("|") {
                        break
                    }
                    let cells = normalizeRow(parseTableRow(rowLine), count: columnCount)
                        .map { prepareInlineMarkdown($0, webBaseURL: webBaseURL) }
                    rows.append(cells)
                    i += 1
                }

                blocks.append(
                    .table(
                        id: nextBlockID(),
                        headers: normalizedHeaders,
                        alignments: normalizedAlignments,
                        rows: rows
                    )
                )
                continue
            }

            // Blockquote / GitHub Alert
            if isBlockquoteLine(line) {
                var quoteLines: [String] = []
                while i < lines.count, isBlockquoteLine(lines[i]) {
                    quoteLines.append(stripBlockquotePrefix(lines[i]))
                    i += 1
                }
                let (alert, bodyLines) = extractAlert(from: quoteLines)
                let preparedLines = bodyLines
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .map { prepareInlineMarkdown($0, webBaseURL: webBaseURL) }
                blocks.append(.blockquote(id: nextBlockID(), alert: alert, lines: preparedLines))
                continue
            }

            // List (task, bullet, ordered)
            if parseListLine(line) != nil {
                var items: [MarkdownListItem] = []
                while i < lines.count {
                    let currentLine = lines[i]
                    if let parsedItem = parseListLine(currentLine) {
                        items.append(
                            MarkdownListItem(
                                id: nextItemID(),
                                indent: parsedItem.indent,
                                kind: parsedItem.kind,
                                text: parsedItem.text
                            )
                        )
                        i += 1
                    } else if currentLine.trimmingCharacters(in: .whitespaces).isEmpty {
                        // Allow single blank line between list items of the same list family
                        if i + 1 < lines.count,
                           let nextItem = parseListLine(lines[i + 1]),
                           let lastKind = items.last?.kind,
                           isSameListFamily(lastKind, nextItem.kind) {
                            i += 1
                            continue
                        }
                        break
                    } else if isIndentedContinuation(currentLine), !items.isEmpty {
                        let last = items.removeLast()
                        let appended = last.text + " " + currentLine.trimmingCharacters(in: .whitespaces)
                        items.append(
                            MarkdownListItem(
                                id: last.id,
                                indent: last.indent,
                                kind: last.kind,
                                text: appended
                            )
                        )
                        i += 1
                    } else {
                        break
                    }
                }
                let preparedItems = items.map { item in
                    MarkdownListItem(
                        id: item.id,
                        indent: item.indent,
                        kind: item.kind,
                        text: prepareInlineMarkdown(item.text, webBaseURL: webBaseURL)
                    )
                }
                blocks.append(.list(id: nextBlockID(), items: preparedItems))
                continue
            }

            // Paragraph
            var paragraphLines: [String] = [trimmed]
            i += 1
            while i < lines.count {
                let next = lines[i]
                let nextTrimmed = next.trimmingCharacters(in: .whitespaces)
                if nextTrimmed.isEmpty {
                    break
                }
                let lookahead = i + 1 < lines.count ? lines[i + 1] : nil
                if isSpecialBlockStart(next, nextLine: lookahead) || parseStandaloneImageLine(nextTrimmed) != nil {
                    break
                }
                if let lookahead, parseSetextUnderline(lookahead) != nil {
                    break
                }
                paragraphLines.append(nextTrimmed)
                i += 1
            }

            let joined = paragraphLines.joined(separator: "\n")
            let prepared = prepareInlineMarkdown(joined, webBaseURL: webBaseURL)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !prepared.isEmpty {
                blocks.append(.paragraph(id: nextBlockID(), text: prepared))
            }
        }

        flushPendingBadges()
        return blocks
    }

    private static func isSpecialBlockStart(_ line: String, nextLine: String?) -> Bool {
        if parseATXHeading(line) != nil { return true }
        if isThematicBreak(line) { return true }
        if isBlockquoteLine(line) { return true }
        if parseListLine(line) != nil { return true }
        if let nextLine, line.contains("|"), parseTableSeparator(nextLine) != nil { return true }
        return false
    }

    // MARK: - Block Recognizers

    private static func parseATXHeading(_ line: String) -> (Int, String)? {
        let trimmed = line.drop(while: { $0 == " " })
        let leadingSpaces = line.count - trimmed.count
        guard leadingSpaces <= 3 else { return nil }

        var level = 0
        var idx = trimmed.startIndex
        while idx < trimmed.endIndex, trimmed[idx] == "#" {
            level += 1
            idx = trimmed.index(after: idx)
        }
        guard (1...6).contains(level) else { return nil }
        guard idx < trimmed.endIndex, trimmed[idx] == " " || trimmed[idx] == "\t" else {
            return nil
        }

        var content = String(trimmed[idx...]).trimmingCharacters(in: .whitespaces)
        // Strip optional trailing ATX closing hashes preceded by whitespace
        content = replaceRegex(pattern: "\\s+#+\\s*$", in: content, with: "")
            .trimmingCharacters(in: .whitespaces)
        guard !content.isEmpty else { return nil }
        return (level, content)
    }

    private static func parseSetextUnderline(_ line: String) -> Int? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.allSatisfy({ $0 == "=" }), trimmed.count >= 1 {
            return 1
        }
        if trimmed.allSatisfy({ $0 == "-" }), trimmed.count >= 2 {
            return 2
        }
        return nil
    }

    private static func isThematicBreak(_ line: String) -> Bool {
        let stripped = line.filter { $0 != " " && $0 != "\t" }
        guard stripped.count >= 3 else { return false }
        return stripped.allSatisfy({ $0 == "-" })
            || stripped.allSatisfy({ $0 == "*" })
            || stripped.allSatisfy({ $0 == "_" })
    }

    private static func isBlockquoteLine(_ line: String) -> Bool {
        let trimmed = line.drop(while: { $0 == " " })
        let leadingSpaces = line.count - trimmed.count
        return leadingSpaces <= 3 && trimmed.first == ">"
    }

    private static func stripBlockquotePrefix(_ line: String) -> String {
        var trimmed = line.drop(while: { $0 == " " })
        if trimmed.first == ">" {
            trimmed = trimmed.dropFirst()
        }
        if trimmed.first == " " {
            trimmed = trimmed.dropFirst()
        }
        return String(trimmed)
    }

    private static func extractAlert(from lines: [String]) -> (MarkdownAlert?, [String]) {
        guard let first = lines.first else { return (nil, lines) }
        let trimmed = first.trimmingCharacters(in: .whitespaces)
        let pattern = "^\\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\\]\\s*(.*)$"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return (nil, lines)
        }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        guard let match = regex.firstMatch(in: trimmed, range: range),
              let kindRange = Range(match.range(at: 1), in: trimmed),
              let alert = MarkdownAlert(rawValue: String(trimmed[kindRange]).lowercased())
        else {
            return (nil, lines)
        }

        var remaining = Array(lines.dropFirst())
        if let restRange = Range(match.range(at: 2), in: trimmed) {
            let rest = String(trimmed[restRange]).trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty {
                remaining.insert(rest, at: 0)
            }
        }
        return (alert, remaining)
    }

    private static let taskItemRegex = try? NSRegularExpression(pattern: "^(\\s*)([-*+])\\s+\\[([ xX])\\]\\s+(.*)$")
    private static let bulletItemRegex = try? NSRegularExpression(pattern: "^(\\s*)([-*+])\\s+(.*)$")
    private static let orderedItemRegex = try? NSRegularExpression(pattern: "^(\\s*)(\\d+)[.)]\\s+(.*)$")

    private static func parseListLine(_ line: String) -> (indent: Int, kind: MarkdownListKind, text: String)? {
        let nsRange = NSRange(line.startIndex..<line.endIndex, in: line)

        // Task list item
        if let match = taskItemRegex?.firstMatch(in: line, range: nsRange),
           let indentRange = Range(match.range(at: 1), in: line),
           let stateRange = Range(match.range(at: 3), in: line),
           let textRange = Range(match.range(at: 4), in: line) {
            let spaces = countIndentSpaces(String(line[indentRange]))
            let checked = line[stateRange].lowercased() == "x"
            return (min(spaces / 2, 6), .task(checked: checked), String(line[textRange]))
        }

        // Bullet list item
        if let match = bulletItemRegex?.firstMatch(in: line, range: nsRange),
           let indentRange = Range(match.range(at: 1), in: line),
           let textRange = Range(match.range(at: 3), in: line) {
            let spaces = countIndentSpaces(String(line[indentRange]))
            return (min(spaces / 2, 6), .bullet, String(line[textRange]))
        }

        // Ordered list item
        if let match = orderedItemRegex?.firstMatch(in: line, range: nsRange),
           let indentRange = Range(match.range(at: 1), in: line),
           let numberRange = Range(match.range(at: 2), in: line),
           let textRange = Range(match.range(at: 3), in: line) {
            let spaces = countIndentSpaces(String(line[indentRange]))
            let number = Int(line[numberRange]) ?? 1
            return (min(spaces / 2, 6), .ordered(number), String(line[textRange]))
        }

        return nil
    }

    private static func isIndentedContinuation(_ line: String) -> Bool {
        line.hasPrefix("  ") || line.hasPrefix("\t")
    }

    private static func isSameListFamily(_ lhs: MarkdownListKind, _ rhs: MarkdownListKind) -> Bool {
        switch (lhs, rhs) {
        case (.ordered, .ordered):
            return true
        case (.bullet, .bullet), (.bullet, .task), (.task, .bullet), (.task, .task):
            return true
        default:
            return false
        }
    }

    private static func countIndentSpaces(_ prefix: String) -> Int {
        prefix.reduce(0) { total, ch in
            total + (ch == "\t" ? 4 : 1)
        }
    }

    // MARK: - Table Parsing

    private static func parseTableSeparator(_ line: String) -> [MarkdownTableAlignment]? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") || trimmed.contains("-") else { return nil }
        let cells = parseTableRow(trimmed)
        guard !cells.isEmpty else { return nil }

        guard let regex = try? NSRegularExpression(pattern: "^:?-{1,}:?$") else { return nil }
        var alignments: [MarkdownTableAlignment] = []
        alignments.reserveCapacity(cells.count)

        for cell in cells {
            let compact = cell.trimmingCharacters(in: .whitespaces)
            let range = NSRange(compact.startIndex..<compact.endIndex, in: compact)
            guard regex.firstMatch(in: compact, range: range) != nil else {
                return nil
            }
            let startsColon = compact.hasPrefix(":")
            let endsColon = compact.hasSuffix(":")
            if startsColon && endsColon {
                alignments.append(.center)
            } else if endsColon {
                alignments.append(.trailing)
            } else {
                alignments.append(.leading)
            }
        }
        return alignments
    }

    private static func parseTableRow(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") {
            trimmed.removeFirst()
        }
        if trimmed.hasSuffix("|"), !trimmed.hasSuffix("\\|") {
            trimmed.removeLast()
        }

        var cells: [String] = []
        var current = ""
        var escaped = false

        for ch in trimmed {
            if escaped {
                if ch != "|" { current.append("\\") }
                current.append(ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
        }
        if escaped { current.append("\\") }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func normalizeRow(_ cells: [String], count: Int) -> [String] {
        if cells.count >= count {
            return Array(cells.prefix(count))
        }
        return cells + Array(repeating: "", count: count - cells.count)
    }

    // MARK: - Image / Badge Parsing & URL Resolution

    private static func parseStandaloneImageLine(_ trimmedLine: String) -> [RawImageToken]? {
        guard trimmedLine.contains("![") else { return nil }

        let pattern = "(?:\\[!\\[([^\\]]*)\\]\\(([^\\s)]+)(?:\\s+[\"'][^\"']*[\"'])?\\)\\]\\(([^\\s)]+)\\))|(?:!\\[([^\\]]*)\\]\\(([^\\s)]+)(?:\\s+[\"'][^\"']*[\"'])?\\))"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }

        let nsRange = NSRange(trimmedLine.startIndex..<trimmedLine.endIndex, in: trimmedLine)
        let matches = regex.matches(in: trimmedLine, range: nsRange)
        guard !matches.isEmpty else { return nil }

        // Ensure line contains only matched image tokens and whitespace/separators
        var cursor = trimmedLine.startIndex
        var tokens: [RawImageToken] = []

        for match in matches {
            guard let fullRange = Range(match.range, in: trimmedLine) else { return nil }
            let between = trimmedLine[cursor..<fullRange.lowerBound]
            if !isImageRowSeparator(between) { return nil }

            if let altRange = Range(match.range(at: 1), in: trimmedLine),
               let imgRange = Range(match.range(at: 2), in: trimmedLine),
               let linkRange = Range(match.range(at: 3), in: trimmedLine) {
                tokens.append(
                    RawImageToken(
                        alt: String(trimmedLine[altRange]),
                        imageURLString: String(trimmedLine[imgRange]),
                        linkURLString: String(trimmedLine[linkRange])
                    )
                )
            } else if let altRange = Range(match.range(at: 4), in: trimmedLine),
                      let imgRange = Range(match.range(at: 5), in: trimmedLine) {
                tokens.append(
                    RawImageToken(
                        alt: String(trimmedLine[altRange]),
                        imageURLString: String(trimmedLine[imgRange]),
                        linkURLString: nil
                    )
                )
            } else {
                return nil
            }

            cursor = fullRange.upperBound
        }

        let trailing = trimmedLine[cursor...]
        guard isImageRowSeparator(trailing) else { return nil }
        return tokens
    }

    private static func isImageRowSeparator(_ substring: Substring) -> Bool {
        substring.allSatisfy { $0.isWhitespace || $0 == "|" || $0 == "·" || $0 == "•" }
    }

    static func resolveImageURL(_ rawURLString: String, rawBaseURL: URL?) -> URL? {
        let trimmed = rawURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.lowercased().hasPrefix("data:") else {
            return nil
        }

        var resolved: URL?
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            resolved = URL(string: trimmed)
        } else if let rawBaseURL {
            resolved = URL(string: trimmed, relativeTo: rawBaseURL)?.absoluteURL
        }

        guard let url = resolved, let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), url.host != nil else { return nil }
        return rewriteGitHubBlobToRaw(url)
    }

    static func resolveLinkURL(_ rawURLString: String, webBaseURL: URL?) -> URL? {
        let trimmed = rawURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return nil }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") || trimmed.hasPrefix("mailto:") {
            return URL(string: trimmed)
        }
        guard let webBaseURL else { return nil }
        return URL(string: trimmed, relativeTo: webBaseURL)?.standardized.absoluteURL
    }

    static func rewriteGitHubBlobToRaw(_ url: URL) -> URL {
        guard let host = url.host?.lowercased(), host == "github.com" else {
            return url
        }
        let components = url.pathComponents
        // ["/", owner, repo, "blob", ref, ...path]
        guard components.count >= 6, components[3] == "blob" else {
            return url
        }
        var rawComponents = URLComponents()
        rawComponents.scheme = "https"
        rawComponents.host = "raw.githubusercontent.com"
        let owner = components[1]
        let repo = components[2]
        let rest = components[4...].joined(separator: "/")
        rawComponents.path = "/\(owner)/\(repo)/\(rest)"
        rawComponents.query = url.query
        return rawComponents.url ?? url
    }

    static func isBadgeOrSVGURL(_ url: URL) -> Bool {
        let pathLower = url.path.lowercased()
        let hostLower = (url.host ?? "").lowercased()
        let fullLower = url.absoluteString.lowercased()

        if pathLower.hasSuffix(".svg") || fullLower.contains(".svg?") {
            return true
        }
        let badgeHosts = [
            "shields.io",
            "badgen.net",
            "codecov.io",
            "travis-ci.org",
            "travis-ci.com",
            "circleci.com",
            "david-dm.org",
            "coveralls.io",
            "badge.fury.io",
            "api.star-history.com"
        ]
        if badgeHosts.contains(where: { hostLower == $0 || hostLower.hasSuffix("." + $0) }) {
            return true
        }
        if pathLower.contains("/badge") || pathLower.contains("/workflows/") {
            return true
        }
        return false
    }

    // MARK: - Inline Normalization

    private static func replaceInlineImagesWithLinks(in text: String) -> String {
        guard text.contains("![") else { return text }
        var result = text

        // Linked inline image: [![alt](img)](link) -> [alt](link) or ""
        result = replaceRegexWithClosure(
            pattern: "\\[!\\[([^\\]]*)\\]\\([^)]+\\)\\]\\(([^)]+)\\)",
            in: result
        ) { groups in
            let alt = groups[1].trimmingCharacters(in: .whitespacesAndNewlines)
            let link = groups[2].trimmingCharacters(in: .whitespacesAndNewlines)
            return alt.isEmpty ? "" : "[\(alt)](\(link))"
        }

        // Plain inline image: ![alt](img) -> [alt](img) or ""
        result = replaceRegexWithClosure(
            pattern: "!\\[([^\\]]*)\\]\\(([^)]+)\\)",
            in: result
        ) { groups in
            let alt = groups[1].trimmingCharacters(in: .whitespacesAndNewlines)
            let img = groups[2].trimmingCharacters(in: .whitespacesAndNewlines)
            return alt.isEmpty ? "" : "[\(alt)](\(img))"
        }

        return result
    }

    private static func resolveRelativeInlineLinks(in text: String, webBaseURL: URL?) -> String {
        guard let webBaseURL, text.contains("](") else { return text }
        return replaceRegexWithClosure(
            pattern: "\\[([^\\]]+)\\]\\(([^\\s)]+)\\)",
            in: text
        ) { groups in
            let label = groups[1]
            let rawURL = groups[2]
            if rawURL.hasPrefix("http://") || rawURL.hasPrefix("https://") || rawURL.hasPrefix("mailto:") || rawURL.hasPrefix("#") {
                return groups[0]
            }
            if let resolved = URL(string: rawURL, relativeTo: webBaseURL)?.standardized.absoluteURL {
                return "[\(label)](\(resolved.absoluteString))"
            }
            return groups[0]
        }
    }

    // MARK: - Regex Helpers

    private static func replaceRegex(
        pattern: String,
        in input: String,
        with template: String,
        options: NSRegularExpression.Options = []
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return input
        }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        return regex.stringByReplacingMatches(in: input, range: range, withTemplate: template)
    }

    private static func replaceRegexWithClosure(
        pattern: String,
        in input: String,
        options: NSRegularExpression.Options = [],
        transform: ([String]) -> String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return input
        }
        let nsString = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: nsString.length))
        guard !matches.isEmpty else { return input }

        let result = NSMutableString(string: input)
        for match in matches.reversed() {
            var groups: [String] = []
            groups.reserveCapacity(match.numberOfRanges)
            for idx in 0..<match.numberOfRanges {
                let r = match.range(at: idx)
                if r.location != NSNotFound {
                    groups.append(nsString.substring(with: r))
                } else {
                    groups.append("")
                }
            }
            let replacement = transform(groups)
            result.replaceCharacters(in: match.range, with: replacement)
        }
        return result as String
    }
}
