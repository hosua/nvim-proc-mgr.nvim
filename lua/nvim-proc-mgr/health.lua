--- :checkhealth nvim-proc-mgr
local M = {}

function M.check()
  local h = vim.health
  h.start "nvim-proc-mgr"
  if vim.fn.has "nvim-0.11" == 1 then
    h.ok("Neovim " .. tostring(vim.version()))
  else
    h.error "Neovim >= 0.11 is required"
  end
  -- Which copy is loaded matters when a dev checkout and a lazy clone coexist.
  local src = debug.getinfo(require("nvim-proc-mgr").setup, "S").source:gsub("^@", "")
  h.info("loaded from " .. vim.fn.fnamemodify(src, ":~"))

  local ok, why = require("nvim-proc-mgr.procs.collect").supported()
  if ok then
    h.ok("/proc and ps found; memory shown as " .. require("nvim-proc-mgr.config").get().memory:upper())
  else
    h.error(why)
  end
  if vim.fn.filereadable "/proc/self/smaps_rollup" == 1 then
    h.ok "PSS is readable (smaps_rollup)"
  else
    h.warn "smaps_rollup is not readable: memory falls back to RSS, which counts shared pages once per process"
  end

  local core = pcall(require, "opentui.ui")
  if core then
    local bin = require("opentui").bin()
    if vim.fn.executable(bin) == 1 then
      h.ok("opentui.nvim and its binary found: " .. vim.fn.fnamemodify(bin, ":~"))
    else
      h.error("opentui.nvim is loaded but its binary is missing: run :OpenTUI build (" .. bin .. ")")
    end
  else
    h.error "opentui.nvim not found: add hosua/opentui.nvim to the plugin's dependencies"
  end

  local peek = require "nvim-proc-mgr.peek"
  if vim.uv.fs_stat(peek.script()) then
    h.ok("the peek script is at " .. vim.fn.fnamemodify(peek.script(), ":~"))
  else
    h.error("the peek script is missing: " .. peek.script())
  end
  local runtime = vim.env.XDG_RUNTIME_DIR
  if runtime and runtime ~= "" then
    h.info("RPC sockets are looked for under " .. runtime .. "/nvim.<user>/")
  else
    h.info "XDG_RUNTIME_DIR is not set: RPC sockets are looked for under /tmp/nvim.<user>/"
  end
end

return M
