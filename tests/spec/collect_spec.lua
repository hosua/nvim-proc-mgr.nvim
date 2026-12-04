local collect = require "nvim-proc-mgr.procs.collect"
local fx = require "fixture_proc_root"
local tree = require "nvim-proc-mgr.procs.tree"

--- Run the collector over a fixture /proc and wait for its callback.
local function sample(procs, extra)
  local dir = tmpdir()
  local root, ps = fx.build(dir, procs)
  local got, err
  collect.run(
    vim.tbl_extend("force", { proc_root = root, ps_argv = { "cat", ps }, memory = "pss" }, extra or {}),
    function(s, e)
      got, err = s, e
    end
  )
  ok(
    vim.wait(5000, function()
      return got ~= nil or err ~= nil
    end, 10),
    "collector timed out"
  )
  return got, err
end

describe("collect over a fixture /proc", function()
  local s = sample(fx.scenarios())
  local forest = tree.build(s, { memory = "pss" })

  it("reads PSS from smaps_rollup and keeps RSS from ps", function()
    eq(40000, s.pss[301])
    eq(90000, forest.by_id["301"].proc.rss)
    eq(40000, forest.by_id["301"].own)
  end)
  it("reads the controlling terminal and the state from stat", function()
    eq(34816, s.stat[200].tty)
    eq(0, s.stat[301].tty)
    eq("Z", s.stat[600].state)
  end)
  it("keeps the (deleted) mark readlink puts on a removed cwd", function()
    eq("/tmp/gone/proj (deleted)", s.cwd[500])
    eq("/tmp", s.cwd[200])
  end)
  it("a zombie has no cwd and falls back to its ps memory", function()
    eq(nil, s.cwd[600])
    eq(0, forest.by_id["600"].own)
  end)
  it("builds the embed pair as parent and child", function()
    eq("300", forest.by_id["301"].parent.id)
    eq(100, forest.by_id["300"].parent_proc.pid)
  end)
  it("a pid in ps with no /proc entry (it exited in between) still gets a row", function()
    local procs = fx.scenarios()
    procs[3].gone = true
    local s2 = sample(procs)
    eq(nil, s2.stat[200])
    eq(3000, tree.build(s2, { memory = "pss" }).by_id["200"].own)
  end)
  it("reports a failing ps as an error, not a sample", function()
    local _, err = sample(fx.scenarios(), { ps_argv = { "false" } })
    ok(err and err:find("ps failed", 1, true), tostring(err))
  end)
end)
