--- Send a signal to a list of processes, each checked first against the
--- start time we sampled, so a pid the kernel has since handed to some other
--- process is skipped instead of killed. A target with no sampled start time is refused, not
--- signalled unchecked. A protected pid (the editor we are
--- typing in and everything that would take it down) is refused here too, so
--- a bug in a caller cannot reach it.
local parse = require "nvim-proc-mgr.procs.parse"

local M = {}

local function start_of(pid, root)
  local f = io.open(("%s/%d/stat"):format(root, pid), "r")
  if not f then
    return nil
  end
  local text = f:read "*a"
  f:close()
  local st = parse.stat(text)
  return st and st.start
end

--- @param targets { pid: integer, start: integer|nil }[]
--- @param sig "sigterm"|"sigkill"
--- @param opts { protect: table<integer, boolean>|nil, proc_root: string|nil, kill: fun(pid: integer, sig: string): integer|nil, string|nil, string|nil }|nil
--- @return { sent: integer[], gone: integer[], failed: { pid: integer, err: string }[] }
function M.send(targets, sig, opts)
  opts = opts or {}
  local root, kill = opts.proc_root or "/proc", opts.kill or vim.uv.kill
  local res = { sent = {}, gone = {}, failed = {} }
  for _, t in ipairs(targets) do
    local now = start_of(t.pid, root)
    if opts.protect and opts.protect[t.pid] then
      table.insert(res.failed, { pid = t.pid, err = "this editor, or a process it depends on: not signalled" })
    elseif not now then
      table.insert(res.gone, t.pid)
    elseif not t.start then
      table.insert(res.failed, {
        pid = t.pid,
        err = "no start time was sampled for it, so it cannot be told from a later process with this pid",
      })
    elseif now ~= t.start then
      table.insert(res.failed, { pid = t.pid, err = "pid now belongs to another process, skipped" })
    else
      local ok, err, name = kill(t.pid, sig)
      if ok == 0 then
        table.insert(res.sent, t.pid)
      elseif name == "ESRCH" then
        table.insert(res.gone, t.pid)
      else
        table.insert(res.failed, { pid = t.pid, err = name or tostring(err) })
      end
    end
  end
  return res
end

return M
