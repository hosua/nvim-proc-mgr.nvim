--- x and X: work out what would die, look inside the targets read-only, ask, then signal. The
--- confirm is a danger dialog with No as the default; nothing is signalled before `y`.
local config = require "nvim-proc-mgr.config"
local model = require "nvim-proc-mgr.model"
local notify = require "nvim-proc-mgr.notify"
local peek = require "nvim-proc-mgr.peek"
local session = require "nvim-proc-mgr.session"
local signal = require "nvim-proc-mgr.procs.signal"
local view = require "nvim-proc-mgr.view"

local M = {}

--- Sends the signals. Tests replace it with a recorder: a fixture's pids are not real ones.
M.sender = signal.send

--- Peeking asks every target at once; more than this and the confirm would wait too long.
M.MAX_PEEKS = 12

--- The pids that would take this editor down: ours, and everything the model marks protected.
--- @param state NvimProcMgrState
--- @return table<integer, boolean>
function M.protected(state)
  local set = { [vim.fn.getpid()] = true }
  for id, info in pairs(state.info) do
    if info.protected then
      set[tonumber(id)] = true
    end
  end
  return set
end

--- Signal the plan. Pure of UI except the messages.
--- @param s NvimProcMgrSession
--- @param plan table
--- @param mode "term"|"kill_tree"
--- @param after fun()|nil
function M.fire(s, plan, mode, after)
  local sig = mode == "term" and "SIGTERM" or "SIGKILL"
  local targets = {}
  for _, pid in ipairs(plan.pids) do
    local n = s.state.forest and s.state.forest.by_id[tostring(pid)]
    targets[#targets + 1] = { pid = pid, start = n and n.start }
  end
  local res = M.sender(targets, sig:lower(), { protect = M.protected(s.state) })
  local msg = ("Sent %s to %d process%s"):format(sig, #res.sent, #res.sent == 1 and "" or "es")
  if #res.gone > 0 then
    msg = msg .. (" (%d already gone)"):format(#res.gone)
  end
  notify.say(msg, #res.sent > 0 and "ok" or "warn")
  for _, f in ipairs(res.failed) do
    notify.say(("Not signalled %d: %s"):format(f.pid, f.err), "error")
  end
  if sig == "SIGTERM" then
    s.state = model.stamp_term(s.state, res.sent, session.now_ms())
  end
  local function again()
    if s.alive then
      session.refresh(s)
    end
  end
  again()
  -- Processes take a moment to exit; and one that ignores SIGTERM turns `warn` after the grace time.
  vim.defer_fn(again, 700)
  vim.defer_fn(again, config.get().term_grace_ms + 300)
  if after then
    after()
  end
end

--- Ask, then signal. `hold(true/false)` lets the window stop its refresh while the dialog is up.
--- @param s NvimProcMgrSession
--- @param mode "term"|"kill_tree"
--- @param cursor_id string|nil the row under the cursor, used when nothing is marked
--- @param hold fun(on: boolean)|nil
function M.run(s, mode, cursor_id, hold)
  hold = hold or function() end
  local plan = model.plan(s.state, mode, cursor_id)
  if #plan.pids == 0 then
    local why = plan.skipped[1] and plan.skipped[1].why or "Nothing to signal on this row"
    return notify.say(why, "warn")
  end
  local sig = mode == "term" and "SIGTERM" or "SIGKILL"
  hold(true)
  local targets = {}
  for _, n in ipairs(plan.nodes) do
    local sock = peek.socket_of(n.pid, n.proc.args)
    if sock and #targets < M.MAX_PEEKS then
      targets[#targets + 1] = { pid = n.pid, address = sock }
    end
  end
  peek.many(targets, { timeout_ms = config.get().peek_timeout_ms }, function(peeks)
    if not s.alive then
      return hold(false)
    end
    require("opentui.ui").confirm {
      parent = true,
      title = ("Send %s?"):format(sig),
      danger = true,
      lines = view.kill_lines(plan, mode, { home = vim.env.HOME, peeks = peeks, info = s.state.info }),
      choices = {
        { key = "y", label = "send " .. sig },
        { key = "n", label = "keep", default = true },
      },
      on_choice = function(key)
        hold(false)
        if key == "y" then
          M.fire(s, plan, mode)
        end
      end,
    }
  end)
end

return M
