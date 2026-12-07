--- State and rows in, table cells and text out. Pure: every function takes what it needs, nothing
--- reads the clock, the disk or the editor.
local kind_mod = require "nvim-proc-mgr.procs.kind"
local model = require "nvim-proc-mgr.model"
local parse = require "nvim-proc-mgr.procs.parse"

local M = {}

M.TITLES = { all = "All", project = "This project", orphans = "Orphans and stale", marked = "Marked" }

local CHEVRON = { open = "▾", closed = "▸" }

--- Seconds as the largest unit, plus the next one down when it adds something: 6h, 2d 3h, 45m.
--- @param sec number|nil
function M.age(sec)
  if not sec then
    return "?"
  end
  sec = math.floor(sec)
  if sec < 60 then
    return sec .. "s"
  elseif sec < 3600 then
    return math.floor(sec / 60) .. "m"
  elseif sec < 86400 then
    return math.floor(sec / 3600) .. "h"
  end
  local d, h = math.floor(sec / 86400), math.floor(sec % 86400 / 3600)
  return h > 0 and d < 10 and ("%dd %dh"):format(d, h) or (d .. "d")
end

--- "2d", "6h", "90m", "45s" (a bare number is hours) as seconds, or nil.
--- @param text string
--- @return number|nil
function M.parse_age(text)
  local n, unit = vim.trim(text or ""):match "^(%d+%.?%d*)%s*([smhdw]?)$"
  if not n then
    return nil
  end
  local mult = { s = 1, m = 60, h = 3600, d = 86400, w = 604800 }
  return tonumber(n) * mult[unit ~= "" and unit or "h"]
end

--- A directory for display: $HOME as ~, and a long one cut at the front so the informative end
--- stays (`…/submodules/opentui.nvim`, never `~/dev/hosua/nvim/subm…`). A trailing " (deleted)"
--- is kept whole.
--- @param path string|nil
--- @param home string|nil
--- @param max integer
function M.display_path(path, home, max)
  if not path or path == "" then
    return ""
  end
  local suffix = path:match "( %(deleted%))$" or ""
  local p = suffix ~= "" and path:sub(1, -#suffix - 1) or path
  if home and home ~= "" and (p == home or vim.startswith(p, home .. "/")) then
    p = "~" .. p:sub(#home + 1)
  end
  local room = math.max(8, max - vim.fn.strcharlen(suffix))
  if vim.fn.strcharlen(p) > room then
    p = "…" .. vim.fn.strcharpart(p, vim.fn.strcharlen(p) - room + 1)
  end
  return p .. suffix
end

--- @param memory "pss"|"rss"|nil
--- @param o { mark: boolean|nil }|nil `mark = false`: the core draws the mark and the fold glyph itself
function M.columns(memory, o)
  local cols = {
    { id = "mark", title = "", width = 2, sort = false },
    { id = "pid", title = "PID", align = "right" },
    { id = "tree", title = "Tree", align = "right" },
    { id = "own", title = (memory == "rss" and "RSS" or "PSS"), align = "right" },
    { id = "threads", title = "Thr", align = "right" },
    { id = "cpu", title = "CPU%", align = "right" },
    { id = "age", title = "Age", align = "right" },
    { id = "kind", title = "Kind" },
    { id = "command", title = "Command" },
  }
  if o and o.mark == false then
    table.remove(cols, 1)
  end
  return cols
end

--- The text a `/` search or "matching the filter" sees for a process.
--- @return string
function M.row_text(node, info)
  local proc = node.proc
  return table.concat({
    tostring(node.pid or ""),
    info and info.kind or "",
    proc and proc.args or node.label or "",
    node.cwd or "",
  }, " ")
end

--- Table rows for the rows `model.visible` returns.
--- @param state NvimProcMgrState
--- @param rows NvimProcMgrRow[]
--- Options for what the core now does (`features.table_cell_hl`, `table_tree`, `on_marks`):
--- `o.cell_hl` colours the kind cell on its own, `o.tree` nests the rows (`o.is_new(id)` says a
--- parent has not been sent before, so it starts open and a fold the user made is kept), and
--- `o.marks = "core"` leaves the mark and the chevron to the core.
--- @param o { home: string|nil, now_ms: number|nil, grace_ms: number|nil, cwd_width: integer|nil, cell_hl: boolean|nil, tree: boolean|nil, marks: string|nil, is_new: fun(id: string): boolean|nil }
--- @return table[]
function M.rows(state, rows, o)
  o = o or {}
  local out = {}
  local stack = {} -- tree mode: the open ancestors, by depth
  for _, r in ipairs(rows) do
    local n, info = r.node, r.info
    local proc = n.proc
    local lingering = n.pid ~= nil and o.now_ms ~= nil and model.lingering(state, n.id, o.now_ms, o.grace_ms or 3000)
    local marker = state.marks[n.id] and "●" or " "
    local chev = r.has_children and (r.expanded and CHEVRON.open or CHEVRON.closed) or " "
    local cmd = proc and proc.args or n.label or ""
    local cwd = (n.depth == 0 or (info and info.kind ~= "job"))
        and n.cwd
        and n.pid
        and M.display_path(n.cwd, o.home, o.cwd_width or 36)
      or ""
    local kind = info and info.kind or ""
    local row = {
      id = n.id,
      cells = {
        mark = o.marks ~= "core" and (marker .. chev) or nil,
        pid = n.pid and tostring(n.pid) or "",
        tree = parse.size(n.tree),
        own = n.pid and (parse.size(n.own) .. (n.approx and "*" or "")) or "",
        threads = proc and tostring(proc.threads) or "",
        cpu = n.pid and (n.cpu and ("%.1f"):format(n.cpu) or "…") or "",
        age = proc and M.age(proc.elapsed) or "",
        kind = lingering and "term ✗" or kind,
        command = (o.tree and "" or string.rep("  ", r.depth)) .. cmd .. (cwd ~= "" and ("  " .. cwd) or ""),
      },
      sort = {
        pid = n.pid or 0,
        tree = n.tree,
        own = n.own,
        threads = proc and proc.threads or 0,
        cpu = n.cpu or 0,
        age = proc and proc.elapsed or 0,
        kind = kind,
        command = cmd:lower(),
      },
      hl = lingering and "warn" or (info and kind_mod.HL[info.kind]) or (n.pid == nil and "desc" or nil),
      kind = kind ~= "" and kind or nil,
    }
    if o.cell_hl then
      -- the kind cell has the kind's colour; the rest of the row only the warning or the heading dim
      local kind_hl = lingering and "warn" or (info and kind_mod.HL[info.kind]) or nil
      row.hl = lingering and "warn" or (n.pid == nil and "desc" or nil)
      row.cell_hl = kind_hl and { kind = kind_hl } or nil
    end
    if o.tree then
      local parent = r.depth > 0 and stack[r.depth] or nil
      if r.has_children then
        row.children = {}
        row.expanded = (o.is_new and o.is_new(n.id)) or nil
      end
      stack[r.depth + 1] = row
      if parent then
        parent.children[#parent.children + 1] = row
      else
        out[#out + 1] = row
      end
    else
      out[#out + 1] = row
    end
  end
  return out
end

--- The window title: what is on the box and what is marked.
--- @param counts { procs: integer, kb: integer, marked: integer, marked_kb: integer }
--- @param paused boolean|nil
function M.title(counts, paused)
  local t = ("nvim processes · %d procs · %s"):format(counts.procs, parse.size(counts.kb))
  if counts.marked > 0 then
    t = t .. (" · %d marked · %s"):format(counts.marked, parse.size(counts.marked_kb))
  end
  if paused then
    t = t .. " · paused"
  end
  return t
end

local MAX_LISTED = 8

--- The confirm body for x / X: what dies, what it frees, and a line for every process with
--- unsaved work or a UI attached.
--- @param plan table model.plan result
--- @param mode "term"|"kill_tree"
--- @param o { home: string|nil, peeks: table<integer, table>|nil, info: table<string, table>|nil }
--- @return string[]
function M.kill_lines(plan, mode, o)
  o = o or {}
  local lines = {}
  for i, n in ipairs(plan.nodes) do
    if i > MAX_LISTED then
      lines[#lines + 1] = ("… and %d more"):format(#plan.nodes - MAX_LISTED)
      break
    end
    local extra = mode == "kill_tree" and n.descendants > 0 and ("  +%d below"):format(n.descendants) or ""
    local where = n.depth == 0 and n.cwd and ("  " .. M.display_path(n.cwd, o.home, 30)) or ""
    lines[#lines + 1] = ("%7s  %s%s%s  %s"):format(
      tostring(n.pid),
      vim.fn.strcharpart(n.proc and n.proc.args or "", 0, 40),
      where,
      extra,
      parse.size(mode == "kill_tree" and n.tree or n.own)
    )
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = ("%d process%s, about %s freed"):format(
    #plan.pids,
    #plan.pids == 1 and "" or "es",
    parse.size(plan.kb)
  )
  for _, n in ipairs(plan.nodes) do
    local peek = o.peeks and o.peeks[n.pid]
    local info = o.info and o.info[n.id]
    if peek and peek.modified and peek.modified > 0 then
      lines[#lines + 1] = ("! %d: %d modified buffer%s will be lost"):format(
        n.pid,
        peek.modified,
        peek.modified == 1 and "" or "s"
      )
    end
    if info and info.ui_attached and info.kind ~= "embed" then
      lines[#lines + 1] = ("! %d: a UI is attached (someone is typing in it)"):format(n.pid)
    elseif peek and peek.uis and peek.uis > 0 then
      lines[#lines + 1] = ("! %d: %d UI%s attached"):format(n.pid, peek.uis, peek.uis == 1 and "" or "s")
    end
  end
  if mode == "term" then
    lines[#lines + 1] = "nvim exits cleanly and stops its own language servers"
  else
    lines[#lines + 1] = "SIGKILL: unsaved buffers in these nvims are lost"
  end
  for _, s in ipairs(plan.skipped) do
    lines[#lines + 1] = ("left out %s: %s"):format(s.pid and tostring(s.pid) or "?", s.why)
  end
  return lines
end

return M
