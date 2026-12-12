local terminal = "com.superlogical.terminal"
local extension_dir = debug.getinfo(1, "S").source:gsub("^@", ""):gsub("init%.lua$", "")
local fzf_script = extension_dir .. "fzf.zsh"
local tabs_script = extension_dir .. "tabs.zsh"

---@param block_id string
---@return string|nil
local function current_cwd(block_id)
  local process = assert(rex.block.call(terminal, "process", { block_id = block_id }))
  return process.foreground and process.foreground.cwd
    or process.ancestors and process.ancestors[1] and process.ancestors[1].cwd
    or process.child and process.child.cwd
    or process.home
end

---@param session_id string
---@param window_id string
---@return string
local function zoomed_block(session_id, window_id)
  local view = assert(rex.session.view({ session_id = session_id }))
  for _, window in ipairs(view.windows or {}) do
    if window.window_id == window_id then
      return window.zoomed_block_id or ""
    end
  end
  return ""
end

---@param ctx table The context of the action.
---@param mode 'files' | 'grep' | 'cd' | 'tabs'
local function open_fzf(ctx, mode)
  local description = assert(rex.session.describe_block({
    session_id = ctx.session_id,
    block_id = ctx.block_id,
  }))
  -- Do not open a picker inside another picker.
  if description.block.label == "fzf" then
    return false
  end

  local window_id = description.block.window_id
  local zoomed_block_id = zoomed_block(ctx.session_id, window_id)

  local cwd, command, bounds
  if mode == "tabs" then
    bounds = { 0.4, 0, 0.25, 0.5 }
    command = {
      "zsh",
      tabs_script,
      "open",
      ctx.session_id,
      ctx.block_id,
      zoomed_block_id,
      window_id,
      ctx.client_id or "",
    }
  else
    bounds = { 0.05, 0.05, 0.9, 0.9 }
    cwd = current_cwd(ctx.block_id)
    command = { "zsh", fzf_script, mode, ctx.session_id, ctx.block_id, zoomed_block_id }
  end

  return assert(rex.session.new_layer({
    session_id = ctx.session_id,
    window_id = window_id,
    bounds = bounds,
    focus = true,
    layout = rex.layout.block({
      flavor = "com.superlogical.terminal.shell",
      label = "fzf",
      options = {
        cwd = cwd,
        shell = "none",
        command = command,
      },
    }),
  }))
end

rex.action({
  name = "open_fzf",
  title = "Find Files",
  run = function(ctx)
    return open_fzf(ctx, "files")
  end,
})
rex.action({
  name = "open_fzf_grep",
  title = "Search File Contents",
  run = function(ctx)
    return open_fzf(ctx, "grep")
  end,
})
rex.action({
  name = "open_fzf_cd",
  title = "cd into the selected directory",
  run = function(ctx)
    return open_fzf(ctx, "cd")
  end
})
rex.action({
  name = "open_fzf_tabs",
  title = "Switch Tab",
  run = function(ctx)
    return open_fzf(ctx, "tabs")
  end,
})
rex.bind("ctrl+q>w", "open_fzf_tabs")
rex.bind("ctrl+q>ctrl+w", "open_fzf_tabs")
rex.bind("ctrl+q>ctrl+g", "open_fzf")
rex.bind("ctrl+q>alt+g", "open_fzf_grep")
rex.bind("ctrl+q>alt+c", "open_fzf_cd")
