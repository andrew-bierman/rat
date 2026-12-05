"""Security contract and opt-in HTML panel proof against a disposable Rex."""
from contextlib import closing
from http.client import HTTPConnection
import json
import os
from pathlib import Path
import re
import shutil
import socket
import subprocess
import sys
import tempfile
from threading import Thread
import time
import unittest
from types import SimpleNamespace
from unittest.mock import Mock

from html_chat import PanelServer

HERE = Path(__file__).resolve().parent
OWNER = os.getenv("RAT_TEST_OWNER")
KB = os.getenv("RAT_TEST_KB")
CHROME = os.getenv("RAT_TEST_CHROME")


class BridgeTests(unittest.TestCase):
    def test_host_origin_method_and_single_use_bootstrap(self):
        chat = SimpleNamespace(owner=SimpleNamespace(binding={"acp_session_id": "fake"}),
                               history=[], turn=None, pending_text=None, uncertain=False,
                               status="Ready", poll=Mock(), send=Mock())
        with tempfile.TemporaryDirectory() as folder:
            with PanelServer(chat, Path(folder) / "open.html") as server:
                server.write_bootstrap()
                worker = Thread(target=server.serve_forever, daemon=True)
                worker.start()
                try:
                    def call(method, path, headers=None, body=None):
                        with closing(HTTPConnection("127.0.0.1", server.server_port, timeout=3)) as conn:
                            conn.request(method, path, body, {"Host": server.host, **(headers or {})})
                            response = conn.getresponse()
                            return response.status, dict(response.getheaders()), response.read()

                    browser = {"Sec-Fetch-Site": "same-origin"}
                    self.assertEqual(call("GET", "/", browser)[0], 403)
                    bootstrap = {"Origin": "null", "Sec-Fetch-Mode": "navigate",
                                 "Content-Type": "application/x-www-form-urlencoded"}
                    ticket = "ticket=" + server.ticket
                    self.assertEqual(call("POST", "/bootstrap", bootstrap, "ticket=incorrect")[0], 403)
                    self.assertEqual(call("POST", "/bootstrap", {**bootstrap, "Origin": server.origin}, ticket)[0], 403)
                    status, headers, data = call("POST", "/bootstrap", bootstrap, ticket)
                    self.assertEqual(status, 200)
                    self.assertIn(b"Rex chat", data)
                    self.assertFalse(server.bootstrap.exists())
                    self.assertEqual(call("POST", "/bootstrap", bootstrap, ticket)[0], 403)
                    cookie = headers["Set-Cookie"]
                    for flag in ("HttpOnly", "Secure", "SameSite=Strict"):
                        self.assertIn(flag, cookie)
                    self.assertNotIn(server.cookie.encode(), data)
                    auth = {"Cookie": cookie.split(";", 1)[0], **browser,
                            "X-Rat-Panel": "1", "Origin": server.origin, "Content-Type": "application/json"}
                    self.assertEqual(call("GET", "/app.js", auth)[0], 200)
                    for headers in ({"Origin": "null"}, {"Origin": "http://foreign.localhost"},
                                    {"Host": "wrong.localhost"}, {"Cookie": "rat_panel=bad"},
                                    {"X-Rat-Panel": "0"}, {"Sec-Fetch-Site": "cross-site"},
                                    {"Content-Type": "text/plain"}):
                        self.assertEqual(call("POST", "/send", {**auth, **headers}, "{}")[0], 403)
                    self.assertEqual(call("GET", "/send", auth)[0], 404)
                    self.assertEqual(call("POST", "/send?extra", auth, "{}")[0], 404)
                    self.assertEqual(call("OPTIONS", "/send", auth)[0], 501)
                    self.assertEqual(call("POST", "//send", auth, "{}")[0], 400)
                    self.assertEqual(call("POST", server.origin + "/send", auth, "{}")[0], 403)
                    self.assertEqual(call("CONNECT", "elsewhere.invalid:443", auth)[0], 501)
                    request = json.dumps({"revision": 0, "text": "one explicit prompt"})
                    chat.send.assert_not_called()
                    # EOF with a valid JSON prefix is still incomplete framing.
                    with socket.create_connection(server.server_address, timeout=3) as connection:
                        headers = {"Host": server.host, **auth, "Content-Length": str(len(request) + 1)}
                        head = "POST /send HTTP/1.0\r\n" + "".join(f"{k}: {v}\r\n" for k, v in headers.items())
                        connection.sendall((head + "\r\n" + request).encode())
                        connection.shutdown(socket.SHUT_WR)
                        self.assertIn(b" 400 ", connection.recv(512).splitlines()[0])
                    chat.send.assert_not_called()
                    self.assertEqual(call("POST", "/send", auth, request)[0], 202)
                    self.assertEqual(call("POST", "/send", auth, request)[0], 409)
                    chat.send.assert_called_once_with()
                finally:
                    server.shutdown()
                    worker.join()


@unittest.skipUnless(OWNER and KB and CHROME and sys.platform == "darwin",
                     "Set RAT_TEST_OWNER, RAT_TEST_KB and RAT_TEST_CHROME for the live HTML proof")
class LiveHTMLTests(unittest.TestCase):
    def test_keyboard_and_html_in_disposable_rex(self):
        with tempfile.TemporaryDirectory(prefix="rh-", dir="/tmp") as tmp:
            self.exercise(Path(tmp).resolve())

    def exercise(self, root):
        rex = shutil.which("rex")
        self.assertIsNotNone(rex)
        endpoint = f"unix://{root}/rex.sock"
        env = {
            "PATH": str(Path(rex).parent) + ":/usr/bin:/bin", "HOME": str(root / "home"),
            "REX_SERVER": endpoint, "PYTHONDONTWRITEBYTECODE": "1", "LANG": "en_US.UTF-8",
            "TMPDIR": str(root / "tmp"), "XDG_DATA_HOME": str(root / "data"),
        }
        for name in ("home", "project", "data", "tmp", "views-a", "views-b"):
            (root / name).mkdir(mode=0o700)
        config = root / "init.lua"
        config.touch()
        base = [rex, "--autostart=false", "--timeout", "6s", "-S", endpoint]
        launcher = [sys.executable, str(HERE / "html_chat.py"), "--presentation", "html", "--kb", KB, "--chrome", CHROME]

        def run(args, *, given=env, ok=True, timeout=15, raw=False):
            result = subprocess.run(args, env=given, capture_output=True, timeout=timeout, text=not raw)
            self.assertEqual(result.returncode == 0, ok, (args, result.stdout, result.stderr))
            return result.stdout

        def rex_call(*args, **kwargs):
            return run([*base, *args], **kwargs)

        def wait(check, label, timeout=12):
            deadline = time.monotonic() + timeout
            while time.monotonic() < deadline:
                result = check()
                if result:
                    return result
                time.sleep(.07)
            self.fail("Timed out: " + label)

        def new(label, state, audit, scratch, identifier):
            args = ["/usr/bin/script", "-q", str(root / (identifier + ".tty")),
                    *launcher, "--scratch", str(scratch), "new", str(state), OWNER, sys.executable,
                    str(HERE / "rex_chat_agent.py"), str(audit), identifier]
            session = json.loads(rex_call("new", label, "-c", str(root / "project"), "--shell=none", "--keep-open",
                                          "--json", "--", *args))["session_id"]
            snapshot = json.loads(rex_call("session", "inspect", session, "--json"))
            window = next(w for w in snapshot["windows"] if w["window_id"] == snapshot["active_window_id"])
            return session, window["focused_block_id"]

        def browser(scratch):
            def find_socket():
                return next((p for p in scratch.glob("rat-html-*/.kittybrowser/kb-rat-html.sock") if p.is_socket()), None)
            control = wait(find_socket, f"browser socket under {scratch}")
            self.assertEqual(control.stat().st_mode & 0o777, 0o600)
            home = control.parent.parent
            self.assertEqual(home.stat().st_mode & 0o777, 0o700)
            def ctl(*args, **kwargs):
                return run([KB, "ctl", "-i", "rat-html", *args],
                           given={"HOME": str(home), "PATH": "/usr/bin:/bin"}, **kwargs)
            return ctl, home

        def key(session, block, *keys):
            rex_call("send-key", "-s", session, "-b", block, *keys)

        def send(ctl, session, block, text):
            # Click solely to focus the input. Text and Send come from the real Rex pane.
            ctl("click", "#prompt")
            rex_call("send", "-s", session, "-b", block, "--", text)
            key(session, block, "enter")

        def wait_text(ctl, selector, text):
            ctl("wait", selector, "--text", text, "--timeout", "10")

        def save(ctl, name):
            if dest := os.getenv("RAT_TEST_HTML_MEDIA"):
                content = ctl("screenshot", "--out", "/dev/stdout", raw=True)
                self.assertTrue(content.startswith(bytes.fromhex("89504e470d0a1a0a")))
                (Path(dest) / (name + ".png")).write_bytes(content)

        with (root / "rex.log").open("w") as log:
            server = subprocess.Popen([rex, "server", "run", "--listen", endpoint,
                "--state-dir", str(root / "data"), "--restore=false", "--config", str(config), "--no-fs"],
                env=env, stdout=log, stderr=subprocess.STDOUT)
            try:
                wait(lambda: (root / "rex.sock").is_socket(), "isolated Rex")
                a, b = root / "a", root / "b"
                aa, ba = root / "audit-a", root / "audit-b"
                va, vb = root / "views-a", root / "views-b"
                session, pane = new("HTML Rat A", a, aa, va, "html-fixture-a")
                ctl, home = browser(va)
                wait_text(ctl, "#session", "html-fixture-a")
                self.assertFalse((home / "open.html").exists())
                scope = home / ".kittybrowser" / "kb-rat-html.sock"
                with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as control:
                    control.settimeout(3)
                    control.connect(str(scope))
                    control.sendall(b'{"command":"where","args":{}}\n')
                    with control.makefile("rb") as reply:
                        placement = json.loads(reply.readline())["text"]
                self.assertIn("pane: " + pane, placement)
                self.assertIn("session: " + session, placement)
                port = re.search(r"rat-[a-f0-9]+\.localhost:(\d+)", ctl("window")).group(1)
                listeners = subprocess.check_output(
                    ["/usr/sbin/lsof", "-nP", f"-iTCP:{port}", "-sTCP:LISTEN"], text=True,
                )
                self.assertTrue(all(f"127.0.0.1:{port} (LISTEN)" in line for line in listeners.splitlines()[1:]))
                profile = home / ".kittybrowser" / "profiles" / "rat-html"
                processes = subprocess.check_output(["/bin/ps", "-ax", "-o", "command="], text=True)
                chrome = next(line for line in processes.splitlines()
                              if line.startswith(CHROME + " ") and f"--user-data-dir={profile}" in line)
                self.assertIn("--remote-debugging-pipe", chrome)
                self.assertNotIn("--remote-debugging-port", chrome)
                session_b, pane_b = new("HTML Rat B", b, ba, vb, "html-fixture-b")
                ctl_b, _ = browser(vb)
                wait_text(ctl_b, "#session", "html-fixture-b")

                send(ctl, session, pane, "approval")
                wait_text(ctl, "#transcript", "Streaming before permission")
                wait_text(ctl, "#permissions", "Allow once")
                save(ctl, "permission")
                key(session, pane, "enter", "enter")
                key(session, pane, "shift+tab", "shift+tab", "enter")
                wait_text(ctl, "#transcript", "Allowed by you.")
                wait_text(ctl, "#status", "Turn complete")

                send(ctl, session, pane, "denial")
                wait_text(ctl, "#permissions", "Reject once")
                key(session, pane, "shift+tab", "enter")
                wait_text(ctl, "#transcript", "Rejected by you.")
                wait_text(ctl, "#status", "Turn complete")
                save(ctl, "denied")

                send(ctl, session, pane, "interrupt")
                wait_text(ctl, "#permissions", "Reject once")
                key(session, pane, "tab", "enter")
                wait_text(ctl, "#status", "Stopped")
                save(ctl, "stopped")

                marker = "<script>bad()</script>"
                send(ctl_b, session_b, pane_b, marker)
                wait_text(ctl_b, "#transcript", "Reply to " + marker)
                self.assertNotIn(marker, ctl("text", "#transcript"))
                self.assertNotIn("permission", ctl_b("text", "#transcript"))
                wrong = json.loads(rex_call("run", "-s", session_b, "--shell=none", "--keep-open","--json","--wait","--",
                                            *launcher, "open", str(a), ok=False))["block_ids"][0]
                self.assertIn("exact Rex session", rex_call("capture", "-s", session_b, "-b", wrong, "--trim"))

                binding = json.loads(run([OWNER, str(a), "discover"]))
                owner_pane = binding["rex"]["block_id"]
                self.assertNotEqual(owner_pane, pane)
                self.assertEqual(aa.read_text().splitlines().count("spawn"), 1)
                self.assertEqual(ba.read_text().splitlines().count("spawn"), 1)
                ctl("quit")
                wait(lambda: not home.exists(), "old browser profile removed")
                trace = root / "html-fixture-a.tty"
                wait(lambda: trace.exists() and b"\x1b_Ga=T" in trace.read_bytes(), "Kitty frames from HTML pane")
                graphics = trace.read_bytes()
                if dest := os.getenv("RAT_TEST_HTML_MEDIA"):
                    frames = graphics.count(b"\x1b_Ga=T")
                    placements = graphics.count(b"\x1b_Ga=p")
                    (Path(dest) / "pane-proof.txt").write_text(
                        f"{placement}\nKitty transmissions: {frames}\nKitty placements: {placements}\n",
                        encoding="utf-8",
                    )
                rex_call("run", "-s", session, "--shell=none", "--json", "--",
                         *launcher, "--scratch", str(va), "open", str(a))
                observed, observed_home = browser(va)
                wait_text(observed, "#transcript", "Rejected by you.")
                self.assertEqual(aa.read_text().splitlines().count("spawn"), 1)
                observed("quit")
                wait(lambda: not observed_home.exists(), "reattached profile removed")
                key(session, owner_pane, "ctrl+c")
                wait(lambda: "Type resume" in rex_call("capture", "-s", session, "-b", owner_pane, "--trim"),
                     "original owner block remains")
                rex_call("send", "-s", session, "-b", owner_pane, "--", "resume")
                key(session, owner_pane, "enter")
                wait(lambda: "resume:html-fixture-a" in aa.read_text(), "exact ACP resume")
                rex_call("run", "-s", session, "--shell=none", "--json", "--",
                         *launcher, "--scratch", str(va), "open", str(a))
                reopened, reopened_home = browser(va)
                self.assertNotEqual(home, reopened_home)
                wait_text(reopened, "#transcript", "Rejected by you.")
                self.assertEqual(json.loads(run([OWNER, str(a), "discover"])), binding)
                save(reopened, "resumed")
                for event in ("prompt:approval", "prompt:denial", "prompt:interrupt",
                              "choice:allow", "choice:reject", "choice:cancelled", "stop"):
                    self.assertEqual(aa.read_text().splitlines().count(event), 1)
                self.assertEqual(aa.read_text().splitlines().count("new:" + str(root / "project")), 1)
                self.assertEqual(aa.read_text().splitlines().count("spawn"), 2)
                self.assertEqual(ba.read_text().splitlines().count("prompt:" + marker), 1)
                reopened("quit")
                ctl_b("quit")
                wait(lambda: not reopened_home.exists(), "reopened profile removed")
            finally:
                server.terminate()
                try:
                    server.wait(timeout=8)
                except subprocess.TimeoutExpired:
                    server.kill()
                    server.wait(timeout=5)


if __name__ == "__main__":
    unittest.main()
