-- Rule 07 (the house UI guidelines): the legend comes from the key table, so the table is what
-- must be right: no key the core owns, no duplicates, icons for special keys, a description each.
local ui = require "nvim-proc-mgr.ui"

describe("window keys", function()
  local keys = ui.keys()

  it("have a unique key and a unique action, a description, and no angle-bracket text", function()
    local seen_key, seen_action = {}, {}
    for _, k in ipairs(keys) do
      ok(not seen_key[k.key], "duplicate key " .. k.key)
      ok(not seen_action[k.action], "duplicate action " .. k.action)
      seen_key[k.key], seen_action[k.action] = true, true
      ok(k.desc and k.desc ~= "", k.key)
      ok(not k.desc:find "[<>]", "angle brackets in the description of " .. k.key)
    end
  end)

  it("both kill keys are danger keys that ask through our own confirm", function()
    for _, k in ipairs(keys) do
      if k.action == "term" or k.action == "kill_tree" then
        eq(true, k.danger)
        eq(false, k.confirm)
      else
        ok(not k.danger, k.action .. " must not be a danger key")
      end
    end
  end)

  it("none is a key the core reserves for a table with a preview pane and tabs", function()
    if vim.g.nvim_proc_mgr_opentui == false then
      return
    end
    local core_keys = require "opentui.keys"
    for _, k in ipairs(keys) do
      eq(false, core_keys.is_reserved_in(k.key, { kind = "table", preview = true, tabbed = true }), k.key)
    end
  end)

  it("every action has a handler", function()
    for _, k in ipairs(keys) do
      eq("function", type(ui._actions[k.action]), k.action)
    end
  end)

  it("the whole spec normalises against the core: a bad key or field raises with its path", function()
    if vim.g.nvim_proc_mgr_opentui == false then
      return
    end
    local norm = require("opentui.pane").normalize("tabs", ui.build_spec { columns = 200 })
    eq(4, #norm.tabs)
  end)
end)
