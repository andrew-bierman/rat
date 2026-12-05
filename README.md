# Rat

**Native Mac chat for Codex in Rex.**

Rat’s macOS app gives an existing Rex-backed Codex conversation a standalone SwiftUI chat window bound to its originating session and pane. Start the agent in Rex, then open its conversation in Rat. Both views use the same session: there’s no second agent, no new API key, and closing Rat leaves the terminal running.

## What works today

| Use case | Status |
| --- | --- |
| View and reply to a bound Codex session from the standalone macOS app | Implemented |
| Open native SwiftUI chats inside Rex panels | Optional launcher callback available. A working in-panel host is pending. |
| OpenCode, Claude Code, Gemini CLI and other agent harnesses | Not supported by the current build |
| Native Linux client | Planned after the Mac workflow is verified |

The app shows completed user and assistant messages. Use the original Rex pane for approval prompts, slash commands, live tool output, and other terminal interactions. You can read history after the pane closes; sending requires the live bound process.

## Try it on Mac

You need macOS 14 or later, Swift 5.9 or later, a local Rex installation with its CLI, and Codex CLI 0.166 or later with hooks.

```sh
git clone https://github.com/andrew-bierman/rat.git
cd rat
./scripts/check-setup.sh
./scripts/build-app.sh
open dist/Rat.app
```

The development build is ad-hoc signed. It isn’t a notarized public download.

### Connect a chat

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

A native panel integration can load the Lua chunk with an optional launcher function. The function receives the Rex action context and the same scoped Rat URL. Return `true` after opening the panel, `false` if the capability is unavailable before any side effects, or raise an error on failure. Rat ships the launcher boundary and standalone fallback.

### If a chat doesn’t connect

- **Nothing appears:** confirm the hook is trusted, the absolute path points at the current build, and Codex was started in the Rex pane. Send a prompt there to refresh the binding.
- **History opens but sending is unavailable:** return to the bound Rex pane. Rat refuses to send if the session, pane or agent process no longer matches, or if the pane is busy.
- **Rat can’t find Rex:** put its CLI on your PATH or launch Rat with `RAT_REX` set to the executable’s absolute path.
- **Rex access looks right but setup still fails:** run `./scripts/check-setup.sh --in-rex` inside the affected pane. It checks the link without reading or modifying hooks or credentials.

## Adding more agents

Rat’s direction is one session interface with harness-specific adapters and platform-specific native views. Keep Rex ownership, transcript parsing, and the send path separate from SwiftUI. [Agent Client Protocol](https://agentclientprotocol.com/get-started/agents) is an adapter candidate for a future harness integration. The current build supports Codex through its Rex pane. See [agent adapter and release gates](docs/AGENT-ADAPTERS.md).

## Development and release

Run `swift test -Xswiftc -warnings-as-errors` for the Swift tests and `./scripts/smoke-packaged-hook.sh` for the packaged hook smoke check. A public build also needs real Rex session acceptance, a Developer ID signature, notarization and stapling, and checksummed downloads for the announced architectures. The [release gates](docs/AGENT-ADAPTERS.md#release-gates) separate these from local tests.

[Codex hooks](https://developers.openai.com/codex/hooks) · [Rex API](https://www.superlogical.com/rex/docs/reference/api)
