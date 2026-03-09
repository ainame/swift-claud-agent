# ClaudeAgent for Swift

Swift port of the OSS [Claude Agent SDK for Python](https://github.com/anthropics/claude-agent-sdk-python), implemented with [swift-subprocess](https://github.com/swiftlang/swift-subprocess) for process management.

This package targets Swift 6.2 and supports macOS and Linux.

The first implementation pass focuses on the public OSS core:

- typed message models for `stream-json` output
- typed CLI options
- one-shot `query()` requests
- a stateful `ClaudeAgentClient` for multi-turn sessions

See [NOTICE](/Users/ainame/ghq/github.com/ainame/swift-claude-agent/NOTICE) for attribution and upstream references.
