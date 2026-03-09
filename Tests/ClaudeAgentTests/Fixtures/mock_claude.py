#!/usr/bin/env python3
import json
import sys


def emit(payload):
    sys.stdout.write(json.dumps(payload) + "\n")
    sys.stdout.flush()


def main():
    if len(sys.argv) > 1 and sys.argv[1] == "--version":
        sys.stdout.write("2.0.0\n")
        sys.stdout.flush()
        return 0

    turns = 0
    session_id = "mock-session"

    for raw_line in sys.stdin:
        raw_line = raw_line.strip()
        if not raw_line:
            continue

        payload = json.loads(raw_line)
        if payload.get("type") != "user":
            continue

        turns += 1
        session_id = payload.get("session_id") or session_id
        prompt = payload["message"]["content"]

        emit(
            {
                "type": "assistant",
                "message": {
                    "role": "assistant",
                    "content": [{"type": "text", "text": f"echo: {prompt}"}],
                    "model": "mock-claude",
                },
            }
        )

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
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
