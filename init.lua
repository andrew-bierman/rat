-- Entrypoint for Rat Rex plugin (Amber and direct dofile() compatibility).
--
-- Amber usage in ~/.config/rex/init.lua:
--   amber.setup({
--     plugins = {
--       { "andrew-bierman/rex-chat", opts = { renderer = "auto" } },
--     },
--   })
--
-- Direct usage:
--   dofile("/path/to/rat/init.lua").setup{ renderer = "auto" }
local here = (debug and debug.getinfo and debug.getinfo(1, "S").source or ""):match("^@?(.*)/[^/]*$")
here = here or os.getenv("RAT_HOME")
if not here or here == "" then
  here = "."
end
package.path = here .. "/rex/?.lua;" .. here .. "/rex/?/init.lua;" .. package.path

local M = require("rat")
if type(rex) == "table" and rex.args ~= nil then
  M.setup{}
  return
end
return M
