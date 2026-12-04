--- One place for messages: the core's toast when it is there, vim.notify otherwise.
local M = {}

--- @param msg string|string[]
--- @param level "ok"|"info"|"warn"|"error"|nil
function M.say(msg, level)
  local lines = type(msg) == "table" and msg or { msg }
  local ok = pcall(function()
    require("opentui.ui").toast(lines, { level = level or "info" })
  end)
  if not ok then
    local levels =
      { ok = vim.log.levels.INFO, info = vim.log.levels.INFO, warn = vim.log.levels.WARN, error = vim.log.levels.ERROR }
    vim.notify("nvim-proc-mgr: " .. table.concat(lines, "\n"), levels[level or "info"])
  end
end

return M
