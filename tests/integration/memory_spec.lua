-- What the plugin keeps and starts, bounded: the peek children (each one a whole nvim), the refresh
-- payload, and everything left behind by a closed window. Nothing here touches a real process: the
-- "nvim" the peeks start is a shell script of this test, and the window runs on the core's fake host.
local real = vim.fn.expand "~/.local/share/nvim"
assert(not vim.startswith(vim.fn.stdpath "data", real), "refusing to run against real data")

local peek = require "nvim-proc-mgr.peek"

local function wait_for(fn, ms)
  ok(vim.wait(ms or 5000, fn, 10), "timed out")
end

local function lines_of(path)
  local out = {}
  for l in io.lines(path) do
    out[#out + 1] = l
  end
  return out
end

--- A stand-in for `nvim`: logs "start <address>" and its pid, stays 0.4 s, answers a peek.
local function fake_nvim(dir)
  local path = dir .. "/fake-nvim"
  local f = assert(io.open(path, "w"))
  f:write(([[#!/bin/sh
for a in "$@"; do addr="$a"; done
echo "start $addr $$" >> %s/log
sleep 0.4
echo '{"mode":"n","listed":1,"modified":0,"modified_names":[],"jobs":[],"terminals":0,"uis":0,"messages":[],"buffer":{"name":"x","line":1,"modified":false}}'
]]):format(dir))
  f:close()
  vim.fn.setfperm(path, "rwxr-xr-x")
  return path
end

describe("peek budget", function()
  local dir = tmpdir()
  local opts = { timeout_ms = 3000, nvim = fake_nvim(dir), script = "unused.lua" }
  local log = dir .. "/log"
  vim.fn.writefile({}, log)

  local function starts()
    return vim.tbl_map(function(l)
      return vim.split(l, " ")[2]
    end, lines_of(log))
  end

  it("six rows passed in a row start at most two children, never two at once", function()
    local answers, peak = {}, 0
    for i = 1, 6 do
      peek.look("sock" .. i, opts, function(p, err)
        answers[i] = { p = p, err = err }
      end)
      local run = peek.load()
      peak = math.max(peak, run)
    end
    local sampler = vim.uv.new_timer()
    sampler:start(
      0,
      5,
      vim.schedule_wrap(function()
        peak = math.max(peak, (peek.load()))
      end)
    )
    wait_for(function()
      for i = 1, 6 do
        if not answers[i] then
          return false
        end
      end
      return true
    end)
    sampler:stop()
    sampler:close()
    eq(1, peak)
    eq({ "sock1", "sock6" }, starts())
    eq(true, answers[1].p ~= nil)
    for i = 2, 5 do
      eq(peek.SUPERSEDED, answers[i].err, "row " .. i)
    end
    eq(true, answers[6].p ~= nil)
    eq({ 0, 0 }, { peek.load() })
  end)

  it("a second look at the same address inside the cache window starts nothing", function()
    local before = #starts()
    local got
    peek.look("sock6", opts, function(p)
      got = p
    end)
    wait_for(function()
      return got ~= nil
    end)
    eq(before, #starts())
    eq("n", got.mode)
  end)

  it("two looks at one address that is being read share the one child", function()
    peek.cancel_all()
    local before = #starts()
    local n = 0
    for _ = 1, 3 do
      peek.look("shared", opts, function()
        n = n + 1
      end)
    end
    wait_for(function()
      return n == 3
    end)
    eq(before + 1, #starts())
  end)

  it("cancel_all kills the running child and runs no callback", function()
    peek.cancel_all()
    local called = false
    peek.look("slow", opts, function()
      called = true
    end)
    wait_for(function()
      for _, l in ipairs(lines_of(log)) do
        if l:find("start slow", 1, true) then
          return true
        end
      end
    end)
    local pid
    for _, l in ipairs(lines_of(log)) do
      if l:find("start slow", 1, true) then
        pid = tonumber(l:match "(%d+)$")
      end
    end
    peek.cancel_all()
    wait_for(function()
      return vim.uv.fs_stat("/proc/" .. pid .. "/stat") == nil
    end)
    vim.wait(600)
    eq(false, called)
    eq({ 0, 0 }, { peek.load() })
  end)
end)

local rig = require "ui_rig"
if rig.skip then
  return
end
local fx = require "fixture_proc_root"
local session = require "nvim-proc-mgr.session"
local ui = require "nvim-proc-mgr.ui"

describe("window refresh and close", function()
  local real_collector = session.collector
  local list = fx.scenarios()
  session.collector = function(opts, cb)
    cb(fx.collect(list, { memory = opts.memory }))
  end
  local rec = rig.rig()
  require("nvim-proc-mgr").setup { refresh_ms = 0 }
  local h = ui.open "all"
  rig.hello(rec)
  local w = ui._window()

  local function row_ops()
    local n = 0
    for _, o in ipairs(rig.ops(rec)) do
      if o.path:match "^tabs%.[%w_]+%.rows$" then
        n = n + 1
      end
    end
    return n
  end

  it("a refresh that changed nothing sends no rows", function()
    wait_for(function()
      return rig.op(rec, "tabs.all.rows") ~= nil
    end)
    session.refresh(w.s)
    vim.wait(100)
    session.refresh(w.s) -- the folds are sent open once; from here the rows are the same
    vim.wait(100)
    local before = row_ops()
    session.refresh(w.s)
    vim.wait(100)
    session.refresh(w.s)
    vim.wait(100)
    eq(before, row_ops())
  end)

  it("a changed sample sends only the tabs that changed", function()
    local before = row_ops()
    list[#list + 1] = { pid = 99001, ppid = 1, rss = 1000, args = "nvim --headless", cwd = "/tmp" }
    session.refresh(w.s)
    wait_for(function()
      return row_ops() > before
    end)
    ok(row_ops() - before < 4, "not every tab again: " .. (row_ops() - before))
  end)

  it("the session keeps the clock and tick counts of the last sample, not its records", function()
    ok(w.s.prev ~= nil)
    eq(nil, w.s.prev.records)
    ok(w.s.prev.stat ~= nil)
  end)

  it("the rows the core saw open are forgotten with their process", function()
    for _, p in ipairs(list) do
      if p.pid == 99001 then
        p.gone = true
      end
    end
    list = vim.tbl_filter(function(p)
      return not p.gone
    end, list)
    session.refresh(w.s)
    vim.wait(100)
    for key in pairs(w.sent) do
      ok(not key:find(":99001", 1, true), key)
    end
  end)

  it("closing leaves no timer, window state or peek behind", function()
    peek.look("sock-x", { timeout_ms = 3000, nvim = fake_nvim(tmpdir()), script = "x" }, function() end)
    ok((peek.load()) >= 1)
    ui.close()
    wait_for(function()
      return ui._window() == nil
    end)
    eq(false, w.s.alive)
    eq({ 0, 0 }, { peek.load() })
    eq(nil, w.timer)
    -- a refresh that was in flight lands on a dead session: nothing is sent
    local before = #rec.sent
    session.refresh(w.s)
    vim.wait(100)
    eq(before, #rec.sent)
  end)

  rec.done()
  session.collector = real_collector
  ok(h)
end)

describe("the refresh timer", function()
  local real_collector = session.collector
  local calls = 0
  -- count the samples of this window's session only: another spec's kill flow may still refresh its own
  local mine
  local real_refresh = session.refresh
  session.refresh = function(sess, cb)
    if sess == mine and sess.alive and not sess.busy then
      calls = calls + 1
    end
    return real_refresh(sess, cb)
  end
  session.collector = function(opts, cb)
    cb(fx.collect(fx.scenarios(), { memory = opts.memory }))
  end
  local rec = rig.rig()
  require("nvim-proc-mgr").setup { refresh_ms = 50 }
  ui.open "all"
  mine = ui._window().s
  rig.hello(rec)

  it("runs while the window is open", function()
    wait_for(function()
      return calls >= 3
    end)
    ok(ui._window().timer ~= nil)
  end)

  it("does not sample while paused", function()
    ui._window().s.paused = true
    vim.wait(120)
    local at = calls
    vim.wait(300)
    eq(at, calls)
    ui._window().s.paused = false
  end)

  it("is closed with the window: no sample after it", function()
    local timer = ui._window().timer
    ui.close()
    wait_for(function()
      return ui._window() == nil
    end)
    ok(timer:is_closing() or vim.uv.is_closing(timer))
    vim.wait(150)
    local at = calls
    vim.wait(300)
    eq(at, calls)
  end)

  rec.done()
  session.collector = real_collector
  session.refresh = real_refresh
  require("nvim-proc-mgr").setup { refresh_ms = 0 }
end)
