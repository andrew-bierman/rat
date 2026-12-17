-- Optional adapter passed when loading this chunk. Return true after opening a
-- panel, false if unavailable before any side effects, or raise on failure.
local arg0 = ...
local launch_panel = type(arg0) == "function" and arg0 or nil

local function encode(value)
  return (value:gsub("([^%w%-._~])", function(c)
    return string.format("%%%02X", string.byte(c))
  end))
end

local open_chat_registered = false

local function register_open_chat(adapter)
  if open_chat_registered then return end
  open_chat_registered = true
  rex.action {
    name = "rat_open_chat",
    title = "Open as Rat Chat",
    description = "Open the originating local Codex pane in Rat.",
    run = function(ctx)
      if not ctx.block_id or not ctx.session_id or ctx.server then return end
      local url = "rat://pane?session=" .. encode(ctx.session_id) .. "&id=" .. encode(ctx.block_id)
      if type(adapter) == "function" then
        local opened = adapter(ctx, url)
        if opened == true then return end
        if opened ~= false then error("Rat panel adapter must return true or false", 0) end
      end

      local _, err = rex.session.new_window {
        focus = false,
        layout = rex.layout.block {
          flavor = "com.superlogical.terminal.shell",
          options = { command = { "/usr/bin/open", url } },
        },
      }
      if err then error(err, 0) end
    end,
  }
end

if type(arg0) ~= "string" and type(rex) == "table" and type(rex.action) == "function" then
  register_open_chat(launch_panel)
end

local function load_rat_pane()
  local source = debug and debug.getinfo and debug.getinfo(1, "S").source or ""
  local dir = source:match("^@?(.*)/[^/]*$")
  if dir and dir ~= "" then
    local chunk, err = loadfile(dir .. "/rat_pane.lua")
    if chunk then
      return chunk()
    end
    error(err, 0)
  end
  return require("rat_pane")
end

local M = {}

function M.setup(opts, _context)
  opts = opts or {}
  if opts.legacy_rat_actions == true then
    register_open_chat(type(opts.launch_panel) == "function" and opts.launch_panel or nil)
  end
  local register_pane = load_rat_pane()
  register_pane(opts)
  return M
end

return M
