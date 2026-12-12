---
--- Open, minimize, and restore scratch floating windows.
---

local terminal = "com.superlogical.terminal"
local shell = terminal .. ".shell"
local scratch = "scratch"

local function open_scratch(ctx)
  local process, err = rex.block.call(terminal, "process", { block_id = ctx.block_id })
  if not process then
    error(err, 0)
  end

  local description = assert(rex.session.describe_block({
    session_id = ctx.session_id,
    block_id = ctx.block_id,
  }))

  local cwd = process.foreground and process.foreground.cwd
    or process.ancestors and process.ancestors[1] and process.ancestors[1].cwd
    or process.home

  rex.session.new_layer({
    session_id = ctx.session_id,
    window_id = description.block.window_id,
    bounds = { 0.05, 0.05, 0.9, 0.9 },
    focus = true,
    layout = rex.layout.block({
      flavor = shell,
      label = scratch,
      options = { cwd = cwd, shell = "none", command = { "zsh" } },
    }),
  })
end

local function find_scratch(layers, block_id)
  local minimized, visible
  -- Rex lists layers from back to front.
  for index = #layers, 1, -1 do
    local layer = layers[index]
    if layer.kind == "floating" then
      local is_scratch, has_focus
      for _, block in ipairs(layer.blocks or {}) do
        is_scratch = is_scratch or (block.label == scratch and block.flavor == shell)
        has_focus = has_focus or block.block_id == block_id
      end
      if is_scratch then
        if layer.state == "minimized" then
          minimized = minimized or layer
        elseif has_focus then
          return layer
        else
          visible = visible or layer
        end
      end
    end
  end
  return minimized or visible
end

local function toggle_scratch(ctx)
  if not ctx.block_id then
    return false
  end

  local description = assert(rex.session.describe_block({
    session_id = ctx.session_id,
    block_id = ctx.block_id,
  }))
  local view = assert(rex.session.view({ session_id = ctx.session_id }))
  for _, window in ipairs(view.windows or {}) do
    if window.window_id == description.block.window_id then
      local layer = find_scratch(window.layers or {}, ctx.block_id)
      if not layer then
        return false
      end

      local restore = layer.state == "minimized"
      return assert(rex.session.set_layer_state({
        session_id = ctx.session_id,
        layer_id = layer.layer_id,
        state = restore and "normal" or "minimized",
        focus = restore,
      }))
    end
  end
  return false
end

rex.action({ name = "open_scratch", title = "Open Scratch Floating Window", run = open_scratch })
rex.action({ name = "toggle_scratch", title = "Minimize or Restore Scratch Floating Window", run = toggle_scratch })
rex.bind("ctrl+q>n", "open_scratch")
rex.bind("ctrl+q>m", "toggle_scratch")
