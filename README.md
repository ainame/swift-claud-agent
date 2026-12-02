# ClaudeAgent for Swift

Swift port of the OSS [Claude Agent SDK for Python](https://github.com/anthropics/claude-agent-sdk-python).

This package talks to the local `claude` CLI over the SDK `stream-json` protocol and uses [swift-subprocess](https://github.com/swiftlang/swift-subprocess) for process management.

Current upstream parity baseline: Claude Agent SDK for Python `v0.1.48` at commit `d6f035259f2d7ac0ec284fc1aa1211ac2cd7ca8b`, with `v0.2.189` vendored and being caught up; see [UPSTREAM.md](UPSTREAM.md) for the backlog and maintenance details and [NOTICE](NOTICE) for attribution.

## Repository Setup

Clone with submodules so the vendored upstream Python SDK checkout is available locally:

```bash
git clone --recurse-submodules https://github.com/ainame/swift-claude-agent.git
cd swift-claude-agent
```

If you already cloned the repository without submodules:

```bash
git submodule update --init --recursive
```

## Status

The library is intended to provide near-public parity with the OSS Python SDK while keeping a Swift-native API shape where appropriate.

Supported today:

- one-shot `ClaudeAgent.query(...)` requests
- multi-turn `ClaudeAgentClient`
- typed streamed messages, including task lifecycle, hook events, rate limit and conversation reset events, and server tool blocks
- typed error results via `ClaudeAgentError.resultError`
- control protocol support
- hook callbacks
- `canUseTool` callbacks
- in-process SDK MCP servers
- typed MCP status, server info and context usage APIs
- skills, task budgets, strict MCP config, verbatim prompts and truncating resume options
- typed session listing, session info, transcript and subagent transcript helpers

Some protocol areas remain intentionally flexible because the upstream wire format is open-ended:

- user-provided JSON schemas
- future hook payload extensions
- future MCP config and status variants

## Requirements

- Swift 6.2
- macOS 13+ or Linux
- `claude` available on `PATH`

## Installation

Add the package dependency to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/ainame/swift-claude-agent.git", from: "0.0.1")
]
```

Then depend on the product:

```swift
.target(
    name: "YourTarget",
    dependencies: [
        .product(name: "ClaudeAgent", package: "swift-claude-agent")
    ]
)
```

## Quick Start

```swift
import ClaudeAgent

for try await message in ClaudeAgent.query(prompt: "Summarize the current directory") {
    switch message {
    case .assistant(let assistant):
        for block in assistant.content {
            if case .text(let text) = block {
                print(text.text)
            }
        }
    case .result(let result):
        print("Session:", result.sessionID)
    default:
        break
    }
}
```

## Streaming Client

Use `ClaudeAgentClient` when you want a persistent connection and multiple turns:

```swift
import ClaudeAgent

let client = ClaudeAgentClient(
    options: ClaudeAgentOptions(
        permissionMode: .acceptEdits
    )
)

try await client.connect()
defer { try? await client.disconnect() }

try await client.query(prompt: "Inspect this project", sessionID: "demo-session")

for try await message in await client.receiveResponse() {
    print(message)
}
```

## Sessions

Historical sessions can be inspected without starting a subprocess:

```swift
import ClaudeAgent

let sessions = await ClaudeAgent.listSessions()
let messages = await ClaudeAgent.getSessionMessages(sessionID: sessions[0].sessionID)
```

Session helpers are best-effort and follow the Python SDK behavior: missing sessions or transcript data return empty arrays.

## Demo

A minimal executable example lives in [Demo/Package.swift](/Users/ainame/ghq/github.com/ainame/swift-claude-agent/Demo/Package.swift) and [Demo/Sources/ClaudeAgentDemo/App.swift](/Users/ainame/ghq/github.com/ainame/swift-claude-agent/Demo/Sources/ClaudeAgentDemo/App.swift).

Run it with:

```bash
swift run --package-path Demo ClaudeAgentDemo "Hello from Swift"
```

## Attribution and License

This repository is based on the OSS Python SDK and follows its license and attribution requirements.

This Swift package is released under the MIT License. Attribution for portions derived from the upstream Python SDK is included in `NOTICE`.

- License: [LICENSE](/Users/ainame/ghq/github.com/ainame/swift-claude-agent/LICENSE)
- Attribution: [NOTICE](/Users/ainame/ghq/github.com/ainame/swift-claude-agent/NOTICE)
- Upstream reference: [anthropics/claude-agent-sdk-python](https://github.com/anthropics/claude-agent-sdk-python)
