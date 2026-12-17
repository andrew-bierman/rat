#!/usr/bin/env python3
"""A native Rex pane for one local Rat owner. Requires macOS and Python 3."""
import argparse
import curses
import json
import os
from pathlib import Path
from queue import Empty, Queue
from socket import SHUT_WR
import subprocess
import sys
import textwrap
from threading import Thread
import time
import unicodedata

from presenter import MAX_REQUEST, ORIGIN, absolute, connected_binding, current_block, owner_connection


FAILURES = (OSError, ValueError, subprocess.SubprocessError)
PERMISSION_LABELS = {
    "allow_once": "Allow once", "allow_always": "Always allow",
    "reject_once": "Reject once", "reject_always": "Always reject",
}


class Owner:
    request_limit = MAX_REQUEST

    def __init__(self, state, location):
        self.config = {"state": str(state.resolve(strict=True))}
        self.location = location
        self.binding, self.instance = connected_binding(self.config, location)

    def call(self, operation, **fields):
        request = json.dumps({"op": operation, **fields}, ensure_ascii=False).encode("utf-8")
        if len(request) > self.request_limit:
            raise ValueError("Prompt exceeds the owner request limit.")
        with owner_connection(self.config["state"], self.instance) as (stream, _):
            stream.sendall(request)
            stream.shutdown(SHUT_WR)
            stream.settimeout(130 if operation == "submit" else 1)
            with stream.makefile("rb") as response:
                data = response.read(RESPONSE_LIMIT + 1)
            if len(data) > RESPONSE_LIMIT:
                raise ValueError("Owner response exceeds the pane limit.")
        envelope = json.loads(data)
        if not isinstance(envelope, dict):
            raise ValueError("Invalid owner response.")
        return envelope

    def read(self, operation, **fields):
        result = self.call(operation, **fields).get("result")
        if not isinstance(result, dict):
            raise ValueError("Owner could not provide the chat snapshot.")
        return result

    def mutate(self, operation, **fields):
        location = current_block()
        if any(location[key] != self.location[key] for key in (*ORIGIN, "block_id")):
            raise ValueError("Rex pane changed.")
        binding, _ = connected_binding(self.config, location, self.instance)
        if binding != self.binding:
            raise ValueError("Owner binding changed.")
        return self.call(operation, **fields)


# A whole replay is a snapshot. Bound it independently of small mutation requests.
RESPONSE_LIMIT = 8 * 1024 * 1024


def plain(text):
    return "".join(char if char == "\n" or not unicodedata.category(char).startswith("C") else "�"
                   for char in text)


def offered(turn):
    if not turn or not turn["active"] or turn["stopping"]:
        return []
    return [(turn["id"], permission["permission_id"], option["optionId"], PERMISSION_LABELS[option["kind"]],
             permission["tool_call"].get("title", "Tool permission"))
            for permission in turn["permissions"] for option in permission["options"]
            if option.get("kind") in PERMISSION_LABELS]


class Chat:
    def __init__(self, owner):
        self.owner = owner
        self.turn = None
        self.history = []
        self.cursor = 0
        self.draft = ""
        self.status = "Ready"
        self.pending_text = None
        self.submission_result = None
        self.uncertain = False
        self.replay_needed = True
        self.results = Queue(maxsize=1)
        self.controls_sent = set()
        self.scroll = 0
        self.offer_page = 0
        self.offer_turn = None
        self.offer_keys = []

    def poll(self):
        previous = self.turn
        self.turn = self.owner.read("events", cursor=0)["turn"]
        before = (previous["id"], previous["active"]) if previous else None
        after = (self.turn["id"], self.turn["active"]) if self.turn else None
        if before != after:
            self.replay_needed = True
            self.offer_page = 0
            if self.turn and self.turn.get("stop_reason") == "cancelled":
                self.status = "Stopped"
        if self.pending_text is not None:
            try:
                outcome = self.results.get_nowait()
            except Empty:
                pass
            else:
                self.pending_text = None
                self.replay_needed = True
                if isinstance(outcome.get("result"), dict) and type(outcome["result"].get("cursor")) is int:
                    self.submission_result = "complete"
                    self.status = "Turn complete"
                elif outcome.get("error") == "ACP turn cancelled":
                    self.submission_result = "stopped"
                    self.status = "Stopped"
                elif outcome.get("error") in (
                    "Invalid ACP attachment", "Invalid ACP prompt",
                    "Agent does not support embedded file context", "Agent does not support prompt images",
                ):
                    self.submission_result = "rejected"
                    self.status = "Owner rejected the attachment or message before sending."
                else:
                    self.submission_result = "uncertain"
                    self.uncertain = True
                    self.status = "Send unconfirmed. Check replay before reopening to send."
        if self.replay_needed and self.pending_text is None and not (self.turn and self.turn["active"]):
            replay = self.owner.read("replay", cursor=self.cursor)
            turns = replay["turns"]
            if replay["cursor"] != self.cursor + len(turns):
                raise ValueError("Invalid replay cursor.")
            self.history.extend(turns)
            self.cursor = replay["cursor"]
            self.replay_needed = bool(replay.get("more"))

    def send(self):
        if self.draft.strip() and self.send_prompt(self.draft):
            self.draft = ""

    def send_prompt(self, text, **fields):
        if self.pending_text is not None or self.uncertain or (self.turn and self.turn["active"]):
            return False
        self.pending_text = text
        self.submission_result = None
        self.scroll = 0
        self.status = "Sending…"

        def submit():
            try:
                result = self.owner.mutate("submit", text=text, **fields)
            except FAILURES:
                result = {}
            self.results.put(result)

        Thread(target=submit, daemon=True).start()
        return True

    def control(self, shown_turn, choice=None):
        if not shown_turn:
            return
        try:
            current = self.owner.read("events", cursor=0)["turn"]
        except FAILURES:
            self.status = "Could not verify the current turn. No action sent."
            return
        if not current or current["id"] != shown_turn["id"] or not current["active"] or current["stopping"]:
            return
        if choice is not None and choice not in offered(current):
            return

        # A choice or Stop is single-shot even when the IPC result was lost.
        key = (current["id"], choice[1] if choice else None)
        if key in self.controls_sent:
            return
        self.controls_sent.add(key)
        operation = "stop"
        fields = {"turn_id": current["id"]}
        if choice:
            operation = "select_permission"
            fields.update(permission_id=choice[1], option_id=choice[2])
        try:
            result = self.owner.mutate(operation, **fields)
        except FAILURES:
            result = {}
        if result.get("result") == {"queued": True}:
            self.status = "Permission response queued" if choice else "Stop requested"
        else:
            self.status = "Action unconfirmed. Wait for the owner update."

    def permission_slots(self):
        turn_id = self.turn["id"] if self.turn else None
        if self.offer_turn != turn_id:
            self.offer_turn = turn_id
            self.offer_keys.clear()
            self.offer_page = 0
        choices = {choice[:3]: choice for choice in offered(self.turn)}
        for key in choices:
            if key not in self.offer_keys:
                self.offer_keys.append(key)
        # Retain holes until this turn ends. A repeated key cannot move on to
        # the next permission after the owner removes the first one.
        return [choices.get(key) for key in self.offer_keys] if choices else []

    def draw(self, screen):
        screen.erase()
        height, width = screen.getmaxyx()
        if height < 10 or width < 32:
            screen.addnstr(0, 0, "Resize the pane (at least 32 × 10). F10 quits.", max(width - 1, 0))
            screen.refresh()
            return []
        available = width - 1

        def line(row, value, style=0):
            display = []
            remaining = available
            for char in plain(value).replace("\n", " "):
                cells = 0 if unicodedata.combining(char) else (2 if unicodedata.east_asian_width(char) in "WF" else 1)
                if cells > remaining:
                    break
                remaining -= cells
                display.append(char)
            screen.addstr(row, 0, "".join(display), style)

        def wrap(value):
            return [part for paragraph in plain(value).split("\n")
                    for part in textwrap.wrap(paragraph, available) or [""]]

        line(0, " Rat   " + self.owner.binding["acp_session_id"], curses.A_BOLD | curses.A_REVERSE)
        lines = []
        for turn in self.history:
            lines.extend(wrap("You  " + turn["prompt"]) + wrap("Rat  " + turn["reply"]) + [""])
        if self.pending_text is not None:
            lines.extend(wrap("You  " + self.pending_text))
        if self.turn and self.turn["active"]:
            events = self.turn["events"]
            reply = "".join(event["text"] for event in events if event["kind"] == "assistant_text")
            lines.extend(wrap("Rat  " + (reply or "Working…")))
            if self.turn.get("dropped"):
                lines.append("Earlier updates omitted. Completed reply appears after the turn.")
        options = self.permission_slots()
        size = min(6, max(1, height // 3))
        pages = max(1, (len(options) + size - 1) // size)
        self.offer_page %= pages
        start = self.offer_page * size
        choices = options[start:start + size]
        divider = height - 4 - len(choices)
        end = max(0, len(lines) - min(self.scroll, max(0, len(lines) - divider + 1)))
        for row, content in enumerate(lines[max(0, end - divider + 1):end], 1):
            line(row, content)
        for row, option in enumerate(choices, 1):
            if option:
                line(divider + row - 1, f" F{row} {option[3]} — {option[4]}", curses.A_BOLD)
        line(height - 4, " " + self.status)
        line(height - 3, " Prompt " + self.draft[-max(1, available - 9):], curses.A_REVERSE)
        line(height - 2, " F7 Send  •  F8 Stop  •  PgUp/PgDn  •  F10 Close")
        if choices:
            line(height - 1, f" Permission choices {self.offer_page + 1}/{pages}  •  Tab More")
        screen.refresh()
        return choices

    def run(self, screen):
        screen.timeout(100)
        try:
            curses.curs_set(0)
        except curses.error:
            pass
        next_poll = 0
        while True:
            if time.monotonic() >= next_poll:
                try:
                    self.poll()
                except FAILURES:
                    self.turn = None
                    self.uncertain = True
                    self.status = "Owner unavailable. Check the owner and reopen this pane."
                next_poll = time.monotonic() + 0.15
            choices = self.draw(screen)
            try:
                key = screen.get_wch()
            except curses.error:
                continue
            if key == curses.KEY_F10:
                return
            if key == curses.KEY_F8:
                self.control(self.turn)
            elif isinstance(key, int) and curses.KEY_F1 <= key < curses.KEY_F1 + len(choices):
                choice = choices[key - curses.KEY_F1]
                if choice is not None:
                    self.control(self.turn, choice)
            elif key == "\t":
                self.offer_page += 1
            elif key == curses.KEY_F7:
                self.send()
            elif key in ("\b", "\x7f", curses.KEY_BACKSPACE):
                self.draft = self.draft[:-1]
            elif key in (curses.KEY_PPAGE, curses.KEY_NPAGE):
                self.scroll = max(0, self.scroll + (5 if key == curses.KEY_PPAGE else -5))
            elif isinstance(key, str) and key.isprintable() and len(self.draft) < 10000:
                self.draft += key


def owner_block(args, location):
    rex = ["rex", "--autostart=false", "--timeout", "5s", "-S", location["endpoint"]]
    command = [sys.executable, str(Path(__file__).resolve()), "_owner", str(args.state),
               str(args.owner), *args.agent]
    result = subprocess.run([*rex, "run", "-s", location["session_id"], "--focus=false",
                             "--label", "Rat owner", "-c", os.getcwd(), "--shell=none", "--json", "--", *command],
                            capture_output=True, text=True, check=True, timeout=8)
    block, = json.loads(result.stdout)["block_ids"]
    return block


def serve(args):
    # Rex keeps this block, so an explicit Resume runs from the original origin.
    current_block()
    command = [args.owner, args.state]
    invocation = [*command, "create", *args.agent]
    while True:
        try:
            status = subprocess.run(invocation).returncode
        except KeyboardInterrupt:
            status = 130
        if status and not (args.state / "launch.json").is_file():
            return status
        if input("Owner ended. Type resume to reattach here, or press Enter to close: ") != "resume":
            break
        invocation = [*command, "resume"]
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    for action in ("new", "open", "_owner"):
        item = commands.add_parser(action)
        item.add_argument("state", type=absolute)
        if action != "open":
            item.add_argument("owner", type=absolute)
            item.add_argument("agent", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    if sys.platform not in ("darwin", "linux") or not sys.stdin.isatty() or not sys.stdout.isatty():
        parser.error("Run in a local Rex terminal pane.")
    try:
        if args.action != "open" and (not args.agent or not Path(args.agent[0]).is_absolute()):
            raise ValueError("Supply an absolute ACP executable followed by its arguments.")
        if args.action == "_owner":
            return serve(args)
        location = current_block()
        if args.action == "new":
            if args.state.exists() or args.state.is_symlink():
                raise ValueError("New requires an unused owner state path. Use open for an existing chat.")
            block = owner_block(args, location)
            deadline = time.monotonic() + 10
            while True:
                try:
                    owner = Owner(args.state, location)
                except FAILURES:
                    if time.monotonic() >= deadline:
                        raise ValueError(f"Owner did not become ready. Check Rex block {block}.") from None
                    time.sleep(0.1)
                    continue
                if owner.binding["rex"]["block_id"] != block:
                    raise ValueError("A different Rex block owns this path.")
                break
        else:
            owner = Owner(args.state, location)
        curses.wrapper(Chat(owner).run)
        return 0
    except (EOFError, KeyboardInterrupt):
        return 130
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"Rat: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
