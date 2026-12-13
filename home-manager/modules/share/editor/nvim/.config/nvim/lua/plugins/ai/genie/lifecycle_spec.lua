local spec_path = debug.getinfo(1, "S").source:sub(2)
if dofile(spec_path:match("^(.*)/") .. "/spec_helper.lua")(spec_path, { describe = describe, it = it, assert = assert }) then
  return
end

describe("Genie request lifecycle", function()
  local sandbox, initial_servers, captured, launch_failure, buf
  local original_system, original_notify, original_modules
  local modules = { "plugins.ai.genie", "plugins.ai.genie.agent", "plugins.ai.genie.buffer_session", "plugins.ai.genie.providers.pi" }

  local function given_request(kind)
    local path = sandbox .. "/request.lua"
    buf = vim.fn.bufadd(path)
    vim.fn.bufload(buf)
    vim.api.nvim_set_current_buf(buf)
    vim.bo.commentstring = "-- %s"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "-- AI" .. kind .. " explain this", "local value = 1" })
    vim.cmd("1Wish")
    return captured, path
  end

  local function when_read(call, path)
    return vim.json.decode(require("plugins.ai.genie.buffer_session").dispatch(vim.json.encode({
      id = tonumber(call.opts.env.GENIE_ID), path = path, operation = "read",
    })))
  end

  local function when_complete(call, code, stop_reason)
    call.opts.stdout(nil, vim.json.encode({ type = "message_end", message = {
      role = "assistant", stopReason = stop_reason, content = { { type = "text", text = "A value." } },
    } }) .. "\n")
    call.on_exit({ code = code })
    vim.wait(30)
  end

  before_each(function()
    sandbox = vim.fn.getcwd() .. "/.sandbox/2026-12-13-genie-specs/lifecycle"
    vim.fn.mkdir(sandbox, "p")
    initial_servers = vim.fn.serverlist()
    original_system, original_notify = vim.system, vim.notify
    original_modules = {}
    for _, name in ipairs(modules) do
      original_modules[name] = package.loaded[name]
      package.loaded[name] = nil
    end
    captured, launch_failure, buf = nil, false, nil
    vim.notify = function() end
    vim.system = function(command, opts, on_exit)
      if launch_failure then
        error("Cannot start Pi")
      end
      captured = { command = command, opts = opts, on_exit = on_exit, kills = {} }
      local actual = captured
      return { kill = function(_, signal) actual.kills[#actual.kills + 1] = signal end }
    end
    require("plugins.ai.genie")
  end)

  after_each(function()
    if package.loaded["plugins.ai.genie.agent"] then
      package.loaded["plugins.ai.genie.agent"].cancel(true)
    end
    vim.system, vim.notify = original_system, original_notify
    if buf and vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_delete(buf, { force = true })
    end
    for _, name in ipairs(modules) do
      package.loaded[name] = original_modules[name]
    end
  end)

  it("registers Wish and keymaps without loading the agent or opening sockets", function()
    -- GIVEN plugin registration without a request.
    local expected = { "cancel", "cancel-all" }
    -- WHEN the command, keymaps, and completion are inspected.
    local actual = vim.fn.getcompletion("Wish cancel", "cmdline")
    -- THEN registration is complete and agent resources remain absent.
    assert.are.same(expected, actual)
    assert.are.equal(2, vim.fn.exists(":Wish"))
    assert.are.equal("<Cmd>Wish<CR>", vim.fn.maparg("<leader>ai", "n"))
    assert.are.equal("<Cmd>Wish cancel<CR>", vim.fn.maparg("<leader>ac", "n"))
    assert.are.equal("<Cmd>Wish cancel-all<CR>", vim.fn.maparg("<leader>aC", "n"))
    assert.is_nil(package.loaded["plugins.ai.genie.agent"])
    assert.is_nil(package.loaded["plugins.ai.genie.buffer_session"])
    assert.are.same(initial_servers, vim.fn.serverlist())
  end)

  it("passes constants from the plugin to Pi", function()
    -- GIVEN the plugin constants.
    local expected = "github-copilot/gpt-6-luna:medium"
    -- WHEN a request starts through Wish.
    local call = given_request("!")
    -- THEN Pi receives the model, reasoning, and system prompt.
    local actual = call.command[3]
    assert.are.equal(expected, actual)
    assert.truthy(call.command[13]:find("Read the entire source file", 1, true))
    assert.is_nil(require("plugins.ai.genie").model)
  end)

  it("passes injected configuration through the agent to Pi", function()
    -- GIVEN a buffer and an independent configuration.
    given_request("!")
    vim.cmd("Wish cancel")
    local config = {
      model = "test-provider/test-model",
      reasoning = "high",
      system_prompt = "Use the injected prompt.",
    }
    -- WHEN the agent receives the configuration.
    require("plugins.ai.genie.agent").execute({ line1 = 1, line2 = 1 }, config)
    -- THEN Pi receives the injected values.
    local actual = { captured.command[3], captured.command[13] }
    local expected = { "test-provider/test-model:high", config.system_prompt }
    assert.are.same(expected, actual)
  end)

  for _, kind in ipairs({ "!", "?" }) do
    for _, outcome in ipairs({ { code = 0, reason = "stop" }, { code = 1, reason = "error" },
      { code = 0, reason = "aborted" }, { code = 0, reason = "toolUse" } }) do
      it("removes AI" .. kind .. " resources after " .. outcome.reason, function()
        -- GIVEN an active instruction or question.
        local call, path = given_request(kind)
        assert.is_nil(when_read(call, path).error)
        assert.is_true(vim.tbl_contains(vim.fn.serverlist(), call.opts.env.GENIE_SOCKET))
        -- WHEN Pi completes or fails.
        when_complete(call, outcome.code, outcome.reason)
        -- THEN the session rejects calls and its socket disappears.
        local actual = when_read(call, path)
        assert.is_not_nil(actual.error)
        assert.are.same(initial_servers, vim.fn.serverlist())
      end)
    end

    it("ignores late AI" .. kind .. " output after cancellation", function()
      -- GIVEN an active request.
      local call, path = given_request(kind)
      -- WHEN cancellation precedes late completion output.
      vim.cmd("Wish cancel")
      local expected = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      when_complete(call, 0, "stop")
      -- THEN the buffer stays unchanged and the session stays removed.
      local actual = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      assert.are.same(expected, actual)
      assert.is_not_nil(when_read(call, path).error)
      assert.are.same(initial_servers, vim.fn.serverlist())
    end)

    it("removes AI" .. kind .. " resources after a process launch failure", function()
      -- GIVEN a process launcher that fails.
      launch_failure = true
      -- WHEN the request starts.
      given_request(kind)
      -- THEN no socket remains.
      local actual = vim.fn.serverlist()
      local expected = initial_servers
      assert.are.same(expected, actual)
    end)
  end

  it("keeps a parallel session connected until all requests stop", function()
    -- GIVEN two active requests on one connection.
    local one, path = given_request("!")
    local two = given_request("?")
    assert.are.equal(one.opts.env.GENIE_SOCKET, two.opts.env.GENIE_SOCKET)
    -- WHEN one request completes.
    when_complete(one, 0, "stop")
    -- THEN the other request keeps access until cancel-all runs.
    assert.is_not_nil(when_read(one, path).error)
    assert.is_nil(when_read(two, path).error)
    vim.cmd("Wish cancel-all")
    local actual = when_read(two, path)
    assert.is_not_nil(actual.error)
    assert.are.same(initial_servers, vim.fn.serverlist())
  end)

  it("removes active sessions before editor shutdown", function()
    -- GIVEN an active request.
    local call, path = given_request("!")
    -- WHEN the editor shutdown event runs.
    vim.api.nvim_exec_autocmds("VimLeavePre", {})
    -- THEN the session rejects calls and its socket disappears.
    local actual = when_read(call, path)
    assert.is_not_nil(actual.error)
    assert.are.same(initial_servers, vim.fn.serverlist())
  end)
end)
