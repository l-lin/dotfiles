local function start_tracker(script_path)
  -- Detach so closing the floating picker layer does not kill the event tracker.
  assert(rex.exec.start({ "zsh", script_path, "track" }, {
    detach = true,
    stderr = false,
    stdout = false,
  }))
end

local function display_label(name, fallback_id)
  local text = (name ~= nil and name ~= "") and name or fallback_id
  local cleaned = text:gsub("%c", " ")
  return cleaned
end

local function char_len(text)
  local _, count = text:gsub("[^\128-\191]", "")
  return count
end

local function pad_right(text, width)
  return text .. string.rep(" ", width - char_len(text))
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
  local width = char_len("Session")
  for _, session in ipairs(assert(rex.call("session.list")).sessions or {}) do
    local attached = rex.session.attach({ session_id = session.session_id })
    local session_label = display_label(session.label, session.session_id)
    for _, window in ipairs(attached and attached.view and attached.view.windows or {}) do
      if window.window_id ~= current_window then
        local session_width = char_len(session_label)
        if session_width > width then
          width = session_width
        end
        tabs[#tabs + 1] = {
          index = #tabs + 1,
          time = last_visit(history_dir, window.window_id),
          session_id = session.session_id,
          window_id = window.window_id,
          session_label = session_label,
          window_label = display_label(window.label, window.window_id),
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

  print(table.concat({ "-", "-", pad_right("Session", width) .. "  Tab" }, "\t"))
  for _, tab in ipairs(tabs) do
    print(table.concat({
      tab.session_id,
      tab.window_id,
      pad_right(tab.session_label, width) .. "  " .. tab.window_label,
    }, "\t"))
  end
end

if rex.args.start and rex.args.start ~= "" then
  start_tracker(rex.args.start)
end
list_tabs(rex.args.current, rex.args.history)
