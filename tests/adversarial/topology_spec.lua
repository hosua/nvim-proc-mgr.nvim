-- Tree shapes that real machines have: every process must be exactly one row, in every view.
--   tests/adversarial/run.sh  (this file is picked up with safety_spec.lua)
local fx = require "fixture_proc_root"
local kind = require "nvim-proc-mgr.procs.kind"
local model = require "nvim-proc-mgr.model"
local view = require "nvim-proc-mgr.view"

local function state_of(procs)
  local forest = fx.forest(procs, { own_pid = 9999 })
  local st = model.new()
  return model.set_sample(st, forest, kind.annotate(forest, { own_pid = 9999 })), forest
end

local function assert_unique(st, label)
  for _, v in ipairs { "all", "project", "orphans", "marked" } do
    local seen = {}
    for _, r in ipairs(view.rows(st, model.visible(st, v), {})) do
      ok(not seen[r.id], ("%s: view %s has row id %s twice"):format(label, v, r.id))
      seen[r.id] = true
    end
  end
end

describe("topology: one row per process", function()
  local init = { pid = 1, ppid = 0, rss = 1, comm = "systemd", args = "/sbin/init" }

  it("nvim -> :terminal shell -> nvim (a nested editor under a shell under an editor)", function()
    local st = state_of {
      init,
      { pid = 100, ppid = 1, rss = 5, tty = 1, args = "nvim", cwd = "/tmp" },
      { pid = 101, ppid = 100, rss = 5, comm = "bash", args = "bash", cwd = "/tmp" },
      { pid = 102, ppid = 101, rss = 5, tty = 2, args = "nvim b.txt", cwd = "/tmp" },
    }
    assert_unique(st, "nvim>bash>nvim")
    local n = 0
    for _ in pairs(st.forest.by_id) do
      n = n + 1
    end
    eq(3, n, "by_id holds each of the three processes once")
    eq(3, st.forest.count, "forest.count counts each of them once")
    ok(st.forest.total == 15, "total memory counts each process once, not twice: " .. tostring(st.forest.total))
  end)

  it("nvim -> lazygit-like job -> nvim (an editor launched by a tool an editor runs)", function()
    local st = state_of {
      init,
      { pid = 100, ppid = 1, rss = 5, tty = 1, args = "nvim", cwd = "/tmp" },
      { pid = 110, ppid = 100, rss = 5, comm = "lazygit", args = "lazygit", cwd = "/tmp" },
      { pid = 111, ppid = 110, rss = 5, tty = 2, args = "nvim COMMIT_EDITMSG", cwd = "/tmp" },
    }
    assert_unique(st, "nvim>job>nvim")
    eq(3, st.forest.count)
  end)

  it("a kill plan over the nested editor names it once", function()
    local st = state_of {
      init,
      { pid = 100, ppid = 1, rss = 5, tty = 1, args = "nvim", cwd = "/tmp" },
      { pid = 101, ppid = 100, rss = 5, comm = "bash", args = "bash", cwd = "/tmp" },
      { pid = 102, ppid = 101, rss = 5, tty = 2, args = "nvim b.txt", cwd = "/tmp" },
    }
    local marked = model.toggle_mark(st, "100")
    local plan = model.plan(marked, "kill_tree")
    local seen = {}
    for _, pid in ipairs(plan.pids) do
      ok(not seen[pid], "pid " .. pid .. " twice in the plan")
      seen[pid] = true
    end
  end)
end)

describe("scope: only the user's own processes are listed (spec: Data and safety)", function()
  it("an nvim of another user is not in the forest, so it can never be marked or signalled", function()
    local forest = fx.forest({
      { pid = 1, ppid = 0, rss = 1, comm = "systemd", args = "/sbin/init", user = "root" },
      {
        pid = 100,
        ppid = 1,
        rss = 5,
        args = "nvim --headless mine.txt",
        cwd = "/tmp",
        user = vim.env.USER or "tester",
      },
      { pid = 200, ppid = 1, rss = 5, args = "nvim --headless theirs.txt", cwd = "/tmp", user = "someoneelse" },
    }, { own_pid = 9999 })
    eq(nil, forest.by_id["200"], "another user's nvim is listed")
  end)
end)
