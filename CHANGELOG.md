# Changelog

All notable changes to this project will be documented in this file.

## Unreleased

Vendored upstream: Claude Agent SDK for Python `v0.2.189` (`6c1b03f920981a5e93efae884a31fadbfabb9418`). The verified parity baseline is still `v0.1.48`; see `UPSTREAM.md` for the catch-up backlog.

### Added

- New stream messages: `Message.rateLimit(RateLimitEvent)`, `.conversationReset(ConversationResetMessage)`, `.taskUpdated(TaskUpdatedMessage)` and `.hookEvent(HookEventMessage)`.
- `MessageOrigin` on `UserMessage` and `ResultMessage`; per-turn metadata on `AssistantMessage` (`usage`, `messageID`, `stopReason`, `sessionID`, `uuid`, `userMessageUUID(s)`) and `StreamEventMessage` (`userMessageUUID(s)`).
- `ResultMessage` details: `modelUsage` (`ModelUsage`), `permissionDenials`, `deferredToolUse` (`DeferredToolUse`), `errors`, `apiErrorStatus`, `uuid`, `terminalReason`, `origin`, `userMessageUUID(s)`.
- `SystemMessage.initData` typed view (`SystemInitData`), `FastModeState`, `FastModeDisabledReason`, `TaskUpdatedStatus`, `terminalTaskStatuses`, and `JSONValue.intValue` / `stringArrayValue`.
- `ClaudeAgentError.resultError(ResultMessage, TerminationStatus)`.
- Options: `strictMCPConfig`, `sessionID`, `includeHookEvents`, `forwardSubagentText`, `verbatimPrompts`, `resumeSessionAt`, `resumeDropsTurn`, `skills` (`SkillsConfiguration`), `taskBudget` (`TaskBudget`), `clientApp`.
- `SystemPromptConfiguration.custom(prompt:snapshot:)` and `.file(path:)`; `SystemPromptPreset` `excludeDynamicSections` and `snapshot`.
- `ThinkingDisplay` and `ThinkingConfig.adaptive(display:)` / `.enabled(budgetTokens:display:)`; `PermissionMode.dontAsk` / `.auto`; `EffortLevel.xhigh`.
- `ClaudeAgentClient.getContextUsage()` with `ContextUsageResponse` and `ContextUsageCategory`.
- `HookMatcher.onFailure` (`HookOnFailure.block` / `.continue`). A blocking hook fails closed: `connect` throws `ClaudeAgentError.connectionFailed` when the CLI would not honor it.
- `AgentDefinition` fields `disallowedTools`, `skills`, `memory`, `mcpServers`, `initialPrompt`, `maxTurns`, `background`, `effort` and `permissionMode`; `AgentModel` accepts full model IDs.
- `ToolPermissionContext` fields `toolUseID`, `agentID`, `blockedPath`, `decisionReason`, `title`, `displayName` and `description`.
- Sandbox network `allowedDomains`, `deniedDomains`, `allowManagedDomainsOnly` and `allowMachLookup`.
- `SDKMCPToolAnnotations.maxResultSizeChars`, sent in the tool's `_meta` so large in-process tool results stay inline.
- Session stores: the `SessionStore` protocol (`append` and `load` required; `listSessions`, `listSessionSummaries`, `delete` and `listSubkeys` optional), `InMemorySessionStore`, and options `sessionStore`, `sessionStoreFlush` and `loadTimeoutMS`. Transcripts are mirrored with `--session-mirror` and flushed before each result. Dropped batches surface as `Message.mirrorError(MirrorErrorMessage)`. `resume` / `continueConversation` load from the store through a temporary config directory (auth files copied with the refresh token removed).
- Store helpers: `ClaudeAgent.listSessionsFromStore`, `getSessionInfoFromStore`, `getSessionMessagesFromStore`, `listSubagentsFromStore`, `getSubagentMessagesFromStore`, `renameSessionViaStore`, `tagSessionViaStore`, `deleteSessionViaStore`, `forkSessionViaStore`, `importSessionToStore`, `projectKey(forDirectory:)` and `foldSessionSummary`, plus `SessionStoreConformance.run` for adapter tests.
- Typed hook payloads: `TypedHookInput` decodes a `HookInput` into per-event views (`PreToolUseHookInput`, `StopHookInput`, ...) with shared fields such as `sessionID`, `effort` and `agentID`. `HookSpecificOutput` builds every upstream hook-specific output (including PreToolUse `defer` and PostToolUse `updatedToolOutput`), and `HookOutput(hookSpecificOutput:)` takes it directly. Raw JSON still works.
- Session mutations: `ClaudeAgent.renameSession`, `tagSession` (Unicode-sanitized; `nil` clears), `deleteSession` (also removes subagent transcripts) and `forkSession` (fresh UUIDs, optional `upToMessageID`, returns `ForkSessionResult`), with `ClaudeAgentError.sessionNotFound` / `.invalidArgument`.
- Session helpers: `ClaudeAgent.getSessionInfo(sessionID:directory:)`, `listSubagents(sessionID:directory:)`, `getSubagentMessages(sessionID:agentID:directory:limit:offset:)`, `listSessions(offset:)`, `SDKSessionInfo.tag` / `createdAt`, and `SessionTranscriptMessage.parentAgentID`.
- `ContentBlock.serverToolUse(ServerToolUseBlock)` and `ContentBlock.serverToolResult(ServerToolResultBlock)` for server-side tool calls such as `advisor` and `web_search`, with an extensible `ServerToolName`.

### Changed

- Content blocks of types this SDK does not model are now skipped, matching the Python SDK. Previously an assistant or user message containing one failed to decode with `ClaudeAgentError.invalidMessage`.
- User messages now read only `text`, `tool_use` and `tool_result` blocks, matching the Python SDK; other block types there (including `thinking`) are skipped.
- Breaking for exhaustive `switch` statements over `ContentBlock` and `Message`: handle the new cases or add `default`.
- When the CLI exits non-zero right after an error result, the stream now throws `ClaudeAgentError.resultError` (carrying the result) instead of `.processExited`. Pending control requests fail with the same error.
- `ThinkingConfig` is now a struct. `.adaptive`, `.disabled` and `.enabled(budgetTokens:)` still work as values, but `switch` statements over it must switch over `mode` instead. `.adaptive` now passes `--thinking adaptive` and `.disabled` passes `--thinking disabled`, matching the Python SDK, instead of `--max-thinking-tokens`.
- `--setting-sources` is no longer passed when `settingSources` is `nil`, so the CLI applies its default setting sources, matching the Python SDK. Pass `settingSources: []` to load none.
- `resume`, `sessionID`, `resumeSessionAt`, `resumeDropsTurn` and dash-leading `extraArguments` values are passed as `--flag=value` so they can never be parsed as separate flags.
- `CLAUDECODE` is removed from the CLI's environment.
- Session summaries now prefer a user-set or AI-generated title, then the last prompt, then the summary entry, then the first prompt, matching the Python SDK. `getSessionMessages` also looks in git worktrees when `directory` is given.
- Exhaustive `switch` statements over `PermissionMode`, `EffortLevel` and `SystemPromptConfiguration` must handle the new cases.
- `AgentModel` is now an open string type instead of an enum; `.sonnet`, `.opus`, `.haiku` and `.inherit` still work, but `switch` over it needs a `default`.
- Unknown top-level message types are skipped, as before; `rate_limit_event` and `conversation_reset` are no longer dropped.

### Fixed

- `query()` with hooks, `canUseTool` or SDK MCP servers no longer closes stdin at the first result while background agents (`local_agent`, `local_workflow`) are still running or the CLI reports `session_state_changed` work; the 60-second stdin close timeout is replaced by upstream's run tracking and `CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS` ceiling.
- `control_cancel_request` now cancels the in-flight hook, permission or SDK MCP handler; control requests are handled concurrently like upstream.
- Non-JSON lines on the CLI's stdout (for example `[SandboxDebug]`) are skipped instead of failing the stream.
- A connected client no longer hangs in `receiveMessages()` when the CLI exits while stdin is still open.
- **Migration:** `SandboxIgnoreViolations` is now `[String: [String]]` (command pattern to violation substrings), matching the CLI schema, instead of `file` / `network` lists.
- The obsolete `CLAUDE_CODE_ENABLE_FINE_GRAINED_TOOL_STREAMING` variable is no longer set; `CLAUDE_CODE_SDK_READS_SESSION_STATE=1` is set unless the caller provides it.

- In-process SDK MCP tools now report errors with MCP's `isError` key (was `is_error`, which the CLI ignored). Unknown tools and handler failures return `isError` results instead of protocol errors, and result content is converted like upstream: `resource_link` and text resources become text, binary resources and unknown blocks are dropped.

- `getSessionMessages` now returns every call and result of a turn with parallel tool calls. The CLI links only one of the sibling entries into the `parentUuid` chain, and the rest are now re-inserted as upstream does. The newest main-thread leaf is chosen by file position, and non-message terminals are skipped.

- Project folder names now replace every non-ASCII character with `-`, like the CLI. Previously local session lookups missed projects whose path contains letters such as `é` or CJK characters. JSONL readers also accept CRLF line endings.
- `connect()` can no longer launch two CLI processes when called concurrently.

### Maintenance

- Rewrote the README as a task-oriented guide (install, send a prompt, conversations, streaming, configuration) following the swift-codex layout.
- `Scripts/audit_python_surface.py` now checks functions against Swift `func` declarations, compares upstream dataclass and TypedDict fields with the matching Swift types, and checks `Literal` values such as `PermissionMode` and `EffortLevel`.

- Requires swift-subprocess 1.0 or later (was 0.3). CLI output is split on LF only, so raw U+2028 / U+2029 inside JSON strings no longer break a line, and `maxBufferSize` now limits the length of a stdout line.

- Restored the upstream sync workflow as a repository skill (`.claude/skills/claude-agent-upstream-sync`) with a surface audit script (`Scripts/audit_python_surface.py`) and a helper for reading the TypeScript SDK type definitions as a secondary reference.
- Recorded the catch-up backlog from Claude Agent SDK for Python `v0.1.48` to `v0.2.189` in `UPSTREAM.md`. The parity baseline remains `v0.1.48`.
- `NOTICE` now holds legal attribution only; the upstream basis lives in `UPSTREAM.md`.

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
