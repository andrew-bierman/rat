"""Bounded owner test. RAT_TEST_REAL_REX=1 uses a disposable native Rex server."""
import json
import os
from pathlib import Path
import shlex
import shutil
import socket
import subprocess
import sys
import tempfile
import time


def run(command, *, ok=True, timeout=15, **kwargs):
    result = subprocess.run(command, capture_output=True, text=True, timeout=timeout, **kwargs)
    assert (result.returncode == 0) == ok, (command, result.stdout, result.stderr)
    return result.stdout if ok else result.stderr


def until(check):
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline:
        result = check()
        if result:
            return result
        time.sleep(0.05)
    raise AssertionError("Timed out waiting for the fixture")


def stop(process):
    if process.poll() is None:
        process.terminate()
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait(timeout=5)


def exercise(root, binary, real, mode):
    directory = root / "chat"
    audit = root / "audit"
    env = os.environ.copy()
    for key in list(env):
        if key.startswith("REX_"):
            del env[key]
    endpoint = f"unix://{root}/rex.sock"
    env.update(REX_SERVER=endpoint, REX_BLOCK="block:fixture")
    launch = [
        binary, str(directory), "create", sys.executable, "-I", "-S",
        str(Path(__file__).with_name("acp_agent.py")), str(audit), mode, str(root),
    ]
    resume = [binary, str(directory), "resume"]
    elsewhere = root / "elsewhere"
    elsewhere.mkdir()
    reopen = (
        f"session/load:saved-acp-session:{root}"
        if mode == "lifecycle-load" else "session/resume:saved-acp-session"
    )

    def connect(operation, **fields):
        payload = json.dumps({"op": operation, **fields})
        stream = socket.socket(socket.AF_UNIX)
        try:
            stream.settimeout(12)
            stream.connect(str(directory / "sock"))
            stream.sendall(payload.encode())
            stream.shutdown(socket.SHUT_WR)
            return stream
        except BaseException:
            stream.close()
            raise

    def receive(stream):
        with stream.makefile() as reply:
            return json.load(reply)

    def client(operation, *, error=None, **fields):
        with connect(operation, **fields) as stream:
            result = receive(stream)
        if error is not None:
            assert result == {"error": error}, result
            return
        return result["result"]

    def pending_turn():
        turn = client("events", cursor=0)["turn"]
        return turn if turn and turn["permissions"] else None

    def discover():
        try:
            return client("discover")
        except (OSError, ValueError):
            return None

    server = None
    owner = None
    session = "session:fixture"
    try:
        if real:
            rex = shutil.which("rex")
            assert rex, "Installed rex is required for RAT_TEST_REAL_REX=1"
            config = root / "init.lua"
            config.touch()
            with (root / "rex.log").open("w") as logs:
                server = subprocess.Popen([
                    rex, "server", "run", "--listen", endpoint, "--state-dir", str(root / "rex"),
                    "--restore=false", "--config", str(config), "--no-fs",
                ], env=env, stdout=logs, stderr=subprocess.STDOUT)
            until(lambda: (root / "rex.sock").exists())
            rex = [rex, "--autostart=false", "--timeout", "3s", "-S", endpoint]
            created = json.loads(run(rex + [
                "new", "Rat isolated fixture", "--json", "--shell=none", "--", "/bin/sleep", "60",
            ], env=env))
            session = created["session_id"]
            # Keep the original block alive across worker restart.
            script = root / "owner.sh"
            script.write_text(
                "trap 'kill \"$worker\" 2>/dev/null; exit' TERM HUP INT\n"
                + shlex.join(launch) + " &\nworker=$!\n"
                + "while [ ! -f restart ]; do sleep 0.05; done\n"
                + "kill \"$worker\"; wait \"$worker\"\n"
                + "cd elsewhere || exit 1\n"
                + "exec " + shlex.join(resume) + "\n"
            )
            created = json.loads(run(rex + [
                "run", "-s", session, "-c", str(root), "--json", "--focus=false",
                "--shell=none", "--", "/bin/sh", str(script),
            ], env=env))
            block = created["block_ids"][0]
        else:
            block = "block:fixture"
            fake = root / "rex"
            fake.write_text(
                "#!/bin/sh\n"
                'test "$1 $2 $3 $4 $5" = "--autostart=false --timeout 3s -S $REX_SERVER" || exit 5\n'
                "shift 5\n"
                'if [ "$*" = "whoami --json" ]; then\n'
                '  printf \'{"endpoint":"%s","host_id":"fixture","session_id":"session:fixture","block_id":"%s"}\\n\' "$REX_SERVER" "$REX_BLOCK"\n'
                'else test "$*" = "focus -s session:fixture block:fixture"; fi\n'
            )
            fake.chmod(0o700)
            env["PATH"] = f"{root}:{env['PATH']}"
            run(resume, env=env, cwd=root, ok=False)
            assert not directory.exists() and not audit.exists()
            owner = subprocess.Popen(launch, env=env, cwd=root)

        live = until(discover)
        assert live["version"] == 1 and live["acp_session_id"] == "saved-acp-session"
        assert live["rex"]["session_id"] == session and live["rex"]["block_id"] == block
        assert json.loads(run([binary, str(directory), "discover"], env=env)) == live
        run([binary, str(directory), "focus"], env=env)
        if real:
            state = json.loads(run(rex + ["session", "inspect", session, "--json"], env=env))
            window = next(w for w in state["windows"] if w["window_id"] == state["active_window_id"])
            assert window["focused_block_id"] == block
            # Explicit competing launch goes through Rex and must fail before starting an agent.
            for command in (resume, launch):
                run(rex + [
                    "run", "-s", session, "-c", str(root), "--shell=none",
                    "--focus=false", "--wait", "--", *command,
                ], env=env, ok=False)
        else:
            for command in (resume, launch):
                assert "Cannot claim Rat owner" in run(command, env=env, cwd=root, ok=False)

        assert client("submit", text="one") == {"cursor": 1}
        old_turn = client("events", cursor=0)["turn"]["id"]
        first = client("replay", cursor=0)
        assert first == {"cursor": 1, "turns": [{"prompt": "one", "reply": "reply one"}]}
        assert client("replay", cursor=0) == first
        assert client("replay", cursor=1) == {"cursor": 1, "turns": []}
        assert audit.read_text().splitlines() == [
            f"spawn:{mode}", "initialize:1", "session/new", "session/prompt:saved-acp-session:one",
        ]

        saved_journal = (directory / "journal").read_bytes()
        if real:
            (root / "restart").touch()
        else:
            stop(owner)
            for operation in ("discover", "focus"):
                run([binary, str(directory), operation], env=env, ok=False)
            run(launch, env=env, cwd=root, ok=False)
            wrong = {**env, "REX_BLOCK": "block:wrong"}
            assert "Rex origin differs" in run(resume, env=wrong, cwd=root, ok=False)
            assert reopen not in audit.read_text()
            owner = subprocess.Popen(resume, env=env, cwd=elsewhere)
        until(lambda: reopen in audit.read_text().splitlines())
        assert until(discover) == live
        assert (directory / "journal").read_bytes() == saved_journal
        assert client("events", cursor=0) == {"turn": None}
        assert client("replay", cursor=0) == first
        assert client("replay", cursor=0) == first
        assert client("replay", cursor=1) == {"cursor": 1, "turns": []}
        assert client("submit", text="two") == {"cursor": 2}
        assert client("replay", cursor=1) == {
            "cursor": 2, "turns": [{"prompt": "two", "reply": "reply two"}],
        }
        with connect("submit", text="permission fixture"):
            approval = until(pending_turn)
            assert approval["active"] and not approval["stopping"]
            assert approval["events"] == [
                {"kind": "assistant_text", "text": "before permission; "},
                {"kind": "tool_call", "tool_call_id": "fixture-tool",
                 "title": "Inspect fixture file", "status": "pending"},
            ]
        # The submitter detached. Reconnect to the same pending question before choosing.
        assert client("discover") == live
        assert client("events", turn_id=approval["id"], cursor=approval["cursor"])["turn"]["permissions"] == approval["permissions"]
        question, = approval["permissions"]
        assert question["tool_call"]["toolCallId"] == "fixture-tool"
        assert [(option["optionId"], option["kind"]) for option in question["options"]] == [
            ("allow-fixture", "allow_once"), ("reject-fixture", "reject_once"),
        ]
        selection = {"turn_id": approval["id"], "permission_id": question["permission_id"]}
        client("submit", text="duplicate", error="Rat owner is busy")
        client("select_permission", **selection, option_id="invented", error="Unknown permission option")
        client("select_permission", **{**selection, "turn_id": old_turn}, option_id="allow-fixture",
               error="No matching active turn")
        assert "permission:live:selected" not in audit.read_text()
        assert client("select_permission", **selection, option_id="allow-fixture") == {"queued": True}
        assert client("replay", cursor=2) == {
            "cursor": 3, "turns": [
                {"prompt": "permission fixture", "reply": "before permission; after permission"},
            ],
        }
        completed = client("events", turn_id=approval["id"], cursor=approval["cursor"])["turn"]
        assert completed["stop_reason"] == "end_turn" and not completed["active"]
        assert completed["permissions"] == [] and completed["events"] == [
            {"kind": "tool_call_update", "tool_call_id": "fixture-tool", "title": None,
             "status": "completed"},
            {"kind": "assistant_text", "text": "after permission"},
        ]
        with connect("submit", text="stop fixture") as stream:
            turn = until(pending_turn)
            client("stop", turn_id=approval["id"], error="No matching active turn")
            client("select_permission", **selection, option_id="allow-fixture",
                   error="No matching active turn")
            assert client("stop", turn_id=turn["id"]) == {"queued": True}
            stopping = client("events", turn_id=turn["id"], cursor=turn["cursor"])["turn"]
            assert stopping["active"] and stopping["stopping"]
            assert stopping["stop_reason"] is None and stopping["permissions"] == []
            client("select_permission", turn_id=turn["id"],
                   permission_id=turn["permissions"][0]["permission_id"], option_id="allow-fixture",
                   error="No matching active turn")
            (root / "confirm-stop").touch()
            assert receive(stream) == {"error": "ACP turn cancelled"}
        stopped = client("events", turn_id=turn["id"], cursor=turn["cursor"])["turn"]
        assert stopped["stop_reason"] == "cancelled" and not stopped["active"] and not stopped["stopping"]
        assert stopped["permissions"] == [] and stopped["events"] == []
        assert client("replay", cursor=3) == {
            "cursor": 4, "turns": [{"prompt": "stop fixture", "reply": "before permission; "}],
        }
        assert client("submit", text="after stop") == {"cursor": 5}
        lines = audit.read_text().splitlines()
        assert lines == [
            f"spawn:{mode}", "initialize:1", "session/new", "session/prompt:saved-acp-session:one",
            f"spawn:{mode}", "initialize:1", reopen,
            *(["load-history:replayed"] if mode == "lifecycle-load" else []),
            "session/prompt:saved-acp-session:two",
            "session/prompt:saved-acp-session:permission fixture", "permission:foreign:cancelled",
            "permission:live:selected:allow-fixture",
            "session/prompt:saved-acp-session:stop fixture", "permission:foreign:cancelled",
            "session/cancel:saved-acp-session", "permission:live:cancelled",
            "session/prompt:saved-acp-session:after stop",
        ], lines
        print(("Real isolated Rex" if real else "Hosted Rex fixture") + " ACP audit: " + " | ".join(lines))
    finally:
        if owner is not None:
            stop(owner)
        if server is not None:
            stop(server)


with tempfile.TemporaryDirectory(prefix="rr-", dir="/tmp") as temp:
    exercise(Path(temp).resolve(), sys.argv[1], os.environ.get("RAT_TEST_REAL_REX") == "1", sys.argv[2])
