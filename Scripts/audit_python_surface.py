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
    "create_sdk_mcp_server": ["createSDKMCPServer"],
    "tool": ["SDKMCPTool"],
    "num_turns": ["numberOfTurns"],
    "fold_session_summary": ["foldSessionSummary"],
    "project_key_for_directory": ["projectKey"],
    "session_store": ["sessionStore"],
    "session_store_flush": ["sessionStoreFlush"],
    "load_timeout_ms": ["loadTimeoutMS"],
    "mirror_error": ["mirrorError"],
    "MirrorErrorMessage": ["MirrorErrorMessage"],
    "BaseHookInput": ["HookInputPayload"],
    "HookJSONOutput": ["HookOutput"],
    "HookInput": ["TypedHookInput"],
    "PreToolUseHookSpecificOutput": ["HookSpecificOutput"],
    "PostToolUseHookSpecificOutput": ["HookSpecificOutput"],
    "PostToolUseFailureHookSpecificOutput": ["HookSpecificOutput"],
    "UserPromptSubmitHookSpecificOutput": ["HookSpecificOutput"],
    "UserPromptExpansionHookSpecificOutput": ["HookSpecificOutput"],
    "SessionStartHookSpecificOutput": ["HookSpecificOutput"],
    "NotificationHookSpecificOutput": ["HookSpecificOutput"],
    "SubagentStartHookSpecificOutput": ["HookSpecificOutput"],
    "PermissionRequestHookSpecificOutput": ["HookSpecificOutput"],
    "PostToolBatchHookSpecificOutput": ["HookSpecificOutput"],
    "StopHookSpecificOutput": ["HookSpecificOutput"],
    "SubagentStopHookSpecificOutput": ["HookSpecificOutput"],
    "PermissionDeniedHookSpecificOutput": ["HookSpecificOutput"],
    "PreModelSwitchHookSpecificOutput": ["HookSpecificOutput"],
    "PostModelSwitchHookSpecificOutput": ["HookSpecificOutput"],
    "ElicitationHookSpecificOutput": ["HookSpecificOutput"],
    "ElicitationResultHookSpecificOutput": ["HookSpecificOutput"],
    "CwdChangedHookSpecificOutput": ["HookSpecificOutput"],
    "FileChangedHookSpecificOutput": ["HookSpecificOutput"],
    "WorktreeCreateHookSpecificOutput": ["HookSpecificOutput"],
    "MessageDisplayHookSpecificOutput": ["HookSpecificOutput"],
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


def find_function(corpus: str, name: str) -> str | None:
    """Like `find`, but only matches a Swift `func` declaration, so a function
    such as `fork_session` is not mistaken for a `forkSession` property."""
    for cand in candidates(name):
        if re.search(r"func\s+" + re.escape(cand) + r"\s*[(<]", corpus):
            return f"func {cand}"
    # A verified alias may map a function to a Swift type (e.g. the `tool`
    # decorator to `SDKMCPTool`).
    for alias in ALIASES.get(name, []):
        if re.search(r"(?<![A-Za-z0-9_])" + re.escape(alias) + r"(?![A-Za-z0-9_])", corpus):
            return alias
    return None


# Upstream dataclasses / TypedDicts whose fields are compared against the
# matching Swift type body. Values are Swift type names.
FIELD_TYPES: dict[str, str] = {
    "AgentDefinition": "AgentDefinition",
    "HookMatcher": "HookMatcher",
    "ToolPermissionContext": "ToolPermissionContext",
    "SandboxSettings": "SandboxSettings",
    "SandboxNetworkConfig": "SandboxNetworkConfig",
    "SystemPromptPreset": "SystemPromptPreset",
    "UserMessage": "UserMessage",
    "AssistantMessage": "AssistantMessage",
    "ResultMessage": "ResultMessage",
    "StreamEvent": "StreamEventMessage",
    "RateLimitInfo": "RateLimitInfo",
    "SDKSessionInfo": "SDKSessionInfo",
    "SessionMessage": "SessionTranscriptMessage",
}

# Upstream `Literal[...]` aliases compared against the matching Swift type.
LITERAL_TYPES: dict[str, str] = {
    "PermissionMode": "PermissionMode",
    "EffortLevel": "EffortLevel",
    "SettingSource": "SettingSource",
    "SdkBeta": "SdkBeta",
    "ThinkingDisplay": "ThinkingDisplay",
    "AssistantMessageError": "AssistantMessageError",
}


def swift_type_body(corpus: str, name: str) -> str | None:
    match = re.search(r"\b(?:struct|enum|class|actor)\s+" + re.escape(name) + r"\b[^{]*\{", corpus)
    if not match:
        return None
    depth = 0
    for index in range(match.end() - 1, len(corpus)):
        char = corpus[index]
        if char == "{":
            depth += 1
        elif char == "}":
            depth -= 1
            if depth == 0:
                return corpus[match.start():index + 1]
    return corpus[match.start():]


def literal_values(source: str, alias: str) -> list[str]:
    match = re.search(r"^" + re.escape(alias) + r"(?:\s*:\s*TypeAlias)?\s*=\s*(.+?)(?=^\S)", source, re.S | re.M)
    if not match:
        return []
    return list(dict.fromkeys(re.findall(r"[\"']([^\"']+)[\"']", match.group(1))))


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


def section(
    title: str,
    items: list[str],
    corpus: str,
    missing_only: bool,
    finder=find,
) -> tuple[str, int, int]:
    rows = []
    hit = 0
    for item in items:
        where = finder(corpus, item)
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

    all_exports = [name for name in exports(up) if name != "__version__"]
    functions = [name for name in all_exports if re.fullmatch(r"[a-z][a-z0-9_]*", name)]
    types_and_constants = [name for name in all_exports if name not in functions]

    def literal_finder(swift_type: str):
        body = swift_type_body(corpus, swift_type) or ""
        def finder(_corpus: str, value: str) -> str | None:
            if f'"{value}"' in body:
                return f'"{value}" in {swift_type}'
            for cand in candidates(value.replace("-", "_")):
                if re.search(r"\bcase\s+`?" + re.escape(cand) + r"`?\b", body) or re.search(r"\bstatic\s+let\s+" + re.escape(cand) + r"\b", body):
                    return f"{cand} in {swift_type}"
            return None
        return finder

    def field_finder(swift_type: str):
        body = swift_type_body(corpus, swift_type)
        def finder(_corpus: str, field: str) -> str | None:
            if body is None:
                return None
            where = find(body, field)
            return f"{where} in {swift_type}" if where else None
        return finder

    sections = [
        ("Public types and constants (`__all__`)", types_and_constants, find),
        ("Public functions (`__all__`)", functions, find_function),
        ("`ClaudeAgentOptions` fields", class_fields(types_src, "ClaudeAgentOptions")),
        ("`ClaudeSDKClient` public methods", public_methods(client_src, "ClaudeSDKClient")),
        ("CLI flags (subprocess transport)", cli_flags(transport_src)),
        ("Control protocol subtypes", control_subtypes(types_src, query_src, client_src)),
        ("Message parser `type`/`subtype` cases", parser_cases(parser_src)),
        ("Hook events", hook_events(types_src)),
    ]
    sections = [entry if len(entry) == 3 else (*entry, find) for entry in sections]
    for upstream_type, swift_type in FIELD_TYPES.items():
        sections.append((f"`{upstream_type}` fields (Swift `{swift_type}`)", class_fields(types_src, upstream_type), field_finder(swift_type)))
    for alias, swift_type in LITERAL_TYPES.items():
        sections.append((f"`{alias}` values (Swift `{swift_type}`)", literal_values(types_src, alias), literal_finder(swift_type)))

    print("# Upstream Python SDK surface inventory\n")
    print(f"Upstream: `anthropics/claude-agent-sdk-python` {up.describe()}\n")
    print("Matches are review candidates found by name in `Sources/`, not verified parity.\n")
    total_hit = total = 0
    rendered = []
    for title, items, finder in sections:
        text, hit, count = section(title, items, corpus, args.missing_only, finder)
        total_hit += hit
        total += count
        rendered.append(text)
    print(f"Overall: {total_hit}/{total} items with a Swift candidate.\n")
    print("\n".join(rendered))
    return 0


if __name__ == "__main__":
    sys.exit(main())
