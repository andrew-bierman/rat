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
  local register_pane = load_rat_pane()
  register_pane(opts)
  return M
end

return M
