# Rat

**Chat for coding agents in Rex — native macOS app (`Rat.app`) and cross-OS terminal-browser presenter (`experiments/kittybrowser/` + `rat-rex-owner`).**

Start a conversation, follow your agent’s work, and jump back to its original terminal. Rat presents the chat, Rex owns the terminal session, and [Agent Client Protocol (ACP)](https://agentclientprotocol.com/) connects the agent. Closing Rat leaves the Rex session running.

Rat ships two frontends on top of the shared Rust ACP owner (`rust/rat-core` → `rat-rex-owner`):

- **Native macOS (`Rat.app`)** — SwiftUI desktop app bundling `rat-rex-owner`.
- **Cross-OS terminal-browser (`experiments/kittybrowser/` + `rat-rex-owner`)** — Python presenters (HTML in KittyBrowser and a terminal UI) paired with the standalone `rat-rex-owner` binary on Linux and macOS.

![Rat’s macOS conversation with a streamed reply and a tool permission card](docs/screenshots/native-approval.png)

[See the full screenshot sequence](docs/screenshots/README.md) from a synthetic Rex session, including streaming, Stop, and reattachment.

## Install Rat on Apple silicon

On macOS 14 or later with Apple command line tools, quit Rat and run this command to install the signed, notarized v0.1.0 app in `~/Applications`. Keep Rex and an ACP agent on PATH for conversations.

```sh
curl -fsSL https://raw.githubusercontent.com/andrew-bierman/rat/main/scripts/install.sh | /bin/bash
```

Open `~/Applications/Rat.app` in Finder. The [installer](scripts/install.sh) checks the pinned release checksum, Developer ID, arm64 executable, notarization staple and Gatekeeper assessment. It never requests sudo. Intel builds are unavailable.

For maintenance, choose one command after quitting Rat. Upgrade follows the release pinned on main. Rollback consumes the previous copy. Uninstall removes both bundles and leaves conversation data alone.

```sh
curl -fsSL https://raw.githubusercontent.com/andrew-bierman/rat/main/scripts/install.sh | /bin/bash -s -- upgrade
curl -fsSL https://raw.githubusercontent.com/andrew-bierman/rat/main/scripts/install.sh | /bin/bash -s -- rollback
curl -fsSL https://raw.githubusercontent.com/andrew-bierman/rat/main/scripts/install.sh | /bin/bash -s -- uninstall
```

## Build from source on macOS

Bring **macOS 14+**, Apple developer tools with **Swift 5.9+**, **Rust and Cargo 1.89+**, a local **Rex** installation with its CLI, and an ACP agent. Run from the Rat checkout:

```sh
./scripts/setup.sh --with-acp
```

This builds and verifies the ad-hoc signed app and bundled owner at `dist/Rat.app`. For a first agent, try **OpenCode** if it is already installed and configured. Its documented ACP subcommand is `acp`. [OpenCode ACP setup](https://opencode.ai/docs/cli/acp/)

```sh
./scripts/launch-acp.sh -- "$(command -v opencode)" acp
```

Click **New Conversation** or press **⌘N**. Rex starts the agent in its own session. For another trusted ACP agent, pass its absolute executable path and its ACP arguments instead. Keep credentials out of arguments. To start in a different project, run the launcher by absolute path from that project. [Native ACP setup and troubleshooting](docs/NATIVE-ACP.md)

For a Swift-only development bundle, use `./scripts/setup.sh`. The [legacy Codex bridge](docs/LEGACY-CODEX.md) is an optional path for an existing Codex pane.

## Multi-Session Network Service (`rat-service` + Tailscale Serve)

For remote native clients (such as Canal AI on macOS and iOS/iPadOS), `rat-service` exposes a multi-session `/v1/*` HTTP + SSE API with persistent Bearer token auth and `--demo` mode:

```sh
# Print persistent host token & canal:// pairing URI
bun run --cwd packages/rat-chat src/service-cli.ts token --url https://<host>.<tailnet>.ts.net

# Start on loopback and expose over HTTPS via Tailscale Serve
bun run --cwd packages/rat-chat src/service-cli.ts start --port 7337
tailscale serve --bg http://127.0.0.1:7337
```

See [docs/HTTP-API.md](docs/HTTP-API.md) for the full v1 API specification.

## Cross-OS terminal-browser (`experiments/kittybrowser/` + `rat-rex-owner`)

On **Linux** and **macOS**, you can pair the standalone Rust ACP owner (`rat-rex-owner`) with the Python presenters in [`experiments/kittybrowser/`](experiments/kittybrowser/README.md).

Build `rat-rex-owner` from source (Rust 1.89+; `v0.1.0` only ships `Rat.zip` and `Rat.zip.sha256`, while future releases add standalone `rat-rex-owner-linux-x86_64.tar.gz` / `rat-rex-owner-darwin-arm64.tar.gz` archives):

```sh
cargo build --manifest-path rust/rat-core/Cargo.toml --locked --release --features acp-wire --bin rat-rex-owner
```

To run the in-pane HTML chat in KittyBrowser on macOS, use a [Rat pane configuration](docs/REX-PANES.md) with `"presentation": "html"` and the absolute paths to your installed tools and agent, then run:

```sh
./scripts/setup.sh --pane-config "$HOME/.config/rat/pane.json"
```

From a local Rex terminal in your project, run `./scripts/rat-pane new /absolute/unused/chat-state` using the checkout’s launcher path. To reattach, use `open` with the same path in the owner’s Rex session. You can also launch `experiments/kittybrowser/html_chat.py`, `experiments/kittybrowser/rex_chat.py`, or `experiments/kittybrowser/presenter.py` directly against `rat-rex-owner`. `terminal-app` is a separate configuration choice with a native host verification gate.

![HTML chat viewport from KittyBrowser showing streamed text, approval choices, and Stop](docs/screenshots/html-permission.png)

## Where Rat runs

| Surface | What you can do | Requirements and status |
| --- | --- | --- |
| **Standalone Mac app (`Rat.app`)** | Start and reopen Rex-owned ACP chats, stream replies, review tool approvals, Stop a turn, and focus the original terminal | Supported by the macOS source build and signed/notarized `Rat.zip` release. The native flow is exercised with a deterministic Rex fixture. |
| **SwiftUI in a Rex pane** | Native `terminal-app` integration | Configuration accepts this choice. Launch is blocked pending verified host binding. |
| **HTML in KittyBrowser** | Compose, stream replies, approve or reject tools, and Stop in the same pane | Cross-OS presenter suite in [`experiments/kittybrowser/`](experiments/kittybrowser/HTML.md). Bring Python 3.9+, Chrome, KittyBrowser v0.3.0, and `rat-rex-owner`. |
| **Terminal UI** | Interact with an ACP owner using terminal controls | Separate optional text interface in [`experiments/kittybrowser/`](experiments/kittybrowser/TERMINAL.md) paired with `rat-rex-owner`. |
| **Linux & macOS ACP owner (`rat-rex-owner`)** | Run the Rust ACP owner binary and cross-OS test suite | Build from source with Cargo via the [core instructions](rust/rat-core/README.md) (`v0.1.0` ships `Rat.zip` only; future releases add `linux-x86_64` and `darwin-arm64` archives). |

## Build and distribution

The source build produces a local development app on macOS (`./scripts/build-app.sh --with-acp`) or a standalone `rat-rex-owner` binary on Linux and macOS (`cargo build --manifest-path rust/rat-core/Cargo.toml --locked --release --features acp-wire --bin rat-rex-owner`). From a clean macOS checkout, run `./scripts/archive-local-app.sh dist/Rat.app` to produce a ZIP, SHA-256 checksum, and signature report. Release `v0.1.0` publishes signed and notarized macOS `Rat.zip` and `Rat.zip.sha256`; future tagged releases add `rat-rex-owner-darwin-arm64.tar.gz` and `rat-rex-owner-linux-x86_64.tar.gz` with SHA-256 checksums. The [release preflight](docs/RELEASE-PREFLIGHT.md) covers exact-revision verification, Developer ID signing, notarization, and clean-Mac checks for distribution.

[Verification commands](docs/RELEASE-PREFLIGHT.md#verify-the-candidate) · [Third-party dependencies and licenses](docs/THIRD-PARTY.md)

## End-to-end tests

Run `scripts/e2e` on Linux or macOS with Rust 1.89+, Python 3.11+, and `rex` on `PATH`.
It builds the owner and exercises recovery, attachments, tool permissions,
Stop and replay using a local ACP process and a live disposable Rex server (`RAT_TEST_REAL_REX=1`).
On macOS it also drives the curses chat with actual function keys in a
pseudo-terminal. No provider credentials or desktop needed.
Use a short XDG_CACHE_HOME if your home path approaches the Unix socket limit.

The E2E matrix checks both full and partial attachment support, including
rejection before an unsupported prompt reaches the agent. The macOS terminal
test reopens the chat between rejection, approval and Stop, then checks that
the same session accepts another prompt.

On pull requests and pushes to main, the Installer workflow launches the
pinned signed app in a fresh macOS account with Gatekeeper enabled. It runs
the installed owner against the deterministic ACP and Rex fixtures, checks
that an identical upgrade preserves the app, then uninstalls it. Real
OpenCode inference, the native Rex lifecycle, Finder quarantine and the
macOS 14 support floor still need their own [release receipts](docs/ROADMAP.md).
