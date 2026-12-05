"""Deterministic ACP v1 process for test_rex_chat. No tools or external calls."""
import json
from pathlib import Path
import sys

audit = Path(sys.argv[1])
session = sys.argv[2]
rich = len(sys.argv) > 3 and sys.argv[3] == "rich"
canary = sys.argv[4] if rich else ""
pending = None
pending_rich = False
stopping = False


def record(value):
    with audit.open("a", encoding="utf-8") as log:
        log.write(value + "\n")


def send(message):
    print(json.dumps({"jsonrpc": "2.0", **message}), flush=True)


def content(block):
    send({"method": "session/update", "params": {"sessionId": session, "update": {
        "sessionUpdate": "agent_message_chunk", "content": block,
    }}})


def text(value):
    content({"type": "text", "text": value})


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
            "protocolVersion": 1, "agentCapabilities": {
                "sessionCapabilities": {"resume": {}},
                "promptCapabilities": {"image": rich, "embeddedContext": rich},
            },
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
        blocks = params["prompt"]
        prompt = next((block["text"] for block in blocks if block["type"] == "text"), "")
        record("prompt:" + prompt)
        files = [block for block in blocks if block["type"] != "text"]
        if files:
            record("attachments:" + ",".join(block["type"] for block in files))
            text("# Rich fixture\n\n**Verified content**\n\n```text\nfixture code\n```\n\n"
                 "[unsafe](javascript:alert) <script>raw()</script>")
            for block in files:
                if block["type"] == "image":
                    content(block)
            content({"type": "resource_link", "name": "Outbound canary", "uri": canary})
            content({"type": "image", "data": "", "mimeType": "image/png", "uri": canary})
            send({"method": "session/update", "params": {"sessionId": session, "update": {
                "sessionUpdate": "tool_call", "toolCallId": "rich-tool", "title": "Fixture inspection",
                "status": "completed", "content": [{"type": "content",
                "content": {"type": "text", "text": "Synthetic tool output"}}],
            }}})
            if any(block["type"] == "image" for block in files):
                pending = key
                pending_rich = True
                send({"id": "choice", "method": "session/request_permission", "params": {
                    "sessionId": session, "toolCall": {"toolCallId": "rich-tool", "title": "Review attachment"},
                    "options": [{"optionId": "allow", "name": "Allow", "kind": "allow_once"},
                                {"optionId": "reject", "name": "Reject", "kind": "reject_once"}],
                }})
            else:
                done(key)
            continue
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
            record(("rich-choice:" if pending_rich else "choice:") + choice)
            if pending_rich:
                text("Attachment approved." if choice == "allow" else "Attachment rejected.")
            else:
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
        pending_rich = False
    else:
        raise AssertionError(method)
