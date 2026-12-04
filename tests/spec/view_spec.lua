local fx = require "fixture_proc_root"
local kind = require "nvim-proc-mgr.procs.kind"
local model = require "nvim-proc-mgr.model"
local view = require "nvim-proc-mgr.view"

local CTX = { own_pid = 301, stale_after = 6 * 3600, gui = {} }
local function state_of()
  local forest = fx.forest(nil, { own_pid = 301 })
  return model.set_sample(model.new { project = "/tmp" }, forest, kind.annotate(forest, CTX))
end

describe("view.age", function()
  it("keeps the largest unit and the next one down only while it helps", function()
    eq("5s", view.age(5))
    eq("45m", view.age(2700))
    eq("6h", view.age(6 * 3600 + 100))
    eq("2d 13h", view.age(2 * 86400 + 13 * 3600 + 5))
    eq("2d", view.age(2 * 86400))
    eq("12d", view.age(12 * 86400 + 5 * 3600))
    eq("?", view.age(nil))
  end)
  it("parses what the user types for 'older than'", function()
    eq(172800, view.parse_age "2d")
    eq(21600, view.parse_age "6h")
    eq(5400, view.parse_age "90m")
    eq(7200, view.parse_age "2")
    eq(nil, view.parse_age "soon")
    eq(nil, view.parse_age "")
  end)
end)

describe("view.display_path", function()
  it("shortens $HOME and cuts at the front", function()
    eq("~/dev/x", view.display_path("/home/u/dev/x", "/home/u", 40))
    eq("…submodules/opentui.nvim", view.display_path("/home/u/dev/hosua/nvim/submodules/opentui.nvim", "/home/u", 24))
  end)
  it("keeps (deleted) whole", function()
    local p = view.display_path("/tmp/tmp.t9gt7veAnE/proj (deleted)", nil, 24)
    ok(p:sub(-10) == " (deleted)", p)
    eq("", view.display_path(nil, nil, 10))
  end)
end)

describe("view.rows", function()
  local s = state_of()
  local rows = view.rows(s, model.visible(s, "all"), { home = "/home/u", now_ms = 0 })
  local by = {}
  for _, r in ipairs(rows) do
    by[r.id] = r
  end
  it("one row per visible process with every column as a cell", function()
    eq(6, #rows)
    for _, col in ipairs(view.columns "pss") do
      ok(by["400"].cells[col.id] ~= nil, col.id)
    end
  end)
  it("colours by meaning: this ok, orphan warn, stale danger, zombie desc", function()
    eq("ok", by["301"].hl)
    eq("warn", by["400"].hl)
    eq("danger", by["500"].hl)
    eq("desc", by["600"].hl)
    eq(nil, by["200"].hl)
  end)
  it("shows the kind, the pid, the age and the memory", function()
    eq("orphan", by["400"].cells.kind)
    eq("400", by["400"].cells.pid)
    eq("1h", by["400"].cells.age)
    eq("68M", by["400"].cells.tree)
  end)
  it("a fold chevron and a mark glyph share the first cell", function()
    eq(" ▾", by["300"].cells.mark)
    eq("  ", by["400"].cells.mark)
    local marked = model.toggle_mark(s, "400")
    eq("● ", view.rows(marked, model.visible(marked, "all"), {})[1].cells.mark)
  end)
  it("indents a child and puts the working directory after the command", function()
    ok(by["301"].cells.command:find "^  nvim %-%-embed  /tmp", by["301"].cells.command)
    ok(by["500"].cells.command:find("(deleted)", 1, true))
  end)
  it("sort values are numbers where the column is numeric", function()
    eq(400, by["400"].sort.pid)
    eq("number", type(by["400"].sort.tree))
    eq(3600, by["400"].sort.age)
  end)
  it("a process that ignored SIGTERM for longer than the grace time turns warn", function()
    local s2 = model.stamp_term(s, { 200 }, 1000)
    local r = view.rows(s2, model.visible(s2, "all"), { now_ms = 5000, grace_ms = 3000 })
    local row
    for _, x in ipairs(r) do
      row = x.id == "200" and x or row
    end
    eq("warn", row.hl)
    eq("term ✗", row.cells.kind)
  end)
  it("the columns call memory PSS or RSS", function()
    eq("PSS", view.columns("pss")[4].title)
    eq("RSS", view.columns("rss")[4].title)
  end)
end)

describe("view.title", function()
  it("says what is on the box, and what is marked and paused", function()
    eq("nvim processes · 164 procs · 13M", view.title { procs = 164, kb = 13000, marked = 0, marked_kb = 0 })
    eq(
      "nvim processes · 3 procs · 1.0M · 1 marked · 500K · paused",
      view.title({ procs = 3, kb = 1024, marked = 1, marked_kb = 500 }, true)
    )
  end)
end)

describe("view.kill_lines", function()
  local s = state_of()
  it("names the processes, the memory and the consequence", function()
    local plan = model.plan(s, "term", "400")
    local lines = view.kill_lines(plan, "term", { home = "/home/u", info = s.info })
    ok(lines[1]:find("400", 1, true) and lines[1]:find("nvim --embed t.sh", 1, true), lines[1])
    ok(table.concat(lines, "\n"):find("1 process, about 68M freed", 1, true))
    ok(table.concat(lines, "\n"):find("exits cleanly", 1, true))
  end)
  it("warns per process about modified buffers and attached UIs", function()
    local plan = model.plan(model.toggle_mark(model.toggle_mark(s, "400"), "200"), "kill_tree")
    local text = table.concat(
      view.kill_lines(plan, "kill_tree", { peeks = { [400] = { modified = 2, uis = 0 } }, info = s.info }),
      "\n"
    )
    ok(text:find("! 400: 2 modified buffers will be lost", 1, true), text)
    ok(text:find("! 200: a UI is attached", 1, true), text)
    ok(text:find("SIGKILL: unsaved buffers", 1, true))
  end)
  it("says what it left out and why", function()
    local plan = model.plan(s, "kill_tree", "300")
    local text = table.concat(view.kill_lines(plan, "kill_tree", {}), "\n")
    ok(text:find("left out 300", 1, true), text)
  end)
  it("lists at most eight and counts the rest", function()
    local plan = { nodes = {}, pids = {}, kb = 0, skipped = {} }
    for i = 1, 11 do
      plan.nodes[i] =
        { pid = i, id = tostring(i), proc = { args = "nvim" }, tree = 1, own = 1, descendants = 0, depth = 0 }
      plan.pids[i] = i
    end
    local lines = view.kill_lines(plan, "term", {})
    eq("… and 3 more", lines[9])
  end)
end)
