-- Every dialog the process window opens over itself passes `parent`, so the core draws it inside
-- the window's own process instead of starting a second opentui-nvim process (~100M each).
-- The core's `ui` module is replaced by a recorder: this spec is about the spec we send.
local session = require "nvim-proc-mgr.session"

describe("windows over the process window are stacked", function()
  local calls, real_ui, real_collector

  local function recorder()
    local function opener(kind)
      return function(spec)
        calls[#calls + 1] = { kind = kind, spec = spec }
        return {
          is_open = function()
            return true
          end,
          close = function()
            if spec.on_close then
              spec.on_close "closed"
            end
          end,
          busy = function() end,
        }
      end
    end
    return {
      features = {},
      tabs = opener "tabs",
      list = opener "list",
      input = opener "input",
      confirm = opener "confirm",
      toast = function() end,
    }
  end

  local function last(kind)
    for i = #calls, 1, -1 do
      if calls[i].kind == kind then
        return calls[i].spec
      end
    end
  end

  local ui
  local function setup()
    calls = {}
    real_ui, real_collector = package.loaded["opentui.ui"], session.collector
    package.loaded["opentui.ui"] = recorder()
    session.collector = function() end
    ui = require "nvim-proc-mgr.ui"
    ok(ui.open "all", "the stubbed core opens the window")
  end
  local function teardown()
    ui.close()
    package.loaded["opentui.ui"], session.collector = real_ui, real_collector
  end

  it("the keys list", function()
    setup()
    ui._actions.help()
    local spec = last "list"
    teardown()
    eq(true, spec.parent)
    ok(spec.id:find("keys", 1, true), spec.id)
  end)

  it("Mark by… and its Older than input", function()
    setup()
    ui._actions.markby { query = "" }
    local menu = last "list"
    eq(true, menu.parent)
    menu.on_select { id = "older" }
    vim.wait(200, function()
      return last "input" ~= nil
    end)
    local input = last "input"
    teardown()
    ok(input, "the input opened")
    eq(true, input.parent)
    eq("Older than", input.title)
  end)

  it("the kill confirm", function()
    setup()
    local peek = require "nvim-proc-mgr.peek"
    local real_many = peek.many
    peek.many = function(_, _, cb)
      cb {}
    end
    local kill = require "nvim-proc-mgr.kill"
    local model = require "nvim-proc-mgr.model"
    local real_plan = model.plan
    model.plan = function()
      return { pids = { 1 }, nodes = {}, skipped = {}, protect = {} }
    end
    local view = require "nvim-proc-mgr.view"
    local real_lines = view.kill_lines
    view.kill_lines = function()
      return { "x" }
    end
    local s = ui._window().s
    kill.run(s, "term", nil)
    local spec = last "confirm"
    peek.many, model.plan, view.kill_lines = real_many, real_plan, real_lines
    teardown()
    ok(spec, "the confirm opened")
    eq(true, spec.parent)
    eq(true, spec.danger)
  end)
end)
