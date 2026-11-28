# Rat Chromium pane

An optional frontend that uses Pixel’s Chromium WebView to render Rat in a Rex terminal. React renders Rat’s versioned transcript and Streamdown renders completed assistant Markdown. The existing Rat bridge still owns thread validation and sending. The SwiftUI, RexWeb, and native Pixel paths are unchanged.

## Run in a local Rex split

Build Rat.app and bind its Codex hook using the [main setup](../../README.md). This prototype takes the path of that local Rat executable and the existing Rex session and pane IDs.

```sh
export TMPDIR="$HOME/.cache/rat/chromium-tmp"
mkdir -p "$TMPDIR"
bun install --frozen-lockfile
bun run check
bun run build
rex run -s "$CODEX_REX_SESSION" -b "$CODEX_REX_BLOCK" --split=right --focus=false -- \
  "$PWD/run.sh" "$RAT_APP/Contents/MacOS/Rat" "$CODEX_REX_SESSION" "$CODEX_REX_BLOCK"
```

Requires Bun 1.3.14+, Node.js 22+, Python 3, and a Kitty-capable Rex server. Run the commands from this directory. Pixel’s trusted install script checks and installs the patched Electron binary for this optional frontend. The native Pixel preview is a separate experiment that skips this download.

The transcript is read and sent on the host with the bound Codex pane. The launcher uses the existing per-pane loopback capability, and Chromium is limited to the exact local origin. Assistant links and images are displayed as text.

Rat borrows AI Elements’ composition of a message response around Streamdown. This frontend keeps the small message and composer wrappers local, so it does not pull in Next.js, AI SDK, or the shadcn registry runtime. [AI Elements message component](https://elements.ai-sdk.dev/components/message)
