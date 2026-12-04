--- :NvimProcMgr [all|project|orphans|marked] and its subcommands, with completion.
local config = require "nvim-proc-mgr.config"

local M = {}

--- @type table<string, fun(args: string[], bang: boolean)>
M.subcommands = {}

local function open_view(view)
  return function()
    require("nvim-proc-mgr").open(view)
  end
end

for _, v in ipairs(config.VIEWS) do
  M.subcommands[v] = open_view(v)
end

M.subcommands["kill-orphans"] = function()
  require("nvim-proc-mgr").kill_orphans()
end

M.subcommands.close = function()
  require("nvim-proc-mgr.ui").close()
end

--- No argument opens the All view.
--- @param fargs string[]
--- @param bang boolean
function M.dispatch(fargs, bang)
  local sub = fargs[1]
  if not sub then
    return open_view "all"()
  end
  local fn = M.subcommands[sub]
  if not fn then
    local names = vim.tbl_keys(M.subcommands)
    table.sort(names)
    vim.notify(
      ("nvim-proc-mgr: unknown subcommand %q (have: %s)"):format(tostring(sub), table.concat(names, ", ")),
      vim.log.levels.ERROR
    )
    return
  end
  fn(vim.list_slice(fargs, 2), bang)
end

--- @return string[]
function M.complete(arglead, cmdline, _)
  local words = vim.split(cmdline, "%s+")
  if #words > 2 then
    return {}
  end
  local names = vim.tbl_keys(M.subcommands)
  table.sort(names)
  return vim.tbl_filter(function(n)
    return vim.startswith(n, arglead)
  end, names)
end

return M
