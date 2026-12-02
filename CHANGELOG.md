# Changelog

All notable changes to this project will be documented in this file.

## Unreleased

## 0.2.189 - 2026-12-02

Tracks Claude Agent SDK for Python [`v0.2.189`](https://github.com/anthropics/claude-agent-sdk-python/releases/tag/v0.2.189) (`6c1b03f920981a5e93efae884a31fadbfabb9418`). Remaining gaps and intentional differences are listed in [UPSTREAM.md](UPSTREAM.md).

### Added

- New stream messages: `Message.rateLimit(RateLimitEvent)`, `.conversationReset(ConversationResetMessage)`, `.taskUpdated(TaskUpdatedMessage)` and `.hookEvent(HookEventMessage)`. [#5](https://github.com/ainame/swift-claude-agent/pull/5)
- `MessageOrigin` on `UserMessage` and `ResultMessage`; per-turn metadata on `AssistantMessage` (`usage`, `messageID`, `stopReason`, `sessionID`, `uuid`, `userMessageUUID(s)`) and `StreamEventMessage` (`userMessageUUID(s)`). [#5](https://github.com/ainame/swift-claude-agent/pull/5)
- `ResultMessage` details: `modelUsage` (`ModelUsage`), `permissionDenials`, `deferredToolUse` (`DeferredToolUse`), `errors`, `apiErrorStatus`, `uuid`, `terminalReason`, `origin`, `userMessageUUID(s)`. [#5](https://github.com/ainame/swift-claude-agent/pull/5)
- `SystemMessage.initData` typed view (`SystemInitData`), `FastModeState`, `FastModeDisabledReason`, `TaskUpdatedStatus`, `terminalTaskStatuses`, and `JSONValue.intValue` / `stringArrayValue`. [#5](https://github.com/ainame/swift-claude-agent/pull/5)
- `ClaudeAgentError.resultError(ResultMessage, TerminationStatus)`. [#5](https://github.com/ainame/swift-claude-agent/pull/5)
- Options: `strictMCPConfig`, `sessionID`, `includeHookEvents`, `forwardSubagentText`, `verbatimPrompts`, `resumeSessionAt`, `resumeDropsTurn`, `skills` (`SkillsConfiguration`), `taskBudget` (`TaskBudget`), `clientApp`. [#6](https://github.com/ainame/swift-claude-agent/pull/6)
- `SystemPromptConfiguration.custom(prompt:snapshot:)` and `.file(path:)`; `SystemPromptPreset` `excludeDynamicSections` and `snapshot`. [#6](https://github.com/ainame/swift-claude-agent/pull/6)
- `ThinkingDisplay` and `ThinkingConfig.adaptive(display:)` / `.enabled(budgetTokens:display:)`; `PermissionMode.dontAsk` / `.auto`; `EffortLevel.xhigh`. [#6](https://github.com/ainame/swift-claude-agent/pull/6)
- `ClaudeAgentClient.getContextUsage()` with `ContextUsageResponse` and `ContextUsageCategory`. [#6](https://github.com/ainame/swift-claude-agent/pull/6)
- `HookMatcher.onFailure` (`HookOnFailure.block` / `.continue`). A blocking hook fails closed: `connect` throws `ClaudeAgentError.connectionFailed` when the CLI would not honor it. [#24](https://github.com/ainame/swift-claude-agent/pull/24)
- `AgentDefinition` fields `disallowedTools`, `skills`, `memory`, `mcpServers`, `initialPrompt`, `maxTurns`, `background`, `effort` and `permissionMode`; `AgentModel` accepts full model IDs. [#24](https://github.com/ainame/swift-claude-agent/pull/24)
- `ToolPermissionContext` fields `toolUseID`, `agentID`, `blockedPath`, `decisionReason`, `title`, `displayName` and `description`. [#24](https://github.com/ainame/swift-claude-agent/pull/24)
- Sandbox network `allowedDomains`, `deniedDomains`, `allowManagedDomainsOnly` and `allowMachLookup`. [#24](https://github.com/ainame/swift-claude-agent/pull/24)
- `SDKMCPToolAnnotations.maxResultSizeChars`, sent in the tool's `_meta` so large in-process tool results stay inline. [#25](https://github.com/ainame/swift-claude-agent/pull/25)
- Session stores: the `SessionStore` protocol (`append` and `load` required; `listSessions`, `listSessionSummaries`, `delete` and `listSubkeys` optional), `InMemorySessionStore`, and options `sessionStore`, `sessionStoreFlush` and `loadTimeoutMS`. Transcripts are mirrored with `--session-mirror` and flushed before each result. Dropped batches surface as `Message.mirrorError(MirrorErrorMessage)`. `resume` / `continueConversation` load from the store through a temporary config directory (auth files copied with the refresh token removed). [#28](https://github.com/ainame/swift-claude-agent/pull/28)
- Store helpers: `ClaudeAgent.listSessionsFromStore`, `getSessionInfoFromStore`, `getSessionMessagesFromStore`, `listSubagentsFromStore`, `getSubagentMessagesFromStore`, `renameSessionViaStore`, `tagSessionViaStore`, `deleteSessionViaStore`, `forkSessionViaStore`, `importSessionToStore`, `projectKey(forDirectory:)` and `foldSessionSummary`, plus `SessionStoreConformance.run` for adapter tests. [#28](https://github.com/ainame/swift-claude-agent/pull/28)
- Typed hook payloads: `TypedHookInput` decodes a `HookInput` into per-event views (`PreToolUseHookInput`, `StopHookInput`, ...) with shared fields such as `sessionID`, `effort` and `agentID`. `HookSpecificOutput` builds every upstream hook-specific output (including PreToolUse `defer` and PostToolUse `updatedToolOutput`), and `HookOutput(hookSpecificOutput:)` takes it directly. Raw JSON still works. [#27](https://github.com/ainame/swift-claude-agent/pull/27)
- Session mutations: `ClaudeAgent.renameSession`, `tagSession` (Unicode-sanitized; `nil` clears), `deleteSession` (also removes subagent transcripts) and `forkSession` (fresh UUIDs, optional `upToMessageID`, returns `ForkSessionResult`), with `ClaudeAgentError.sessionNotFound` / `.invalidArgument`. [#26](https://github.com/ainame/swift-claude-agent/pull/26)
- Session helpers: `ClaudeAgent.getSessionInfo(sessionID:directory:)`, `listSubagents(sessionID:directory:)`, `getSubagentMessages(sessionID:agentID:directory:limit:offset:)`, `listSessions(offset:)`, `SDKSessionInfo.tag` / `createdAt`, and `SessionTranscriptMessage.parentAgentID`. [#7](https://github.com/ainame/swift-claude-agent/pull/7)
- `ContentBlock.serverToolUse(ServerToolUseBlock)` and `ContentBlock.serverToolResult(ServerToolResultBlock)` for server-side tool calls such as `advisor` and `web_search`, with an extensible `ServerToolName`. [#5](https://github.com/ainame/swift-claude-agent/pull/5)

### Changed

- Content blocks of types this SDK does not model are now skipped, matching the Python SDK. Previously an assistant or user message containing one failed to decode with `ClaudeAgentError.invalidMessage`. [#5](https://github.com/ainame/swift-claude-agent/pull/5)
- User messages now read only `text`, `tool_use` and `tool_result` blocks, matching the Python SDK; other block types there (including `thinking`) are skipped. [#5](https://github.com/ainame/swift-claude-agent/pull/5)
- Breaking for exhaustive `switch` statements over `ContentBlock` and `Message`: handle the new cases or add `default`. [#5](https://github.com/ainame/swift-claude-agent/pull/5)
- When the CLI exits non-zero right after an error result, the stream now throws `ClaudeAgentError.resultError` (carrying the result) instead of `.processExited`. Pending control requests fail with the same error. [#5](https://github.com/ainame/swift-claude-agent/pull/5)
- `ThinkingConfig` is now a struct. `.adaptive`, `.disabled` and `.enabled(budgetTokens:)` still work as values, but `switch` statements over it must switch over `mode` instead. `.adaptive` now passes `--thinking adaptive` and `.disabled` passes `--thinking disabled`, matching the Python SDK, instead of `--max-thinking-tokens`. [#6](https://github.com/ainame/swift-claude-agent/pull/6)
- `--setting-sources` is no longer passed when `settingSources` is `nil`, so the CLI applies its default setting sources, matching the Python SDK. Pass `settingSources: []` to load none. [#6](https://github.com/ainame/swift-claude-agent/pull/6)
- `resume`, `sessionID`, `resumeSessionAt`, `resumeDropsTurn` and dash-leading `extraArguments` values are passed as `--flag=value` so they can never be parsed as separate flags. [#6](https://github.com/ainame/swift-claude-agent/pull/6)
- `CLAUDECODE` is removed from the CLI's environment. [#6](https://github.com/ainame/swift-claude-agent/pull/6)
- Session summaries now prefer a user-set or AI-generated title, then the last prompt, then the summary entry, then the first prompt, matching the Python SDK. `getSessionMessages` also looks in git worktrees when `directory` is given. [#7](https://github.com/ainame/swift-claude-agent/pull/7)
- Exhaustive `switch` statements over `PermissionMode`, `EffortLevel` and `SystemPromptConfiguration` must handle the new cases. [#6](https://github.com/ainame/swift-claude-agent/pull/6)
- `AgentModel` is now an open string type instead of an enum; `.sonnet`, `.opus`, `.haiku` and `.inherit` still work, but `switch` over it needs a `default`. [#24](https://github.com/ainame/swift-claude-agent/pull/24)
- Unknown top-level message types are skipped, as before; `rate_limit_event` and `conversation_reset` are no longer dropped. [#5](https://github.com/ainame/swift-claude-agent/pull/5)

### Fixed

- `query()` with hooks, `canUseTool` or SDK MCP servers no longer closes stdin at the first result while background agents (`local_agent`, `local_workflow`) are still running or the CLI reports `session_state_changed` work; the 60-second stdin close timeout is replaced by upstream's run tracking and `CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS` ceiling. [#10](https://github.com/ainame/swift-claude-agent/pull/10)
- `control_cancel_request` now cancels the in-flight hook, permission or SDK MCP handler; control requests are handled concurrently like upstream. [#10](https://github.com/ainame/swift-claude-agent/pull/10)
- Non-JSON lines on the CLI's stdout (for example `[SandboxDebug]`) are skipped instead of failing the stream. [#10](https://github.com/ainame/swift-claude-agent/pull/10)
- A connected client no longer hangs in `receiveMessages()` when the CLI exits while stdin is still open. [#10](https://github.com/ainame/swift-claude-agent/pull/10)
- **Migration:** `SandboxIgnoreViolations` is now `[String: [String]]` (command pattern to violation substrings), matching the CLI schema, instead of `file` / `network` lists. [#10](https://github.com/ainame/swift-claude-agent/pull/10)
- The obsolete `CLAUDE_CODE_ENABLE_FINE_GRAINED_TOOL_STREAMING` variable is no longer set; `CLAUDE_CODE_SDK_READS_SESSION_STATE=1` is set unless the caller provides it. [#10](https://github.com/ainame/swift-claude-agent/pull/10)
- In-process SDK MCP tools now report errors with MCP's `isError` key (was `is_error`, which the CLI ignored). Unknown tools and handler failures return `isError` results instead of protocol errors, and result content is converted like upstream: `resource_link` and text resources become text, binary resources and unknown blocks are dropped. [#25](https://github.com/ainame/swift-claude-agent/pull/25)
- `getSessionMessages` now returns every call and result of a turn with parallel tool calls. The CLI links only one of the sibling entries into the `parentUuid` chain, and the rest are now re-inserted as upstream does. The newest main-thread leaf is chosen by file position, and non-message terminals are skipped. [#26](https://github.com/ainame/swift-claude-agent/pull/26)
- Project folder names now replace every non-ASCII character with `-`, like the CLI. Previously local session lookups missed projects whose path contains letters such as `é` or CJK characters. JSONL readers also accept CRLF line endings. [#28](https://github.com/ainame/swift-claude-agent/pull/28)
- `connect()` can no longer launch two CLI processes when called concurrently. [#28](https://github.com/ainame/swift-claude-agent/pull/28)
- The package builds and passes its tests on Linux again: `getpwnam` and boolean decoding no longer use Darwin-only APIs, and JSONL readers split CRLF lines on Linux. [#30](https://github.com/ainame/swift-claude-agent/pull/30)

### Maintenance

- Added CI that runs `swift build` and `swift test` on Linux and macOS for every pull request and push to `main`. [#30](https://github.com/ainame/swift-claude-agent/pull/30)
- Releases now match the vendored upstream version and go through a feature parity check (`.claude/skills/claude-agent-release`). [#9](https://github.com/ainame/swift-claude-agent/pull/9)
- Parity gaps are tracked as `upstream-parity` GitHub issues referenced from sync PRs. [#21](https://github.com/ainame/swift-claude-agent/pull/21)
- Updated references for the repository rename to `ainame/swift-claude-agent`. [#23](https://github.com/ainame/swift-claude-agent/pull/23)
- Rewrote the README as a task-oriented guide (install, send a prompt, conversations, streaming, configuration) following the swift-codex layout. [#31](https://github.com/ainame/swift-claude-agent/pull/31)
- `Scripts/audit_python_surface.py` now checks functions against Swift `func` declarations, compares upstream dataclass and TypedDict fields with the matching Swift types, and checks `Literal` values such as `PermissionMode` and `EffortLevel`. [#25](https://github.com/ainame/swift-claude-agent/pull/25)
- Requires swift-subprocess 1.0 or later (was 0.3). CLI output is split on LF only, so raw U+2028 / U+2029 inside JSON strings no longer break a line, and `maxBufferSize` now limits the length of a stdout line. [#22](https://github.com/ainame/swift-claude-agent/pull/22)
- Restored the upstream sync workflow as a repository skill (`.claude/skills/claude-agent-upstream-sync`) with a surface audit script (`Scripts/audit_python_surface.py`) and a helper for reading the TypeScript SDK type definitions as a secondary reference. [#1](https://github.com/ainame/swift-claude-agent/pull/1)
- Recorded the catch-up backlog from Claude Agent SDK for Python `v0.1.48` to `v0.2.189` in `UPSTREAM.md`; every item is now implemented or classified, and the verified parity baseline is `v0.2.189`. [#1](https://github.com/ainame/swift-claude-agent/pull/1)
- `NOTICE` now holds legal attribution only; the upstream basis lives in `UPSTREAM.md`. [#1](https://github.com/ainame/swift-claude-agent/pull/1)

## 0.0.2

### Breaking Changes

- Removed the legacy top-level free functions:
  - `query(prompt:options:)`
  - `listSessions(directory:limit:includeWorktrees:)`
  - `getSessionMessages(sessionID:directory:limit:offset:)`
- Removed the legacy static session helpers from `ClaudeAgentClient`:
  - `ClaudeAgentClient.listSessions(...)`
  - `ClaudeAgentClient.getSessionMessages(...)`
- Static, stateless APIs now live under `ClaudeAgent`:
  - `ClaudeAgent.query(...)`
  - `ClaudeAgent.listSessions(...)`
  - `ClaudeAgent.getSessionMessages(...)`

### Changed

- Clarified the public API split:
  - `ClaudeAgent` is the static namespace for one-shot and offline helpers
  - `ClaudeAgentClient` is the connected stateful client for multi-turn interaction
- `ClaudeAgent.listSessions(...)` and `ClaudeAgent.getSessionMessages(...)` are now async and preserve Python-style best-effort lookup semantics by returning empty arrays when session data is unavailable

## 0.0.1

### Added

- Initial public Swift package release
- Initial upstream parity baseline recorded against Claude Agent SDK for Python `v0.1.48` (`d6f035259f2d7ac0ec284fc1aa1211ac2cd7ca8b`)
- One-shot query API and connected client API
- Typed stream-json message models
- Control protocol support, hooks, permission callbacks, and SDK MCP support
- Typed session inspection helpers
- Demo executable package
