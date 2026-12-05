-- Optional Rex adapter for the native terminal-app presenter.
return function(config)
  assert(type(config.rat) == "string" and config.rat:sub(1, 1) == "/", "Set the absolute Rat executable path")
  assert(type(config.panel_config) == "string" and config.panel_config:sub(1, 1) == "/", "Set the absolute panel config path")

  local function open(ctx, mode, args)
    if not ctx.session_id or not ctx.block_id or ctx.server then
      error("Open the Rat panel from a local Rex terminal pane", 0)
    end
    local command = { config.rat, "terminal-app-launch", config.panel_config, mode }
    if mode == "reopen" then
      for _, value in ipairs({args.owner, args.session, args.block, args.acp}) do
        command[#command + 1] = value
      end
    end
    local result, err = rex.call("session.new_split", {
      session_id = ctx.session_id, anchor_id = ctx.block_id,
      direction = "horizontal", side = "after", focus = true,
      layout = { block = {
        flavor = "com.superlogical.terminal.shell", label = "Rat ACP Panel",
        options = { command = command },
      } },
    })
    if err then error(err, 0) end
    return result
  end

  rex.action {
    name = "rat_terminal_app_new", title = "Rat: New SwiftUI ACP Panel",
    run = function(ctx) return open(ctx, "new") end,
  }
  rex.action {
    name = "rat_terminal_app_reopen", title = "Rat: Reopen SwiftUI ACP Panel",
    args = { owner = "string", session = "string", block = "string", acp = "string" },
    run = function(ctx, args) return open(ctx, "reopen", args) end,
  }
end
