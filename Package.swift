// swift-tools-version: 6.2
import PackageDescription

// 用 SwiftPM 独立测试业务逻辑。应用及资源仍由 Xcode 工程构建。
let package = Package(
    name: "OctocatCore",
    platforms: [.macOS("27.2.1")],
    targets: [
        .target(
            name: "OctocatCore",
            path: "octocat",
            exclude: [
                "AppIcon.icon", "Assets.xcassets", "ContentView.swift", "MyApp.swift",
                "Views/AI", "Views/Auth", "Views/Components", "Views/Feed", "Views/Profile", "Views/Ranking",
                "Views/Detail/MarkdownView.swift", "Views/Detail/RepoDetailView.swift"
            ],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "OctocatCoreTests", dependencies: ["OctocatCore"], path: "Tests")
    ],
    swiftLanguageModes: [.v5]
)
