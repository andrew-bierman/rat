"""Minimal synthetic peer for the documented Codex App Server JSONL protocol."""
import json
import os
from pathlib import Path
import sys
import time

home = Path(os.environ["CODEX_HOME"])
state = home / "fixture.json"
thread_id = "00000000-0000-4000-8000-000000000042"
model = "gpt-5.4"
counter = 100 if state.exists() else 0
active = None
approval = None


def emit(**message):
    print(json.dumps(message), flush=True)


def notification(method, **params):
    emit(method=method, params=params)


def thread():
    return {
        "id": thread_id, "preview": "Synthetic conversation",
        "cwd": os.getcwd(), "path": str(state), "createdAt": 1, "updatedAt": 1,
        "status": {"type": "idle"}, "turns": [], "modelProvider": "openai",
        "ephemeral": False, "cliVersion": "0.172.0", "source": "vscode",
    }


def thread_result():
    return {"thread": thread(), "model": model, "modelProvider": "openai", "reasoningEffort": "medium",
            "cwd": os.getcwd(), "approvalPolicy": "never", "sandbox": {"type": "readOnly"}}


def output_delta(turn, text):
    notification("item/agentMessage/delta", threadId=thread_id, turnId=turn["id"], itemId="answer", delta=text)


def finish(turn, status, reply=""):
    item = {"id": "answer", "type": "agentMessage", "text": reply}
    if status == "completed":
        notification("item/completed", threadId=thread_id, turnId=turn["id"], item=item)
    notification("turn/completed", threadId=thread_id, turn={**turn, "status": status, "items": [item]})


def dispatch(message):
    global counter, active, approval
    if "method" not in message:
        turn, item, expected = approval
        assert message["id"] == "permission"
        decision = message["result"]["decision"]
        assert decision == expected, message
        approved = decision == "accept"
        notification("item/completed", threadId=thread_id, turnId=turn["id"], item={
            **item, "status": "completed" if approved else "declined",
            "aggregatedOutput": "synthetic marker" if approved else "",
        })
        reply = "synthetic marker" if approved else "declined"
        output_delta(turn, reply)
        finish(turn, "completed", reply)
        approval = None
        return
    method = message["method"]
    params = message.get("params") or {}
    key = message.get("id")
    if method == "initialized":
        return
    if method == "turn/start":
        assert params["threadId"] == thread_id
        counter += 1
        prompt = " ".join(item["text"] for item in params["input"] if item["type"] == "text")
        turn = {"id": f"turn-{counter}", "status": "inProgress", "items": [], "error": None}
        emit(id=key, result={"turn": turn})
        notification("turn/started", threadId=thread_id, turn=turn)
        if prompt in {"permission allow", "permission reject"}:
            item = {"id": "command", "type": "commandExecution", "status": "inProgress",
                    "command": "printf synthetic-marker", "cwd": os.getcwd(),
                    "commandActions": [], "aggregatedOutput": None, "exitCode": None, "durationMs": None}
            approval = (turn, item, "accept" if prompt == "permission allow" else "decline")
            notification("item/started", threadId=thread_id, turnId=turn["id"], item=item)
            emit(id="permission", method="item/commandExecution/requestApproval", params={
                "threadId": thread_id, "turnId": turn["id"], "itemId": item["id"],
                "cwd": item["cwd"], "command": item["command"], "availableDecisions": ["accept", "decline"],
            })
            return
        notification("item/started", threadId=thread_id, turnId=turn["id"],
                     item={"id": "answer", "type": "agentMessage", "text": ""})
        output_delta(turn, "fixture ")
        if prompt == "hold turn":
            active = turn
            return
        suffix = "recalled matrix-42" if prompt == "recall" and state.read_text() == "remember matrix-42" else "reply"
        if prompt == "remember matrix-42":
            state.write_text(prompt)
        time.sleep(0.6)
        output_delta(turn, suffix)
        finish(turn, "completed", "fixture " + suffix)
        return
    if method == "turn/interrupt":
        assert active and params == {"threadId": thread_id, "turnId": active["id"]}, params
        emit(id=key, result={})
        finish(active, "interrupted")
        active = None
        return
    if method in {"thread/start", "thread/resume"}:
        with (home / "lifecycle.log").open("a") as audit:
            audit.write(method + "\n")
    if method == "thread/start":
        assert not state.exists(), "unexpected replacement session"
    if method in {"thread/resume", "thread/read"}:
        assert params["threadId"] == thread_id and state.exists(), params
    results = {
        "initialize": {"userAgent": "fixture", "codexHome": str(home),
                       "platformFamily": "unix", "platformOs": "macos"},
        "account/read": {"account": None, "requiresOpenaiAuth": False},
        "config/read": {"config": {}, "origins": {}, "layers": []},
        "permissionProfile/list": {"data": [], "nextCursor": None},
        "experimentalFeature/list": {"data": [], "nextCursor": None},
        "skills/list": {"data": []},
        "model/list": {"data": [{
            "id": model, "model": model, "displayName": "Fixture model", "description": "Synthetic",
            "hidden": False, "isDefault": True, "defaultReasoningEffort": "medium",
            "supportedReasoningEfforts": [{"reasoningEffort": "medium", "description": "Fixture"}],
        }], "nextCursor": None},
        "thread/start": thread_result(),
        "thread/resume": thread_result(),
        "thread/read": {"thread": thread()},
        "thread/goal/get": {"goal": None},
    }
    if method not in results:
        print(f"unexpected App Server method: {method}", file=sys.stderr, flush=True)
        emit(id=key, error={"code": -32601, "message": "Method not found"})
        return
    emit(id=key, result=results[method])


assert sys.argv[1] == "app-server", sys.argv
for line in sys.stdin:
    dispatch(json.loads(line))
