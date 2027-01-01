// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "gemini-review",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "GeminiReviewCore"),
        .executableTarget(
            name: "gemini-review",
            dependencies: ["GeminiReviewCore"]
        ),
        .testTarget(
            name: "GeminiReviewCoreTests",
            dependencies: ["GeminiReviewCore"]
        ),
    ]
)
