local terminal = "com.superlogical.terminal"

---Opens a new agent pane or window, using the current process's working directory.
---@param ctx rex.action_context
---@param args { placement: "horizontal" | "vertical" | "window" | "floating", agent: "claude" | "pi" }
---@return table
local function open_agent(ctx, args)
  local process, err = rex.block.call(terminal, "process", { block_id = ctx.block_id })
  if not process then
    error(err, 0)
  end

  local cwd = process.foreground and process.foreground.cwd
    or process.ancestors and process.ancestors[1] and process.ancestors[1].cwd
    or process.home
  local agent = args.agent
  local command = agent == "claude" and "exec /opt/homebrew/bin/claude" or 'exec "$HOME/.local/share/mise/shims/pi"'

  local layout = rex.layout.block({
    flavor = "com.superlogical.terminal.shell",
    -- login defaults to true, even with shell = "none". Rex then runs the agent under
    -- root-owned /usr/bin/login and cannot read its cwd, so new panes start in ~.
    -- Use Zsh login startup without the Rex login wrapper.
    options = { cwd = cwd, shell = "none", login = false, command = { "zsh", "-lic", command } },
  })

  local placement = args.placement
  local result
  if placement == "floating" then
    result, err = rex.session.new_layer({
      session_id = ctx.session_id,
      bounds = { x = 0.1, y = 0.1, w = 0.8, h = 0.8 },
      layout = layout,
      focus = true,
    })
  elseif placement == "window" then
    result, err = rex.session.new_window({
      session_id = ctx.session_id,
      window_label = agent,
      layout = layout,
      focus = true,
    })
  else
    result, err = rex.session.new_split({
      session_id = ctx.session_id,
      anchor_id = ctx.block_id,
      -- Keep the original focus until the app moves it to the adjacent pane.
      direction = placement,
      side = "after",
      layout = layout,
      focus = false,
    })
  end
  if not result then
    error(err, 0)
  end
  if placement == "window" then
    rex.client.queue("session.select", { session_id = ctx.session_id, window_id = result.window_id })
  elseif placement ~= "floating" then
    rex.client.queue("pane.focus", {
      direction = placement == "horizontal" and "right" or "down",
      wrap = false,
    })
  end
  return result
end

-- Agent panes use the focused process directory, including inside an agent.
rex.action({
  name = "open_agent",
  title = "Open AI Agent...",
  args = {
    type = "object",
    properties = {
      placement = { type = "string", enum = { "horizontal", "vertical", "window", "floating" } },
      agent = { type = "string", enum = { "claude", "pi" } },
    },
    required = { "placement", "agent" },
    additionalProperties = false,
  },
  run = open_agent,
})

rex.bind("ctrl+q>shift+v>c", "open_agent", { placement = "horizontal", agent = "claude" })
rex.bind("ctrl+q>shift+v>p", "open_agent", { placement = "horizontal", agent = "pi" })
rex.bind("ctrl+q>shift+s>c", "open_agent", { placement = "vertical", agent = "claude" })
rex.bind("ctrl+q>shift+s>p", "open_agent", { placement = "vertical", agent = "pi" })
rex.bind("ctrl+q>shift+c>c", "open_agent", { placement = "window", agent = "claude" })
rex.bind("ctrl+q>shift+c>p", "open_agent", { placement = "window", agent = "pi" })
rex.bind("ctrl+q>shift+f>c", "open_agent", { placement = "floating", agent = "claude" })
rex.bind("ctrl+q>shift+f>p", "open_agent", { placement = "floating", agent = "pi" })
