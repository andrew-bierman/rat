# Rat Pixel preview

This read-only experiment renders a synthetic Rat conversation in a Rex pane using Pixel's native React renderer and Kitty graphics. It uses the same `rat.transcript.v1` message shape as Rat's SwiftUI app. The preview has no live harness connection.

## Run

Requires Bun 1.3.14 or newer, Node.js 22 or newer, and a Rex server that supports Kitty graphics. From this directory:

```sh
export TMPDIR="$HOME/.cache/rat/pixel-tmp"
mkdir -p "$TMPDIR"
bun install --ignore-scripts --frozen-lockfile
bun run check
bun run build
rex run --focus=false -c "$PWD" -- node dist/main.js
```

Use Ctrl+C to close the preview. Preserve `--ignore-scripts` on install. The default Pixel launcher loads Electron, and Pixel's postinstall can download it. This experiment uses the published `@zenbu-labs/pixel/core` API with the platform's Rust N-API addon. It renders directly to the pane's TTY.

To check that the renderer presented graphics without interacting with the desktop, run `node dist/main.js` in an owned Rex pane with `RAT_PIXEL_PROOF` set to a new file under your disk-backed scratch directory. The process exits after writing the observed renderer and frame count. A zero exit requires Kitty rendering and at least one presented frame. The probe does not verify how the layout appears on a connected screen.

[Pixel renderer documentation](https://github.com/zenbu-labs/terminal-browser/tree/main/pixel)
