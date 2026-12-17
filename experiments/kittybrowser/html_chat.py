#!/usr/bin/env python3
"""Run the experimental HTML chat inside a local macOS Rex pane."""
import argparse
import base64
import hashlib
from http.cookies import CookieError, SimpleCookie
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
import tempfile
from threading import Lock, Thread
import time

from presenter import MAX_REQUEST, absolute, browser_environment, current_block, output
from rex_chat import Chat, FAILURES, offered, owner_block
from rich_chat import MAX_TEXT, RICH_REQUEST, RichOwner, attachments, recorded_project

HERE = Path(__file__).resolve().parent
ASSETS = {
    "/": ("index.html", "text/html; charset=utf-8"),
    "/app.js": ("app.js", "text/javascript; charset=utf-8"),
    "/style.css": ("style.css", "text/css; charset=utf-8"),
    "/rich.js": ("rich.js", "text/javascript; charset=utf-8"),
}
COMMANDS = {"/state", "/send", "/permission", "/stop"}
POLICY = (
    "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src data:; "
    "base-uri 'none'; frame-ancestors 'none'; form-action 'none'"
)


class PanelServer(ThreadingHTTPServer):
    def __init__(self, chat, bootstrap, project=None):
        super().__init__(("127.0.0.1", 0), Handler)
        self.host = f"rat-{secrets.token_hex(12)}.localhost:{self.server_port}"
        self.origin = "http://" + self.host
        self.cookie = secrets.token_urlsafe(32)
        self.ticket = secrets.token_urlsafe(32)
        self.bootstrap = bootstrap
        self.chat = chat
        self.project = project
        self.project_identity = project.stat() if project is not None else None
        self.capabilities = getattr(getattr(chat, "owner", None), "capabilities", {})
        self.assets = {route: ((HERE / "web" / file).read_bytes(), mime)
                       for route, (file, mime) in ASSETS.items()}
        self.lock = Lock()
        self.revision = 0

    def write_bootstrap(self):
        script = "document.forms[0].submit()"
        digest = base64.b64encode(hashlib.sha256(script.encode()).digest()).decode()
        doc = (
            "<!doctype html><meta charset=utf-8><meta name=referrer content=no-referrer>"
            f'<meta http-equiv="Content-Security-Policy" content="default-src \'none\'; '
            f"form-action {self.origin}; script-src 'sha256-{digest}'\">"
            f'<form method=post action="{self.origin}/bootstrap">'
            f'<input type=hidden name=ticket value="{self.ticket}"></form><script>{script}</script>'
        )
        fd = os.open(self.bootstrap, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as file:
            file.write(doc)

    def snapshot(self, cursor, payload):
        chat = self.chat
        cursor = min(cursor, len(chat.history))
        turn = chat.turn
        if turn and turn["id"] == payload.get("live_id") and turn["cursor"] == payload.get("live_cursor"):
            turn = {**turn, "events": None}
        return {
            "session": chat.owner.binding["acp_session_id"], "revision": self.revision,
            "history": chat.history[cursor:cursor + 1], "history_from": cursor,
            "capabilities": self.capabilities, "turn": turn,
            "pending": chat.pending_text, "pending_files": getattr(chat, "pending_files", 0) if chat.pending_text is not None else 0,
            "blocked": chat.uncertain, "offers": offered(chat.turn), "status": chat.status,
            "submission": getattr(chat, "submission_result", None),
        }

    def update(self, path, payload):
        # HTTP handlers run concurrently, but only one state transition is admitted.
        with self.lock:
            self.chat.poll()
            cursor = payload.get("history_from", 0)
            if type(cursor) is not int or cursor < 0:
                return 400, {"error": "Invalid transcript cursor."}
            if path == "/state":
                return 200, self.snapshot(cursor, payload)
            chat = self.chat
            revision = payload.get("revision")
            if type(revision) is not int or revision != self.revision:
                return 409, {"error": "The view changed. Check the chat before trying again."}
            if path == "/send":
                prompt = payload.get("text")
                if not isinstance(prompt, str):
                    return 400, {"error": "Enter a message or attach a file."}
                try:
                    files = attachments(payload.get("attachments", []), self.capabilities, self.project, self.project_identity)
                    fields = {"attachments": files} if files else {}
                    request = json.dumps({"op": "submit", "text": prompt, **fields}, ensure_ascii=False).encode()
                    if (not (prompt.strip() or files) or "\0" in prompt or len(prompt.encode()) > MAX_TEXT
                            or len(request) > (RICH_REQUEST if self.capabilities else MAX_REQUEST)):
                        raise ValueError("Enter a message or attach files within the owner request limit.")
                except ValueError as error:
                    return 400, {"error": str(error)}
                if not chat.send_prompt(prompt, **fields):
                    return 409, {"error": "The owner is busy or the previous send is unconfirmed."}
                chat.pending_files = len(files)
            else:
                turn = chat.turn
                if not turn or not turn["active"] or turn["stopping"] or payload.get("turn") != turn["id"]:
                    return 409, {"error": "That turn is no longer active."}
                choice = None
                if path == "/permission":
                    permission = payload.get("permission")
                    option = payload.get("option")
                    choice = next((item for item in offered(turn)
                                   if type(permission) is int and item[1:3] == (permission, option)), None)
                    if choice is None:
                        return 409, {"error": "That permission option is no longer offered."}
                if (turn["id"], choice[1] if choice else None) in chat.controls_sent:
                    return 409, {"error": "That action was already attempted."}
                chat.control(turn, choice)
            self.revision += 1
            return 202, self.snapshot(cursor, payload)


class Handler(BaseHTTPRequestHandler):
    # The request path and credentials stay out of the terminal and logs.
    def log_message(self, *args):
        pass

    def setup(self):
        self.request.settimeout(5)
        super().setup()

    def parse_request(self):
        if not super().parse_request():
            return False
        # BaseHTTPRequestHandler normalizes leading double slashes.
        if self.requestline.split()[1] != self.path:
            self.respond(400)
            return False
        return True

    def send_error(self, code, message=None, explain=None):
        self.respond(code)

    def header(self, name):
        values = self.headers.get_all(name, [])
        return values[0] if len(values) == 1 else None

    def respond(self, status, data=b"", mime="text/plain; charset=utf-8", cookie=None):
        self.send_response_only(status)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Security-Policy", POLICY)
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        if cookie:
            self.send_header("Set-Cookie", cookie)
        self.end_headers()
        self.wfile.write(data)

    def authenticated(self):
        try:
            cookie = SimpleCookie(self.header("Cookie") or "").get("rat_panel")
        except CookieError:
            return False
        return cookie is not None and secrets.compare_digest(cookie.value.encode(), self.server.cookie.encode())

    def body(self, limit=MAX_REQUEST):
        count = self.header("Content-Length")
        if (count is None or not count.isascii() or not count.isdecimal() or len(count) > 7
                or not 0 < int(count) <= limit or self.headers.get_all("Transfer-Encoding")):
            raise ValueError("Invalid request length.")
        data = self.rfile.read(int(count))
        if len(data) != int(count):
            raise ValueError("Truncated request.")
        return data

    def do_GET(self):
        if self.header("Host") != self.server.host or not self.path.startswith("/"):
            return self.respond(403)
        if self.path not in ASSETS:
            return self.respond(404)
        if not self.authenticated() or self.header("Sec-Fetch-Site") != "same-origin":
            return self.respond(403)
        self.asset(self.path)

    def asset(self, path, cookie=None):
        data, mime = self.server.assets[path]
        self.respond(200, data, mime, cookie)

    def do_POST(self):
        if self.header("Host") != self.server.host or not self.path.startswith("/"):
            return self.respond(403)
        if self.path == "/bootstrap":
            return self.connect_view()
        if self.path not in COMMANDS:
            return self.respond(404)
        if (not self.authenticated() or self.header("Origin") != self.server.origin
                or self.header("Sec-Fetch-Site") != "same-origin"
                or self.header("Content-Type") != "application/json"
                or self.header("X-Rat-Panel") != "1"):
            return self.respond(403)
        try:
            payload = json.loads(self.body(RICH_REQUEST if self.path == "/send" else MAX_REQUEST))
            if not isinstance(payload, dict):
                raise ValueError("Expected an object.")
        except (OSError, ValueError):
            return self.respond(400)
        try:
            status, data = self.server.update(self.path, payload)
        except FAILURES:
            status, data = 503, {"error": "Owner unavailable. Check this chat before sending again."}
        self.respond(status, json.dumps(data).encode(), "application/json")

    def connect_view(self):
        if (self.header("Origin") != "null" or self.header("Sec-Fetch-Mode") != "navigate"
                or self.header("Content-Type") != "application/x-www-form-urlencoded"):
            return self.respond(403)
        try:
            body = self.body()
        except (OSError, ValueError):
            return self.respond(400)
        with self.server.lock:
            ticket = self.server.ticket
            if not ticket or not secrets.compare_digest(body, ("ticket=" + ticket).encode()):
                return self.respond(403)
            self.server.ticket = None
            self.server.bootstrap.unlink(missing_ok=True)
        self.asset("/", f"rat_panel={self.server.cookie}; Path=/; HttpOnly; SameSite=Strict; Secure")


def launch(args, owner):
    with tempfile.TemporaryDirectory(prefix="rat-html-", dir=args.scratch) as directory:
        view = Path(directory).resolve()
        bootstrap = view / "open.html"
        project = recorded_project(owner) if owner.capabilities.get("resourceLink") is True else None
        with PanelServer(Chat(owner), bootstrap, project) as server:
            server.write_bootstrap()
            env = browser_environment(view, {"chrome": str(args.chrome)})
            env.update(TMPDIR=str(view), REX_BLOCK=owner.location["block_id"],
                       REX_SESSION=owner.location["session_id"])
            # The bridge also rejects proxy requests (absolute targets and
            # CONNECT). Route other web origins there with no implicit bypass.
            env["KB_CHROME_ARGS"] += (
                f" --proxy-server=http://127.0.0.1:{server.server_port}"
                f" --proxy-bypass-list=<-loopback>;{server.host} --disable-quic"
            )
            worker = Thread(target=server.serve_forever, daemon=True)
            worker.start()
            try:
                return subprocess.run(
                    [args.kb, "--name", "rat-html", "--scale", "1", bootstrap.as_uri()], env=env,
                ).returncode
            finally:
                server.shutdown()
                worker.join()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--presentation", choices=("html",), default="html")
    parser.add_argument("--scratch", default=Path("/tmp"), type=absolute, help="parent directory for the disposable browser profile")
    parser.add_argument("--kb", type=absolute, required=True)
    parser.add_argument("--chrome", type=absolute, required=True)
    sub = parser.add_subparsers(dest="action", required=True)
    for name in ("new", "open"):
        command = sub.add_parser(name)
        command.add_argument("state", type=absolute)
        if name == "new":
            command.add_argument("owner", type=absolute)
            command.add_argument("agent", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    if sys.platform not in ("darwin", "linux") or not sys.stdin.isatty() or not sys.stdout.isatty():
        parser.error("Run from a local Rex terminal pane.")
    try:
        location = current_block()
        if output([args.kb, "--version"], env={"PATH": "/usr/bin:/bin"}).strip() != "kb 0.3.0":
            raise ValueError("Supply the verified KittyBrowser v0.3.0 binary.")
        if not args.chrome.is_file() or not os.access(args.chrome, os.X_OK):
            raise ValueError("Supply the installed Chrome executable.")
        if args.action == "open":
            return launch(args, RichOwner(args.state, location))
        if args.state.exists() or args.state.is_symlink():
            raise ValueError("New requires an unused state directory.")
        if not args.agent or not Path(args.agent[0]).is_absolute():
            raise ValueError("Supply the absolute ACP agent executable.")
        expected = owner_block(args, location)
        deadline = time.monotonic() + 10
        while True:
            try:
                owner = RichOwner(args.state, location)
            except FAILURES:
                if time.monotonic() >= deadline:
                    raise ValueError(f"Owner did not become ready. Check Rex block {expected}.") from None
                time.sleep(0.1)
                continue
            if owner.binding["rex"]["block_id"] != expected:
                raise ValueError("A different owner claimed the state directory.")
            return launch(args, owner)
    except FAILURES as error:
        print(f"Rat HTML: {error}", file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":
    sys.exit(main())
