-- Run from the repo root with lua Tests/Rex/launcher.lua.
local action
local windows = {}
rex = {
  action = function(spec) action = spec.run end,
  layout = { block = function(spec) return spec end },
  session = { new_window = function(spec) windows[#windows + 1] = spec end },
}

local register = assert(loadfile("rex/rat.lua"))
local origin = { session_id = "session:one", block_id = "block:two" }
local expected = "rat://pane?session=session%3Aone&id=block%3Atwo"

register()
action({ block_id = origin.block_id })
action({ session_id = origin.session_id, block_id = origin.block_id, server = "remote" })
assert(#windows == 0)
action(origin)
assert(#windows == 1 and windows[1].focus == false)
assert(windows[1].layout.options.command[1] == "/usr/bin/open")
assert(windows[1].layout.options.command[2] == expected)

local function adapter(ctx, url)
  assert(ctx == origin and url == expected)
  return true
end

register(adapter)
action(origin)
assert(#windows == 1)

register(function() return false end)
action(origin)
assert(#windows == 2 and windows[2].layout.options.command[2] == expected)

register(function() error("panel failed") end)
assert(not pcall(action, origin))
assert(#windows == 2)
