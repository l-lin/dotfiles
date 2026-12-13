local ns = vim.api.nvim_create_namespace("genie")

---@alias dotfiles.genie.SpinnerVariant 'icons'|'dots'
---@type table<dotfiles.genie.SpinnerVariant, {frames: string[], interval: integer}>
local variants = {
  icons = { frames = { "󰚩", "󱙺" }, interval = 500 },
  dots = { frames = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }, interval = 100 },
}

---@class dotfiles.genie.Status
---@field first integer First selected row, starting at 0.
---@field last integer Row after the selection.
---@field marker integer Row with AI! or AI?.
---@field frame integer Current animation step.
---@field variant dotfiles.genie.SpinnerVariant Frame set and delay.
---@field text string Latest non-empty activity line.
---@field running? boolean Whether animation continues.
---@field buf? integer Attached buffer number.
---@field range_mark integer Mark that tracks selected rows.
---@field status_mark integer Mark that tracks the AI marker for cancellation.
---@field display_mark? integer Mark that shows status beside the selection.
local Status = {}
Status.__index = Status

---Create selection marks and show the initial status.
---@param buf integer Buffer number.
---@param first integer First selected row, starting at 0.
---@param last integer Row after the selection.
---@param marker integer Row with AI! or AI?.
---@param variant? dotfiles.genie.SpinnerVariant Defaults to icons; pass dots for the original spinner.
---@return dotfiles.genie.Status
function Status.new(buf, first, last, marker, variant)
  assert(variants[variant or "icons"], "Unknown spinner variant.")
  local self = setmetatable({
    first = first,
    last = last,
    marker = marker,
    frame = 0,
    variant = variant or "icons",
    text = "Starting",
  }, Status)
  self:attach(buf)
  return self
end

---Return current selection rows so answers follow inserted or removed text.
---Buffer open -> marks follow edits.
---Buffer closed -> saved rows stay in memory.
---@return integer first
---@return integer last
function Status:position()
  if self.buf and vim.api.nvim_buf_is_loaded(self.buf) then
    local range = vim.api.nvim_buf_get_extmark_by_id(self.buf, ns, self.range_mark, { details = true })
    local anchor = vim.api.nvim_buf_get_extmark_by_id(self.buf, ns, self.status_mark, {})
    if #range > 0 then
      self.first, self.last = range[1], range[3].end_row
    end
    if #anchor > 0 then
      self.marker = anchor[1]
    end
  end
  return self.first, self.last
end

---Save current rows before removing marks, so a closed buffer can reopen safely.
function Status:detach()
  self:position()
  if self.buf and vim.api.nvim_buf_is_valid(self.buf) then
    pcall(vim.api.nvim_buf_del_extmark, self.buf, ns, self.range_mark)
    pcall(vim.api.nvim_buf_del_extmark, self.buf, ns, self.status_mark)
    if self.display_mark then
      pcall(vim.api.nvim_buf_del_extmark, self.buf, ns, self.display_mark)
    end
  end
  self.display_mark = nil
  self.buf = nil
end

---Restore selection marks and status when the source buffer opens.
---@param buf integer Buffer number.
function Status:attach(buf)
  self:detach()
  self.buf = buf
  local count = vim.api.nvim_buf_line_count(buf)
  local first = math.min(self.first, count - 1)
  local last = math.min(math.max(self.last, first + 1), count)
  -- Keep lines inserted just outside the selection out of the answer range.
  self.range_mark = vim.api.nvim_buf_set_extmark(buf, ns, first, 0, {
    end_row = last,
    end_col = 0,
    right_gravity = true,
    end_right_gravity = false,
  })
  self.status_mark = vim.api.nvim_buf_set_extmark(buf, ns, math.min(self.marker, count - 1), 0, {})
  self:render()
end

---Keep the latest non-empty line. Blank updates do not erase useful activity.
---Agent text -> last non-empty line -> width limit -> status display.
---@param text string Activity text, possibly with line breaks.
function Status:update(text)
  -- Remove NUL before Vim string functions, which reject strings with NUL bytes.
  text = text:gsub("[%z\1-\8\11-\31\127]", " ")
  local start = math.max(0, vim.fn.strchars(text) - 2000)
  local recent = vim.fn.strcharpart(text, start)
  for line in recent:gmatch("[^\n]+") do
    line = vim.trim(line):gsub("\t", " ")
    if line ~= "" then
      self.text = line
    end
  end
  self:render()
end

---Show one temporary screen row. Keep file text unchanged.
---Place status below selections at file line 1, where status above can be hidden.
function Status:render()
  if not self.buf or not vim.api.nvim_buf_is_loaded(self.buf) then
    return
  end
  self:position()
  local width = vim.o.columns - 2
  for _, win in ipairs(vim.fn.win_findbuf(self.buf)) do
    width = math.min(width, vim.api.nvim_win_get_width(win) - 2)
  end
  width = math.max(width, 1)
  local frames = variants[self.variant].frames
  local prefix = frames[self.frame % #frames + 1] .. " "
  local text = self.text
  local available = math.max(0, width - vim.fn.strdisplaywidth(prefix))
  if vim.fn.strdisplaywidth(text) > available then
    local ending = string.rep(".", math.min(3, available))
    while vim.fn.strdisplaywidth(text) + #ending > available do
      text = vim.fn.strcharpart(text, 0, vim.fn.strchars(text) - 1)
    end
    text = text .. ending
  end
  local above = self.first > 0
  local row = above and self.first or self.last - 1
  self.display_mark = vim.api.nvim_buf_set_extmark(self.buf, ns, row, 0, {
    id = self.display_mark,
    virt_lines = { { { prefix .. text, "Comment" } } },
    virt_lines_above = above,
  })
end

---Advance frames until stop removes the status.
function Status:start()
  self.running = true
  -- Schedule the next frame only while this request remains active.
  local function tick()
    if not self.running then
      return
    end
    self:render()
    self.frame = self.frame + 1
    vim.defer_fn(tick, variants[self.variant].interval)
  end
  tick()
end

---Stop animation and remove all temporary marks after completion or cancellation.
function Status:stop()
  self.running = false
  self:detach()
end

return Status
