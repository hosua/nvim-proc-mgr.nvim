-- The window and the kill flow against the core's fake host and a fixture /proc. Nothing here
-- signals a real process: the sender is a recorder, and every pid in the fixture is made up
-- except our own, which the model must protect.
local real = vim.fn.expand "~/.local/share/nvim"
assert(not vim.startswith(vim.fn.stdpath "data", real), "refusing to run against real data")

local rig = require "ui_rig"
if rig.skip then
  return
end
local fx = require "fixture_proc_root"
local kill = require "nvim-proc-mgr.kill"
local session = require "nvim-proc-mgr.session"
local ui = require "nvim-proc-mgr.ui"

local function wait_for(fn, ms)
  ok(vim.wait(ms or 3000, fn, 10), "timed out")
end

--- The scenarios, with this very nvim as the --embed child of the TUI client 300.
local function procs()
  local list = fx.scenarios()
  list[#list + 1] = { pid = vim.fn.getpid(), ppid = 300, rss = 40000, args = "nvim --embed", cwd = "/tmp" }
  table.remove(list, 5) -- the fixture's own 301: our real pid takes its place under 300
  return list
end

local sent
local real_sender, real_collector = kill.sender, session.collector
kill.sender = function(targets, sig, opts)
  sent[#sent + 1] =
    { sig = sig, pids = vim.tbl_map(function(t)
      return t.pid
    end, targets), protect = opts.protect }
  return { sent = vim.tbl_map(function(t)
    return t.pid
  end, targets), gone = {}, failed = {} }
end
session.collector = function(opts, cb)
  cb(fx.collect(procs(), { memory = opts.memory }))
end

--- The rows of a patch with the children of a tree table listed after their parent.
local function flat(rows)
  local out = {}
  local function walk(list)
    for _, r in ipairs(list or {}) do
      out[#out + 1] = r
      walk(r.children)
    end
  end
  walk(rows)
  return out
end

describe("window over a fixture", function()

  sent = {}
  local rec = rig.rig()
  require("nvim-proc-mgr").setup { refresh_ms = 0, term_grace_ms = 100 }
  local h = ui.open "all"
  local id = rig.hello(rec)
  local w = ui._window()

  --- ␣ on a row: the core reports its list of marks (`on_marks`), else our own key fires.
  local function press_mark(row)
    if ui.feat "on_marks" then
      local marked = vim.tbl_map(tostring, vim.tbl_keys(ui._window().s.state.marks))
      marked[#marked + 1] = row
      return rig.event(rec, id, { action = "marks", row = row, tab = "all", marked = marked })
    end
    return rig.event(rec, id, { action = "mark", row = row, tab = "all" })
  end

  it("opens one tabs window with the four views", function()
    ok(h and h:is_open())
    local spec = rig.mounted(rec)
    eq("tabs", spec.kind)
    eq(
      { "all", "project", "orphans", "marked" },
      vim.tbl_map(function(t)
        return t.id
      end, spec.tabs)
    )
  end)

  it("sends every view its rows and a title with the counts", function()
    wait_for(function()
      return rig.op(rec, "tabs.all.rows") ~= nil
    end)
    local by = {}
    for _, r in ipairs(flat(rig.op(rec, "tabs.all.rows"))) do
      by[r.id] = r
    end
    ok(by["400"] and by["500"] and by["200"], "rows")
    eq("orphan", by["400"].cells.kind)
    eq("danger", by["500"].cell_hl and by["500"].cell_hl.kind or by["500"].hl)
    eq("this", by[tostring(vim.fn.getpid())].cells.kind)
    eq(
      { "400", "500" },
      vim.tbl_map(function(r)
        return r.id
      end, rig.op(rec, "tabs.orphans.rows"))
    )
    eq({}, rig.op(rec, "tabs.marked.rows"))
    ok(rig.op(rec, "title"):find("nvim processes · ", 1, true))
    rig.valid(rec)
  end)

  it("␣ marks a row, moves down, and the Marked view and title follow", function()
    press_mark("400")
    eq(
      { "400" },
      vim.tbl_map(function(r)
        return r.id
      end, rig.op(rec, "tabs.marked.rows"))
    )
    ok(rig.op(rec, "title"):find("1 marked", 1, true), rig.op(rec, "title"))
    ok(ui.feat "on_marks" or rig.op(rec, "tabs.all.cursor") ~= nil, "cursor moved on")
  end)

  it("the editor we are in cannot be marked", function()
    local me = tostring(vim.fn.getpid())
    press_mark(me)
    eq(nil, w.s.state.marks[me])
  end)

  it("x asks first, lists the marked process, and No keeps it", function()
    local before = rec.launched
    rig.event(rec, id, { action = "term", row = "200", tab = "all" })
    wait_for(function()
      return rec.launched > before
    end)
    ok(rec.opts.title:find("SIGTERM", 1, true), rec.opts.title)
    rig.hello(rec)
    local text = table.concat(rig.mounted(rec).lines, "\n")
    ok(text:find("400", 1, true) and not text:find("200  ", 1, true), text) -- the mark wins over the cursor row
    ok(text:find("1 process, about 68M freed", 1, true), text)
    eq(
      "n",
      vim.tbl_filter(function(c)
        return c.default
      end, rig.mounted(rec).choices)[1].key
    )
    rig.answer(rec, "n")
    eq({}, sent)
  end)

  it("y after a SIGTERM confirm signals exactly the marked process", function()
    local before = rec.launched
    rig.event(rec, id, { action = "term", row = "200", tab = "all" })
    wait_for(function()
      return rec.launched > before
    end)
    ok(rec.opts.title:find("SIGTERM", 1, true), rec.opts.title)
    rig.hello(rec)
    rig.answer(rec, "y")
    eq(1, #sent)
    eq("sigterm", sent[1].sig)
    eq({ 400 }, sent[1].pids)
    eq(true, sent[1].protect[vim.fn.getpid()])
    eq(true, sent[1].protect[300])
  end)

  it("X on a stale row asks for SIGKILL and names the tree", function()
    sent = {}
    rig.event(rec, id, { action = "clear", row = "500", tab = "all" })
    eq({}, w.s.state.marks)
    local before = rec.launched
    rig.event(rec, id, { action = "kill_tree", row = "500", tab = "all" })
    wait_for(function()
      return rec.launched > before
    end)
    ok(rec.opts.title:find("SIGKILL", 1, true), rec.opts.title)
    rig.hello(rec)
    ok(table.concat(rig.mounted(rec).lines, "\n"):find("SIGKILL: unsaved buffers", 1, true))
    rig.answer(rec, "y")
    eq({ 500 }, sent[1].pids)
    eq("sigkill", sent[1].sig)
  end)

  it("x on the editor we are in signals nothing and says why, with no confirm", function()
    sent = {}
    local before = rec.launched
    rig.event(rec, id, { action = "kill_tree", row = tostring(vim.fn.getpid()), tab = "all" })
    vim.wait(100)
    eq({}, sent)
    eq(before, rec.launched)
  end)

  it("a parent is sent open once; later samples leave the user's fold to the core", function()
    local function row300()
      for _, r in ipairs(rig.op(rec, "tabs.all.rows")) do
        if r.id == "300" then
          return r
        end
      end
    end
    if not ui.feat "table_tree" then
      return
    end
    ok(#row300().children > 0, "children are nested under 300")
    session.refresh(w.s)
    vim.wait(100)
    eq(nil, row300().expanded, "a later sample does not reopen a fold")
  end)

  it("? opens a closable list of every key", function()
    local before = rec.launched
    rig.event(rec, id, { action = "help", row = "400", tab = "all" })
    wait_for(function()
      return rec.launched > before
    end)
    rig.hello(rec)
    local spec = rig.mounted(rec)
    eq("list", spec.kind or "list")
    ok(#spec.sections[1].rows >= #ui.keys(), "a row per key")
    eq("close", spec.esc)
  end)

  it("P pauses and says so in the title", function()
    rig.event(rec, id, { action = "pause", row = "400", tab = "all" })
    ok(rig.op(rec, "title"):find("paused", 1, true))
    rig.event(rec, id, { action = "pause", row = "400", tab = "all" })
    ok(not rig.op(rec, "title"):find("paused", 1, true))
  end)

  it("a close from the TUI stops the sampler and forgets the window", function()
    ui.close()
    wait_for(function()
      return ui._window() == nil
    end)
    eq(false, w.s.alive)
  end)

  rec.done()
  kill.sender, session.collector = real_sender, real_collector
end)
