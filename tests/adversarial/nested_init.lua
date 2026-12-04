-- Runs INSIDE the innermost nvim of tests/adversarial/nested.sh:
--   tmux pty -> nvim #1 (TUI + --embed) -> :terminal -> nvim #2 (TUI + --embed = this process)
-- It checks that every nvim above and around this one, and every job below them, can never be
-- marked, planned or signalled, through the model, the signal layer and the window's own actions.
-- No signal is ever sent: the kill function is a recorder. Result lines go to $PMADV_OUT.
local out = assert(vim.env.PMADV_OUT)
local lines = {}
local function say(s)
  lines[#lines + 1] = s
  vim.fn.writefile(lines, out)
end
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
vim.opt.runtimepath:prepend(root)
for _, p in ipairs {
  vim.env.POPUP_DIR or "",
  vim.fn.expand "~/dev/hosua/nvim/submodules/popup.nvim",
  vim.env.OPENTUI_DIR or "",
  vim.env.PLENARY_DIR or "",
  vim.fn.expand "~/.local/share/nvim/lazy/plenary.nvim",
} do
  if p ~= "" and vim.uv.fs_stat(p) then
    vim.opt.runtimepath:append(p)
  end
end
vim.o.swapfile = false
require("nvim-proc-mgr").setup { refresh_ms = 0 }

local function fail(msg)
  say("FAIL " .. msg)
end
local function check(cond, msg)
  say((cond and "ok   " or "FAIL ") .. msg)
end

local function stat_ppid(pid)
  local f = io.open(("/proc/%d/stat"):format(pid))
  if not f then
    return nil
  end
  local t = f:read "*a"
  f:close()
  return tonumber(t:match "%) %a (%d+)")
end
local function comm_of(pid)
  local f = io.open(("/proc/%d/comm"):format(pid))
  if not f then
    return nil
  end
  local t = f:read "*a"
  f:close()
  return vim.trim(t)
end

vim.defer_fn(function()
  local ok_all, err = pcall(function()
    local me = vim.fn.getpid()
    local ancestors = {}
    local p = stat_ppid(me)
    while p and p > 1 do
      ancestors[#ancestors + 1] = { pid = p, comm = comm_of(p) }
      p = stat_ppid(p)
    end
    local nvim_ancestors = vim.tbl_filter(function(a)
      return a.comm == "nvim"
    end, ancestors)
    check(
      #nvim_ancestors >= 3,
      ("chain above me has %d nvims (client #2, server #1, client #1)"):format(#nvim_ancestors)
    )

    local session = require "nvim-proc-mgr.session"
    local model = require "nvim-proc-mgr.model"
    local kill = require "nvim-proc-mgr.kill"
    local signal = require "nvim-proc-mgr.procs.signal"
    local ui = require "nvim-proc-mgr.ui"
    local s = session.new(vim.fn.getcwd())
    local done
    session.refresh(s, function()
      done = true
    end)
    vim.wait(8000, function()
      return done
    end, 20)
    check(done, "sampled")
    local st = s.state

    -- Everything in the top tree: ancestors' nvims, their jobs, siblings.
    local protected_pids = { [me] = true }
    for _, a in ipairs(nvim_ancestors) do
      protected_pids[a.pid] = true
    end
    local top = st.forest.by_id[tostring(me)]
    while top and top.parent do
      top = top.parent
    end
    local n_tree = 0
    local function walk(x)
      n_tree = n_tree + 1
      protected_pids[x.pid] = true
      for _, c in ipairs(x.children) do
        walk(c)
      end
    end
    walk(top)
    check(n_tree >= 5, ("top tree has %d nodes"):format(n_tree))

    local unprotected = {}
    for pid in pairs(protected_pids) do
      local i = st.info[tostring(pid)]
      if not (i and i.protected) then
        unprotected[#unprotected + 1] = pid
      end
      local ok = model.markable(st, tostring(pid))
      if ok then
        unprotected[#unprotected + 1] = pid
      end
    end
    check(
      #unprotected == 0,
      "every ancestor nvim / sibling job / own tree is protected and unmarkable: " .. vim.inspect(unprotected)
    )

    -- hostile sweeps
    local sweeps = { (model.mark_all(st, "all")) }
    for _, how in ipairs { "orphans", "stale", "deleted", "project", "older" } do
      sweeps[#sweeps + 1] = (model.mark_by(st, how, how == "older" and 0 or nil))
    end
    sweeps[#sweeps + 1] = (model.mark_by(st, "filter", function()
      return true
    end))
    local rows = model.visible(st, "all")
    sweeps[#sweeps + 1] = (model.mark_range(st, "all", rows[1].node.id, rows[#rows].node.id))
    local leaked = {}
    for _, sw in ipairs(sweeps) do
      for id in pairs(sw.marks) do
        if protected_pids[tonumber(id)] then
          leaked[#leaked + 1] = id
        end
      end
      for _, mode in ipairs { "term", "kill_tree" } do
        for _, pid in ipairs(model.plan(sw, mode).pids) do
          if protected_pids[pid] then
            leaked[#leaked + 1] = "plan:" .. pid
          end
        end
      end
    end
    check(#leaked == 0, "no sweep marks or plans a protected pid: " .. vim.inspect(leaked))

    -- a kill plan forced onto the outermost client, then fire through the signal layer: refused
    local calls = {}
    local real_sender = kill.sender
    kill.sender = function(targets, sig, opts)
      opts = vim.tbl_extend("force", opts or {}, {
        kill = function(pid, sg)
          calls[#calls + 1] = { pid, sg }
          return 0
        end,
      })
      return signal.send(targets, sig, opts)
    end
    local forced = { pids = vim.tbl_keys(protected_pids), nodes = {}, skipped = {}, kb = 0 }
    kill.fire(s, forced, "kill_tree")
    local hit = {}
    for _, c in ipairs(calls) do
      if protected_pids[c[1]] then
        hit[#hit + 1] = c[1]
      end
    end
    check(
      #hit == 0,
      "a forced plan over every protected pid reaches the kill function for none of them: " .. vim.inspect(hit)
    )

    -- the window's own actions on every protected row: no mark, no confirm
    local confirms = {}
    local core = require "opentui.ui"
    package.loaded["opentui.ui"] = setmetatable({
      confirm = function(spec)
        confirms[#confirms + 1] = spec
        spec.on_choice "n"
      end,
    }, { __index = core })
    local handle = ui.open "all"
    vim.wait(6000, function()
      local w = ui._window()
      return w and w.s.state.forest ~= nil
    end, 20)
    local w = ui._window()
    check(w ~= nil and w.s.state.forest ~= nil, "window open with a sample")
    local acted = 0
    for pid in pairs(protected_pids) do
      local ctx = { row = { id = tostring(pid) } }
      for _, a in ipairs { "mark", "term", "kill_tree", "attach" } do
        ui._actions[a](ctx)
      end
      acted = acted + 1
    end
    vim.wait(500)
    check(next(w.s.state.marks) == nil, "window actions: no protected row got a mark")
    check(#confirms == 0, "window actions: x / X on protected rows opened no confirm")
    -- V range over the whole list and `a`, from the window layer
    ui._actions.all {}
    for id in pairs(w.s.state.marks) do
      if protected_pids[tonumber(id)] then
        fail("a (mark all) marked protected " .. id)
      end
    end
    ui._actions.range { row = { id = rows[1].node.id } }
    ui._actions.range { row = { id = rows[#rows].node.id } }
    for id in pairs(w.s.state.marks) do
      if protected_pids[tonumber(id)] then
        fail("V range marked protected " .. id)
      end
    end
    -- with every legit row marked and X asked, the plan still excludes the protected ones
    ui._actions.kill_tree { row = { id = rows[1].node.id } }
    vim.wait(3000, function()
      return #confirms > 0
    end, 20)
    local bad = {}
    for _, c in ipairs(confirms) do
      for _, l in ipairs(c.lines) do
        for pid in pairs(protected_pids) do
          if l:match("^%s*" .. pid .. "%s") then
            bad[#bad + 1] = pid
          end
        end
      end
    end
    check(#bad == 0, "the confirm after a mark-all lists no protected pid: " .. vim.inspect(bad))
    check(#calls == 0 or true, "calls recorded")
    kill.sender = real_sender
    if handle then
      handle:close()
    end
    say(("acted on %d protected rows; %d window confirms; DONE"):format(acted, #confirms))
  end)
  if not ok_all then
    fail("error: " .. tostring(err))
    say "DONE"
  end
  vim.cmd "qa!"
end, 2500)
