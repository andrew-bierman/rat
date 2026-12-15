# Rat ACP harness qualification

Evidence reviewed December 5, 2026. Seven documented agent routes were identified. The fixtures below exercise selected flows through Rat’s owner with synthetic backends. Public qualification still needs evidence for the relevant product UI and real inference configurations.

## Documented routes and Rat results

**Native** means the vendor CLI exposes an ACP agent entry point. **Adapter** means a separately distributed ACP agent translates to the product's own API or CLI. **No documented route** applies when upstream and the registry supply neither an agent entry point nor an adapter. All named products have a documented route through the component shown below. For the bare Codex and Claude executables, this matrix establishes a route through their respective adapters.

The versions and reopen hints are from the December 5 upstream registry probe. They describe what the upstream probe observed, except where marked as vendor documentation. Check the actual process's negotiated capabilities at runtime. **NT** means this work did not execute the flow against that harness through Rat. The entry points identify components for future qualification. The default synthetic check launches its checked-in peer. The explicit OpenCode mode uses the real executable with a synthetic backend. [Official registry](https://agentclientprotocol.com/get-started/registry) · [Official agent directory](https://agentclientprotocol.com/get-started/agents) · [Pinned upstream probe](https://github.com/agentclientprotocol/registry/blob/a646ffb2e4f65740e495dfdd35e4b989332d1342/.protocol-matrix/latest.md)

| Harness and upstream probed version | Route and evidence | Reopen hint | Initialize | New | Exact reopen | Stream | Approve | Reject | Cancel | Typed attachments |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Codex 2.13.0 (adapter) | Adapter, `codex-acp` from `@agentclientprotocol/codex-acp`. Wraps Codex App Server. [Adapter docs](https://github.com/agentclientprotocol/codex-acp) | Load and resume | NT | NT | NT | NT | NT | NT | NT | NT |
| Codex ACP 2.13.0 with synthetic App Server | Actual registry adapter and Rat owner in disposable Rex. The App Server process is a fixture. | Exact resume, one thread start | PASS | PASS | PASS | PASS | PASS | PASS | PASS | NT |
| Claude Code 0.115.0 (adapter) | Adapter, `claude-agent-acp` from `@agentclientprotocol/claude-agent-acp`. Uses the Claude Agent SDK. Upstream registry ID is `claude-acp`. [Adapter docs](https://github.com/agentclientprotocol/claude-agent-acp) | Load and resume | NT | NT | NT | NT | NT | NT | NT | NT |
| Claude ACP 0.115.0 with Claude Code 2.1.333 | Official release pair, Rat owner and disposable Rex, synthetic Messages backend. | Exact reopen after restart | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS image, embedded text, and file-link reference |
| OpenCode 2.4.5 | Native, `opencode acp`. Vendor docs show image and embedded context support. Local inference is documented. [ACP reference](https://opencode.ai/docs/cli/acp/) · [Provider docs](https://opencode.ai/docs/providers/#ollama) | Load and resume | NT | NT | NT | NT | NT | NT | NT | NT |
| OpenCode 2.3.2, installed build | Native, same entry point. Rat owner and disposable Rex with fake provider. See receipt below. | Exact reopen after restart | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS image, embedded text, and file-link reference |
| OpenCode 2.4.2, installed build | Native, same entry point. Rat owner and disposable Rex with fake provider. See receipt below. | Exact reopen after restart | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS image, embedded text, and file-link reference |
| Gemini CLI 0.72.0 | Native, `gemini --acp`. [ACP mode](https://geminicli.com/docs/cli/acp-mode/) | Load | NT | NT | NT | NT | NT | NT | NT | NT |
| Gemini CLI 0.72.0 with synthetic Gemini API | Native official build, Rat owner and disposable Rex, fake `generateContent` backend. | Exact reopen after restart | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS embedded text and file-link reference. PNG missing at provider in mixed turn. |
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

## Gemini CLI receipt

The official `@google/gemini-cli@0.72.0` package ran in native ACP mode on macOS arm64 through the Rat owner from commit `3155ed9` (same Rust owner source as `b304fd1`). The npm tarball integrity was `sha512-xPmxRGr5Aur4/Kru8qdLNYxpXgc68UcHeQiu4Kt96HqH+5SMU32ND66tZCtgTkYeCC2uKrGP6MzIepOk/yl5ww==`. The CLI entry SHA-256 was `9ec85c9d9965363fdd4f71fcb07679770234babd4035bd85c0864f2b1e68e4ad`. The test sent each synthetic response from a loopback fixture that implements the Gemini content-streaming and function-call shapes. [ACP mode](https://geminicli.com/docs/cli/acp-mode/) · [Endpoint override](https://geminicli.com/docs/reference/configuration/) · [Streaming API](https://ai.google.dev/api/generate-content#method:-models.streamgeneratecontent)

```sh
stage=$(mktemp -d /private/tmp/rat-gemini-package.XXXXXX)
mkdir "$stage/home"
touch "$stage/user.npmrc" "$stage/global.npmrc"
env -i PATH="$PATH" HOME="$stage/home" npm_config_cache="$stage/cache" \
  npm --prefix "$stage" install --ignore-scripts --no-audit --no-fund \
  --userconfig="$stage/user.npmrc" --globalconfig="$stage/global.npmrc" \
  --registry=https://registry.npmjs.org --save-exact @google/gemini-cli@0.72.0
scripts/qualify-acp-gemini "$(command -v node)" "$stage/node_modules/.bin/gemini" \
  rust/rat-core/target/debug/rat-rex-owner "$(command -v rex)"
```

The isolated child uses a fresh Gemini home and user settings for API-key mode with a dummy fixture string. The network policy allows only the fixture’s specific loopback port, and the runner verifies denial of a synthetic sibling file. Package retrieval uses the public npm registry. No Google account or genuine key is used at runtime. The explicit model flag avoided the default model routing delay observed in the first probe. The verified run observed ordered streaming, exact reopen with prior context, independent approve and reject with an observable synthetic write only on approval, and Stop both while streaming and while permission was pending. The same session accepted a prompt after each cancellation. The attachment follow-up below records Gemini’s typed prompt behavior. Real inference and product UI remain pending.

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

The synthetic contract run leaves image and audio payloads, link resolution, Rat’s UI and owner wiring, and real harness behavior outside its evidence. The macOS Swift suite passed 13 tests and skipped its opt-in native owner lifecycle test. All six Rust tests with the ACP wire feature passed offline in the OpenCode follow-up. The initial qualification used the text-only owner. Commit `b7ba281` added rich owner prompts, which the attachment receipt below exercises. Its existing [stdio and Rex-owner fixtures](../rust/rat-core/tests/) and [disposable native Rex test](NATIVE-ACP.md#disposable-native-rex-test) are separate product checks. The synthetic contract run used no provider process, authentication, inference, or original Rex session.

## Installed OpenCode receipt

Verified December 5, 2026 on macOS 27.0.1 arm64. The owner was built offline from Rat commit `b304fd1` with the pinned Rust lockfile. The installed OpenCode reported `v2.3.2` with SHA-256 `635c523002b6eaf897597facba703729794cb07bdb59044d5e173b07b77ff934`. A second installed OpenCode executable reported `v2.4.2` with SHA-256 `9b6f58a81c3f151496f7001fd355020e9e92e9b89681fade4c6f100e09bc8e2e` and passed the same owner run. Two installed paths resolved to content with this second digest, so it was exercised once. The direct stdio probe of 2.3.2 negotiated v1, `loadSession`, `sessionCapabilities.resume`, image, and embedded context. The owner run used real OpenCode and the native Rex owner path with an HTTP backend that emitted deterministic chat completions and one synthetic file-read tool call. [OpenCode ACP transport](https://opencode.ai/docs/cli/acp/#transport) · [Provider configuration](https://opencode.ai/docs/providers/#custom) · [Permission rules](https://opencode.ai/docs/permissions/)

```sh
cargo build --locked --offline --manifest-path rust/rat-core/Cargo.toml --features acp-wire --bin rat-rex-owner
scripts/qualify-acp --opencode-fixture \
  "$(command -v opencode)" rust/rat-core/target/debug/rat-rex-owner "$(command -v rex)"
```

The opt-in macOS runner takes explicit paths to trusted, already-installed binaries and a locally built owner. It generates a fresh HOME, XDG paths, workspace, Rex state directory and Unix socket. The OpenCode child receives an allowlisted environment and runs under `sandbox-exec`. The policy denies external network traffic and permits loopback for the fake provider and OpenCode’s private server. It denies Mach service lookups, blocks writes outside the run directory except `/dev/null`, and blocks access to home and other common data directories except the specific executable and run root. It checks read denial using a synthetic sibling file. The backend binds `127.0.0.1` on an ephemeral port. The runner closes its Rex pane, stops its disposable server and backend, and removes its temporary files.

The owner observed two ordered text chunks before completing the first turn. The restarted owner retained the exact Rex binding and ACP ID, and the first turn’s token appeared in the subsequent provider request. Rejection produced an ACP `cancelled` turn and withheld the read marker. Explicit approval delivered the marker. Stop cancelled a streaming turn and separately cleared a pending permission, and the same session accepted the next prompt. When the probe allowed outbound loopback only to the fake provider port, OpenCode initialized but `session/new` returned `-32603` with `Internal error: OpenCode server is unavailable`. The successful run also allowed OpenCode’s private loopback connection while keeping external egress blocked.

The runner exercises the owner socket. The text receipt above predates the current owner’s rich attachment path. The attachment receipt below records the follow-up. No genuine inference, provider credentials, or original Rex sessions were used. The other documented ACP executables or adapters were absent from PATH, and the installed bare Codex and Claude CLIs were not used as substitutes.

## Installed Codex ACP adapter receipt

On macOS arm64, the upstream `@agentclientprotocol/codex-acp@2.13.0` npm adapter (entry SHA-256 `a1c465ed2667750c1edf30dd459889bb975f7e011a48ea5f64463687ffe4a23b`) passed owner-level ACP session creation, ordered text streaming, exact reopen after restart, approval and rejection, and cancellation with a subsequent prompt. The fixture checks that the adapter sends one `thread/start` and one `thread/resume` for the saved thread, translates the ACP approval choices to App Server `accept` and `decline`, and sends `turn/interrupt`. It emits synthetic tool output and never executes the command. Image, audio, embedded context, resource links, and Rat’s product UI remain untested. [Adapter runtime options](https://github.com/agentclientprotocol/codex-acp#runtime-options) · [Official App Server protocol](https://developers.openai.com/codex/app-server)

Stage the exact adapter in a fresh npm prefix with lifecycle scripts disabled, then pass the package’s resolved executable and an offline-built Rat owner to the runner. Package retrieval uses the public npm registry. The runtime starts a separate Rex server, blocks all adapter and fixture network access and Mach service lookups, and validates that its filesystem policy denies a read outside the run root. The official adapter runs the fixture using its documented `CODEX_PATH` setting.

```sh
stage=$(mktemp -d /private/tmp/rat-codex-package.XXXXXX)
mkdir "$stage/home"
touch "$stage/user.npmrc" "$stage/global.npmrc"
env -i PATH="$PATH" HOME="$stage/home" npm_config_cache="$stage/cache" \
  npm --prefix "$stage" install --ignore-scripts --no-audit --no-fund \
  --userconfig="$stage/user.npmrc" --globalconfig="$stage/global.npmrc" \
  --registry=https://registry.npmjs.org --save-exact \
  @agentclientprotocol/codex-acp@2.13.0 @openai/codex@0.172.0

scripts/qualify-acp --codex-adapter-fixture "$(command -v node)" \
  "$stage/node_modules/.bin/codex-acp" rust/rat-core/target/debug/rat-rex-owner "$(command -v rex)"
```

The separate real App Server probe used the official Codex CLI 0.172.0 (SHA-256 `f30a99714dc984876864239ef60563949b1e21421a7c9180422f51fd39186bc6`) with a fresh Codex home and a custom credential-free loopback Responses provider. With macOS preferences services isolated, the real pair negotiated ACP v1. `session/new` returned `-32603`, with detail `failed to reload config: Failed to synchronize managed preferences`. No request reached the synthetic Responses endpoint. A further real App Server run requires a disposable host that can satisfy platform configuration loading without exposing host-managed or personal preferences, such as a fresh Linux guest. Hosted inference still needs separate authorization and credentials. [Custom provider configuration](https://developers.openai.com/codex/config-reference) · [Upstream macOS config loader](https://github.com/openai/codex/blob/main/codex-rs/config/src/loader/macos.rs)

## Remaining launch evidence

For each route, record the exact Rat commit, adapter and bundled backend builds where applicable, platform, clean execution environment, negotiated capabilities, model configuration, and a sanitized trace for every required flow. Use a disposable Rex server and owner root, a fresh working directory, synthetic files only, and empty MCP configuration. Test the launch path and the reopened path through Rat itself. On missing capability, record the actual handshake and verify the user-visible behavior. Keep initialization and live turn results distinct.

- **Codex** and **Claude Code** need their pinned ACP adapters and compatible backend builds. To exercise hosted inference, a separately authorized disposable test account or credential, permitted network and any incurred usage are required. Record which adapter auth method was used.
- **Gemini CLI** needs the pinned native build, an authorized disposable Gemini test project or account, and permission for its inference traffic and usage.
- **Kiro CLI** needs the pinned CLI, an explicitly selected supported engine and an authorized disposable Kiro sign-in. Verify the authenticated initialize capabilities and load behavior for each engine Rat intends to claim.
- **Cursor** needs the pinned Cursor registry artifact, a separately authorized compatible Cursor test account and permission for its inference traffic and usage. If the intended shipping component is Grok Build, qualify that component as a separate row.
- **OpenCode** and **goose** can first be exercised using already-present compatible local models and a fresh local inference instance bound to loopback with external egress blocked. The model must reliably stream and support the harmless permission-triggering tool. Use generated test config, disable default integrations and telemetry, and disable goose system keyring access. The receipt above covers OpenCode with fake completions. Both harnesses still need actual local inference evidence if that setup is part of the launch claim. Hosted variants need separate authorization and their own evidence.

The OpenCode receipts qualify the tested text flows through the owner for those two binary hashes. Full public compatibility remains pending until the required behaviors and capability limits are observed through Rat’s shipping surfaces on the pinned build.

### Standalone local inference preflight (2026-12-14)

Candidate `8d2e452a206fb684dce4dd4a7f770b7f535a3241`. Checked two arm64 Macs running macOS 27.0.1 (26A434) and 27.2.1 (26B131). The same prerequisites blocked both machines.

| Harness | Installed production CLI | First unmet requirement |
| --- | --- | --- |
| OpenCode | 2.4.2 on both, SHA-256 `9b6f58a81c3f151496f7001fd355020e9e92e9b89681fade4c6f100e09bc8e2e` | No compatible local model found. |
| goose | No `goose` on either PATH, no version or hash available | Missing CLI and local model. |

Checked PATH for Ollama, llama-server and mlx_lm.server. None resolved. The Ollama, Hugging Face Hub and LM Studio model directories checked were absent or empty. The Mac running 27.2.1 had LM Studio with an empty model store. The OpenCode version checks used an empty environment with only PATH, a disposable HOME and temporary directory. No model downloads, hosted requests for inference, credentials or keyring access were needed.

Both routes stopped before launching Rat or starting an inference server. On both initial launch and reopen, initialize/new, exact session restoration, streaming, approve, reject, cancel during permission and typed attachments remain untested. No capabilities were negotiated. Repeat the checklist above once the prerequisites are available.

On 27.2.1, `swift test -j 3 -Xswiftc -warnings-as-errors` passed 24 tests with zero failures. Two live owner tests skipped because `RAT_TEST_OWNER` was unset. This run supplies no new owner lifecycle or UI evidence.

**December 15 recheck for `rat-e3gim-opencode`.** At roadmap revision `63914ffe36299909bd12db3179548f2bbfb9f847`, both Macs still returned the OpenCode version and digest above. Neither had a model in the checked Ollama, LM Studio or Hugging Face Hub stores. Spotlight found no GGUF or safetensors files on 27.2.1. On 27.0.1 Spotlight timed out, and a direct check of common model and download folders found none. Qualification remains open. Supply a local model with streaming and tool support before selecting and hashing the app and owner for a real UI run.

## Claude Code receipt

The official macOS arm64 `claude-agent-acp` 0.115.0 archive bundles Claude Code 2.1.333. Both actual executables ran through the Rat owner from commit `3155ed9` (same Rust owner source as `b304fd1`). Only the Messages inference endpoint was synthetic. The runner checks both binary hashes before launch. [Pinned release](https://github.com/agentclientprotocol/claude-agent-acp/releases/tag/v0.115.0) · [Gateway routing](https://code.claude.com/docs/en/llm-gateway) · [Messages streaming](https://platform.claude.com/docs/en/build-with-claude/streaming)

```sh
stage=$(mktemp -d /private/tmp/rat-claude-package.XXXXXX)
curl -fsSL -o "$stage/release.zip" \
  https://github.com/agentclientprotocol/claude-agent-acp/releases/download/v0.115.0/claude-agent-acp-darwin-arm64.zip
printf '%s  %s\n' 5aa6e9aa68b68a4e6a450442e886fb066fe5b50f4c964b5879a47027e1d407ce "$stage/release.zip" |
  shasum -a 256 -c - && unzip -q "$stage/release.zip" -d "$stage"
scripts/qualify-acp-claude "$stage/claude-agent-acp" "$stage/claude" \
  rust/rat-core/target/debug/rat-rex-owner "$(command -v rex)"
```

The runner uses a fresh workspace, XDG and home paths, a Claude config and temp directory, and a separate Rex socket and store. Its child policy blocks Mach service lookups, permits outbound traffic only to the fixture’s ephemeral loopback port, and denies a probe read of a sibling synthetic file. The fixture uses a dummy API-key string to select the gateway path. No vendor account, genuine API credential, hosted inference, or original Rex session is involved.

Rat observed ordered chunks before completion and reopened the exact Rex binding and ACP ID. The fake endpoint received the earlier token with the post-restart prompt. Cancellation left the same session usable. For permissions, the fake endpoint emitted two `Write` tool calls. Rat presented the offered options, and the rejected file stayed absent while the approved file contained the expected fixture bytes. The runner closed its pane, stopped the server and backend, and removed its disposable state.

An initial probe with a generic `TMPDIR` hit `session/new` error `-32603`, `temp_dir_unusable`, while the CLI tried to create its default shared temp path. The verified run sets `CLAUDE_CODE_TMPDIR` to the disposable temp directory and keeps the sandbox in place. The follow-up below covers typed attachments and stopping while a write permission is pending. Product UI and real model inference remain untested.

## Current owner attachment receipt

The existing qualification runners were rerun with the locally built Rust owner at `62f8863`. OpenCode 2.3.2, OpenCode 2.4.2, the Claude ACP 0.115.0 release pair, and Gemini CLI 0.72.0 all exposed the owner’s image, embedded-context, and resource-link flags. A mixed turn sent a synthetic 1×1 PNG, inline text, and a link to a disposable workspace file. The owner replayed the PNG bytes and MIME type, inline text, and exact resource link and size. The owner reported audio unavailable and rejected an audio request before its journal cursor advanced.

| Harness | PNG at fake provider | Embedded text at fake provider | Workspace file reference at fake provider |
| --- | --- | --- | --- |
| OpenCode 2.3.2 and 2.4.2 | Exact PNG and MIME | Exact marker | Filename present |
| Claude Code 2.1.333 via ACP 0.115.0 | Exact PNG and MIME | Exact marker | Filename present |
| Gemini CLI 0.72.0 | PNG bytes absent from the mixed prompt’s provider payload | Exact marker | Filename and synthetic file contents present |

The Gemini check records the gap as a known limit. It does not establish behavior for image-only prompts or every model route. The file-link check establishes reference forwarding for OpenCode and Claude. Gemini also included the linked fixture contents. No real files, credentials, product UI, or genuine inference were exercised. Claude’s updated runner also confirms Stop clears a pending write permission, keeps that file absent, and leaves the same session usable.

## Standalone Rat.app UI E2E receipt

Verified December 10, 2026 UTC on `macbook-pro` (`macOS 27.2.1`, `BuildVersion 26B131`, `arm64`, Swift `6.4.2`, Rust `1.94.0`, `rex 1.0.1` API revision `31`, `Python 3.15.2`) against candidate commit `ca7899d1d4a6cb7562ba3f10f98808f67fb8a250` (`com.andrewbierman.rat` `0.1.0` build `1`, ad-hoc signed for local E2E).

- **Bundle SHA-256 (`Rat`)**: `0e65823b69a2ead591f5848ced0491f41c57d821dbc8f88cb85a1fefe100c48d`
- **Bundle SHA-256 (`rat-rex-owner`)**: `5a98ed68bea8f7b6ec0b6647cc6e6232ea7bcd95caf0f5d81d71bee219c178e1`
- **Harness & Inference Mode**: Deterministic local ACP v1 Python fixture (`protocolVersion: 1`, `sessionCapabilities.resume: {}`), disposable local Rex server (`--restore=false --no-fs`, `0700` owner root, raw socket path redacted), no external inference or credentials.
- **Setup & Swift Suite**: `./scripts/test-setup.sh`, `./scripts/smoke-packaged-hook.sh`, `./scripts/setup.sh --with-acp`, and `swift test -j 3 -Xswiftc -warnings-as-errors` with bundled `rat-rex-owner` passed (`26/26`, `0` failures, `OwnerTests.testNativeOwnerLifecycle` in `21.635s`).

| Flow | Requirement | Result | Sanitized Evidence |
| --- | --- | --- | --- |
| New Conversation & Streaming | `REQ-002` | PASS | Created Rex-owned ACP session in `Rat.app`; observed incremental streaming output before turn completion. |
| Tool Permission Reject & Approve | `REQ-003` | PASS | Rejected `reject-once` turn with no marker side effect; approved `allow-once` turn and confirmed marker file creation. |
| Stop & Continuation | `REQ-004` | PASS | Clicked Stop mid-turn, confirmed `session/cancel` and `Stopped.` state, then completed a follow-up prompt in the same ACP session. |
| Open in Rex | `REQ-005` | PASS | Triggered `Open in Rex` targeting the originating Rex session and block without error. |
| Quit, Reopen & Exact Restore | `REQ-006` | PASS | Quit `Rat.app` while Rex owner remained live; reopened `Rat.app`, selected the conversation from `Rex Conversations`, and verified exact owner, ACP session, prior transcript, and follow-up prompt. |
