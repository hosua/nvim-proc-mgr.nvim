--- nvim-proc-mgr: public API.
---
--- setup() is optional: every entry point resolves the config on first use,
--- so the plugin works with `opts = {}` or with no setup call at all.
local M = {}

--- @param opts table|nil user overrides, merged over config.defaults
function M.setup(opts)
  local cfg = require("nvim-proc-mgr.config").resolve(opts)
  if cfg.keymaps then
    vim.keymap.set("n", "<leader>sP", "<cmd>NvimProcMgr<cr>", { desc = "nvim processes (inspect, kill)" })
  end
end

--- Open the window on a view.
--- @param view "all"|"project"|"orphans"|"marked"|nil
--- @return table|nil handle
function M.open(view)
  return require("nvim-proc-mgr.ui").open(view)
end

function M.close()
  require("nvim-proc-mgr.ui").close()
end

--- SIGTERM every orphan, after the same confirm as in the window. No window opens.
function M.kill_orphans()
  local session = require "nvim-proc-mgr.session"
  local model = require "nvim-proc-mgr.model"
  local notify = require "nvim-proc-mgr.notify"
  local ok, why = require("nvim-proc-mgr.procs.collect").supported()
  if not ok then
    return notify.say(why, "error")
  end
  local s = session.new(vim.fn.getcwd())
  session.refresh(s, function()
    if not s.state.forest then
      return notify.say(tostring(s.state.error or "could not read the processes"), "error")
    end
    local marked, n = model.mark_by(s.state, "orphans")
    if n == 0 then
      s.alive = false
      return notify.say("No orphans found", "info")
    end
    s.state = marked
    require("nvim-proc-mgr.kill").run(s, "term", nil, nil)
  end)
end

return M
