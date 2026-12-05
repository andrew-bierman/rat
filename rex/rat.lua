-- Optional adapter passed when loading this chunk. Return true after opening a
-- panel, false if unavailable before any side effects, or raise on failure.
local launch_panel = ...

local function encode(value)
  return (value:gsub("([^%w%-._~])", function(c)
    return string.format("%%%02X", string.byte(c))
  end))
end

rex.action {
  name = "rat_open_chat",
  title = "Open as Rat Chat",
  description = "Open the originating local Codex pane in Rat.",
  run = function(ctx)
    if not ctx.block_id or not ctx.session_id or ctx.server then return end
    local url = "rat://pane?session=" .. encode(ctx.session_id) .. "&id=" .. encode(ctx.block_id)
    if type(launch_panel) == "function" then
      local opened = launch_panel(ctx, url)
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
