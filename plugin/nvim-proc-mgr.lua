-- Defines :NvimProcMgr at startup without loading the plugin's Lua modules.
-- Everything heavy is required inside the callbacks, so a lazy.nvim
-- `cmd = { "NvimProcMgr" }` stub and this file agree on the same entry point.
if vim.g.loaded_nvim_proc_mgr then
  return
end
vim.g.loaded_nvim_proc_mgr = true

vim.api.nvim_create_user_command("NvimProcMgr", function(args)
  require("nvim-proc-mgr.commands").dispatch(args.fargs, args.bang)
end, {
  nargs = "*",
  bang = true,
  desc = "nvim-proc-mgr",
  complete = function(arglead, cmdline, pos)
    return require("nvim-proc-mgr.commands").complete(arglead, cmdline, pos)
  end,
})
