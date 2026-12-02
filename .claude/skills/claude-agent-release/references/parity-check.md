# Feature Parity Check

Run this against the vendored pin before every release, and whenever the user asks for a parity check. It is read-only: findings that need code go into a PR, not into the release commit.

## Inputs

- Pin tag and commit: `git -C vendor/claude-agent-sdk-python describe --tags --exact-match HEAD` and `rev-parse HEAD`.
- Previous released basis: the `Released as` / baseline lines in `UPSTREAM.md` and the previous git tag.
- Latest stable upstream: `gh release list --repo anthropics/claude-agent-sdk-python --limit 5`.

## Steps

1. **Surface audit.** `python3 Scripts/audit_python_surface.py --ref <pin-tag> --missing-only`. For each missing item, find its `UPSTREAM.md` backlog row and status. List items with no row as blockers. A name match is not proof of parity, so spot-check a few "candidate" items in the code as well.
2. **Upstream changelog.** Read `vendor/claude-agent-sdk-python/CHANGELOG.md` from the previous basis to the pin. For each user-visible feature, behavior change or deprecation, record: implemented (with the Swift API), intentionally unsupported (reason), or deferred (reason). Changes to defaults, CLI flags, environment variables, error types and message parsing matter most.
3. **Wire behavior spot checks.** Compare these upstream sources with the Swift implementation, focusing on anything changed since the previous basis:
   - `_internal/transport/subprocess_cli.py` `_build_command` and environment setup vs `ClaudeAgentProcess.buildArguments` / `buildEnvironment`
   - `_internal/query.py` initialize request and control-request handling vs `ClaudeAgentProcess`
   - `_internal/message_parser.py` vs `MessageParser`
   - `_internal/sessions.py` public helpers vs `Sessions.swift`
4. **Tests.** Check that new behavior has Swift tests mirroring upstream fixtures where they exist (`tests/test_message_parser.py`, `tests/test_transport.py`, `tests/test_sessions.py`).
5. **TypeScript reference (optional).** If the TypeScript type definitions (see the sync skill's `typescript-reference.md`) show wire fields that the Swift decoder would reject, note them as robustness issues.

## Report format

```markdown
Parity check: Python SDK <pin-tag> (<short sha>) · latest stable upstream <tag>

- Audit: <n>/<total> items with Swift candidates; <k> missing, all classified | <b> unclassified (blockers)
- Upstream changelog <prev>..<pin>: <x> implemented, <y> deferred, <z> intentionally unsupported
- Blockers: <none | list with file:line and next step>
- Notable deferred gaps: <top 3, linking UPSTREAM.md>
- Verification: swift build / swift test (<count> tests) / Demo build
- Recommendation: release <version> | fix blockers first
```

Keep the report under about 200 words. Update `UPSTREAM.md` only through a PR when the check finds missing or wrong classifications.
