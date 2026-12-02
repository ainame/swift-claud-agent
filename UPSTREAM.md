# Upstream

This repository ports the OSS [Claude Agent SDK for Python](https://github.com/anthropics/claude-agent-sdk-python) to Swift. The sync workflow lives in the repository skill [`.claude/skills/claude-agent-upstream-sync`](.claude/skills/claude-agent-upstream-sync/SKILL.md) (also linked from `.codex/skills`).

## Recorded Upstream Basis

- Upstream repository: `anthropics/claude-agent-sdk-python` (MIT)
- Vendored checkout: `vendor/claude-agent-sdk-python`
- Vendored pin: [`v0.2.189`](https://github.com/anthropics/claude-agent-sdk-python/releases/tag/v0.2.189) at [`6c1b03f920981a5e93efae884a31fadbfabb9418`](https://github.com/anthropics/claude-agent-sdk-python/commit/6c1b03f920981a5e93efae884a31fadbfabb9418)
- Verified parity baseline: [`v0.2.189`](https://github.com/anthropics/claude-agent-sdk-python/releases/tag/v0.2.189) at `6c1b03f920981a5e93efae884a31fadbfabb9418` (parity check 2026-12-02)
- Released as: `0.2.189`
- Parity target: Python SDK public surface and behavior
- Latest stable upstream at last review: [`v0.2.189`](https://github.com/anthropics/claude-agent-sdk-python/releases/tag/v0.2.189) (2026-11-25)
- Last reviewed: 2026-12-02

The vendored pin says which upstream checkout is bundled. The verified parity baseline advances only when every item the audit reports for that release is classified below as implemented, intentionally unsupported, or deferred with a reason.

## Upstream Sources

| Source | Role |
| --- | --- |
| `anthropics/claude-agent-sdk-python` | Primary. Parity target, behavioral spec (source, tests, examples) and the only porting and attribution source. |
| `@anthropic-ai/claude-agent-sdk` npm type definitions (`sdk.d.ts`, `sdk-tools.d.ts`) | Secondary. Proprietary package without public source; read only to confirm wire shapes and spot upcoming features. Never vendored or copied. See [typescript-reference.md](.claude/skills/claude-agent-upstream-sync/references/typescript-reference.md). |

Upstream target review (2026-12-01): the Python SDK is actively released (637 commits between `v0.1.48` and `v0.2.189`) and still drives the `claude` CLI over a subprocess `stream-json` transport, so it remains the right target. No other open-source Claude Agent SDK exists under `anthropics`; `claude-agent-sdk-typescript` contains only docs, examples and a changelog.

## Coverage Audit

Generate the inventory with:

```bash
python3 Scripts/audit_python_surface.py --ref <tag> [--missing-only]
```

On 2026-12-02 the extended audit (exports split into types and functions, per-type field checks, `Literal` values) reported 436/439 items with Swift candidates at `v0.2.189`; the remaining misses (`Transport`, `McpSdkServerConfig`, `CanUseToolShadowedWarning`) are intentionally unsupported. Matches are review candidates, not verified parity.

### Catch-up backlog: `v0.1.48` -> `v0.2.189`

Ranked by user impact (I) and effort (E), 1-10. Items are **deferred** until a sync PR implements or classifies them; the Status column records outcomes.

| Priority | Area | Upstream items | I / E | Status and notes |
| --- | --- | --- | --- | --- |
| 1 | Content block decoding | `server_tool_use`, `advisor_tool_result`, `ServerToolUseBlock`, `ServerToolResultBlock`, `ServerToolName` | 9 / 3 | **Implemented** (2026-12-01): `ContentBlock.serverToolUse` / `.serverToolResult`, extensible `ServerToolName`. Unknown block types are now skipped like the Python parser instead of failing the whole message; malformed known blocks still throw. Tests mirror upstream `test_message_parser.py` fixtures. |
| 2 | New message types | `rate_limit_event` (`RateLimitEvent`, `RateLimitInfo`, `RateLimitStatus`, `RateLimitType`), `conversation_reset`, `task_updated` (`TaskUpdatedMessage`, `TaskUpdatedStatus`, `TERMINAL_TASK_STATUSES`), `mirror_error`, `hook_started` / `HookEventMessage`, `MessageOrigin`, `DeferredToolUse`, `ModelUsage` | 8 / 4 | **Implemented** (2026-12-02): `Message.rateLimit`, `.conversationReset`, `.taskUpdated` (defensive parsing, `TaskUpdatedStatus.isTerminal`, `terminalTaskStatuses`), `.hookEvent`; `MessageOrigin` on user and result messages; assistant `usage`/`messageID`/`stopReason`/`sessionID`/`uuid`/`userMessageUUID(s)`; result `modelUsage`/`permissionDenials`/`deferredToolUse`/`errors`/`apiErrorStatus`/`uuid`/`terminalReason`/`origin`/`userMessageUUID(s)`; stream event `userMessageUUID(s)`. Open string sets use `OpenStringValue` structs. `mirror_error` is synthesized by the SessionStore mirror as `Message.mirrorError` (priority 9). |
| 3 | System init and result details | `SystemInitData`, `SystemInitMcpServer`, `SystemInitPlugin`, `SystemInitPluginError`, `FastModeState`, `FastModeDisabledReason`, `ResultError` | 6 / 3 | **Implemented** (2026-12-02): `SystemMessage.initData` (`SystemInitData` with `MCPServer`, `Plugin`, `PluginError`, `FastModeState`, `FastModeDisabledReason`); all fields optional because the CLI does not guarantee them. `ClaudeAgentError.resultError(ResultMessage, TerminationStatus)` replaces `processExited` when the CLI exits non-zero right after an error result, with upstream's error-text precedence. |
| 4 | Options and CLI flags | `strict_mcp_config`, `include_hook_events`, `forward_subagent_text`, `verbatim_prompts`, `resume_session_at`, `resume_drops_turn`, `skills`, `load_timeout_ms`, `task_budget` (`TaskBudget`), `client_app`; flags `--strict-mcp-config`, `--include-hook-events`, `--system-prompt-file`, `--task-budget`, `--thinking`, `--thinking-display` | 7 / 4 | **Implemented** (2026-12-02): `strictMCPConfig`, `sessionID`, `includeHookEvents`, `forwardSubagentText`, `verbatimPrompts` (`client_composed`), `resumeSessionAt`, `resumeDropsTurn`, `skills` (`SkillsConfiguration`, rule injection, setting-source default, name validation, initialize filter), `taskBudget`, `clientApp`; `SystemPromptConfiguration.custom` / `.file`; preset `excludeDynamicSections` / `snapshot` via initialize; `ThinkingConfig` display and `--thinking adaptive|disabled`; `PermissionMode.dontAsk` / `.auto`; `EffortLevel.xhigh`. Also aligned with upstream: `--setting-sources` is omitted when unset (was `""`), `--resume`/`--session-id`/`--resume-session-at`/`--resume-drops-turn` and dash-leading extra args use `--flag=value`, `CLAUDECODE` is removed from the child environment. `load_timeout_ms`, `session_store` and `session_store_flush` landed with priority 9. **Intentionally unsupported**: derived client-app labels (no Swift package metadata; upstream derives nothing for released CLIs yet), verbatim-prompts CLI version warning (no SDK logging). |
| 5 | Control protocol | `get_context_usage` request and `ContextUsageResponse` / `ContextUsageCategory`, `CanUseToolShadowedWarning` | 6 / 3 | **Implemented** (2026-12-02): `ClaudeAgentClient.getContextUsage()` returning `ContextUsageResponse` / `ContextUsageCategory` (typed core fields, breakdowns in `raw`). **Intentionally unsupported**: `CanUseToolShadowedWarning`, a Python `warnings` category with no Swift equivalent. |
| 6 | Session helpers | `get_session_info`, `list_subagents`, `get_subagent_messages` | 6 / 4 | **Implemented** (2026-12-02): `ClaudeAgent.getSessionInfo`, `listSubagents`, `getSubagentMessages` (nested `agent-*.jsonl`, `.meta.json` sidecar → `parentToolUseID` / `parentAgentID`); `listSessions(offset:)`; `SDKSessionInfo.tag` / `createdAt`; `aiTitle` and `lastPrompt` summary fallbacks; worktree fallback when reading session files. Transcript reconstruction now ports `_build_conversation_chain` and `_recover_orphaned_parallel_tool_results` (2026-12-02). **Deferred**: head/tail-only lite reads; Swift still reads whole files. |
| 7 | Session mutations | `rename_session`, `tag_session`, `delete_session`, `ForkSessionResult` | 5 / 5 | **Implemented** (2026-12-02): `renameSession`, `tagSession`, `deleteSession`, `forkSession` / `ForkSessionResult`. They throw like upstream instead of returning empty results. The `*_via_store` variants wait for SessionStore. |
| 8 | Typed hook payloads | `*HookInput`, `*HookSpecificOutput`, `HookJSONOutput`, `HookEffort`, `BackgroundTaskSummary`, `SessionCronSummary` and new hook outputs (model switch, elicitation, cwd/file change, worktree, message display, post-tool batch, permission denied) | 5 / 6 | **Implemented** (2026-12-02): `TypedHookInput` with per-event structs over the raw payload, and `HookSpecificOutput` for all 21 upstream outputs. `HookInput` stays raw JSON for compatibility (intentional), so typed access is opt-in. |
| 9 | Session store | `SessionStore`, `InMemorySessionStore`, `SessionStoreEntry`, `SessionKey`, `session_store`, `session_store_flush`, `--session-mirror`, `*_from_store`, `*_via_store`, `import_session_to_store`, `project_key_for_directory`, `fold_session_summary`, `MirrorErrorMessage`, `testing.session_store_conformance` | 4 / 9 | **Implemented** (2026-12-02): protocol with nil-returning defaults for optional methods (Swift cannot detect overrides), `InMemorySessionStore` actor, mirror batcher actor (flushes serialized by chaining tasks instead of a lock), store-backed resume materialization, all `*_from_store` / `*_via_store` helpers, import, summary fold and the 14-contract conformance runner. **Deviations**: `SDKSessionInfo.fileSize` is 0 for store-derived info (upstream `None`); conformance needs `.delete` in `skipOptional` for stores that cannot delete. |
| 10 | Transport abstraction | `Transport`, `McpSdkServerConfig` | 3 / 6 | Swift intentionally exposes only the subprocess transport (see deviations). Revisit only on request. |
| 11 | Errors | `CLIConnectionError` | 3 / 2 | **Implemented** (2026-12-02): `ClaudeAgentError.connectionFailed`, thrown when a blocking hook cannot be honored. |

### Known issues found during review

- Fixed (2026-12-02): a connected client no longer hangs when the CLI exits while stdin is open; stdin is finished once stdout closes.
- Parity check (2026-12-02) found behavior gaps from upstream 0.2.127-0.2.177 (stdin closed with background tasks in flight, `control_cancel_request`, non-JSON stdout lines, `ignoreViolations` schema, obsolete fine-grained streaming env); all fixed. Remaining feature gaps are tracked as GitHub issues labeled `upstream-parity`.
- `ClaudeAgentError.resultError` carries the parsed `ResultMessage`, so result fields this SDK does not model are not exposed (upstream `ResultError.data` keeps the raw payload).

### TypeScript-only candidates

Seen in `@anthropic-ai/claude-agent-sdk@0.3.334` type definitions but not in Python `v0.2.189`. Not planned unless requested or adopted by Python: `archiveSession` / `unarchiveSession`, `prewarm`, `startup`, `resolveSettings`, and additional `SDKMessage` variants such as API retry, tool progress, auth status, memory recall, prompt suggestion and session state change messages.

## Intentional Swift Deviations

| Upstream | Swift | Reason |
| --- | --- | --- |
| Bundled CLI inside the Python wheel | `claude` resolved from `PATH` (or `cliPath`) | Swift packages cannot bundle the CLI binary; documented requirement. |
| Free functions (`query`, `list_sessions`, ...) | `ClaudeAgent` static namespace | Swift API shape; see `AGENTS.md`. |
| `ClaudeSDKClient` | `ClaudeAgentClient` | Swift naming. |
| `add_dirs`, `extra_args`, `debug_stderr` | `addDirectories`, `extraArguments`, `stderrHandler` | Swift naming; `debug_stderr` is deprecated upstream. |
| Error classes (`CLINotFoundError`, `ProcessError`, `CLIJSONDecodeError`) | `ClaudeAgentError` enum cases | Swift error modeling. |
| `PermissionResultAllow` / `PermissionResultDeny` | `PermissionResult` enum | Swift enum with associated values. |
| `ThinkingConfig*` TypedDicts | `ThinkingConfig` enum | Swift enum with associated values. |
| `ResultError(ProcessError)` subclass | `ClaudeAgentError.resultError` case | Swift enums cannot subclass; code matching `.processExited` for that exit must also match `.resultError`. |
| TypedDict views (`SystemInitData`, `ModelUsage`, `MessageOrigin`) | Structs over `raw` JSON with optional accessors | The CLI does not validate these payloads; unknown keys stay available. |
| `ThinkingConfig*` TypedDicts with `display` | `ThinkingConfig` struct with `.adaptive`, `.adaptive(display:)`, `.enabled(budgetTokens:display:)`, `.disabled` | Keeps the existing spellings while adding display. |
| `skills: list[str] \| "all"` | `SkillsConfiguration.all` / `.list` | Swift enum. |
| `Literal[...]` open sets | `OpenStringValue` structs with static constants | Unknown values from newer CLIs stay representable. |
| Hook input TypedDicts | `HookInput` (`[String: JSONValue]`) | Open-ended payloads stay flexible. |
| Custom `Transport` | Subprocess transport only | Architecture rule in `AGENTS.md`. |

Verified renames are also listed in `ALIASES` in `Scripts/audit_python_surface.py`.

## Files To Keep In Sync

- `UPSTREAM.md`: this file; the canonical record of the basis, backlog and deviations.
- `CHANGELOG.md`: records the vendored upstream release in the release that advances it.
- `README.md`: short baseline note matching this file.
- `NOTICE`: legal attribution only; change it only when attribution requirements change.
- `AGENTS.md`: maintenance rules.
