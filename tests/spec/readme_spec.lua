-- The README is documentation that can rot: its config block must be the defaults, every command
-- and view must be named, every key of the window must be in the key table, and no home path.
local config = require "nvim-proc-mgr.config"

local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
local text = table.concat(vim.fn.readfile(root .. "/README.md"), "\n")

describe("README", function()
  it("its configuration block is config.defaults", function()
    local block = text:match "## Configuration\n\n```lua\n(.-)\n```"
    ok(block, "no config block")
    local chunk = assert(load("return " .. block))
    eq(config.defaults, chunk())
  end)

  it("names every subcommand", function()
    local commands = require "nvim-proc-mgr.commands"
    for name in pairs(commands.subcommands) do
      ok(text:find(name, 1, true), "subcommand " .. name .. " is not in the README")
    end
  end)

  it("names every view and every kind", function()
    for _, v in ipairs(config.VIEWS) do
      ok(text:find(v, 1, true), v)
    end
    for _, k in ipairs(require("nvim-proc-mgr.procs.kind").KINDS) do
      ok(text:find("`" .. k .. "`", 1, true), "kind " .. k)
    end
  end)

  it("documents every key of the window", function()
    local ui = require "nvim-proc-mgr.ui"
    for _, k in ipairs(ui.keys()) do
      local shown = k.key == "<Space>" and "␣" or k.key
      ok(text:find("`" .. shown .. "`", 1, true), "key " .. k.key .. " is not in the README")
    end
  end)

  it("has no home directory paths", function()
    ok(not text:find("/ho" .. "me/", 1, true))
    ok(not text:find(vim.env.HOME, 1, true))
  end)
end)
