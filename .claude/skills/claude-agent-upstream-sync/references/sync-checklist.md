# Sync Checklist

## 1. Establish the basis

- Valid submodule at `vendor/claude-agent-sdk-python`, tags fetched.
- Latest stable release confirmed from a live source (`gh release list` / `gh release view`).
- Ancestry checked; the pin only moves forward.
- Record: release tag, commit SHA, commit URL, review date, parity target (Python SDK public surface).

## 2. Compare the right inputs

- Public surface: `src/claude_agent_sdk/__init__.py` (`__all__`), `types.py`, `client.py`, `query.py`, `_errors.py`.
- Protocol and process behavior: `_internal/query.py` (control protocol), `_internal/transport/subprocess_cli.py` (CLI flags, environment, minimum CLI version), `_internal/message_parser.py`.
- Sessions: `_internal/sessions.py`, `session_*.py`, `testing/`.
- Behavioral specs: `tests/`, `e2e-tests/`, `examples/`, `CHANGELOG.md`.
- Optional shape reference: TypeScript `sdk.d.ts` (see `typescript-reference.md`).

## 3. Audit

- `python3 Scripts/audit_python_surface.py --ref <tag>`; diff against the previous tag's report.
- Classify every new or still-open item in `UPSTREAM.md`: implemented / intentionally unsupported (reason) / deferred.
- Make sure every deferred feature gap has an `upstream-parity` issue (no duplicates); close or update issues the sync resolves.
- When a Swift rename is verified, add it to `ALIASES` in the script and to the deviations table.

## 4. Port

- Swift sources, tests and fixtures for each selected item.
- `README.md` feature list and examples when public API changes.
- `Demo` builds when public API changes.

## 5. Metadata

- `UPSTREAM.md`
  - vendored pin: tag + SHA
  - verified parity baseline: tag + SHA (advance only when no unclassified items remain for that release)
  - last reviewed date
  - coverage backlog with statuses, TypeScript-only candidates, intentional deviations
- `CHANGELOG.md`: `## [Unreleased]` records the vendored upstream release and user-visible changes, one PR link per bullet; `**Migration:**` bullets call out breaking changes.
- `README.md`: short baseline note matches `UPSTREAM.md`.
- `NOTICE`: legal attribution only; change it only when attribution requirements change.

## 6. Verify and ship

- `swift test`; `swift build` for substantial work.
- Commit meaningful steps, push, open a PR with the compact body from `gap-closure-and-pr-report.md`.
- After merge, release with the `claude-agent-release` skill: parity check first, then the version equals the vendored upstream release (`v0.2.189` -> `0.2.189`), tag without `v`.
