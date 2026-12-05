# Rat panes in Rex

## Configure HTML

Create a private JSON file at `~/.config/rat/pane.json` (or `$XDG_CONFIG_HOME/rat/pane.json`). Use absolute executable paths and keep credentials out of the agent arguments.

```json
{
  "presentation": "html",
  "kb": "/absolute/path/to/kb",
  "chrome": "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
  "agent": ["/absolute/path/to/opencode", "acp"]
}
```

Bring a local macOS Rex installation, Python 3.9+, Chrome, and a checksum-verified KittyBrowser v0.3.0. The default owner is the executable inside the checkout’s `dist/Rat.app`. Set `owner` to an absolute executable path to use a separately built owner. Use the chosen agent’s ACP arguments. [HTML presenter and verification](../experiments/kittybrowser/HTML.md)

From the Rat checkout, run `./scripts/setup.sh --pane-config "$HOME/.config/rat/pane.json"`. This builds the local ACP bundle and runs the dependency doctor. It leaves Rex configuration alone and starts no pane or agent. Use `./scripts/rat-pane --config /absolute/path/to/pane.json doctor` to check dependencies without rebuilding. The HTML host checks the exact Rex binding at launch.

## Start or reattach

In the target project’s local Rex terminal, run the launcher with a short unused absolute state path. Its parent directory must exist.

```sh
/absolute/path/to/rat/scripts/rat-pane new /absolute/unused/chat-state
```

For `open`, use the same path from a separate terminal block in the owner’s Rex session. The optional `--config FILE` argument goes before `new` or `open`. Closing the presenter leaves the owner running.

## Add optional Rex actions

Put [rat_pane.lua](../rex/rat_pane.lua) beside the target server’s `init.lua`. In that config, register the actions with absolute paths:

```lua
require("rat_pane") {
  python = "/absolute/path/to/python3",
  launcher = "/absolute/path/to/rat/scripts/rat-pane",
  config = "/absolute/path/to/pane.json",
}
```

Validate that file with `rex config check /absolute/path/to/init.lua`. The actions **Rat: New ACP Pane** and **Rat: Reopen ACP Pane** open a split beside the selected local terminal and take an absolute `state` argument. For example, from the anchor pane run `rex do rat_pane_new state=/absolute/unused/chat-state`. Use the direct launcher when you need to choose the project working directory explicitly.

## Select terminal-app

Use `{"presentation":"terminal-app","terminal_app":"/absolute/path/to/terminal-app"}` to select SwiftUI in a Rex pane. The doctor checks the executable, then reports the native launch gate. The native adapter is developed separately and needs verified identity for the exact Rex host window before this checkout can launch it. There is no automatic renderer substitution. The [standalone app](NATIVE-ACP.md) and the optional terminal interface keep their own entry points.
