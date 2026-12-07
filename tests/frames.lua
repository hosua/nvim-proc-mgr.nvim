--- Draw a window headless with the core's host (`opentui-nvim host --script`): one character frame
--- per step, no terminal. Specs are built from plain fixtures (no disk, no clock), so a frame only
--- changes when the window does. `UPDATE_SNAPSHOTS=1 make test` rewrites the files.
local M = {}

local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
M.THEME = root .. "/tests/fixtures/theme_dark.json"
M.DIR = root .. "/tests/snapshots"

--- The host binary of the core under test, or nil.
function M.binary()
  local core = vim.g.nvim_proc_mgr_opentui
  local bin = core and (core .. "/bin/opentui-nvim")
  if bin and vim.fn.executable(bin) == 1 then
    return bin
  end
end

--- Run `steps` over a spec of any kind and return the frames by name and the effects.
--- @param kind "tabs"|"confirm"
--- @param spec table
--- @param steps table[] host script steps ({ key = "j" }, { frame = "name" }, ...)
--- @param size string "WxH"
--- @return table<string, string> frames, table effects
function M.run(kind, spec, steps, size)
  local norm = kind == "tabs" and require("opentui.pane").normalize("tabs", spec)
    or require("opentui.dialog").normalize(kind, spec)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile({ vim.json.encode(require("opentui.ui").wire(norm)) }, dir .. "/spec.json")
  vim.fn.writefile({ vim.json.encode(vim.list_extend({ { wait = "idle" } }, steps)) }, dir .. "/script.json")
  local res = vim
    .system({
      M.binary(),
      "host",
      "--spec=" .. dir .. "/spec.json",
      "--theme=" .. M.THEME,
      "--script=" .. dir .. "/script.json",
      "--frames=" .. dir .. "/frames",
      "--size=" .. size,
    }, { text = true })
    :wait(30000)
  if res.code ~= 0 then
    error("host failed: " .. tostring(res.stderr))
  end
  local frames = {}
  for _, s in ipairs(steps) do
    if s.frame then
      frames[s.frame] = table.concat(vim.fn.readfile(dir .. "/frames/" .. s.frame .. ".txt"), "\n")
    end
  end
  local effects = vim.json.decode(table.concat(vim.fn.readfile(dir .. "/frames/effects.json"), "\n"))
  vim.fn.delete(dir, "rf")
  return frames, effects
end

--- The commit of the core the snapshots were drawn with (tests/snapshots/CORE), and the one under test.
--- A different core draws different chrome, so snapshots are only compared against the pinned one;
--- the structural assertions in frames_spec run against any core.
function M.core_commit()
  local res = vim
    .system({ "git", "-C", vim.g.nvim_proc_mgr_opentui, "rev-parse", "--short=7", "HEAD" }, { text = true })
    :wait()
  return res.code == 0 and vim.trim(res.stdout) or "unknown"
end

function M.pinned()
  local f = M.DIR .. "/CORE"
  local want = vim.fn.filereadable(f) == 1 and vim.trim(vim.fn.readfile(f)[1]) or nil
  if vim.env.UPDATE_SNAPSHOTS == "1" then
    vim.fn.mkdir(M.DIR, "p")
    vim.fn.writefile({ M.core_commit() }, f)
    return true
  end
  return want ~= nil and want == M.core_commit()
end

--- Compare a frame with tests/snapshots/<name>.txt; UPDATE_SNAPSHOTS=1 writes it.
--- @return boolean same, string|nil diff
function M.compare(name, frame)
  if not M.pinned() then
    return true -- a different core: chrome differs, see core_commit
  end
  local path = M.DIR .. "/" .. name .. ".txt"
  local text = frame:gsub("%s+\n", "\n"):gsub("%s+$", "") .. "\n"
  if vim.env.UPDATE_SNAPSHOTS == "1" then
    vim.fn.mkdir(M.DIR, "p")
    vim.fn.writefile(vim.split(text, "\n", { plain = true, trimempty = true }), path)
    return true
  end
  if vim.fn.filereadable(path) == 0 then
    return false, "no snapshot " .. path .. " (UPDATE_SNAPSHOTS=1 writes it)"
  end
  local want = table.concat(vim.fn.readfile(path), "\n") .. "\n"
  if want == text then
    return true
  end
  return false, ("snapshot %s differs\n--- want\n%s--- got\n%s"):format(name, want, text)
end

--- The window's spec over a scenario: the rows of every view, no disk.
--- @param name "empty"|"one"|"many"|"marked"|"stale"
--- @return table spec, table state
function M.window(name, columns)
  local fx = require "fixture_proc_root"
  local kind = require "nvim-proc-mgr.procs.kind"
  local model = require "nvim-proc-mgr.model"
  local view = require "nvim-proc-mgr.view"
  local ui = require "nvim-proc-mgr.ui"
  local state = model.new { project = "/tmp" }
  if name ~= "empty" then
    local procs = fx.scenarios()
    if name == "one" then
      procs = { procs[1], procs[2], procs[3] }
    end
    local forest = fx.forest(procs, { own_pid = 301 })
    state = model.set_sample(state, forest, kind.annotate(forest, { own_pid = 301, stale_after = 6 * 3600, gui = {} }))
    if name == "marked" then
      state = model.toggle_mark(model.toggle_mark(state, "400"), "500")
    end
  end
  local rows = {}
  for _, v in ipairs(require("nvim-proc-mgr.config").VIEWS) do
    rows[v] = ui.rows(state, v, {
      home = "/srv/u",
      now_ms = 0,
      is_new = function()
        return true
      end,
    })
  end
  local spec = ui.build_spec { rows = rows, columns = columns or 200 }
  spec.title = view.title(model.counts(state), false)
  return spec, state
end

return M
