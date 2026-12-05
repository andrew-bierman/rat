"""Local ACP v1 fixture. The audit file records requests before replying."""
import json
import sys

audit_path, mode, cwd = sys.argv[1:]
session_id = "saved-acp-session"
active = False


def send(message):
    print(json.dumps({"jsonrpc": "2.0", **message}), flush=True)


with open(audit_path, "a", encoding="utf-8", buffering=1) as audit:
    audit.write(f"spawn:{mode}\n")
    for line in sys.stdin:
        request = json.loads(line)
        method = request["method"]
        params = request["params"]
        key = request["id"]
        if method == "initialize":
            assert params["protocolVersion"] == 1
            audit.write("initialize:1\n")
            caps = {} if mode == "unsupported" else {"sessionCapabilities": {"resume": {}}}
            send({"id": key, "result": {"protocolVersion": 1, "agentCapabilities": caps}})
        elif method == "session/new":
            audit.write("session/new\n")
            assert mode in {"create", "lifecycle"} and not active and params["cwd"] == cwd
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
        elif method == "session/prompt":
            assert active and params["sessionId"] == session_id
            text = params["prompt"][0]["text"]
            audit.write(f"session/prompt:{session_id}:{text}\n")
            for chunk in ["reply ", text]:
                send({
                    "method": "session/update",
                    "params": {
                        "sessionId": session_id,
                        "update": {
                            "sessionUpdate": "agent_message_chunk",
                            "content": {"type": "text", "text": chunk},
                        },
                    },
                })
            send({"id": key, "result": {"stopReason": "end_turn"}})
        else:
            audit.write(f"unexpected:{method}\n")
            raise AssertionError(method)
