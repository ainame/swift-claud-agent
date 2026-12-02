---
name: claude-agent-release
description: Release this Swift Claude Agent SDK port (`ClaudeAgent`) with a version that matches the vendored `anthropics/claude-agent-sdk-python` release (for example `v0.2.189` ships as `0.2.189`). Runs a feature parity check against the vendored upstream before any release edit, then prepares the changelog, README and UPSTREAM.md, tags from `main` without a `v` prefix, and publishes the GitHub release. Use when the user asks to release, cut a version, tag, publish a GitHub release, or check parity before a release.
---

# Claude Agent Release

Release only what `main` actually ships, at the version of the vendored upstream release, after a parity check the user has seen.

## 1. Preconditions

- Work on `main` with a clean tree, and `HEAD` equal to `origin/main` after `git fetch --tags origin`. Never release from a topic branch, a detached HEAD or a pre-merge commit.
- `git submodule update --init vendor/claude-agent-sdk-python`, then read the pin: `git -C vendor/claude-agent-sdk-python describe --tags --exact-match HEAD`.
- Version = the pin's tag without `v` (`v0.2.189` -> `0.2.189`). If the pin has no exact tag, stop and ask.
- If tag `<version>` already exists (locally, on `origin`, or as a GitHub release), inspect it. If it already points at the right commit, there is nothing to release. If the pin has not moved since the last release, do not invent an upstream-matching version; ask the user how to version a gap-closing release.
- Confirm every sync PR meant for this release is merged into `main` (`gh pr list --state open`). A PR still targeting a deleted or stale base is a blocker.

## 2. Feature parity check (gate)

Do this before editing any release file. Follow [parity-check.md](references/parity-check.md) and produce its report.

- Live upstream check: `gh release list --repo anthropics/claude-agent-sdk-python --limit 5`. A newer stable release than the pin does not block the release, but report it.
- Surface audit: `python3 Scripts/audit_python_surface.py --ref <pin-tag> --missing-only`. Every missing item must map to a row in the `UPSTREAM.md` backlog with a status (implemented, intentionally unsupported, or deferred with a reason). An unclassified item blocks the release.
- Behavior review: read the upstream `CHANGELOG.md` entries between the previous released basis and the pin, and check each user-visible change against `UPSTREAM.md`. The audit only sees names; this step catches behavior changes (defaults, flags, error handling).
- Release scope review: `git log --first-parent <previous-tag>..main` and `git diff <previous-tag>..main -- Sources`. Every public API or behavior change needs a `CHANGELOG.md` bullet, with `**Migration:**` for breaking ones.
- Verification: `swift build`, `swift test`, and `swift build` in `Demo`.
- Show the report to the user and wait for an explicit go-ahead. Fix blockers in a PR first; do not paper over them in release notes.

## 3. Prepare the release commit

Follow the `release-new-version` skill for the generic mechanics, with these repository rules:

- `CHANGELOG.md`: turn `## [Unreleased]` into `## [<version>] - <YYYY-MM-DD>` and leave a fresh empty `## [Unreleased]` above it. Start the section with one line naming the upstream tag and commit, and point remaining gaps to `UPSTREAM.md`. Group bullets under Added / Changed / Fixed / Maintenance, and end every bullet with its PR link (`[#123](https://github.com/ainame/swift-claude-agent/pull/123)`). Build bullets from merged PRs; resolve PR numbers for rebase-merged commits with `gh api repos/ainame/swift-claude-agent/commits/<sha>/pulls`.
- `README.md`: update the line "Version <version> tracks Claude Agent SDK for Python `v<version>` (commit `<sha>`)" and the SwiftPM snippet `from: "<version>"`.
- `UPSTREAM.md`: set "Verified parity baseline" to the pin when the parity check passed, and add or update "Released as: `<version>`".
- Leave `NOTICE` alone unless attribution changed.
- Commit on `main` as `Prepare <version> release` and push `main`.

## 4. Tag and publish

- `git tag -a <version> -m "<version>"` on the pushed release commit, then `git push origin <version>`. Never use a `v` prefix. Move an existing tag only after confirming it is wrong, and only with the user's approval.
- `gh release create <version> --repo ainame/swift-claude-agent --title "<version>" --notes-file <section-file>`, using the new changelog section as the notes. Edit an existing release instead of creating a duplicate.
- Confirm `HEAD`, `origin/main` and `<version>^{}` resolve to the same commit, and report the release URL.

## 5. Report

State the version and upstream tag/commit, the parity report summary (classified counts, blockers found and fixed, top deferred gaps), verification results, the release commit, the tag, and the GitHub release URL.
