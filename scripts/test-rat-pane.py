import json
from pathlib import Path
import runpy
import sys
import tempfile
import unittest
from unittest.mock import patch


command = runpy.run_path(str(Path(__file__).with_name("rat-pane")))["command"]


class PaneConfigTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix="rat pane config ")
        self.addCleanup(directory.cleanup)
        self.directory = Path(directory.name)
        self.config = self.directory / "pane.json"
        self.kb = self.program("kb", "printf 'kb 0.3.0\\n'")
        self.chrome = self.program("chrome", "exit 99")
        self.agent = self.program("agent", "exit 99")
        self.owner = self.program("owner", "exit 99")
        self.values = {
            "presentation": "html", "kb": self.kb, "chrome": self.chrome,
            "agent": [self.agent, "", "$(literal)", "two words"], "owner": self.owner,
        }
        platform = patch.object(sys, "platform", "darwin")
        self.addCleanup(platform.stop)
        platform.start()
        rex = patch("shutil.which", return_value="/fixture/rex")
        self.addCleanup(rex.stop)
        rex.start()

    def program(self, name, body):
        path = self.directory / name
        path.write_text("#!/bin/sh\n" + body + "\n", encoding="utf-8")
        path.chmod(0o700)
        return str(path)

    def select(self, action="doctor", state=None, **values):
        self.config.write_text(json.dumps(self.values | values), encoding="utf-8")
        return command(self.config, action, state)

    def test_html_new_preserves_argv(self):
        state = str(self.directory / "new state")
        argv = self.select("new", state)
        self.assertTrue(argv[1].endswith("/experiments/kittybrowser/html_chat.py"))
        self.assertEqual(argv[2:], [
            "--presentation", "html", "--kb", self.kb, "--chrome", self.chrome, "new",
            state, self.owner, self.agent, "", "$(literal)", "two words",
        ])

    def test_html_open_does_not_need_owner_or_agent_executables(self):
        state = str(self.directory / "open state")
        self.assertEqual(self.select("open", state, owner="/missing", agent=[])[-2:], ["open", state])

    def test_missing_html_dependency_and_wrong_pin(self):
        with self.assertRaisesRegex(ValueError, "kb .*missing"):
            self.select(kb="/missing")
        with self.assertRaisesRegex(ValueError, "KittyBrowser v0.3.0"):
            self.select(kb=self.program("wrong kb", "printf 'kb 9.0.0\\n'"))
        with self.assertRaisesRegex(ValueError, "chrome is missing"):
            self.select(chrome="/missing")
        with patch("shutil.which", return_value=None):
            with self.assertRaisesRegex(ValueError, "Rex CLI on PATH"):
                self.select()

    def test_terminal_app_missing_then_unverified(self):
        self.values = {"presentation": "terminal-app"}
        with self.assertRaisesRegex(ValueError, "terminal_app is missing"):
            self.select(terminal_app="/missing")
        for action in ("doctor", "new", "open"):
            with self.assertRaisesRegex(ValueError, "verified native Rex window binding"):
                self.select(action, terminal_app=self.program("terminal-app", "exit 99"))

    def test_reject_implicit_or_unknown_renderer_and_duplicate_config(self):
        for presentation in (None, "tui", "HTML"):
            with self.assertRaisesRegex(ValueError, "html or terminal-app"):
                self.select(presentation=presentation)
        self.config.write_text('{"presentation":"html","presentation":"terminal-app"}')
        with self.assertRaisesRegex(ValueError, "Duplicate config key"):
            command(self.config, "doctor", None)


if __name__ == "__main__":
    unittest.main()
