local terminal = "com.superlogical.terminal"

local function start_tracker(script_path)
  -- Detach so closing the floating picker layer does not kill the event tracker.
  return assert(rex.exec.start({ "zsh", script_path, "track" }, {
    detach = true,
    stderr = false,
    stdout = false,
  })).pid
end

local function display_label(name, fallback_id)
  local text = (name ~= nil and name ~= "") and name or fallback_id
  local cleaned = text:gsub("%c", " ")
  return cleaned
end

local function preview_block(window)
  local fallback
  for _, layer in ipairs(window.layers or {}) do
    for _, block in ipairs(layer.blocks or {}) do
      if block.creator_name == terminal and block.label ~= "fzf" then
        if block.block_id == window.focused_block_id then
          return block.block_id
        end
        fallback = fallback or block.block_id
      end
    end
  end
  return fallback or "-"
end

local function last_visit(history_dir, window_id)
  local file = io.open(history_dir .. "/" .. window_id, "r")
  if not file then
    return 0
  end
  local timestamp = file:read("*n")
  file:close()
  return timestamp or 0
end

local function list_tabs(current_window, history_dir)
  local tabs = {}
  for _, session in ipairs(assert(rex.call("session.list")).sessions or {}) do
    local attached = rex.session.attach({ session_id = session.session_id })
    for _, window in ipairs(attached and attached.view and attached.view.windows or {}) do
      if window.window_id ~= current_window then
        tabs[#tabs + 1] = {
          index = #tabs + 1,
          time = last_visit(history_dir, window.window_id),
          row = table.concat({
            session.session_id,
            window.window_id,
            preview_block(window),
            display_label(session.label, session.session_id),
            display_label(window.label, window.window_id),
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
end

if rex.args.start then
  return start_tracker(rex.args.start)
end
return list_tabs(rex.args.current, rex.args.history)
