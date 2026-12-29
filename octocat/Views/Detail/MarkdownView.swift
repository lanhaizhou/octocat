import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

enum MarkdownRenderStyle: Sendable, Equatable {
    case readme
    case editorial
}

struct MarkdownView: View {
    let blocks: [MarkdownBlock]
    var style: MarkdownRenderStyle = .readme

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: style == .editorial ? 10 : 12) {
            ForEach(blocks.enumerated(), id: \.element.id) { index, block in
                blockView(for: block, isFirst: index == 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Block Dispatch

    @ViewBuilder
    private func blockView(for block: MarkdownBlock, isFirst: Bool) -> some View {
        switch block {
        case .heading(_, let level, let text):
            headingView(level: level, text: text, isFirst: isFirst)

        case .paragraph(_, let text):
            inlineText(text)
                .font(.system(size: style == .editorial ? 15 : 14))
                .foregroundStyle(.primary)
                .lineSpacing(style == .editorial ? 5.5 : 4)
                .fixedSize(horizontal: false, vertical: true)

        case .codeBlock(_, let language, let code):
            MarkdownCodeBlockView(language: language, code: code)

        case .blockquote(_, let alert, let lines):
            blockquoteView(alert: alert, lines: lines)

        case .list(_, let items):
            listView(items: items)

        case .table(_, let headers, let alignments, let rows):
            tableView(headers: headers, alignments: alignments, rows: rows)

        case .image(_, let item):
            standaloneImageView(item: item)

        case .imageRow(_, let items):
            imageRowView(items: items)

        case .thematicBreak:
            Divider()
                .padding(.vertical, 4)
        }
    }

    // MARK: - Headings

    private func headingView(level: Int, text: String, isFirst: Bool) -> some View {
        let heading = headingStyle(for: level)
        let topPadding: CGFloat
        if isFirst {
            topPadding = 0
        } else if style == .editorial {
            topPadding = level <= 2 ? 18 : 12
        } else {
            topPadding = level <= 2 ? 6 : 3
        }
        return VStack(alignment: .leading, spacing: 6) {
            inlineText(text)
                .font(.system(size: heading.size, weight: heading.weight))
                .foregroundStyle(heading.color)
                .fixedSize(horizontal: false, vertical: true)

            if style == .readme && level <= 2 {
                Divider()
            }
        }
        .padding(.top, topPadding)
    }

    private func headingStyle(for level: Int) -> (size: CGFloat, weight: Font.Weight, color: Color) {
        if style == .editorial {
            switch level {
            case 1: return (18, .bold, .primary)
            case 2: return (16.5, .semibold, .primary)
            case 3: return (15, .semibold, .primary)
            default: return (14, .semibold, .primary)
            }
        }
        switch level {
        case 1: return (19, .bold, .primary)
        case 2: return (17, .bold, .primary)
        case 3: return (15.5, .semibold, .primary)
        case 4, 5: return (14, .semibold, .primary)
        default: return (13.5, .semibold, .secondary)
        }
    }

    // MARK: - Blockquote & GitHub Alerts

    private func blockquoteView(alert: MarkdownAlert?, lines: [String]) -> some View {
        let accentColor = alert.map(alertColor(for:)) ?? Color.secondary.opacity(0.45)

        return VStack(alignment: .leading, spacing: 6) {
            if let alert {
                Label(alert.title, systemImage: alert.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accentColor)
            }

            ForEach(lines.enumerated(), id: \.offset) { _, line in
                inlineText(line)
                    .font(.system(size: 13.5))
                    .foregroundStyle(alert == nil ? .secondary : .primary)
                    .lineSpacing(3.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, alert == nil ? 12 : 13)
        .padding(.trailing, alert == nil ? 2 : 10)
        .padding(.vertical, alert == nil ? 2 : 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if alert != nil {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(accentColor.opacity(0.08))
            }
        }
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(accentColor)
                .frame(width: 3)
                .padding(.vertical, alert == nil ? 2 : 6)
                .padding(.leading, alert == nil ? 2 : 0)
        }
    }

    private func alertColor(for alert: MarkdownAlert) -> Color {
        switch alert {
        case .note: return .blue
        case .tip: return .green
        case .important: return .purple
        case .warning: return .orange
        case .caution: return .red
        }
    }

    // MARK: - Lists

    private func listView(items: [MarkdownListItem]) -> some View {
        VStack(alignment: .leading, spacing: style == .editorial ? 8 : 6) {
            ForEach(items) { item in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    listMarker(for: item)
                    inlineText(item.text)
                        .font(.system(size: style == .editorial ? 15 : 14))
                        .foregroundStyle(.primary)
                        .lineSpacing(style == .editorial ? 4.5 : 3.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, CGFloat(min(item.indent, 4)) * 14)
            }
        }
    }

    @ViewBuilder
    private func listMarker(for item: MarkdownListItem) -> some View {
        switch item.kind {
        case .bullet:
            Text(item.indent > 0 ? "◦" : "•")
                .font(.system(size: style == .editorial ? 15 : 14, weight: .semibold))
                .foregroundStyle(style == .editorial ? Color.secondary.opacity(0.75) : .secondary)
                .frame(minWidth: 12, alignment: .center)

        case .ordered(let number):
            Text("\(number).")
                .font(.system(size: style == .editorial ? 14 : 13.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 18, alignment: .trailing)

        case .task(let checked):
            if style == .editorial {
                Text(item.indent > 0 ? "◦" : "•")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.secondary.opacity(0.75))
                    .frame(minWidth: 12, alignment: .center)
            } else {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 13))
                    .foregroundStyle(checked ? Color.green : .secondary)
                    .frame(minWidth: 16, alignment: .center)
            }
        }
    }

    // MARK: - Tables

    private func tableView(
        headers: [String],
        alignments: [MarkdownTableAlignment],
        rows: [[String]]
    ) -> some View {
        ScrollView(.horizontal, showsIndicators: true) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(headers.enumerated(), id: \.offset) { col, header in
                        inlineText(header)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(textAlignment(for: col, in: alignments))
                            .frame(maxWidth: .infinity, alignment: frameAlignment(for: col, in: alignments))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                    }
                }
                .background(Color.primary.opacity(0.06))

                ForEach(rows.enumerated(), id: \.offset) { rowIndex, row in
                    Divider()

                    GridRow {
                        ForEach(row.enumerated(), id: \.offset) { col, cell in
                            inlineText(cell)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(textAlignment(for: col, in: alignments))
                                .frame(maxWidth: .infinity, alignment: frameAlignment(for: col, in: alignments))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                        }
                    }
                    .background(rowIndex % 2 == 1 ? Color.primary.opacity(0.025) : Color.clear)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
            )
        }
    }

    private func frameAlignment(for column: Int, in alignments: [MarkdownTableAlignment]) -> Alignment {
        guard column < alignments.count else { return .leading }
        switch alignments[column] {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    private func textAlignment(for column: Int, in alignments: [MarkdownTableAlignment]) -> TextAlignment {
        guard column < alignments.count else { return .leading }
        switch alignments[column] {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    // MARK: - Images & Badges

    @ViewBuilder
    private func standaloneImageView(item: MarkdownImageItem) -> some View {
        if item.isBadgeOrSVG {
            badgePill(for: item)
        } else {
            let imageContent = AsyncImage(url: item.url) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 280, alignment: .leading)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                case .failure:
                    imageFallbackPill(for: item)

                case .empty:
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        if !item.alt.isEmpty {
                            Text(item.alt)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        Color.primary.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )

                @unknown default:
                    EmptyView()
                }
            }

            if let linkURL = item.linkURL {
                Button {
                    openURL(linkURL)
                } label: {
                    imageContent
                }
                .buttonStyle(.plain)
            } else {
                imageContent
            }
        }
    }

    private func imageRowView(items: [MarkdownImageItem]) -> some View {
        FlowLayout(spacing: 6, lineSpacing: 6) {
            ForEach(items) { item in
                if item.isBadgeOrSVG {
                    badgePill(for: item)
                } else {
                    compactRasterImage(for: item)
                }
            }
        }
    }

    private func compactRasterImage(for item: MarkdownImageItem) -> some View {
        let content = AsyncImage(url: item.url) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFit()
                    .frame(height: 22)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            case .failure:
                badgePillLabel(for: item)
            default:
                Color.primary.opacity(0.05)
                    .frame(width: 60, height: 22)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
        }

        return Group {
            if let target = item.linkURL {
                Button {
                    openURL(target)
                } label: {
                    content
                }
                .buttonStyle(.plain)
            } else {
                content
            }
        }
    }

    private func badgePill(for item: MarkdownImageItem) -> some View {
        let target = item.linkURL ?? item.url
        return Button {
            openURL(target)
        } label: {
            badgePillLabel(for: item)
        }
        .buttonStyle(.plain)
    }

    private func badgePillLabel(for item: MarkdownImageItem) -> some View {
        let title = item.alt.isEmpty ? (item.url.host ?? "链接") : item.alt
        return HStack(spacing: 4) {
            Image(systemName: item.linkURL != nil ? "link" : "tag")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
    }

    private func imageFallbackPill(for item: MarkdownImageItem) -> some View {
        let label = item.alt.isEmpty ? "查看图片" : item.alt
        return Button {
            openURL(item.linkURL ?? item.url)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "photo")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Text(label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                Color.primary.opacity(0.05),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Inline Attributed Text

    private func inlineText(_ raw: String) -> some View {
        Text(styledInlineAttributedString(from: raw))
            .textSelection(.enabled)
    }

    private func styledInlineAttributedString(from raw: String) -> AttributedString {
        guard var attributed = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) else {
            return AttributedString(raw)
        }

        for run in attributed.runs {
            let range = run.range
            if run.inlinePresentationIntent?.contains(.code) == true {
                attributed[range].font = .system(size: 12.5, design: .monospaced)
                attributed[range].backgroundColor = Color.primary.opacity(0.07)
            }
            if run.link != nil {
                attributed[range].foregroundColor = .blue
            }
        }

        return attributed
    }
}

// MARK: - Code Block Subview

private struct MarkdownCodeBlockView: View {
    let language: String?
    let code: String

    @State private var isCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language ?? "code")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    copyToPasteboard(code)
                    withAnimation(.easeInOut(duration: 0.15)) {
                        isCopied = true
                    }
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        withAnimation(.easeInOut(duration: 0.15)) {
                            isCopied = false
                        }
                    }
                } label: {
                    Label(isCopied ? "已复制" : "复制", systemImage: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isCopied ? Color.green : .secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.04))

            Divider()
                .opacity(0.6)

            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(
            Color.primary.opacity(0.05),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
        )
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
