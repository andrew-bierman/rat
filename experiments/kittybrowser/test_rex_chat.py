"""Opt-in end-to-end test with an isolated Rex server and synthetic ACP owner."""
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import Mock

from rex_chat import Chat, offered, plain


HERE = Path(__file__).resolve().parent
OWNER = os.getenv("RAT_TEST_OWNER")


class FormatTests(unittest.TestCase):
    def test_provider_controls_are_inert(self):
        self.assertEqual(plain("Reply \x1b[2J \x07 \u202e text\nnext"), "Reply �[2J � � text\nnext")

    def test_permission_slots_are_not_reassigned_during_a_turn(self):
        view = Chat(None)
        first, second = [{"permission_id": number, "tool_call": {}, "options": [
            {"optionId": "allow", "name": "Reject", "kind": "allow_once"},
        ]} for number in (1, 2)]
        view.turn = {"id": "turn", "active": True, "stopping": False, "permissions": [first]}
        self.assertEqual(view.permission_slots()[0][1:4], (1, "allow", "Allow once"))
        view.turn["permissions"] = [second]
        expired, live = view.permission_slots()
        self.assertIsNone(expired)
        self.assertEqual(live[1], 2)

    def test_replay_after_instant_first_turn_in_another_presenter(self):
        owner = Mock()
        view = Chat(owner)
        turn = {"prompt": "from elsewhere", "reply": "reply"}
        owner.read.side_effect = [
            {"turn": None}, {"cursor": 0, "turns": []},
            {"turn": {"id": "turn", "active": False}}, {"cursor": 1, "turns": [turn]},
        ]
        view.poll()
        view.poll()
        self.assertEqual(view.history, [turn])

    def test_no_choices_after_stop(self):
        self.assertEqual(offered({"active": True, "stopping": True}), [])


@unittest.skipUnless(OWNER and sys.platform == "darwin", "Set RAT_TEST_OWNER to the macOS Rust owner")
class LiveRexTests(unittest.TestCase):
    def test_pane_lifecycle(self):
        rex = shutil.which("rex")
        self.assertIsNotNone(rex)
        with tempfile.TemporaryDirectory(prefix="rc-", dir="/tmp") as scratch:
            self.exercise(Path(scratch).resolve(), rex)

    def exercise(self, root, rex):
        for name in ("home", "project", "data", "tmp"):
            (root / name).mkdir(mode=0o700)
        env = {
            "PATH": os.pathsep.join((str(Path(rex).parent), "/usr/bin", "/bin")),
            "HOME": str(root / "home"), "TMPDIR": str(root / "tmp"),
            "XDG_DATA_HOME": str(root / "data"), "TERM": "xterm-256color",
            "LANG": "en_US.UTF-8", "PYTHONDONTWRITEBYTECODE": "1",
        }
        endpoint = f"unix://{root}/rex.sock"
        env["REX_SERVER"] = endpoint
        config = root / "init.lua"
        config.touch()
        base = [rex, "--autostart=false", "--timeout", "5s", "-S", endpoint]
        script = [sys.executable, str(HERE / "rex_chat.py")]

        def wait(check, description):
            deadline = time.monotonic() + 10
            while time.monotonic() < deadline:
                result = check()
                if result:
                    return result
                time.sleep(0.08)
            self.fail(f"Timed out: {description}")

        def call(*args, ok=True):
            result = subprocess.run(base + list(args), env=env, capture_output=True, text=True, timeout=12)
            self.assertEqual(result.returncode == 0, ok, (args, result.stdout, result.stderr))
            return result.stdout

        def owner(state, op, **fields):
            result = subprocess.check_output([OWNER, str(state), "request"], input=json.dumps({
                "op": op, **fields,
            }), env=env, text=True, timeout=5)
            return json.loads(result)

        def new(label, state, audit, identifier):
            result = json.loads(call("new", label, "--shell=none", "-c", str(root / "project"), "--json", "--",
                                     *script, "new", str(state), OWNER, sys.executable,
                                     str(HERE / "rex_chat_agent.py"), str(audit), identifier))
            session = result["session_id"]
            state = json.loads(call("session", "inspect", session, "--json"))
            window = next(window for window in state["windows"] if window["window_id"] == state["active_window_id"])
            return session, window["focused_block_id"]

        def capture(session, block):
            return call("capture", "-s", session, "-b", block, "--trim")

        def until(session, block, text):
            def check():
                screen = capture(session, block)
                return screen if text in screen else None
            try:
                return wait(check, text)
            except AssertionError:
                self.fail(f"Missing {text!r} in pane:\n{capture(session, block)}")

        def key(session, block, *keys):
            call("send-key", "-s", session, "-b", block, *keys)

        def send(session, block, text, submit="f7"):
            call("send", "-s", session, "-b", block, "--", text)
            key(session, block, submit)

        def save(name, session, block):
            if media := os.getenv("RAT_TEST_MEDIA"):
                (Path(media) / f"{name}.html").write_text(
                    call("capture", "-s", session, "-b", block, "--format=html"), encoding="utf-8",
                )

        with (root / "rex.log").open("w") as logs:
            server = subprocess.Popen([rex, "server", "run", "--listen", endpoint,
                                       "--state-dir", str(root / "data"), "--restore=false",
                                       "--config", str(config), "--no-fs"],
                                      env=env, stdout=logs, stderr=subprocess.STDOUT)
            try:
                wait(lambda: (root / "rex.sock").is_socket(), "private Rex server")
                a, b = root / "a", root / "b"
                aa, ba = root / "audit-a", root / "audit-b"
                session, pane = new("Rat Fixture A", a, aa, "fixture-a")
                session_b, pane_b = new("Rat Fixture B", b, ba, "fixture-b")
                until(session, pane, "fixture-a")
                until(session_b, pane_b, "fixture-b")
                binding = owner(a, "discover")
                owner_pane = binding["rex"]["block_id"]
                self.assertEqual(binding["rex"]["session_id"], session)
                self.assertNotEqual(owner_pane, pane)
                wrong = json.loads(call("run", "-s", session_b, "--shell=none", "--focus=false", "--wait",
                                        "--json", "--keep-open", "--", *script, "open", str(a), ok=False))
                until(session_b, wrong["block_ids"][0], "Use a separate block in the owner's exact Rex session.")

                # Pasted or typed newlines do not authorize a send.
                send(session, pane, "approval", "enter")
                until(session, pane, "Prompt approval")
                self.assertNotIn("prompt:", aa.read_text())
                key(session, pane, "f7")
                until(session, pane, "Streaming before permission")
                until(session, pane, "F1 Allow")
                until(session, pane, "F2 Reject")
                save("permission", session, pane)
                # A duplicate Send and a different draft while busy cannot submit.
                key(session, pane, "f7", "f7")
                send(session, pane, "duplicate")
                key(session, pane, *["backspace"] * len("duplicate"))
                key(session, pane, "f1", "f1")
                until(session, pane, "Allowed by you.")
                until(session, pane, "Turn complete")

                send(session, pane, "denial")
                until(session, pane, "F2 Reject")
                key(session, pane, "f2")
                until(session, pane, "Rejected by you.")
                until(session, pane, "Turn complete")
                save("denied", session, pane)

                send(session, pane, "interrupt")
                until(session, pane, "F2 Reject")
                key(session, pane, "f8", "f8")
                until(session, pane, "Stopped")
                save("stopped", session, pane)

                send(session_b, pane_b, "second session only")
                until(session_b, pane_b, "Reply to second session only")
                self.assertNotIn("second session only", capture(session, pane))
                self.assertNotIn("approval", ba.read_text())
                self.assertNotIn("second session", aa.read_text())
                lines = aa.read_text().splitlines()
                for entry in ("spawn", "prompt:approval", "prompt:denial", "prompt:interrupt",
                              "choice:allow", "choice:reject", "choice:cancelled", "stop"):
                    self.assertEqual(lines.count(entry), 1, lines)
                self.assertFalse(any("duplicate" in entry for entry in lines))

                key(session, pane, "f10")
                key(session, owner_pane, "ctrl+c")
                until(session, owner_pane, "Type resume")
                send(session, owner_pane, "resume", "enter")
                wait(lambda: "resume:fixture-a" in aa.read_text(), "same ACP session resumed")
                result = json.loads(call("run", "-s", session, "--shell=none", "--focus=false",
                                         "--json", "--", *script, "open", str(a)))
                reopened = result["block_ids"][0]
                until(session, reopened, "fixture-a")
                until(session, reopened, "Rejected by you.")
                self.assertEqual(owner(a, "discover"), binding)
                self.assertEqual(aa.read_text().splitlines().count("new:" + str(root / "project")), 1)
                self.assertEqual(aa.read_text().splitlines().count("spawn"), 2)
                save("resumed", session, reopened)
            finally:
                server.send_signal(signal.SIGTERM)
                try:
                    server.wait(timeout=8)
                except subprocess.TimeoutExpired:
                    server.kill()
                    server.wait(timeout=5)


if __name__ == "__main__":
    unittest.main()
