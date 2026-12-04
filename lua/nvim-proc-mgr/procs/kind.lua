--- What kind of nvim a process is, worked out from its command line, its terminal, its parent and
--- its working directory. Pure: a tree node and a few settings go in, a kind and the facts behind
--- it come out.
---
--- The kinds, most specific first: zombie, this, stale, orphan, then by how it was started:
--- ui (a terminal or a GUI is attached), embed (--embed under a UI or a plugin host), headless, and
--- job for anything that is not an nvim (a language server, a job it started).
local M = {}

M.KINDS = { "this", "ui", "embed", "headless", "job", "orphan", "stale", "zombie" }

--- Average CPU (percent of one core over its whole life) below which a process counts as idle.
M.IDLE_AVG_PCT = 1

--- Row colour tokens per kind: `ok`, `warn`, `danger` and `desc` (the muted text token, readable in every theme; `dim` is not) are the core's meaning tokens.
M.HL = { this = "ok", orphan = "warn", stale = "danger", zombie = "desc", embed = "desc", job = "desc" }

local function has_flag(args, flag)
  return (" " .. args .. " "):find(" " .. flag .. " ", 1, true) ~= nil
end

local function init_like(parent)
  return parent ~= nil and (parent.pid == 1 or parent.comm == "systemd" or parent.comm == "init")
end

--- @class NvimProcMgrKindInfo
--- @field kind string one of M.KINDS
--- @field deleted boolean the working directory no longer exists
--- @field orphan boolean parent is init (or a systemd user manager) and no UI is attached
--- @field idle boolean no CPU use, by the last sample and over its whole life
--- @field ui_attached boolean a terminal or GUI is attached to this process
--- @field protected boolean the editor we are typing in, or part of its tree

--- @param node NvimProcMgrProcNode a node of procs.tree
--- @param ctx { own_pid: integer|nil, stale_after: number|nil, gui: string[]|nil }
--- @return NvimProcMgrKindInfo
function M.classify(node, ctx)
  local proc = node.proc or {}
  local args = proc.args or ""
  local parent = node.parent_proc
  local gui = {}
  for _, g in ipairs(ctx.gui or {}) do
    gui[g] = true
  end

  local info = {
    deleted = node.cwd ~= nil and node.cwd:sub(-10) == " (deleted)",
    protected = node.own_session == true,
    orphan = false,
    idle = false,
    ui_attached = false,
  }

  -- The editor we are in: our pid, and the TUI client directly above our --embed server.
  local this = ctx.own_pid ~= nil and node.pid == ctx.own_pid
  for _, c in ipairs(node.children or {}) do
    this = this or (ctx.own_pid ~= nil and c.pid == ctx.own_pid and proc.comm == "nvim")
  end
  info.protected = info.protected or this

  local base
  if proc.comm ~= "nvim" then
    base = "job" -- a language server or a job an nvim started
  elseif has_flag(args, "--headless") or has_flag(args, "-l") or has_flag(args, "-es") or has_flag(args, "-Es") then
    base = "headless"
  elseif has_flag(args, "--embed") then
    if parent and gui[parent.comm] then
      base = "ui"
    else
      base = "embed"
    end
  elseif (node.tty or 0) ~= 0 then
    base = "ui"
  else
    base = "headless" -- no flag and no terminal: run from a script or a job
  end
  -- An --embed server under a TUI client has that client's terminal as its UI.
  local under_tui = node.parent and node.parent.proc and node.parent.proc.comm == "nvim" and (node.parent.tty or 0) ~= 0
  info.ui_attached = base == "ui" or (base == "embed" and under_tui == true)

  info.orphan = base ~= "ui" and not info.ui_attached and init_like(parent)
  local avg = (proc.elapsed or 0) > 0 and (proc.cputime or 0) / proc.elapsed * 100 or 0
  info.idle = (node.cpu == nil or node.cpu == 0) and avg < M.IDLE_AVG_PCT
  local long_idle = base == "headless" or base == "embed"
  long_idle = long_idle and not info.ui_attached and info.idle and (proc.elapsed or 0) >= (ctx.stale_after or math.huge)

  if node.state == "Z" then
    info.kind = "zombie"
  elseif this then
    info.kind = "this"
  elseif (info.deleted and base ~= "job") or long_idle then
    info.kind = "stale"
  elseif info.orphan then
    info.kind = "orphan"
  else
    info.kind = base
  end
  info.base = base
  return info
end

--- Classify every node of a forest. The synthetic "orphaned LSPs" row (no pid) gets no entry.
--- @param forest table procs.tree.build result
--- @param ctx table see classify
--- @return table<string, NvimProcMgrKindInfo> by node id
function M.annotate(forest, ctx)
  local out = {}
  for id, node in pairs(forest.by_id) do
    if node.pid then
      out[id] = M.classify(node, ctx)
    end
  end
  return out
end

return M
