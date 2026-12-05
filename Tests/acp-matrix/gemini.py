"""Real Gemini CLI through Rat with a synthetic Gemini API backend."""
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


class Gemini(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        resource = self.path.split("?")[0]
        if resource.endswith(":countTokens"):
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"totalTokens":100}')
            return
        if not resource.endswith((":streamGenerateContent", ":generateContent")):
            self.send_error(400, "Unexpected fixture request")
            return

        observe(self.server, body["contents"])
        turns = [item for item in body["contents"] if item["role"] == "user"]
        latest = json.dumps(turns[-1])
        recovered = "matrix-42" in json.dumps(turns[:-1])
        self.server.requests.append((latest, recovered))
        prompt_text = " ".join(part.get("text", "") for part in turns[-1]["parts"])
        write_path = None
        if prompt_text in {"write permission allow", "write permission reject", "write permission cancel"} and body.get("tools"):
            write_path = self.server.workspace / (prompt_text.split()[-1] + ".txt")
        tail = "recalled matrix-42" if recovered and "recall" in latest else "reply"

        def response(part, finish=None):
            candidate = {"index": 0, "content": {"role": "model", "parts": [part]}}
            if finish:
                candidate["finishReason"] = finish
            return {"candidates": [candidate], "usageMetadata": {
                "promptTokenCount": 100, "candidatesTokenCount": 10, "totalTokenCount": 110,
            }}

        self.send_response(200)
        if resource.endswith(":generateContent"):
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps(response({"text": "fixture " + tail}, "STOP")).encode())
            return
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        try:
            if write_path:
                parts = [({"functionCall": {"name": "write_file", "args": {
                    "file_path": str(write_path), "content": "synthetic write marker",
                }}}, "STOP")]
            else:
                parts = [({"text": "fixture "}, None), ({"text": tail}, "STOP")]
            for part, finish in parts:
                self.wfile.write(b"data: " + json.dumps(response(part, finish)).encode() + b"\n\n")
                self.wfile.flush()
                if not finish:
                    time.sleep(5 if "hold turn" in latest else 0.6)
        except (BrokenPipeError, ConnectionResetError):
            pass


def run(node, entry, owner, rex, root, provider):
    work = root / "work"
    work.mkdir()
    provider.workspace = work
    env = {"PATH": f"{Path(rex).parent}:/usr/bin:/bin"}
    for key in ("HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME",
                "TMPDIR"):
        folder = root / key.lower()
        folder.mkdir()
        env[key] = str(folder)
    package_root = entry.parents[3]
    profile = root / "gemini.sb"
    profile.write_text(f'''(version 1)
(allow default)
(deny network* mach-lookup file-write*)
(deny file-read* (subpath "/Users") (subpath "/Volumes") (subpath "/private/tmp")
  (subpath "/private/var/folders") (subpath "/private/var/root") (subpath "/Library/Application Support")
  (subpath "/Library/Preferences") (subpath "/private/etc/gemini-cli"))
(allow file-read* (subpath {json.dumps(str(package_root))}) (literal {json.dumps(str(node))}) (subpath "{root}"))
(allow file-read-metadata (literal "/private/tmp") (literal "{root.parent}") (literal {json.dumps(str(package_root.parent))}))
(allow file-write* (subpath "{root}") (literal "/dev/null"))
(allow network-outbound (remote ip "localhost:{provider.server_port}"))
''')
    sandbox = ["/usr/bin/sandbox-exec", "-f", str(profile)]
    outside = root.parent / "outside.txt"
    outside.write_text("synthetic outside marker")
    probe = subprocess.run(sandbox + ["/bin/cat", str(outside)], cwd=work, env=env,
                           capture_output=True, timeout=5)
    assert probe.returncode and not probe.stdout and b"Operation not permitted" in probe.stderr, "sandbox allowed an outside read"
    meta = json.loads((entry.parent.parent / "package.json").read_text())
    assert meta["name"] == "@google/gemini-cli" and meta["version"] == "0.72.0"
    settings = Path(env["HOME"]) / ".gemini" / "settings.json"
    settings.parent.mkdir()
    settings.write_text(json.dumps({
        "security": {"auth": {"selectedType": "gemini-api-key"}},
        "general": {"enableAutoUpdate": False},
        "telemetry": {"enabled": False},
    }))
    agent_env = {
        **env, "GEMINI_CLI_HOME": env["HOME"], "GEMINI_TELEMETRY_ENABLED": "false",
        "GEMINI_API_KEY": "synthetic-loopback-only",
        "GOOGLE_GEMINI_BASE_URL": f"http://127.0.0.1:{provider.server_port}",
    }
    cli = [*sandbox, str(node), str(entry)]
    version = subprocess.check_output(cli + ["--version"], cwd=work,
                                      env=agent_env, text=True, timeout=10).strip()
    print(f"Gemini CLI {version}; entry_sha256={hashlib.sha256(entry.read_bytes()).hexdigest()}", flush=True)
    agent = ["/usr/bin/env", "-i", *(f"{key}={value}" for key, value in agent_env.items()),
             *cli, "--acp", "--model", "gemini-3.5-flash"]
    agent_log = root / "agent.log"
    agent = ["/bin/sh", "-c", 'out=$1; shift; exec "$@" 2>>"$out"', "gemini-fixture",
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

        session = rex_json("new", "Rat Gemini fixture", "--json", "--shell=none", "--", "/bin/sleep", "60")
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
    binding = until("Gemini owner create", lambda: owner_call(root, "discover"))
    assert binding["rex"]["block_id"] == block and binding["rex"]["session_id"] == session, binding
    print("PASS real Gemini CLI through Rat owner: new and exact live binding", flush=True)

    def streaming():
        turn = owner_call(root, "events", cursor=0)["turn"]
        return turn if turn and turn["active"] and any(
            event["kind"] == "assistant_text" for event in turn["events"]
        ) else None

    with request(root, "submit", text="remember matrix-42") as pending:
        until("first streaming update", streaming, timeout=35)
        assert json.load(pending) == {"result": {"cursor": 1}}
    turn = owner_call(root, "events", cursor=0)["turn"]
    assert [ev["text"] for ev in turn["events"] if ev["kind"] == "assistant_text"] == ["fixture ", "reply"], turn
    print("PASS ordered streaming before completion", flush=True)

    (root / "restart").touch()
    until("owner restart marker", lambda: (root / "restarting").exists())
    reopened = until("reopened Gemini owner", lambda: owner_call(root, "discover"))
    assert reopened == binding, reopened
    assert owner_call(root, "submit", text="recall") == {"cursor": 2}
    history = owner_call(root, "replay", cursor=0)
    assert history["turns"][1]["reply"] == "fixture recalled matrix-42", history
    assert any(recovered and "recall" in latest for latest, recovered in provider.requests)
    assert any(recovered and "recall" in latest for latest, recovered in provider.requests)
    print("PASS exact ACP session and prior context across owner restart", flush=True)

    with request(root, "submit", text="hold turn") as pending:
        active = until("streaming cancellable turn", streaming, timeout=35)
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
            turn = until(f"permission {decision}", permission, timeout=30)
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
        turn = until("permission before Stop", permission, timeout=30)
        assert owner_call(root, "stop", turn_id=turn["id"]) == {"queued": True}
        assert json.load(pending) == {"error": "ACP turn cancelled"}
    turn = owner_call(root, "events", cursor=0)["turn"]
    assert turn["stop_reason"] == "cancelled" and not turn["permissions"]
    assert not (provider.workspace / "cancel.txt").exists()
    assert owner_call(root, "submit", text="after permission cancellation") == {"cursor": 8}
    print("PASS Stop clears pending permission and leaves the same session usable", flush=True)
    check(root, provider.workspace, provider, owner_call, request, missing=("image",), linked_contents=True)


if __name__ == "__main__":
    if sys.platform != "darwin" or len(sys.argv) != 5:
        sys.exit("Usage on macOS: scripts/qualify-acp-gemini NODE GEMINI_ENTRY RAT_REX_OWNER REX")
    binaries = [Path(arg).resolve(strict=True) for arg in sys.argv[1:]]
    with TemporaryDirectory(prefix="ratgem-", dir="/private/tmp") as temp:
        root = Path(temp) / "run"
        root.mkdir()
        with ThreadingHTTPServer(("127.0.0.1", 0), Gemini) as provider:
            provider.requests = []
            provider.attachments_seen = set()
            service = Thread(target=provider.serve_forever, daemon=True)
            service.start()
            try:
                run(*binaries, root, provider)
            finally:
                provider.shutdown()
                service.join(timeout=3)
    print("Synthetic Gemini API backend only. No model inference or product UI exercised.")
