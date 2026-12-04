-- The read-only peek against a throwaway `nvim --listen` this test starts, and only that one.
local real = vim.fn.expand "~/.local/share/nvim"
assert(not vim.startswith(vim.fn.stdpath "data", real), "refusing to run against real data")

local peek = require "nvim-proc-mgr.peek"

local function wait_for(fn, ms)
  ok(vim.wait(ms or 5000, fn, 20), "timed out")
end

describe("peek against a real nvim", function()
  local dir = tmpdir()
  local sock = dir .. "/target.sock"
  local job = vim.fn.jobstart({ "nvim", "--headless", "--clean", "-n", "--listen", sock }, { pty = false })
  local pid = vim.fn.jobpid(job)
  wait_for(function()
    return vim.uv.fs_stat(sock) ~= nil
  end)

  -- Make the target interesting through our own connection: a modified listed buffer and a message.
  local chan = vim.fn.sockconnect("pipe", sock, { rpc = true })
  vim.rpcrequest(
    chan,
    "nvim_exec2",
    "edit " .. dir .. "/notes.txt | call setline(1, 'x') | echo 'hello from the target'",
    {}
  )
  vim.rpcrequest(chan, "nvim_exec2", "echomsg 'a message'", {})

  local function look()
    local got, err, done
    peek.run(sock, { timeout_ms = 4000 }, function(p, e)
      got, err, done = p, e, true
    end)
    wait_for(function()
      return done
    end, 6000)
    return got, err
  end

  it("reports mode, buffers, modified buffers, jobs, UIs and messages", function()
    local p, err = look()
    ok(p, tostring(err))
    eq("n", p.mode)
    eq(1, p.listed)
    eq(1, p.modified)
    ok(p.modified_names[1]:find("notes.txt", 1, true), vim.inspect(p.modified_names))
    eq(0, p.uis)
    eq({}, p.jobs)
    eq(1, p.buffer.line)
    ok(vim.tbl_contains(p.messages, "a message"), vim.inspect(p.messages))
  end)

  it("a peek changes nothing: the buffer is still modified, still the same line", function()
    look()
    local mod = vim.rpcrequest(chan, "nvim_exec_lua", "return vim.bo.modified", {})
    eq(true, mod)
  end)

  it("sees a terminal job the target started", function()
    vim.rpcrequest(chan, "nvim_exec2", "terminal sleep 30", {})
    local p = look()
    eq(1, p.terminals)
    ok(#p.jobs >= 1)
  end)

  it("finds the socket of a pid from --listen in its command line", function()
    eq(
      sock,
      peek.find_socket(pid, "nvim --headless --listen " .. sock, {
        glob = function()
          return {}
        end,
      })
    )
  end)

  it("an address nobody listens on is an error, not a hang", function()
    local got, err, done
    peek.run(dir .. "/nobody.sock", { timeout_ms = 3000 }, function(p, e)
      got, err, done = p, e, true
    end)
    wait_for(function()
      return done
    end, 5000)
    eq(nil, got)
    ok(err and err ~= "", tostring(err))
  end)

  pcall(vim.fn.chanclose, chan)
  pcall(vim.fn.jobstop, job)
  vim.fn.jobwait({ job }, 2000)
end)
