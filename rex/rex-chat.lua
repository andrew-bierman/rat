-- Amber entrypoint for andrew-bierman/rex-chat (avoids requiring main = "rat").
local source = debug and debug.getinfo and debug.getinfo(1, "S").source or ""
local dir = source:match("^@?(.*)/[^/]*$")
if dir and dir ~= "" then
  local chunk, err = loadfile(dir .. "/rat.lua")
  if chunk then
    return chunk()
  end
  error(err, 0)
end
return require("rat")
