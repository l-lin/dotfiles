local args = rex.args
if args.start then
  return assert(rex.exec.start({ "zsh", args.start, "track" }, {
    detach = true,
    stderr = false,
    stdout = false,
  })).pid
end

local function label(name, id)
  return (name ~= "" and name or id):gsub("%c", " ")
end

local function preview_block(window)
  local fallback
  for _, layer in ipairs(window.layers or {}) do
    for _, block in ipairs(layer.blocks or {}) do
      if block.creator_name == "com.superlogical.terminal" and block.label ~= "fzf" then
        if block.block_id == window.focused_block_id then
          return block.block_id
        end
        fallback = fallback or block.block_id
      end
    end
  end
  return fallback or "-"
end

local function last_visit(window_id)
  local file = io.open(args.history .. "/" .. window_id, "r")
  if not file then
    return 0
  end
  local timestamp = file:read("*n")
  file:close()
  return timestamp or 0
end

local tabs = {}
for _, session in ipairs(assert(rex.call("session.list")).sessions or {}) do
  local attached = rex.session.attach({ session_id = session.session_id })
  for _, window in ipairs(attached and attached.view and attached.view.windows or {}) do
    if window.window_id ~= args.current then
      tabs[#tabs + 1] = {
        index = #tabs + 1,
        time = last_visit(window.window_id),
        row = table.concat({
          session.session_id,
          window.window_id,
          preview_block(window),
          label(session.label or "", session.session_id),
          label(window.label or "", window.window_id),
        }, "\t"),
      }
    end
  end
end

table.sort(tabs, function(a, b)
  if a.time == b.time then
    return a.index < b.index
  end
  return a.time > b.time
end)

local rows = {}
for _, tab in ipairs(tabs) do
  rows[#rows + 1] = tab.row
end
return { rows = rows }
