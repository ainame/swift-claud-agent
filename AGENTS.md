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

## Upstream Sync

- Use the repository skill `.claude/skills/claude-agent-upstream-sync` (linked from `.codex/skills`) for sync and parity work.
- `anthropics/claude-agent-sdk-python` is the only parity target and porting source. Use `vendor/claude-agent-sdk-python` as the local checkout; if it is empty or uninitialized, repair it before deciding whether a new release exists.
- The TypeScript SDK (`@anthropic-ai/claude-agent-sdk`) is proprietary. Its published type definitions may be read outside the repository to confirm wire shapes; never vendor, commit or copy its code or comments.
- Resolve the latest stable release from a live source (`gh release list`) before trusting local tags. Never move the submodule pin backwards.
- Run `python3 Scripts/audit_python_surface.py --ref <tag>` and classify every reported item in `UPSTREAM.md` as implemented, intentionally unsupported, or deferred.
- Track deferred feature gaps as GitHub issues labeled `upstream-parity`, and reference them from sync PRs (`Closes #<n>` / `Part of #<n>`).
- `UPSTREAM.md` is the canonical record of the vendored pin, verified parity baseline, backlog and intentional deviations. When the pin or baseline changes, update `UPSTREAM.md`, `README.md` and `CHANGELOG.md` together. Change `NOTICE` only when attribution requirements change.

## Versioning

- Release versions match the vendored upstream Python SDK release (`v0.2.189` ships as `0.2.189`).
- Release with the repository skill `.claude/skills/claude-agent-release`: run its feature parity check and get the user's go-ahead first, then release only from the latest `main` with a `Prepare <version> release` commit, a tag without a `v` prefix, and a GitHub release built from the changelog section.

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
