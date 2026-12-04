local fx = require "fixture_proc_root"
local signal = require "nvim-proc-mgr.procs.signal"

describe("procs.signal.send", function()
  local root = fx.build(tmpdir(), fx.scenarios())
  local calls
  local function kill(pid, sig)
    calls[#calls + 1] = { pid, sig }
    return 0
  end

  it("signals a pid whose start time still matches", function()
    calls = {}
    local res = signal.send({ { pid = 400, start = 1400 } }, "sigterm", { proc_root = root, kill = kill })
    eq({ 400 }, res.sent)
    eq({ { 400, "sigterm" } }, calls)
  end)
  it("skips a recycled pid: the start time changed since the sample", function()
    calls = {}
    local res = signal.send({ { pid = 400, start = 5 } }, "sigkill", { proc_root = root, kill = kill })
    eq({}, res.sent)
    eq({}, calls)
    eq(400, res.failed[1].pid)
    ok(res.failed[1].err:find("another process", 1, true))
  end)
  it("reports a pid that is gone, without signalling", function()
    calls = {}
    local res = signal.send({ { pid = 4242, start = 1 } }, "sigterm", { proc_root = root, kill = kill })
    eq({ 4242 }, res.gone)
    eq({}, calls)
  end)
  it("treats ESRCH from the kernel as gone", function()
    local res = signal.send({ { pid = 400, start = 1400 } }, "sigterm", {
      proc_root = root,
      kill = function()
        return nil, "no such process", "ESRCH"
      end,
    })
    eq({ 400 }, res.gone)
  end)
  it("reports another failure by its name", function()
    local res = signal.send({ { pid = 400, start = 1400 } }, "sigterm", {
      proc_root = root,
      kill = function()
        return nil, "denied", "EPERM"
      end,
    })
    eq({ { pid = 400, err = "EPERM" } }, res.failed)
  end)
  it("refuses a target with no sampled start time instead of skipping the guard", function()
    calls = {}
    local res = signal.send({ { pid = 400 } }, "sigkill", { proc_root = root, kill = kill })
    eq({}, calls)
    eq({}, res.sent)
    eq(400, res.failed[1].pid)
    ok(res.failed[1].err:find("no start time", 1, true), res.failed[1].err)
  end)
  it("never signals a protected pid, even with a matching start time", function()
    calls = {}
    local res = signal.send(
      { { pid = 200, start = 1200 }, { pid = 400, start = 1400 } },
      "sigkill",
      { proc_root = root, kill = kill, protect = { [200] = true } }
    )
    eq({ 400 }, res.sent)
    eq({ { 400, "sigkill" } }, calls)
    eq(200, res.failed[1].pid)
  end)
end)
