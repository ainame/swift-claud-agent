# AGENTS.md

## Scope

These instructions apply to the entire repository.

## Project Purpose

- This repository is a Swift port of the OSS Claude Agent SDK for Python.
- The Python SDK is the public-surface source of truth.
- Preserve a Swift-native API shape where it improves ergonomics without dropping major Python-visible capabilities.

## Technical Requirements

- Use Swift 6.2.x.
- Support macOS and Linux at minimum.
- Use [`swift-subprocess`](https://github.com/swiftlang/swift-subprocess) for spawning and managing the `claude` subprocess.
- Assume the `claude` command is available on `PATH`.

## Implementation Rules

- Preserve API parity with the OSS Python SDK where it makes sense in Swift.
- Keep the current public API split:
  - `ClaudeAgent` is the static namespace for one-shot and offline helpers.
  - `ClaudeAgentClient` is the connected stateful client for multi-turn interaction.
- Prefer strongly typed Swift models for stable protocol fields.
- Keep intentionally open-ended protocol payloads as flexible JSON representations when narrowing them would be brittle.
- Keep session helper behavior aligned with Python:
  - `ClaudeAgent.listSessions(...)` and `ClaudeAgent.getSessionMessages(...)` are async.
  - Missing sessions, transcripts, or config data should resolve to empty arrays rather than errors when practical.
- Do not replace the subprocess transport architecture unless a missing upstream feature requires it.
- Preserve attribution and licensing files.
- Use [UPSTREAM.md](/Users/ainame/ghq/github.com/ainame/swift-claude-agent/UPSTREAM.md) as the maintainer-facing source for current upstream baseline details and sync procedure.
- Use `vendor/claude-agent-sdk-python` as the canonical local upstream checkout when it exists.
- When parity work advances the upstream Python baseline, update `UPSTREAM.md`, `NOTICE`, `README.md`, and `CHANGELOG.md` together.

## Verification

- Run `swift test` for behavior changes.
- Run `swift build` before finishing substantial implementation work.
- If a change affects command-line encoding, control protocol handling, or session parsing, add or update tests.
- If a change affects the public API, update `README.md` and `CHANGELOG.md` in the same change.

## Git Workflow

- Make git commits for meaningful changes.
- Use tags without a `v` prefix.
- Do not amend commits unless explicitly requested.

## CI

- Never use `swift-actions/setup-swift@v2` in GitHub Actions.

## Editing Guidance

- Prefer ASCII in source files unless an existing file already requires otherwise.
- Keep README and tests aligned with public API changes.
