# Agent adapters and release gates

Rat presents Rex-owned ACP sessions in the standalone Mac app. It also has an optional adapter that reads an existing Codex transcript and sends through the originating Rex pane.

## One session, one writer

- **Rex** owns terminal lifecycle and pane identity. Closing a chat must not close the original terminal or start another agent.
- **RatCore** should normalize conversation identity, messages, streaming/cancel capabilities, and stale/busy states. Send only after revalidating the original server, pane, process, and session. Read-only history should remain usable independently of the send transport.
- **Platform surfaces** render native chat and host windows or panels. SwiftUI belongs in the Mac frontend, not in the reusable session contract.

For **already running terminal agents**, use a harness-specific adapter that can identify and read the original session and send through that same Rex pane. For **new structured sessions**, use an [ACP](https://agentclientprotocol.com/) adapter owned alongside the Rex pane. ACP is JSON-RPC between the client and an agent endpoint; session replay/resume capabilities must be negotiated. It does not attach to a random interactive shell or guarantee a handoff between harnesses.

The [Rust owner](../rust/rat-core/README.md) uses the official Rust ACP SDK. The disposable fixture covers exact resume and load-only restore. Qualify a real harness separately, including how it authenticates and restores a session. [OpenCode’s ACP entry point](https://opencode.ai/docs/cli/acp/)

For native Mac windows in panels, [terminal-app](https://github.com/frkcn/terminal-app) is an optional host experiment. It doesn’t provide session identity or agent transport. Test it separately on a disposable pane; it uses a private macOS display API and requires Screen Recording and Accessibility. The ordinary standalone app must still work without it.

## Release gates

1. On a fresh Mac setup, build from the exact candidate and verify the standalone ACP flow with the disposable Rex fixture. If shipping the legacy Codex bridge, verify that path separately.
2. Before claiming native in-pane support, open two native chats in Rex panels, bound to two different sessions. Verify no crossed messages, exact send/receive, correct focus and resize, stale or busy rejection, scrollback, and same-session reopen without creating a second worker. Confirm the original terminals still handle approvals and slash commands.
3. Repeat identity and reopen acceptance on a second real harness. Label other adapters unsupported until each passes. Native Linux is a later platform qualification, not implied by a reusable core.
4. Build each announced architecture, sign the bundle with Developer ID and hardened runtime, notarize, staple and verify on a clean Mac. Make the checksummed ZIPs from the stapled bundle. Match the tag and release notes to the exact tested commit. See [Apple’s notarization guidance](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).

Keep source, hosted CI, real connected-pane acceptance, and a public install receipt distinct.
