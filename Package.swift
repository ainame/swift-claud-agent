// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "swift-claude-agent",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .library(
            name: "ClaudeAgent",
            targets: ["ClaudeAgent"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-subprocess.git", from: "0.3.0"),
    ],
    targets: [
        .target(
            name: "ClaudeAgent",
            dependencies: [
                .product(name: "Subprocess", package: "swift-subprocess"),
            ]
        ),
        .testTarget(
            name: "ClaudeAgentTests",
            dependencies: ["ClaudeAgent"],
            exclude: ["Fixtures"]
        ),
    ]
)
