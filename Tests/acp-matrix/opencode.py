"""Exercise the real OpenCode executable through Rat's Rex owner with fake inference."""
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import hashlib
import json
import os
from pathlib import Path
import shlex
import signal
import socket
import subprocess
import sys
from tempfile import TemporaryDirectory
from threading import Thread
import time


class Provider(BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if self.path != "/v1/chat/completions" or body.get("model") != "matrix":
            self.send_error(400, "Unexpected fixture request")
            return
        from attachments import observe

        messages = body["messages"]
        observe(self.server, messages)
        user_index = next(i for i in range(len(messages) - 1, -1, -1)
                          if messages[i]["role"] == "user")
        latest = json.dumps(messages[user_index])
        recovered = "matrix-42" in json.dumps(messages[:user_index])
        turn_messages = messages[user_index + 1:]
        read_result = any(m["role"] == "tool" and "synthetic read marker" in json.dumps(m)
                          for m in turn_messages)
        self.server.requests.append((latest, recovered, read_result))
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()

        def chunk(delta, finish=None):
            item = {"id": "matrix", "object": "chat.completion.chunk", "created": 1,
                    "model": "matrix", "choices": [{"index": 0, "delta": delta, "finish_reason": finish}]}
            self.wfile.write(b"data: " + json.dumps(item).encode() + b"\n\n")
            self.wfile.flush()

        try:
            if "permission turn" in latest and not turn_messages and body.get("tools"):
                chunk({"role": "assistant", "tool_calls": [{
                    "index": 0, "id": "fixture-read", "type": "function",
                    "function": {"name": "read", "arguments": json.dumps({
                        "path": str(self.server.fixture_file),
                    })},
                }]})
                chunk({}, "tool_calls")
                self.wfile.write(b"data: [DONE]\n\n")
                return
            chunk({"role": "assistant", "content": "fixture "})
            time.sleep(0.45)
            if "hold turn" in latest:
                time.sleep(5)
            chunk({"content": "recalled matrix-42" if recovered and "recall" in latest else "reply"})
            chunk({}, "stop")
            self.wfile.write(b"data: [DONE]\n\n")
        except (BrokenPipeError, ConnectionResetError):
            pass

    def log_message(self, *_):
        pass


@contextmanager
def server():
    with ThreadingHTTPServer(("127.0.0.1", 0), Provider) as http:
        http.requests = []
        http.attachments_seen = set()
        worker = Thread(target=http.serve_forever, daemon=True)
        worker.start()
        try:
            yield http
        finally:
            http.shutdown()
            worker.join(timeout=3)


@contextmanager
def rex_server(rex, root, env):
    endpoint = f"unix://{root}/rex.sock"
    config = root / "init.lua"
    config.touch()
    command = [rex, "server", "run", "--listen", endpoint, "--state-dir", str(root / "rex"),
               "--restore=false", "--config", str(config), "--no-fs"]
    with (root / "rex.log").open("w") as log:
        process = subprocess.Popen(command, env=env, cwd=root, stdout=log, stderr=log, start_new_session=True)
        try:
            until("disposable Rex socket", lambda: (root / "rex.sock").exists())
            yield [rex, "--autostart=false", "--timeout", "3s", "-S", endpoint]
        finally:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGTERM)
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    os.killpg(process.pid, signal.SIGKILL)
                    process.wait(timeout=5)


def until(stage, check, *, timeout=12):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            result = check()
        except (FileNotFoundError, ConnectionRefusedError):
            result = None
        if result:
            return result
        time.sleep(0.05)
    raise RuntimeError(f"{stage}: timed out")


@contextmanager
def request(root, operation, **params):
    with socket.socket(socket.AF_UNIX) as stream:
        stream.settimeout(12)
        stream.connect(str(root / "chat" / "sock"))
        stream.sendall(json.dumps({"op": operation, **params}).encode())
        stream.shutdown(socket.SHUT_WR)
        with stream.makefile() as response:
            yield response


def owner_call(root, operation, **params):
    with request(root, operation, **params) as response:
        reply = json.load(response)
    if "error" in reply:
        raise RuntimeError(f"Rat owner {operation}: {reply['error']}")
    return reply["result"]


def run(opencode, owner, rex, root, provider):
    env = {"PATH": f"{Path(rex).parent}:/usr/bin:/bin"}
    for key in ("HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "TMPDIR"):
        folder = root / key.lower()
        folder.mkdir()
        env[key] = str(folder)
    env.update(OPENCODE_DISABLE_AUTOUPDATE="true", OPENCODE_DISABLE_MODELS_FETCH="true",
               OPENCODE_DISABLE_LSP_DOWNLOAD="true")
    work = root / "work"
    work.mkdir()
    provider.fixture_file = work / "permission.txt"
    provider.fixture_file.write_text("synthetic read marker")
    (work / "opencode.json").write_text(json.dumps({
        "model": "fixture/matrix", "enabled_providers": ["fixture"],
        "permissions": [{"action": "execute", "resource": "*", "effect": "deny"},
                        {"action": "shell", "resource": "*", "effect": "deny"},
                        {"action": "webfetch", "resource": "*", "effect": "deny"},
                        {"action": "websearch", "resource": "*", "effect": "deny"},
                        {"action": "external_directory", "resource": "*", "effect": "deny"},
                        {"action": "read", "resource": "*", "effect": "ask"}],
        "provider": {"fixture": {"npm": "@ai-sdk/openai-compatible",
                                "options": {"baseURL": f"http://127.0.0.1:{provider.server_port}/v1"},
                                "models": {"matrix": {"name": "Matrix"}}}},
    }))
    profile = root / "opencode.sb"
    profile.write_text(f'''(version 1)
(allow default)
(deny network* mach-lookup file-write*)
(deny file-read* (subpath "/Users") (subpath "/Volumes") (subpath "/private/tmp")
  (subpath "/private/var/folders") (subpath "/private/var/root") (subpath "/Library/Application Support")
  (subpath "/Library/Preferences") (subpath "/private/etc/opencode"))
(allow file-read* (literal {json.dumps(opencode)}) (subpath "{root}"))
(allow file-write* (subpath "{root}") (literal "/dev/null"))
(allow network-bind network-inbound (local ip "localhost:*"))
(allow network-outbound (remote ip "localhost:*"))
''')
    sandbox = ["/usr/bin/sandbox-exec", "-f", str(profile)]
    # The sibling marker exists, so failure must leave stdout empty despite a readable path on the host.
    inaccessible = root.parent / "outside.txt"
    inaccessible.write_text("synthetic outside marker")
    probe = subprocess.run(sandbox + ["/bin/cat", str(inaccessible)], cwd=work, env=env,
                           capture_output=True, timeout=5)
    assert probe.returncode != 0 and not probe.stdout, "sandbox allowed the sibling file read"
    print("PASS sandbox denied reading a synthetic file outside the run root", flush=True)
    agent = sandbox + [opencode]
    version = subprocess.check_output(agent + ["--version"], cwd=work, env=env, text=True, timeout=12).strip()
    print(f"{version}; sha256={hashlib.sha256(Path(opencode).read_bytes()).hexdigest()}", flush=True)

    clean_agent = ["/usr/bin/env", "-i", *(f"{k}={v}" for k, v in env.items()), *agent, "acp"]
    start = [owner, str(root / "chat"), "create", *clean_agent]
    env["REX_SERVER"] = f"unix://{root}/rex.sock"
    resume = [owner, str(root / "chat"), "resume"]
    script = root / "owner.sh"
    script.write_text(
        "trap 'kill \"$worker\" 2>/dev/null; wait \"$worker\"; exit' TERM HUP INT\n"
        + shlex.join(start) + " &\nworker=$!\n"
        + f"while [ ! -f {shlex.quote(str(root / 'restart'))} ]; do sleep 0.05; done\n"
        + 'kill "$worker"; wait "$worker"\n'
        + f"touch {shlex.quote(str(root / 'restarting'))}\n"
        + "exec " + shlex.join(resume) + "\n"
    )
    with rex_server(rex, root, env) as cli:
        def rex_json(*args):
            return json.loads(subprocess.check_output(cli + list(args), env=env, cwd=root, timeout=12))

        session = rex_json("new", "Rat ACP fixture", "--json", "--shell=none", "--", "/bin/sleep", "60")
        pane = rex_json("run", "-s", session["session_id"], "-c", str(work), "--json", "--focus=false",
                        "--shell=none", "--", "/bin/sh", str(script))
        try:
            binding = until("Rat owner create", lambda: owner_call(root, "discover"))
        except RuntimeError:
            subprocess.run(cli + ["capture", "-b", pane["block_ids"][0], "--trim"], env=env, timeout=5)
            raise
        assert binding["rex"]["block_id"] == pane["block_ids"][0], binding
        assert binding["rex"]["session_id"] == session["session_id"], binding
        print("PASS real OpenCode through Rat owner: new and exact live binding", flush=True)
        with request(root, "submit", text="remember matrix-42") as pending:
            def streaming():
                turn = owner_call(root, "events", cursor=0)["turn"]
                return turn if turn and turn["active"] and any(
                    event["kind"] == "assistant_text" for event in turn["events"]
                ) else None

            until("live assistant update", streaming)
            assert json.load(pending) == {"result": {"cursor": 1}}
        completed = owner_call(root, "events", cursor=0)["turn"]
        assert [event["text"] for event in completed["events"] if event["kind"] == "assistant_text"] == [
            "fixture ", "reply",
        ], completed
        history = owner_call(root, "replay", cursor=0)
        assert history["turns"] == [{"prompt": "remember matrix-42", "reply": "fixture reply"}], history
        print("PASS live text before completion and final replay", flush=True)

        (root / "restart").touch()
        until("owner restart marker", lambda: (root / "restarting").exists())
        reopened = until("reopened Rat owner", lambda: owner_call(root, "discover"))
        assert reopened == binding, reopened
        assert owner_call(root, "submit", text="recall") == {"cursor": 2}
        history = owner_call(root, "replay", cursor=0)
        assert history["turns"][1]["reply"] == "fixture recalled matrix-42", history
        assert provider.requests[-1][1]
        print("PASS exact agent session and prior context across owner restart", flush=True)

        with request(root, "submit", text="hold turn") as pending:
            turn = until("streaming cancellable turn", streaming)
            assert owner_call(root, "stop", turn_id=turn["id"]) == {"queued": True}
            assert json.load(pending) == {"error": "ACP turn cancelled"}
        turn = owner_call(root, "events", cursor=0)["turn"]
        assert turn["stop_reason"] == "cancelled", turn
        assert owner_call(root, "submit", text="post-cancel") == {"cursor": 4}
        print("PASS cancelled and same session accepts next turn", flush=True)

        def permission():
            turn = owner_call(root, "events", cursor=0)["turn"]
            return turn if turn and turn["permissions"] else None

        for kind in ("reject_once", "allow_once"):
            first_request = len(provider.requests)
            with request(root, "submit", text=f"permission turn {kind}") as pending:
                turn = until(f"{kind} request", permission)
                question, = turn["permissions"]
                option, = [option for option in question["options"] if option["kind"] == kind]
                assert owner_call(root, "select_permission", turn_id=turn["id"],
                                  permission_id=question["permission_id"],
                                  option_id=option["optionId"]) == {"queued": True}
                reply = json.load(pending)
            approved = kind == "allow_once"
            assert reply == ({"result": {"cursor": 6}} if approved else {"error": "ACP turn cancelled"}), reply
            assert any(entry[2] for entry in provider.requests[first_request:]) == approved
        print("PASS reject and explicit approve; read marker returned only after approval", flush=True)
        first_request = len(provider.requests)
        with request(root, "submit", text="permission turn cancel") as pending:
            turn = until("permission before cancellation", permission)
            assert owner_call(root, "stop", turn_id=turn["id"]) == {"queued": True}
            assert json.load(pending) == {"error": "ACP turn cancelled"}
        turn = owner_call(root, "events", cursor=0)["turn"]
        assert turn["stop_reason"] == "cancelled" and not turn["permissions"], turn
        assert not any(entry[2] for entry in provider.requests[first_request:])
        assert owner_call(root, "submit", text="after permission cancellation") == {"cursor": 8}
        print("PASS cancellation clears a pending permission without reading the fixture file", flush=True)
        from attachments import check

        check(root, work, provider, owner_call, request)
        subprocess.run(cli + ["block", "close", pane["block_ids"][0]], env=env,
                       cwd=root, check=True, timeout=5, stdout=subprocess.DEVNULL)


if __name__ == "__main__":
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    if sys.platform != "darwin" or len(sys.argv) != 4:
        sys.exit("Usage on macOS: scripts/qualify-acp --opencode-fixture OPENCODE RAT_REX_OWNER REX")
    binaries = [str(Path(arg).resolve(strict=True)) for arg in sys.argv[1:]]
    with TemporaryDirectory(prefix="ratoc-", dir="/private/tmp") as temp, server() as http:
        root = Path(temp) / "run"
        root.mkdir()
        run(*binaries, root, http)
    print("Synthetic provider only. No model inference or product UI exercised.")
