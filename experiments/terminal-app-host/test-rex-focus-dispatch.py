#!/usr/bin/env python3
"""Exercise Rex terminal delivery on a fresh Unix socket. No macOS events are posted."""

import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time


def eventually(predicate, failure):
    deadline = time.monotonic() + 6
    while time.monotonic() < deadline:
        if predicate():
            return
        time.sleep(0.05)
    raise AssertionError(failure)


def test_transport(rex, root, endpoint, server_pid, environment):
    def call(*args, payload=None, check=True):
        return subprocess.run(
            [rex, "--autostart=false", "--timeout", "3s", "-S", endpoint, *args],
            env=environment, input=json.dumps(payload) if payload is not None else None,
            text=True, capture_output=True, check=check, timeout=5,
        )

    def decode(*args, payload=None):
        return json.loads(call(*args, payload=payload).stdout)

    identity = decode("whoami", "--json")
    assert (identity["pid"], identity["endpoint"], identity["session_count"]) == (server_pid, endpoint, 0)
    assert [client for client in decode("client", "ls", "--json")["clients"]
            if client.get("info", {}).get("kind") == "app"] == []

    probe = root / "probe.py"
    probe.write_text(
        "import os, pathlib, sys, tty\n"
        "tty.setraw(sys.stdin.fileno())\n"
        "audit = pathlib.Path(sys.argv[1])\n"
        "with audit.open('xb', buffering=0) as receipt:\n"
        "    while chunk := os.read(sys.stdin.fileno(), 64):\n"
        "        receipt.write(chunk)\n"
    )
    audits = {name: root / (name + ".input") for name in ("first", "second", "foreign")}

    def new(name):
        return decode("new", name, "--shell=none", "--json", "--",
                      sys.executable, "-I", "-S", str(probe), str(audits[name]))

    first = new("first")
    session = first["session_id"]
    first_block = first["initial_windows"][0]["block_ids"][0]
    second = decode("split", "-s", session, "-b", first_block, "--shell=none", "--json", "--",
                    sys.executable, "-I", "-S", str(probe), str(audits["second"]))
    second_block = second["block_ids"][0]
    foreign = new("foreign")
    foreign_block = foreign["initial_windows"][0]["block_ids"][0]
    eventually(lambda: all(audit.is_file() for audit in audits.values()), "PTY probes did not become ready")

    def focus(block):
        call("focus", "-s", session, block)
        state = decode("session", "inspect", session, "--json")
        active = next(window for window in state["windows"] if window["window_id"] == state["active_window_id"])
        assert active["focused_block_id"] == block
        return state["revision"]

    def send(block, letter, check=True):
        key = {
            "key": f"key_{letter}", "action": "press", "mods": "", "consumed_mods": "",
            "text": letter, "unshifted_codepoint": ord(letter), "composing": False,
        }
        return call("api", "call", "block.event", "-", payload={
            "session_id": session, "block_id": block, "event": {"type": "key", "payload": key},
        }, check=check)

    first_revision = focus(first_block)
    send(first_block, "a")
    eventually(lambda: audits["first"].read_bytes() == b"a", "first block did not receive its key")
    assert audits["second"].read_bytes() == b""

    second_revision = focus(second_block)
    assert second_revision > first_revision
    send(second_block, "b")
    eventually(lambda: audits["second"].read_bytes() == b"b", "second block did not receive its key")
    assert audits["first"].read_bytes() == b"a"
    assert send(foreign_block, "c", check=False).returncode != 0
    assert audits["foreign"].read_bytes() == b""
    print("PASS: exact Rex block IDs route to two PTYs separately and a foreign-session block is rejected")

    # This deliberate stale-target delivery is safe in this isolated server and
    # proves that routing by block ID is weaker than atomically requiring focus.
    send(first_block, "d")
    eventually(lambda: audits["first"].read_bytes() == b"ad", "server semantics changed: stale block refused input")
    assert audits["second"].read_bytes() == b"b"
    state = decode("session", "inspect", session, "--json")
    assert state["revision"] == second_revision
    schema = decode("api", "describe", "block.event", "--json")["input_schema"]
    assert set(schema["properties"]) == {"session_id", "block_id", "event"}
    assert schema["additionalProperties"] is False
    print("BLOCKER CONFIRMED: block.event delivers to the stale exact ID after focus moves")
    print("block.event schema: block_id, event, session_id; no expected focus or native window field")


def main():
    rex = shutil.which("rex")
    if not rex:
        raise SystemExit("Rex CLI is required.")
    with tempfile.TemporaryDirectory(prefix="rat-rx-focus.", dir="/private/tmp") as directory:
        root = Path(directory)
        environment = {"HOME": directory, "TMPDIR": directory, "PATH": "/usr/bin:/bin"}
        socket_path = root / "rex.sock"
        endpoint = f"unix://{socket_path}"
        config = root / "init.lua"
        config.touch()
        with (root / "server.log").open("w") as log, subprocess.Popen(
            [rex, "--autostart=false", "server", "run", "--listen", endpoint, "--socket-mode", "0600",
             "--state-dir", str(root / "state"), "--restore=false", "--config", str(config), "--no-fs"],
            env=environment, stdout=log, stderr=log,
        ) as server:
            try:
                eventually(socket_path.is_socket, "private Rex socket did not start")
                test_transport(rex, root, endpoint, server.pid, environment)
            finally:
                if server.poll() is None:
                    server.terminate()
                    try:
                        server.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        server.kill()
                        server.wait(timeout=3)


if __name__ == "__main__":
    main()
