"""Real Codex ACP adapter through Rat with a synthetic stdio App Server."""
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


def run(node, adapter, owner, rex, root):
    work = root / "work"
    work.mkdir()
    env = {"PATH": f"{Path(rex).parent}:/usr/bin:/bin"}
    for key in ("HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME",
                "TMPDIR", "CODEX_HOME"):
        folder = root / key.lower()
        folder.mkdir()
        env[key] = str(folder)
    fixture = root / "app_server.py"
    fixture.write_bytes(Path(__file__).with_name("codex_app_server.py").read_bytes())
    fixture.chmod(0o700)
    launcher = root / "app-server"
    python = Path(sys.executable).resolve()
    launcher.write_text("#!/bin/sh\nexec " + shlex.join([str(python), "-I", "-B", str(fixture)]) + ' "$@"\n')
    launcher.chmod(0o700)
    package_root = adapter.parents[3]
    if sys.platform == "darwin":
        profile = root / "codex.sb"
        profile.write_text(f'''(version 1)
(allow default)
(deny network* mach-lookup file-write*)
(allow mach-lookup
  (global-name "com.apple.cfprefsd.daemon")
  (global-name "com.apple.cfprefsd.agent")
  (global-name "com.apple.cfprefsd.daemon.system"))
(deny file-read* (subpath "/Users") (subpath "/Volumes") (subpath "/private/tmp")
  (subpath "/private/var/folders") (subpath "/private/var/root") (subpath "/Library/Application Support")
  (subpath "/Library/Preferences") (subpath "/private/etc/codex"))
(allow file-read* (subpath {json.dumps(str(package_root))}) (literal {json.dumps(str(python))})
  (literal {json.dumps(str(node))}) (subpath "{root}"))
(allow file-read-metadata (literal "/private/tmp") (literal "{root.parent}") (literal {json.dumps(str(package_root.parent))}))
(allow file-write* (subpath "{root}") (literal "/dev/null"))
''')
        sandbox = ["/usr/bin/sandbox-exec", "-f", str(profile)]
        outside = root.parent / "outside.txt"
        outside.write_text("synthetic outside marker")
        probe = subprocess.run(sandbox + ["/bin/cat", str(outside)], cwd=work, env=env,
                               capture_output=True, timeout=5)
        assert probe.returncode and not probe.stdout and b"Operation not permitted" in probe.stderr, "sandbox allowed an outside read"
    else:
        sandbox = []
    meta = json.loads((adapter.parent.parent / "package.json").read_text())
    assert meta["name"] == "@agentclientprotocol/codex-acp" and meta["version"] == "2.13.0", meta["name"]
    print(f"codex-acp {meta['version']}; entry_sha256={hashlib.sha256(adapter.read_bytes()).hexdigest()}", flush=True)
    agent_env = {**env, "CODEX_PATH": str(launcher), "NO_BROWSER": "1"}
    agent = ["/usr/bin/env", "-i", *(f"{key}={value}" for key, value in agent_env.items()),
             *sandbox, str(node), str(adapter)]
    agent_log = root / "agent.log"
    agent = ["/bin/sh", "-c", 'out=$1; shift; exec "$@" 2>>"$out"', "codex-fixture",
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

        session = rex_json("new", "Rat Codex fixture", "--json", "--shell=none", "--", "/bin/sleep", "60")
        pane = rex_json("run", "-s", session["session_id"], "-c", str(work), "--json", "--focus=false",
                        "--shell=none", "--", "/bin/sh", str(script))
        block = pane["block_ids"][0]
        try:
            exercise(root, session["session_id"], block)
        except Exception:
            if agent_log.exists():
                print(agent_log.read_text()[-4500:], file=sys.stderr)
            subprocess.run(cli + ["capture", "-b", block, "--trim"], env=env, timeout=5)
            raise
        finally:
            subprocess.run(cli + ["block", "close", block], env=env, cwd=root, check=True,
                           timeout=5, stdout=subprocess.DEVNULL)


def exercise(root, session, block):
    binding = until("Codex owner create", lambda: owner_call(root, "discover"))
    assert binding["rex"]["block_id"] == block and binding["rex"]["session_id"] == session, binding
    print("PASS real Codex adapter through Rat owner with App Server fixture: new and exact live binding", flush=True)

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
    reopened = until("reopened Codex owner", lambda: owner_call(root, "discover"))
    assert reopened == binding, reopened
    assert owner_call(root, "submit", text="recall") == {"cursor": 2}
    history = owner_call(root, "replay", cursor=0)
    assert history["turns"][1]["reply"] == "fixture recalled matrix-42", history
    print("PASS exact ACP session and prior context across owner restart", flush=True)

    with request(root, "submit", text="hold turn") as pending:
        active = until("streaming cancellable turn", streaming)
        assert owner_call(root, "stop", turn_id=active["id"]) == {"queued": True}
        assert json.load(pending) == {"error": "ACP turn cancelled"}
    turn = owner_call(root, "events", cursor=0)["turn"]
    assert turn["stop_reason"] == "cancelled", turn
    assert owner_call(root, "submit", text="post-cancel") == {"cursor": 4}
    print("PASS cancellation and next prompt on the same session", flush=True)

    def awaiting_permission():
        turn = owner_call(root, "events", cursor=0)["turn"]
        return turn if turn and turn["permissions"] else None

    for cursor, (decision, kind, expected) in enumerate([
        ("reject", "reject_once", "declined"), ("allow", "allow_once", "synthetic marker"),
    ], start=5):
        with request(root, "submit", text=f"permission {decision}") as pending:
            turn = until(f"permission {decision}", awaiting_permission)
            question, = turn["permissions"]
            option, = [choice for choice in question["options"] if choice["kind"] == kind]
            assert owner_call(root, "select_permission", turn_id=turn["id"],
                              permission_id=question["permission_id"],
                              option_id=option["optionId"]) == {"queued": True}
            assert json.load(pending) == {"result": {"cursor": cursor}}
        assert owner_call(root, "replay", cursor=cursor - 1)["turns"][0]["reply"] == expected
    assert (root / "codex_home" / "lifecycle.log").read_text().splitlines() == ["thread/start", "thread/resume"]
    print("PASS explicit approval and rejection map to App Server accept and decline", flush=True)


if __name__ == "__main__":
    if (sys.platform != "darwin" and not sys.platform.startswith("linux")) or len(sys.argv) != 5:
        sys.exit("Usage on macOS/Linux: codex.py NODE ADAPTER_ENTRY RAT_REX_OWNER REX")
    binaries = [Path(arg).resolve(strict=True) for arg in sys.argv[1:]]
    tmp_parent = "/private/tmp" if sys.platform == "darwin" else str(Path.home() / ".cache" / "rat-codex-acp")
    if not sys.platform == "darwin":
        Path(tmp_parent).mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix="ratcx-", dir=tmp_parent) as temp:
        root = Path(temp) / "run"
        root.mkdir()
        run(*binaries, root)
    print("Synthetic App Server only. No real App Server turn, model inference or product UI exercised.")
