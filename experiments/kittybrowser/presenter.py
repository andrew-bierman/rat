#!/usr/bin/env python3
"""Open or refresh a read-only KittyBrowser view of an existing Rex owner."""
import argparse
import fcntl
import html
import json
import os
from pathlib import Path
import shlex
import shutil
import stat
import subprocess
import sys
import tempfile


HERE = Path(__file__).resolve().parent
NAME = "rat"
ORIGIN = ("endpoint", "host_id", "session_id")
OWNER_LOCATION = (*ORIGIN, "block_id")
CHROME_FLAGS = "--use-mock-keychain --disable-background-networking --disable-component-update --disable-sync"


def absolute(value):
    path = Path(value)
    if not path.is_absolute():
        raise argparse.ArgumentTypeError("use an absolute path")
    return path


def output(args, *, text=None, env=None, timeout=20):
    result = subprocess.run(args, input=text, env=env, capture_output=True, text=True, timeout=timeout)
    if result.returncode:
        raise ValueError(f"{Path(args[0]).name} failed. Check that the local owner or view is available.")
    return result.stdout


def local_location(location):
    return (
        isinstance(location, dict)
        and all(isinstance(location.get(key), str) and location[key] for key in OWNER_LOCATION)
        and location["endpoint"].startswith("unix://")
        and location["session_id"].startswith("session:")
        and location["block_id"].startswith("block:")
    )


def current_block():
    endpoint, block = os.environ.get("REX_SERVER", ""), os.environ.get("REX_BLOCK", "")
    if not endpoint.startswith("unix://") or not block.startswith("block:"):
        raise ValueError("Run from a local Rex block in the owner's session.")
    location = json.loads(output([
        "rex", "--autostart=false", "--timeout", "3s", "-S", endpoint, "whoami", "--json",
    ], timeout=4))
    if not local_location(location) or location["block_id"] != block:
        raise ValueError("Rex did not confirm the current block.")
    return location


def owner_request(config, request):
    return json.loads(output(
        [config["owner"], config["state"], "request"], text=json.dumps(request),
    ))


def discover(config, presenter):
    binding = owner_request(config, {"op": "discover"})
    if (
        not isinstance(binding, dict) or binding.get("version") != 1
        or not isinstance(binding.get("acp_session_id"), str) or not binding["acp_session_id"]
        or not local_location(binding.get("rex"))
    ):
        raise ValueError("Unsupported Rex owner binding.")
    rex = binding["rex"]
    if any(rex[key] != presenter[key] for key in ORIGIN) or rex["block_id"] == presenter["block_id"]:
        raise ValueError("Use a separate block in the owner's exact Rex session.")
    return binding


def browser_environment(view, config):
    env = {key: os.environ[key] for key in ("TERM", "TERM_PROGRAM", "COLORTERM", "LANG") if key in os.environ}
    return {
        **env, "HOME": str(view), "PATH": "/usr/bin:/bin",
        "KB_CHROME": config["chrome"], "KB_CHROME_ARGS": CHROME_FLAGS,
    }


def private_path(path, kind, mode):
    info = path.lstat()
    if not kind(info.st_mode) or info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) != mode:
        raise ValueError(f"Expected private local path {path} with mode {mode:04o}.")


def page(config, presenter):
    binding = config["binding"]
    if discover(config, presenter) != binding:
        raise ValueError("Rex owner binding changed. Reopen the view for the intended owner.")
    replay = owner_request(config, {"op": "replay", "cursor": 0})
    turns = replay.get("turns") if isinstance(replay, dict) else None
    if (
        not isinstance(turns, list) or replay.get("cursor") != len(turns)
        or not all(isinstance(turn, dict) and isinstance(turn.get("prompt"), str)
                   and isinstance(turn.get("reply"), str) for turn in turns)
    ):
        raise ValueError("Invalid completed-turn replay.")
    if discover(config, presenter) != binding:
        raise ValueError("Rex owner binding changed during replay.")
    articles = []
    for turn in turns:
        for role, field in (("You", "prompt"), ("Assistant", "reply")):
            articles.append(f'<article class="{field}"><h2>{role}</h2><p>{html.escape(turn[field])}</p></article>')
    messages = "\n".join(articles) or '<p class="empty">No completed turns yet.</p>'
    return f"""<!doctype html>
<html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<title>Rat · Read-only conversation</title>
<style>{(HERE / 'chat.css').read_text()}</style>
<header><h1>Rat</h1><span>Read-only</span></header>
<main aria-label="Completed turns">{messages}</main>
</html>
"""


def write_page(view, contents):
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=view, delete=False) as temp:
        try:
            temp.write(contents)
            temp.close()
            os.replace(temp.name, view / "chat.html")
        finally:
            Path(temp.name).unlink(missing_ok=True)


def open_view(args):
    view = args.view.resolve()
    if len(os.fsencode(view / ".kittybrowser" / f"kb-{NAME}.sock")) > 103:
        raise ValueError("Use a shorter absolute view path, for example under /tmp.")
    if output([args.kb, "--version"], env={"PATH": "/usr/bin:/bin"}).strip() != "kb 0.3.0":
        raise ValueError("Expected a verified KittyBrowser v0.3.0 executable.")
    if not args.chrome.is_file() or not os.access(args.chrome, os.X_OK):
        raise ValueError("Supply the installed Chrome executable.")
    presenter = current_block()
    config = {key: str(getattr(args, key)) for key in ("owner", "state", "kb", "chrome")}
    config["binding"] = discover(config, presenter)
    contents = page(config, presenter)
    view.mkdir(mode=0o700)
    try:
        (view / "view.json").write_text(json.dumps(config), encoding="utf-8")
        write_page(view, contents)
        command = shlex.join([sys.executable, str(HERE / "presenter.py"), "refresh", str(view)])
        print(f"Refresh from another block in this Rex session:\n  {command}", flush=True)
        return subprocess.run(
            [args.kb, "--name", NAME, "--scale", "1", (view / "chat.html").as_uri()],
            env=browser_environment(view, config),
        ).returncode
    finally:
        shutil.rmtree(view)


def refresh_view(args):
    private_path(args.view, stat.S_ISDIR, 0o700)
    view = args.view.resolve()
    socket_dir = view / ".kittybrowser"
    socket = socket_dir / f"kb-{NAME}.sock"
    private_path(socket_dir, stat.S_ISDIR, 0o700)
    private_path(socket, stat.S_ISSOCK, 0o600)
    with (view / "view.json").open(encoding="utf-8") as record:
        fcntl.flock(record, fcntl.LOCK_EX | fcntl.LOCK_NB)
        config = json.load(record)
        contents = page(config, current_block())
        write_page(view, contents)
        output([config["kb"], "ctl", "-i", NAME, "open", view / "chat.html"],
               env=browser_environment(view, config))
    print("Rat view refreshed.")
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    launch = commands.add_parser("open", help="create a private view directory and open the browser here")
    for name in ("view", "owner", "state", "kb", "chrome"):
        launch.add_argument(name, type=absolute)
    refresh = commands.add_parser("refresh", help="replay completed turns into an existing view")
    refresh.add_argument("view", type=absolute)
    args = parser.parse_args()
    try:
        return open_view(args) if args.command == "open" else refresh_view(args)
    except (OSError, ValueError, subprocess.TimeoutExpired) as error:
        print(f"Rat KittyBrowser: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
