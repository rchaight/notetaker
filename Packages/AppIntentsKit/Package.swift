// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AppIntentsKit",
    platforms: [.macOS("26.0"), .iOS("26.0")],
    products: [.library(name: "AppIntentsKit", targets: ["AppIntentsKit"])],
    dependencies: [
        .package(path: "../MarkdownKit"),
        .package(path: "../TaskEngine"),
    ],
    targets: [
        .target(name: "AppIntentsKit", dependencies: ["MarkdownKit", "TaskEngine"]),
        .testTarget(name: "AppIntentsKitTests", dependencies: ["AppIntentsKit"]),
    ]
)
