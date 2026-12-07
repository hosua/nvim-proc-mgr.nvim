-- Frame snapshots: the window drawn headless by the core's host for no processes, one, many,
-- marks and the confirm with its warnings. A change to a snapshot is a change to what the user
-- sees: review it, then `UPDATE_SNAPSHOTS=1 make test`.
local ui = require "nvim-proc-mgr.ui"
local frames = require "frames"

if not frames.binary() then
  print "frames_spec: opentui-nvim binary not found (build opentui.nvim, set OPENTUI_DIR), skipping"
  return
end

local SIZE = "140x24"
local ALL4 = {
  { frame = "all" },
  { key = "2" },
  { frame = "project" },
  { key = "3" },
  { frame = "orphans" },
  { key = "4" },
  { frame = "marked" },
}

local function check(name, shots)
  for tab, frame in pairs(shots) do
    local same, diff = frames.compare(("%s-%s"):format(name, tab), frame)
    ok(same, diff)
  end
end

describe("frames", function()
  for _, name in ipairs { "empty", "one", "many", "marked" } do
    it(name .. ": every view matches its snapshot", function()
      local spec = frames.window(name)
      local shots = frames.run("tabs", spec, ALL4, SIZE)
      check(name, shots)
    end)
  end

  it("the legend lists every key that does something and the views", function()
    local shots = frames.run("tabs", (frames.window "many"), { { frame = "all" } }, "200x24")
    for _, want in ipairs { "␣ mark", "x term", "X kill tree", "m mark by", "q close" } do
      ok(shots.all:find(want, 1, true), want .. "\n" .. shots.all)
    end
  end)

  it("the tab strip names the four views", function()
    local shots = frames.run("tabs", (frames.window "many"), { { frame = "all" } }, SIZE)
    for _, want in ipairs { "1 All", "2 This project", "3 Orphans and stale", "4 Marked" } do
      ok(shots.all:find(want, 1, true), want .. "\n" .. shots.all)
    end
  end)

  it("the empty Marked view says how to mark", function()
    local shots = frames.run("tabs", (frames.window "many"), { { key = "4" }, { frame = "m" } }, SIZE)
    ok(shots.m:find("Nothing marked", 1, true), shots.m)
  end)

  it("the keys reach Lua as actions: ␣ x X m", function()
    local _, effects = frames.run("tabs", (frames.window "many"), {
      { key = "space" },
      { key = "x" },
      { key = "X" },
      { key = "m" },
    }, SIZE)
    local actions = {}
    for _, e in ipairs(effects.effects) do
      actions[#actions + 1] = e.event and e.event.action
    end
    for _, want in ipairs { ui.feat "on_marks" and "marks" or "mark", "term", "kill_tree", "markby" } do
      ok(vim.tbl_contains(actions, want), want .. " in " .. vim.inspect(actions))
    end
  end)

  it("a narrow editor puts the pane below, so Kind and Command stay readable, and keeps q close", function()
    local shots = frames.run("tabs", (frames.window("many", 80)), { { frame = "narrow" } }, "78x24")
    ok(shots.narrow:find("q close", 1, true), shots.narrow)
    ok(shots.narrow:find("Kind", 1, true) and shots.narrow:find("Command", 1, true), shots.narrow)
    check("narrow", { all = shots.narrow })
  end)

  it("the kill confirm names the pids and warns per process, with No as the default", function()
    local model = require "nvim-proc-mgr.model"
    local view = require "nvim-proc-mgr.view"
    local _, state = frames.window "marked"
    local plan = model.plan(state, "kill_tree")
    local spec = {
      title = "Send SIGKILL?",
      danger = true,
      lines = view.kill_lines(plan, "kill_tree", {
        home = "/srv/u",
        info = state.info,
        peeks = { [400] = { modified = 2, uis = 0 } },
      }),
      choices = { { key = "y", label = "send SIGKILL" }, { key = "n", label = "keep", default = true } },
    }
    local shots, effects = frames.run("confirm", spec, { { frame = "confirm" }, { key = "return" } }, "90x16")
    check("confirm", { kill = shots.confirm })
    ok(shots.confirm:find("2 modified buffers will be lost", 1, true), shots.confirm)
    local answered
    for _, e in ipairs(effects.effects) do
      answered = e.event and e.event.value or answered
    end
    eq("n", answered, "⏎ takes the default, which is No")
  end)
end)
