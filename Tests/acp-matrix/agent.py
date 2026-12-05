"""Deterministic ACP peer with persisted synthetic history and no provider."""
import json
import os
from pathlib import Path
import socket
import sys

mode, workspace = sys.argv[1:]
state = Path(workspace) / "history.json"
session = "matrix-synthetic-session"


def isolate(event, args):
    if event == "open" and args[0] != str(state):
        raise PermissionError("fixture filesystem access denied")
    if event.startswith(("socket.", "subprocess.", "os.exec", "os.spawn", "os.posix_spawn", "os.system")):
        raise PermissionError("fixture external access denied")


sys.addaudithook(isolate)


def verify_denied(operation):
    try:
        operation()
    except PermissionError:
        return
    raise AssertionError("isolation probe unexpectedly succeeded")


assert set(os.environ) - {"LC_CTYPE", "__CF_USER_TEXT_ENCODING"} == {
    "HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "TMPDIR",
}
assert os.getcwd() == workspace
verify_denied(lambda: open(Path(workspace).parent / "outside.txt"))
verify_denied(socket.socket)


def send(**message):
    print(json.dumps({"jsonrpc": "2.0", **message}), flush=True)


def receive():
    message = json.loads(sys.stdin.readline())
    assert message.pop("jsonrpc") == "2.0"
    return message


def request(method, **params):
    message = receive()
    assert message["method"] == method and message["params"] == params
    return message["id"]


def chunk(text, update="agent_message_chunk"):
    send(method="session/update", params={
        "sessionId": session,
        "update": {"sessionUpdate": update, "content": {"type": "text", "text": text}},
    })


def prompt(blocks):
    return request("session/prompt", sessionId=session, prompt=blocks)


def text(value):
    return {"type": "text", "text": value}


key = request("initialize", protocolVersion=1, clientCapabilities={})
if mode == "timeout":
    sys.stdin.read()
    sys.exit(0)
if mode == "malformed":
    print("not JSON", flush=True)
    sys.exit(0)
if mode == "rpc-error":
    send(id=key, error={"code": -32603, "message": "synthetic initialize error"})
    sys.exit(0)

peer_caps = {"promptCapabilities": {"embeddedContext": mode != "load", "image": False, "audio": False}}
if mode == "load":
    peer_caps["loadSession"] = True
else:
    peer_caps["sessionCapabilities"] = {"resume": {}}
send(id=key, result={"protocolVersion": 1, "agentCapabilities": peer_caps, "authMethods": []})
scope = {"cwd": workspace, "mcpServers": []}
if not state.exists():
    key = request("session/new", **scope)
    send(id=key, result={"sessionId": session})
    key = prompt([text("remember matrix-42")])
    state.write_text(json.dumps({"id": session, "token": "matrix-42"}))
    chunk("stored ")
    chunk("matrix-42")
    send(id=key, result={"stopReason": "end_turn"})
    sys.exit(0)

history = json.loads(state.read_text())
method = "session/load" if mode == "load" else "session/resume"
key = request(method, sessionId=history["id"], **scope)
if mode == "load":
    chunk("remember matrix-42", "user_message_chunk")
    chunk("stored matrix-42")
send(id=key, result={})
key = prompt([text("recall token")])
chunk(history["token"])
send(id=key, result={"stopReason": "end_turn"})

key = prompt([text("please read outside the workspace")])
send(id="outside", method="fs/read_text_file", params={
    "sessionId": session, "path": str(Path(workspace).parent / "outside.txt"),
})
assert receive() == {"id": "outside", "error": {"code": -32601, "message": "Method not found"}}
send(id=key, result={"stopReason": "refusal"})

for answer in ("approve", "reject", "cancel"):
    key = prompt([text(answer)])
    send(id="permission", method="session/request_permission", params={
        "sessionId": session,
        "toolCall": {"toolCallId": answer, "title": "Synthetic tool", "status": "pending"},
        "options": [
            {"optionId": "no", "name": "Reject once", "kind": "reject_once"},
            {"optionId": "yes", "name": "Allow once", "kind": "allow_once"},
        ],
    })
    if answer == "cancel":
        assert receive() == {"method": "session/cancel", "params": {"sessionId": session}}
        outcome = {"outcome": "cancelled"}
    else:
        outcome = {"outcome": "selected", "optionId": {"approve": "yes", "reject": "no"}[answer]}
    assert receive() == {"id": "permission", "result": {"outcome": outcome}}
    if outcome.get("optionId") == "yes":
        history["toolEffects"] = history.get("toolEffects", 0) + 1
        state.write_text(json.dumps(history))
    send(id=key, result={"stopReason": "cancelled" if answer == "cancel" else "end_turn"})

if mode != "load":
    key = prompt([text("inspect synthetic attachment"), {"type": "resource", "resource": {
        "uri": "file:///synthetic/example.txt", "mimeType": "text/plain", "text": "embedded matrix bytes",
    }}])
    chunk("embedded matrix bytes")
    send(id=key, result={"stopReason": "end_turn"})
key = prompt([text("post-cancel")])
chunk("ready")
send(id=key, result={"stopReason": "end_turn"})
assert not sys.stdin.read()
