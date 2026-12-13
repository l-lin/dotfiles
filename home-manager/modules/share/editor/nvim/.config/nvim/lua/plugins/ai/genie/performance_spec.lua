local spec_path = debug.getinfo(1, "S").source:sub(2)
if dofile(spec_path:match("^(.*)/") .. "/spec_helper.lua")(spec_path, { describe = describe, it = it, assert = assert }) then
  return
end

local Session = require("plugins.ai.genie.buffer_session")

describe("Genie large-buffer operations", function()
  local path, buf, request, original_get_lines

  local function when_tool(operation, args)
    return vim.json.decode(Session.dispatch(vim.json.encode(vim.tbl_extend("force", {
      id = request.id, path = path, operation = operation,
    }, args or {}))))
  end

  before_each(function()
    local sandbox = vim.fn.getcwd() .. "/.sandbox/2026-12-13-genie-specs/performance"
    vim.fn.mkdir(sandbox, "p")
    path = sandbox .. "/performance.txt"
    buf = vim.fn.bufadd(path)
    vim.fn.bufload(buf)
    request = { id = 2000, path = path, kind = "!" }
    original_get_lines = vim.api.nvim_buf_get_lines
    Session.start(request)
  end)

  after_each(function()
    vim.api.nvim_buf_get_lines = original_get_lines
    Session.stop(request)
    if vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_delete(buf, { force = true })
    end
  end)

  it("rejects oversized buffers before copying their text", function()
    -- GIVEN a buffer larger than the supported size.
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { string.rep("x", 1024 * 1024 + 1) })
    local actual = 0
    vim.api.nvim_buf_get_lines = function(...)
      actual = actual + 1
      return original_get_lines(...)
    end
    -- WHEN a tool reads the buffer.
    local result = when_tool("read")
    -- THEN the read fails without copying buffer lines.
    local expected = 0
    assert.are.equal(expected, actual)
    assert.truthy(result.error:find("at most 1 MiB", 1, true))
  end)

  it("preserves unrelated text across repeated edits in a 30,000-line buffer", function()
    -- GIVEN a large supported buffer.
    local expected = {}
    for i = 1, 30000 do
      expected[i] = string.format("line %05d unchanged", i)
    end
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, expected)
    local maximum_ms = 0
    -- WHEN an agent makes twenty small edits.
    for i = 1, 20 do
      assert.is_nil(when_tool("read", { limit = 1 }).error)
      local before = expected[15000]
      expected[15000] = "line 15000 changed " .. i
      local start = vim.uv.hrtime()
      local result = when_tool("edit", { oldText = before, newText = expected[15000] })
      maximum_ms = math.max(maximum_ms, (vim.uv.hrtime() - start) / 1000000)
      assert.is_nil(result.error)
    end
    -- THEN all other lines remain unchanged.
    local actual = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    assert.are.same(expected, actual)
    -- Report timing without a machine-dependent pass threshold.
    print(string.format("Genie slowest edit: %.2f ms (30,000 lines, 20 edits)", maximum_ms))
  end)
end)
