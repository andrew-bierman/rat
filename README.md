# Rat

**Native Mac chat for coding agents in Rex.**

Rat is the chat UI. Rex owns the terminal and session lifecycle, and ACP handles structured agent sessions.

## Build from a Mac checkout

From the root of your local clone, run:

```sh
./scripts/setup.sh
```

Use `./scripts/setup.sh --open` to also open the verified local bundle. Setup checks for macOS 14 or later, Apple developer tools with Swift 5.9 or later, and a local Rex CLI. It packages and verifies an ad-hoc signed `dist/Rat.app` and keeps build output in `.build/` and `dist/`. Use `./scripts/check-setup.sh` for prerequisite checks alone. Codex and its hooks are only needed for the optional legacy bridge.

## Build and launch with ACP

From the Rat checkout, run `./scripts/setup.sh --with-acp` to bundle the Rex owner. This uses an existing Cargo and Rust 1.89 or later to build against the committed lockfile. Cargo may populate its normal dependency cache. The app, owner, and build products stay in the checkout. Setup starts no agent.

```sh
./scripts/launch-acp.sh -- /absolute/path/to/trusted-acp-agent --stdio
```

Use your agent’s actual ACP arguments in place of `--stdio`. The launcher opens the checked local app and passes each argument separately. Click **New Conversation** to have Rex start the owner and your selected agent. Use the checkout’s absolute launcher path from another project directory to start the conversation there. Keep credentials out of the command arguments. See [native ACP behavior and limits](docs/NATIVE-ACP.md).

## Session support

| Path | Status |
| --- | --- |
| ACP session owner in Rex | Verified in disposable Rex with an ACP fixture covering independent clients, competing owner rejection, and exact session resume. The Rust owner runs separately from the standalone app. See the [Rex owner fixture](rust/rat-core/README.md). |
| Native SwiftUI ACP chat | Start or resume a local Rex-owned conversation with completed turns and a native composer. See the [native ACP preview](docs/NATIVE-ACP.md). |
| HTML ACP view and native Rex panels | Experimental. See the [host acceptance gates](docs/AGENT-ADAPTERS.md#release-gates) and the [Mac sample window](docs/NATIVE-PREVIEW.md). |
| Legacy Codex bridge | Optional. The standalone app can open, read, and reply to an existing Codex conversation in a local Rex pane. |

## Optional legacy Codex bridge

Use this fallback to bind an existing Codex conversation in Rex. Run `./scripts/check-setup.sh --legacy-codex` to check for Codex CLI 0.166 or later. Add `--in-rex` to also verify the current Rex pane.

The bridge uses two Codex hook entries, which you add manually. Closing Rat leaves Codex running. Use the original pane for approvals, slash commands, and live tool output.

1. In the Rat checkout, run `printf '%s\n' "$PWD/dist/Rat.app/Contents/MacOS/Rat"` and copy the absolute path.
2. In `~/.codex/hooks.json` (or `$CODEX_HOME/hooks.json`), **append** the Rat command to both existing hook arrays. Keep all other entries. Replace the sample path below; keep its shell quotes if it contains spaces.
3. In a **local Rex pane**, run `rex whoami --json` to check the connection, then start Codex. Use `/hooks` to review and trust only the new Rat hook.
4. Send one message in Codex, then open that conversation from Rat’s **Rex Conversations** window. Send a second message from Rat and confirm it appears in the original Rex pane.

Example hook entries to merge:

```json
{
  "hooks": {
    "SessionStart": [
      {"hooks": [{"type": "command", "command": "\"/absolute/path/to/dist/Rat.app/Contents/MacOS/Rat\" bind-codex"}]}
    ],
    "UserPromptSubmit": [
      {"hooks": [{"type": "command", "command": "\"/absolute/path/to/dist/Rat.app/Contents/MacOS/Rat\" bind-codex"}]}
    ]
  }
}
```

To add **Open as Rat Chat**, load [`rex/rat.lua`](rex/rat.lua) from your Rex `init.lua`, reload Rex, and open Rat once to register its URL handler. The action opens a standalone chat for the originating local Rex session and pane. Use the action from this checkout so its URL carries both IDs.

Each chat stays on its original binding. If Codex switches threads, open the replacement conversation from **Rex Conversations**.

The Lua launcher also exposes an experimental native panel callback. It receives the Rex action context and the scoped Rat URL. Return `true` after opening the panel or `false` when the capability is unavailable and standalone fallback can proceed. Raise an error on failure.

### If a chat doesn’t connect

- **Nothing appears:** confirm the hook is trusted, the absolute path points at the current build, and Codex was started in the Rex pane. Send a prompt there to refresh the binding.
- **History opens but sending is unavailable:** return to the bound Rex pane. Rat refuses to send if the session, pane or agent process no longer matches, or if the pane is busy.
- **Rat can’t find Rex:** put its CLI on your PATH or launch Rat with `RAT_REX` set to the executable’s absolute path.
- **Rex access looks right but setup still fails:** run `./scripts/check-setup.sh --in-rex` inside the affected pane. It checks the link without reading or modifying hooks or credentials.

## Development and release

Run `swift test -Xswiftc -warnings-as-errors` for the Swift suite and `./scripts/smoke-packaged-hook.sh` for the packaged hook. The Rust ACP fixture has [separate commands](rust/rat-core/README.md).

The [release preflight](docs/RELEASE-PREFLIGHT.md) covers inspection of a local bundle and the evidence required for a future distribution build.

[Codex hooks](https://developers.openai.com/codex/hooks) · [Rex API](https://www.superlogical.com/rex/docs/reference/api)
