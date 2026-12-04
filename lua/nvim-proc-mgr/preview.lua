--- The preview pane's text for one process: who it is, where it works, what is inside it (a
--- read-only peek over RPC, or open files without one) and what each kill key would do. Pure.
local parse = require "nvim-proc-mgr.procs.parse"
local view = require "nvim-proc-mgr.view"

local M = {}

local function cpu_time(sec)
  sec = sec or 0
  if sec < 60 then
    return sec .. "s"
  end
  return view.age(sec)
end

--- The parent chain as "1 systemd ← 100 bash": the node's ancestors in the forest, then the ps
--- record of the parent that is not in it.
local function chain(node)
  local out = {}
  local n = node.parent
  while n and n.pid do
    out[#out + 1] = ("%d %s"):format(n.pid, n.proc and n.proc.comm or "?")
    n = n.parent
  end
  local p = node.parent_proc
  if p and (not node.parent or not node.parent.pid) then
    out[#out + 1] = ("%d %s"):format(p.pid, p.comm)
  end
  return #out > 0 and table.concat(out, " ← ") or "none"
end

local function jobs_text(peek)
  if #peek.jobs == 0 then
    return "none"
  end
  local parts = {}
  for _, j in ipairs(peek.jobs) do
    parts[#parts + 1] = vim.fn.strcharpart(table.concat(j.argv or {}, " "), 0, 40)
  end
  local head = peek.terminals > 0 and ("%d terminal%s"):format(peek.terminals, peek.terminals == 1 and "" or "s")
    or ("%d job%s"):format(#peek.jobs, #peek.jobs == 1 and "" or "s")
  return head .. " (" .. table.concat(parts, ", ") .. ")"
end

local function peek_lines(lines, peek)
  local b = peek.buffer or {}
  lines[#lines + 1] = ("  • mode      %s%s"):format(peek.mode, peek.blocking and "  (waiting for a key)" or "")
  lines[#lines + 1] = ("  • buffer    %s  line %d%s"):format(b.name or "?", b.line or 0, b.modified and "  [+]" or "")
  lines[#lines + 1] = ("  • buffers   %d listed, %d modified%s"):format(
    peek.listed,
    peek.modified,
    peek.modified > 0 and "  ← killing loses them" or ""
  )
  for _, name in ipairs(peek.modified_names or {}) do
    lines[#lines + 1] = "      ! " .. name
  end
  lines[#lines + 1] = ("  • UIs       %s"):format(peek.uis == 0 and "none attached" or (peek.uis .. " attached"))
  lines[#lines + 1] = ("  • jobs      %s"):format(jobs_text(peek))
  if #peek.messages > 0 then
    lines[#lines + 1] = "  • messages"
    for _, m in ipairs(peek.messages) do
      lines[#lines + 1] = "      " .. vim.fn.strcharpart(m, 0, 80)
    end
  end
end

--- What x and X would do right now, in words.
--- @param term table model.plan for mode "term"
--- @param tree table model.plan for mode "kill_tree"
--- @return string[]
function M.kill_hint(term, tree)
  local function say(sig, plan, tree_mode)
    if #plan.pids == 0 then
      return ("  %s  nothing: %s"):format(
        sig == "SIGTERM" and "x" or "X",
        plan.skipped[1] and plan.skipped[1].why or "no process"
      )
    end
    local key = sig == "SIGTERM" and "x" or "X"
    local what
    if plan.from_marks then
      what = ("%d marked process%s"):format(#plan.nodes, #plan.nodes == 1 and "" or "es")
      if tree_mode and #plan.pids > #plan.nodes then
        what = what .. (" (%d with their children)"):format(#plan.pids)
      end
    elseif #plan.pids == 1 then
      what = tostring(plan.pids[1]) .. " only"
    else
      what = ("%d processes"):format(#plan.pids)
    end
    return ("  %s  %s to %s, %s"):format(key, sig, what, parse.size(plan.kb))
  end
  return { "If you kill", say("SIGTERM", term, false), say("SIGKILL", tree, true) }
end

--- @param node table procs.tree node (with a pid)
--- @param info NvimProcMgrKindInfo
--- @param o { now: integer, home: string|nil, peek: NvimProcMgrPeek|nil, peek_err: string|nil, socket: string|nil, files: string[]|nil, hint: string[]|nil, loading: boolean|nil }
--- @return string[]
function M.lines(node, info, o)
  local proc = node.proc
  local lines = {}
  lines[#lines + 1] = ("pid       %d  (parent %s)"):format(node.pid, proc.ppid or "?")
  lines[#lines + 1] = ("%s  [%s]"):format(proc.comm, info.kind)
  -- What matters before a kill comes first, so a short pane still shows it: the kill hint, then
  -- what is inside, then the details.
  if o.hint then
    lines[#lines + 1] = ""
    vim.list_extend(lines, o.hint)
  end
  lines[#lines + 1] = ""
  if o.loading then
    lines[#lines + 1] = "Inside  (looking…)"
  elseif o.peek then
    lines[#lines + 1] = "Inside  (read-only peek over RPC)"
    peek_lines(lines, o.peek)
  else
    lines[#lines + 1] = o.socket and ("Inside  (no answer: %s)"):format(o.peek_err or "unknown")
      or "Inside  (no RPC socket found: open files and children)"
    if not o.socket then
      for _, f in ipairs(o.files or {}) do
        lines[#lines + 1] = "  • " .. f
      end
      for _, c in ipairs(node.children or {}) do
        lines[#lines + 1] = ("  • child %d %s"):format(c.pid, vim.fn.strcharpart(c.proc.args, 0, 50))
      end
      if #(o.files or {}) == 0 and #(node.children or {}) == 0 then
        lines[#lines + 1] = "  • nothing open that could be read"
      end
    end
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = "parents   " .. chain(node)
  lines[#lines + 1] = "user      " .. (proc.user or "?")
  lines[#lines + 1] = ("started   %s  (running %s)"):format(
    os.date("%Y-%m-%d %H:%M", o.now - (proc.elapsed or 0)),
    view.age(proc.elapsed)
  )
  lines[#lines + 1] = ("cpu       %s%%  (%s total)"):format(
    node.cpu and ("%.1f"):format(node.cpu) or "…",
    cpu_time(proc.cputime)
  )
  lines[#lines + 1] = ("memory    %s tree%s · %s %s · %s rss"):format(
    parse.size(node.tree),
    node.descendants > 0 and (" (%d below)"):format(node.descendants) or "",
    parse.size(node.own) .. (node.approx and "*" or ""),
    node.approx and "rss" or "pss",
    parse.size(proc.rss)
  )
  lines[#lines + 1] = "threads   " .. proc.threads
  local cwd = view.display_path(node.cwd, o.home, 200)
  lines[#lines + 1] = "cwd       " .. (cwd ~= "" and cwd or "unknown")
  if info.deleted then
    lines[#lines + 1] = "          ! the directory is gone"
  end
  lines[#lines + 1] = "command   " .. proc.args
  return lines
end

return M
