# Rat

Rat is a native Mac chat view for an existing Codex conversation in Rex. Start Codex in a Rex terminal as usual. Rat follows the same transcript and sends through the same pane. The pane stays available for slash commands, approvals, and terminal work when Rat is closed.

## Build and open Rat

You need macOS 14 or later, Swift 5.9 or later, Rex with its CLI, and Codex CLI 0.166 or later with hooks.

```sh
git clone https://github.com/andrew-bierman/rat.git
cd rat
scripts/build-app.sh
open dist/Rat.app
```

The local build is ad-hoc signed for development.

## Connect Codex in Rex

Run `rex whoami --json` in a local Rex pane to check the CLI connection. Rat also looks for Rex in `~/.local/bin`, `/opt/homebrew/bin`, and `/usr/local/bin`. Set `RAT_REX` to the absolute CLI path for a custom install.

Merge these entries into `~/.codex/hooks.json`, or into `hooks.json` under your configured `CODEX_HOME`. Keep existing hooks. Use the absolute bundle path from the build command plus `/Contents/MacOS/Rat`. The example quotes the executable path so it also works with spaces.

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

Start Codex in a local Rex pane and use `/hooks` to review and trust the new hook. Send a message in the pane, then select the conversation in Rat. Rat updates the binding when the hook reports a different conversation. Read history after closing the pane. Sending requires the live Codex process that supplied the binding.

To add **Open as Rat Chat** to the Rex palette, load [`rex/rat.lua`](rex/rat.lua) from your Rex `init.lua` and reload Rex configuration. Open Rat once to register its URL handler. The palette action opens the focused pane in Rat.

## Scope

Rat shows completed user and assistant messages from the local Codex transcript. It skips injected context, reasoning, and tool events. The transcript format can change between Codex versions. Rat checks the transcript's thread ID and revalidates the pane and process before sending. Handle approval prompts and busy sessions in the Rex terminal.

## Test and package

```sh
export TMPDIR="$HOME/.cache/rat/tmp"
mkdir -p "$TMPDIR"
swift test -Xswiftc -warnings-as-errors
```

Use `CFBundleShortVersionString` in [`scripts/Info.plist`](scripts/Info.plist) for the release version and the matching Git tag, such as `v0.1.0`. Increment `CFBundleVersion` for each distributed build. Build and verify the app on each architecture you intend to ship.

```sh
app=dist/Rat.app
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")
archive="Rat-v${version}-macos-$(uname -m).zip"
/usr/bin/ditto -c -k --keepParent "$app" "dist/$archive"
(cd dist && shasum -a 256 "$archive" > "$archive.sha256")
```

For a public binary, sign the app with Developer ID and the hardened runtime before packaging. Submit the ZIP for notarization, staple the ticket to `Rat.app`, then repeat packaging and checksums for the stapled app. [Apple's notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)

[Codex hooks](https://developers.openai.com/codex/hooks) · [Rex API](https://www.superlogical.com/rex/docs/reference/api)
