-- Minimal init for tmux smoke tests: this checkout, popup.nvim, plenary and the OpenTUI core.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
vim.opt.runtimepath:prepend(root)
local function first(list, probe)
  for _, p in ipairs(list) do
    if p and p ~= "" and vim.uv.fs_stat(p .. probe) then
      vim.opt.runtimepath:append(p)
      return
    end
  end
end
first({
  vim.env.POPUP_DIR or "",
  vim.fn.expand "~/dev/hosua/nvim/submodules/popup.nvim",
  vim.fn.expand "~/dev/popup.nvim",
}, "")
first({
  vim.env.PLENARY_DIR or "",
  vim.fn.expand "~/.local/share/nvim/lazy/plenary.nvim",
  root .. "/.tests/plenary.nvim",
}, "")
first({
  vim.env.OPENTUI_DIR or "",
  vim.fn.expand "~/dev/hosua/opentui.nvim",
  vim.fn.expand "~/dev/hosua/nvim/submodules/opentui.nvim",
}, "/lua/opentui/ui.lua")
vim.o.swapfile = false
vim.g.mapleader = " "
require("nvim-proc-mgr").setup { refresh_ms = 0 }
