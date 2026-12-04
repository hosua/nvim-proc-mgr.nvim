local fx = require "fixture_proc_root"
local kind = require "nvim-proc-mgr.procs.kind"
local model = require "nvim-proc-mgr.model"
local preview = require "nvim-proc-mgr.preview"

local CTX = { own_pid = 301, stale_after = 6 * 3600, gui = {} }
local function state_of()
  local forest = fx.forest(nil, { own_pid = 301 })
  return model.set_sample(model.new { project = "/tmp" }, forest, kind.annotate(forest, CTX))
end

local PEEK = {
  mode = "n",
  buffer = { name = "t.sh", line = 3, modified = true },
  listed = 2,
  modified = 1,
  modified_names = { "t.sh" },
  jobs = { { argv = { "sleep", "30" } } },
  terminals = 1,
  uis = 0,
  messages = { "hello" },
}

local function text(lines)
  return table.concat(lines, "\n")
end

describe("preview.lines", function()
  local s = state_of()
  local node, info = s.forest.by_id["400"], s.info["400"]
  local base = { now = 1000000, home = "/srv/u" }

  it("names the process, its parent chain, user, age, memory and command", function()
    local t = text(preview.lines(node, info, base))
    ok(t:find("pid       400  (parent 1)\nnvim  [orphan]", 1, true), t)
    ok(t:find("parents   1 systemd", 1, true), t)
    ok(t:find("user      " .. (vim.uv.os_get_passwd() or {}).username, 1, true), t)
    ok(t:find("(running 1h)", 1, true), t)
    ok(t:find("command   nvim --embed t.sh", 1, true), t)
    ok(t:find("68M tree", 1, true), t)
  end)
  it("the kill hint and the peek come before the details, so a short pane shows them", function()
    local hint = preview.kill_hint(model.plan(s, "term", "400"), model.plan(s, "kill_tree", "400"))
    local t =
      text(preview.lines(node, info, vim.tbl_extend("force", base, { peek = PEEK, socket = "/s", hint = hint })))
    local at = function(x)
      return t:find(x, 1, true)
    end
    ok(at "If you kill" < at "Inside" and at "Inside" < at "user      " and at "user      " < at "command   ", t)
    ok(at "pid       400" < at "If you kill", "the pid is still the first line")
  end)
  it("flags a deleted working directory", function()
    local t = text(preview.lines(s.forest.by_id["500"], s.info["500"], base))
    ok(t:find("the directory is gone", 1, true), t)
  end)
  it("with a peek: mode, buffer, modified buffers named, UIs, jobs and messages", function()
    local t = text(preview.lines(node, info, vim.tbl_extend("force", base, { peek = PEEK, socket = "/s" })))
    ok(t:find("read-only peek over RPC", 1, true), t)
    ok(t:find("mode      n", 1, true), t)
    ok(t:find("t.sh  line 3  [+]", 1, true), t)
    ok(t:find("2 listed, 1 modified  ← killing loses them", 1, true), t)
    ok(t:find("! t.sh", 1, true), t)
    ok(t:find("none attached", 1, true), t)
    ok(t:find("1 terminal (sleep 30)", 1, true), t)
    ok(t:find("hello", 1, true), t)
  end)
  it("without a socket: open files and children from /proc", function()
    local t = text(
      preview.lines(s.forest.by_id["300"], s.info["300"], vim.tbl_extend("force", base, { files = { "/tmp/a.lua" } }))
    )
    ok(t:find("no RPC socket found", 1, true), t)
    ok(t:find("/tmp/a.lua", 1, true), t)
    ok(t:find("child 301 nvim --embed", 1, true), t)
  end)
  it("with a socket that did not answer: says why", function()
    local t =
      text(preview.lines(node, info, vim.tbl_extend("force", base, { socket = "/s", peek_err = "no answer in time" })))
    ok(t:find("no answer: no answer in time", 1, true), t)
  end)
  it("while the peek is running", function()
    ok(text(preview.lines(node, info, vim.tbl_extend("force", base, { loading = true }))):find("looking…", 1, true))
  end)
end)

describe("preview.kill_hint", function()
  local s = state_of()
  it("says exactly what each key would do to the row under the cursor", function()
    local hint = preview.kill_hint(model.plan(s, "term", "400"), model.plan(s, "kill_tree", "400"))
    eq("If you kill", hint[1])
    eq("  x  SIGTERM to 400 only, 68M", hint[2])
    eq("  X  SIGKILL to 400 only, 68M", hint[3])
  end)
  it("with marks it talks about the marked set and counts the children", function()
    local forest = fx.forest({
      { pid = 1, ppid = 0, rss = 1, comm = "systemd", args = "/sbin/init" },
      { pid = 410, ppid = 1, rss = 1000, args = "nvim --embed", cwd = "/tmp" },
      { pid = 411, ppid = 410, rss = 500, comm = "tsserver", args = "node ts.js", cwd = "/tmp" },
    }, { own_pid = 1234 })
    local s2 = model.set_sample(model.new {}, forest, kind.annotate(forest, { own_pid = 1234 }))
    s2 = model.toggle_mark(s2, "410")
    local hint = preview.kill_hint(model.plan(s2, "term"), model.plan(s2, "kill_tree"))
    eq("  x  SIGTERM to 1 marked process, 1.0M", hint[2])
    eq("  X  SIGKILL to 1 marked process (2 with their children), 1.5M", hint[3])
  end)
  it("for the editor we are in, says nothing happens and why", function()
    local hint = preview.kill_hint(model.plan(s, "term", "301"), model.plan(s, "kill_tree", "301"))
    ok(hint[2]:find("nothing: this is the editor you are in", 1, true), hint[2])
  end)
end)
