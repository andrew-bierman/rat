"""Local ACP v1 fixture. The audit file records requests before replying."""
import json
import sys
import time
from pathlib import Path

audit_path, mode, cwd = sys.argv[1:]
session_id = "saved-acp-session"
active = False
pending = None
cancelling = False


def send(message):
    print(json.dumps({"jsonrpc": "2.0", **message}), flush=True)


def update(update_type, **fields):
    send({
        "method": "session/update",
        "params": {"sessionId": session_id, "update": {"sessionUpdate": update_type, **fields}},
    })


def permission(key, session):
    send({
        "id": key,
        "method": "session/request_permission",
        "params": {
            "sessionId": session,
            "toolCall": {"toolCallId": "fixture-tool", "title": "Inspect fixture file"},
            "options": [
                {"optionId": "allow-fixture", "name": "Allow once", "kind": "allow_once"},
                {"optionId": "reject-fixture", "name": "Reject once", "kind": "reject_once"},
            ],
        },
    })


with open(audit_path, "a", encoding="utf-8", buffering=1) as audit:
    audit.write(f"spawn:{mode}\n")
    for line in sys.stdin:
        request = json.loads(line)
        key = request.get("id")
        method = request.get("method")
        if method is None:
            outcome = request["result"]["outcome"]
            if key == "permission-foreign":
                assert outcome == {"outcome": "cancelled"}
                audit.write("permission:foreign:cancelled\n")
                continue
            assert key == "permission-live" and pending is not None
            if cancelling:
                assert outcome == {"outcome": "cancelled"}
                audit.write("permission:live:cancelled\n")
                confirmation = Path(cwd) / "confirm-stop"
                deadline = time.monotonic() + 8
                while not confirmation.exists() and time.monotonic() < deadline:
                    time.sleep(0.02)
                assert confirmation.exists()
                send({"id": pending, "result": {"stopReason": "cancelled"}})
            else:
                assert outcome == {"outcome": "selected", "optionId": "allow-fixture"}
                audit.write("permission:live:selected:allow-fixture\n")
                update("tool_call_update", toolCallId="fixture-tool", status="completed")
                update("agent_message_chunk", content={"type": "text", "text": "after permission"})
                send({"id": pending, "result": {"stopReason": "end_turn"}})
            pending = None
            cancelling = False
            continue
        params = request["params"]
        if method == "initialize":
            assert params["protocolVersion"] == 1
            audit.write("initialize:1\n")
            caps = {}
            if mode not in {"unsupported", "lifecycle-load", "load-reject"}:
                caps["sessionCapabilities"] = {"resume": {}}
            if mode in {"lifecycle-load", "load-reject", "reject"}:
                caps["loadSession"] = True
            send({"id": key, "result": {"protocolVersion": 1, "agentCapabilities": caps}})
        elif method == "session/new":
            audit.write("session/new\n")
            assert mode in {"create", "lifecycle", "lifecycle-load"} and not active and params["cwd"] == cwd
            active = True
            send({"id": key, "result": {"sessionId": session_id}})
        elif method == "session/resume":
            audit.write(f"session/resume:{params['sessionId']}\n")
            assert params["sessionId"] == session_id and params["cwd"] == cwd
            assert not active and mode in {"resume", "reject", "lifecycle"}
            if mode == "reject":
                send({"id": key, "error": {"code": -32002, "message": "Unknown session"}})
            else:
                active = True
                send({"id": key, "result": {}})
        elif method == "session/load":
            audit.write(f"session/load:{params['sessionId']}:{params['cwd']}\n")
            assert params["sessionId"] == session_id and params["cwd"] == cwd
            assert not active and mode in {"lifecycle-load", "load-reject"}
            if mode == "load-reject":
                send({"id": key, "error": {"code": -32002, "message": "Unknown session"}})
            else:
                update("user_message_chunk", content={"type": "text", "text": "one"})
                update("agent_message_chunk", content={"type": "text", "text": "reply one"})
                audit.write("load-history:replayed\n")
                active = True
                send({"id": key, "result": {}})
        elif method == "session/prompt":
            assert active and params["sessionId"] == session_id
            text = params["prompt"][0]["text"]
            audit.write(f"session/prompt:{session_id}:{text}\n")
            assert pending is None
            if mode in {"lifecycle", "lifecycle-load"} and text in {"permission fixture", "stop fixture"}:
                pending = key
                update("agent_message_chunk", content={"type": "text", "text": "before permission; "})
                update("tool_call", toolCallId="fixture-tool", title="Inspect fixture file", status="pending")
                permission("permission-foreign", "wrong-session")
                permission("permission-live", session_id)
                continue
            for chunk in ["reply ", text]:
                update("agent_message_chunk", content={"type": "text", "text": chunk})
            send({"id": key, "result": {"stopReason": "end_turn"}})
        elif method == "session/cancel":
            assert mode in {"lifecycle", "lifecycle-load"} and pending is not None and not cancelling
            assert params["sessionId"] == session_id and key is None
            cancelling = True
            audit.write(f"session/cancel:{session_id}\n")
        else:
            audit.write(f"unexpected:{method}\n")
            raise AssertionError(method)
