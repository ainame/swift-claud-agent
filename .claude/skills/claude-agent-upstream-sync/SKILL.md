---
name: claude-agent-upstream-sync
description: Sync this Swift Claude Agent SDK port (`ClaudeAgent`) with the latest stable `anthropics/claude-agent-sdk-python` release. Moves the vendored `vendor/claude-agent-sdk-python` pin, audits the full public surface with `Scripts/audit_python_surface.py`, closes a focused parity gap per PR, and refreshes `UPSTREAM.md`, `README.md` and `CHANGELOG.md`. The TypeScript SDK's published type definitions serve only as a secondary reference for wire shapes. Use when the user asks to sync upstream, bump the vendored Python SDK, catch up with new Python SDK releases, close parity gaps, or refresh the recorded upstream basis.
---

# Claude Agent Upstream Sync

Sync this Swift port against the OSS Claude Agent SDK for Python, then update code, tests and metadata together. Each PR this workflow creates or updates also attempts one focused, reviewable parity gap; gaps left by earlier syncs count even when upstream did not change them.

## Upstream sources

- **Primary (parity target, attribution):** `anthropics/claude-agent-sdk-python`, vendored at `vendor/claude-agent-sdk-python`. MIT licensed. Its source, tests and examples are the behavioral specification. Only this repository may be ported from.
- **Secondary (shape reference only):** the type definitions in the published npm package `@anthropic-ai/claude-agent-sdk` (`sdk.d.ts`, `sdk-tools.d.ts`). The TypeScript SDK is not open source and its package is proprietary. Read the type definitions to confirm wire field names, optionality, union variants and upcoming features. Never vendor, commit, copy or translate its code or doc comments. Read [typescript-reference.md](references/typescript-reference.md) before using it.
- Do not change the parity target to the TypeScript SDK. When TypeScript exposes something Python does not, record it as a TypeScript-only candidate in `UPSTREAM.md`; implement it only when the user asks or Python adopts it.

## Workflow

1. **Prepare the repository.**
   - Read `AGENTS.md`, `UPSTREAM.md`, `README.md` and `CHANGELOG.md`.
   - Work on a topic branch from up-to-date `main` (for example `sync/python-v0.2.189`). If the worktree is dirty with user changes, stop and ask; if it is detached or stale with no user changes, create a fresh worktree from `origin/main`.
   - Ensure the submodule is a valid checkout: `git submodule update --init --recursive vendor/claude-agent-sdk-python`, then `git -C vendor/claude-agent-sdk-python fetch --tags origin`. An empty or uninitialized submodule must never be used to conclude that no new release exists.
2. **Resolve the upstream basis.**
   - Resolve the latest stable release from a live source: `gh release list --repo anthropics/claude-agent-sdk-python --limit 5` or `gh release view`. Tags look like `v0.2.189`; skip pre-releases.
   - If the live check is blocked, treat local tags as a stale fallback, say so, and do not report a no-op as authoritative.
   - Check ancestry before moving the pin: `git -C vendor/claude-agent-sdk-python merge-base --is-ancestor <current-pin> <target-tag>`. Never move the pin backwards.
   - Record the exact commit SHA of the target tag, not only the tag name.
   - If the target tag is already the vendored pin and `UPSTREAM.md` is current, finish as a verified no-op: no PR, no forced gap work.
3. **Audit the complete surface.**
   - `python3 Scripts/audit_python_surface.py --ref <target-tag> > <scratchpad>/audit.md` (add `--missing-only` for a short list). Compare it with the previous basis (`--ref <old-tag>`) and with the backlog in `UPSTREAM.md`.
   - Review what the script cannot see: `git -C vendor/claude-agent-sdk-python diff <old>..<new> -- src tests examples CHANGELOG.md`, including control-protocol handling in `_internal/query.py`, CLI argument building in `_internal/transport/subprocess_cli.py`, message parsing, session helpers and new modules.
   - A name match from the script is a review candidate, not proof of parity; a miss may be an intentional Swift rename. Classify every reviewed item in `UPSTREAM.md` as implemented, intentionally unsupported (with reason), or deferred. Carry deferred items forward until verified.
   - Track each deferred feature gap as a GitHub issue labeled `upstream-parity` (English title and body: upstream version, upstream files, current Swift state, expected behavior). Before filing, check `gh issue list --repo ainame/swift-claude-agent --label upstream-parity --state all` to avoid duplicates; update an existing issue instead.
   - Optionally confirm wire shapes in the TypeScript type definitions (see the reference file) and note TypeScript-only candidates.
4. **Choose the PR scope.**
   - Candidates are new upstream changes plus the open `upstream-parity` issues (`gh issue list --repo ainame/swift-claude-agent --label upstream-parity --state open`) and any deferred `UPSTREAM.md` rows without an issue yet.
   - Small release delta: port the whole delta in one PR.
   - Large backlog (many releases behind): move the pin to the latest stable tag, record the backlog in `UPSTREAM.md`, and port it in a series of cohesive PRs ranked by user impact and effort. Prefer runtime correctness (message parsing that would otherwise fail, control-protocol requests the CLI now sends, CLI flags) before new convenience APIs.
   - Follow [gap closure and PR reporting](references/gap-closure-and-pr-report.md) for ranking, optional second-agent support and the PR body.
5. **Port end to end.**
   - Trace each selected item through public options, CLI argument encoding, control-protocol request/response handling, message decoding and the public Swift types.
   - Keep the `ClaudeAgent` (static) / `ClaudeAgentClient` (connected) split. Session helpers stay async and return empty arrays for missing data.
   - Use strong Swift types for stable fields; keep open-ended payloads as `JSONValue`. Preserve unknown message types and fields instead of failing.
   - Add or update tests and fixtures for every behavior change, using upstream-shaped JSON. Command-line encoding, control protocol and session parsing changes always need tests.
   - Keep intentional Swift deviations and record new ones in `UPSTREAM.md`.
6. **Refresh metadata in the same change.**
   - Keep the submodule pointer, `UPSTREAM.md` and `CHANGELOG.md` aligned. See [sync-checklist.md](references/sync-checklist.md) for the fields.
   - `UPSTREAM.md` distinguishes the vendored pin from the verified parity baseline. Advance the verified parity baseline only when the audit for that release has no unclassified items.
   - Update `README.md` when supported features or the recorded baseline change, including the line "Version <x> tracks Claude Agent SDK for Python <x>". Update `NOTICE` only when legal attribution changes.
   - Add `CHANGELOG.md` entries under `## [Unreleased]`, each ending with a link to its PR.
7. **Verify.** Run `swift test` (and `swift build` for substantial work). Build `Demo` when the public API changes. Report pending or unavailable checks honestly.
8. **Ship.**
   - Commit each meaningful change. Push the branch and open a PR whenever the run changed the repository, including metadata-only and workflow-only changes.
   - In the PR body, write `Closes #<n>` for each `upstream-parity` issue the PR fully resolves, and `Part of #<n>` for partial progress (comment on the issue with what remains).
   - If push or PR creation is blocked, keep the local commits and report the exact blocker.
   - Release versions match the vendored upstream release: syncing to `v0.2.189` ships as `0.2.189` (tag without `v`). When a release spans several sync PRs, release once after the last one merges.
   - After the sync PRs merge, release with the repository skill `claude-agent-release`, which runs the feature parity check first and then tags `main`. Never tag a topic branch or a pre-merge commit.
   - If a sync only closes gaps without moving the pin, do not invent a new upstream-matching version; ask the user how to version it.
9. **Report.** State the release tag and commit, the parity target (Python SDK), what was ported, which metadata files changed, the remaining backlog, and whether second-agent support actually ran.

## Practical commands

```bash
gh release list --repo anthropics/claude-agent-sdk-python --limit 5
git submodule update --init --recursive vendor/claude-agent-sdk-python
git -C vendor/claude-agent-sdk-python fetch --tags origin
git -C vendor/claude-agent-sdk-python merge-base --is-ancestor <current-pin> <target-tag>
python3 Scripts/audit_python_surface.py --ref <target-tag> --missing-only
git -C vendor/claude-agent-sdk-python log --oneline <old>..<new> -- src
git -C vendor/claude-agent-sdk-python diff <old>..<new> -- src/claude_agent_sdk tests
Scripts/fetch_typescript_types.sh <scratchpad>/ts-sdk   # optional, secondary reference
git -C vendor/claude-agent-sdk-python checkout <target-tag>
swift test
```
