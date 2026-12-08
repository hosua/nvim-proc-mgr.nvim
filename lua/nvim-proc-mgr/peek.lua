--- A read-only look inside another nvim over its RPC socket. The look is taken by a short-lived
--- `nvim -l` child (scripts/peek.lua) with its own connection, so a target that is stuck can only
--- stall that child, which is killed after the timeout; this editor never waits on it.
local M = {}

--- Where a process listens: its `--listen ADDRESS`, else a default socket that carries its pid
--- (`$XDG_RUNTIME_DIR/nvim.<user>/<random>/nvim.<pid>.<n>`).
--- @param pid integer
--- @param args string the full command line
--- @param o { runtime_dir: string|nil, user: string|nil, glob: fun(pattern: string): string[] }
--- @return string|nil address
function M.find_socket(pid, args, o)
  local listen = args:match "%-%-listen[=%s]+(%S+)"
  if listen then
    return listen
  end
  if not (o.user and o.user ~= "") then
    return nil
  end
  local run = (o.runtime_dir and o.runtime_dir ~= "") and o.runtime_dir or "/tmp"
  local found = o.glob(("%s/nvim.%s/*/nvim.%d.*"):format(run, o.user, pid))
  table.sort(found)
  return found[1]
end

--- find_socket with the real environment.
function M.socket_of(pid, args)
  local user = vim.env.USER or (vim.uv.os_get_passwd() or {}).username
  return M.find_socket(pid, args, {
    runtime_dir = vim.env.XDG_RUNTIME_DIR,
    user = user,
    glob = function(pattern)
      return vim.fn.glob(pattern, false, true)
    end,
  })
end

--- The child's script, next to the plugin's lua/ folder.
function M.script()
  local here = debug.getinfo(1, "S").source:gsub("^@", "")
  return vim.fn.fnamemodify(here, ":p:h:h:h") .. "/scripts/peek.lua"
end

--- @class NvimProcMgrPeek
--- @field mode string
--- @field buffer { name: string, line: integer, modified: boolean }
--- @field listed integer listed buffers
--- @field modified integer listed buffers with unsaved changes
--- @field modified_names string[]
--- @field jobs { argv: string[] }[] running jobs (terminals included)
--- @field terminals integer
--- @field uis integer attached UIs
--- @field messages string[] last :messages lines

--- @param text string the child's stdout
--- @return NvimProcMgrPeek|nil, string|nil err
function M.decode(text)
  local ok, data = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
  if not ok or type(data) ~= "table" then
    return nil, "no answer"
  end
  if data.error then
    return nil, tostring(data.error)
  end
  return data
end

--- Look inside one nvim. `cb` runs on the main loop with the peek, or nil and why not.
--- @param address string
--- @param opts { timeout_ms: integer, nvim: string|nil, script: string|nil }
--- @param cb fun(peek: NvimProcMgrPeek|nil, err: string|nil)
--- @return vim.SystemObj|nil handle so a caller can cancel
function M.run(address, opts, cb)
  local done = vim.schedule_wrap(cb)
  local ok, handle = pcall(vim.system, {
    opts.nvim or vim.v.progpath,
    "--headless",
    "-u",
    "NONE",
    "-i",
    "NONE",
    "-n",
    "--noplugin",
    "-l",
    opts.script or M.script(),
    address,
  }, { text = true, timeout = opts.timeout_ms }, function(res)
    if res.code ~= 0 then
      local why = res.signal ~= 0 and "no answer in time" or vim.trim(res.stderr or "")
      return done(nil, why ~= "" and why or ("peek exited with " .. res.code))
    end
    local peek, err = M.decode(res.stdout or "")
    done(peek, err)
  end)
  if not ok then
    done(nil, "could not start nvim: " .. tostring(handle))
    return nil
  end
  return handle
end

--- Every `nvim -l` child costs a whole nvim (tens of MB), and the preview asks for one on every row
--- the cursor passes. `look` is `run` with a budget: one child at a time, the newest request waits
--- (an older waiting one is dropped), an answer is reused for a few seconds, and two requests for
--- the same address share one child. `cancel_all` ends them all when the window closes.
M.SUPERSEDED = "superseded"
M.MAX_RUNNING = 1
M.CACHE_MS = 3000
M.CACHE_MAX = 16

local running = {} -- address -> { handle, waiters }
local running_n = 0
local waiting -- { address, opts, cb } or nil
local cache = {} -- address -> { at = ms, peek = peek }
local epoch = 0 -- bumped by cancel_all so a late answer of a cancelled child is ignored

local function now_ms()
  return vim.uv.hrtime() / 1e6
end

local function cache_put(address, peek, err)
  local n, oldest, oldest_at = 0, nil, math.huge
  for a, e in pairs(cache) do
    n = n + 1
    if e.at < oldest_at then
      oldest, oldest_at = a, e.at
    end
  end
  if n >= M.CACHE_MAX and oldest then
    cache[oldest] = nil
  end
  cache[address] = { at = now_ms(), peek = peek, err = err }
end

local pump

local function start(address, opts, cb)
  local mine = epoch
  local entry = { waiters = { cb } }
  running[address] = entry
  running_n = running_n + 1
  entry.handle = M.run(address, opts, function(peek, err)
    if mine ~= epoch then
      return
    end
    running[address] = nil
    running_n = running_n - 1
    cache_put(address, peek, err)
    for _, w in ipairs(entry.waiters) do
      w(peek, err)
    end
    pump()
  end)
end

pump = function()
  if waiting and running_n < M.MAX_RUNNING then
    local w = waiting
    waiting = nil
    start(w.address, w.opts, w.cb)
  end
end

--- @param address string
--- @param opts { timeout_ms: integer, nvim: string|nil, script: string|nil }
--- @param cb fun(peek: NvimProcMgrPeek|nil, err: string|nil)
function M.look(address, opts, cb)
  local hit = cache[address]
  if hit and now_ms() - hit.at < M.CACHE_MS then
    return vim.schedule(function()
      cb(hit.peek, hit.err)
    end)
  end
  local live = running[address]
  if live then
    live.waiters[#live.waiters + 1] = cb
    return
  end
  if waiting and waiting.address == address then
    local old = waiting.cb
    waiting.cb = function(...)
      old(...)
      cb(...)
    end
    return
  end
  if running_n < M.MAX_RUNNING then
    return start(address, opts, cb)
  end
  if waiting then
    local dropped = waiting.cb
    vim.schedule(function()
      dropped(nil, M.SUPERSEDED)
    end)
  end
  waiting = { address = address, opts = opts, cb = cb }
end

--- Kill every child, forget what waits and what was cached. Callbacks of killed children do not run.
function M.cancel_all()
  epoch = epoch + 1
  for _, entry in pairs(running) do
    if entry.handle then
      pcall(entry.handle.kill, entry.handle, 9)
    end
  end
  running, running_n, waiting, cache = {}, 0, nil, {}
end

--- For tests: how many children run and wait.
--- @return integer running, integer waiting
function M.load()
  return running_n, waiting and 1 or 0
end

--- Look inside several at once, each with its own child. `cb` gets pid -> peek for the ones that
--- answered.
--- @param targets { pid: integer, address: string }[]
--- @param opts table see run
--- @param cb fun(peeks: table<integer, NvimProcMgrPeek>)
function M.many(targets, opts, cb)
  local out, pending = {}, #targets
  if pending == 0 then
    return vim.schedule(function()
      cb(out)
    end)
  end
  for _, t in ipairs(targets) do
    M.run(t.address, opts, function(peek)
      out[t.pid] = peek
      pending = pending - 1
      if pending == 0 then
        cb(out)
      end
    end)
  end
end

return M
