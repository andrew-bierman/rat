#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
export TMPDIR="${TMPDIR:-$HOME/.cache/rat-pixel/tmp}"
mkdir -p "$TMPDIR"

lua_bin=""
if command -v luajit >/dev/null 2>&1; then
  lua_bin="$(command -v luajit)"
elif command -v lua >/dev/null 2>&1; then
  lua_bin="$(command -v lua)"
else
  echo "Neither luajit nor lua found on PATH" >&2
  exit 1
fi

scratch="$(mktemp -d "$TMPDIR/rex-pane-test.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT

# 1. Existing Tests/Rex/launcher.lua must still pass.
(cd "$repo_root" && "$lua_bin" Tests/Rex/launcher.lua)
echo "PASS: Tests/Rex/launcher.lua"

# Create stub rat-chat binary in PATH and in Amber .amber/bin
mkdir -p "$scratch/path_bin" "$scratch/amber/bin" "$scratch/home/.local/share/rex/plugins/.amber/bin"
cat > "$scratch/path_bin/rat-chat" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$scratch/path_bin/rat-chat"
cp "$scratch/path_bin/rat-chat" "$scratch/amber/bin/rat-chat"
cp "$scratch/path_bin/rat-chat" "$scratch/home/.local/share/rex/plugins/.amber/bin/rat-chat"
cp "$scratch/path_bin/rat-chat" "$scratch/explicit-rat-chat"

# 2. Test rex/rat_pane.lua in pixel mode, auto mode, Amber .amber/bin, and legacy tui fallback
env -i \
  HOME="$scratch/home" \
  PATH="$scratch/path_bin:/usr/bin:/bin" \
  TMPDIR="$TMPDIR" \
  "$lua_bin" - "$repo_root" "$scratch" <<'LUA'
local repo_root, scratch = arg[1], arg[2]
package.path = repo_root .. "/rex/?.lua;" .. package.path

local actions = {}
local calls = {}
rex = {
  action = function(spec) actions[spec.name] = spec end,
  call = function(method, params)
    calls[#calls + 1] = { method = method, params = params }
    return { ok = true }, nil
  end,
  layout = { block = function(spec) return spec end },
  session = { new_window = function(spec) return spec, nil end },
}

local rat_pane = dofile(repo_root .. "/rex/rat_pane.lua")
local local_ctx = { session_id = "s1", block_id = "b1" }
local remote_ctx = { session_id = "s1", block_id = "b1", server = "ssh-box" }

-- Case A: pixel mode with explicit bin, transparent=true, ssh=true
rat_pane({
  renderer = "pixel",
  bin = scratch .. "/explicit-rat-chat",
  transparent = true,
  ssh = true,
  owner = "/opt/bin/rat-rex-owner",
  agent = { "/opt/bin/opencode", "acp" },
})
assert(actions.rat_pane_new and actions.rat_pane_new.title == "Rat: New ACP Pane")
assert(actions.rat_pane_open and actions.rat_pane_open.title == "Rat: Reopen ACP Pane")

actions.rat_pane_new.run(remote_ctx, { state = "/tmp_state/s1" })
local cmd = calls[#calls].params.layout.block.options.command
assert(cmd[1] == scratch .. "/explicit-rat-chat", "expected explicit bin")
assert(cmd[2] == "new" and cmd[3] == "/tmp_state/s1")
assert(cmd[4] == "--owner" and cmd[5] == "/opt/bin/rat-rex-owner")
assert(cmd[6] == "--transparent")
assert(cmd[7] == "--" and cmd[8] == "/opt/bin/opencode" and cmd[9] == "acp")

actions.rat_pane_open.run(local_ctx, { state = "/tmp_state/s1" })
local open_cmd = calls[#calls].params.layout.block.options.command
assert(open_cmd[1] == scratch .. "/explicit-rat-chat")
assert(open_cmd[2] == "open" and open_cmd[3] == "/tmp_state/s1")
assert(open_cmd[4] == "--transparent" and open_cmd[5] == nil)

-- Case B: pixel mode without ssh rejects remote ctx.server
rat_pane({ renderer = "pixel", bin = scratch .. "/explicit-rat-chat" })
local ok_remote, err_remote = pcall(actions.rat_pane_new.run, remote_ctx, { state = "/tmp_state/s2" })
assert(not ok_remote and tostring(err_remote):find("Choose a local Rex terminal pane", 1, true))

-- Case C: auto mode finds rat-chat on PATH
rat_pane({})
actions.rat_pane_new.run(local_ctx, { state = "/tmp_state/s3" })
assert(calls[#calls].params.layout.block.options.command[1] == scratch .. "/path_bin/rat-chat")

-- Case D: explicit tui mode forces legacy python/launcher/config even when rat-chat is on PATH
rat_pane({
  renderer = "tui",
  python = "/usr/bin/python3",
  launcher = "/opt/rat/scripts/rat-pane",
  config = "/opt/rat/pane.json",
})
actions.rat_pane_new.run(local_ctx, { state = "/tmp_state/s4" })
local tui_cmd = calls[#calls].params.layout.block.options.command
assert(tui_cmd[1] == "/usr/bin/python3")
assert(tui_cmd[2] == "/opt/rat/scripts/rat-pane")
assert(tui_cmd[3] == "--config" and tui_cmd[4] == "/opt/rat/pane.json")
assert(tui_cmd[5] == "new" and tui_cmd[6] == "/tmp_state/s4")
local ok_tui_remote = pcall(actions.rat_pane_new.run, remote_ctx, { state = "/tmp_state/s4" })
assert(not ok_tui_remote)

-- Case E: init.lua loads cleanly and exposes rat_open_chat, rat_pane_new, rat_pane_open
actions = {}
local mod = dofile(repo_root .. "/init.lua")
assert(type(mod) == "table" and type(mod.setup) == "function")
mod.setup({ transparent = true })
assert(actions.rat_open_chat, "rat_open_chat missing")
assert(actions.rat_pane_new, "rat_pane_new missing")
assert(actions.rat_pane_open, "rat_pane_open missing")
LUA
echo "PASS: pixel mode, ssh/transparent, tui override, init.lua"

# 3. Test Amber .amber/bin discovery and legacy fallback when rat-chat is NOT on PATH
env -i \
  HOME="$scratch/home" \
  PATH="/usr/bin:/bin" \
  AMBER_PREFIX="$scratch/amber" \
  TMPDIR="$TMPDIR" \
  "$lua_bin" - "$repo_root" "$scratch" <<'LUA'
local repo_root, scratch = arg[1], arg[2]
local actions, calls = {}, {}
rex = {
  action = function(spec) actions[spec.name] = spec end,
  call = function(method, params)
    calls[#calls + 1] = { method = method, params = params }
    return { ok = true }, nil
  end,
}
local rat_pane = dofile(repo_root .. "/rex/rat_pane.lua")
rat_pane({})
actions.rat_pane_new.run({ session_id = "s1", block_id = "b1" }, { state = "/tmp_state/amber" })
assert(calls[#calls].params.layout.block.options.command[1] == scratch .. "/amber/bin/rat-chat")
LUA
echo "PASS: Amber .amber/bin discovery"

# 4. Test legacy { python, launcher, config } fallback when rat-chat is absent everywhere
env -i \
  HOME="$scratch/no_rat_chat_home" \
  PATH="/usr/bin:/bin" \
  TMPDIR="$TMPDIR" \
  "$lua_bin" - "$repo_root" <<'LUA'
local repo_root = arg[1]
local actions, calls = {}, {}
rex = {
  action = function(spec) actions[spec.name] = spec end,
  call = function(method, params)
    calls[#calls + 1] = { method = method, params = params }
    return { ok = true }, nil
  end,
}
local rat_pane = dofile(repo_root .. "/rex/rat_pane.lua")
rat_pane({
  python = "/usr/bin/python3",
  launcher = "/opt/rat/experiments/kittybrowser/rex_chat.py",
  config = "/opt/rat/pane.json",
})
actions.rat_pane_open.run({ session_id = "s1", block_id = "b1" }, { state = "/tmp_state/legacy" })
local cmd = calls[#calls].params.layout.block.options.command
assert(cmd[1] == "/usr/bin/python3")
assert(cmd[2] == "/opt/rat/experiments/kittybrowser/rex_chat.py")
assert(cmd[3] == "--config" and cmd[4] == "/opt/rat/pane.json")
assert(cmd[5] == "open" and cmd[6] == "/tmp_state/legacy")
LUA
echo "PASS: legacy python/launcher/config fallback"
