-- The kill flow against real processes this test starts: throwaway `nvim --headless` instances and
-- a job under one of them. It only ever signals pids that are its own descendants (checked before
-- every signal), and it asserts the editor running the test is never in a plan.
local real = vim.fn.expand "~/.local/share/nvim"
assert(not vim.startswith(vim.fn.stdpath "data", real), "refusing to run against real data")

if vim.fn.isdirectory "/proc/self" == 0 then
  return
end

local kill = require "nvim-proc-mgr.kill"
local model = require "nvim-proc-mgr.model"
local session = require "nvim-proc-mgr.session"

local function wait_for(fn, ms)
  ok(vim.wait(ms or 6000, fn, 20), "timed out")
end
local function alive(pid)
  return vim.uv.kill(pid, 0) == 0
end

local marker = ("pmkill%d"):format(vim.fn.getpid())
local sleep_marker = "7" .. marker:gsub("%D", "")
local dir = tmpdir()

--- Start a throwaway nvim OUTSIDE this editor's process tree (setsid, so init adopts it): a child
--- of ours would be protected, as it should be. Its pid comes from a file written before `exec`.
local function start(name, extra)
  local pidfile = dir .. "/" .. name .. ".pid"
  local nvim = { "nvim", "--headless", "--clean", "-n", "--cmd", ("let g:marker = '%s'"):format(marker) }
  vim.list_extend(nvim, extra or {})
  local quoted = vim.tbl_map(vim.fn.shellescape, nvim)
  vim.system(
    { "setsid", "-f", "sh", "-c", ("echo $$ > %s; exec %s"):format(pidfile, table.concat(quoted, " ")) },
    { stdin = false, stdout = false, stderr = false, detach = true }
  )
  wait_for(function()
    return vim.uv.fs_stat(pidfile) ~= nil and #vim.fn.readfile(pidfile) > 0
  end)
  return tonumber(vim.fn.readfile(pidfile)[1])
end

--- Whether a pid is one of ours: its command line carries the marker.
local function cmdline_has(pid, text)
  local f = io.open(("/proc/%d/cmdline"):format(pid))
  if not f then
    return false
  end
  local data = f:read "*a"
  f:close()
  return data:find(text, 1, true) ~= nil
end

describe("kill flow over real processes", function()
  -- A: a plain throwaway nvim. B: one with a job (sleep) below it.
  local a = start "a"
  local b = start("b", { "--cmd", ("call jobstart(['sleep', '%s'])"):format(sleep_marker) })
  local me = vim.fn.getpid()

  local s = session.new(vim.fn.getcwd())
  local function sample()
    -- a refresh while one is in flight is dropped (its callback never runs): wait for a free slot
    ok(
      vim.wait(6000, function()
        return not s.busy
      end, 10),
      "sampler stuck"
    )
    local done
    session.refresh(s, function()
      done = true
    end)
    wait_for(function()
      return done
    end)
  end
  local function child_of_b()
    local node = s.state.forest and s.state.forest.by_id[tostring(b)]
    return node and node.children[1] and node.children[1].pid
  end
  wait_for(function()
    sample()
    return s.state.forest and s.state.forest.by_id[tostring(a)] and child_of_b()
  end)

  --- Every pid in a plan must carry this test's marker, or the test refuses to send.
  local function guarded_send(real)
    return function(targets, sig, opts)
      for _, t in ipairs(targets) do
        assert(
          t.pid ~= me and (cmdline_has(t.pid, marker) or cmdline_has(t.pid, sleep_marker)),
          "refusing to signal " .. t.pid .. ": not started by this test"
        )
      end
      return real(targets, sig, opts)
    end
  end
  local real_sender = kill.sender
  kill.sender = guarded_send(kill.sender)

  it("the instance running the test is a `this` row and never in a plan", function()
    local info = s.state.info[tostring(me)]
    eq("this", info.kind)
    eq(true, info.protected)
    local marked = model.mark_all(s.state, "all")
    local plan = model.plan(marked, "kill_tree")
    ok(not vim.tbl_contains(plan.pids, me), "own pid in the plan")
    local own = model.plan(s.state, "kill_tree", tostring(me))
    eq({}, own.pids)
  end)

  it("our throwaway nvims show up as orphans: init adopted them and no UI is attached", function()
    eq("orphan", s.state.info[tostring(a)].kind)
    eq(false, s.state.info[tostring(a)].protected)
  end)

  it("x (SIGTERM) on a marked nvim ends it, and nothing else", function()
    local marked = model.toggle_mark(s.state, tostring(a))
    local plan = model.plan(marked, "term")
    eq({ a }, plan.pids)
    s.state = marked
    kill.fire(s, plan, "term")
    wait_for(function()
      return not alive(a)
    end)
    ok(alive(b), "the other nvim is untouched")
    ok(alive(me))
  end)

  it("X kills the whole tree, children first", function()
    local c = child_of_b()
    ok(c and alive(c))
    local plan = model.plan(model.toggle_mark(model.clear_marks(s.state), tostring(b)), "kill_tree")
    eq({ c, b }, plan.pids)
    s.state = model.toggle_mark(model.clear_marks(s.state), tostring(b))
    kill.fire(s, plan, "kill_tree")
    wait_for(function()
      return not alive(b) and not alive(c)
    end)
    ok(alive(me))
  end)

  it("the next sample no longer has them, and their marks are gone", function()
    wait_for(function()
      sample()
      return s.state.forest and s.state.forest.by_id[tostring(a)] == nil and s.state.forest.by_id[tostring(b)] == nil
    end)
    eq({}, s.state.marks)
  end)

  it("a recycled pid is not signalled: the start time no longer matches", function()
    local pid = start "c"
    wait_for(function()
      sample()
      return s.state.forest and s.state.forest.by_id[tostring(pid)]
    end)
    local n = s.state.forest.by_id[tostring(pid)]
    local res = require("nvim-proc-mgr.procs.signal").send({ { pid = pid, start = n.start + 1 } }, "sigterm")
    eq({}, res.sent)
    eq(pid, res.failed[1].pid)
    ok(alive(pid), "still running")
    vim.uv.kill(pid, "sigkill") -- ours: it carries the marker
  end)

  -- Whatever is left of ours goes, by marker only.
  for _, name in ipairs { "a", "b", "c" } do
    local f = dir .. "/" .. name .. ".pid"
    local pid = vim.uv.fs_stat(f) and tonumber(vim.fn.readfile(f)[1])
    if pid and cmdline_has(pid, marker) then
      vim.uv.kill(pid, "sigkill")
    end
  end
  kill.sender = real_sender
end)
