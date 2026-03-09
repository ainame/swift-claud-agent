#!/usr/bin/env python3
import json
import os
import sys

LOG_PATH = os.environ.get("MOCK_LOG_PATH")


def emit(payload):
    log(f"emit {payload}")
    sys.stdout.write(json.dumps(payload) + "\n")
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
                        "input": {"hook_event_name": "PreToolUse", "tool_name": "Bash"},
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
        if active_prompt is not None and not sent_assistant:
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
                        {"commands": [], "output_style": "default"},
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
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
