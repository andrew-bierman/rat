rex.action {
  name = "rat_open_chat",
  title = "Open as Rat Chat",
  description = "Open the focused local Codex pane in Rat.",
  run = function(ctx)
    if not ctx.block_id then return end
    local encoded = ctx.block_id:gsub("([^%w%-._~])", function(c)
      return string.format("%%%02X", string.byte(c))
    end)
    local _, err = rex.session.new_window {
      focus = false,
      layout = rex.layout.block {
        flavor = "com.superlogical.terminal.shell",
        options = { command = { "/usr/bin/open", "rat://pane?id=" .. encoded } },
      },
    }
    if err then error(err, 0) end
  end,
}
