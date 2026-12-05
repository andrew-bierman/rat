# Rat ACP harness qualification

Evidence reviewed December 5, 2026. Seven documented agent routes were identified. Rat end-to-end qualification is pending for every real harness. The local executable evidence covers an ACP v1 contract with a synthetic client and peer.

## Documented routes and Rat results

**Native** means the vendor CLI exposes an ACP agent entry point. **Adapter** means a separately distributed ACP agent translates to the product's own API or CLI. **No documented route** applies when upstream and the registry supply neither an agent entry point nor an adapter. All named products have a documented route through the component shown below. For the bare Codex and Claude executables, this matrix establishes a route through their respective adapters.

The versions and reopen hints are from the December 5 upstream registry probe. They describe what the upstream probe observed, except where marked as vendor documentation. Check the actual process's negotiated capabilities at runtime. **NT** means this work did not execute the flow against that harness through Rat. The entry points identify components for future qualification. The opt-in script launches only its checked-in synthetic peer. [Official registry](https://agentclientprotocol.com/get-started/registry) · [Official agent directory](https://agentclientprotocol.com/get-started/agents) · [Pinned upstream probe](https://github.com/agentclientprotocol/registry/blob/a646ffb2e4f65740e495dfdd35e4b989332d1342/.protocol-matrix/latest.md)

| Harness and upstream probed version | Route and evidence | Reopen hint | Initialize | New | Exact reopen | Stream | Approve | Reject | Cancel | Typed attachments |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Codex 2.13.0 (adapter) | Adapter, `codex-acp` from `@agentclientprotocol/codex-acp`. Wraps Codex App Server. [Adapter docs](https://github.com/agentclientprotocol/codex-acp) | Load and resume | NT | NT | NT | NT | NT | NT | NT | NT |
| Claude Code 0.115.0 (adapter) | Adapter, `claude-agent-acp` from `@agentclientprotocol/claude-agent-acp`. Uses the Claude Agent SDK. Upstream registry ID is `claude-acp`. [Adapter docs](https://github.com/agentclientprotocol/claude-agent-acp) | Load and resume | NT | NT | NT | NT | NT | NT | NT | NT |
| OpenCode 2.4.5 | Native, `opencode acp`. Vendor docs show image and embedded context support. Local inference is documented. [ACP reference](https://opencode.ai/docs/cli/acp/) · [Provider docs](https://opencode.ai/docs/providers/#ollama) | Load and resume | NT | NT | NT | NT | NT | NT | NT | NT |
| Gemini CLI 0.72.0 | Native, `gemini --acp`. [ACP mode](https://geminicli.com/docs/cli/acp-mode/) | Load | NT | NT | NT | NT | NT | NT | NT | NT |
| Kiro CLI 3.8.2 | Native, `kiro-cli acp`. Pin the engine for each run. The vendor documents an auth-gated handshake and `session/load`. [Kiro ACP docs](https://kiro.dev/docs/cli/acp/) | Load documented. Probe reported no reopen capability. Verify with the intended engine after authorization. | NT | NT | NT | NT | NT | NT | NT | NT |
| Cursor 2026.12.02 | Native, registry-distributed `cursor-agent acp`. The original vendor guide URL redirects to Grok Build documentation. This row applies to the Cursor artifact identified in the registry. [Registry manifest](https://github.com/agentclientprotocol/registry/blob/main/cursor/agent.json) · [Vendor ACP announcement](https://forum.cursor.com/t/cursor-is-now-available-in-jetbrains-ides/153584) | Load | NT | NT | NT | NT | NT | NT | NT | NT |
| goose 1.61.1 | Native, `goose acp`. Included because the registry lists it and its maintainers document local inference with Ollama. [Registry manifest](https://github.com/agentclientprotocol/registry/blob/main/goose/agent.json) · [Stdio docs](https://github.com/aaif-goose/goose/blob/main/documentation/docs/gdk/acp/index.md) · [Provider docs](https://goose-docs.ai/docs/getting-started/providers/) | Load | NT | NT | NT | NT | NT | NT | NT | NT |

## Required portable flows

| Flow | Pass condition through Rat |
| --- | --- |
| Initialize and new | Negotiate ACP v1 over newline-delimited JSON-RPC stdio. Surface version mismatch, auth required, malformed stdout, disconnect, and timeout. Send `session/new` once with an absolute disposable working directory and an empty MCP list. Store the exact nonempty agent-issued session ID. |
| Reopen the exact session | First reattach the UI to the original live owner and verify its identity. Then test recovery across an agent process restart, using `session/resume` only when `sessionCapabilities.resume` is present or `session/load` when `loadSession` is true. Use the saved ID and working directory. Verify an earlier synthetic token is recalled. On load, verify history replay is represented once. On resume, verify no history replay is required. A stale ID or unsupported reopen must be visible without creating a replacement session. |
| Prompt streaming | Send `session/prompt` with a text content block. Render multiple same-session `session/update` message chunks in order before the final response. Verify the terminal stop reason. |
| Explicit approval and rejection | Trigger `session/request_permission` with a harmless tool and run separate turns. Select the exact offered ID for an allow option and then for a reject option. Confirm the tool's observable fixture effect occurs only after approval. No implicit approval, cross-session routing, or product-specific option IDs. |
| Cancel | During an active turn, send a `session/cancel` notification. With a permission pending, answer it with the `cancelled` outcome. Wait for the original prompt's `cancelled` stop reason and verify the same session accepts a subsequent prompt. |
| Negotiated typed attachments | Gate image, audio, and embedded resource blocks independently on `promptCapabilities.image`, `audio`, and `embeddedContext`. Check type, MIME and payload preservation with synthetic data for every advertised type. Include resource links as ACP content and verify any dereference uses the authorized scope. Make an unsupported attachment visible to the user before send and verify that no unsupported block or file bytes go on the wire. |

Exact reopen is a Rat qualification requirement, though each protocol reopen method is capability-gated. Rat must handle attachment negotiation even if a harness offers none of the optional media types. Session listing, forking, deleting, closing, modes, model/config controls, thought streams, elicitation, terminal and filesystem proxying, extra MCP transports, and vendor extensions are outside the required baseline. Auth is a prerequisite where the agent requires it. The portable flow uses the standard ACP wire methods and each agent's offered permissions. [Initialization](https://agentclientprotocol.com/protocol/v1/initialization) · [Session setup](https://agentclientprotocol.com/protocol/v1/session-setup) · [Prompt turn](https://agentclientprotocol.com/protocol/v1/prompt-turn) · [Tool calls](https://agentclientprotocol.com/protocol/v1/tool-calls) · [Content](https://agentclientprotocol.com/protocol/v1/content) · [Transport](https://agentclientprotocol.com/protocol/v1/transports)

## Executed evidence

Run `scripts/qualify-acp --synthetic` with Python 3. The fixed fixture runs as a child process with a fresh temporary HOME, XDG paths, workspace, and environment allowlist. It uses a local synthetic history file and inherits no provider credentials or Rex routing variables. It exercises ACP messages on stdio and exits nonzero when any expected exchange fails. In the filesystem case, the peer checks that its direct attempt to open a synthetic file outside the workspace is denied, then makes an ACP filesystem request that the synthetic client declines. It also checks that a Python socket cannot be created. These are Python audit checks in the trusted fixture, with no OS sandbox claim.

| Executed fixture case | Result |
| --- | --- |
| New, ordered two-chunk streaming, exact ID resume after process exit, subsequent prompt recalls stored token | PASS |
| New, ordered two-chunk streaming, exact ID load after process exit, history replay before result and subsequent recall | PASS |
| Explicit allow and reject IDs, synthetic tool effect only after approval, pending permission cancelled, original prompt reports cancelled, next turn succeeds | PASS |
| Embedded text resource with MIME and bytes, unsupported embedded resource withheld on load-only peer | PASS |
| Outside-workspace synthetic sentinel denied by the fixture and by the synthetic client's ACP response, Python socket creation denied | PASS |
| Malformed stdout, RPC error, response timeout | PASS, all surfaced at the failing method |

Image and audio payloads, link resolution, Rat's UI and owner wiring, and real harness behavior are pending. The macOS Swift suite passed 13 tests and skipped its opt-in native owner lifecycle test. The Rust tests were not rerun because Cargo was unavailable in this environment. The source under review still supplies a text-only prompt through the Rust owner. Its existing [stdio and Rex-owner fixtures](../rust/rat-core/tests/) and [disposable native Rex test](NATIVE-ACP.md#disposable-native-rex-test) are separate product checks. No provider process, authentication, inference, or original Rex session was used for this matrix.

## Remaining launch evidence

For each route, record the exact Rat commit, adapter and bundled backend builds where applicable, platform, clean execution environment, negotiated capabilities, model configuration, and a sanitized trace for every required flow. Use a disposable Rex server and owner root, a fresh working directory, synthetic files only, and empty MCP configuration. Test the launch path and the reopened path through Rat itself. On missing capability, record the actual handshake and verify the user-visible behavior. Keep initialization and live turn results distinct.

- **Codex** and **Claude Code** need their pinned ACP adapters and compatible backend builds. To exercise hosted inference, a separately authorized disposable test account or credential, permitted network and any incurred usage are required. Record which adapter auth method was used.
- **Gemini CLI** needs the pinned native build, an authorized disposable Gemini test project or account, and permission for its inference traffic and usage.
- **Kiro CLI** needs the pinned CLI, an explicitly selected supported engine and an authorized disposable Kiro sign-in. Verify the authenticated initialize capabilities and load behavior for each engine Rat intends to claim.
- **Cursor** needs the pinned Cursor registry artifact, a separately authorized compatible Cursor test account and permission for its inference traffic and usage. If the intended shipping component is Grok Build, qualify that component as a separate row.
- **OpenCode** and **goose** can first be exercised using already-present compatible local models and a fresh local inference instance bound to loopback with external egress blocked. The model must reliably stream and support the harmless permission-triggering tool. Use generated test config, disable default integrations and telemetry, and disable goose system keyring access. No such local stack was provisioned in this run. Hosted variants need separate authorization and their own evidence.

A real harness row can be marked passing only after the required behaviors and capability limits are observed on the pinned build. A pending row blocks a public compatibility claim for that harness.
