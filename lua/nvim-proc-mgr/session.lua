--- The running state of one look at the processes: the model state, the sampler and the clock.
--- The window and the headless `kill-orphans` both drive it, so a kill is one code path.
local collect = require "nvim-proc-mgr.procs.collect"
local config = require "nvim-proc-mgr.config"
local kind = require "nvim-proc-mgr.procs.kind"
local model = require "nvim-proc-mgr.model"
local tree = require "nvim-proc-mgr.procs.tree"

local M = {}

--- The sampler. Tests replace it with one that reads a fixture /proc.
M.collector = collect.run

--- @class NvimProcMgrSession
--- @field state NvimProcMgrState
--- @field prev table|nil the sample before, for CPU%
--- @field busy boolean a sample is being read
--- @field alive boolean
--- @field on_change fun(s: NvimProcMgrSession)|nil called after every state change

--- @return number milliseconds on a monotonic clock
function M.now_ms()
  return vim.uv.hrtime() / 1e6
end

--- @return NvimProcMgrSession
function M.new(project)
  return { state = model.new { project = project }, busy = false, alive = true }
end

local function tree_opts(prev)
  local cfg = config.get()
  return {
    own_pid = vim.fn.getpid(),
    mason = cfg.lsp_orphans and (vim.fn.stdpath "data" .. "/mason") or nil,
    orphans = cfg.lsp_orphans,
    memory = cfg.memory,
    prev = prev,
  }
end

local function kind_ctx()
  local cfg = config.get()
  return { own_pid = vim.fn.getpid(), stale_after = cfg.stale_after, gui = cfg.gui }
end

--- Fold a sample (or an error) into the state.
--- @param s NvimProcMgrSession
function M.apply(s, sample, err)
  if not s.alive then
    return
  end
  if not sample then
    s.state = model.set_sample(s.state, nil, nil, err)
  else
    local forest = tree.build(sample, tree_opts(s.prev))
    -- CPU% needs only the clock and the tick counts of the sample before, not its ~1000 records
    s.prev = { t = sample.t, stat = sample.stat }
    s.state = model.set_sample(s.state, forest, kind.annotate(forest, kind_ctx()))
  end
  if s.on_change then
    s.on_change(s)
  end
end

--- Take one sample and fold it in. A sample already in flight is not queued.
--- @param s NvimProcMgrSession
--- @param cb fun()|nil after the state changed
function M.refresh(s, cb)
  if s.busy or not s.alive then
    return
  end
  local ok, why = collect.supported()
  if not ok then
    M.apply(s, nil, why)
    return cb and cb()
  end
  s.busy = true
  M.collector(tree_opts(nil), function(sample, err)
    s.busy = false
    M.apply(s, sample, err)
    if cb then
      cb()
    end
  end)
end

return M
