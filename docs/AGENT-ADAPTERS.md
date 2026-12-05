# Agent adapters and release gates

Rat is an agent-neutral product. The current implementation binds Codex transcripts and input to a specific Rex pane; other harnesses are separate adapter work, not a change to the chat UI.

## One session, one writer

- **Rex** owns terminal lifecycle and pane identity. Closing a chat must not close the original terminal or start another agent.
- **RatCore** should normalize conversation identity, messages, streaming/cancel capabilities, and stale/busy states. Send only after revalidating the original server, pane, process, and session. Read-only history should remain usable independently of the send transport.
- **Platform surfaces** render native chat and host windows or panels. SwiftUI belongs in the Mac frontend, not in the reusable session contract.

For **already running terminal agents**, use a harness-specific adapter that can identify and read the original session and send through that same Rex pane. For **new structured sessions**, test an [ACP](https://agentclientprotocol.com/) adapter owned alongside the Rex pane. ACP is JSON-RPC between the client and an agent endpoint; session replay/resume capabilities must be negotiated. It does not attach to a random interactive shell or guarantee a handoff between harnesses.

First test the Codex pane binding and [OpenCode’s ACP entry point](https://opencode.ai/docs/cli/acp/) as two distinct paths. Candidate adapters also include [Codex ACP](https://github.com/agentclientprotocol/codex-acp) and [Claude Agent ACP](https://github.com/agentclientprotocol/claude-agent-acp). Defer selecting a transport library until the second real harness passes. The official Rust/TypeScript SDKs and community Swift libraries are inputs to that evaluation, not dependencies of this build.

For native Mac windows in panels, [terminal-app](https://github.com/frkcn/terminal-app) is an optional host experiment. It doesn’t provide session identity or agent transport. Test it separately on a disposable pane; it uses a private macOS display API and requires Screen Recording and Accessibility. The ordinary standalone app must still work without it.

## Release gates

1. On a fresh Mac setup, build from the exact candidate and connect a disposable Rex/Codex session. Run the Swift and packaged tests.
2. Open two native chats in Rex panels, bound to two different sessions. Verify no crossed messages, exact send/receive, correct focus and resize, stale or busy rejection, scrollback, and same-session reopen without creating a second worker. Confirm the original terminals still handle approvals and slash commands.
3. Repeat identity and reopen acceptance on a second real harness. Label other adapters unsupported until each passes. Native Linux is a later platform qualification, not implied by a reusable core.
4. Build each announced architecture, sign the bundle with Developer ID and hardened runtime, notarize, staple and verify on a clean Mac. Make the checksummed ZIPs from the stapled bundle. Match the tag and release notes to the exact tested commit. See [Apple’s notarization guidance](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).

Keep source, hosted CI, real connected-pane acceptance, and a public install receipt distinct.
