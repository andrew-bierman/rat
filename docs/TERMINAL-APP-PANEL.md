# Rat SwiftUI panel in Rex

The optional `terminal-app` adapter opens Rat’s native ACP conversation view in a Rex split. It has its own Rex actions and configuration. The existing TUI, standalone Rat launcher, and HTML presenter use their usual entry points.

## Enable the adapter

Use a local macOS Rex server, a Rat.app built with the reviewed ACP owner, and a trusted build of [frkcn/terminal-app at the tested source revision](https://github.com/frkcn/terminal-app/tree/93125b1fa8da104157c079d5d51211862f9ed689). Use absolute paths in a private JSON file. For a test, use a short disposable owner root and a Unix socket in the test directory.

```json
{
  "terminalApp": "/absolute/path/to/terminal-app",
  "rex": "/absolute/path/to/rex",
  "endpoint": "unix:///private/tmp/rat-test/rex.sock",
  "ownerRoot": "/private/tmp/rat-test/owners",
  "ownerBinary": "/absolute/path/to/Rat.app/Contents/MacOS/rat-rex-owner",
  "agent": ["/absolute/path/to/trusted-acp-agent", "argument"],
  "workingDirectory": "/absolute/path/to/workspace"
}
```

`ownerBinary`, `agent`, and `workingDirectory` are required for New. Keep credentials out of the JSON and agent arguments. The Rust owner retains its existing launch and state contract.

Put [rat_terminal_app.lua](../rex/rat_terminal_app.lua) beside the target server’s `init.lua` and add:

```lua
require("rat_terminal_app") {
  rat = "/absolute/path/to/Rat.app/Contents/MacOS/Rat",
  panel_config = "/absolute/path/to/panel.json",
}
```

Validate with `rex config check /absolute/path/to/init.lua`. For an already running test server, reload with `rex --autostart=false -S "$endpoint" config reload`. In a terminal pane on the same server, run the launcher’s nonprompting preflight:

```sh
"$rat" terminal-app-doctor "$panel_config"
```

This checks the configured executable, the invoking pane on the exact socket, and the launcher’s current Accessibility and Screen Recording access. It does not run the upstream doctor or grant permissions. Stream creation and input forwarding still depend on permissions for the host process itself.

## New and reopen

- **New**. Run **Rat: New SwiftUI ACP Panel** in the Rex command palette, or run `rex --autostart=false -S "$endpoint" do -s "$anchor_session" -b "$anchor_block" rat_terminal_app_new`. Rat opens a split and the production SwiftUI view starts one ACP owner using the existing `OwnerClient.create` path.
- **Reopen**. Obtain the live Rex session ID, block ID, and ACP ID with `rat-rex-owner "$owner_directory" discover`. Pass those exact values and the owner directory’s basename to the adapter. The anchor can be any local terminal in which to place the split. Rat requires a unique matching owner on the configured endpoint and does not create an ACP session when reopening fails.

```sh
rex --autostart=false -S "$endpoint" do -s "$anchor_session" -b "$anchor_block" \
  rat_terminal_app_reopen owner="$owner_name" session="$owner_session" \
  block="$owner_block" acp="$acp_id"
```

Only one panel can launch per Rat bundle at a time. Quit any existing Rat window before New or Reopen. The launcher supplies terminal-app with a per-launch window title and `--keep-running`, so terminal-app cannot terminate a Rat application while resolving the target window. Quit the Rat application after closing the panel to reopen it from a new split. The owner runs in its own Rex terminal and survives closing the presenter.

## Verify in isolation

```sh
swift test -Xswiftc -warnings-as-errors --filter TerminalAppPanelTests
swift build
scripts/test-terminal-app-panel.sh "$(swift build --show-bin-path)/Rat"
```

The integration check starts a separate Rex server with a private socket and a throwaway config, stores no restored sessions, and uses an argument recorder in place of terminal-app. It exercises the installed Rex server’s real Lua action and split path, doctor failures, and the exact New and Reopen requests. It never launches a native GUI.

For live rendering, use an independently isolated macOS GUI profile with an already authorized terminal-app execution context and a Rex client attached only to the disposable server. The pinned host chooses the frontmost window owned by Rex by name when locating its terminal. It does not identify the Rex client window from the server endpoint. Verify that the isolated Rex window is the only candidate before invoking terminal-app. Keep captures confined to the owned native window ID. The isolated CLI fixture does not establish those GUI conditions.
