# ClaudeAgent for Swift

Swift port of the OSS [Claude Agent SDK for Python](https://github.com/anthropics/claude-agent-sdk-python), implemented with [swift-subprocess](https://github.com/swiftlang/swift-subprocess) for process management.

This package targets Swift 6.2 and supports macOS and Linux.

The current implementation now covers near-public parity with the OSS Python SDK:

- typed message models for `stream-json` output
- typed task lifecycle and partial stream event messages
- typed CLI options
- typed permission update models
- typed MCP status, status config, tool annotation, and server info models
- typed agent definitions for initialize
- one-shot `query()` requests
- a stateful `ClaudeAgentClient` for multi-turn sessions
- `ClaudeAgentClient.receiveResponse()` convenience streaming
- typed session listing and transcript helpers via `listSessions()` and `getSessionMessages()`
- streaming control protocol initialization
- tool permission callbacks
- hook callbacks
- in-process SDK MCP servers
- client control commands such as interrupt, model switching, rewinds, and MCP status

The remaining intentionally loose areas are the same ones that are open-ended in the upstream protocol: arbitrary user JSON schemas, future hook payload extensions, and future MCP config/status variants.

For a minimal executable example, see [Demo/Package.swift](/Users/ainame/ghq/github.com/ainame/swift-claude-agent/Demo/Package.swift) and [Demo/Sources/ClaudeAgentDemo/main.swift](/Users/ainame/ghq/github.com/ainame/swift-claude-agent/Demo/Sources/ClaudeAgentDemo/main.swift).

See [NOTICE](/Users/ainame/ghq/github.com/ainame/swift-claude-agent/NOTICE) for attribution and upstream references.
