// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ArticleCard",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ArticleCardCore", targets: ["ArticleCardCore"]),
        .executable(name: "ArticleCardApp", targets: ["ArticleCardApp"]),
        .executable(name: "article-card", targets: ["article-card"]),
    ],
    dependencies: [
        // Pinned to an exact version on purpose. Update deliberately, never automatically.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        // Models + Services + the card template. No UI code.
        .target(
            name: "ArticleCardCore",
            path: "ArticleCard",
            exclude: ["App", "Views"],
            sources: ["Models", "Services"],
            resources: [.copy("Resources")]
        ),
        // The Mac app: entry point, menus, settings and views.
        .executableTarget(
            name: "ArticleCardApp",
            dependencies: ["ArticleCardCore", .product(name: "Sparkle", package: "Sparkle")],
            path: "ArticleCard",
            exclude: ["Models", "Services", "Resources"],
            sources: ["App", "Views"]
        ),
        // Optional command-line tool over the same pipeline.
        .executableTarget(
            name: "article-card",
            dependencies: ["ArticleCardCore"],
            path: "cli",
            exclude: ["article-card.md"]
        ),
        .testTarget(
            name: "ArticleCardTests",
            dependencies: ["ArticleCardCore"],
            path: "ArticleCardTests",
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v5]
)
