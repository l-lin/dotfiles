local M = {}
---@class dotfiles.genie.SharedSession
---@field request dotfiles.genie.Request Active agent request.
---@field shared table<string, boolean> Paths that must use loaded buffers.
---@field snapshots table<string, string> Text last read by this request.
---@field failures integer Consecutive stale edit failures.

---@class dotfiles.genie.FileInput
---@field id integer Request number.
---@field path string Absolute file path.
---@field operation 'read'|'edit'|'write' File operation.
---@field offset? integer First read line, starting at 1.
---@field limit? integer Maximum number of read lines.
---@field oldText? string Exact text to replace.
---@field newText? string Replacement text.
---@field content? string Complete text for write.

---@type table<integer, dotfiles.genie.SharedSession>
local sessions = {}
local directory = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h")
---@type string?
local socket
local MAX_FILE = 1024 * 1024
local AUTOSAVE_DELAY_MS = 1000
---@type table<integer, {timer: uv.uv_timer_t, stat?: uv.fs_stat.result}>
local saves = {}

---Use one timer per buffer so all agents save the current text together.
---@param buf integer
function M.autosave(buf)
  local pending = saves[buf]
  if pending and not pending.timer:is_closing() then
    pending.timer:stop()
    pending.timer:close()
  end
  local path = vim.api.nvim_buf_get_name(buf)
  local stat
  if pending then
    stat = pending.stat
  else
    stat = vim.uv.fs_stat(path)
  end
  local timer
  timer = vim.defer_fn(function()
    -- A stopped timer can already have a callback in the main loop.
    if not saves[buf] or saves[buf].timer ~= timer then
      return
    end
    saves[buf] = nil
    if not vim.api.nvim_buf_is_loaded(buf) or vim.api.nvim_buf_get_name(buf) ~= path then
      return
    end
    if not vim.bo[buf].modified then
      return
    end
    -- Use normal writes to retain write hooks and checks for external changes.
    local ok, err = pcall(vim.api.nvim_buf_call, buf, function()
      local current = vim.uv.fs_stat(path)
      if (stat == nil) ~= (current == nil) or (stat and current and (
        stat.ino ~= current.ino or stat.size ~= current.size
        or stat.mtime.sec ~= current.mtime.sec or stat.mtime.nsec ~= current.mtime.nsec
      )) then
        error("The file changed on disk. Save the buffer manually.")
      end
      vim.cmd("silent update")
    end)
    if not ok then
      vim.notify("Genie autosave failed: " .. tostring(err), vim.log.levels.ERROR)
    end
  end, AUTOSAVE_DELAY_MS)
  timer = assert(timer)
  saves[buf] = { timer = timer, stat = stat }
end

---Resolve links so disk paths and buffer names identify the same file.
---@param path string
---@return string
local function canonical(path)
  return vim.uv.fs_realpath(path) or vim.fs.normalize(path)
end

---Find a loaded text buffer for this path. Reject non-file buffers.
---@param path string Resolved file path.
---@return integer? buf
local function loaded(path)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and canonical(vim.api.nvim_buf_get_name(buf)) == path then
      if vim.bo[buf].buftype ~= "" then
        error("Use a text file buffer.")
      end
      return buf
    end
  end
end

---Read unsaved buffer text first, otherwise read disk. Reject oversized or binary text.
---Loaded buffer -> unsaved text
---Other file    -> disk text
---@param session dotfiles.genie.SharedSession
---@param path string
---@return string? text
---@return integer? buf
local function contents(session, path)
  local buf = loaded(path)
  if session.shared[path] and not buf then
    error("The shared buffer was unloaded. Reload it before continuing.")
  end
  local text
  if buf then
    if vim.api.nvim_buf_get_offset(buf, vim.api.nvim_buf_line_count(buf)) > MAX_FILE then
      error("Use a text file of at most 1 MiB.")
    end
    session.shared[path] = true
    text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
      .. (vim.bo[buf].endofline and "\n" or "")
  else
    local stat = vim.uv.fs_stat(path)
    if not stat then
      return nil
    end
    if stat.type ~= "file" or stat.size > MAX_FILE then
      error("Use a text file of at most 1 MiB.")
    end
    local fd = assert(vim.uv.fs_open(path, "r", 0))
    local ok, data = pcall(vim.uv.fs_read, fd, MAX_FILE + 1, 0)
    vim.uv.fs_close(fd)
    if not ok or type(data) ~= "string" then
      error("Cannot read the file.")
    end
    text = data
  end
  if #text > MAX_FILE or text:find("\0", 1, true) then
    error("Use a text file of at most 1 MiB without NUL bytes.")
  end
  return text, buf
end

---Reject an edit based on old text. Stop the process after three consecutive failures.
---@param session dotfiles.genie.SharedSession
local function stale(session)
  session.failures = session.failures + 1
  if session.failures >= 3 then
    session.request.failure = "Stopped after three consecutive stale-edit failures. Applied edits remain."
    if session.request.process then
      session.request.process:kill(15)
    end
  end
  error("Stale edit. Read the current file again before retrying.")
end

---Apply separate line changes so unrelated cursor positions and marks survive.
---Bottom change -> earlier change -> one undo step
---@param buf integer
---@param before string Current text.
---@param after string Replacement text.
local function apply(buf, before, after)
  local old = vim.split(before:gsub("\n$", ""), "\n", { plain = true })
  local new = vim.split(after:gsub("\n$", ""), "\n", { plain = true })
  local hunks = vim.text.diff(table.concat(old, "\n") .. "\n", table.concat(new, "\n") .. "\n", {
    result_type = "indices",
    algorithm = "histogram",
  })
  -- Group agent changes without joining the user\'s preceding undo step.
  vim.api.nvim_buf_call(buf, function()
    -- Close the user's undo block before the first agent change.
    vim.cmd("let &l:undolevels = &l:undolevels")
    for i = #hunks, 1, -1 do
      local h = assert(hunks)[i]
      local first = h[2] == 0 and h[1] or h[1] - 1
      local replacement = {}
      for row = h[3], h[3] + h[4] - 1 do
        replacement[#replacement + 1] = new[row]
      end
      if i < #hunks then
        vim.cmd("undojoin")
      end
      if h[2] == 1 and h[4] == 1 then
        local a, b = old[h[1]], replacement[1]
        local prefix, suffix = 0, 0
        while prefix < math.min(#a, #b) and a:byte(prefix + 1) == b:byte(prefix + 1) do
          prefix = prefix + 1
        end
        while suffix < math.min(#a, #b) - prefix and a:byte(#a - suffix) == b:byte(#b - suffix) do
          suffix = suffix + 1
        end
        -- Byte boundaries must not divide a UTF-8 character.
        while prefix > 0 and (a:byte(prefix + 1) or 0) >= 128 and (a:byte(prefix + 1) or 0) < 192 do
          prefix = prefix - 1
        end
        while suffix > 0 and (a:byte(#a - suffix + 1) or 0) >= 128 and (a:byte(#a - suffix + 1) or 0) < 192 do
          suffix = suffix - 1
        end
        vim.api.nvim_buf_set_text(buf, first, prefix, first, #a - suffix, { b:sub(prefix + 1, #b - suffix) })
      else
        vim.api.nvim_buf_set_lines(buf, first, first + h[2], false, replacement)
      end
    end
    vim.bo[buf].endofline = after:sub(-1) == "\n"
    vim.bo[buf].modified = true
    vim.cmd("let &l:undolevels = &l:undolevels")
  end)
end

---Register a request and return the connection settings and Pi extension path.
---@param request dotfiles.genie.Request
---@return table<string, string> env
---@return string extension
function M.start(request)
  if not socket then
    socket = vim.fn.serverstart()
  end
  sessions[request.id] = { request = request, shared = { [canonical(request.path)] = true }, snapshots = {}, failures = 0 }
  return { GENIE_SOCKET = socket, GENIE_ID = tostring(request.id), GENIE_NVIM = vim.v.progpath }, directory .. "/providers/pi/bridge.ts"
end

---Remove the request so later tool calls cannot read or edit files through it.
---@param request dotfiles.genie.Request
function M.stop(request)
  sessions[request.id] = nil
  if socket and not next(sessions) then
    vim.fn.serverstop(socket)
    socket = nil
  end
end

---Check a file tool call, preserve user edits, and return JSON text or an error.
---Pi tool -> JSON -> active request -> buffer or disk -> JSON result
---@param payload string JSON file tool input.
---@return string response JSON with text or error.
function M.dispatch(payload)
  -- Return tool failures to Pi instead of raising errors through the editor connection.
  local ok, result = pcall(function()
    if #payload > 60000 then
      error("Tool input exceeds 60 KB.")
    end
    ---@type dotfiles.genie.FileInput
    local input = vim.json.decode(payload)
    local session = sessions[input.id]
    if not session or session.request.failure then
      error("The request is not active.")
    end
    if type(input.path) ~= "string" or input.path:sub(1, 1) ~= "/" then
      error("Use an absolute file path.")
    end
    local path = canonical(input.path)
    local current, buf = contents(session, path)
    if input.operation == "read" then
      if not current then
        error("The file does not exist.")
      end
      session.snapshots[path] = current
      local lines = vim.split(current, "\n", { plain = true })
      local first = input.offset or 1
      local last = math.min(#lines, first + (input.limit or 2000) - 1)
      local answer = {}
      local size = 0
      for i = first, last do
        size = size + #lines[i] + 1
        if size > 50000 then
          break
        end
        answer[#answer + 1] = lines[i]
      end
      return table.concat(answer, "\n") .. string.format("\n[Read %d lines from line %d; %d total lines]", #answer, first, #lines)
    end
    if session.request.kind ~= "!" then
      error("AI? cannot edit files.")
    end
    if buf and (vim.bo[buf].readonly or not vim.bo[buf].modifiable) then
      error("The buffer does not permit edits.")
    end
    local snapshot = session.snapshots[path]
    local after, next_snapshot
    if input.operation == "edit" then
      local old, new = input.oldText, input.newText
      if type(old) ~= "string" or old == "" or type(new) ~= "string" then
        error("Use non-empty oldText and string newText.")
      end
      local base = snapshot and snapshot:find(old, 1, true)
      local first, last
      if not current then
        error("The file does not exist.")
      end
      first, last = current:find(old, 1, true)
      if not base or snapshot:find(old, base + 1, true) or not first or current:find(old, first + 1, true) then
        stale(session)
      end
      after = current:sub(1, first - 1) .. new .. current:sub(last + 1)
      next_snapshot = snapshot:sub(1, base - 1) .. new .. snapshot:sub(base + #old)
    elseif input.operation == "write" then
      if current ~= snapshot then
        stale(session)
      end
      after = input.content
    else
      error("Unknown file operation.")
    end
    if type(after) ~= "string" or #after > MAX_FILE or after:find("\0", 1, true) then
      error("Use text of at most 1 MiB without NUL bytes.")
    end
    if buf and current then
      if after ~= current then
        apply(buf, current, after)
        M.autosave(buf)
      end
    else
      vim.fn.mkdir(vim.fs.dirname(path), "p")
      if vim.fn.writefile(vim.split(after, "\n", { plain = true }), path, "b") ~= 0 then
        error("Cannot write the file.")
      end
    end
    -- Do not treat preserved user edits as text the agent has read.
    session.snapshots[path] = next_snapshot or after
    session.failures = 0
    return "Applied " .. input.operation .. " to " .. path .. (buf and " (unsaved buffer)." or " (disk file).")
  end)
  return vim.json.encode(ok and { text = result } or { error = tostring(result) })
end

return M
