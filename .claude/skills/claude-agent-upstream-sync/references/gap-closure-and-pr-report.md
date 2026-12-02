# Gap Closure and PR Reporting

Apply this before finalizing every PR created or updated by the sync skill, including pin-only, metadata-only and workflow-only PRs. A verified no-op with no repository changes needs no PR and no gap work.

## Choose a reviewable gap

1. Compare the fresh audit with the open `upstream-parity` issues and the backlog in `UPSTREAM.md`. Old gaps count as well as new ones; file an issue for any deferred gap that has none.
2. Rank candidates by user impact and effort (1-10 estimates are enough). Prefer, in order:
   - decoding failures or dropped data for messages the current CLI emits
   - control-protocol requests the CLI sends that Swift cannot answer
   - CLI flags and options that change behavior
   - new public APIs (sessions, mutations, stores), then cosmetic coverage
3. Pick one cohesive slice that can be implemented and tested in this PR. State the before/after and the acceptance evidence. Record residual scope.
4. Implement through public API, encoding, dispatch and tests. If no safe slice fits, record the concrete reason and next step. Never invent work to fill a quota.

## Optional second-agent support

A second agent can help explore, implement a bounded slice, or review the diff independently.

- When the orchestrator is Claude Code, a Codex CLI run (`codex exec`) with a bounded, read-only review brief is a good independent reviewer.
- When the orchestrator is Codex, follow the `claude-delegate` skill if available.
- Give the delegate the repository instructions, exact upstream tag and SHA, selected gap, owned files and gate commands. It must not commit, push, merge or release.
- The orchestrator reviews the whole diff and runs the checks itself. A delegate's claimed test results are not evidence.
- If the second agent is unavailable or fails (missing CLI, auth, quota), record the real blocker in one line and continue. Never claim a review that did not run.

## PR body

```markdown
Upstream: <release link> (<commit link, short SHA>) · Python SDK parity.

## Changes
- <User-visible outcome, including the gap closed or why it stays deferred.>
- <Other meaningful outcomes; 3-5 bullets total.>

## Compatibility
- <Actual migration or behavior change; omit when none.>

## Validation
- <Checks actually run and results.>
- Second agent: <role and outcome, or the real blocker; omit if not attempted.>
- TypeScript types: <package version consulted and what it confirmed; omit if unused.>

## Remaining
- <Top 1-2 residual gaps with their issue links; link UPSTREAM.md for the full backlog.>

Closes #<n> <!-- one line per upstream-parity issue fully resolved; use "Part of #<n>" otherwise -->
```

- Simple PRs: about 60-120 words; larger syncs: 150-250 words, excluding URLs.
- Link `UPSTREAM.md` and `CHANGELOG.md` instead of enumerating every type or gap.
- Rewrite the body when scope changes; do not append progress logs.
- Omit credentials, local filesystem paths and transcript details.
