-- Explicit opt-in actions for the configured renderer (PixelGUI or legacy TUI/HTML).
local function expand_home(path)
  if type(path) ~= "string" then return path end
  local home = os.getenv("HOME")
  if home and home ~= "" and path:sub(1, 2) == "~/" then
    return home .. path:sub(2)
  end
  return path
end

local function file_exists(path)
  local f, err = io.open(path, "rb")
  if not f then
    if type(err) == "string" and (err:find("socket", 1, true) or err:find("No such device or address", 1, true)) then
      return true
    end
    return false
  end
  local ok = f:read(0)
  if ok ~= nil then
    f:close()
    return true
  end
  local _, read_err = f:read(1)
  f:close()
  return read_err == nil
end

local function find_binary(name_or_path)
  if type(name_or_path) ~= "string" or name_or_path == "" then
    return nil
  end
  local expanded = expand_home(name_or_path)
  if expanded:find("/", 1, true) then
    return file_exists(expanded) and expanded or nil
  end

  local path_env = os.getenv("PATH") or ""
  for dir in path_env:gmatch("[^:]+") do
    local candidate = dir:gsub("/+$", "") .. "/" .. expanded
    if file_exists(candidate) then
      return candidate
    end
  end

  local fallbacks = {}
  local amber_prefix = os.getenv("AMBER_PREFIX")
  if type(amber_prefix) == "string" and amber_prefix ~= "" then
    fallbacks[#fallbacks + 1] = amber_prefix:gsub("/+$", "") .. "/bin/" .. expanded
  end
  local xdg_data_home = os.getenv("XDG_DATA_HOME")
  if type(xdg_data_home) == "string" and xdg_data_home ~= "" then
    fallbacks[#fallbacks + 1] = xdg_data_home:gsub("/+$", "") .. "/rex/plugins/.amber/bin/" .. expanded
  end
  local home = os.getenv("HOME")
  if type(home) == "string" and home ~= "" then
    local home_clean = home:gsub("/+$", "")
    fallbacks[#fallbacks + 1] = home_clean .. "/.local/share/rex/plugins/.amber/bin/" .. expanded
    fallbacks[#fallbacks + 1] = home_clean .. "/.local/bin/" .. expanded
    fallbacks[#fallbacks + 1] = home_clean .. "/.bun/bin/" .. expanded
    fallbacks[#fallbacks + 1] = home_clean .. "/.opencode/bin/" .. expanded
  end
  fallbacks[#fallbacks + 1] = "/opt/homebrew/bin/" .. expanded
  fallbacks[#fallbacks + 1] = "/usr/local/bin/" .. expanded
  for _, candidate in ipairs(fallbacks) do
    if file_exists(candidate) then
      return candidate
    end
  end
  return nil
end

local function basename(path)
  if type(path) ~= "string" or path == "" then return nil end
  return path:match("([^/]+)$")
end

local function sessions_root_dir()
  local xdg = os.getenv("XDG_DATA_HOME")
  if type(xdg) == "string" and xdg ~= "" then
    return xdg:gsub("/+$", "") .. "/rat-chat/sessions"
  end
  local home = os.getenv("HOME") or ""
  return home:gsub("/+$", "") .. "/.local/share/rat-chat/sessions"
end

local function sanitize_block_id(block_id)
  return tostring(block_id):gsub("[^%w%-_]", "_")
end

local function session_state_dir(block_id)
  return sessions_root_dir() .. "/" .. sanitize_block_id(block_id)
end

local RECOGNIZED_AGENTS = {
  opencode = true,
  gemini = true,
  claude = true,
  codex = true,
}

local function has_tui_config(options)
  return options.python ~= nil or options.launcher ~= nil or options.config ~= nil
end

local function validate_tui_options(options)
  for _, field in ipairs({"python", "launcher", "config"}) do
    assert(type(options[field]) == "string" and options[field]:sub(1, 1) == "/",
      "Set the absolute Rat pane " .. field .. " path")
  end
end

return function(options)
  options = options or {}
  assert(type(options) == "table", "Rat pane options must be a table")

  local renderer = options.renderer or "auto"
  assert(renderer == "pixel" or renderer == "tui" or renderer == "auto",
    "Set renderer to pixel, tui, or auto")
  local placement = options.placement or "auto"
  assert(placement == "auto" or placement == "panel" or placement == "split",
    "Set placement to auto, panel, or split")
  local panel_bounds = options.panel_bounds or { 0.1, 0.06, 0.8, 0.88 }
  assert(type(panel_bounds) == "table" and #panel_bounds == 4,
    "panel_bounds must be a 4-element table")
  assert(options.transparent == nil or type(options.transparent) == "boolean",
    "transparent must be a boolean")
  assert(options.ssh == nil or type(options.ssh) == "boolean",
    "ssh must be a boolean")
  assert(options.legacy_rat_actions == nil or type(options.legacy_rat_actions) == "boolean",
    "legacy_rat_actions must be a boolean")
  if options.bin ~= nil then
    assert(type(options.bin) == "string" and options.bin ~= "",
      "Set options.bin to a non-empty rex-chat/rat-chat path or binary name")
  end
  if options.theme ~= nil then
    assert(type(options.theme) == "string" and options.theme ~= "",
      "Set options.theme to a non-empty theme name")
  end

  if renderer == "tui" or (renderer == "auto" and has_tui_config(options)) then
    validate_tui_options(options)
  end

  local function resolve_mode()
    if renderer == "tui" then
      return "tui", nil
    end
    local bin = options.bin and find_binary(options.bin)
      or (not options.bin and (find_binary("rex-chat") or find_binary("rat-chat")))
    if bin then
      return "pixel", bin
    end
    if renderer == "pixel" then
      error("rex-chat/rat-chat binary not found; set options.bin or install rex-chat on PATH or .amber/bin", 0)
    end
    if has_tui_config(options) then
      validate_tui_options(options)
      return "tui", nil
    end
    error("rex-chat/rat-chat binary not found and no legacy python/launcher/config fallback is configured", 0)
  end

  local function resolve_agent_command(agent_name)
    if agent_name == "opencode" then
      local bin = find_binary("opencode")
      if bin then return { bin, "acp" } end
    elseif agent_name == "gemini" then
      local bin = find_binary("gemini")
      if bin then return { bin, "--acp" } end
    elseif agent_name == "claude" then
      local bin = find_binary("claude-agent-acp")
      if bin then return { bin } end
      if type(options.agent) == "table" and #options.agent > 0 then
        return options.agent
      end
    elseif agent_name == "codex" then
      local bin = find_binary("codex-acp")
      if bin then return { bin } end
      if type(options.agent) == "table" and #options.agent > 0 then
        return options.agent
      end
    end
    return nil
  end

  local function detect_pane_agent(session_id, block_id)
    if type(rex.block) ~= "table" or type(rex.block.call) ~= "function" then
      return nil
    end
    local ok, info, call_err = pcall(rex.block.call, "com.superlogical.terminal", "process", {
      session_id = session_id,
      block_id = block_id,
    })
    if not ok or call_err or type(info) ~= "table" then
      return nil
    end

    local cwd = (type(info.cwd) == "string" and info.cwd ~= "") and info.cwd or nil
    local candidates = {}
    if type(info.foreground) == "table" then
      candidates[#candidates + 1] = info.foreground.name
      candidates[#candidates + 1] = info.foreground.argv0
    end
    if type(info.child) == "table" then
      candidates[#candidates + 1] = info.child.name
      candidates[#candidates + 1] = info.child.argv0
    end

    local recognized_agent = nil
    for _, raw in ipairs(candidates) do
      local base = basename(raw)
      if base and RECOGNIZED_AGENTS[base] then
        recognized_agent = base
        break
      end
    end

    local command = recognized_agent and resolve_agent_command(recognized_agent) or nil
    return {
      block_id = block_id,
      agent = recognized_agent,
      command = command,
      cwd = cwd,
    }
  end

  local function discover_sessions()
    local root = sessions_root_dir()
    local sessions = {}
    if type(rex.exec) ~= "function" then
      return sessions
    end
    local ok, res, err = pcall(rex.exec, { "ls", "-1", root }, { timeout = 3 })
    if not ok or err or not res then
      return sessions
    end
    local out = type(res) == "table" and res.stdout or (type(res) == "string" and res or "")
    if type(out) ~= "string" then
      return sessions
    end
    for line in out:gmatch("[^\r\n]+") do
      if line ~= "" and line ~= "." and line ~= ".." then
        local dir = root .. "/" .. line
        sessions[#sessions + 1] = {
          id = line,
          state_dir = dir,
          active = file_exists(dir .. "/sock"),
        }
      end
    end
    return sessions
  end

  local function collect_block_ids(node, seen, out)
    if type(node) ~= "table" then return end
    if type(node.block) == "table" then
      local id = node.block.id or node.block.block_id
      if type(id) == "string" and id ~= "" and not seen[id] then
        seen[id] = true
        out[#out + 1] = id
      end
    end
    if type(node.blocks) == "table" then
      for k, blk in pairs(node.blocks) do
        if type(blk) == "table" then
          local id = blk.id or blk.block_id or (type(k) == "string" and k or nil)
          if type(id) == "string" and id ~= "" and not seen[id] then
            seen[id] = true
            out[#out + 1] = id
          end
        end
      end
    end
    for _, key in ipairs({ "layout", "children", "tabs", "layers", "first", "second" }) do
      if type(node[key]) == "table" then
        collect_block_ids(node[key], seen, out)
      end
    end
    for i = 1, #node do
      if type(node[i]) == "table" then
        collect_block_ids(node[i], seen, out)
      end
    end
  end

  local function discover_agent_panes(session_id)
    local panes = {}
    local ok, view, err = pcall(rex.call, "session.view", { session_id = session_id })
    if not ok or err or type(view) ~= "table" then
      return panes
    end
    local block_ids = {}
    collect_block_ids(view, {}, block_ids)
    for _, block_id in ipairs(block_ids) do
      local info = detect_pane_agent(session_id, block_id)
      if info and info.agent and info.command then
        panes[#panes + 1] = info
      end
    end
    return panes
  end

  local function resolve_placement(args, mode, is_rat_chat)
    local effective = (args and args.placement) or placement
    assert(effective == "auto" or effective == "panel" or effective == "split",
      "Set placement to auto, panel, or split")
    if is_rat_chat then
      if effective == "split" then return "split" end
      if effective == "panel" then return "panel" end
      return mode == "pixel" and "panel" or "split"
    end
    return effective == "panel" and "panel" or "split"
  end

  local function launch(ctx, args, action, is_rat_chat)
    local mode, bin = resolve_mode()
    local allow_remote = (mode == "pixel" and options.ssh == true)
    if not ctx.session_id or not ctx.block_id or (ctx.server and not allow_remote) then
      error("Choose a local Rex terminal pane", 0)
    end
    if type(args.state) ~= "string" or args.state:sub(1, 1) ~= "/" then
      error("Set state to an absolute path", 0)
    end

    local command
    local agent_cmd = (type(args.agent) == "table" and #args.agent > 0) and args.agent or options.agent
    if mode == "pixel" then
      command = { bin, action, args.state }
      if action == "new" then
        local owner_bin = nil
        if type(options.owner) == "string" and options.owner ~= "" then
          owner_bin = expand_home(options.owner)
        else
          owner_bin = find_binary("rat-rex-owner")
        end
        if owner_bin then
          command[#command + 1] = "--owner"
          command[#command + 1] = owner_bin
        end
      end
      if options.transparent == true then
        command[#command + 1] = "--transparent"
      end
      local theme = (args and type(args.theme) == "string" and args.theme ~= "") and args.theme or options.theme
      if theme then
        command[#command + 1] = "--theme"
        command[#command + 1] = theme
      end
      if action == "new" and type(agent_cmd) == "table" and #agent_cmd > 0 then
        command[#command + 1] = "--"
        for _, arg in ipairs(agent_cmd) do
          command[#command + 1] = arg
        end
      end
    else
      command = {
        options.python, options.launcher, "--config", options.config, action, args.state,
      }
    end

    local block_options = { command = command }
    if type(args.cwd) == "string" and args.cwd ~= "" then
      block_options.cwd = args.cwd
    end
    local layout = { block = {
      flavor = "com.superlogical.terminal.shell", label = "Rat ACP",
      options = block_options,
    } }

    local target_placement = resolve_placement(args, mode, is_rat_chat)
    local result, err
    if target_placement == "panel" then
      result, err = rex.call("session.new_layer", {
        session_id = ctx.session_id,
        bounds = panel_bounds,
        focus = true,
        layout = layout,
      })
    else
      result, err = rex.call("session.new_split", {
        session_id = ctx.session_id, anchor_id = ctx.block_id,
        direction = "horizontal", side = "after", focus = true,
        layout = layout,
      })
    end
    if err then error(err, 0) end
    return result
  end

  local function run_rat_chat(ctx, args)
    args = args or {}
    local mode = resolve_mode()
    local allow_remote = (mode == "pixel" and options.ssh == true)
    if not ctx.session_id or not ctx.block_id or (ctx.server and not allow_remote) then
      error("Choose a local Rex terminal pane", 0)
    end

    local focused_info = detect_pane_agent(ctx.session_id, ctx.block_id)
    local focused_cwd = focused_info and focused_info.cwd or nil

    if type(args.state) == "string" and args.state ~= "" then
      local has_sock = file_exists(args.state .. "/sock")
      local action = has_sock and "open" or "new"
      local agent_cmd = (type(options.agent) == "table" and #options.agent > 0) and options.agent or (focused_info and focused_info.command or nil)
      return launch(ctx, {
        state = args.state,
        placement = args.placement,
        theme = args.theme,
        agent = agent_cmd,
        cwd = focused_cwd,
      }, action, true)
    end

    if args.pick ~= true then
      local state_dir = session_state_dir(ctx.block_id)
      if file_exists(state_dir .. "/sock") then
        return launch(ctx, {
          state = state_dir,
          placement = args.placement,
          theme = args.theme,
          cwd = focused_cwd,
        }, "open", true)
      end
      if focused_info and focused_info.agent and focused_info.command then
        return launch(ctx, {
          state = state_dir,
          placement = args.placement,
          theme = args.theme,
          agent = focused_info.command,
          cwd = focused_cwd,
        }, "new", true)
      end
    end

    local items = {}
    local item_actions = {}

    for _, s in ipairs(discover_sessions()) do
      local prefix = s.active and "attach:" or "reopen:"
      local id = prefix .. s.state_dir
      local label = (s.active and "Attach: " or "Reopen: ") .. s.id
      items[#items + 1] = { id = id, label = label, detail = s.state_dir }
      item_actions[id] = {
        action = "open",
        state = s.state_dir,
      }
    end

    for _, p in ipairs(discover_agent_panes(ctx.session_id)) do
      local id = "pane:" .. p.block_id
      local p_state = session_state_dir(p.block_id)
      local p_action = file_exists(p_state .. "/sock") and "open" or "new"
      items[#items + 1] = {
        id = id,
        label = "Pane: " .. p.agent .. " (" .. p.block_id .. ")",
        detail = p.cwd or p_state,
      }
      item_actions[id] = {
        action = p_action,
        state = p_state,
        agent = p.command,
        cwd = p.cwd,
      }
    end

    local new_presets = {
      { key = "opencode", label = "+ New OpenCode ACP Chat" },
      { key = "gemini", label = "+ New Gemini ACP Chat" },
      { key = "claude", label = "+ New Claude ACP Chat", bin = "claude-agent-acp" },
      { key = "codex", label = "+ New Codex ACP Chat", bin = "codex-acp" },
    }
    for _, preset in ipairs(new_presets) do
      local cmd = preset.bin and (function()
        local b = find_binary(preset.bin)
        return b and { b } or nil
      end)() or resolve_agent_command(preset.key)
      if cmd then
        local id = "new:" .. preset.key
        local state_dir = session_state_dir(ctx.block_id)
        if file_exists(state_dir .. "/sock") then
          state_dir = session_state_dir(ctx.block_id .. "-" .. tostring(os.time()))
        end
        items[#items + 1] = { id = id, label = preset.label, detail = focused_cwd or state_dir }
        item_actions[id] = {
          action = "new",
          state = state_dir,
          agent = cmd,
          cwd = focused_cwd,
        }
      end
    end

    if type(options.agent) == "table" and #options.agent > 0 then
      local id = "new:configured"
      local state_dir = session_state_dir(ctx.block_id)
      if file_exists(state_dir .. "/sock") then
        state_dir = session_state_dir(ctx.block_id .. "-" .. tostring(os.time()))
      end
      items[#items + 1] = {
        id = id,
        label = "+ New Configured ACP Chat (" .. (basename(options.agent[1]) or options.agent[1]) .. ")",
        detail = focused_cwd or state_dir,
      }
      item_actions[id] = {
        action = "new",
        state = state_dir,
        agent = options.agent,
        cwd = focused_cwd,
      }
    end

    if type(rex.ui) ~= "table" or type(rex.ui.pick) ~= "function" then
      error("rex.ui.pick is not available", 0)
    end
    local chosen = rex.ui.pick {
      title = "Rat Chat",
      placeholder = "Search sessions, agent panes, or start new…",
      items = items,
    }
    if chosen == nil then
      return nil
    end

    local chosen_id = type(chosen) == "table" and chosen.id or chosen
    local target = item_actions[chosen_id]
    if not target then
      return nil
    end

    return launch(ctx, {
      state = target.state,
      placement = args.placement,
      theme = args.theme,
      agent = target.agent,
      cwd = target.cwd,
    }, target.action, true)
  end

  rex.action {
    name = "rex_chat",
    title = "Chat: Open (Focused Pane or Pick)",
    category = "Chat",
    description = "Open Rex Chat for the focused TUI agent pane, or pick an existing session / agent.",
    keywords = "rex chat ai agent acp rat claude codex gemini opencode",
    args = { state = "string?", placement = "string?", pick = "boolean?", theme = "string?" },
    run = run_rat_chat,
  }
  rex.action {
    name = "rex_chat_new",
    title = "Chat: New ACP Pane",
    category = "Chat",
    description = "Launch a new Rex Chat ACP session in a split pane.",
    keywords = "rex chat ai agent acp",
    args = { state = "string", theme = "string?" },
    run = function(ctx, args) return launch(ctx, args, "new", false) end,
  }
  rex.action {
    name = "rex_chat_open",
    title = "Chat: Reopen ACP Pane",
    category = "Chat",
    description = "Reopen an existing Rex Chat ACP session in a split pane.",
    keywords = "rex chat ai agent acp",
    args = { state = "string", theme = "string?" },
    run = function(ctx, args) return launch(ctx, args, "open", false) end,
  }
  if options.legacy_rat_actions == true then
    rex.action {
      name = "rat_pane_new",
      title = "Rat: New ACP Pane",
      category = "Chat",
      keywords = "rex chat ai agent acp rat",
      args = { state = "string", theme = "string?" },
      run = function(ctx, args) return launch(ctx, args, "new", false) end,
    }
    rex.action {
      name = "rat_pane_open",
      title = "Rat: Reopen ACP Pane",
      category = "Chat",
      keywords = "rex chat ai agent acp rat",
      args = { state = "string", theme = "string?" },
      run = function(ctx, args) return launch(ctx, args, "open", false) end,
    }
    rex.action {
      name = "rat_chat",
      title = "Rat: Open Chat (Focused Pane or Pick)",
      category = "Chat",
      keywords = "rex chat ai agent acp rat",
      args = { state = "string?", placement = "string?", pick = "boolean?", theme = "string?" },
      run = run_rat_chat,
    }
  end
end
