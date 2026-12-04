--- Config: defaults, validation, and the resolved table the rest of the
--- plugin reads. The defaults table below IS the README's config section;
--- keep the two identical.
local M = {}

--- @class NvimProcMgrConfig
M.defaults = {
  -- Milliseconds between samples while the window is open. 0 = only `r` refreshes.
  refresh_ms = 2000,
  -- "pss" (proportional set size, what a process really costs) or "rss".
  memory = "pss",
  -- An nvim with no terminal attached that has used no CPU for this many seconds is `stale`.
  stale_after = 6 * 3600,
  -- Rows still alive this many milliseconds after SIGTERM turn `warn`; the legend already offers X.
  term_grace_ms = 3000,
  -- Gather language servers left behind by a dead nvim (found by their mason path) under one row.
  lsp_orphans = true,
  -- Process names that count as a GUI: an `nvim --embed` under one of them has a UI attached.
  gui = { "neovide", "nvim-qt", "nvui", "goneovim", "fvim", "vv", "nvim-gtk" },
  -- How long the read-only RPC peek of the preview may take before it is given up.
  peek_timeout_ms = 1500,
  -- The preview pane: "right", "bottom" or "auto" (right when the editor is at least 120 columns
  -- wide, else bottom, so the table keeps its Kind and Command columns), and the fraction it takes.
  preview = { position = "auto", size = 0.45 },
  -- true installs <leader>sP for :NvimProcMgr. Off by default; the plugin sets no global key unasked.
  keymaps = false,
}

local VIEWS = { all = true, project = true, orphans = true, marked = true }
M.VIEWS = { "all", "project", "orphans", "marked" }

--- Where the pane goes for an editor `columns` wide.
--- @param position "right"|"bottom"|"auto"
--- @param columns integer
--- @return "right"|"bottom"
function M.pane_position(position, columns)
  if position == "auto" then
    return columns >= 120 and "right" or "bottom"
  end
  return position
end

local resolved

--- Collect "a.b.c" paths present in `user` but absent from `defaults`, so a
--- typo in the user's opts is reported instead of silently ignored.
local function unknown_keys(user, defaults, prefix, out)
  for k, v in pairs(user) do
    local path = prefix .. tostring(k)
    if defaults[k] == nil then
      out[#out + 1] = path
    elseif type(v) == "table" and type(defaults[k]) == "table" and not vim.islist(defaults[k]) then
      unknown_keys(v, defaults[k], path .. ".", out)
    end
  end
  return out
end

--- Replace a bad value by its default and say why. Returns the problems found.
local function validate(cfg)
  local problems = {}
  local function bad(path, want, v, default)
    problems[#problems + 1] = ("%s must be %s, got %s"):format(path, want, vim.inspect(v))
    return default
  end
  local d = M.defaults
  if cfg.memory ~= "pss" and cfg.memory ~= "rss" then
    cfg.memory = bad("memory", '"pss" or "rss"', cfg.memory, d.memory)
  end
  for _, k in ipairs { "refresh_ms", "stale_after", "term_grace_ms", "peek_timeout_ms" } do
    if type(cfg[k]) ~= "number" or cfg[k] < 0 then
      cfg[k] = bad(k, "a number >= 0", cfg[k], d[k])
    end
  end
  if type(cfg.lsp_orphans) ~= "boolean" then
    cfg.lsp_orphans = bad("lsp_orphans", "a boolean", cfg.lsp_orphans, d.lsp_orphans)
  end
  if type(cfg.keymaps) ~= "boolean" then
    cfg.keymaps = bad("keymaps", "a boolean", cfg.keymaps, d.keymaps)
  end
  if type(cfg.gui) ~= "table" or not vim.islist(cfg.gui) then
    cfg.gui = bad("gui", "a list of process names", cfg.gui, vim.deepcopy(d.gui))
  end
  local pv = cfg.preview
  if type(pv) ~= "table" or not vim.tbl_contains({ "right", "bottom", "auto" }, pv.position) then
    cfg.preview = bad("preview.position", '"right", "bottom" or "auto"', pv and pv.position, vim.deepcopy(d.preview))
  elseif type(pv.size) ~= "number" or pv.size < 0.2 or pv.size > 0.7 then
    pv.size = bad("preview.size", "a fraction from 0.2 to 0.7", pv.size, d.preview.size)
  end
  return problems
end

--- @param opts table|nil
--- @return NvimProcMgrConfig cfg, string[] unknown
function M.resolve(opts)
  opts = opts or {}
  local unknown = unknown_keys(opts, M.defaults, "", {})
  resolved = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts)
  if opts.gui ~= nil then
    resolved.gui = opts.gui -- a list replaces the default list, it is not merged into it
  end
  local problems = validate(resolved)
  if #unknown > 0 then
    vim.notify("nvim-proc-mgr: unknown config key(s): " .. table.concat(unknown, ", "), vim.log.levels.WARN)
  end
  for _, p in ipairs(problems) do
    vim.notify("nvim-proc-mgr: " .. p, vim.log.levels.WARN)
  end
  return resolved, unknown
end

--- @return NvimProcMgrConfig
function M.get()
  return resolved or M.resolve()
end

--- @param view string
--- @return boolean
function M.is_view(view)
  return VIEWS[view] == true
end

return M
