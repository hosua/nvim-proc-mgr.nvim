--- The window: four views of one process table on the OpenTUI core (`ui.tabs`, each tab a
--- `ui.table` with a preview pane). This file wires keys to the model and the kill flow; the rows,
--- the text and the rules live in view, preview, model and kill.
local config = require "nvim-proc-mgr.config"
local kill = require "nvim-proc-mgr.kill"
local model = require "nvim-proc-mgr.model"
local notify = require "nvim-proc-mgr.notify"
local peek = require "nvim-proc-mgr.peek"
local preview = require "nvim-proc-mgr.preview"
local session = require "nvim-proc-mgr.session"
local view = require "nvim-proc-mgr.view"

local M = {}

M.ID = "nvim-proc-mgr"

--- @class NvimProcMgrWindow
--- @field s NvimProcMgrSession
--- @field handle table
--- @field view string the active tab
--- @field timer uv.uv_timer_t|nil
--- @field hold boolean a dialog is up: rows must not move under it
--- @field anchor string|nil where a `V` range started
local W

--- Does this copy of the core have `name`? (`ui.features`); false when the core is missing.
--- @param name string
--- @return boolean
local function feat(name)
  local ok, ui = pcall(require, "opentui.ui")
  return ok and type(ui.features) == "table" and ui.features[name] == true or false
end
M.feat = feat

--- The core's marks, tree rows and cell colours are used when it has them; else the plugin's own.
local function core_marks()
  return feat "on_marks" and feat "marks_read"
end

local function core_tree()
  return feat "table_tree"
end

local function free_keys()
  return feat "free_keys"
end

local HELP = {
  mark = "mark the row and move down",
  range = "start a range; V again marks every row between",
  all = "mark every row of this view (the whole view, not only a search's matches)",
  clear = "clear the marks",
  markby = "mark by orphans, stale, deleted cwd, older than, this project, the search",
  term = "SIGTERM to the marks, else the row (asks first)",
  kill_tree = "SIGKILL to the whole tree (asks first)",
  attach = "attach: a new tab on the process's RPC socket",
  cwd = "open its working directory in a new tab",
  yank_pid = "yank the pid",
  yank_cmd = "yank the command line",
  pause = "pause the refresh",
  refresh = "refresh now",
}

local EMPTY = {
  all = "No nvim processes found",
  project = "No nvim works in this project",
  orphans = "No orphans or stale processes",
  marked = "Nothing marked: ␣ marks a process",
}

--- The keys. A lower `priority` stays longer when the legend does not fit.
--- With `free_keys` the core hands `p` and `g` over: `p` pauses and `g` opens the cwd, as the spec
--- says. Without it `p` (pane) and `g` (gg) stay the core's and the keys are `P` and `c`.
--- `␣` is the core's too when it reports marks (`on_marks`); else it is ours.
--- @return table[]
function M.keys()
  local free = free_keys()
  local keys = {
    { key = "<Space>", desc = "mark", action = "mark", priority = 1 },
    { key = "V", desc = "range", action = "range", priority = 4 },
    { key = "a", desc = "all", action = "all", priority = 3 },
    { key = "u", desc = "clear", action = "clear", priority = 3 },
    { key = "m", desc = "mark by", action = "markby", priority = 2 },
    { key = "x", desc = "term", action = "term", danger = true, confirm = false, priority = 1 },
    { key = "X", desc = "kill tree", action = "kill_tree", danger = true, confirm = false, priority = 1 },
    { key = "o", desc = "attach", action = "attach", priority = 3 },
    { key = free and "g" or "c", desc = "cwd", action = "cwd", priority = 4 },
    { key = "y", desc = "pid", action = "yank_pid", priority = 4 },
    { key = "Y", desc = "cmd", action = "yank_cmd", priority = 4 },
    { key = free and "p" or "P", desc = "pause", action = "pause", priority = 3 },
    { key = "r", desc = "refresh", action = "refresh", priority = 4 },
    { key = "?", desc = "keys", action = "help", priority = 2 },
  }
  if core_marks() then
    table.remove(keys, 1)
  end
  return keys
end

--- Every key of the window as { key, what }: the legend drops entries when the window is narrow,
--- so this is where all of them are. Includes the keys the core owns.
--- @return { [1]: string, [2]: string }[]
function M.help_rows()
  local rows = {
    { "j/k gg G C-d C-u", "move" },
    { "/ n N", "search (jumps to a match; a, m and x do not follow it)" },
    { "s S", "sort: each column up, then down, then tree order; S reverses" },
    { "1-4 [ ]", "views" },
  }
  if core_tree() then
    rows[#rows + 1] = { "⇥ za l h zR zM", "fold the process tree under the row (open, close, all)" }
  else
    rows[#rows + 1] = { "⏎", "fold or unfold the process tree under the row" }
  end
  if core_marks() then
    rows[#rows + 1] = { "␣", "mark the row (the editor you are in cannot be marked)" }
  end
  rows[#rows + 1] = free_keys() and { "C-f C-b", "scroll the preview pane" }
    or { "p", "show or hide the preview pane; C-f / C-b scroll it" }
  for _, k in ipairs(M.keys()) do
    if k.action ~= "help" then
      rows[#rows + 1] = { k.key == "<Space>" and "␣" or k.key, HELP[k.action] or k.desc }
    end
  end
  rows[#rows + 1] = { "q", "close" }
  return rows
end

local function open_files(pid)
  local out = {}
  local dir = ("/proc/%d/fd"):format(pid)
  local h = vim.uv.fs_scandir(dir)
  while h and #out < 12 do
    local name = vim.uv.fs_scandir_next(h)
    if not name then
      break
    end
    local target = vim.uv.fs_readlink(dir .. "/" .. name)
    if target and target:sub(1, 1) == "/" and not target:find "^/dev/" and not target:find "^/proc/" then
      out[#out + 1] = view.display_path(target, vim.env.HOME, 70)
    end
  end
  return out
end

--- The table rows of one view, using what this core can do. Pure given its inputs, so a test
--- draws the same rows the window sends.
--- @param state NvimProcMgrState
--- @param v string
--- @param o { home: string|nil, now_ms: number|nil, grace_ms: number|nil, is_new: fun(id: string): boolean|nil }
function M.rows(state, v, o)
  local tree = core_tree() and v ~= "marked"
  return view.rows(
    state,
    model.visible(state, v, { all_open = tree }),
    vim.tbl_extend("force", o, {
      cell_hl = feat "table_cell_hl",
      tree = tree,
      marks = core_marks() and "core" or nil,
    })
  )
end

local function rows_of(v)
  return M.rows(W.s.state, v, {
    home = vim.env.HOME,
    now_ms = session.now_ms(),
    grace_ms = config.get().term_grace_ms,
    -- a parent starts open the first time the core sees it; a fold the user made is theirs after
    is_new = function(id)
      local key = v .. ":" .. id
      if W.sent[key] then
        return false
      end
      W.sent[key] = true
      return true
    end,
  })
end

--- The marked ids in the order the core shows them (by pid).
local function mark_ids()
  local ids = vim.tbl_keys(W.s.state.marks)
  table.sort(ids, function(a, b)
    return (tonumber(a) or 0) < (tonumber(b) or 0)
  end)
  return ids
end

--- A short digest of what one tab would show, to tell whether it changed since the last send.
--- @return string|nil nil when it cannot be told (then the tab is sent)
local function digest(tab)
  local ok, text = pcall(vim.json.encode, tab)
  return ok and vim.fn.sha256(text) or nil
end

--- Keep only the `sent` keys (the parents the core has seen open) of processes still listed.
local function prune_sent()
  local live = {}
  for _, v in ipairs(config.VIEWS) do
    for id in pairs(W.s.state.forest and W.s.state.forest.by_id or {}) do
      live[v .. ":" .. id] = true
    end
  end
  for key in pairs(W.sent) do
    if not live[key] then
      W.sent[key] = nil
    end
  end
end

--- Send fresh rows (and the title) to the tabs that changed; `cursor` moves the active tab's cursor.
--- A tab whose rows are the same as the last time is not sent again: the window repaints and the
--- host keeps a copy of every row sent, so a refresh that changed nothing costs nothing.
--- @param cursor string|nil
--- @param force boolean|nil send every tab even when unchanged
local function push(cursor, force)
  if not (W and W.handle:is_open()) then
    return
  end
  local state = W.s.state
  if state.error and not state.forest then
    return W.handle:busy(tostring(state.error))
  end
  W.handle:idle()
  if state.forest then
    prune_sent()
  end
  local tabs = {}
  for _, v in ipairs(config.VIEWS) do
    local tab = { rows = rows_of(v), marks = core_marks() and mark_ids() or nil }
    local d = digest(tab)
    if force or not d or W.digest[v] ~= d then
      W.digest[v] = d
      tabs[v] = tab
    end
  end
  if cursor then
    tabs[W.view] = tabs[W.view] or {}
    tabs[W.view].cursor = cursor
  end
  local title = view.title(model.counts(state), W.s.paused)
  if next(tabs) == nil and title == W.title then
    return
  end
  W.title = title
  W.handle:update { title = title, tabs = tabs }
end

local function set_state(state, cursor)
  W.s.state = state
  push(cursor)
end

--- The row after `id` in the active view, for the mark-and-step-down habit.
local function next_id(id)
  local rows = model.visible(W.s.state, W.view)
  for i, r in ipairs(rows) do
    if r.node.id == id and rows[i + 1] then
      return rows[i + 1].node.id
    end
  end
end

local function on_preview(row, cb)
  local state = W.s.state
  local node = state.forest and state.forest.by_id[row.id]
  if not (node and node.pid) then
    return cb(nil, "A heading: its processes are listed below it")
  end
  local info = state.info[row.id]
  local base = {
    now = os.time(),
    home = vim.env.HOME,
    hint = preview.kill_hint(model.plan(state, "term", row.id), model.plan(state, "kill_tree", row.id)),
  }
  local sock = info.kind ~= "zombie" and peek.socket_of(node.pid, node.proc.args) or nil
  if not sock then
    base.files = info.kind ~= "zombie" and open_files(node.pid) or {}
    return cb(preview.lines(node, info, base))
  end
  base.socket = sock
  peek.look(sock, { timeout_ms = config.get().peek_timeout_ms }, function(p, err)
    base.peek, base.peek_err = p, err
    base.loading = err == peek.SUPERSEDED or nil
    cb(preview.lines(node, info, base))
  end)
end

--- Pick what "Mark by…" adds.
local function mark_by(ctx)
  local state = W.s.state
  local query = (ctx.query or ""):lower()
  local function by_filter(node, info)
    return query ~= "" and view.row_text(node, info):lower():find(query, 1, true) ~= nil
  end
  local function count(how, arg)
    return tostring(model.count_by(state, how, arg))
  end
  local rows = {
    { id = "orphans", label = "orphans", hint = count "orphans" .. " · parent is init, no UI attached" },
    { id = "stale", label = "stale", hint = count "stale" .. " · deleted cwd, or idle past the limit" },
    { id = "deleted", label = "deleted cwd", hint = count "deleted" },
    { id = "older", label = "older than…", hint = "asks how old" },
    { id = "project", label = "this project", hint = count "project" },
    {
      id = "filter",
      label = "matching the filter",
      hint = query ~= "" and (count("filter", by_filter) .. " · /" .. ctx.query) or "press / first, then m",
    },
  }
  local function add(how, arg)
    local next_state, n = model.mark_by(W.s.state, how, arg)
    set_state(next_state)
    notify.say(
      n == 0 and "Nothing new to mark" or ("Marked %d process%s"):format(n, n == 1 and "" or "es"),
      n == 0 and "info" or "ok"
    )
  end
  require("opentui.ui").list {
    parent = true,
    id = M.ID .. ".markby",
    title = "Mark by…",
    esc = "close",
    sections = { { id = "by", title = "Add to the marks", rows = rows } },
    on_select = function(row)
      if not row then
        return
      end
      if row.id == "older" then
        vim.schedule(function()
          require("opentui.ui").input {
            parent = true,
            title = "Older than",
            prompt = "2d  6h  90m",
            default = "1d",
            validate = function(text)
              if not view.parse_age(text) then
                return "Use a number and a unit: 2d, 6h, 90m"
              end
            end,
            on_submit = function(text)
              local sec = text and view.parse_age(text)
              if sec then
                add("older", sec)
              end
            end,
          }
        end)
      elseif row.id == "filter" then
        if query == "" then
          return notify.say("No filter yet: press / and type, then m", "info")
        end
        add("filter", by_filter)
      else
        add(row.id)
      end
    end,
  }
end

--- Leave the window, then do `fn` on the next tick: a window that is open during its own action
--- fights the thing the action opens.
local function leave_then(fn)
  W.handle:close()
  vim.schedule(fn)
end

local function node_of(ctx)
  local state = W.s.state
  return ctx.row and state.forest and state.forest.by_id[ctx.row.id] or nil
end

local ACTIONS = {}

--- The user pressed `␣` in the core: its list of marks is a request. Rows that may not be marked
--- are refused and the core is sent the list we kept.
function ACTIONS.marks(ctx)
  local state, refused, why = model.set_marks(W.s.state, ctx.marked or {})
  W.s.state = state
  if #refused > 0 then
    notify.say(why or "Cannot mark that row", "warn")
  end
  push()
end

function ACTIONS.mark(ctx)
  if not ctx.row then
    return
  end
  local state, changed, why = model.toggle_mark(W.s.state, ctx.row.id)
  if not changed then
    return notify.say(why or "Cannot mark that row", "warn")
  end
  set_state(state, next_id(ctx.row.id))
end

function ACTIONS.range(ctx)
  if not ctx.row then
    return
  end
  if not W.anchor then
    W.anchor = ctx.row.id
    return notify.say("Range starts here: move, then V again", "info")
  end
  local state, n = model.mark_range(W.s.state, W.view, W.anchor, ctx.row.id)
  W.anchor = nil
  set_state(state)
  notify.say(("Marked %d process%s"):format(n, n == 1 and "" or "es"), n > 0 and "ok" or "info")
end

function ACTIONS.all()
  local state, n = model.mark_all(W.s.state, W.view)
  set_state(state)
  notify.say(("Marked %d process%s"):format(n, n == 1 and "" or "es"), n > 0 and "ok" or "info")
end

function ACTIONS.clear()
  W.anchor = nil
  set_state(model.clear_marks(W.s.state))
end

ACTIONS.markby = mark_by

function ACTIONS.help()
  local rows = {}
  for i, r in ipairs(M.help_rows()) do
    rows[i] = { id = tostring(i), lhs = r[1], label = r[2] }
  end
  require("opentui.ui").list {
    parent = true,
    id = M.ID .. ".keys",
    title = "nvim processes: keys",
    esc = "close",
    sections = { { id = "keys", title = "Every key", rows = rows } },
  }
end

function ACTIONS.term(ctx)
  kill.run(W.s, "term", ctx.row and ctx.row.id, function(on)
    W.hold = on
  end)
end

function ACTIONS.kill_tree(ctx)
  kill.run(W.s, "kill_tree", ctx.row and ctx.row.id, function(on)
    W.hold = on
  end)
end

local function fold(how)
  return function(ctx)
    if not ctx.row then
      return
    end
    local state, focus = model.fold(W.s.state, ctx.row.id, how)
    set_state(state, focus)
  end
end

function ACTIONS.pause()
  W.s.paused = not W.s.paused
  push()
  notify.say(W.s.paused and "Paused: rows will not move (P resumes)" or "Refreshing again", "info")
end

function ACTIONS.refresh()
  W.digest = {} -- `r` repaints every tab, whatever the last send was
  session.refresh(W.s)
end

function ACTIONS.yank_pid(ctx)
  local node = node_of(ctx)
  if node and node.pid then
    vim.fn.setreg("+", tostring(node.pid))
    vim.fn.setreg('"', tostring(node.pid))
    notify.say("Yanked " .. node.pid, "ok")
  end
end

function ACTIONS.yank_cmd(ctx)
  local node = node_of(ctx)
  if node and node.proc then
    vim.fn.setreg("+", node.proc.args)
    vim.fn.setreg('"', node.proc.args)
    notify.say("Yanked the command line of " .. node.pid, "ok")
  end
end

function ACTIONS.cwd(ctx)
  local node = node_of(ctx)
  local cwd = node and node.cwd
  if not cwd then
    return notify.say("No working directory known for that row", "warn")
  end
  if cwd:sub(-10) == " (deleted)" then
    return notify.say("That directory no longer exists", "warn")
  end
  leave_then(function()
    vim.cmd.tabnew()
    vim.cmd.tcd(vim.fn.fnameescape(cwd))
    vim.cmd.edit(vim.fn.fnameescape(cwd))
  end)
end

function ACTIONS.attach(ctx)
  local node = node_of(ctx)
  if not (node and node.pid) then
    return
  end
  local info = W.s.state.info[node.id]
  if info.protected then
    return notify.say("That is the editor you are in", "warn")
  end
  local sock = peek.socket_of(node.pid, node.proc.args)
  if not sock then
    return notify.say(
      { "No RPC socket found for " .. node.pid, "Start an nvim with --listen to be able to attach to it" },
      "warn"
    )
  end
  leave_then(function()
    vim.cmd.tabnew()
    vim.fn.jobstart({ vim.v.progpath, "--server", sock, "--remote-ui" }, { term = true })
    vim.cmd.startinsert()
  end)
end

local function dispatch(action, ctx)
  local fn = ACTIONS[action]
  if fn and W then
    fn(ctx)
  end
end

--- The `ui.tabs` spec. Pure given the config, so a test can draw it headless.
--- @param opts { active: string|nil, rows: table<string, table[]|"loading">|nil, columns: integer|nil }|nil
function M.build_spec(opts)
  opts = opts or {}
  local cfg = config.get()
  local keys = M.keys()
  local tabs = {}
  for _, v in ipairs(config.VIEWS) do
    tabs[#tabs + 1] = {
      id = v,
      title = view.TITLES[v],
      spec = {
        columns = view.columns(cfg.memory, { mark = not core_marks() }),
        rows = opts.rows and opts.rows[v] or "loading",
        search = true,
        multi = core_marks() or nil,
        on_marks = core_marks() and function(marked, ctx)
          dispatch("marks", { marked = marked, row = ctx and ctx.row, tab = ctx and ctx.tab })
        end or nil,
        free_keys = free_keys() and { "p", "g" } or nil,
        empty = EMPTY[v],
        keys = keys,
        preview = {
          position = config.pane_position(cfg.preview.position, opts.columns or vim.o.columns),
          size = cfg.preview.size,
          on_preview = on_preview,
        },
        on_select = not core_tree() and function(row, ctx)
          if row then
            dispatch("fold_toggle", ctx)
          end
        end or nil,
        on_action = dispatch,
      },
    }
  end
  return {
    id = M.ID,
    title = "nvim processes",
    active = opts.active or "all",
    tabs = tabs,
    on_tab = function(id)
      if W then
        W.view = id
      end
    end,
    on_close = function()
      M.stop()
    end,
  }
end

ACTIONS.fold_toggle = fold "toggle"

local function start_timer()
  local ms = config.get().refresh_ms
  if ms <= 0 or W.timer then
    return
  end
  W.timer = vim.uv.new_timer()
  W.timer:start(
    ms,
    ms,
    vim.schedule_wrap(function()
      if W and not W.s.paused and not W.hold then
        session.refresh(W.s)
      end
    end)
  )
end

--- Close the sampler and forget the window.
function M.stop()
  if not W then
    return
  end
  W.s.alive = false
  peek.cancel_all()
  if W.timer then
    W.timer:stop()
    W.timer:close()
  end
  W = nil
end

--- @return table|nil handle of the open window
function M.handle()
  return W and W.handle:is_open() and W.handle or nil
end

--- @param active string|nil one of config.VIEWS
--- @return table|nil handle
function M.open(active)
  local config_views = config.VIEWS
  active = vim.tbl_contains(config_views, active or "") and active or "all"
  local ok_core, core = pcall(require, "opentui.ui")
  if not ok_core then
    notify.say(
      "nvim-proc-mgr needs hosua/opentui.nvim (add it to the plugin's dependencies): " .. tostring(core),
      "error"
    )
    return nil
  end
  local ok, why = require("nvim-proc-mgr.procs.collect").supported()
  if not ok then
    notify.say(why, "error")
    return nil
  end
  if W and W.handle:is_open() then
    W.handle:select_tab(active)
    W.view = active
    W.handle:focus()
    return W.handle
  end
  local project = vim.fn.getcwd()
  local s = session.new(project)
  W = { s = s, view = active, hold = false, sent = {}, digest = {} }
  s.on_change = function()
    push()
  end
  local created, handle = pcall(core.tabs, M.build_spec { active = active })
  if not created then
    W = nil
    notify.say("Cannot open the window: " .. tostring(handle), "error")
    return nil
  end
  W.handle = handle
  handle:busy "Reading processes…"
  session.refresh(s)
  start_timer()
  return handle
end

function M.close()
  local h = M.handle()
  if h then
    h:close()
  end
end

--- For tests.
M._actions = ACTIONS

--- For tests.
function M._window()
  return W
end

return M
