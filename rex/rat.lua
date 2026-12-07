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

rex.action {
  name = "rat_open_embedded",
  title = "Open Rat Chat Beside Pane",
  description = "Open a RexWeb chat view beside the focused local Codex pane.",
  args = { rat = "string?" },
  run = function(ctx, args)
    if not ctx.block_id or not ctx.session_id then return end
    local rat = args.rat or (os.getenv("HOME") .. "/Applications/Rat.app/Contents/MacOS/Rat")
    local _, err = rex.session.new_split {
      anchor_id = ctx.block_id,
      direction = "horizontal",
      side = "after",
      ratio = 0.55,
      focus = true,
      layout = rex.layout.block {
        flavor = "com.superlogical.terminal.shell",
        label = "Rat Chat",
        options = { command = { rat, "pane", ctx.session_id, ctx.block_id } },
      },
    }
    if err then error(err, 0) end
  end,
}
