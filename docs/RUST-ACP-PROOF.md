# Rat Rust session proof

This design record describes the original prototype. See the [owner reference](../rust/rat-core/README.md) and [native ACP guide](NATIVE-ACP.md) for the current implementation.

Rat’s next normal entry point is **New Rat Chat**. The launcher should own one Rex session, one originating agent pane, and one ACP agent instance. It should register the Rex IDs and the returned ACP session ID before exposing the chat. SwiftUI and the HTML pane should attach to that same Rust owner through a local transport. Closing either view should only detach it. The existing Codex hook remains an optional import path for an already running terminal agent.

## Runnable slice

```sh
cargo test --manifest-path rust/rat-core/Cargo.toml --locked --offline
```

The default library and in-process fake adapter require no external crates or agent binaries. The test exercises two independent view cursors over one journal, an exclusive file lock before backend restore, exact Rex origin matching, and reopening the original ACP ID with no second create. It also covers unavailable restore and a failed turn. A pending prompt is persisted before submission so an uncertain outcome blocks implicit retry. The proof stores completed text turns in a versioned local file with a minimal NUL-delimited format. The journal is for a private local directory under a single owning service. The proof does not supply a launch coordinator, authentication, a live frontend stream, or a renderer.

## ACP choice

| Candidate | Fit for Rat |
| --- | --- |
| [Official Rust SDK](https://github.com/agentclientprotocol/rust-sdk) | Apache-2.0. Prefer the stable protocol v1 interface for the first real adapter. Its typed transport and explicit new/load/resume operations let Rat own the Rex binding, prompt admission, and journal. The ACP protocol version and SDK crate version are separate. |
| [boltz-one/acpx](https://github.com/boltz-one/acpx) and [published 0.1.3 source](https://docs.rs/crate/boltz-acpx/0.1.3/source/) | Apache-2.0. Supplies an embeddable runtime, queue, persistence, reconnect, and permission policy. Published source exposes `SameSessionOnly` and uses it for persistent mode. Qualify every reconnect/retry entry point against a fake server that records RPCs before adopting it. Disallow `AllowNew` on existing sessions and keep approval interactive or deny when unavailable. |
| [Roy](https://github.com/strelov1/roy) | Its single actor, journal, and multiple observers are a reference for ownership and replay. Its daemon, WebSocket and MCP surfaces are outside this proof. A repository license was not established in this review. |
| [Agent of Empires](https://github.com/agent-of-empires/agent-of-empires) | MIT. Its Rust lifecycle registry and separate ACP/terminal views are useful precedents. Its tmux-backed lifecycle does not supply Rex registration. |

### Stable ACP v1 over stdio

```sh
cargo fetch --manifest-path rust/rat-core/Cargo.toml --locked
cargo test --manifest-path rust/rat-core/Cargo.toml --locked --offline --features acp-wire
```

The optional adapter pins the official SDK to 5.6.1 with its process feature. The test uses a local Python fixture, which records each wire request and splits each reply into two text updates. Two replay cursors see the same durable turns. A competing owner fails before launching a child. Reopen sends only `session/resume` with the saved ID. Agents that only support `session/load` receive the same visible unsupported-resume error as agents with neither capability. Supporting load requires reconciling its historical updates with Rat's journal. No upstream code is vendored.

A production launcher still needs to supply and persist the chosen provider and working directory, register the Rex origin before exposing attach, clean up after partial launch, and carry per-client permissions and request identity. Closing a presentation must detach it from the live owner without stopping the worker. [ACP v1 session setup](https://agentclientprotocol.com/protocol/v1/session-setup)

## Hosts and acceptance

1. Build the Zed-inspired Rat SwiftUI timeline and composer as the Mac surface. Use the same window in a disposable Rex pane via [terminal-app](https://github.com/frkcn/terminal-app) only after an approved macOS host and permissions review. Its private display API and AX/capture requirements keep it optional. Native Linux follows after the Mac flow.
2. Reuse the HTML chat inside the existing [Pixel/Chromium prototype](https://github.com/andrew-bierman/rex-chat/pull/4). Compare [KittyBrowser](https://github.com/graiz/KittyBrowser) with the same fixture. It uses a local Chromium-family browser and Kitty graphics, while Pixel’s prototype carries an Electron/WebView runtime. Measure startup, input/focus, resize, frame delivery, memory, cleanup, and permission or browser prerequisites. The HTML client should receive only narrowly scoped access through a local bridge. It must not launch an agent or expose a public listener.
3. With both views open on two disposable sessions, check one agent per session, exact prompt routing, replay without duplicates, close/reopen, crash recovery, visible unsupported-resume behavior, and interactive approval. Confirm no manual binding in New Rat Chat and no changes to existing Codex hooks. Qualify a second ACP harness separately.
4. Ship a one-line install only after a signed and notarized Mac artifact and architecture-specific checksums are independently verified. Test installer bootstrap, upgrade, rollback, uninstall, and a clean-account first run. Keep host dependencies and permissions explicit and public release separately authorized.
