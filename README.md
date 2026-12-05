# Rat

**Native Mac chat for coding agents in Rex.**

Start a conversation, follow your agent’s work, and jump back to its original terminal. Rat presents the chat, Rex owns the terminal session, and [Agent Client Protocol (ACP)](https://agentclientprotocol.com/) connects the agent. Closing Rat leaves the Rex session running.

![Rat’s macOS conversation with a streamed reply and a tool permission card](docs/screenshots/native-approval.png)

[See the full screenshot sequence](docs/screenshots/README.md) from a synthetic Rex session, including streaming, Stop, and reattachment.

## Quick start on macOS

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

## Choose an in-pane renderer

Use a [Rat pane configuration](docs/REX-PANES.md) with `"presentation": "html"` and the absolute paths to your installed tools and agent. Then run:

```sh
./scripts/setup.sh --pane-config "$HOME/.config/rat/pane.json"
```

From a local Rex terminal in your project, run `./scripts/rat-pane new /absolute/unused/chat-state` using the checkout’s launcher path. To reattach, use `open` with the same path in the owner’s Rex session. `terminal-app` is a separate configuration choice with a native host verification gate.

![HTML chat viewport from KittyBrowser showing streamed text, approval choices, and Stop](docs/screenshots/html-permission.png)

## Where Rat runs

| Surface | What you can do | Requirements and status |
| --- | --- | --- |
| **Standalone Mac app** | Start and reopen Rex-owned ACP chats, stream replies, review tool approvals, Stop a turn, and focus the original terminal | Supported by the macOS source build. The native flow is exercised with a deterministic Rex fixture. |
| **SwiftUI in a Rex pane** | Native `terminal-app` integration | Configuration accepts this choice. Launch is blocked pending verified host binding. |
| **HTML in KittyBrowser** | Compose, stream replies, approve or reject tools, and Stop in the same pane | Opt-in on macOS. Bring Python 3.9+, Chrome, and KittyBrowser v0.3.0. [HTML presenter](experiments/kittybrowser/HTML.md) |
| **Terminal UI** | Interact with an ACP owner using terminal controls | Separate optional text interface. [Terminal presenter](experiments/kittybrowser/TERMINAL.md) |
| **Linux** | Run the Rust ACP core and its tests | No native Rat app. Use Cargo with the [core fixture instructions](rust/rat-core/README.md). |

## Build and distribution

The source build produces a local development app. From a clean checkout, build with ACP, then run `./scripts/archive-local-app.sh dist/Rat.app` to produce a ZIP, SHA-256 checksum, and signature report. The [release preflight](docs/RELEASE-PREFLIGHT.md) covers exact-revision verification, Developer ID signing, notarization, and clean-Mac checks for distribution.

[Verification commands](docs/RELEASE-PREFLIGHT.md#verify-the-candidate) · [Third-party dependencies and licenses](docs/THIRD-PARTY.md)
