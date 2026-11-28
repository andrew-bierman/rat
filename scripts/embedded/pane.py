"""Local pane transport for one Rat conversation. RatCore owns all thread operations."""

import contextlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import secrets
import signal
import subprocess
import sys
import threading
import time


def run(rat, pane_program, session, pane):
    token = secrets.token_urlsafe(24)
    selected_assets = os.getenv("RAT_PANE_ASSETS")
    if selected_assets:
        directory = Path(selected_assets)
        page = (directory / "index.html").read_bytes()
        assets = {
            "/chat.js": ((directory / "chat.js").read_bytes(), "text/javascript; charset=utf-8"),
            "/boot.js": ((directory / "boot.js").read_bytes(), "text/javascript; charset=utf-8"),
            "/chat.css": ((directory / "chat.css").read_bytes(), "text/css; charset=utf-8"),
        }
    else:
        page = Path(__file__).with_name("pane.html").read_bytes()
        assets = {}
    scripts = "'self'" if assets else "'unsafe-inline'"
    lock = threading.Lock()
    parent = os.getppid()
    bridge = subprocess.Popen(
        [rat, "bridge", session, pane], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
        text=True, encoding="utf-8", bufsize=1,
    )

    def read_response():
        response = json.loads(bridge.stdout.readline())
        if response.get("schema") != "rat.bridge.v1":
            raise ValueError("Unexpected Rat bridge response")
        return response

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def setup(self):
            super().setup()
            self.connection.settimeout(5)

        def reply(self, code, body=b"", mime="text/plain"):
            self.send_response(code)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("Referrer-Policy", "no-referrer")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("Content-Security-Policy", f"default-src 'none'; script-src {scripts}; "
                             "style-src 'self' 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'")
            self.end_headers()
            self.wfile.write(body)

        def valid_origin(self, required=False):
            origins = self.headers.get_all("Origin", [])
            return self.headers.get_all("Host", []) == [authority] and (
                origins == [origin] or (not origins and not required)
            )

        def authorized(self):
            values = self.headers.get_all("Authorization", [])
            return len(values) == 1 and secrets.compare_digest(
                values[0].encode("utf-8"), ("Bearer " + token).encode("utf-8")
            )

        def exchange(self, request):
            try:
                with lock:
                    bridge.stdin.write(json.dumps(request) + "\n")
                    bridge.stdin.flush()
                    return read_response()
            except (OSError, ValueError):
                return {"error": "unavailable"}

        def do_GET(self):
            if not self.valid_origin():
                return self.reply(403)
            if self.path == "/":
                return self.reply(200, page, "text/html; charset=utf-8")
            if self.path in assets:
                body, mime = assets[self.path]
                return self.reply(200, body, mime)
            if not self.authorized():
                return self.reply(403)
            if self.path != "/messages":
                return self.reply(404)
            response = self.exchange({"operation": "read"})
            if "snapshot" in response:
                return self.reply(200, json.dumps(response["snapshot"]).encode(), "application/json")
            return self.reply(409 if response.get("error") == "thread_changed" else 503)

        def do_POST(self):
            if not self.valid_origin(required=True) or not self.authorized():
                return self.reply(403)
            if self.path != "/send":
                return self.reply(404)
            lengths = self.headers.get_all("Content-Length", [])
            if self.headers.get_all("Content-Type", []) != ["application/json"] or (
                len(lengths) != 1 or not lengths[0].isascii() or not lengths[0].isdecimal()
                or len(lengths[0]) > 5 or not 0 < int(lengths[0]) <= 16_384
            ) or self.headers.get("Transfer-Encoding") is not None:
                return self.reply(400)
            try:
                text = json.loads(self.rfile.read(int(lengths[0])))["text"]
            except (TimeoutError, ValueError, KeyError, TypeError):
                return self.reply(400)
            if not isinstance(text, str):
                return self.reply(400)
            response = self.exchange({"operation": "send", "text": text})
            return self.reply(204 if response.get("sent") else 400 if response.get("error") == "bad_request" else 409)

    with contextlib.ExitStack() as stack:
        stack.callback(stop, bridge)
        if not read_response().get("ready"):
            raise RuntimeError("Rat bridge is unavailable")
        server = stack.enter_context(ThreadingHTTPServer(("127.0.0.1", 0), Handler))
        authority = f"127.0.0.1:{server.server_port}"
        origin = f"http://{authority}"
        service = threading.Thread(target=server.serve_forever, daemon=True)
        service.start()
        stack.callback(server.shutdown)
        overlay = subprocess.Popen([pane_program, f"{origin}/#{token}"])
        stack.callback(stop, overlay)
        while overlay.poll() is None and bridge.poll() is None and os.getppid() == parent:
            time.sleep(0.25)
        return int(overlay.poll() not in (None, 0) or bridge.poll() is not None)


def stop(child):
    if child.poll() is None:
        with contextlib.suppress(ProcessLookupError):
            child.terminate()
        try:
            child.wait(timeout=2)
        except subprocess.TimeoutExpired:
            child.kill()
            child.wait()


def interrupted(signum, frame):
    raise KeyboardInterrupt


if __name__ == "__main__":
    signal.signal(signal.SIGHUP, interrupted)
    signal.signal(signal.SIGTERM, interrupted)
    try:
        raise SystemExit(run(*sys.argv[1:]))
    except KeyboardInterrupt:
        raise SystemExit(0)
    except (OSError, RuntimeError, ValueError) as error:
        print(f"Rat: {error}", file=sys.stderr)
        raise SystemExit(1)
