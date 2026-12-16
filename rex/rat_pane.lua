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
  local f = io.open(path, "rb")
  if not f then return false end
  local ok = f:read(0)
  f:close()
  return ok ~= nil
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
    fallbacks[#fallbacks + 1] = home:gsub("/+$", "") .. "/.local/share/rex/plugins/.amber/bin/" .. expanded
  end
  for _, candidate in ipairs(fallbacks) do
    if file_exists(candidate) then
      return candidate
    end
  end
  return nil
end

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
  assert(options.transparent == nil or type(options.transparent) == "boolean",
    "transparent must be a boolean")
  assert(options.ssh == nil or type(options.ssh) == "boolean",
    "ssh must be a boolean")
  if options.bin ~= nil then
    assert(type(options.bin) == "string" and options.bin ~= "",
      "Set options.bin to a non-empty rat-chat path or binary name")
  end

  if renderer == "tui" or (renderer == "auto" and has_tui_config(options)) then
    validate_tui_options(options)
  end

  local function resolve_mode()
    if renderer == "tui" then
      return "tui", nil
    end
    local bin = find_binary(options.bin or "rat-chat")
    if bin then
      return "pixel", bin
    end
    if renderer == "pixel" then
      error("rat-chat binary not found; set options.bin or install rat-chat on PATH or .amber/bin", 0)
    end
    if has_tui_config(options) then
      validate_tui_options(options)
      return "tui", nil
    end
    error("rat-chat binary not found and no legacy python/launcher/config fallback is configured", 0)
  end

  local function launch(ctx, args, action)
    local mode, bin = resolve_mode()
    local allow_remote = (mode == "pixel" and options.ssh == true)
    if not ctx.session_id or not ctx.block_id or (ctx.server and not allow_remote) then
      error("Choose a local Rex terminal pane", 0)
    end
    if type(args.state) ~= "string" or args.state:sub(1, 1) ~= "/" then
      error("Set state to an absolute path", 0)
    end

    local command
    if mode == "pixel" then
      command = { bin, action, args.state }
      if action == "new" and type(options.owner) == "string" and options.owner ~= "" then
        command[#command + 1] = "--owner"
        command[#command + 1] = expand_home(options.owner)
      end
      if options.transparent == true then
        command[#command + 1] = "--transparent"
      end
      if action == "new" and type(options.agent) == "table" and #options.agent > 0 then
        command[#command + 1] = "--"
        for _, arg in ipairs(options.agent) do
          command[#command + 1] = arg
        end
      end
    else
      command = {
        options.python, options.launcher, "--config", options.config, action, args.state,
      }
    end

    local result, err = rex.call("session.new_split", {
      session_id = ctx.session_id, anchor_id = ctx.block_id,
      direction = "horizontal", side = "after", focus = true,
      layout = { block = {
        flavor = "com.superlogical.terminal.shell", label = "Rat ACP",
        options = { command = command },
      } },
    })
    if err then error(err, 0) end
    return result
  end

  rex.action {
    name = "rat_pane_new", title = "Rat: New ACP Pane", args = { state = "string" },
    run = function(ctx, args) return launch(ctx, args, "new") end,
  }
  rex.action {
    name = "rat_pane_open", title = "Rat: Reopen ACP Pane", args = { state = "string" },
    run = function(ctx, args) return launch(ctx, args, "open") end,
  }
end
