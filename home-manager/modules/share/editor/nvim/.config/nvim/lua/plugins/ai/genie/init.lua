--
-- Plugin to integrate an AI agent directly on NeoVim.
-- Write instructions or questions directly in your buffer, and the agent will update your buffer directly with the response.
-- Only works with [pi](https://pid.dev).
--

local MODEL = "local/qwen4"
local REASONING = "low"
local SYSTEM_PROMPT = [[
Each request begins with "Request type: AI!" or "Request type: AI?". This fixes your mode. Obey it before all other rules.
AI! means change the codebase. Use the read, edit, and write tools to complete the task. Finish with real file edits. Never answer an AI! request with text, a summary, or a plan.
AI? means answer only. Investigate and return the answer as plain text. Never edit, create, or delete files for an AI? request.
Read the entire source file and relevant project context before you answer or edit.
Read each affected file in full before you edit it.
Never execute tests, test suites, test runners, or commands that run tests.
This rule applies even when project instructions ask for tests.
Other agents can edit files concurrently. Read files again immediately before editing.
Preserve unrelated changes. Do not revert another agent's changes.
Loaded Neovim buffers contain current unsaved edits. Never save them automatically.
Shell commands are unavailable. Use find and ls to locate files.
If an edit is stale, read the file again and preserve the current text.
Remove the selected instruction lines after successful implementation.
Do not remove selected source code that the implementation still needs.
Neovim will add indentation, comment prefixes, and the robot prefix.
Do not include a report, Markdown fences, or the original question in an answer.
]]

---Execute the AI request with the given options.
---@param opts dotfiles.genie.Selection
local function execute(opts)
  require("plugins.ai.genie.agent").execute(opts, {
    model = MODEL,
    reasoning = REASONING,
    system_prompt = SYSTEM_PROMPT,
  })
end

---Start the selected request, or cancel requests through the command argument.
---@param opts {args: string, line1: integer, line2: integer}
vim.api.nvim_create_user_command("Wish", function(opts)
  local agent = require("plugins.ai.genie.agent")
  if opts.args == "cancel" then
    agent.cancel(false)
  elseif opts.args == "cancel-all" then
    agent.cancel(true)
  elseif opts.args == "" then
    execute(opts)
  else
    vim.notify("Genie: Use cancel or cancel-all.", vim.log.levels.ERROR)
  end
end, {
  desc = "Run or cancel an AI request",
  range = true,
  nargs = "?",
  ---Offer the two supported cancellation arguments.
  ---@return string[]
  complete = function()
    return { "cancel", "cancel-all" }
  end,
})

vim.keymap.set("n", "<leader>ai", "<cmd>Wish<cr>", { desc = "Instruct AI" })
vim.keymap.set("x", "<leader>ai", function()
  if vim.fn.mode() == "\22" then
    vim.notify("Genie: Block selections are not supported.", vim.log.levels.ERROR)
    return
  end
  local first = vim.fn.line("v")
  local last = vim.fn.line(".")
  vim.cmd("normal! " .. vim.api.nvim_replace_termcodes("<Esc>", true, false, true))
  execute({ line1 = math.min(first, last), line2 = math.max(first, last) })
end, { desc = "Launch AI for selected lines" })
vim.keymap.set("n", "<leader>ac", "<cmd>Wish cancel<cr>", { desc = "Cancel nearest AI request" })
vim.keymap.set("n", "<leader>aC", "<cmd>Wish cancel-all<cr>", { desc = "Cancel all AI requests" })

return {}
