"""Real Claude ACP adapter and CLI through Rat with a synthetic Messages backend."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Thread
import time
import hashlib
import json
from pathlib import Path
import shlex
import subprocess
import sys
from tempfile import TemporaryDirectory

# Isolated Python excludes the script directory. This path contains checked-in test helpers.
sys.path.insert(0, str(Path(__file__).resolve().parent))
from opencode import owner_call, request, rex_server, until
from attachments import check, observe


class Messages(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if self.path.split("?")[0] == "/v1/messages/count_tokens":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"input_tokens":100}')
            return
        if self.path.split("?")[0] != "/v1/messages":
            self.send_error(400, "Unexpected fixture request")
            return
        observe(self.server, body["messages"])
        users = [item for item in body["messages"] if item["role"] == "user"]
        latest = json.dumps(users[-1])
        recovered = "matrix-42" in json.dumps(users[:-1])
        self.server.requests.append((latest, recovered))
        write_path = None
        if "write permission" in latest and body.get("tools"):
            kind = "cancel" if "cancel" in latest else "allow" if "allow" in latest else "reject"
            write_path = self.server.workspace / f"{kind}.txt"
        parts = ["fixture ", "recalled matrix-42" if recovered and "recall" in latest else "reply"]
        message = {
            "id": f"msg_{len(self.server.requests)}", "type": "message", "role": "assistant",
            "model": body["model"], "content": [], "stop_reason": None, "stop_sequence": None,
            "usage": {"input_tokens": 100, "output_tokens": 1},
        }
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream" if body.get("stream") else "application/json")
        self.end_headers()
        if not body.get("stream"):
            self.wfile.write(json.dumps({**message, "stop_reason": "end_turn", "content": [
                {"type": "text", "text": "".join(parts)},
            ]}).encode())
            return

        def event(kind, **payload):
            self.wfile.write(f"event: {kind}\ndata: ".encode()
                             + json.dumps({"type": kind, **payload}).encode() + b"\n\n")
            self.wfile.flush()

        try:
            event("message_start", message=message)
            if write_path:
                event("content_block_start", index=0, content_block={
                    "type": "tool_use", "id": message["id"] + "_tool", "name": "Write", "input": {},
                })
                event("content_block_delta", index=0, delta={"type": "input_json_delta", "partial_json": json.dumps({
                    "file_path": str(write_path), "content": "synthetic write marker",
                })})
                event("content_block_stop", index=0)
                event("message_delta", delta={"stop_reason": "tool_use", "stop_sequence": None},
                      usage={"output_tokens": 10})
                event("message_stop")
                return
            event("content_block_start", index=0, content_block={"type": "text", "text": ""})
            for part in parts:
                event("content_block_delta", index=0, delta={"type": "text_delta", "text": part})
                time.sleep(0.6)
                if "hold turn" in latest:
                    time.sleep(5)
            event("content_block_stop", index=0)
            event("message_delta", delta={"stop_reason": "end_turn", "stop_sequence": None},
                  usage={"output_tokens": 10})
            event("message_stop")
        except (BrokenPipeError, ConnectionResetError):
            pass


def run(adapter, claude, owner, rex, root, provider):
    work = root / "work"
    work.mkdir()
    provider.workspace = work
    env = {"PATH": f"{Path(rex).parent}:/usr/bin:/bin"}
    for key in ("HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME",
                "TMPDIR"):
        folder = root / key.lower()
        folder.mkdir()
        env[key] = str(folder)
    profile = root / "claude.sb"
    profile.write_text(f'''(version 1)
(allow default)
(deny network* mach-lookup file-write*)
(deny file-read* (subpath "/Users") (subpath "/Volumes") (subpath "/private/tmp")
  (subpath "/private/var/folders") (subpath "/private/var/root") (subpath "/Library/Application Support")
  (subpath "/Library/Preferences") (subpath "/private/etc/claude") (subpath "/private/etc/claude-code"))
(allow file-read* (literal {json.dumps(str(adapter))}) (literal {json.dumps(str(claude))}) (subpath "{root}"))
(allow file-read-metadata (literal "/private/tmp") (literal "{root.parent}") (literal {json.dumps(str(adapter.parent))}))
(allow file-write* (subpath "{root}") (literal "/dev/null"))
(allow network-outbound (remote ip "localhost:{provider.server_port}"))
''')
    sandbox = ["/usr/bin/sandbox-exec", "-f", str(profile)]
    outside = root.parent / "outside.txt"
    outside.write_text("synthetic outside marker")
    probe = subprocess.run(sandbox + ["/bin/cat", str(outside)], cwd=work, env=env,
                           capture_output=True, timeout=5)
    assert probe.returncode and not probe.stdout and b"Operation not permitted" in probe.stderr, "sandbox allowed an outside read"
    digests = [hashlib.sha256(path.read_bytes()).hexdigest() for path in (adapter, claude)]
    assert digests == [
        "672e1a332c1e9bbed1fdeb59e0a5fcc3a5dcb2b34e7ca2fd4ed1fc8ab3d89950",
        "f6e6e83714cb7d73c65e2235e1df6a008f44e4668b3cfecc1dea9631c8159d12",
    ], "expected the pinned macOS arm64 release pair"
    version = subprocess.check_output(sandbox + [str(claude), "--version"], cwd=work,
                                      env=env, text=True, timeout=10).strip()
    print(f"{version}; adapter_sha256={digests[0]}; claude_sha256={digests[1]}", flush=True)
    agent_env = {
        **env, "CLAUDE_CODE_EXECUTABLE": str(claude), "CLAUDE_AGENT_ACP_PROTOCOL": "v1",
        "CLAUDE_CONFIG_DIR": env["HOME"] + "/.claude",
        "CLAUDE_CODE_TMPDIR": env["TMPDIR"],
        "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1",
        "ANTHROPIC_API_KEY": "synthetic-loopback-only",
        "ANTHROPIC_BASE_URL": f"http://127.0.0.1:{provider.server_port}",
    }
    config = Path(agent_env["CLAUDE_CONFIG_DIR"])
    config.mkdir()
    (config / "settings.json").write_text(json.dumps({
        "permissions": {"defaultMode": "default", "ask": ["Write"], "deny": ["Bash", "WebFetch", "WebSearch"]},
    }))
    agent = ["/usr/bin/env", "-i", *(f"{key}={value}" for key, value in agent_env.items()),
             *sandbox, str(adapter)]
    agent_log = root / "agent.log"
    agent = ["/bin/sh", "-c", 'out=$1; shift; exec "$@" 2>>"$out"', "claude-fixture",
             str(agent_log), *agent]
    env["REX_SERVER"] = f"unix://{root}/rex.sock"
    start = [str(owner), str(root / "chat"), "create", *agent]
    resume = [str(owner), str(root / "chat"), "resume"]
    script = root / "owner.sh"
    script.write_text(
        "trap 'kill \"$worker\" 2>/dev/null; wait \"$worker\"; exit' TERM HUP INT\n"
        + shlex.join(start) + " &\nworker=$!\n"
        + f"while [ ! -f {shlex.quote(str(root / 'restart'))} ]; do sleep 0.05; done\n"
        + 'kill "$worker"; wait "$worker"\n'
        + f"touch {shlex.quote(str(root / 'restarting'))}\n"
        + "exec " + shlex.join(resume) + "\n"
    )
    with rex_server(str(rex), root, env) as cli:
        def rex_json(*args):
            return json.loads(subprocess.check_output(cli + list(args), env=env, cwd=root, timeout=12))

        session = rex_json("new", "Rat Claude fixture", "--json", "--shell=none", "--", "/bin/sleep", "60")
        pane = rex_json("run", "-s", session["session_id"], "-c", str(work), "--json", "--focus=false",
                        "--shell=none", "--", "/bin/sh", str(script))
        block = pane["block_ids"][0]
        try:
            exercise(root, session["session_id"], block, provider)
        except Exception:
            if agent_log.exists():
                print(agent_log.read_text()[-4500:], file=sys.stderr)
            subprocess.run(cli + ["capture", "-b", block, "--trim"], env=env, timeout=5)
            raise
        finally:
            subprocess.run(cli + ["block", "close", block], env=env, cwd=root, check=True,
                           timeout=5, stdout=subprocess.DEVNULL)


def exercise(root, session, block, provider):
    binding = until("Claude owner create", lambda: owner_call(root, "discover"))
    assert binding["rex"]["block_id"] == block and binding["rex"]["session_id"] == session, binding
    print("PASS real Claude adapter and Claude Code through Rat owner: new and exact live binding", flush=True)

    def streaming():
        turn = owner_call(root, "events", cursor=0)["turn"]
        return turn if turn and turn["active"] and any(
            event["kind"] == "assistant_text" for event in turn["events"]
        ) else None

    with request(root, "submit", text="remember matrix-42") as pending:
        until("first streaming update", streaming)
        assert json.load(pending) == {"result": {"cursor": 1}}
    turn = owner_call(root, "events", cursor=0)["turn"]
    assert [ev["text"] for ev in turn["events"] if ev["kind"] == "assistant_text"] == ["fixture ", "reply"], turn
    print("PASS ordered streaming before completion", flush=True)

    (root / "restart").touch()
    until("owner restart marker", lambda: (root / "restarting").exists())
    reopened = until("reopened Claude owner", lambda: owner_call(root, "discover"))
    assert reopened == binding, reopened
    assert owner_call(root, "submit", text="recall") == {"cursor": 2}
    history = owner_call(root, "replay", cursor=0)
    assert history["turns"][1]["reply"] == "fixture recalled matrix-42", history
    assert any(recovered and "recall" in latest for latest, recovered in provider.requests)
    print("PASS exact ACP session and prior context across owner restart", flush=True)

    with request(root, "submit", text="hold turn") as pending:
        active = until("streaming cancellable turn", streaming)
        assert owner_call(root, "stop", turn_id=active["id"]) == {"queued": True}
        assert json.load(pending) == {"error": "ACP turn cancelled"}
    turn = owner_call(root, "events", cursor=0)["turn"]
    assert turn["stop_reason"] == "cancelled", turn
    assert owner_call(root, "submit", text="post-cancel") == {"cursor": 4}
    print("PASS cancellation and next prompt on the same session", flush=True)

    def permission():
        turn = owner_call(root, "events", cursor=0)["turn"]
        return turn if turn and turn["permissions"] else None

    for cursor, (decision, kind) in enumerate([("reject", "reject_once"), ("allow", "allow_once")], start=5):
        target = provider.workspace / f"{decision}.txt"
        with request(root, "submit", text=f"write permission {decision}") as pending:
            turn = until(f"permission {decision}", permission)
            assert not target.exists()
            question, = turn["permissions"]
            option, = [choice for choice in question["options"] if choice["kind"] == kind]
            assert owner_call(root, "select_permission", turn_id=turn["id"],
                              permission_id=question["permission_id"],
                              option_id=option["optionId"]) == {"queued": True}
            assert json.load(pending) == {"result": {"cursor": cursor}}
        if decision == "allow":
            assert target.read_text() == "synthetic write marker"
        else:
            assert not target.exists()
    print("PASS explicit approval and rejection of a disposable write", flush=True)
    with request(root, "submit", text="write permission cancel") as pending:
        turn = until("permission before Stop", permission)
        assert owner_call(root, "stop", turn_id=turn["id"]) == {"queued": True}
        assert json.load(pending) == {"error": "ACP turn cancelled"}
    turn = owner_call(root, "events", cursor=0)["turn"]
    assert turn["stop_reason"] == "cancelled" and not turn["permissions"]
    assert not (provider.workspace / "cancel.txt").exists()
    assert owner_call(root, "submit", text="after permission cancellation") == {"cursor": 8}
    print("PASS Stop clears pending permission and leaves the same session usable", flush=True)
    check(root, provider.workspace, provider, owner_call, request)


if __name__ == "__main__":
    if sys.platform != "darwin" or len(sys.argv) != 5:
        sys.exit("Usage on macOS: scripts/qualify-acp-claude CLAUDE_ACP CLAUDE RAT_REX_OWNER REX")
    binaries = [Path(arg).resolve(strict=True) for arg in sys.argv[1:]]
    with TemporaryDirectory(prefix="ratcx-", dir="/private/tmp") as temp:
        root = Path(temp) / "run"
        root.mkdir()
        with ThreadingHTTPServer(("127.0.0.1", 0), Messages) as provider:
            provider.requests = []
            provider.attachments_seen = set()
            service = Thread(target=provider.serve_forever, daemon=True)
            service.start()
            try:
                run(*binaries, root, provider)
            finally:
                provider.shutdown()
                service.join(timeout=3)
    print("Synthetic Messages backend only. No model inference or product UI exercised.")
