# Rat’s SwiftUI panel adapter for terminal-app

This adapter prepares New and exact Reopen requests for Rat’s production SwiftUI ACP view. The launcher currently refuses to start an interactive host. The installed Rex client and server have no verified contract for identifying the native macOS window containing a given Rex block. This adapter is independent of Rat’s TUI and HTML presenter.

## Contained checks

```sh
swift test -Xswiftc -warnings-as-errors --filter TerminalAppPanelTests
swift build
scripts/test-terminal-app-panel.sh "$(swift build --show-bin-path)/Rat"
experiments/terminal-app-host/test-new-instance.sh /path/to/pinned/terminal-app
```

The Rex test starts a private server and checks two logical tabs, the failed native binding gate, and independent launch plans from two sessions. It expects zero app clients and never invokes terminal-app. The separate Launch Services fixture starts two instances of one windowless test bundle and checks their PIDs and distinct arguments. It never opens or captures a window.

Run the live Rex dispatch probe and the two-owner integration with a locally built, trusted owner executable:

```sh
python3 experiments/terminal-app-host/test-rex-focus-dispatch.py
RAT_TEST_OWNER="/absolute/path/to/rat-rex-owner" \
  RAT_TEST_PYTHON="$(command -v python3)" \
  swift test -Xswiftc -warnings-as-errors --filter TerminalAppPanelIntegrationTests
```

The dispatch probe uses real Rex PTYs. An explicit block ID reaches only its own terminal, and a block ID from another session is rejected. After the logical focus moves and the session revision changes, the same API still accepts a key for the original block. The installed `block.event` schema has only `session_id`, `block_id`, and `event`, so callers cannot give it an expected focus generation or native window. This test deliberately exercises stale delivery only in its private fixture. [Rex input event API](https://www.superlogical.com/rex/docs/reference/api#blockevent)

The same fixture then gives one dispatcher exclusive responsibility for selecting its two logical windows. Inside one lock, each dispatch compares the server instance, session, window, block, and Rex session revision before sending a real key to the matching PTY. It checks retargeting, focus returning with a newer revision, forged bindings, and a concurrent retarget held outside the transaction. The lock only protects participants in this fixture. A normal Rex GUI or another Rex connection could change focus outside it. Production needs this check inside a first-party client or server dispatch operation, with authoritative native window evidence. Rex documents serialization per connection and does not expose this transaction through `block.event` or `client.key`. [Rex server API](https://www.superlogical.com/rex/docs/reference/api#clientkey)

The two-owner test starts two real Rust owners behind a private Rex server. The deterministic agents deliberately return the same ACP ID. Exact reopening still routes each prompt and replay to its own owner. Restarting the first owner in its original Rex block produces exactly one ACP `session/resume` and preserves its transcript. The second owner stays live, and each audit records exactly one `session/new`. These checks exercise the owner transport. GUI input and rendering remain unverified.

## Test-only configuration

The Rex module `rex/rat_terminal_app.lua` takes two absolute paths. Put it beside the **disposable server’s** `init.lua` to try the guarded actions.

```lua
require("rat_terminal_app") {
  rat = "/absolute/path/to/Rat.app/Contents/MacOS/Rat",
  panel_config = "/absolute/path/to/panel.json",
}
```

Use a private JSON file with explicit paths and a short Unix socket and owner root.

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

`ownerBinary`, `agent`, and `workingDirectory` are required to plan New. Keep credentials out of agent arguments and the JSON. The existing Rust owner creates sessions and stores state through its current contract.

Run `"$rat" terminal-app-doctor "$panel_config"` in the disposable pane to check local socket membership, executable, and nonprompting permission preflights. `"$rat" terminal-app-plan "$panel_config" new` prints the proposed arguments without launching anything. For Reopen, use `terminal-app-plan "$panel_config" reopen "$owner_name" "$owner_session" "$owner_block" "$acp_id"`. When opened by a verified host in the future, the scene reuses `OwnerConversationView` and requires all four identifiers to match a single owner on the configured endpoint. Read live IDs with `rat-rex-owner "$owner_directory" discover`. The planned host command is a diagnostic receipt.

## What prevents native hosting

The installed Rex server returns the active logical tab, focused block, and layout. It supplies no Core Graphics window number or native focus binding for that tab. A Unix client's process identity alone cannot distinguish two windows belonging to the same Rex app. There is also no verified disposable native client profile on this host which remains attached exclusively to the private socket. [Rex session API](https://www.superlogical.com/rex/docs/reference/api#sessionview)

At pinned upstream commit `93125b1fa8da104157c079d5d51211862f9ed689`, `HostTerminal.window()` takes the first eligible Rex window by owner name. `InputTap.calibrate` can replace the host window and PID after launch, and keyboard routing checks process focus. `--window` selects the **target app’s** window. `--no-virtual-display` still starts the input tap and keeps the same host-window discovery. Passing a CG window ID by hand would not establish that it belongs to the Rex block. [Pinned terminal-app source](https://github.com/frkcn/terminal-app/tree/93125b1fa8da104157c079d5d51211862f9ed689/Sources/terminal-app)

The independent `experiments/terminal-app-host/new-instance.patch` uses Launch Services to launch the exact app bundle in a fresh process. It selects one exact title in that process and rejects duplicate target titles. It deliberately leaves the unsafe upstream Rex host-selection and input paths outside the patch. There is currently no supported terminal-app command for switching two native Rat views in one Rex pane. The two-process fixture establishes separate process arguments only. [Apple’s new-instance API](https://developer.apple.com/documentation/appkit/nsworkspace/openconfiguration/createsnewapplicationinstance)

The minimum condition for real pixels is a disposable native client with a trusted bridge from the Rex server instance, session, tab, and block to the native Rex PID and CG window ID. For interactive use the bridge must also supply current exact window and pane focus. A scoped host must stop routing on mismatch or focus loss, with no fallback to another window or process and no system-wide interception. Only after that binding is verified may a window-only demo capture the exact owned target.

Future native acceptance cases for that bridge:

| Fixture | Required result |
| --- | --- |
| Two Rex windows under the same PID, exact bridge and focus for one | Only the specified native window and Rex block accept events. |
| Duplicate candidates, stale/recycled window ID, missing focus, or another socket/client | Refuse before capture or interception. |
| Same PID but focus moves to the other window or block | Input immediately stops on the original pane. Rebinding requires fresh proof. |
| Two target Rat processes with different owners | Each pane receives only its own target PID and exact window title. |
| Capture-only run | Capture the one verified native window. No event tap, activation, desktop capture, or permission change. |

## Resume the native acceptance test

Use a dedicated macOS GUI login on a test machine or an approved disposable macOS guest. Install the vendor-signed Rex app there and let it start its own local server. Its default socket is separate from the everyday account’s socket. Keep Tailscale, synced hosts, and the everyday account’s credentials out of the fixture. Use the clean login’s **Developer → Local API** screen to read its local socket, then use `rex --autostart=false -S "$endpoint" whoami --json` to record and verify the server instance. Require `rex --autostart=false -S "$endpoint" client ls --json` to show only the intended native app client among app clients. [Mac settings](https://www.superlogical.com/rex/docs/reference/mac-settings)

In the isolated client, create a dedicated native window using the app’s **New Window** action and select the disposable tab. On that verified socket, rename only the fixture tab with `rex --autostart=false -S "$endpoint" window rename -s "$session" "$tab" "$marker"`, where the marker is a fresh UUID with a fixture prefix. Compare that tab’s ID, label, and focused block with `session inspect --json`. The contained test verifies this logical step. The public API defines this as a tab label and does not specify a corresponding WindowServer title. [Rex CLI tab rename](https://www.superlogical.com/rex/docs/reference/cli) · [Mac actions](https://www.superlogical.com/rex/docs/reference/mac-actions)

With existing Screen Recording access, query on-screen layer-zero window metadata filtered first by the isolated client’s process identity. Look for a unique exact marker in the native window title. Switch to a second disposable tab or window and verify the first candidate no longer represents the active tab. A title match can corroborate ownership for a window-only screenshot. If the title is absent, ambiguous, or stale, stop before capture. A live input bridge still needs an atomic Rex client operation that validates the current block and native window while dispatching. A title check followed by posting an OS event would leave a race when focus changes between those steps.

Run `python3 experiments/terminal-app-host/test-input-contract.py` to exercise that contract against an in-memory client. The test covers unrelated windows under the same process, reused window numbers, foreign clients, ambiguous bindings, and focus loss and return. It sends zero macOS input events.

The vendor’s [Rex Discord](https://www.superlogical.com/rex/docs/community/discord) is a public contact surface, and its [Community MCP](https://www.superlogical.com/rex/docs/community/community-mcp) can read prior discussions with membership and Discord OAuth. The remaining question for the vendor is whether a supported macOS client profile can connect exclusively to a disposable socket and whether the client can expose an authoritative logical-tab-to-native-window association and atomically validate block focus when forwarding input.
