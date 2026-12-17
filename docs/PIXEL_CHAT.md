# PixelGUI Chat in Rex

`rat-chat` renders ACP conversations in a native WebView window inside Rex using PixelGUI (`@zenbu-labs/pixel`), React, Vercel AI Elements, and Apple Liquid Glass styling on macOS.

## Architecture

```
rat-rex-owner (Rust ACP owner + Unix socket)
  └── rat-chat (Bun binary: CLI, OwnerClient, loopback HTTP/SSE bridge)
        └── PixelGUI <WebView>
              └── React + Vercel AI Elements + Apple Liquid Glass UI
```

1. **`rat-rex-owner`** owns the ACP agent process and exposes a private Unix socket (`<state-dir>/sock`) for `discover`, `focus`, `resume`, and `request`.
2. **`rat-chat`** (`packages/rat-chat`) connects to `rat-rex-owner`, starts a loopback HTTP/SSE bridge (`127.0.0.1` with per-run bearer token), and opens a PixelGUI `<WebView>` pointing at the bundled `rat-chat-web` frontend.
3. **Frontend** (`packages/rat-chat-web`) renders streaming turns, tool calls, reasoning, and prompt input using React, Vercel AI Elements, and Apple Liquid Glass surfaces.

## Building the `rat-chat` Binary

Both the frontend (`packages/rat-chat-web`, using Bun's native bundler + `bun-plugin-tailwind`) and the host/bridge (`packages/rat-chat`, using `Bun.serve` + `bun build --compile`) are pure Bun:

```sh
# 1. Build the frontend assets with Bun + Tailwind v4
bun install --cwd packages/rat-chat-web
bun run --cwd packages/rat-chat-web build

# 2. Build/compile the standalone rat-chat binary (embeds web assets and pixel-app.cjs)
bun install --cwd packages/rat-chat
bun run --cwd packages/rat-chat build

# 3. Bootstrap the PixelGUI Electron runtime (if using the prebuilt binary standalone)
./packages/rat-chat/dist/rat-chat setup
```

Or run `./scripts/install-local.sh` to build `rat-rex-owner`, `rat-chat-web`, and `rat-chat`, install `rat-rex-owner`, `rat-chat`, `rex-chat` (symlink), and `pixel-app.cjs` into `~/.local/bin`, and run `rat-chat setup`.

`rat-chat setup` installs `@zenbu-labs/pixel` into `~/.local/share/rex-pixel` (respecting `XDG_DATA_HOME`), and `rat-chat` also auto-discovers `~/.local/share/rat-chat/pixel` (legacy fallback), `PIXEL_ELECTRON_APP`, `PIXEL_PACKAGE_DIR`, local `node_modules`, and global Bun/Homebrew installs.

Ensure `rat-rex-owner` is also available on `PATH` (or pass `--owner /path/to/rat-rex-owner` / `RAT_REX_OWNER`):

```sh
cargo build --manifest-path rust/rat-core/Cargo.toml --locked --release --features acp-wire --bin rat-rex-owner
```

## Installing with Amber

Add `andrew-bierman/rex-chat` to your `~/.config/rex/init.lua`:

```lua
local amber = dofile(os.getenv("HOME") .. "/.local/share/rex/amber/amber.lua")

amber.setup({
  plugins = {
    {
      "andrew-bierman/rex-chat",
      build = 'cargo build --manifest-path rust/rat-core/Cargo.toml --locked --release --features acp-wire --bin rat-rex-owner && mkdir -p "$AMBER_PREFIX/bin" && cp rust/rat-core/target/release/rat-rex-owner "$AMBER_PREFIX/bin/rat-rex-owner" && bun install --cwd packages/rat-chat-web && bun run --cwd packages/rat-chat-web build && bun install --cwd packages/rat-chat && bun run --cwd packages/rat-chat build && cp packages/rat-chat/dist/rat-chat "$AMBER_PREFIX/bin/rat-chat" && ln -sf rat-chat "$AMBER_PREFIX/bin/rex-chat"',
      opts = {
        renderer = "auto",
        transparent = true,
        -- ssh = true, -- allow launching from remote Rex panes (ctx.server)
      },
    },
  },
})
```

Then install and build via Amber:

```sh
amber install
amber build
```

This exposes three Rex actions:
- `rex_chat` (**Chat: Open (Focused Pane or Pick)**)
- `rex_chat_new` (**Chat: New ACP Pane**, `args = { state = "string", theme = "string?" }`)
- `rex_chat_open` (**Chat: Reopen ACP Pane**, `args = { state = "string", theme = "string?" }`)

## Configuring `rex/rat_pane.lua` Directly

### PixelGUI Mode

```lua
require("rat_pane") {
  renderer = "pixel", -- "pixel" | "tui" | "auto" (default: "auto")
  bin = "/absolute/path/to/rat-chat", -- optional; searches PATH and .amber/bin
  transparent = true, -- optional; passes --transparent to rat-chat
  ssh = false, -- optional; when true in pixel mode, allows remote ctx.server panes
  owner = "/absolute/path/to/rat-rex-owner", -- optional; passes --owner on "new"
  agent = { "/absolute/path/to/opencode", "acp" }, -- optional; passed after "--" on "new"
}
```

### TUI / HTML Fallback Mode

In `"auto"` mode (the default), `rat_pane.lua` prefers `rat-chat` if found via `options.bin`, `PATH`, or Amber's `.amber/bin`, and falls back to the legacy Python launcher (`rex_chat.py` / `html_chat.py` via `scripts/rat-pane`) when configured:

```lua
require("rat_pane") {
  -- renderer = "auto", -- or "tui" to force legacy Python launcher
  python = "/usr/bin/python3",
  launcher = "/absolute/path/to/rat/scripts/rat-pane",
  config = "/absolute/path/to/pane.json",
}
```
