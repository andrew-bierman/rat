-- Explicit opt-in actions for the configured renderer.
return function(options)
  for _, field in ipairs({"python", "launcher", "config"}) do
    assert(type(options[field]) == "string" and options[field]:sub(1, 1) == "/",
      "Set the absolute Rat pane " .. field .. " path")
  end

  local function launch(ctx, args, action)
    if not ctx.session_id or not ctx.block_id or ctx.server then
      error("Choose a local Rex terminal pane", 0)
    end
    if type(args.state) ~= "string" or args.state:sub(1, 1) ~= "/" then
      error("Set state to an absolute path", 0)
    end
    local result, err = rex.call("session.new_split", {
      session_id = ctx.session_id, anchor_id = ctx.block_id,
      direction = "horizontal", side = "after", focus = true,
      layout = { block = {
        flavor = "com.superlogical.terminal.shell", label = "Rat ACP",
        options = { command = {
          options.python, options.launcher, "--config", options.config, action, args.state,
        } },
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
