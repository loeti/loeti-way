// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "loeti-way",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "lw", targets: ["LoetiWayCLI"]),
        .library(name: "LoetiWayKit", targets: ["LoetiWayKit"]),
        .executable(name: "lb", targets: ["LoetiBenchCLI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.5.0"),
        .package(url: "https://github.com/jpsim/Yams.git", from: "6.4.1"),
        // Only for loeti-bench, never for loeti-way.
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", from: "1.0.0"),
    ],
    targets: [
        .target(
            name: "LoetiWayKit",
            dependencies: [.product(name: "Yams", package: "Yams")]
        ),
        .executableTarget(
            name: "LoetiWayCLI",
            dependencies: [
                "LoetiWayKit",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        .testTarget(
            name: "LoetiWayKitTests",
            dependencies: ["LoetiWayKit"]
        ),
        // loeti-bench takes requests from agents: never let it depend on LoetiWayKit (secrets).
        .target(
            name: "LoetiBenchKit",
            dependencies: [.product(name: "MCP", package: "swift-sdk")]
        ),
        .executableTarget(
            name: "LoetiBenchCLI",
            dependencies: [
                "LoetiBenchKit",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        .testTarget(
            name: "LoetiBenchKitTests",
            dependencies: [
                "LoetiBenchKit",
                .product(name: "MCP", package: "swift-sdk"),
            ]
        ),
    ]
)
