local spec_path = debug.getinfo(1, "S").source:sub(2)
if dofile(spec_path:match("^(.*)/") .. "/spec_helper.lua")(spec_path, { describe = describe, it = it, assert = assert }) then
  return
end

local Status = require("plugins.ai.genie.spinner")
local ns = vim.api.nvim_create_namespace("genie")

describe("Genie status display", function()
  local statuses, buffers, original_defer, initial_win

  local function given_status(variant)
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "request", "AI? question", "end" })
    local status = Status.new(buf, 0, 2, 1, variant)
    statuses[#statuses + 1], buffers[#buffers + 1] = status, buf
    return status, buf
  end

  local function when_display(status)
    return vim.api.nvim_buf_get_extmark_by_id(status.buf, ns, status.display_mark, { details = true })
  end

  before_each(function()
    statuses, buffers = {}, {}
    original_defer = vim.defer_fn
    initial_win = vim.api.nvim_get_current_win()
  end)

  after_each(function()
    vim.defer_fn = original_defer
    for _, status in ipairs(statuses) do
      status:stop()
    end
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if win ~= initial_win then
        vim.api.nvim_win_close(win, true)
      end
    end
    for _, buf in ipairs(buffers) do
      if vim.api.nvim_buf_is_valid(buf) then
        vim.api.nvim_buf_delete(buf, { force = true })
      end
    end
  end)

  it("shows the latest non-empty output line without changing buffer text", function()
    -- GIVEN a status and output with empty trailing lines.
    local status, buf = given_status()
    -- WHEN the status updates.
    status:update("Thinking: first\nlatest λ\n\n \t\n")
    -- THEN one display row appears below the entire selection at file line 1.
    local actual = when_display(status)
    assert.are.equal(1, actual[1])
    assert.is_false(actual[3].virt_lines_above)
    assert.are.equal(1, #actual[3].virt_lines)
    assert.are.equal("󰚩 latest λ", actual[3].virt_lines[1][1][1])
    local expected = { "request", "AI? question", "end" }
    assert.are.same(expected, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    status:update("\n\t\n")
    assert.are.equal("latest λ", status.text)
    status:update("Answer:\ttext\r\0")
    assert.are.equal("Answer: text", status.text)
  end)

  local cases = {
    { variant = "icons", interval = 500, first = "󰚩 Starting", second = "󱙺 Starting", third = "󰚩 Starting" },
    { variant = "dots", interval = 100, first = "⠋ Starting", second = "⠙ Starting", third = "⠹ Starting" },
  }
  for _, case in ipairs(cases) do
    it("animates " .. case.variant .. " and stops scheduled updates after cleanup", function()
      -- GIVEN a status and a controlled scheduler.
      local status, buf = given_status(case.variant)
      local scheduled, interval
      vim.defer_fn = function(callback, delay)
        scheduled, interval = callback, delay
      end
      -- WHEN animation starts and two updates run.
      status:start()
      assert.are.equal(case.interval, interval)
      assert.are.equal(case.first, when_display(status)[3].virt_lines[1][1][1])
      scheduled()
      assert.are.equal(case.second, when_display(status)[3].virt_lines[1][1][1])
      scheduled()
      assert.are.equal(case.third, when_display(status)[3].virt_lines[1][1][1])
      status:stop()
      scheduled()
      -- THEN no status marks remain.
      local actual = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {})
      local expected = {}
      assert.are.same(expected, actual)
    end)
  end

  it("shortens Unicode text without dividing characters", function()
    -- GIVEN a long Unicode line.
    local status = given_status()
    -- WHEN the status renders the line.
    status:update(string.rep("界", 100))
    -- THEN complete characters fit before the end marker.
    local actual = when_display(status)[3].virt_lines[1][1][1]
    local expected = "..."
    assert.are.equal(expected, actual:sub(-3))
    assert.is_true(vim.fn.strdisplaywidth(actual) <= vim.api.nvim_win_get_width(0) - 2)
    assert.are.equal("", actual:match("^󰚩 (.-)%.%.%.$"):gsub("界", ""))
  end)

  it("fits the narrower window when a buffer has two windows", function()
    -- GIVEN long status text and a second narrow window.
    local status = given_status()
    status:update(string.rep("界", 100))
    vim.cmd("vsplit")
    vim.api.nvim_win_set_width(0, 12)
    -- WHEN the status renders again.
    status:render()
    -- THEN its text fits the narrow window.
    local actual = when_display(status)[3].virt_lines[1][1][1]
    assert.is_true(vim.fn.strdisplaywidth(actual) <= vim.api.nvim_win_get_width(0) - 2)
    local expected = "..."
    assert.are.equal(expected, actual:sub(-3))
  end)

  it("shows status below a single-line request at file line 1", function()
    -- GIVEN a single-line request at file line 1.
    local status, buf = given_status()
    status:stop()
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "AI! instruction" })
    status = Status.new(buf, 0, 1, 0)
    statuses[#statuses + 1] = status
    -- WHEN the status renders.
    status:render()
    -- THEN the display appears below the request without changing file text.
    local actual = when_display(status)
    local expected = 0
    assert.are.equal(expected, actual[1])
    assert.is_false(actual[3].virt_lines_above)
    assert.are.same({ "AI! instruction" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
  end)

  it("moves status below the selection when preceding rows are removed", function()
    -- GIVEN a selection moved away from file line 1.
    local status, buf = given_status()
    vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "inserted" })
    status:render()
    assert.is_true(when_display(status)[3].virt_lines_above)
    -- WHEN the preceding row is removed.
    vim.api.nvim_buf_set_lines(buf, 0, 1, false, {})
    status:render()
    -- THEN the display returns below the entire selection.
    local actual = when_display(status)
    local expected = 1
    assert.are.equal(expected, actual[1])
    assert.is_false(actual[3].virt_lines_above)
  end)

  it("follows inserted rows and restores marks after attachment", function()
    -- GIVEN a status whose selection moves after insertion.
    local status, buf = given_status()
    vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "inserted" })
    -- WHEN the status renders, detaches, and attaches again.
    status:render()
    assert.are.equal(1, when_display(status)[1])
    assert.is_true(when_display(status)[3].virt_lines_above)
    assert.are.equal(2, status.marker)
    assert.are.equal(3, #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}))
    status:detach()
    assert.are.same({}, vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}))
    status:attach(buf)
    -- THEN the display returns to the moved selection.
    local actual = when_display(status)
    local expected = 1
    assert.are.equal(expected, actual[1])
    assert.is_true(actual[3].virt_lines_above)
  end)

  it("rejects an unknown animation variant", function()
    -- GIVEN a valid buffer and an unknown variant.
    local _, buf = given_status()
    -- WHEN a status constructor receives that variant.
    local actual = function() Status.new(buf, 0, 1, 0, "unknown") end
    -- THEN construction fails.
    assert.has_error(actual)
  end)
end)
