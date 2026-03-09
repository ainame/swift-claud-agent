# Changelog

All notable changes to this project will be documented in this file.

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
