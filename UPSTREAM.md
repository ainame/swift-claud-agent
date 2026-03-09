# Upstream

This repository ports the OSS Claude Agent SDK for Python to Swift.

## Current Baseline

- Upstream repository: <https://github.com/anthropics/claude-agent-sdk-python>
- Release inspected locally: `v0.1.48`
- Commit inspected locally: `d6f035259f2d7ac0ec284fc1aa1211ac2cd7ca8b`
- Local checkout used for inspection: `/Users/ainame/ghq/github.com/anthropics/claude-agent-sdk-python`

## Source Of Truth

- Python SDK behavior and public surface are the parity source of truth.
- `NOTICE` is the legal attribution/source-of-truth record for upstream provenance.
- This file is the maintainer-facing summary of the current upstream baseline and sync process.

## Files To Keep In Sync

- [NOTICE](/Users/ainame/ghq/github.com/ainame/swift-claude-agent/NOTICE)
  - Record the upstream repository, exact commit, and matching release tag if one exists.
- [README.md](/Users/ainame/ghq/github.com/ainame/swift-claude-agent/README.md)
  - Keep the short baseline note aligned with this file and `NOTICE`.
- [CHANGELOG.md](/Users/ainame/ghq/github.com/ainame/swift-claude-agent/CHANGELOG.md)
  - Record the upstream baseline in the release that introduces or advances it.
- [AGENTS.md](/Users/ainame/ghq/github.com/ainame/swift-claude-agent/AGENTS.md)
  - Keep the maintenance guidance aligned with this file.

## Refresh Procedure

1. Inspect the upstream repo locally with `ghq`.
2. Resolve the exact commit and matching tag:

```bash
git -C /Users/ainame/ghq/github.com/anthropics/claude-agent-sdk-python rev-parse HEAD
git -C /Users/ainame/ghq/github.com/anthropics/claude-agent-sdk-python describe --tags --exact-match <commit>
```

3. Port the upstream changes across code, tests, fixtures, and docs.
4. Update this file, `NOTICE`, `README.md`, and `CHANGELOG.md` together if the baseline changed.
5. Verify with `swift test` and `swift build`.
