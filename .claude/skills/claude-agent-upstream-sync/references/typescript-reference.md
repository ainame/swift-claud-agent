# TypeScript SDK Type Definitions (Secondary Reference)

`@anthropic-ai/claude-agent-sdk` (source repo `anthropics/claude-agent-sdk-typescript`) drives the same `claude` CLI protocol as the Python SDK and usually ships features first. Its repository contains no source code, and the npm package's license is proprietary ("All rights reserved", subject to Anthropic's Commercial Terms of Service). Treat it as documentation of the wire protocol, not as portable material.

## Allowed use

- Read `sdk.d.ts` and `sdk-tools.d.ts` to confirm:
  - wire field names and casing, optional vs. required fields, literal values
  - the variants of discriminated unions such as `SDKMessage`, which map well to Swift enums with associated values
  - control-request and hook payload shapes the Python SDK leaves as loose dicts
  - features present in TypeScript but not yet in Python (record them as TypeScript-only candidates)
- Read the public `CHANGELOG.md` in `anthropics/claude-agent-sdk-typescript` for release context.

## Not allowed

- Committing, vendoring or submoduling the npm package or any of its files.
- Copying or translating its JavaScript, type declarations or doc comments into this repository. Write Swift types and documentation in your own words from the observed wire shape.
- Citing it as the parity target or attribution source in `NOTICE`, `README.md` or `UPSTREAM.md`. `UPSTREAM.md` may mention it only as a secondary reference and list TypeScript-only candidates.
- Implementing TypeScript-only features without the user's request.

## How to fetch

Extract into a scratch directory outside the repository:

```bash
Scripts/fetch_typescript_types.sh <scratchpad>/ts-sdk          # latest
Scripts/fetch_typescript_types.sh <scratchpad>/ts-sdk 0.3.334  # specific version
grep -n "export declare type SDKMessage =" <scratchpad>/ts-sdk/package/sdk.d.ts
```

The script refuses output paths inside the repository. Record the TypeScript package version you consulted in the PR's Validation bullet or in `UPSTREAM.md` when it informed a decision.

## When sources disagree

Python wins for parity and behavior. If the TypeScript types show a field Python does not model yet, accept and preserve it (for example via `JSONValue` or unknown-field passthrough) rather than rejecting the message, and note the difference in `UPSTREAM.md`.
