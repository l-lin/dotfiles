local Status = require("plugins.ai.genie.spinner")
local Pi = require("plugins.ai.genie.providers.pi")
local Buffer = require("plugins.ai.genie.buffer")
local BufferSession = require("plugins.ai.genie.buffer_session")
local M = {}

---@class dotfiles.genie.Selection
---@field line1 integer First selected line, starting at 1.
---@field line2 integer Last selected line, included.

---@class dotfiles.genie.Request
---@field id integer Unique request number.
---@field path string Source file path.
---@field kind '!'|'?' Edit request or read-only question.
---@field selected string[] Original selected lines.
---@field prefix string Indentation and comment opener for an answer.
---@field suffix string Comment closer for an answer.
---@field pending string Incomplete JSON output from Pi.
---@field stderr string Recent process error output.
---@field status dotfiles.genie.Status Selection marks and temporary status.
---@field process? vim.SystemObj Running Pi process.
---@field activity? string Recent streamed activity.
---@field answer? string Final assistant answer.
---@field completed? boolean Whether Pi completed its assistant response.
---@field conflict? boolean Whether a reopened file lost the original selection.
---@field failure? string Error that prevents successful completion.

---@type table<integer, dotfiles.genie.Request>
local requests = {}
local next_id = 0

-- agent -> pi     -> thinking, tools, answer
--       -> buffer -> restore files, apply answers
-- Requests stay here when their buffers close.

---Show request errors or warnings with the plugin name.
---@param text string
---@param level? integer
local function notify(text, level)
  vim.notify("Genie: " .. text, level or vim.log.levels.ERROR)
end

---Remove the finished request, apply an AI? answer, and report process or response errors.
---@param request dotfiles.genie.Request
---@param result {code: integer}
local function finish(request, result)
  if not requests[request.id] then
    return
  end
  requests[request.id] = nil
  BufferSession.stop(request)
  local ok, err = pcall(function()
    if request.failure or result.code ~= 0 then
      local reason = request.failure or vim.trim(request.stderr)
      if reason == "" then
        reason = "Pi failed."
      end
      error(reason)
    end
    if not request.completed then
      error("Pi exited without a completed assistant response.")
    end
    if request.kind == "?" then
      Buffer.apply_answer(request)
    end
  end)
  request.status:stop()
  if not ok then
    notify(tostring(err))
  end
end

---Cancel one request and remove its marks. Force process termination if normal termination does not complete.
---@param request dotfiles.genie.Request
local function stop(request)
  requests[request.id] = nil
  BufferSession.stop(request)
  request.status:stop()
  local process = request.process
  if process then
    process:kill(15)
    -- Force termination if the process did not respond to the first signal.
    vim.defer_fn(function()
      process:kill(9)
    end, 1000)
  end
end

---Check the selected request, build its prompt from current buffer text, and start Pi without saving.
---Selection -> one AI marker -> prompt -> Pi process
---@param opts dotfiles.genie.Selection
---@param config dotfiles.genie.PiConfig
function M.execute(opts, config)
  local buf = vim.api.nvim_get_current_buf()
  local first, last = opts.line1 - 1, opts.line2
  local selected = vim.api.nvim_buf_get_lines(buf, first, last, false)
  local text = table.concat(selected, "\n")
  local count = 0
  ---@type '!'|'?'|nil
  local kind
  ---@type integer?
  local marker
  for i, line in ipairs(selected) do
    for match in line:gmatch("AI([!?])") do
      count = count + 1
      kind = match == "!" and "!" or "?"
      marker = first + i - 1
    end
  end
  if count == 0 then
    return
  end
  if count ~= 1 then
    notify("Select exactly one AI! or AI? marker.")
    return
  end
  ---@cast kind '!'|'?'
  ---@cast marker integer
  if vim.trim(text:gsub("AI[!?]", "", 1)) == "" then
    notify("The request is empty.")
    return
  end
  local path = vim.api.nvim_buf_get_name(buf)
  if path == "" or vim.bo[buf].buftype ~= "" then
    notify("Use a named file buffer.")
    return
  end
  for _, request in pairs(requests) do
    if request.path == path then
      local start, ending = request.status:position()
      if start == first and ending == last and vim.deep_equal(request.selected, selected) then
        notify("This request is already running.")
        return
      end
      notify("Parallel requests can make conflicting edits to " .. path, vim.log.levels.WARN)
    end
  end
  local root = vim.fs.root(path, ".git") or vim.fs.dirname(path)
  next_id = next_id + 1
  local prefix, suffix = Buffer.comment_prefix(buf, selected[marker - first + 1])
  ---@type dotfiles.genie.Request
  local request = {
    id = next_id,
    path = path,
    kind = kind,
    selected = selected,
    prefix = prefix,
    suffix = suffix,
    pending = "",
    stderr = "",
    status = Status.new(buf, first, last, marker),
  }
  local prompt = table.concat({
    "Request type: AI" .. kind,
    "Source file: " .. path,
    string.format("Selected lines: %d-%d", first + 1, last),
    "Selected request:\n" .. text:gsub("AI[!?]", "", 1),
    "Original selected text:\n" .. text,
    "Complete current source buffer:\n" .. table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"),
  }, "\n\n")
  requests[request.id] = request
  request.status:start()
  -- Ignore late process output after cancellation. Finish only registered requests.
  Pi.launch(request, prompt, root, function()
    return requests[request.id] ~= nil
  end, function(result)
    finish(request, result)
  end, config)
end

---Cancel all requests, or the request whose marker is nearest the cursor in the current file.
---@param all boolean
function M.cancel(all)
  if all then
    for _, request in pairs(requests) do
      stop(request)
    end
    return
  end

  local buf = vim.api.nvim_get_current_buf()
  local path = vim.api.nvim_buf_get_name(buf)
  local row = vim.api.nvim_win_get_cursor(0)[1] - 1
  ---@type dotfiles.genie.Request?
  local nearest
  ---@type integer?
  local distance
  for _, request in pairs(requests) do
    if request.path == path then
      request.status:position()
      local current = math.abs(request.status.marker - row)
      if not distance or current < distance then
        nearest, distance = request, current
      end
    end
  end
  if nearest then
    stop(nearest)
  end
end

local group = vim.api.nvim_create_augroup("Genie", { clear = true })
vim.api.nvim_create_autocmd({ "BufUnload", "BufDelete", "BufWipeout" }, {
  group = group,
  ---Keep request rows when the source buffer closes. The process continues.
  ---@param args {buf: integer}
  callback = function(args)
    for _, request in pairs(requests) do
      if request.status.buf == args.buf then
        request.status:detach()
      end
    end
  end,
})
vim.api.nvim_create_autocmd("BufReadPost", {
  group = group,
  ---Restore marks when a source file opens again.
  ---@param args {buf: integer}
  callback = function(args)
    local path = vim.api.nvim_buf_get_name(args.buf)
    for _, request in pairs(requests) do
      if request.path == path then
        Buffer.restore(request, args.buf)
      end
    end
  end,
})
vim.api.nvim_create_autocmd("VimLeavePre", {
  group = group,
  ---Terminate all child processes before Neovim exits.
  callback = function()
    for _, request in pairs(requests) do
      if request.process then
        request.process:kill(9)
      end
      stop(request)
    end
  end,
})

return M
