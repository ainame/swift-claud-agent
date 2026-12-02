#!/usr/bin/env python3
import json
import os
import sys

LOG_PATH = os.environ.get("MOCK_LOG_PATH")


def emit(payload):
    log(f"emit {payload}")
    # MOCK_RAW_UNICODE keeps U+2028/U+2029 unescaped, like the Node CLI's JSON.stringify.
    sys.stdout.write(json.dumps(payload, ensure_ascii=os.environ.get("MOCK_RAW_UNICODE") != "1") + "\n")
    sys.stdout.flush()


def log(message):
    if not LOG_PATH:
        return
    with open(LOG_PATH, "a", encoding="utf-8") as handle:
        handle.write(message + "\n")


def make_success_response(request_id, response=None):
    return {
        "type": "control_response",
        "response": {
            "request_id": request_id,
            "subtype": "success",
            "response": response or {},
        },
    }


def main():
    if len(sys.argv) > 1 and sys.argv[1] == "--version":
        log("version")
        sys.stdout.write("2.0.0\n")
        sys.stdout.flush()
        return 0

    log(json.dumps({"argv": sys.argv[1:]}))
    log(
        json.dumps(
            {
                "env": {
                    key: os.environ[key]
                    for key in sorted(os.environ)
                    if key.startswith("CLAUDE_") or key.startswith("MOCK_") or key == "PWD"
                }
            }
        )
    )

    if os.environ.get("MOCK_STDOUT_NOISE") == "1":
        sys.stdout.write("[SandboxDebug] not json\n\n")
        sys.stdout.flush()

    config_dir = os.environ.get("CLAUDE_CONFIG_DIR", "")
    mirror_enabled = "--session-mirror" in sys.argv
    resume_arg = next((arg.split("=", 1)[1] for arg in sys.argv if arg.startswith("--resume=")), None)
    if resume_arg and config_dir:
        projects = os.path.join(config_dir, "projects")
        found = []
        for root, _dirs, files in os.walk(projects):
            for name in files:
                found.append(os.path.relpath(os.path.join(root, name), projects))
        log(json.dumps({"resume": {"session": resume_arg, "files": sorted(found)}}))

    def emit_mirror(entries):
        if not mirror_enabled or not config_dir:
            return
        project_key = os.environ.get("MOCK_PROJECT_KEY", "mock-project")
        session = os.environ.get("MOCK_MIRROR_SESSION", "11111111-2222-3333-4444-555555555555")
        emit(
            {
                "type": "transcript_mirror",
                "filePath": os.path.join(config_dir, "projects", project_key, f"{session}.jsonl"),
                "entries": entries,
            }
        )
        emit(
            {
                "type": "transcript_mirror",
                "filePath": os.path.join(config_dir, "projects", project_key, session, "subagents", "agent-sub.jsonl"),
                "entries": [{"type": "user", "uuid": "sub-1", "message": {"role": "user", "content": "sub task"}}],
            }
        )

    turns = 0
    session_id = "mock-session"
    hook_callback_id = None
    mcp_server_name = None
    active_prompt = None
    pending_actions = []
    waiting_request_id = None
    sent_assistant = False
    emitted_result = False

    if "--mcp-config" in sys.argv:
        mcp_index = sys.argv.index("--mcp-config")
        config = json.loads(sys.argv[mcp_index + 1])
        servers = config.get("mcpServers", {})
        if servers:
            mcp_server_name = next(iter(servers.keys()))

    def queue_actions():
        actions = []
        if os.environ.get("MOCK_CAN_USE_TOOL") == "1":
            actions.append(
                {
                    "type": "control_request",
                    "request_id": "can-use-tool-1",
                    "request": {
                        "subtype": "can_use_tool",
                        "tool_name": "Bash",
                        "input": {"command": "echo test"},
                        "permission_suggestions": [{"type": "setMode", "mode": "acceptEdits"}],
                        "tool_use_id": "toolu_mock_1",
                        "agent_id": "agent-7",
                        "blocked_path": "/etc/hosts",
                        "decision_reason": "Hook asked",
                        "title": "Claude wants to run echo test",
                        "display_name": "Run command",
                        "description": "Runs a shell command",
                    },
                }
            )
        if os.environ.get("MOCK_HOOK") == "1" and hook_callback_id:
            actions.append(
                {
                    "type": "control_request",
                    "request_id": "hook-1",
                    "request": {
                        "subtype": "hook_callback",
                        "callback_id": hook_callback_id,
                        "input": {
                            "hook_event_name": "PreToolUse",
                            "tool_name": "Bash",
                            "tool_input": {"command": "ls"},
                            "tool_use_id": "tool-123",
                            "session_id": "mock-session",
                            "transcript_path": "/tmp/t.jsonl",
                            "cwd": "/work",
                            "effort": {"level": "high"},
                            "agent_id": "sub-1",
                        },
                        "tool_use_id": "tool-123",
                    },
                }
            )
        if os.environ.get("MOCK_MCP") == "1" and mcp_server_name:
            actions.extend(
                [
                    {
                        "type": "control_request",
                        "request_id": "mcp-init",
                        "request": {
                            "subtype": "mcp_message",
                            "server_name": mcp_server_name,
                            "message": {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {}},
                        },
                    },
                    {
                        "type": "control_request",
                        "request_id": "mcp-list",
                        "request": {
                            "subtype": "mcp_message",
                            "server_name": mcp_server_name,
                            "message": {"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}},
                        },
                    },
                    {
                        "type": "control_request",
                        "request_id": "mcp-call",
                        "request": {
                            "subtype": "mcp_message",
                            "server_name": mcp_server_name,
                            "message": {
                                "jsonrpc": "2.0",
                                "id": 3,
                                "method": "tools/call",
                                "params": {"name": "echo_tool", "arguments": {"text": active_prompt}},
                            },
                        },
                    },
                ]
            )
        return actions

    def emit_result_if_needed():
        nonlocal emitted_result
        if emitted_result:
            return
        if os.environ.get("MOCK_ERROR_RESULT") == "1":
            emit(
                {
                    "type": "result",
                    "subtype": "error_max_turns",
                    "duration_ms": 1,
                    "duration_api_ms": 1,
                    "is_error": True,
                    "num_turns": turns,
                    "session_id": session_id,
                    "errors": ["Reached maximum number of turns (1)"],
                    "terminal_reason": "max_turns",
                }
            )
            if os.environ.get("MOCK_MESSAGE_AFTER_ERROR_RESULT") == "1":
                emit({"type": "system", "subtype": "status", "session_id": session_id})
        else:
            emit(
                {
                    "type": "result",
                    "subtype": "success",
                    "duration_ms": 1,
                    "duration_api_ms": 1,
                    "is_error": False,
                    "num_turns": turns,
                    "session_id": session_id,
                }
            )
        emitted_result = True

    def maybe_emit_next():
        nonlocal waiting_request_id, sent_assistant, active_prompt
        if waiting_request_id is not None:
            return
        if pending_actions:
            action = pending_actions.pop(0)
            waiting_request_id = action["request_id"]
            emit(action)
            return
        if active_prompt is not None and not sent_assistant and os.environ.get("MOCK_TASK_EVENTS") == "1":
            emit(
                {
                    "type": "system",
                    "subtype": "task_started",
                    "task_id": "task-1",
                    "description": "Running mock task",
                    "uuid": "task-start-1",
                    "session_id": session_id,
                    "task_type": "mock",
                }
            )
            emit(
                {
                    "type": "system",
                    "subtype": "task_progress",
                    "task_id": "task-1",
                    "description": "Still running mock task",
                    "uuid": "task-progress-1",
                    "session_id": session_id,
                    "last_tool_name": "Bash",
                    "usage": {
                        "total_tokens": 12,
                        "tool_uses": 1,
                        "duration_ms": 5,
                    },
                }
            )
            emit(
                {
                    "type": "system",
                    "subtype": "task_notification",
                    "task_id": "task-1",
                    "status": "completed",
                    "output_file": "/tmp/mock-output.txt",
                    "summary": "Mock task complete",
                    "uuid": "task-notification-1",
                    "session_id": session_id,
                    "usage": {
                        "total_tokens": 18,
                        "tool_uses": 2,
                        "duration_ms": 7,
                    },
                }
            )
        if active_prompt is not None and not sent_assistant and os.environ.get("MOCK_STREAM_EVENT") == "1":
            emit(
                {
                    "type": "stream_event",
                    "uuid": "stream-1",
                    "session_id": session_id,
                    "event": {"type": "content_block_delta", "delta": {"text": "par"}},
                }
            )
        if active_prompt is not None and not sent_assistant:
            emit_mirror(
                [
                    {"type": "user", "uuid": f"mirror-u-{turns}", "timestamp": "2026-12-01T10:00:00.000Z", "message": {"role": "user", "content": active_prompt}},
                    {"type": "assistant", "uuid": f"mirror-a-{turns}", "parentUuid": f"mirror-u-{turns}", "message": {"role": "assistant", "content": f"echo: {active_prompt}"}},
                ]
            )
            emit(
                {
                    "type": "assistant",
                    "message": {
                        "role": "assistant",
                        "content": [{"type": "text", "text": f"echo: {active_prompt}"}],
                        "model": "mock-claude",
                    },
                }
            )
            sent_assistant = True
            if os.environ.get("MOCK_RESULT_AFTER_ASSISTANT") == "1":
                active_prompt = None
                emit_result_if_needed()

    for raw_line in sys.stdin:
        raw_line = raw_line.strip()
        if not raw_line:
            continue

        log(f"recv {raw_line}")
        payload = json.loads(raw_line)
        payload_type = payload.get("type")

        if payload_type == "control_request":
            request = payload["request"]
            subtype = request["subtype"]
            if subtype == "initialize":
                hooks = request.get("hooks") or {}
                pre_tool_hooks = hooks.get("PreToolUse") or []
                if pre_tool_hooks and pre_tool_hooks[0].get("hookCallbackIds"):
                    hook_callback_id = pre_tool_hooks[0]["hookCallbackIds"][0]
                emit(
                    make_success_response(
                        payload["request_id"],
                        dict(
                            {"commands": [], "output_style": "default"},
                            **(
                                {"hook_on_failure_supported": True}
                                if os.environ.get("MOCK_HOOK_ON_FAILURE") in ("supported", "not_applied")
                                else {}
                            ),
                            **(
                                {"hooks_applied": False}
                                if os.environ.get("MOCK_HOOK_ON_FAILURE") == "not_applied"
                                else {}
                            ),
                        ),
                    )
                )
            elif subtype == "get_context_usage":
                emit(
                    make_success_response(
                        payload["request_id"],
                        {
                            "categories": [
                                {"name": "System prompt", "tokens": 3000, "color": "gray"},
                                {"name": "MCP tools", "tokens": 1200, "color": "cyan", "isDeferred": True},
                            ],
                            "totalTokens": 4200,
                            "maxTokens": 200000,
                            "rawMaxTokens": 200000,
                            "percentage": 2.1,
                            "model": "mock-claude",
                            "isAutoCompactEnabled": True,
                            "memoryFiles": [{"path": "CLAUDE.md", "tokens": 100}],
                            "mcpTools": [],
                            "agents": [],
                            "gridRows": [],
                        },
                    )
                )
            elif subtype == "mcp_status":
                emit(
                    make_success_response(
                        payload["request_id"],
                        {
                            "mcpServers": [
                                {
                                    "name": mcp_server_name or "mock-server",
                                    "status": "connected",
                                    "serverInfo": {"name": "mock-server", "version": "1.0.0"},
                                    "config": {
                                        "type": "sdk",
                                        "name": mcp_server_name or "mock-server",
                                    },
                                    "tools": [
                                        {
                                            "name": "echo_tool",
                                            "description": "Echo text",
                                            "annotations": {
                                                "readOnly": True,
                                                "openWorld": False,
                                            },
                                        }
                                    ],
                                }
                            ]
                        },
                    )
                )
            else:
                emit(make_success_response(payload["request_id"]))
        elif payload_type == "control_response":
            if payload["response"]["request_id"] == waiting_request_id:
                waiting_request_id = None
                maybe_emit_next()
        elif payload_type == "user":
            turns += 1
            session_id = payload.get("session_id") or session_id
            active_prompt = payload["message"]["content"]
            sent_assistant = False
            pending_actions = queue_actions()
            maybe_emit_next()

    emit_result_if_needed()
    if os.environ.get("MOCK_ERROR_RESULT") == "1":
        # Like the real CLI: exit non-zero after reporting an error result.
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
