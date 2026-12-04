local fx = require "fixture_proc_root"
local kind = require "nvim-proc-mgr.procs.kind"

local CTX = { own_pid = 301, stale_after = 6 * 3600, gui = { "neovide" } }

--- Classify fixture processes: forest and kinds by pid.
local function kinds(procs, ctx)
  local forest = fx.forest(procs, { own_pid = (ctx or CTX).own_pid })
  local info = kind.annotate(forest, ctx or CTX)
  return info, forest
end

describe("procs.kind.classify on the fixture /proc", function()
  local info = kinds(fx.scenarios())
  it("a TUI nvim with a terminal is ui", function()
    eq("ui", info["200"].kind)
    eq(true, info["200"].ui_attached)
  end)
  it("our own pid and the TUI client above it are this, and protected", function()
    eq("this", info["301"].kind)
    eq("this", info["300"].kind)
    eq(true, info["301"].protected)
    eq(true, info["300"].protected)
  end)
  it("something unrelated is not protected", function()
    eq(false, info["200"].protected)
  end)
  it("an --embed server whose parent is init, with no terminal, is an orphan", function()
    eq("orphan", info["400"].kind)
    eq(true, info["400"].orphan)
  end)
  it("a deleted cwd is stale, whatever else it is", function()
    eq("stale", info["500"].kind)
    eq(true, info["500"].deleted)
  end)
  it("a zombie is a zombie", function()
    eq("zombie", info["600"].kind)
  end)
end)

describe("procs.kind.classify rules", function()
  local function one(over, ctx)
    local procs = {
      { pid = 1, ppid = 0, rss = 1, comm = "systemd", args = "/sbin/init" },
      { pid = 50, ppid = 1, rss = 1, comm = "tmux: server", args = "tmux" },
      vim.tbl_extend("force", { pid = 90, ppid = 50, rss = 5000, args = "nvim", cwd = "/tmp", elapsed = 10 }, over),
    }
    local info = kinds(procs, ctx or { own_pid = 1234, stale_after = 100, gui = { "neovide" } })
    return info["90"]
  end

  it("--headless and -l are headless, with or without a terminal", function()
    eq("headless", one({ args = "nvim --headless -c q" }).kind)
    eq("headless", one({ args = "nvim -l script.lua", tty = 5 }).kind)
  end)
  it("--embed under a TUI client is embed, with a UI attached", function()
    local procs = {
      { pid = 1, ppid = 0, rss = 1, comm = "systemd", args = "/sbin/init" },
      { pid = 80, ppid = 1, rss = 1, args = "nvim", tty = 9, cwd = "/tmp" },
      { pid = 81, ppid = 80, rss = 1, args = "nvim --embed", cwd = "/tmp" },
    }
    local info = kinds(procs, { own_pid = 1234, stale_after = 1e9, gui = {} })
    eq("embed", info["81"].kind)
    eq(true, info["81"].ui_attached)
  end)
  it("--embed under a GUI is ui", function()
    local procs = {
      { pid = 1, ppid = 0, rss = 1, comm = "systemd", args = "/sbin/init" },
      { pid = 70, ppid = 1, rss = 1, comm = "neovide", args = "neovide" },
      { pid = 71, ppid = 70, rss = 1, args = "nvim --embed", cwd = "/tmp" },
    }
    local info = kinds(procs, { own_pid = 1234, stale_after = 1e9, gui = { "neovide" } })
    eq("ui", info["71"].kind)
  end)
  it("idle for longer than stale_after, no terminal: stale", function()
    eq("stale", one({ args = "nvim --headless", elapsed = 200, cputime = 0 }).kind)
    eq("headless", one({ args = "nvim --headless", elapsed = 50, cputime = 0 }).kind)
  end)
  it("a busy process is not idle, however old", function()
    local i = one { args = "nvim --headless", elapsed = 1000, cputime = 500 }
    eq("headless", i.kind)
    eq(false, i.idle)
  end)
  it("a TUI nvim idle in tmux for days is never stale on idleness alone", function()
    eq("ui", one({ args = "nvim", tty = 9, elapsed = 999999, cputime = 0 }).kind)
  end)
  it("a TUI whose directory was deleted is stale", function()
    eq("stale", one({ args = "nvim", tty = 9, cwd = "/tmp/x (deleted)" }).kind)
  end)
  it("a parent that is a systemd user manager counts as init", function()
    local procs = {
      { pid = 1, ppid = 0, rss = 1, comm = "systemd", args = "/sbin/init" },
      { pid = 60, ppid = 1, rss = 1, comm = "systemd", args = "systemd --user" },
      { pid = 61, ppid = 60, rss = 1, args = "nvim --embed x", cwd = "/tmp" },
    }
    eq("orphan", kinds(procs, { own_pid = 1234, gui = {} })["61"].kind)
  end)
  it("anything that is not an nvim is a job", function()
    local procs = {
      { pid = 1, ppid = 0, rss = 1, comm = "systemd", args = "/sbin/init" },
      { pid = 10, ppid = 1, rss = 1, args = "nvim", tty = 3, cwd = "/tmp" },
      { pid = 11, ppid = 10, rss = 1, comm = "tsserver", args = "node tsserver.js", cwd = "/gone (deleted)" },
    }
    eq("job", kinds(procs, { own_pid = 1234, gui = {} })["11"].kind)
  end)
end)
