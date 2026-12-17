# rex-chat

Chat with your coding agent without giving up its terminal. `rex-chat` renders the conversation (streamed replies, tool approval cards, Stop, and Focus original terminal) while Rex owns the real terminal session over the [Agent Client Protocol (ACP)](https://agentclientprotocol.com/). Close the chat and the Rex session keeps running; reopen it to resume where you left off.

The macOS desktop bundle is still named `Rat.app` and the standalone Rust ACP owner binary is `rat-rex-owner`.

![rex-chat on macOS: a streamed reply and a tool permission card](docs/screenshots/native-approval.png)

## Install Rex plugin & CLI (Linux & macOS)

You need Rust 1.89+, Bun, Rex, and an ACP agent (`opencode`, `claude`, `codex`, or `agy`). From a checkout:

```sh
./scripts/install-local.sh
```

This builds `rat-rex-owner`, `rat-chat-web`, and `rat-chat`, installs `rat-rex-owner`, `rat-chat`, `rex-chat`, and `pixel-app.cjs` into `~/.local/bin`, and bootstraps the PixelGUI runtime. Load the plugin in `~/.config/rex/init.lua` and invoke `rex_chat` (focus-aware picker), `rex_chat_new`, or `rex_chat_open`. See [docs/PIXEL_CHAT.md](docs/PIXEL_CHAT.md) for Amber setup.

## Install native macOS app (macOS 14+, Apple silicon)

The current signed and notarized macOS build is `v0.1.0`. You need Rex and an ACP agent on `PATH`.

```sh
curl -fsSL https://raw.githubusercontent.com/andrew-bierman/rex-chat/main/scripts/install.sh | /bin/bash
```

This installs `~/Applications/Rat.app` after verifying its checksum, Developer ID signature, and notarization without `sudo`. Intel Macs aren't supported. Pass `-s -- upgrade`, `-s -- rollback`, or `-s -- uninstall` after `/bin/bash` to maintain or remove it.

## Build from source (macOS app & multi-session service)

```sh
./scripts/setup.sh --with-acp
./scripts/launch-acp.sh -- "$(command -v opencode)" acp
```

Click **New Conversation** or press `Cmd-N` to start a chat with the configured agent. Setup and troubleshooting: [docs/NATIVE-ACP.md](docs/NATIVE-ACP.md). Screenshot walkthrough: [docs/screenshots/README.md](docs/screenshots/README.md). Release preflight and licenses: [docs/RELEASE-PREFLIGHT.md](docs/RELEASE-PREFLIGHT.md), [docs/THIRD-PARTY.md](docs/THIRD-PARTY.md).

For remote native clients, `rat-service` exposes a multi-session `/v1/*` HTTP+SSE API over Tailscale Serve — see [docs/HTTP-API.md](docs/HTTP-API.md).

## Experimental: Python terminal & KittyBrowser presenters

`rat-rex-owner` also works on Linux and macOS with the Python presenters in [experiments/kittybrowser/](experiments/kittybrowser/README.md) (HTML chat in KittyBrowser and a terminal UI). Build `rat-rex-owner` from source with Cargo.

## License

MIT
