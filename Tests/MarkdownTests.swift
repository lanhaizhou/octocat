import Foundation
import Testing
@testable import OctocatCore

@Test @MainActor func markdownPreservesLiteralsAndResolvesLinks() async throws {
    let base = try #require(URL(string: "https://github.com/owner/repo/blob/main/docs/"))
    let blocks = await MarkdownParser.parse(#"""
    `<img>` and `&lt;` [介绍](../Intro.md)

    | File | OS |
    | --- | --- |
    | C:\src\a | A\|B |

    ```swift
    let text = "<tag>"
    ```
    """#, webBaseURL: base)
    #expect(blocks == [
        .paragraph(id: 0, text: "`<img>` and `&lt;` [介绍](https://github.com/owner/repo/blob/main/Intro.md)"),
        .table(id: 1, headers: ["File", "OS"], alignments: [.leading, .leading], rows: [[#"C:\src\a"#, "A|B"]]),
        .codeBlock(id: 2, language: "swift", code: #"let text = "<tag>""#)
    ])
}

@Test @MainActor func markdownHandlesImagesAndLists() async throws {
    let base = try #require(URL(string: "https://raw.githubusercontent.com/owner/repo/main/"))
    #expect(MarkdownParser.resolveImageURL("file:///tmp/image.png", rawBaseURL: base) == nil)
    #expect(MarkdownParser.resolveImageURL("img/logo.png", rawBaseURL: base)?.absoluteString ==
            "https://raw.githubusercontent.com/owner/repo/main/img/logo.png")
    let blocks = await MarkdownParser.parse("- [x] Done\n  - Sub\n1. Start")
    #expect(blocks == [.list(id: 0, items: [
        MarkdownListItem(id: 0, indent: 0, kind: .task(checked: true), text: "Done"),
        MarkdownListItem(id: 1, indent: 1, kind: .bullet, text: "Sub"),
        MarkdownListItem(id: 2, indent: 0, kind: .ordered(1), text: "Start")
    ])])
}
