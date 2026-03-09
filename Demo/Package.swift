// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "ClaudeAgentDemo",
    platforms: [
        .macOS(.v13),
    ],
    dependencies: [
        .package(path: ".."),
    ],
    targets: [
        .executableTarget(
            name: "ClaudeAgentDemo",
            dependencies: [
                .product(name: "ClaudeAgent", package: "swift-claude-agent"),
            ]
        ),
    ]
)
