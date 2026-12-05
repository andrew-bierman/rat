#!/usr/bin/env python3
"""Exercise Rex terminal delivery on a fresh Unix socket. No macOS events are posted."""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, replace
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from threading import Event, Lock
import time


@dataclass(frozen=True)
class Focus:
    server_instance: str
    session: str
    window: str
    block: str
    generation: int


class IsolatedFocusDispatch:
    """Sole focus writer for this fixture; not a gate for an external Rex client."""

    def __init__(self, activate, read_focus, send_key):
        self.lock = Lock()
        self.activate = activate
        self.read_focus = read_focus
        self.send_key = send_key

    def select(self, block):
        with self.lock:
            return self.activate(block)

    def dispatch(self, expected, letter):
        with self.lock:
            current = self.read_focus()
            if current != expected:
                return False
            self.send_key(current.block, letter)
            return True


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
    second = decode("window", "new", "-s", session, "second", "--shell=none", "--json", "--",
                    sys.executable, "-I", "-S", str(probe), str(audits["second"]))
    second_block = second["block_ids"][0]
    foreign = new("foreign")
    foreign_block = foreign["initial_windows"][0]["block_ids"][0]
    eventually(lambda: all(audit.is_file() for audit in audits.values()), "PTY probes did not become ready")

    def read_focus():
        state = decode("session", "inspect", session, "--json")
        active = next(window for window in state["windows"] if window["window_id"] == state["active_window_id"])
        return Focus(identity["instance_id"], session, active["window_id"], active["focused_block_id"], state["revision"])

    def focus(block):
        call("focus", "-s", session, block)
        active = read_focus()
        assert active.block == block
        return active

    def send(block, letter, check=True):
        key = {
            "key": f"key_{letter}", "action": "press", "mods": "", "consumed_mods": "",
            "text": letter, "unshifted_codepoint": ord(letter), "composing": False,
        }
        return call("api", "call", "block.event", "-", payload={
            "session_id": session, "block_id": block, "event": {"type": "key", "payload": key},
        }, check=check)

    first_focus = focus(first_block)
    send(first_block, "a")
    eventually(lambda: audits["first"].read_bytes() == b"a", "first block did not receive its key")
    assert audits["second"].read_bytes() == b""

    second_focus = focus(second_block)
    assert second_focus.window != first_focus.window
    assert second_focus.generation > first_focus.generation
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
    assert state["revision"] == second_focus.generation
    schema = decode("api", "describe", "block.event", "--json")["input_schema"]
    assert set(schema["properties"]) == {"session_id", "block_id", "event"}
    assert schema["additionalProperties"] is False
    print("BLOCKER CONFIRMED: block.event delivers to the stale exact ID after focus moves")
    print("block.event schema: block_id, event, session_id; no expected focus or native window field")

    # From here on, every focus change uses the fixture's one dispatcher.
    dispatcher = IsolatedFocusDispatch(focus, read_focus, send)
    selected_left = dispatcher.select(first_block)
    assert dispatcher.dispatch(selected_left, "e")
    selected_right = dispatcher.select(second_block)
    assert not dispatcher.dispatch(selected_left, "f")
    for mismatch in (
        replace(selected_right, server_instance="unexpected-server"),
        replace(selected_right, session=foreign["session_id"]),
        replace(selected_right, window=selected_left.window),
        replace(selected_right, block=selected_left.block),
        replace(selected_right, generation=selected_left.generation),
    ):
        assert not dispatcher.dispatch(mismatch, "g")
    assert dispatcher.dispatch(selected_right, "h")
    returned_left = dispatcher.select(first_block)
    assert returned_left == replace(selected_left, generation=returned_left.generation)
    assert returned_left.generation > selected_left.generation
    assert not dispatcher.dispatch(selected_left, "i")
    assert dispatcher.dispatch(returned_left, "j")
    eventually(lambda: audits["first"].read_bytes() == b"adej" and audits["second"].read_bytes() == b"bh",
               "the two terminals received unexpected input after guarded retargeting")
    assert audits["foreign"].read_bytes() == b""
    print("PASS: isolated dispatch checks server, session, window, block and generation inside one lock")
    print("PASS: retarget and focus return drop stale input without delivering to either window")

    dispatch_entered = Event()
    retarget_waiting = Event()

    def send_with_barrier(block, letter):
        dispatch_entered.set()
        assert retarget_waiting.wait(3), "retarget contender did not arrive"
        assert read_focus() == returned_left
        send(block, letter)

    concurrent_dispatcher = IsolatedFocusDispatch(focus, read_focus, send_with_barrier)

    def retarget_during_dispatch():
        assert dispatch_entered.wait(3), "dispatch did not reach the terminal transport"
        acquired = concurrent_dispatcher.lock.acquire(blocking=False)
        if acquired:
            concurrent_dispatcher.lock.release()
        retarget_waiting.set()
        assert not acquired, "retarget could acquire the transaction lock during dispatch"
        return concurrent_dispatcher.select(second_block)

    with ThreadPoolExecutor(max_workers=2) as pool:
        original = pool.submit(concurrent_dispatcher.dispatch, returned_left, "k")
        retarget = pool.submit(retarget_during_dispatch)
        assert original.result(timeout=6)
        assert retarget.result(timeout=6).block == second_block
    assert not concurrent_dispatcher.dispatch(returned_left, "l")
    eventually(lambda: audits["first"].read_bytes() == b"adejk" and audits["second"].read_bytes() == b"bh",
               "concurrent retarget diverted the authorized or stale input")
    print("PASS: concurrent retarget cannot enter between validation and real PTY dispatch")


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
