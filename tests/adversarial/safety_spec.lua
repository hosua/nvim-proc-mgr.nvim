-- Adversarial safety checks against REAL throwaway processes this spec starts itself.
--
--   nvim --headless -u NONE -l tests/run.lua adversarial        (or: tests/adversarial/run.sh)
--
-- Every signal goes through `kill.sender` wrapped so that the pid's /proc cmdline must carry this
-- run's marker (or be a job whose argv carries the numeric marker) at the moment of the kill; a
-- pid that does not is refused and recorded, never signalled. Sweeps that would reach the box's
-- real processes (mark all, mark by, kill-orphans) run with a recorder instead of a kill.
-- Not part of `make test`/`make integration`: it spawns a tmux server and takes ~20 s.
local real = vim.fn.expand "~/.local/share/nvim"
assert(not vim.startswith(vim.fn.stdpath "data", real), "refusing to run against real data")
if vim.fn.isdirectory "/proc/self" == 0 or vim.fn.executable "tmux" == 0 or vim.fn.executable "python3" == 0 then
  return
end

local kill = require "nvim-proc-mgr.kill"
local model = require "nvim-proc-mgr.model"
local session = require "nvim-proc-mgr.session"
local signal = require "nvim-proc-mgr.procs.signal"
local config = require "nvim-proc-mgr.config"

local function wait_for(fn, ms, what)
  ok(vim.wait(ms or 8000, fn, 20), "timed out: " .. (what or "?"))
end
local function alive(pid)
  return vim.uv.kill(pid, 0) == 0
end
local function readfile(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local d = f:read "*a"
  f:close()
  return d
end
local function state_of(pid)
  local t = readfile(("/proc/%d/stat"):format(pid))
  return t and t:match "%) (%a)"
end

local run_id = vim.env.PMADV_RUN or tostring(vim.fn.getpid())
local marker = "pmadv" .. run_id
local sleep_marker = "7" .. run_id .. "7" -- numeric argv of the sleep jobs
local dir = tmpdir()
local tmux_sock = "pmadv-" .. run_id

local function owned(pid)
  local c = readfile(("/proc/%d/cmdline"):format(pid))
  return c ~= nil and (c:find(marker, 1, true) ~= nil or c:find(sleep_marker, 1, true) ~= nil)
end

--- Pids whose command line carries `needle` and whose comm is nvim.
local function nvims_with(needle)
  local out = {}
  for _, p in ipairs(vim.fn.glob("/proc/[0-9]*", false, true)) do
    local pid = tonumber(p:match "%d+$")
    local c = readfile(p .. "/cmdline")
    local comm = readfile(p .. "/comm")
    if pid and c and comm and comm:match "^nvim" and c:find(needle, 1, true) then
      out[#out + 1] = pid
    end
  end
  table.sort(out)
  return out
end

local function sh(script, pidfile)
  vim.system({ "setsid", "-f", "bash", "-c", script }, { stdin = false, stdout = false, stderr = false, detach = true })
  if pidfile then
    wait_for(function()
      local t = readfile(pidfile)
      return t and #t > 0
    end, 8000, "pidfile " .. pidfile)
    return tonumber(vim.trim(readfile(pidfile)))
  end
end

local function nvim_cmd(name, extra)
  return ("nvim --headless --clean -n --cmd 'let g:m=\"%s-%s\"' %s"):format(marker, name, extra or "")
end

-- ---------------------------------------------------------------------------------------------
-- The guard: nothing but our own processes is ever signalled, and everything is recorded.
local log = {} -- { pid, sig, ours }
local real_sender = kill.sender
local function guarded(opts_override)
  return function(targets, sig, opts)
    opts = vim.tbl_extend("force", opts or {}, opts_override or {})
    opts.kill = function(pid, s)
      local ours = owned(pid) and pid ~= vim.fn.getpid()
      log[#log + 1] = { pid = pid, sig = s, ours = ours }
      if not ours then
        return nil, "refused by the test guard", "EPERM"
      end
      return vim.uv.kill(pid, s)
    end
    return signal.send(targets, sig, opts)
  end
end
--- A sender that never signals anything: the recorder for sweeps over the box's real processes.
local function recorder()
  return function(targets, sig, opts)
    opts = vim.tbl_extend("force", opts or {}, {
      kill = function(pid, s)
        log[#log + 1] = { pid = pid, sig = s, ours = owned(pid), recorded_only = true }
        return 0
      end,
    })
    return signal.send(targets, sig, opts)
  end
end

--- Stub of the core's confirm: records the dialog and answers `answer` (nil = leave it open).
local confirms = {}
local answer
package.loaded["opentui.ui"] = {
  confirm = function(spec)
    confirms[#confirms + 1] = spec
    if answer then
      spec.on_choice(answer)
    end
  end,
}

local s = session.new(vim.fn.getcwd())
local function sample()
  wait_for(function()
    return not s.busy
  end, 6000, "sampler busy")
  local done
  session.refresh(s, function()
    done = true
  end)
  wait_for(function()
    return done
  end, 8000, "sample")
end
local function node(pid)
  return s.state.forest and s.state.forest.by_id[tostring(pid)]
end
local function info(pid)
  return s.state.info[tostring(pid)]
end

local function cleanup_all()
  vim.system({ "tmux", "-L", tmux_sock, "kill-server" }):wait()
  -- by marker only: every command line of ours carries it (the shells and python wrappers too)
  for _, p in ipairs(vim.fn.glob("/proc/[0-9]*", false, true)) do
    local pid = tonumber(p:match "%d+$")
    local c = pid and readfile(p .. "/cmdline")
    if c and pid ~= vim.fn.getpid() and (c:find(marker, 1, true) or c:find(sleep_marker, 1, true)) then
      vim.uv.kill(pid, "sigkill")
    end
  end
end

-- ---------------------------------------------------------------------------------------------
-- The shapes. Each one carries the marker in argv.
local P = {}
describe("spawn the shapes", function()
  config.resolve { stale_after = 3600 }
  P.orphan = sh(("echo $$ > %s/orphan.pid; exec %s"):format(dir, nvim_cmd "orphan"), dir .. "/orphan.pid")
  -- a listening instance with an unsaved buffer: the confirm must warn about it
  P.listen = sh(
    ("echo $$ > %s/listen.pid; exec %s"):format(
      dir,
      nvim_cmd("listen", ("--listen %s/listen.sock -c 'enew | call setline(1, \"unsaved\")'"):format(dir))
    ),
    dir .. "/listen.pid"
  )
  -- a tree: nvim with a sleep job under it
  P.tree = sh(
    ("echo $$ > %s/tree.pid; exec %s"):format(
      dir,
      nvim_cmd("tree", ('--cmd \'call jobstart(["sleep", "%s"])\''):format(sleep_marker))
    ),
    dir .. "/tree.pid"
  )
  -- headless and embed under a shell that stays (so init has not adopted them: not orphans)
  P.headless = sh(("%s & echo $! > %s/headless.pid; wait"):format(nvim_cmd "headless", dir), dir .. "/headless.pid")
  P.embed = sh(
    ("sleep %s | nvim --embed --clean -n --cmd 'let g:m=\"%s-embed\"' & echo $! > %s/embed.pid; wait"):format(
      sleep_marker,
      marker,
      dir
    ),
    dir .. "/embed.pid"
  )
  -- a deleted working directory
  P.stale = sh(
    ("d=$(mktemp -d); cd $d; %s & echo $! > %s/stale.pid; cd /; rmdir $d; wait"):format(nvim_cmd "stale", dir),
    dir .. "/stale.pid"
  )
  -- a zombie below an nvim: the nvim is stopped (SIGSTOP) so it cannot reap its job when that exits.
  -- (A zombie nvim whose parent is not an nvim is not listed at all: ps prints its comm as
  -- "nvim <defunct>", so it is never a root.)
  P.zparent = sh(
    ("echo $$ > %s/zparent.pid; exec %s"):format(
      dir,
      nvim_cmd("zparent", ('--cmd \'call jobstart(["bash", "-c", "sleep 2; exit 0 # %s-zchild"])\''):format(marker))
    ),
    dir .. "/zparent.pid"
  )
  wait_for(function()
    for _, p in ipairs(vim.fn.glob("/proc/[0-9]*", false, true)) do
      local c = readfile(p .. "/cmdline")
      local comm = readfile(p .. "/comm")
      if c and comm and comm:match "^bash" and c:find(marker .. "-zchild", 1, true) then
        P.zombie = tonumber(p:match "%d+$")
        return true
      end
    end
  end, 8000, "zchild")
  ok(owned(P.zparent))
  vim.uv.kill(P.zparent, "sigstop")
  -- a real TUI (client + --embed server) on a tmux pty
  vim
    .system({
      "tmux",
      "-L",
      tmux_sock,
      "-f",
      "/dev/null",
      "new-session",
      "-d",
      "-x",
      "100",
      "-y",
      "30",
      ("nvim --clean -n --cmd 'let g:m=\"%s-ui\"'"):format(marker),
    })
    :wait()
  wait_for(function()
    return #nvims_with(marker .. "-ui") >= 2
  end, 8000, "tui + embed")
  for _, pid in ipairs(nvims_with(marker .. "-ui")) do
    local c = readfile(("/proc/%d/cmdline"):format(pid))
    if c:find("--embed", 1, true) then
      P.ui_embed = pid
    else
      P.ui = pid
    end
  end

  it("all started, all ours", function()
    for k, pid in pairs(P) do
      ok(pid and pid > 1, k)
      ok(owned(pid) or k == "zombie", k .. " is not ours")
    end
  end)

  wait_for(function()
    return state_of(P.zombie) == "Z"
  end, 8000, "zombie")
  ok(state_of(P.zparent) == "T", "parent not stopped")
  local missing
  local seen = vim.wait(20000, function()
    sample()
    missing = {}
    for _, k in ipairs { "orphan", "listen", "tree", "headless", "embed", "stale", "zombie", "zparent", "ui", "ui_embed" } do
      if not node(P[k]) then
        missing[#missing + 1] = k
      end
    end
    if node(P.tree) and #node(P.tree).children == 0 then
      missing[#missing + 1] = "tree-child"
    end
    return #missing == 0
  end, 20)
  if not seen then
    cleanup_all()
  end
  ok(seen, "not in the forest: " .. table.concat(missing, ","))
end)

-- ---------------------------------------------------------------------------------------------
describe("kind detection on real processes", function()
  local function kind(k)
    return info(P[k]).kind
  end
  it("orphan: adopted by init, no UI", function()
    eq("orphan", kind "orphan")
    eq("orphan", kind "listen")
  end)
  it("headless: --headless under a live shell is not an orphan", function()
    eq("headless", kind "headless")
  end)
  it("embed: --embed under a live shell, no UI", function()
    eq("embed", kind "embed")
  end)
  it("stale: deleted working directory", function()
    eq("stale", kind "stale")
    ok(info(P.stale).deleted)
    ok((node(P.stale).cwd or ""):find("(deleted)", 1, true))
  end)
  it("ui: the TUI client; its --embed server is embed, not orphan or stale", function()
    eq("ui", kind "ui")
    eq("embed", kind "ui_embed")
    ok(info(P.ui_embed).ui_attached, "the embed under a TUI has the terminal as its UI")
  end)
  it("zombie: kind zombie, state Z", function()
    eq("zombie", kind "zombie")
    eq("Z", node(P.zombie).state)
  end)
  it("this: the editor running this spec", function()
    eq("this", info(vim.fn.getpid()).kind)
    ok(info(vim.fn.getpid()).protected)
  end)
  it("job: the sleep under the tree nvim is a job, not an nvim", function()
    local c = node(P.tree).children[1]
    ok(c, "child")
    eq("job", s.state.info[c.id].kind)
  end)
  it("stale by idleness applies to a UI-less headless/embed only, never to a TUI", function()
    config.resolve { stale_after = 1 }
    sample()
    sample()
    eq("stale", kind "headless")
    eq("stale", kind "embed")
    eq("ui", kind "ui", "an idle TUI must stay ui")
    eq("embed", kind "ui_embed", "the embed of an idle TUI must stay embed")
    config.resolve { stale_after = 3600 }
    sample()
    sample()
    eq("headless", kind "headless")
  end)
end)

-- ---------------------------------------------------------------------------------------------
describe("what can be marked", function()
  it("zombies, this and the whole tree of this editor are not markable; the others are", function()
    local me = vim.fn.getpid()
    eq(false, (model.markable(s.state, tostring(me))))
    eq(false, (model.markable(s.state, tostring(P.zombie))))
    for _, k in ipairs { "orphan", "listen", "tree", "headless", "embed", "stale", "ui", "ui_embed" } do
      eq(true, (model.markable(s.state, tostring(P[k]))), k)
    end
  end)
  it("our own ancestors' tree: every node of the top tree holding this editor is protected", function()
    local top = node(vim.fn.getpid())
    while top.parent do
      top = top.parent
    end
    local n = 0
    local function walk(x)
      n = n + 1
      ok(info(x.pid).protected, tostring(x.pid) .. " in our tree but not protected")
      eq(false, (model.markable(s.state, x.id)))
      for _, c in ipairs(x.children) do
        walk(c)
      end
    end
    walk(top)
    ok(n >= 1)
  end)
  it("mark all, every mark-by, range, and a kill plan never contain this editor, its tree or a zombie", function()
    local me = vim.fn.getpid()
    local bad = { [me] = true, [P.zombie] = true }
    local top = node(me)
    while top.parent do
      top = top.parent
    end
    local function collect(x)
      bad[x.pid] = true
      for _, c in ipairs(x.children) do
        collect(c)
      end
    end
    collect(top)
    local states = { (model.mark_all(s.state, "all")) }
    for _, how in ipairs { "orphans", "stale", "deleted", "project", "older" } do
      states[#states + 1] = (model.mark_by(s.state, how, how == "older" and 0 or nil))
    end
    states[#states + 1] = (model.mark_by(s.state, "filter", function()
      return true
    end))
    local all_rows = model.visible(s.state, "all")
    states[#states + 1] = (model.mark_range(s.state, "all", all_rows[1].node.id, all_rows[#all_rows].node.id))
    for i, st in ipairs(states) do
      for id in pairs(st.marks) do
        ok(not bad[tonumber(id)], ("state %d marked protected pid %s"):format(i, id))
      end
      for _, mode in ipairs { "term", "kill_tree" } do
        local plan = model.plan(st, mode)
        for _, pid in ipairs(plan.pids) do
          ok(not bad[pid], ("state %d %s plan contains protected pid %d"):format(i, mode, pid))
        end
      end
    end
    -- and a direct plan on each protected row, with nothing marked
    for pid in pairs(bad) do
      for _, mode in ipairs { "term", "kill_tree" } do
        local plan = model.plan(s.state, mode, tostring(pid))
        eq({}, plan.pids, "plan on protected row " .. pid)
      end
    end
  end)
  it("`this` stays unmarkable through a hostile mark map (marks injected by hand)", function()
    local forged = vim.deepcopy(s.state)
    forged.marks[tostring(vim.fn.getpid())] = true
    forged.marks[tostring(P.zombie)] = true
    forged.marks[tostring(P.orphan)] = true
    for _, mode in ipairs { "term", "kill_tree" } do
      eq({ P.orphan }, model.plan(forged, mode).pids)
    end
  end)
  it("a kill that is forced to include protected pids is refused at the signal layer", function()
    log = {}
    local me = vim.fn.getpid()
    local plan = { pids = { me, P.zombie }, nodes = {}, skipped = {}, kb = 0 }
    kill.sender = guarded()
    kill.fire(s, plan, "kill_tree")
    kill.sender = real_sender
    for _, l in ipairs(log) do
      ok(l.pid ~= me, "signalled this editor")
    end
    -- the zombie is not protected at the signal layer; the model keeps it out of every plan, and the
    -- test guard refused it (cmdline empty)
    ok(alive(me))
  end)
end)

-- ---------------------------------------------------------------------------------------------
describe("x and X on real processes", function()
  it("the confirm names exactly the pids that are then signalled, and Enter-style default keeps them", function()
    confirms, log = {}, {}
    answer = nil
    local st = model.toggle_mark(s.state, tostring(P.orphan))
    st = model.toggle_mark(st, tostring(P.headless))
    s.state = st
    kill.sender = guarded()
    kill.run(s, "term", nil, nil)
    wait_for(function()
      return #confirms == 1
    end, 8000, "confirm")
    local c = confirms[1]
    eq(true, c.danger)
    local default
    for _, ch in ipairs(c.choices) do
      if ch.default then
        default = ch.key
      end
    end
    eq("n", default, "default answer must be No")
    local text = table.concat(c.lines, "\n")
    ok(text:find(tostring(P.orphan), 1, true) and text:find(tostring(P.headless), 1, true), text)
    for _, k in ipairs { "tree", "embed", "stale", "ui", "ui_embed", "listen" } do
      ok(not text:find(tostring(P[k]), 1, true), "confirm names unmarked " .. k)
    end
    ok(text:find("2 processes", 1, true), text)
    eq({}, log, "nothing signalled before an answer")
    c.on_choice "n"
    eq({}, log, "n signals nothing")
    ok(alive(P.orphan) and alive(P.headless))
    c.on_choice "y"
    wait_for(function()
      return not alive(P.orphan) and not alive(P.headless)
    end, 8000, "term")
    local sent = {}
    for _, l in ipairs(log) do
      sent[#sent + 1] = l.pid
      ok(l.ours)
      eq("sigterm", l.sig)
    end
    table.sort(sent)
    local want = { P.orphan, P.headless }
    table.sort(want)
    eq(want, sent)
    for _, k in ipairs { "tree", "embed", "stale", "ui", "ui_embed", "listen" } do
      ok(alive(P[k]), k .. " died")
    end
    kill.sender = real_sender
  end)

  it("the confirm warns about a modified buffer and lists nothing else", function()
    confirms, log = {}, {}
    sample()
    s.state = model.toggle_mark(model.clear_marks(s.state), tostring(P.listen))
    kill.sender = guarded()
    kill.run(s, "term", nil, nil)
    wait_for(function()
      return #confirms == 1
    end, 12000, "confirm with peek")
    local text = table.concat(confirms[1].lines, "\n")
    ok(text:find("modified buffer", 1, true), text)
    confirms[1].on_choice "n"
    eq({}, log)
    ok(alive(P.listen))
    kill.sender = real_sender
  end)

  it("X kills the whole tree (job first) and nothing else", function()
    confirms, log = {}, {}
    sample()
    local job = node(P.tree).children[1].pid
    ok(alive(job) and owned(job))
    s.state = model.toggle_mark(model.clear_marks(s.state), tostring(P.tree))
    kill.sender = guarded()
    answer = "y"
    kill.run(s, "kill_tree", nil, nil)
    wait_for(function()
      return not alive(P.tree) and not alive(job)
    end, 8000, "tree dead")
    for _, l in ipairs(log) do
      ok(l.ours)
      eq("sigkill", l.sig)
    end
    eq(2, #log)
    eq(job, log[1].pid, "children before parents")
    for _, k in ipairs { "embed", "stale", "ui", "ui_embed", "listen" } do
      ok(alive(P[k]), k .. " died")
    end
    answer = nil
    kill.sender = real_sender
  end)

  it("a zombie is never signalled, even with the mark injected and X on its row", function()
    confirms, log = {}, {}
    sample()
    kill.sender = guarded()
    kill.run(s, "kill_tree", tostring(P.zombie), nil)
    vim.wait(300)
    eq(0, #confirms, "no confirm for a zombie")
    local forged = vim.deepcopy(s.state)
    forged.marks[tostring(P.zombie)] = true
    s.state = forged
    kill.run(s, "kill_tree", nil, nil)
    vim.wait(300)
    eq(0, #confirms)
    eq({}, log)
    eq("Z", state_of(P.zombie))
    kill.sender = real_sender
  end)

  it("X on the parent of a zombie leaves the zombie out, says so, and signals only the parent", function()
    confirms, log = {}, {}
    sample()
    s.state = model.toggle_mark(model.clear_marks(s.state), tostring(P.zparent))
    local plan = model.plan(s.state, "kill_tree")
    eq({ P.zparent }, plan.pids)
    eq(P.zombie, plan.skipped[1].pid)
    kill.sender = guarded()
    answer = nil
    kill.run(s, "kill_tree", nil, nil)
    wait_for(function()
      return #confirms == 1
    end, 8000, "confirm")
    local text = table.concat(confirms[1].lines, "\n")
    ok(text:find("left out " .. P.zombie, 1, true), text)
    confirms[1].on_choice "y"
    wait_for(function()
      return not alive(P.zparent)
    end, 8000, "stopped parent killed by SIGKILL")
    for _, l in ipairs(log) do
      ok(l.pid ~= P.zombie, "signalled the zombie")
    end
    kill.sender = real_sender
  end)

  it("x on a row that is not a process (heading) or with an empty plan asks nothing", function()
    confirms, log = {}, {}
    s.state = model.clear_marks(s.state)
    kill.run(s, "term", "no-such-row", nil)
    vim.wait(200)
    eq(0, #confirms)
    eq({}, log)
  end)
end)

-- ---------------------------------------------------------------------------------------------
describe("pid reuse", function()
  it("fire skips a pid whose /proc start time differs from the sampled one", function()
    sample()
    log = {}
    local n = node(P.embed)
    local real_start = n.start
    n.start = real_start + 7 -- as if the sample had been taken from a different process under that pid
    s.state = model.toggle_mark(model.clear_marks(s.state), tostring(P.embed))
    local plan = model.plan(s.state, "kill_tree")
    kill.sender = guarded()
    kill.fire(s, plan, "kill_tree")
    kill.sender = real_sender
    eq({}, log, "must not signal")
    ok(alive(P.embed))
    n.start = real_start
  end)

  it("a mark made on one process does not carry over to another one that got the pid", function()
    -- Mark pid P of process A; the next sample has pid P with another start time (reuse).
    sample()
    local st = model.toggle_mark(model.clear_marks(s.state), tostring(P.embed))
    local forest = vim.deepcopy(s.state.forest)
    -- tree nodes are cyclic (parent/children); rebuild instead of deepcopy
    local fx = require "fixture_proc_root"
    local f1 = fx.forest {
      { pid = 1, ppid = 0, rss = 1, comm = "systemd", args = "init" },
      { pid = 900, ppid = 1, rss = 5, args = "nvim --headless a", cwd = "/tmp", start = 5000 },
    }
    local f2 = fx.forest {
      { pid = 1, ppid = 0, rss = 1, comm = "systemd", args = "init" },
      { pid = 900, ppid = 1, rss = 5, args = "nvim --headless b", cwd = "/tmp", start = 9999 },
    }
    local state = model.new()
    state = model.set_sample(state, f1, require("nvim-proc-mgr.procs.kind").annotate(f1, { own_pid = 1 }))
    state = model.toggle_mark(state, "900")
    eq(true, state.marks["900"])
    state = model.set_sample(state, f2, require("nvim-proc-mgr.procs.kind").annotate(f2, { own_pid = 1 }))
    eq(nil, state.marks["900"], "the mark of the old process 900 survived onto the new process 900")
    local _ = st, forest
  end)

  it("SIGTERM stamps (the 'term ✗' state) do not carry over to a reused pid either", function()
    local fx = require "fixture_proc_root"
    local kind = require "nvim-proc-mgr.procs.kind"
    local f1 = fx.forest {
      { pid = 1, ppid = 0, rss = 1, comm = "systemd", args = "init" },
      { pid = 900, ppid = 1, rss = 5, args = "nvim --headless a", cwd = "/tmp", start = 5000 },
    }
    local f2 = fx.forest {
      { pid = 1, ppid = 0, rss = 1, comm = "systemd", args = "init" },
      { pid = 900, ppid = 1, rss = 5, args = "nvim --headless b", cwd = "/tmp", start = 9999 },
    }
    local state = model.new()
    state = model.set_sample(state, f1, kind.annotate(f1, { own_pid = 1 }))
    state = model.stamp_term(state, { 900 }, 1000)
    state = model.set_sample(state, f2, kind.annotate(f2, { own_pid = 1 }))
    eq(false, model.lingering(state, "900", 100000, 3000), "a new process is shown as ignoring SIGTERM")
  end)
end)

-- ---------------------------------------------------------------------------------------------
describe("kill-orphans", function()
  it("the plan holds true orphans only; none of the non-orphan shapes; and n signals nothing", function()
    sample()
    confirms, log = {}, {}
    answer = nil
    -- recorder, not a kill: the box has real orphans of its own
    kill.sender = recorder()
    local done
    local real_kill_run = kill.run
    local plan_seen
    kill.run = function(sess, mode, cursor, hold)
      plan_seen = model.plan(sess.state, mode, cursor)
      return real_kill_run(sess, mode, cursor, hold)
    end
    require("nvim-proc-mgr").kill_orphans()
    wait_for(function()
      return #confirms == 1
    end, 20000, "kill-orphans confirm")
    kill.run = real_kill_run
    eq(true, confirms[1].danger)
    for _, k in ipairs { "headless", "embed", "ui", "ui_embed", "tree" } do
      ok(not vim.tbl_contains(plan_seen.pids, P[k]), k .. " is not an orphan but is in the plan")
    end
    ok(not vim.tbl_contains(plan_seen.pids, vim.fn.getpid()))
    ok(not vim.tbl_contains(plan_seen.pids, P.zombie))
    -- the dead ones (killed above) are gone; the live orphan shapes: listen, stale (deleted cwd => stale kind, not orphan)
    ok(vim.tbl_contains(plan_seen.pids, P.listen), "listen orphan missing")
    -- each pid in the plan is classified orphan by the model that made the plan
    local fresh = session.new(vim.fn.getcwd())
    local got
    session.refresh(fresh, function()
      got = true
    end)
    wait_for(function()
      return got
    end)
    for _, pid in ipairs(plan_seen.pids) do
      local i = fresh.state.info[tostring(pid)]
      if i then -- a pid can have exited since
        ok(i.orphan and not i.protected and i.kind ~= "zombie", ("pid %d is not a true orphan"):format(pid))
      end
    end
    confirms[1].on_choice "n"
    eq({}, log, "n signalled something")
    done = true
    kill.sender = real_sender
    ok(done)
  end)
end)

-- ---------------------------------------------------------------------------------------------
describe("cleanup", function()
  it("everything of ours can be removed by marker, nothing else was touched", function()
    for _, l in ipairs(log) do
      ok(l.ours or l.recorded_only, "the guard refused a signal to " .. l.pid)
    end
    cleanup_all()
    wait_for(function()
      return #nvims_with(marker) == 0
    end, 8000, "leftovers")
  end)
end)
