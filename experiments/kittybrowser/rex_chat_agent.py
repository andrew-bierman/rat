"""Deterministic ACP v1 process for test_rex_chat. No tools or external calls."""
import json
from pathlib import Path
import sys

audit = Path(sys.argv[1])
session = sys.argv[2]
pending = None
stopping = False


def record(value):
    with audit.open("a", encoding="utf-8") as log:
        log.write(value + "\n")


def send(message):
    print(json.dumps({"jsonrpc": "2.0", **message}), flush=True)


def text(value):
    send({"method": "session/update", "params": {"sessionId": session, "update": {
        "sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": value},
    }}})


def done(request_id, reason="end_turn"):
    send({"id": request_id, "result": {"stopReason": reason}})


record("spawn")
for line in sys.stdin:
    message = json.loads(line)
    method = message.get("method")
    params = message.get("params", {})
    key = message.get("id")
    if method == "initialize":
        send({"id": key, "result": {
            "protocolVersion": 1, "agentCapabilities": {"sessionCapabilities": {"resume": {}}},
        }})
    elif method == "session/new":
        record("new:" + params["cwd"])
        send({"id": key, "result": {"sessionId": session}})
    elif method == "session/resume":
        assert params["sessionId"] == session
        record("resume:" + session)
        send({"id": key, "result": {}})
    elif method == "session/prompt":
        assert pending is None and params["sessionId"] == session
        prompt = params["prompt"][0]["text"]
        record("prompt:" + prompt)
        if prompt in {"approval", "denial", "interrupt"}:
            pending = key
            text("Streaming before permission… ")
            tool = {"toolCallId": "fixture-tool", "title": "Read fixture", "status": "pending"}
            send({"method": "session/update", "params": {
                "sessionId": session, "update": {"sessionUpdate": "tool_call", **tool},
            }})
            send({"id": "choice", "method": "session/request_permission", "params": {
                "sessionId": session, "toolCall": tool,
                "options": [
                    {"optionId": "allow", "name": "Allow", "kind": "allow_once"},
                    {"optionId": "reject", "name": "Reject", "kind": "reject_once"},
                ],
            }})
        else:
            text("Reply to " + prompt + " \x1b[2J")
            done(key)
    elif method == "session/cancel":
        assert pending is not None and params["sessionId"] == session
        stopping = True
        record("stop")
    elif method is None and key == "choice":
        assert pending is not None
        outcome = message["result"]["outcome"]
        if outcome["outcome"] == "selected":
            choice = outcome["optionId"]
            assert choice in ("allow", "reject") and not stopping
            record("choice:" + choice)
            text("Allowed by you." if choice == "allow" else "Rejected by you.")
            done(pending)
        else:
            record("choice:cancelled")
            # Owner may send its cancellation notification just after the choice.
            if not stopping:
                followup = json.loads(next(sys.stdin))
                assert followup["method"] == "session/cancel"
                record("stop")
            done(pending, "cancelled")
            stopping = False
        pending = None
    else:
        raise AssertionError(method)
