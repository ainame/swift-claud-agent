#!/usr/bin/env python3
"""Inventory the upstream Python SDK surface and look for Swift candidates.

Reads the vendored `anthropics/claude-agent-sdk-python` checkout (or any git
ref inside it) and prints a Markdown report of:

- public exports (`claude_agent_sdk.__all__`)
- `ClaudeAgentOptions` fields
- public `ClaudeSDKClient` methods
- CLI flags passed by the subprocess transport
- control-protocol request subtypes
- message `type` / `subtype` values handled by the message parser
- hook event names

For each item it searches `Sources/` for a likely Swift spelling (the literal
wire string, or a camelCase / PascalCase identifier). A match is only a review
candidate, not proof of parity; a miss is only a probable gap.

Usage:
    python3 Scripts/audit_python_surface.py                 # vendored HEAD
    python3 Scripts/audit_python_surface.py --ref v0.2.189  # any upstream ref
    python3 Scripts/audit_python_surface.py --missing-only
"""

from __future__ import annotations

import argparse
import ast
import re
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
DEFAULT_UPSTREAM = REPO / "vendor" / "claude-agent-sdk-python"
PKG = "src/claude_agent_sdk"

# Known Swift renames recorded as intentional deviations in UPSTREAM.md.
# Keep this list short: add an entry only after verifying the Swift API covers
# the upstream item. Values are Swift identifiers searched in `Sources/`.
ALIASES: dict[str, list[str]] = {
    "add_dirs": ["addDirectories"],
    "extra_args": ["extraArguments"],
    "debug_stderr": ["stderrHandler"],
    "CLINotFoundError": ["cliNotFound"],
    "CLIJSONDecodeError": ["invalidJSONLine"],
    "ProcessError": ["processExited"],
    "PermissionResultAllow": ["PermissionResult"],
    "PermissionResultDeny": ["PermissionResult"],
    "ThinkingConfigAdaptive": ["ThinkingConfig"],
    "ThinkingConfigEnabled": ["ThinkingConfig"],
    "ThinkingConfigDisabled": ["ThinkingConfig"],
    "SystemInitMcpServer": ["MCPServer"],
    "SystemInitPlugin": ["SystemInitData"],
    "SystemInitPluginError": ["PluginError"],
    "ResultError": ["resultError"],
    "TERMINAL_TASK_STATUSES": ["terminalTaskStatuses"],
    "strict_mcp_config": ["strictMCPConfig"],
    "CLIConnectionError": ["connectionFailed"],
}


class Upstream:
    def __init__(self, root: Path, ref: str | None) -> None:
        self.root = root
        self.ref = ref

    def read(self, rel: str) -> str:
        if self.ref is None:
            path = self.root / rel
            return path.read_text() if path.exists() else ""
        result = subprocess.run(
            ["git", "-C", str(self.root), "show", f"{self.ref}:{rel}"],
            capture_output=True,
            text=True,
        )
        return result.stdout if result.returncode == 0 else ""

    def describe(self) -> str:
        ref = self.ref or "HEAD"
        sha = subprocess.run(
            ["git", "-C", str(self.root), "rev-parse", f"{ref}^{{commit}}"],
            capture_output=True,
            text=True,
        ).stdout.strip()
        tag = subprocess.run(
            ["git", "-C", str(self.root), "describe", "--tags", "--exact-match", sha],
            capture_output=True,
            text=True,
        ).stdout.strip()
        return f"{tag or ref} ({sha or 'unknown commit'})"


def camel(name: str) -> str:
    parts = [p for p in name.split("_") if p]
    if not parts:
        return name
    return parts[0] + "".join(p[:1].upper() + p[1:] for p in parts[1:])


def pascal(name: str) -> str:
    c = camel(name)
    return c[:1].upper() + c[1:]


def swift_corpus() -> str:
    return "\n".join(p.read_text() for p in sorted((REPO / "Sources").rglob("*.swift")))


def candidates(name: str) -> list[str]:
    out = {name, camel(name), pascal(name), *ALIASES.get(name, [])}
    # Python-only prefixes that the Swift port drops or renames.
    for prefix in ("ClaudeSDK", "SDK", "Sdk"):
        if name.startswith(prefix) and len(name) > len(prefix):
            out.add(name[len(prefix):])
    if name.startswith("--"):
        out = {name}
    return sorted(out)


def find(corpus: str, name: str) -> str | None:
    for cand in candidates(name):
        if len(cand) < 3:
            continue
        if re.search(r"(?<![A-Za-z0-9_])" + re.escape(cand) + r"(?![A-Za-z0-9_])", corpus):
            return cand
    lower = corpus.lower()
    for cand in candidates(name):
        if len(cand) >= 6 and cand.lower() in lower:
            return cand.lower() + " (case-insensitive)"
    return None


def exports(up: Upstream) -> list[str]:
    tree = ast.parse(up.read(f"{PKG}/__init__.py") or "")
    for node in tree.body:
        if isinstance(node, ast.Assign) and any(
            isinstance(t, ast.Name) and t.id == "__all__" for t in node.targets
        ):
            return [ast.literal_eval(e) for e in node.value.elts]  # type: ignore[attr-defined]
    return []


def class_fields(source: str, cls: str) -> list[str]:
    tree = ast.parse(source or "")
    for node in ast.walk(tree):
        if isinstance(node, ast.ClassDef) and node.name == cls:
            return [
                stmt.target.id
                for stmt in node.body
                if isinstance(stmt, ast.AnnAssign) and isinstance(stmt.target, ast.Name)
            ]
    return []


def public_methods(source: str, cls: str) -> list[str]:
    tree = ast.parse(source or "")
    for node in ast.walk(tree):
        if isinstance(node, ast.ClassDef) and node.name == cls:
            return [
                stmt.name
                for stmt in node.body
                if isinstance(stmt, (ast.FunctionDef, ast.AsyncFunctionDef))
                and not stmt.name.startswith("_")
            ]
    return []


def cli_flags(source: str) -> list[str]:
    return sorted(set(re.findall(r"[\"'](--[a-z][a-z0-9-]+)[\"']", source)))


def control_subtypes(*sources: str) -> list[str]:
    found: set[str] = set()
    for src in sources:
        found.update(re.findall(r"[\"']subtype[\"']\s*:\s*[\"']([a-z_]+)[\"']", src))
        found.update(re.findall(r"subtype\s*==\s*[\"']([a-z_]+)[\"']", src))
        found.update(re.findall(r"subtype:\s*Literal\[[\"']([a-z_]+)[\"']\]", src))
    return sorted(found)


def parser_cases(source: str) -> list[str]:
    return sorted(set(re.findall(r"case\s+[\"']([a-z_]+)[\"']\s*:", source)))


def hook_events(source: str) -> list[str]:
    match = re.search(r"HookEvent\s*=\s*\((.*?)\)\n", source, re.S) or re.search(
        r"HookEvent\s*=\s*(Literal\[.*?\])\n", source, re.S
    )
    if not match:
        return []
    return sorted(set(re.findall(r"[\"']([A-Za-z]+)[\"']", match.group(1))))


def section(title: str, items: list[str], corpus: str, missing_only: bool) -> tuple[str, int, int]:
    rows = []
    hit = 0
    for item in items:
        where = find(corpus, item)
        if where:
            hit += 1
            if missing_only:
                continue
        rows.append(f"| `{item}` | {'candidate: `' + where + '`' if where else '**missing**'} |")
    body = [f"## {title}", "", f"{hit}/{len(items)} with a Swift candidate.", ""]
    if rows:
        body += ["| Upstream | Swift |", "| --- | --- |", *rows]
    return "\n".join(body) + "\n", hit, len(items)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--upstream", type=Path, default=DEFAULT_UPSTREAM)
    ap.add_argument("--ref", help="git ref inside the upstream checkout (default: working tree)")
    ap.add_argument("--missing-only", action="store_true", help="list only items without a Swift candidate")
    args = ap.parse_args()

    up = Upstream(args.upstream, args.ref)
    types_src = up.read(f"{PKG}/types.py")
    if not types_src:
        print(f"error: cannot read {PKG}/types.py from {args.upstream} ({args.ref or 'working tree'})", file=sys.stderr)
        return 1
    client_src = up.read(f"{PKG}/client.py")
    query_src = up.read(f"{PKG}/_internal/query.py")
    transport_src = up.read(f"{PKG}/_internal/transport/subprocess_cli.py")
    parser_src = up.read(f"{PKG}/_internal/message_parser.py")
    corpus = swift_corpus()

    sections = [
        ("Public exports (`__all__`)", exports(up)),
        ("`ClaudeAgentOptions` fields", class_fields(types_src, "ClaudeAgentOptions")),
        ("`ClaudeSDKClient` public methods", public_methods(client_src, "ClaudeSDKClient")),
        ("CLI flags (subprocess transport)", cli_flags(transport_src)),
        ("Control protocol subtypes", control_subtypes(types_src, query_src, client_src)),
        ("Message parser `type`/`subtype` cases", parser_cases(parser_src)),
        ("Hook events", hook_events(types_src)),
    ]

    print("# Upstream Python SDK surface inventory\n")
    print(f"Upstream: `anthropics/claude-agent-sdk-python` {up.describe()}\n")
    print("Matches are review candidates found by name in `Sources/`, not verified parity.\n")
    total_hit = total = 0
    rendered = []
    for title, items in sections:
        text, hit, count = section(title, items, corpus, args.missing_only)
        total_hit += hit
        total += count
        rendered.append(text)
    print(f"Overall: {total_hit}/{total} items with a Swift candidate.\n")
    print("\n".join(rendered))
    return 0


if __name__ == "__main__":
    sys.exit(main())
