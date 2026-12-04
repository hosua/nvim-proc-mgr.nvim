--- Builds a fake /proc on disk plus the `ps` text for it, so the collector runs against a tree
--- that never changes. One process per scenario; `S.expect` names what each one must come out as.
local M = {}

--- ps line in the exact layout parse.PS_ARGS prints.
local function ps_line(p)
  return ("%7d %7d %7d %4d %8d %8d %-32s %-16s %s"):format(
    p.pid,
    p.ppid,
    p.rss,
    p.threads or 1,
    p.cputime or 0,
    p.elapsed or 100,
    p.user or (vim.uv.os_get_passwd() or {}).username or "tester",
    p.comm or "nvim",
    p.args
  )
end

--- /proc/<pid>/stat: state, ppid, tty, utime+stime ticks, start ticks.
local function stat_line(p)
  local f = {}
  for i = 1, 40 do
    f[i] = "0"
  end
  f[1], f[2], f[5] = p.state or "S", tostring(p.ppid), tostring(p.tty or 0)
  f[12], f[13], f[20] = tostring(p.ticks or 0), "0", tostring(p.start or 1000 + p.pid)
  return ("%d (%s) %s"):format(p.pid, p.comm or "nvim", table.concat(f, " "))
end

--- @param procs table[] { pid, ppid, rss, args, comm, tty, state, start, ticks, cwd, pss, gone }
--- @return string root, string ps_path
function M.build(dir, procs)
  vim.fn.mkdir(dir .. "/proc", "p")
  local lines = {}
  for _, p in ipairs(procs) do
    lines[#lines + 1] = ps_line(p)
    if not p.gone then
      local d = ("%s/proc/%d"):format(dir, p.pid)
      vim.fn.mkdir(d, "p")
      vim.fn.writefile({ stat_line(p) }, d .. "/stat")
      if p.state ~= "Z" then
        vim.fn.writefile(
          { ("Rss: %d kB"):format(p.rss), ("Pss: %d kB"):format(p.pss or p.rss), "Swap: 0 kB" },
          d .. "/smaps_rollup"
        )
        if p.cwd then
          vim.uv.fs_symlink(p.cwd, d .. "/cwd")
        end
      end
    end
  end
  vim.fn.writefile(lines, dir .. "/ps.txt")
  return dir .. "/proc", dir .. "/ps.txt"
end

--- The scenarios: a plain TUI nvim, an embed pair, an orphan, a deleted cwd and a zombie.
function M.scenarios()
  return {
    { pid = 1, ppid = 0, rss = 12000, comm = "systemd", args = "/sbin/init" },
    { pid = 100, ppid = 1, rss = 5000, comm = "bash", args = "-bash" },
    -- plain: a TUI nvim in a live directory
    { pid = 200, ppid = 100, rss = 3000, tty = 34816, args = "nvim a.lua", cwd = "/tmp", elapsed = 7200 },
    -- embed pair: the client above and its --embed server
    { pid = 300, ppid = 100, rss = 3000, tty = 34817, args = "nvim", cwd = "/tmp" },
    { pid = 301, ppid = 300, rss = 90000, args = "nvim --embed", cwd = "/tmp", pss = 40000 },
    -- orphan: --embed server whose parent is init, no terminal
    { pid = 400, ppid = 1, rss = 70000, args = "nvim --embed t.sh", cwd = "/tmp", elapsed = 3600 },
    -- deleted cwd: readlink says "(deleted)"
    { pid = 500, ppid = 100, rss = 50000, args = "nvim --headless x.lua", cwd = "/tmp/gone/proj (deleted)" },
    -- zombie: no smaps, no cwd
    { pid = 600, ppid = 100, rss = 0, state = "Z", args = "[nvim] <defunct>" },
  }
end

--- Run the collector over a fixture /proc and wait for its callback. Needs a tmpdir() from the harness.
--- @return table|nil sample, string|nil err
function M.collect(procs, extra)
  local root, ps = M.build(tmpdir(), procs or M.scenarios())
  local got, err
  require("nvim-proc-mgr.procs.collect").run(
    vim.tbl_extend("force", { proc_root = root, ps_argv = { "cat", ps }, memory = "pss" }, extra or {}),
    function(s, e)
      got, err = s, e
    end
  )
  assert(
    vim.wait(5000, function()
      return got ~= nil or err ~= nil
    end, 10),
    "collector timed out"
  )
  return got, err
end

--- The forest of a fixture, built the way the window builds it.
function M.forest(procs, tree_opts, extra)
  local s = assert(M.collect(procs, extra))
  return require("nvim-proc-mgr.procs.tree").build(s, vim.tbl_extend("force", { memory = "pss" }, tree_opts or {})), s
end

return M
