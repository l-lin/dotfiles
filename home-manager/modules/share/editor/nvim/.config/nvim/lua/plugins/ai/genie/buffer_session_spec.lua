local spec_path = debug.getinfo(1, "S").source:sub(2)
if dofile(spec_path:match("^(.*)/") .. "/spec_helper.lua")(spec_path, { describe = describe, it = it, assert = assert }) then
  return
end

local BufferSession = require("plugins.ai.genie.buffer_session")

describe("Genie buffer sessions", function()
  local sandbox, path, buf, request
  local requests, buffers
  local next_id = 1000
  local original_system, original_notify, original_defer_fn
  local timers, clock

  local function given_timer(callback, delay)
    local timer = { callback = callback, deadline = clock + delay, closed = false }
    function timer:is_closing() return self.closed end
    function timer:stop() self.closed = true end
    function timer:close() self.closed = true end
    timers[#timers + 1] = timer
    return timer
  end

  local function when_time_passes(milliseconds)
    clock = clock + milliseconds
    for _, timer in ipairs(timers) do
      if not timer.closed and timer.deadline <= clock then
        timer.closed = true
        timer.callback()
      end
    end
  end

  local function given_buffer(name, lines)
    local file = sandbox .. "/" .. name
    vim.fn.writefile(lines, file)
    local buffer = vim.fn.bufadd(file)
    vim.fn.bufload(buffer)
    vim.api.nvim_set_current_buf(buffer)
    buffers[#buffers + 1] = buffer
    return file, buffer
  end

  local function given_request(file, kind)
    next_id = next_id + 1
    local session = { id = next_id, path = file, kind = kind or "!" }
    BufferSession.start(session)
    requests[#requests + 1] = session
    return session
  end

  local function when_tool(session, file, operation, args)
    return vim.json.decode(BufferSession.dispatch(vim.json.encode(vim.tbl_extend("force", {
      id = session.id, path = file, operation = operation,
    }, args or {}))))
  end

  before_each(function()
    sandbox = vim.fn.getcwd() .. "/.sandbox/2026-12-13-genie-specs/buffer-session"
    vim.fn.mkdir(sandbox, "p")
    requests, buffers = {}, {}
    original_system, original_notify, original_defer_fn = vim.system, vim.notify, vim.defer_fn
    timers, clock = {}, 0
    vim.defer_fn = given_timer
    path, buf = given_buffer("source.txt", { "alpha", "beta", "gamma" })
    request = given_request(path)
  end)

  after_each(function()
    require("plugins.ai.genie.agent").cancel(true)
    vim.system, vim.notify, vim.defer_fn = original_system, original_notify, original_defer_fn
    for _, session in ipairs(requests) do
      BufferSession.stop(session)
    end
    for _, buffer in ipairs(buffers) do
      if vim.api.nvim_buf_is_valid(buffer) then
        vim.api.nvim_buf_delete(buffer, { force = true })
      end
    end
    when_time_passes(1000)
  end)

  it("preserves unsaved user text and separate undo steps when an agent edits", function()
    -- GIVEN unsaved user text.
    vim.api.nvim_buf_set_lines(buf, 2, 3, false, { "my gamma" })
    local actual = when_tool(request, path, "read")
    assert.truthy(actual.text:find("my gamma", 1, true))
    -- WHEN an agent edits another line.
    actual = when_tool(request, path, "edit", { oldText = "beta", newText = "agent beta" })
    -- THEN the buffer changes without a save, and undo keeps user changes separate.
    assert.is_nil(actual.error)
    local expected = { "alpha", "agent beta", "my gamma" }
    assert.are.same(expected, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    assert.are.same({ "alpha", "beta", "gamma" }, vim.fn.readfile(path))
    assert.is_true(vim.bo[buf].modified)
    vim.cmd("undo")
    assert.are.same({ "alpha", "beta", "my gamma" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    vim.cmd("undo")
    assert.are.same({ "alpha", "beta", "gamma" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
  end)

  it("autosaves current user text after the session stops and the user changes buffers", function()
    -- GIVEN an AI edit and later user text with the real timer.
    vim.defer_fn = original_defer_fn
    when_tool(request, path, "read")
    assert.is_nil(when_tool(request, path, "edit", { oldText = "beta", newText = "agent beta" }).error)
    vim.api.nvim_buf_set_lines(buf, 2, 3, false, { "user gamma" })
    BufferSession.stop(request)
    -- WHEN the user changes buffers and the timer expires.
    local _, other = given_buffer("other.txt", { "other" })
    local actual = vim.wait(2000, function() return not vim.bo[buf].modified end, 10)
    -- THEN disk contains both edits and the current buffer does not change.
    local expected = { "alpha", "agent beta", "user gamma" }
    assert.is_true(actual)
    assert.are.same(expected, vim.fn.readfile(path))
    assert.are.equal(other, vim.api.nvim_get_current_buf())
  end)

  it("restarts one autosave timer when two agents edit the same buffer", function()
    -- GIVEN two sessions with the same snapshot.
    local two = given_request(path)
    when_tool(request, path, "read")
    when_tool(two, path, "read")
    assert.is_nil(when_tool(request, path, "edit", { oldText = "alpha", newText = "one" }).error)
    when_time_passes(600)
    local first = timers[1]
    -- WHEN the second agent edits before the first timer expires.
    assert.is_nil(when_tool(two, path, "edit", { oldText = "gamma", newText = "two" }).error)
    assert.is_true(first:is_closing())
    -- A canceled callback can already be queued in the real event loop.
    first.callback()
    when_time_passes(600)
    -- THEN the first deadline does not save, and the new deadline saves both edits.
    local expected = { "alpha", "beta", "gamma" }
    assert.are.same(expected, vim.fn.readfile(path))
    when_time_passes(399)
    assert.is_true(vim.bo[buf].modified)
    when_time_passes(1)
    local actual = vim.bo[buf].modified
    expected = { "one", "beta", "two" }
    assert.is_false(actual)
    assert.are.same(expected, vim.fn.readfile(path))
  end)

  it("autosaves an inserted answer with current user edits after the session stops", function()
    -- GIVEN an unchanged question and user text in another line.
    request.selected = { "beta" }
    request.answer, request.prefix, request.suffix = "Answer.", "-- ", ""
    request.status = { buf = buf, position = function() return 1, 2 end }
    vim.api.nvim_buf_set_lines(buf, 2, 3, false, { "user gamma" })
    BufferSession.stop(request)
    -- WHEN the answer replaces the question and the autosave timer expires.
    require("plugins.ai.genie.buffer").apply_answer(request)
    assert.is_true(vim.bo[buf].modified)
    when_time_passes(1000)
    -- THEN disk contains the answer and current user text.
    local actual = vim.fn.readfile(path)
    local expected = { "alpha", "-- 🤖 Answer.", "user gamma" }
    assert.are.same(expected, actual)
    assert.is_false(vim.bo[buf].modified)
  end)

  it("autosaves a full buffer write", function()
    -- GIVEN a current snapshot.
    when_tool(request, path, "read")
    -- WHEN the agent replaces the buffer and the timer expires.
    assert.is_nil(when_tool(request, path, "write", { content = "replacement\n" }).error)
    when_time_passes(1000)
    local actual = vim.bo[buf].modified
    -- THEN disk contains the replacement.
    local expected = { "replacement" }
    assert.is_false(actual)
    assert.are.same(expected, vim.fn.readfile(path))
  end)

  it("does not autosave user-only edits after a rejected AI edit", function()
    -- GIVEN a user edit that invalidates the snapshot.
    when_tool(request, path, "read")
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "user text" })
    -- WHEN the AI edit fails and one autosave interval passes.
    local actual = when_tool(request, path, "edit", { oldText = "beta", newText = "agent beta" })
    assert.is_not_nil(actual.error)
    when_time_passes(1200)
    -- THEN no timer exists and disk remains unchanged.
    assert.are.equal(0, #timers)
    local expected = { "alpha", "beta", "gamma" }
    assert.are.same(expected, vim.fn.readfile(path))
    assert.is_true(vim.bo[buf].modified)
  end)

  it("does not autosave an unloaded buffer", function()
    -- GIVEN an AI edit with a pending autosave.
    when_tool(request, path, "read")
    assert.is_nil(when_tool(request, path, "edit", { oldText = "beta", newText = "agent beta" }).error)
    -- WHEN the buffer is deleted before the timer expires.
    vim.api.nvim_buf_delete(buf, { force = true })
    when_time_passes(1200)
    -- THEN disk remains unchanged.
    local actual = vim.fn.readfile(path)
    local expected = { "alpha", "beta", "gamma" }
    assert.are.same(expected, actual)
  end)

  it("does not overwrite external disk changes during autosave", function()
    -- GIVEN an AI edit followed by an external disk change.
    when_tool(request, path, "read")
    assert.is_nil(when_tool(request, path, "edit", { oldText = "beta", newText = "agent beta" }).error)
    vim.fn.writefile({ "external text" }, path)
    local time = os.time() + 5
    assert(vim.uv.fs_utime(path, time, time))
    local actual
    vim.notify = function(message) actual = message end
    -- WHEN the autosave timer expires.
    when_time_passes(1000)
    assert.is_not_nil(actual)
    -- THEN external text remains on disk and AI text remains unsaved.
    local expected = { "external text" }
    assert.are.same(expected, vim.fn.readfile(path))
    assert.is_true(vim.bo[buf].modified)
  end)

  it("reports autosave failures without forcing a readonly write", function()
    -- GIVEN an AI edit followed by a readonly buffer.
    when_tool(request, path, "read")
    assert.is_nil(when_tool(request, path, "edit", { oldText = "beta", newText = "agent beta" }).error)
    vim.bo[buf].readonly = true
    local actual
    vim.notify = function(message) actual = message end
    -- WHEN the autosave timer expires.
    when_time_passes(1000)
    assert.is_not_nil(actual)
    -- THEN the failure is reported and unsaved text remains in the buffer.
    assert.truthy(actual:find("Genie autosave failed:", 1, true))
    local expected = { "alpha", "beta", "gamma" }
    assert.are.same(expected, vim.fn.readfile(path))
    assert.is_true(vim.bo[buf].modified)
  end)

  it("stops after three stale edits without replacing user text", function()
    -- GIVEN a read followed by an overlapping user edit.
    when_tool(request, path, "read")
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "user text" })
    -- WHEN the agent retries the stale edit three times.
    for _ = 1, 3 do
      local actual = when_tool(request, path, "edit", { oldText = "beta", newText = "agent" })
      assert.is_not_nil(actual.error)
    end
    -- THEN the session fails and user text remains.
    assert.is_not_nil(request.failure)
    local actual = vim.api.nvim_buf_get_lines(buf, 1, 2, false)
    local expected = { "user text" }
    assert.are.same(expected, actual)
  end)

  it("applies concurrent edits that do not overlap and rejects a stale full write", function()
    -- GIVEN two sessions that read the same text.
    local two = given_request(path)
    when_tool(request, path, "read")
    when_tool(two, path, "read")
    -- WHEN the sessions edit different lines.
    assert.is_nil(when_tool(request, path, "edit", { oldText = "alpha", newText = "one" }).error)
    assert.is_nil(when_tool(two, path, "edit", { oldText = "gamma", newText = "two" }).error)
    -- THEN both edits remain, and a full write needs a new read.
    local actual = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local expected = { "one", "beta", "two" }
    assert.are.same(expected, actual)
    assert.is_not_nil(when_tool(two, path, "write", { content = "replace all\n" }).error)
    when_tool(two, path, "read")
    assert.is_nil(when_tool(two, path, "write", { content = "replace all\n" }).error)
    assert.are.same({ "replace all" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
  end)

  it("restores all changes from one agent write with one undo", function()
    -- GIVEN a three-line buffer that the agent has read.
    when_tool(request, path, "read")
    -- WHEN one write changes two separate lines.
    assert.is_nil(when_tool(request, path, "write", { content = "ALPHA\nbeta\nGAMMA\n" }).error)
    vim.cmd("undo")
    -- THEN one undo restores both lines.
    local actual = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local expected = { "alpha", "beta", "gamma" }
    assert.are.same(expected, actual)
  end)

  it("allows questions to read but rejects edits and calls after stop", function()
    -- GIVEN a question session.
    local question = given_request(path, "?")
    -- WHEN it reads, edits, and reads again after stop.
    local actual = when_tool(question, path, "read")
    assert.is_nil(actual.error)
    actual = when_tool(question, path, "edit", { oldText = "alpha", newText = "bad" })
    assert.is_not_nil(actual.error)
    BufferSession.stop(question)
    actual = when_tool(question, path, "read")
    -- THEN the stopped session rejects access.
    assert.is_not_nil(actual.error)
  end)

  it("uses a newly loaded buffer and rejects access after its unload", function()
    -- GIVEN a disk file that the agent has read.
    local disk = sandbox .. "/disk.txt"
    vim.fn.writefile({ "disk" }, disk)
    when_tool(request, disk, "read")
    local hidden = vim.fn.bufadd(disk)
    vim.fn.bufload(hidden)
    buffers[#buffers + 1] = hidden
    -- WHEN the agent edits the loaded file.
    local actual = when_tool(request, disk, "edit", { oldText = "disk", newText = "shared" })
    -- THEN disk stays unchanged and the loaded buffer receives the edit.
    assert.is_nil(actual.error)
    assert.are.same({ "disk" }, vim.fn.readfile(disk))
    assert.are.same({ "shared" }, vim.api.nvim_buf_get_lines(hidden, 0, -1, false))
    vim.api.nvim_buf_delete(hidden, { force = true })
    assert.is_not_nil(when_tool(request, disk, "read").error)
    hidden = vim.fn.bufadd(disk)
    vim.fn.bufload(hidden)
    buffers[#buffers + 1] = hidden
    assert.is_nil(when_tool(request, disk, "read").error)
  end)

  it("rejects binary files and readonly buffer writes", function()
    -- GIVEN a binary file and a readonly buffer.
    local binary = sandbox .. "/binary.txt"
    vim.fn.writefile({ "a\nb" }, binary, "b")
    vim.bo[buf].readonly = true
    -- WHEN the agent reads binary text and writes the readonly buffer.
    local actual = when_tool(request, binary, "read")
    -- THEN both operations fail.
    assert.is_not_nil(actual.error)
    actual = when_tool(request, path, "write", { content = "bad" })
    assert.is_not_nil(actual.error)
  end)

  it("creates and edits files that have no loaded buffer", function()
    -- GIVEN a path that does not exist.
    local file = sandbox .. "/new.txt"
    vim.fn.delete(file)
    -- WHEN the agent creates and then edits the file.
    local actual = when_tool(request, file, "write", { content = "new\n" })
    assert.is_nil(actual.error)
    assert.are.same({ "new" }, vim.fn.readfile(file))
    when_tool(request, file, "read")
    actual = when_tool(request, file, "edit", { oldText = "new", newText = "changed" })
    -- THEN disk contains the edited text.
    assert.is_nil(actual.error)
    local expected = { "changed" }
    assert.are.same(expected, vim.fn.readfile(file))
  end)

  it("rejects a full write after an unsaved user edit", function()
    -- GIVEN a read followed by an unsaved change.
    when_tool(request, path, "read")
    vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "local" })
    -- WHEN the agent writes its old snapshot.
    local actual = when_tool(request, path, "write", { content = "old\n" })
    -- THEN the write fails and current text remains.
    assert.is_not_nil(actual.error)
    local expected = { "local", "beta", "gamma" }
    assert.are.same(expected, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
  end)

  it("launches Pi without saving and removes its completed session", function()
    -- GIVEN an unsaved instruction and a process substitute.
    local launch_path, launch_buf = given_buffer("launch.lua", { "-- AI! change beta", "local beta = 1" })
    vim.api.nvim_buf_set_lines(launch_buf, 1, 2, false, { "local beta = 2" })
    local captured
    vim.notify = function() end
    vim.system = function(args, opts, on_exit)
      captured = { args = args, opts = opts, on_exit = on_exit }
      return { kill = function() end }
    end
    -- WHEN the plugin starts an instruction.
    require("plugins.ai.genie.agent").execute({ line1 = 1, line2 = 1 }, {
      model = "test-provider/test-model", reasoning = "medium", system_prompt = "Test instructions.",
    })
    -- THEN Pi receives unsaved text and does not store a session.
    assert.is_not_nil(captured)
    assert.are.same({ "-- AI! change beta", "local beta = 1" }, vim.fn.readfile(launch_path))
    assert.truthy(captured.opts.stdin:find("local beta = 2", 1, true))
    for _, expected in ipairs({ "--no-extensions", "--no-session", "read,edit,write,find,ls" }) do
      local actual = vim.tbl_contains(captured.args, expected)
      assert.is_true(actual)
    end
    local running = { id = tonumber(captured.opts.env.GENIE_ID) }
    when_tool(running, launch_path, "read")
    assert.is_nil(when_tool(running, launch_path, "edit", { oldText = "beta = 2", newText = "beta = 3" }).error)
    captured.opts.stdout(nil, vim.json.encode({ type = "message_end", message = {
      role = "assistant", stopReason = "stop", content = { { type = "text", text = "Done." } },
    } }) .. "\n")
    captured.on_exit({ code = 0 })
    vim.wait(30)
    assert.are.same({ "local beta = 3" }, vim.api.nvim_buf_get_lines(launch_buf, 1, 2, false))
    assert.are.same({ "-- AI! change beta", "local beta = 1" }, vim.fn.readfile(launch_path))
    assert.is_not_nil(when_tool(running, launch_path, "read").error)
  end)

  it("reads and edits unsaved text through the real Pi extension", function()
    if not vim.env.GENIE_TEST_LOADER then
      pending("Set GENIE_TEST_LOADER to the Pi extension loader path")
      return
    end
    -- GIVEN unsaved text and an active connection.
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "local" })
    local env, bridge = BufferSession.start(request)
    env.GENIE_TEST_LOADER = vim.env.GENIE_TEST_LOADER
    env.GENIE_TEST_BRIDGE, env.GENIE_TEST_FILE = bridge, path
    local actual
    local output = {}
    -- WHEN the Node integration test uses the real extension.
    vim.fn.jobstart({ "node", vim.fn.fnamemodify(spec_path, ":h") .. "/tests/bridge_spec.mjs" }, {
      env = env,
      on_stdout = function(_, data) vim.list_extend(output, data) end,
      on_stderr = function(_, data) vim.list_extend(output, data) end,
      on_exit = function(_, code) actual = code end,
    })
    assert.is_true(vim.wait(30000, function() return actual ~= nil end, 10), "Bridge test timed out")
    -- THEN the extension changes only buffer text.
    local expected = 0
    assert.are.equal(expected, actual, table.concat(output, "\n"))
    assert.are.same({ "agent's λ text" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
  end)
end)
