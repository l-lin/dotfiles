local BufferSession = require("plugins.ai.genie.buffer_session")
local M = {}

---@class dotfiles.genie.PiConfig
---@field model string Pi model identifier.
---@field reasoning string Pi reasoning level.
---@field system_prompt string Additional system instructions.

---@class dotfiles.genie.PiDelta
---@field type string Update name from Pi.
---@field delta? string New text.
---@field toolName? string Tool being prepared.

---@class dotfiles.genie.PiMessage
---@field role string Message author.
---@field stopReason? string Completion or failure reason.
---@field errorMessage? string Failure details.
---@field content? {type: string, text?: string}[] Answer and tool parts.

---@class dotfiles.genie.PiEvent
---@field type string Event name from Pi.
---@field message? dotfiles.genie.PiMessage Started or completed message.
---@field assistantMessageEvent? dotfiles.genie.PiDelta Streamed update.
---@field toolName? string Active tool name.
---@field args? table Tool input.
---@field partialResult? table Tool output so far.
---@field aborted? boolean Whether Pi stopped without completing.
---@field errorMessage? string Failure details.

-- Prompt -> Pi -> JSON records -> status and final answer.

---Collect streamed thinking, answer, or tool text for the status line.
---@param request dotfiles.genie.Request
---@param delta dotfiles.genie.PiDelta Pi content update.
local function update_activity(request, delta)
  if delta.type == "thinking_start" or delta.type == "text_start" then
    request.activity = delta.type == "thinking_start" and "Thinking: " or "Answer: "
  elseif delta.type == "toolcall_start" then
    request.activity = "Tool: " .. (delta.toolName or "") .. " "
  elseif delta.type:match("_delta$") then
    local activity = (request.activity or "") .. (delta.delta or "")
    request.activity = vim.fn.strcharpart(activity, math.max(0, vim.fn.strchars(activity) - 2000))
  end
  request.status:update(request.activity or "Working")
end

---Route a Pi event to status text, the final answer, or a request failure.
---@param request dotfiles.genie.Request
---@param record dotfiles.genie.PiEvent Pi JSON event.
local function event(request, record)
  if record.type == "message_start" and record.message and record.message.role == "assistant" then
    request.activity = ""
  elseif record.type == "message_update" then
    update_activity(request, record.assistantMessageEvent)
  elseif record.type == "tool_execution_start" then
    request.status:update("Tool: " .. record.toolName .. "\n" .. vim.json.encode(record.args or {}))
  elseif record.type == "tool_execution_update" then
    request.status:update("Tool: " .. record.toolName .. "\n" .. vim.json.encode(record.partialResult or {}))
  elseif record.type == "message_end" and record.message.role == "assistant" then
    local message = record.message
    if not message then
      request.failure = "Pi returned an empty message."
      return
    end
    request.completed = message.stopReason == "stop"
    if message.stopReason == "error" or message.stopReason == "aborted" then
      request.failure = message.errorMessage or "The agent failed or was aborted."
    end
    local text = {}
    for _, part in ipairs(message.content or {}) do
      if part.type == "text" then
        text[#text + 1] = part.text
      end
    end
    request.answer = table.concat(text, "\n")
  elseif record.type == "agent_settled" and record.aborted then
    request.failure = "The agent was aborted."
  elseif record.type == "auto_retry_start" then
    request.failure = "Automatic retry was stopped: " .. (record.errorMessage or "Pi failed.")
    assert(request.process):kill(15)
  end
end

---Decode complete JSON lines and keep unfinished text for the next process read.
---One read can end halfway through a JSON record.
---read 1: [record][part...
---read 2: ...rest][record]
---@param request dotfiles.genie.Request
---@param chunk string
local function consume(request, chunk)
  request.pending = request.pending .. chunk
  while true do
    local boundary = request.pending:find("\n", 1, true)
    if not boundary then
      break
    end
    local line = request.pending:sub(1, boundary - 1):gsub("\r$", "")
    request.pending = request.pending:sub(boundary + 1)
    if line ~= "" then
      local ok, record = pcall(vim.json.decode, line)
      if ok and type(record) == "table" then
        local handled, err = pcall(event, request, record)
        if not handled then
          request.failure = "Invalid Pi event: " .. tostring(err)
        end
      else
        request.failure = "Pi returned invalid JSON."
      end
    end
  end
end

---Start Pi with shared file tools. Collect output and call on_exit after the final pending record.
---@param request dotfiles.genie.Request
---@param prompt string
---@param root string
---@param is_active fun(): boolean
---@param on_exit fun(result: {code: integer})
---@param config dotfiles.genie.PiConfig
function M.launch(request, prompt, root, is_active, on_exit, config)
  local ready, env, extension = pcall(BufferSession.start, request)
  if not ready then
    request.failure = tostring(env)
    on_exit({ code = 1 })
    return
  end
  local launched, process = pcall(vim.system, {
    "pi", "--models", config.model .. ":" .. config.reasoning,
    "--mode", "json", "--no-session", "--no-extensions", "-e", extension,
    "--tools", request.kind == "!" and "read,edit,write,find,ls" or "read,find,ls",
    "--append-system-prompt", config.system_prompt,
  }, {
    cwd = root,
    env = env,
    stdin = prompt,
    text = true,
    ---Pi callbacks must wait until Neovim can change buffers.
    ---Handle output only while the request remains active.
    ---@param err? string
    ---@param data? string
    stdout = vim.schedule_wrap(function(err, data)
      if not is_active() then
        return
      end
      if err then
        request.failure = err
      end
      if data then
        consume(request, data)
      end
    end),
    ---Keep recent error text for the completion message.
    ---@param _? string
    ---@param data? string
    stderr = vim.schedule_wrap(function(_, data)
      if is_active() and data then
        request.stderr = (request.stderr .. data):sub(-4000)
      end
    end),
  ---Consume a final record without a line break before reporting completion.
  }, vim.schedule_wrap(function(result)
    if not is_active() then
      return
    end
    if request.pending ~= "" then
      consume(request, "\n")
    end
    on_exit(result)
  end))
  if launched then
    request.process = process
  else
    request.failure = tostring(process)
    on_exit({ code = 1 })
  end
end

return M
