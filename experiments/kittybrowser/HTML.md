# Rat HTML chat in Rex

This opt-in macOS presenter opens an HTML chat in the current Rex pane using
KittyBrowser v0.3.0 and your installed Chrome. The composer, live reply, tool
status, Allow and Reject choices, and Stop are all part of that page. The Rust
owner stays in its dedicated block in the same Rex session. The earlier
read-only viewer and terminal presenter are also available.

## Start or reopen

Use Python 3.9 or later and the absolute paths to a checksum-verified
[KittyBrowser v0.3.0](https://github.com/graiz/KittyBrowser/releases/tag/v0.3.0),
an installed Chrome executable, and the Rat Rust owner. In a Rex pane with the
project as its working directory, give New a short, unused state path and an
ACP agent executable:

```sh
python3 /path/to/rat/experiments/kittybrowser/html_chat.py --presentation html --kb "$KB" --chrome "$CHROME" new "$STATE" "$OWNER" "$AGENT"
```

Pass any agent arguments after its absolute executable path. To reopen, use
the same command prefix with `open "$STATE"`. Open attaches to the existing
owner and never creates a chat. If the owner has exited, explicitly type
`resume` in the original launcher-created owner block before reopening.
The owner enforces the original Rex binding and ACP session identity.

Enter a message and press **Enter** or choose **Send**. Choose the displayed
ACP permission option or use **Stop** on an active turn. Close KittyBrowser
with **Ctrl+Q**. Closing the browser removes its private profile and does not
stop the owner. General agent questions are outside the current owner API.

## Local browser and IPC boundary

- The launcher binds an ephemeral HTTP port on IPv4 loopback only. It accepts
  one exact random `.localhost` host and port. A one-time capability is posted
  by a mode-0600 bootstrap file in the disposable profile. The capability is
  consumed and the file deleted immediately. The process arguments contain
  the file path only. The bridge does not log requests or credentials.
- The bootstrap POST accepts an opaque file origin only with the one-time
  capability. It sets a host-only, HttpOnly, Secure, SameSite=Strict cookie.
  Read and write API requests require the cookie, the exact Origin, same-origin
  Fetch Metadata, a fixed custom header, JSON POST, and an exact route.
  Static assets are pinned for the lifetime of the view. The bridge rejects
  proxy targets and CONNECT. A dedicated Chrome proxy configuration directs
  other web origins to that rejection path. KittyBrowser's own chrome still
  allows address entry. The Rat page has no external links, frames, navigation,
  or third-party resources. Its CSP permits only same-origin app assets and API.
- No browser eval is used. Provider text, tool names and ACP option labels go
  through text nodes. Rust remains the authority for offered choices and active
  turns. The existing pinned owner client verifies the Rex location, private
  socket and process identity before each mutation. Each accepted revision can
  be used only once. Unconfirmed actions are never retried automatically.

Rex's [terminal launch surface](https://www.superlogical.com/rex/docs/reference/cli)
starts the owner. The page consumes [Rat owner v1](../../rust/rat-core/README.md)
and its [ACP prompt turn](https://agentclientprotocol.com/protocol/v1/prompt-turn)
updates. The pinned KittyBrowser Chromium host uses a debugging pipe by default.
This launcher leaves TCP debugging off.

## Isolated verification

```sh
RAT_TEST_OWNER="$OWNER" RAT_TEST_KB="$KB" RAT_TEST_CHROME="$CHROME" \
  PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s experiments/kittybrowser -v
```

The test uses a Unix-only disposable Rex server, temporary HOME and work
directories, and a deterministic ACP fixture. It sends real pane keystrokes
to the isolated browser. To save PNGs from the scoped KittyBrowser control
socket, set `RAT_TEST_HTML_MEDIA` to an existing directory.
