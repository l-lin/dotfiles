---
--- Open new scratch floating window.
---

local terminal = "com.superlogical.terminal"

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
      flavor = "com.superlogical.terminal.shell",
      label = "scratch",
      options = { cwd = cwd, shell = "none", command = { "zsh" } },
    }),
  })
end

rex.action({
  name = "open_scratch",
  title = "Open Scratch Floating Window",
  run = open_scratch,
})
rex.bind("ctrl+q>n", "open_scratch")
