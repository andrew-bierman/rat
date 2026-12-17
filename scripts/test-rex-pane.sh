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
assert(actions.rex_chat_new and actions.rex_chat_new.title == "Chat: New ACP Pane")
assert(actions.rex_chat_open and actions.rex_chat_open.title == "Chat: Reopen ACP Pane")

actions.rex_chat_new.run(remote_ctx, { state = "/tmp_state/s1" })
local cmd = calls[#calls].params.layout.block.options.command
assert(cmd[1] == scratch .. "/explicit-rat-chat", "expected explicit bin")
assert(cmd[2] == "new" and cmd[3] == "/tmp_state/s1")
assert(cmd[4] == "--owner" and cmd[5] == "/opt/bin/rat-rex-owner")
assert(cmd[6] == "--transparent")
assert(cmd[7] == "--" and cmd[8] == "/opt/bin/opencode" and cmd[9] == "acp")

actions.rex_chat_open.run(local_ctx, { state = "/tmp_state/s1" })
local open_cmd = calls[#calls].params.layout.block.options.command
assert(open_cmd[1] == scratch .. "/explicit-rat-chat")
assert(open_cmd[2] == "open" and open_cmd[3] == "/tmp_state/s1")
assert(open_cmd[4] == "--transparent" and open_cmd[5] == nil)

-- Case B: pixel mode without ssh rejects remote ctx.server
rat_pane({ renderer = "pixel", bin = scratch .. "/explicit-rat-chat" })
local ok_remote, err_remote = pcall(actions.rex_chat_new.run, remote_ctx, { state = "/tmp_state/s2" })
assert(not ok_remote and tostring(err_remote):find("Choose a local Rex terminal pane", 1, true))

-- Case C: auto mode finds rat-chat on PATH
rat_pane({})
actions.rex_chat_new.run(local_ctx, { state = "/tmp_state/s3" })
assert(calls[#calls].params.layout.block.options.command[1] == scratch .. "/path_bin/rat-chat")

-- Case D: explicit tui mode forces legacy python/launcher/config even when rat-chat is on PATH
rat_pane({
  renderer = "tui",
  python = "/usr/bin/python3",
  launcher = "/opt/rat/scripts/rat-pane",
  config = "/opt/rat/pane.json",
})
actions.rex_chat_new.run(local_ctx, { state = "/tmp_state/s4" })
local tui_cmd = calls[#calls].params.layout.block.options.command
assert(tui_cmd[1] == "/usr/bin/python3")
assert(tui_cmd[2] == "/opt/rat/scripts/rat-pane")
assert(tui_cmd[3] == "--config" and tui_cmd[4] == "/opt/rat/pane.json")
assert(tui_cmd[5] == "new" and tui_cmd[6] == "/tmp_state/s4")
local ok_tui_remote = pcall(actions.rex_chat_new.run, remote_ctx, { state = "/tmp_state/s4" })
assert(not ok_tui_remote)

-- Case E: init.lua loads cleanly and exposes rex_chat, rex_chat_new, rex_chat_open while hiding legacy rat_* actions by default
actions = {}
local reg_counts = {}
rex.action = function(spec)
  actions[spec.name] = spec
  reg_counts[spec.name] = (reg_counts[spec.name] or 0) + 1
end
local mod = dofile(repo_root .. "/init.lua")
assert(type(mod) == "table" and type(mod.setup) == "function")
mod.setup({ transparent = true })
assert(actions.rex_chat, "rex_chat missing")
assert(actions.rex_chat.title == "Chat: Open (Focused Pane or Pick)")
assert(actions.rex_chat.category == "Chat")
assert(type(actions.rex_chat.description) == "string" and actions.rex_chat.description ~= "")
assert(type(actions.rex_chat.keywords) == "string" and actions.rex_chat.keywords:find("rex", 1, true) and actions.rex_chat.keywords:find("claude", 1, true))
assert(actions.rex_chat.args and actions.rex_chat.args.theme == "string?")
assert(actions.rex_chat_new and actions.rex_chat_new.title == "Chat: New ACP Pane" and actions.rex_chat_new.category == "Chat")
assert(actions.rex_chat_open and actions.rex_chat_open.title == "Chat: Reopen ACP Pane" and actions.rex_chat_open.category == "Chat")
assert(actions.rat_open_chat == nil, "rat_open_chat should not be registered by default")
assert(actions.rat_chat == nil, "rat_chat should not be registered by default")
assert(actions.rat_pane_new == nil, "rat_pane_new should not be registered by default")
assert(actions.rat_pane_open == nil, "rat_pane_open should not be registered by default")

-- Case F: legacy_rat_actions = true registers legacy rat_* actions alongside rex_chat*
actions = {}
reg_counts = {}
mod.setup({ transparent = true, legacy_rat_actions = true })
assert(actions.rex_chat and actions.rex_chat_new and actions.rex_chat_open)
assert(actions.rat_open_chat, "rat_open_chat missing when legacy_rat_actions = true")
assert(reg_counts.rat_open_chat == 1, "expected rat_open_chat registered once, got " .. tostring(reg_counts.rat_open_chat))
assert(actions.rat_chat and actions.rat_chat.category == "Chat" and type(actions.rat_chat.keywords) == "string")
assert(actions.rat_pane_new and actions.rat_pane_new.category == "Chat" and type(actions.rat_pane_new.keywords) == "string")
assert(actions.rat_pane_open and actions.rat_pane_open.category == "Chat" and type(actions.rat_pane_open.keywords) == "string")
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
actions.rex_chat_new.run({ session_id = "s1", block_id = "b1" }, { state = "/tmp_state/amber" })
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
actions.rex_chat_open.run({ session_id = "s1", block_id = "b1" }, { state = "/tmp_state/legacy" })
local cmd = calls[#calls].params.layout.block.options.command
assert(cmd[1] == "/usr/bin/python3")
assert(cmd[2] == "/opt/rat/experiments/kittybrowser/rex_chat.py")
assert(cmd[3] == "--config" and cmd[4] == "/opt/rat/pane.json")
assert(cmd[5] == "open" and cmd[6] == "/tmp_state/legacy")
LUA
echo "PASS: legacy python/launcher/config fallback"

# 5. Test focus-aware rat_chat action, binary fallbacks, panel placement, and picker
mkdir -p "$scratch/chat_home/.local/bin" "$scratch/xdg_data/rat-chat/sessions/existing_session"
cat > "$scratch/chat_home/.local/bin/opencode" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$scratch/chat_home/.local/bin/opencode"
cp "$scratch/path_bin/rat-chat" "$scratch/chat_home/.local/bin/rat-rex-owner"
cp "$scratch/path_bin/rat-chat" "$scratch/path_bin/gemini"
: > "$scratch/xdg_data/rat-chat/sessions/existing_session/sock"

env -i \
  HOME="$scratch/chat_home" \
  XDG_DATA_HOME="$scratch/xdg_data" \
  PATH="$scratch/path_bin:/usr/bin:/bin" \
  TMPDIR="$TMPDIR" \
  "$lua_bin" - "$repo_root" "$scratch" <<'LUA'
local repo_root, scratch = arg[1], arg[2]
local actions, calls = {}, {}
local block_procs = {
  ["block:oc"] = {
    foreground = { name = "opencode", argv0 = "/opt/bin/opencode" },
    cwd = "/Users/test/repo-a",
  },
  ["block:shell"] = {
    foreground = { name = "zsh", argv0 = "-zsh" },
    cwd = "/Users/test/repo-b",
  },
  ["block:gem"] = {
    child = { name = "gemini", argv0 = "gemini" },
    cwd = "/Users/test/repo-c",
  },
}
local view_tree = {
  layout = {
    first = { block = { id = "block:shell", flavor = "com.superlogical.terminal.shell" } },
    second = { block = { id = "block:gem", flavor = "com.superlogical.terminal.shell" } },
  },
}
local pick_requests = {}
local next_pick = nil

rex = {
  action = function(spec) actions[spec.name] = spec end,
  call = function(method, params)
    calls[#calls + 1] = { method = method, params = params }
    if method == "session.view" then
      return view_tree, nil
    end
    return { ok = true }, nil
  end,
  block = {
    call = function(flavor, method, params)
      assert(flavor == "com.superlogical.terminal" and method == "process")
      return block_procs[params.block_id], nil
    end,
  },
  exec = function(argv, opts)
    if argv[1] == "ls" then
      return { stdout = "existing_session\n", status = 0 }, nil
    end
    return { stdout = "", status = 0 }, nil
  end,
  ui = {
    pick = function(spec)
      pick_requests[#pick_requests + 1] = spec
      return next_pick
    end,
  },
}

local rat_pane = dofile(repo_root .. "/rex/rat_pane.lua")
rat_pane({})
assert(actions.rex_chat and actions.rex_chat.title == "Chat: Open (Focused Pane or Pick)")

-- 5a: Focused on an opencode pane -> auto-launches `new` in session.new_layer with opencode acp, --owner, cwd, and deterministic state dir
actions.rex_chat.run({ session_id = "s1", block_id = "block:oc" }, {})
local c1 = calls[#calls]
assert(c1.method == "session.new_layer", "expected session.new_layer, got " .. tostring(c1.method))
assert(c1.params.bounds[1] == 0.1 and c1.params.bounds[4] == 0.88)
assert(c1.params.layout.block.options.cwd == "/Users/test/repo-a")
local cmd1 = c1.params.layout.block.options.command
local expected_oc_state = scratch .. "/xdg_data/rat-chat/sessions/block_oc"
assert(cmd1[1] == scratch .. "/path_bin/rat-chat")
assert(cmd1[2] == "new" and cmd1[3] == expected_oc_state)
assert(cmd1[4] == "--owner" and cmd1[5] == scratch .. "/chat_home/.local/bin/rat-rex-owner")
assert(cmd1[6] == "--" and cmd1[7] == scratch .. "/chat_home/.local/bin/opencode" and cmd1[8] == "acp")

-- 5b: Focused on a pane whose <state_dir>/sock already exists -> auto-launches `open <state_dir>` in session.new_layer
local existing_oc_sock_dir = scratch .. "/xdg_data/rat-chat/sessions/block_oc"
os.execute("mkdir -p '" .. existing_oc_sock_dir .. "' && : > '" .. existing_oc_sock_dir .. "/sock'")
actions.rex_chat.run({ session_id = "s1", block_id = "block:oc" }, {})
local c2 = calls[#calls]
assert(c2.method == "session.new_layer")
local cmd2 = c2.params.layout.block.options.command
assert(cmd2[2] == "open" and cmd2[3] == existing_oc_sock_dir)

-- 5c: Focused on a plain shell -> calls rex.ui.pick with existing sessions + running agent panes + new agent options
next_pick = nil
local cancel_res = actions.rex_chat.run({ session_id = "s1", block_id = "block:shell" }, {})
assert(cancel_res == nil, "cancel should return nil cleanly")
assert(#pick_requests == 1)
local items = pick_requests[1].items
local has_attach, has_pane, has_new_oc, has_new_gem = false, false, false, false
for _, item in ipairs(items) do
  if item.id == "attach:" .. scratch .. "/xdg_data/rat-chat/sessions/existing_session" then has_attach = true end
  if item.id == "pane:block:gem" then has_pane = true end
  if item.id == "new:opencode" then has_new_oc = true end
  if item.id == "new:gemini" then has_new_gem = true end
end
assert(has_attach, "missing attach item in picker")
assert(has_pane, "missing running agent pane item in picker")
assert(has_new_oc, "missing + New OpenCode ACP Chat item in picker")
assert(has_new_gem, "missing + New Gemini ACP Chat item in picker")

-- Pick the running gemini pane with placement="split"
next_pick = { id = "pane:block:gem" }
actions.rex_chat.run({ session_id = "s1", block_id = "block:shell" }, { placement = "split" })
local c3 = calls[#calls]
assert(c3.method == "session.new_split", "expected session.new_split when placement=split")
assert(c3.params.layout.block.options.cwd == "/Users/test/repo-c")
local cmd3 = c3.params.layout.block.options.command
assert(cmd3[2] == "new" and cmd3[3] == scratch .. "/xdg_data/rat-chat/sessions/block_gem")
assert(cmd3[6] == "--" and cmd3[7] == scratch .. "/path_bin/gemini" and cmd3[8] == "--acp")

-- 5d: --theme forwarding via options.theme and args.theme override
rat_pane({ theme = "tokyo-night" })
actions.rex_chat.run({ session_id = "s1", block_id = "block:oc" }, {})
local cmd_theme_opt = calls[#calls].params.layout.block.options.command
assert(cmd_theme_opt[4] == "--theme" and cmd_theme_opt[5] == "tokyo-night", "expected options.theme forwarded")

actions.rex_chat.run({ session_id = "s1", block_id = "block:oc" }, { theme = "nord" })
local cmd_theme_arg = calls[#calls].params.layout.block.options.command
assert(cmd_theme_arg[4] == "--theme" and cmd_theme_arg[5] == "nord", "expected args.theme override forwarded")
LUA
echo "PASS: rat_chat focus detection, sock attach, picker, placement, and --theme"

# 6. Test rex-chat binary discovery preference over rat-chat
cp "$scratch/path_bin/rat-chat" "$scratch/path_bin/rex-chat"
env -i \
  HOME="$scratch/home" \
  PATH="$scratch/path_bin:/usr/bin:/bin" \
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
actions.rex_chat.run({ session_id = "s1", block_id = "b1" }, { state = "/tmp_state/rex-bin" })
assert(calls[#calls].params.layout.block.options.command[1] == scratch .. "/path_bin/rex-chat",
  "expected rex-chat to be preferred over rat-chat")
LUA
echo "PASS: rex-chat binary discovery"
