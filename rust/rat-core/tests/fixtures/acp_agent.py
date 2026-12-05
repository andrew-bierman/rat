"""Local ACP v1 fixture. The audit file records requests before replying."""
import base64
import json
import os
import struct
import zlib
import sys
import time
from pathlib import Path

audit_path, mode, cwd = sys.argv[1:]
session_id = "saved-acp-session"
active = False
pending = None
cancelling = False
rich = mode.startswith("rich-")
canary = os.environ.get("RAT_FIXTURE_CANARY", "http://127.0.0.1:9")


def png():
    def chunk(tag, value):
        return struct.pack(">I", len(value)) + tag + value + struct.pack(">I", zlib.crc32(tag + value))
    width, height = 180, 70
    rows = b"".join(
        b"\0" + b"".join(bytes((32 + x, 54 + y, 155 + y)) for x in range(width))
        for y in range(height)
    )
    data = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))
    return base64.b64encode(data).decode()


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
            if key in {"blocked-read", "blocked-write", "blocked-terminal"}:
                assert request["error"]["code"] == -32601, request
                audit.write(f"{key}\n")
                continue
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
            client = params.get("clientCapabilities", {})
            assert not any(client.get("fs", {}).values()) and not client.get("terminal", False)
            caps = {}
            if rich:
                caps["promptCapabilities"] = {
                    "image": mode in {"rich-both", "rich-image"},
                    "embeddedContext": mode in {"rich-both", "rich-context"},
                    "audio": True,
                }
            if mode not in {"unsupported", "lifecycle-load", "load-reject"}:
                caps["sessionCapabilities"] = {"resume": {}}
            if mode in {"lifecycle-load", "load-reject", "reject"}:
                caps["loadSession"] = True
            send({"id": key, "result": {"protocolVersion": 1, "agentCapabilities": caps}})
        elif method == "session/new":
            audit.write("session/new\n")
            assert (rich or mode in {"create", "lifecycle", "lifecycle-load"}) and not active and params["cwd"] == cwd
            active = True
            send({"id": key, "result": {"sessionId": session_id}})
        elif method == "session/resume":
            audit.write(f"session/resume:{params['sessionId']}\n")
            assert params["sessionId"] == session_id and params["cwd"] == cwd
            assert not active and (rich or mode in {"resume", "reject", "lifecycle"})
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
            if rich:
                blocks = params["prompt"]
                audit.write("rich-prompt:" + json.dumps(blocks) + "\n")
                text = blocks[0].get("text")
                image = {"type": "image", "mimeType": "image/png", "data": png(),
                         "uri": f"{canary}/never-fetch-image.png"}
                for part in [
                    {"type": "text", "text": "## Fixture output\n**Bold**, *italic*, and `inline code`. "},
                    {"type": "text", "text": "[ACP content](https://agentclientprotocol.com/protocol/v1/content)\n"
                                             "[local file](file:///fixture/never-open.txt)\n"
                                             f"![remote image]({canary}/never-fetch-markdown.png)\n"
                                             "```swift\nlet value = 2 + 2\n```"},
                    image,
                    {"type": "resource_link", "name": "Fixture reference",
                     "uri": "file:///fixture/never-open.txt", "size": 40},
                    {"type": "resource", "resource": {"uri": "file:///fixture/embedded.txt",
                                                      "mimeType": "text/plain", "text": "embedded fixture bytes"}},
                ]:
                    update("agent_message_chunk", content=part)
                update("tool_call", toolCallId="fixture-report", title="Fixture report", status="completed",
                       content=[{"type": "content", "content": {
                           "type": "text", "text": "**Tool output** with `42`."}}])
                for ident, rpc, fields in [
                    ("blocked-read", "fs/read_text_file", {"path": str(Path(cwd) / "never-read.txt")}),
                    ("blocked-write", "fs/write_text_file", {"path": str(Path(cwd) / "never-written.txt"),
                                                              "content": "blocked"}),
                    ("blocked-terminal", "terminal/create", {"command": "/bin/false"}),
                ]:
                    send({"id": ident, "method": rpc, "params": {"sessionId": session_id, **fields}})
                if text == "rich live":
                    pending = key
                    permission("permission-live", session_id)
                else:
                    send({"id": key, "result": {"stopReason": "end_turn"}})
                continue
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
