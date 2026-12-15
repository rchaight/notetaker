// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DesignKit",
    platforms: [.macOS("26.0"), .iOS("26.0")],
    products: [.library(name: "DesignKit", targets: ["DesignKit"])],
    targets: [
        .target(name: "DesignKit"),
        .testTarget(name: "DesignKitTests", dependencies: ["DesignKit"]),
    ]
)
