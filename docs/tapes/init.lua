-- Hermetic init for the README tapes: the plugin, popup.nvim, plenary and the OpenTUI core, all
-- taken from the environment capture.sh sets (symlinks under /tmp/pm-demo, so no home path
-- appears in a process row). No user config, no mappings.
for _, var in ipairs { "PM_DIR", "POPUP_DIR", "PLENARY_DIR", "OPENTUI_DIR" } do
  local p = vim.env[var]
  assert(p and vim.uv.fs_stat(p), var .. " is not set to a directory")
  vim.opt.runtimepath:prepend(p)
end
vim.o.swapfile = false
vim.o.shortmess = vim.o.shortmess .. "I"
require("nvim-proc-mgr").setup { refresh_ms = 1500 }
