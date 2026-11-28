# Rat

Rat is a native Mac chat view for an existing Codex conversation in Rex. Start Codex in a Rex terminal as usual. Rat follows the same transcript and sends through the same pane. The pane stays available for slash commands, approvals, and terminal work when Rat is closed.

## Start locally

Requires macOS 14+, Swift 5.9+, Rex with the `rex` CLI on PATH, and Codex CLI 0.166 or newer with hooks.

```sh
scripts/build-app.sh
open dist/Rat.app
```

Rat finds Rex on the Mac where it runs using `PATH` and standard local install directories. Set `RAT_REX` to the absolute CLI path when launching Rat from a custom setup.

Add the following hook entries to your existing Codex hooks. Replace the sample path with the absolute path printed by the build script plus `/Contents/MacOS/Rat`. Quote paths containing spaces.

```json
{
  "hooks": {
    "SessionStart": [
      {"hooks": [{"type": "command", "command": "\"/path/to/dist/Rat.app/Contents/MacOS/Rat\" bind-codex"}]}
    ],
    "UserPromptSubmit": [
      {"hooks": [{"type": "command", "command": "\"/path/to/dist/Rat.app/Contents/MacOS/Rat\" bind-codex"}]}
    ]
  }
}
```

Use Codex’s `/hooks` screen to review and trust the new hook. Start Codex in a **local Mac Rex pane**. After the first terminal message, select the discovered thread in Rat. Rat keeps a local association between that pane and Codex’s own transcript. If you switch conversations in Codex, Rat follows the new binding after the hook reports it. A historical pane can be read after closing it. Sending requires the same live Codex process that supplied the current association.

For the optional Rex palette command, load [`rex/rat.lua`](rex/rat.lua) from your Rex `init.lua` and reload Rex configuration. Register Rat’s URL handler by opening the app once. **Open as Rat Chat** opens the focused pane in the app. This first slice supports the local Mac Rex server. It does not install anything into Rex or Codex automatically.

## Scope

The timeline shows completed user and assistant messages. It skips injected context, reasoning, and tool events. The transcript format is tied to the supported Codex version and can change. Rat reads completed records, validates the transcript’s thread ID, and avoids forwarding input if the process or association changed. Use the native terminal for approval prompts and when Codex is busy. An embedded Rex view, remote transcripts, and additional harnesses are future work.

```sh
export TMPDIR="$HOME/.cache/rat/tmp"
mkdir -p "$TMPDIR"
swift test
```

[Codex hooks](https://developers.openai.com/codex/hooks) · [Rex API](https://www.superlogical.com/rex/docs/reference/api)
