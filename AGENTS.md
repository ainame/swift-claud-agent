# AGENTS.md

## Scope

These instructions apply to the entire repository.

## Project Purpose

- This repository is a Swift port of the OSS Claude Agent SDK for Python.
- The Python SDK is the public-surface source of truth.

## Technical Requirements

- Use Swift 6.2.x.
- Support macOS and Linux at minimum.
- Use [`swift-subprocess`](https://github.com/swiftlang/swift-subprocess) for spawning and managing the `claude` subprocess.
- Assume the `claude` command is available on `PATH`.

## Implementation Rules

- Preserve API parity with the OSS Python SDK where it makes sense in Swift.
- Prefer strongly typed Swift models for stable protocol fields.
- Keep intentionally open-ended protocol payloads as flexible JSON representations when narrowing them would be brittle.
- Do not replace the subprocess transport architecture unless a missing upstream feature requires it.
- Preserve attribution and licensing files.

## Verification

- Run `swift test` for behavior changes.
- Run `swift build` before finishing substantial implementation work.
- If a change affects command-line encoding, control protocol handling, or session parsing, add or update tests.

## Git Workflow

- Make git commits for meaningful changes.
- Use tags without a `v` prefix.
- Do not amend commits unless explicitly requested.

## CI

- Never use `swift-actions/setup-swift@v2` in GitHub Actions.

## Editing Guidance

- Prefer ASCII in source files unless an existing file already requires otherwise.
- Keep README and tests aligned with public API changes.
