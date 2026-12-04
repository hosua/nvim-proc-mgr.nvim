local config = require "nvim-proc-mgr.config"

local function quiet(fn)
  local notify, seen = vim.notify, {}
  vim.notify = function(msg)
    seen[#seen + 1] = msg
  end
  local a, b = fn()
  vim.notify = notify
  return seen, a, b
end

describe("config", function()
  it("resolves defaults with no opts", function()
    local cfg, unknown = config.resolve()
    eq(config.defaults, cfg)
    eq({}, unknown)
  end)

  it("reports unknown keys instead of ignoring them, nested ones by their dotted path", function()
    local _, _, unknown = quiet(function()
      local _, u = config.resolve { notfy = false, preview = { sise = 1 } }
      return nil, u
    end)
    table.sort(unknown)
    eq({ "notfy", "preview.sise" }, unknown)
  end)

  it("does not mutate the defaults table", function()
    local before = vim.deepcopy(config.defaults)
    config.resolve { refresh_ms = 5, preview = { size = 0.3 } }
    eq(before, config.defaults)
  end)

  it("a bad value falls back to its default and says which option", function()
    local seen, cfg = quiet(function()
      return config.resolve { memory = "swap", refresh_ms = -1, preview = { position = "left" } }
    end)
    eq("pss", cfg.memory)
    eq(2000, cfg.refresh_ms)
    eq("auto", cfg.preview.position)
    eq(3, #seen)
    ok(seen[1]:find("memory must be", 1, true), seen[1])
  end)

  it("a gui list replaces the default list", function()
    local _, cfg = quiet(function()
      return config.resolve { gui = { "mygui" } }
    end)
    eq({ "mygui" }, cfg.gui)
  end)

  it("the pane goes right on a wide editor and below on a narrow one, unless told", function()
    eq("right", config.pane_position("auto", 200))
    eq("bottom", config.pane_position("auto", 80))
    eq("right", config.pane_position("right", 80))
    eq("bottom", config.pane_position("bottom", 200))
  end)

  it("knows the four views", function()
    eq({ "all", "project", "orphans", "marked" }, config.VIEWS)
    eq(true, config.is_view "orphans")
    eq(false, config.is_view "everything")
  end)
end)
