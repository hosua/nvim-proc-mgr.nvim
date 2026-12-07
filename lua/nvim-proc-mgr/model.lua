--- The view model: which rows each view shows, folds, marks and what a kill would hit. Pure: a
--- sample goes in through `set_sample`, every other function takes a state and returns a new one
--- (or a plain answer). Folds and marks are keyed by pid-as-string, so they survive a refresh that
--- rebuilds every node table.
local tree = require "nvim-proc-mgr.procs.tree"

local M = {}

--- @class NvimProcMgrState
--- @field forest table|nil result of procs.tree.build, nil before the first sample
--- @field info table<string, NvimProcMgrKindInfo> kind facts by node id
--- @field error string|nil why there is no forest (no /proc, ps failed)
--- @field closed table<string, boolean> folded nodes; everything else is open
--- @field marks table<string, boolean> marked pids; each is only good for the process that was marked
--- @field mark_start table<string, integer> pid -> start time of the process that was marked
--- @field term_start table<string, integer> pid -> start time of the process SIGTERM was sent to
--- @field project string|nil working directory "This project" is about
--- @field termed table<string, number> pid -> time (ms) SIGTERM was sent
--- @field paused boolean

--- @param opts { project: string|nil }|nil
--- @return NvimProcMgrState
function M.new(opts)
  return {
    info = {},
    closed = {},
    marks = {},
    mark_start = {},
    termed = {},
    term_start = {},
    paused = false,
    project = opts and opts.project or nil,
  }
end

local function copy(state)
  local s = vim.tbl_extend("force", {}, state)
  s.closed, s.marks, s.termed = vim.deepcopy(state.closed), vim.deepcopy(state.marks), vim.deepcopy(state.termed)
  s.mark_start, s.term_start = vim.deepcopy(state.mark_start), vim.deepcopy(state.term_start)
  return s
end

--- A new sample: marks and SIGTERM stamps of processes that are gone are dropped, and so are those
--- of a pid that now belongs to another process (its start time differs), so a mark never carries
--- over to whatever the kernel hands the pid to next.
--- @return NvimProcMgrState
function M.set_sample(state, forest, info, err)
  local s = copy(state)
  s.forest, s.info, s.error = forest or nil, info or {}, err
  local function same(id, start)
    local n = forest and forest.by_id[id]
    return n ~= nil and n.start ~= nil and n.start == start
  end
  for id in pairs(s.marks) do
    if not same(id, s.mark_start[id]) then
      s.marks[id], s.mark_start[id] = nil, nil
    end
  end
  for id in pairs(s.termed) do
    if not same(id, s.term_start[id]) then
      s.termed[id], s.term_start[id] = nil, nil
    end
  end
  return s
end

--- Whether a row may carry a mark or be killed, and if not, why. Pure.
--- @return boolean ok, string|nil why
function M.markable(state, id)
  local node = state.forest and state.forest.by_id[id]
  local info = state.info[id]
  if not (node and node.pid and info) then
    return false, "that row is a heading, not a process"
  end
  if info.protected then
    return false, "this is the editor you are in: it cannot be marked or killed from here"
  end
  if info.kind == "zombie" then
    return false, "a zombie is already dead; only its parent can remove it"
  end
  if node.start == nil then
    return false, "its start time could not be read, so it cannot be told apart from a later process with the same pid"
  end
  return true
end

local function put_mark(s, state, id)
  s.marks[id] = true
  s.mark_start[id] = state.forest.by_id[id].start
end

local function drop_mark(s, id)
  s.marks[id], s.mark_start[id] = nil, nil
end

local function path_of(cwd)
  return cwd and (cwd:gsub(" %(deleted%)$", "")) or nil
end

--- Whether a process works inside `root` (or is `root`). Pure.
function M.in_project(node, root)
  local cwd = path_of(node.cwd)
  if not (cwd and root and root ~= "") then
    return false
  end
  return cwd == root or vim.startswith(cwd, root:gsub("/$", "") .. "/")
end

local VIEW_PRED = {
  project = function(state, node)
    return M.in_project(node, state.project)
  end,
  orphans = function(state, node)
    local i = state.info[node.id]
    return i ~= nil and (i.orphan or i.kind == "stale")
  end,
}

local function sorter(a, b)
  if (a.pid == nil) ~= (b.pid == nil) then
    return b.pid == nil -- the "orphaned LSPs" heading goes last
  end
  if a.tree ~= b.tree then
    return a.tree > b.tree
  end
  return (a.pid or 0) < (b.pid or 0)
end

--- @class NvimProcMgrRow
--- @field node table
--- @field info NvimProcMgrKindInfo|nil
--- @field depth integer
--- @field has_children boolean
--- @field expanded boolean

--- The rows of one view, in tree order (biggest tree first among siblings).
--- @param state NvimProcMgrState
--- @param view "all"|"project"|"orphans"|"marked"
--- @param opts { all_open: boolean|nil }|nil `all_open`: ignore our folds (the core folds a tree table)
--- @return NvimProcMgrRow[]
function M.visible(state, view, opts)
  local all_open = opts and opts.all_open
  local rows = {}
  if not state.forest then
    return rows
  end
  if view == "marked" then
    local nodes = {}
    for id in pairs(state.marks) do
      nodes[#nodes + 1] = state.forest.by_id[id]
    end
    table.sort(nodes, sorter)
    for _, n in ipairs(nodes) do
      rows[#rows + 1] = { node = n, info = state.info[n.id], depth = 0, has_children = false, expanded = false }
    end
    return rows
  end

  -- A hit keeps its whole subtree, and every ancestor on the way to it.
  local pred = VIEW_PRED[view]
  local keep = {}
  local function mark_keep(node, inside)
    local hit = pred ~= nil and pred(state, node) or false
    local any = hit or inside
    for _, c in ipairs(node.children) do
      any = mark_keep(c, hit or inside) or any
    end
    keep[node] = any
    return any
  end
  if pred then
    for _, r in ipairs(state.forest.roots) do
      mark_keep(r, false)
    end
  end

  local function walk(nodes, depth)
    local list = {}
    for _, n in ipairs(nodes) do
      if not pred or keep[n] then
        list[#list + 1] = n
      end
    end
    table.sort(list, sorter)
    for _, n in ipairs(list) do
      local has = #n.children > 0
      local open = has and (all_open or not state.closed[n.id])
      rows[#rows + 1] = { node = n, info = state.info[n.id], depth = depth, has_children = has, expanded = open }
      if open then
        walk(n.children, depth + 1)
      end
    end
  end
  walk(state.forest.roots, 0)
  return rows
end

--- @param state NvimProcMgrState
--- @param id string
--- @param how "toggle"|"open"|"close"
--- @return NvimProcMgrState state, string|nil focus the id the cursor should land on
function M.fold(state, id, how)
  local node = state.forest and state.forest.by_id[id]
  if not node then
    return state
  end
  local s = copy(state)
  if how == "close" and (#node.children == 0 or s.closed[id]) then
    -- like zc on a closed fold: close the enclosing one and land on it
    local parent = node.parent
    if parent and parent.id then
      s.closed[parent.id] = true
      return s, parent.id
    end
    return s
  end
  if #node.children == 0 then
    return s
  end
  if how == "toggle" then
    s.closed[id] = not s.closed[id] or nil
  else
    s.closed[id] = how == "close" or nil
  end
  return s
end

--- @return NvimProcMgrState state, boolean|nil changed, string|nil why not
function M.toggle_mark(state, id)
  local ok, why = M.markable(state, id)
  if not ok then
    return state, false, why
  end
  local s = copy(state)
  if s.marks[id] then
    drop_mark(s, id)
  else
    put_mark(s, state, id)
  end
  return s, true
end

--- Mark every markable row between two ids of the same view, both included.
--- @return NvimProcMgrState state, integer count
function M.mark_range(state, view, from_id, to_id)
  local order = {}
  for _, r in ipairs(M.visible(state, view)) do
    order[#order + 1] = r.node.id
  end
  local a, b
  for i, id in ipairs(order) do
    a = (id == from_id) and i or a
    b = (id == to_id) and i or b
  end
  if not (a and b) then
    return state, 0
  end
  local s, n = copy(state), 0
  for i = math.min(a, b), math.max(a, b) do
    if M.markable(state, order[i]) then
      put_mark(s, state, order[i])
      n = n + 1
    end
  end
  return s, n
end

--- The core's marks (`on_marks`) become ours: only a row that may be marked stays marked, a mark
--- that is already ours keeps the start time it was made for, and a row the core no longer lists
--- is unmarked. Safety stays here: the core only reports what the user pressed.
--- @param ids string[]
--- @return NvimProcMgrState state, string[] refused the ids that cannot be marked, string|nil why the first
function M.set_marks(state, ids)
  local s = copy(state)
  local keep, refused, why1 = {}, {}, nil
  for _, id in ipairs(ids) do
    if state.marks[id] then
      keep[id] = true
    else
      local ok, why = M.markable(state, id)
      if ok then
        put_mark(s, state, id)
        keep[id] = true
      else
        refused[#refused + 1] = id
        why1 = why1 or why
      end
    end
  end
  for id in pairs(vim.deepcopy(s.marks)) do
    if not keep[id] then
      drop_mark(s, id)
    end
  end
  return s, refused, why1
end

--- Mark everything markable in a view.
function M.mark_all(state, view)
  local s, n = copy(state), 0
  for _, r in ipairs(M.visible(state, view)) do
    if M.markable(state, r.node.id) then
      put_mark(s, state, r.node.id)
      n = n + 1
    end
  end
  return s, n
end

function M.clear_marks(state)
  local s = copy(state)
  s.marks, s.mark_start = {}, {}
  return s
end

--- "Mark by…": add every process that matches to the marks.
--- @param how "orphans"|"stale"|"deleted"|"older"|"project"|"filter"
--- @param arg number|function|nil seconds for older, a predicate(node, info) for filter
--- @return NvimProcMgrState state, integer count
function M.mark_by(state, how, arg)
  if not state.forest then
    return state, 0
  end
  local s, n = copy(state), 0
  for id, node in pairs(state.forest.by_id) do
    local info = state.info[id]
    local hit = false
    if info and node.pid then
      if how == "orphans" then
        hit = info.orphan
      elseif how == "stale" then
        hit = info.kind == "stale"
      elseif how == "deleted" then
        hit = info.deleted
      elseif how == "older" then
        hit = type(arg) == "number" and (node.proc.elapsed or 0) >= arg and node.proc.comm == "nvim"
      elseif how == "project" then
        hit = M.in_project(node, state.project)
      elseif how == "filter" then
        hit = type(arg) == "function" and arg(node, info) == true
      end
    end
    if hit and M.markable(state, id) and not s.marks[id] then
      put_mark(s, state, id)
      n = n + 1
    end
  end
  return s, n
end

--- The ids a kind of "Mark by…" would add, without adding them: for the counts in the picker.
function M.count_by(state, how, arg)
  local _, n = M.mark_by(state, how, arg)
  return n
end

--- What x and X would hit: the marks if there are any, else the row under the cursor. Protected
--- processes and zombies are left out and reported. Pure.
--- @param state NvimProcMgrState
--- @param mode "term"|"kill_tree"
--- @param cursor_id string|nil
--- @return { nodes: table[], pids: integer[], kb: integer, skipped: { pid: integer, why: string }[], from_marks: boolean }
function M.plan(state, mode, cursor_id)
  local plan = { nodes = {}, pids = {}, kb = 0, skipped = {}, from_marks = false }
  if not state.forest then
    return plan
  end
  local ids = vim.tbl_keys(state.marks)
  table.sort(ids, function(a, b)
    return tonumber(a) < tonumber(b)
  end)
  plan.from_marks = #ids > 0
  if #ids == 0 and cursor_id then
    ids = { cursor_id }
  end
  local seen = {}
  local function take(node)
    local ok, why = M.markable(state, node.id)
    if not ok then
      plan.skipped[#plan.skipped + 1] = { pid = node.pid, why = why }
      return
    end
    local list = mode == "kill_tree" and tree.subtree_pids(node) or { node.pid }
    local new = false
    local keep = {}
    for _, pid in ipairs(list) do
      local child = state.forest.by_id[tostring(pid)]
      local pok, pwhy = M.markable(state, tostring(pid))
      if not pok and child and child.pid then
        plan.skipped[#plan.skipped + 1] = { pid = pid, why = pwhy }
      elseif not seen[pid] then
        seen[pid], new = true, true
        keep[#keep + 1] = pid
      end
    end
    vim.list_extend(plan.pids, keep)
    if new then
      plan.nodes[#plan.nodes + 1] = node
      plan.kb = plan.kb + (mode == "kill_tree" and node.tree or node.own)
    end
  end
  for _, id in ipairs(ids) do
    local node = state.forest.by_id[id]
    if node and node.pid then
      take(node)
    elseif node then -- the "orphaned LSPs" heading: its children, not itself
      for _, c in ipairs(node.children) do
        take(c)
      end
    end
  end
  return plan
end

--- Header numbers.
--- @return { procs: integer, kb: integer, marked: integer, marked_kb: integer }
function M.counts(state)
  local c = { procs = 0, kb = 0, marked = 0, marked_kb = 0 }
  if not state.forest then
    return c
  end
  c.procs, c.kb = state.forest.count, state.forest.total
  for id in pairs(state.marks) do
    local n = state.forest.by_id[id]
    if n then
      c.marked = c.marked + 1
      c.marked_kb = c.marked_kb + n.own
    end
  end
  return c
end

--- Whether a SIGTERM sent `ms` ago was ignored: the process is still there after the grace time.
--- @param now_ms number
--- @param grace_ms number
function M.lingering(state, id, now_ms, grace_ms)
  local at = state.termed[id]
  local n = state.forest and state.forest.by_id[id]
  return at ~= nil and now_ms - at >= grace_ms and n ~= nil and n.start ~= nil and n.start == state.term_start[id]
end

--- @return NvimProcMgrState
function M.stamp_term(state, pids, now_ms)
  local s = copy(state)
  for _, pid in ipairs(pids) do
    local n = state.forest and state.forest.by_id[tostring(pid)]
    if n and n.start then
      s.termed[tostring(pid)], s.term_start[tostring(pid)] = now_ms, n.start
    end
  end
  return s
end

return M
