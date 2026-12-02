# swift-claude-agent

Use Claude Code from Swift. Send a prompt about a repository, keep a multi-turn conversation going, and stream the response into your own app or command-line tool.

The SDK launches a local `claude` process and communicates over stdio with the CLI's `stream-json` protocol. Use `ClaudeAgent` for one-shot queries and session helpers, or `ClaudeAgentClient` for a connected, multi-turn conversation with hooks, permission callbacks and in-process tools.

## Installation

You'll need Swift 6.2 or later and Claude Code. On macOS (13 or later) or Linux, install the CLI and sign in:

```sh
curl -fsSL https://claude.ai/install.sh | bash
claude
```

The SDK looks for `claude` on your `PATH`. To use a specific binary, set `ClaudeAgentOptions.cliPath`.

In `Package.swift`, add the package to `dependencies`:

```swift
.package(url: "https://github.com/ainame/swift-claude-agent.git", from: "0.2.189")
```

Then add the library to your target's dependencies:

```swift
.product(name: "ClaudeAgent", package: "swift-claude-agent")
```

## Send a prompt

`ClaudeAgent.query` starts the CLI, sends one prompt and streams messages until the run finishes. Run this from a repository you want to explore:

```swift
import ClaudeAgent

var options = ClaudeAgentOptions()
options.allowedTools = ["Read", "Grep", "Glob"]

for try await message in ClaudeAgent.query(prompt: "What does this repository do?", options: options) {
    if case .result(let result) = message {
        print(result.result ?? "")
        print("Session:", result.sessionID)
    }
}
```

To continue in a later run, save `result.sessionID` and set `options.resume` to it, or set `options.continueConversation` to pick up the most recent session.

## Have a conversation

`ClaudeAgentClient` keeps one CLI process open, so each `query` adds a turn to the same conversation:

```swift
let client = ClaudeAgentClient(options: options)
try await client.connect()

try await client.query(prompt: "What does this repository do?")
for try await message in await client.receiveResponse() {
    if case .result(let result) = message { print(result.result ?? "") }
}

try await client.query(prompt: "Which file should I read first?")
for try await message in await client.receiveResponse() {
    if case .result(let result) = message { print(result.result ?? "") }
}

try await client.disconnect()
```

`receiveResponse()` ends after the turn's result. The client can also interrupt a turn, switch the model or permission mode, and report MCP status and context usage.

## Stream a response

Assistant messages arrive as complete content blocks. To display text as it is generated, set `includePartialMessages` and read the raw stream events:

```swift
options.includePartialMessages = true

for try await message in ClaudeAgent.query(prompt: "Walk me through the main entry point.", options: options) {
    if case .streamEvent(let event) = message,
       let delta = event.event.objectValue?["delta"]?.objectValue,
       let text = delta["text"]?.stringValue {
        print(text, terminator: "")
    }
}
print()
```

You can also handle `.assistant` for tool use blocks, `.system` and `.taskUpdated` for progress, and `.result` for cost and usage.

## Configuration

- Set the working directory, model, system prompt and tool lists in `ClaudeAgentOptions`. Use `permissionMode` (for example `.acceptEdits`) when a task needs to edit files.
- Supply `canUseTool` to decide each tool request in your own code, and `hooks` to observe or change tool calls and other events. `TypedHookInput` and `HookSpecificOutput` give typed access to hook payloads.
- Register Swift functions as tools with `createSDKMCPServer` and `.sdk(name:server:)` in `mcpServers`. External stdio, SSE and HTTP MCP servers are supported too.
- Set `outputFormat` with a JSON schema when you need structured output; the result carries it in `structuredOutput`.
- Read past sessions with `ClaudeAgent.listSessions` and `getSessionMessages`, and rename, tag, fork or delete them. Missing sessions return empty arrays.
- Mirror transcripts to your own storage with a `SessionStore`, and resume sessions from it. `InMemorySessionStore` is a reference implementation, and `SessionStoreConformance.run` checks your adapter.

## Examples and development

The [demo app](Demo/Sources/ClaudeAgentDemo/App.swift) sends a prompt and prints the streamed messages. From a checkout, run it with:

```sh
swift run --package-path Demo ClaudeAgentDemo "Hello from Swift"
```

Clone with `--recurse-submodules` to get the vendored upstream SDK under `vendor/`, or run `git submodule update --init` in an existing checkout. Run `swift test` to test the SDK. The suite uses a stub CLI (it needs `python3`), so tests can run without signing in.

## Compatibility and license

The API is under active development and may change between releases. Version 0.2.189 tracks Claude Agent SDK for Python `v0.2.189` (commit `6c1b03f`). See the [changelog](CHANGELOG.md) for changes and the [upstream reference](UPSTREAM.md) for parity coverage and intentional differences. Windows is currently unsupported.

This project is a Swift port of [anthropics/claude-agent-sdk-python](https://github.com/anthropics/claude-agent-sdk-python), distributed under the [MIT License](LICENSE). See [NOTICE](NOTICE) for attribution.
