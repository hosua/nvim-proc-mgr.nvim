# nvim-proc-mgr.nvim

Process manager for Neovim instances: inspect, mark and kill nvim processes

## Install

Private repo: lazy.nvim loads the local checkout, and only clones from
GitHub (which needs `gh auth setup-git`) when the checkout is missing.

```lua
-- lua/configs/lazy.lua
dev = { path = "~/dev", fallback = true },

-- lua/plugins/nvim-proc-mgr.lua
return { { "hosua/nvim-proc-mgr.nvim", dev = true, cmd = { "NvimProcMgr" }, opts = {} } }
```

## Commands

| Command | What it does |
|---|---|

## Default keymaps

None are installed unless `keymaps = true`. Suggested:

| Key | Command |
|---|---|

## Configuration

Every option, with its default:

```lua
require("nvim-proc-mgr").setup {
  notify = true,
}
```

## Health

`:checkhealth nvim-proc-mgr`

## Development

```bash
make test         # headless unit tests, no dependencies
make integration  # against a throwaway XDG tree
make check        # stylua --check
```
