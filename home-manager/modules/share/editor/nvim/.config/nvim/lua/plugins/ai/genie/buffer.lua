local M = {}

---Show a plugin message when an answer cannot safely replace the request.
---@param text string
---@param level? integer
local function notify(text, level)
  vim.notify("Genie: " .. text, level or vim.log.levels.ERROR)
end

---Compare selected rows with the original request to protect user changes.
---@param lines string[]
---@param first integer
---@param last integer
---@param selected string[]
---@return boolean
local function same_range(lines, first, last, selected)
  if last - first ~= #selected then
    return false
  end
  for i, line in ipairs(selected) do
    if lines[first + i] ~= line then
      return false
    end
  end
  return true
end

---Find the original request after reopening. Reject missing or repeated matches.
---Original selection -> one match -> safe replacement
---                   -> zero or two matches -> separate answer
---@param lines string[]
---@param selected string[]
---@return integer?
local function find_range(lines, selected)
  ---@type integer?
  local found
  for first = 0, #lines - #selected do
    if same_range(lines, first, first + #selected, selected) then
      if found then
        return nil
      end
      found = first
    end
  end
  return found
end

---Open a separate answer buffer when replacing the request could remove user changes.
---@param request dotfiles.genie.Request
---@param answer string[]
local function show_answer(request, answer)
  notify("The question changed. The answer is in a scratch buffer.")
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, "Genie answer " .. request.id)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, answer)
  vim.bo[buf].bufhidden = "hide"
  vim.cmd("botright split")
  vim.api.nvim_win_set_buf(0, buf)
end

---Add indentation and comment markers to each answer line. Reject an empty answer.
---@param request dotfiles.genie.Request
---@return string[]
local function answer_lines(request)
  local text = vim.trim(request.answer or "")
  if text == "" then
    error("The agent returned no answer.")
  end
  local result = vim.split(text, "\n", { plain = true })
  for i, line in ipairs(result) do
    result[i] = (request.prefix .. (i == 1 and "🤖 " or "") .. line .. request.suffix):gsub("%s+$", "")
  end
  return result
end

---Replace an unchanged question with its answer. Show the answer separately if replacement is unsafe.
---@param request dotfiles.genie.Request
function M.apply_answer(request)
  local answer = answer_lines(request)
  local buf = vim.fn.bufadd(request.path)
  vim.fn.bufload(buf)
  local modified = vim.bo[buf].modified
  if not modified then
    -- Refresh disk changes only when the buffer has no unsaved user changes.
    vim.api.nvim_buf_call(buf, function()
      vim.cmd("checktime")
    end)
  end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  ---`first` is the 0-based index of the request's first selected line in the buffer;
  ---`last` is the exclusive end index (first + #request.selected), matching nvim_buf_set_lines.
  ---Both become `nil` when the request range cannot be resolved or has changed.
  ---@type integer?
  local first, last
  first, last = request.status:position()
  if request.status.buf ~= buf then
    first = find_range(lines, request.selected)
    last = first and first + #request.selected
  elseif request.conflict or not same_range(lines, first, last, request.selected) then
    first = nil
  end
  if not first or not last or not vim.bo[buf].modifiable or vim.bo[buf].readonly then
    show_answer(request, answer)
    return
  end
  vim.api.nvim_buf_set_lines(buf, first, last, false, answer)
  require("plugins.ai.genie.buffer_session").autosave(buf)
end

---Keep the marked line\'s indentation and comment style in the answer.
---Return only indentation if the line has no supported comment opener.
---/* AI? question */ -> /* answer */
---@param buf integer
---@param line string
---@return string prefix
---@return string suffix
function M.comment_prefix(buf, line)
  local indent = line:match("^%s*") or ""
  local template = vim.bo[buf].commentstring
  local before, after = template:match("^(.-)%%s(.-)$")
  if not before then
    return indent, ""
  end
  local prefix = vim.trim(before)
  if prefix == "" or vim.trim(line):sub(1, #prefix) ~= prefix then
    return indent, ""
  end
  local suffix = vim.trim(after)
  if suffix ~= "" then
    suffix = " " .. suffix
  end
  return indent .. prefix .. " ", suffix
end

---Find the request in a reopened file and restore its marks. Remember conflicts to prevent unsafe replacement.
---@param request dotfiles.genie.Request
---@param buf integer
function M.restore(request, buf)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local first = find_range(lines, request.selected)
  request.conflict = not first
  if first then
    request.status.marker = first + request.status.marker - request.status.first
    request.status.first, request.status.last = first, first + #request.selected
  end
  request.status:attach(buf)
end

return M
