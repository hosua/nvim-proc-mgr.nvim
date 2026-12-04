local peek = require "nvim-proc-mgr.peek"

describe("peek.find_socket", function()
  local function glob_of(map)
    return function(pattern)
      return map[pattern] or {}
    end
  end
  it("finds the default socket that carries the pid", function()
    local sock = "/run/user/1000/nvim.me/AbC123/nvim.3057183.0"
    local got = peek.find_socket(3057183, "nvim --embed t.sh", {
      runtime_dir = "/run/user/1000",
      user = "me",
      glob = glob_of { ["/run/user/1000/nvim.me/*/nvim.3057183.*"] = { sock } },
    })
    eq(sock, got)
  end)
  it("falls back to /tmp without XDG_RUNTIME_DIR", function()
    local got = peek.find_socket(7, "nvim", {
      user = "me",
      glob = glob_of { ["/tmp/nvim.me/*/nvim.7.*"] = { "/tmp/nvim.me/x/nvim.7.0" } },
    })
    eq("/tmp/nvim.me/x/nvim.7.0", got)
  end)
  it("prefers --listen from the command line, in both spellings", function()
    local o = { user = "me", glob = glob_of {} }
    eq("/tmp/my.sock", peek.find_socket(7, "nvim --listen /tmp/my.sock a.lua", o))
    eq("127.0.0.1:6666", peek.find_socket(7, "nvim --listen=127.0.0.1:6666", o))
  end)
  it("nil when there is none, or when the user is unknown", function()
    eq(nil, peek.find_socket(7, "nvim --embed", { user = "me", glob = glob_of {} }))
    eq(nil, peek.find_socket(7, "nvim", { glob = glob_of {} }))
  end)
  it("takes the first of several, in a stable order", function()
    local got = peek.find_socket(7, "nvim", {
      user = "me",
      glob = glob_of { ["/tmp/nvim.me/*/nvim.7.*"] = { "/tmp/nvim.me/b/nvim.7.0", "/tmp/nvim.me/a/nvim.7.0" } },
    })
    eq("/tmp/nvim.me/a/nvim.7.0", got)
  end)
end)

describe("peek.decode", function()
  it("reads the child's JSON", function()
    local p = peek.decode '{"mode":"n","listed":2,"modified":1,"uis":0,"jobs":[],"messages":[]}'
    eq("n", p.mode)
    eq(1, p.modified)
  end)
  it("turns an error object or garbage into an error", function()
    eq("boom", select(2, peek.decode '{"error":"boom"}'))
    eq("no answer", select(2, peek.decode "not json"))
    eq("no answer", select(2, peek.decode ""))
  end)
end)
