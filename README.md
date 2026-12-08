# nvim-proc-mgr.nvim

A process manager for Neovim instances. See every `nvim` on the machine, look inside one before
you decide, then kill one or many. It was session-mgr's Processes tab and has outgrown it.

One window on the [OpenTUI core](https://github.com/hosua/opentui.nvim): four views as tabs, a
process table with a preview pane beside it.

The dialogs that open over it (the kill confirm, `m` Mark by… with its Older than input, and the
`?` key list) are stacked windows: the core draws them inside the table's own `opentui-nvim`
process instead of starting a second one (about 100M each). On a core without `parent` they open
as windows of their own, as before.

## Install

Private repo: lazy.nvim loads the local checkout, and only clones from GitHub (which needs
`gh auth setup-git`) when the checkout is missing.

```lua
-- lua/plugins/nvim-proc-mgr.lua
return {
  {
    "hosua/nvim-proc-mgr.nvim",
    dev = true,
    dependencies = {
      "nvim-lua/plenary.nvim",
      { "hosua/opentui.nvim", dev = true, lazy = true },
      { "hosua/popup.nvim", dev = true, lazy = true },
    },
    cmd = { "NvimProcMgr" },
    opts = {},
  },
}
```

Linux only for now: it reads `/proc` and runs `ps` (procps-ng). Only your own processes are listed.

## Commands

| Command | What it does |
|---|---|
| `:NvimProcMgr` | open the window on the All view |
| `:NvimProcMgr all` / `project` / `orphans` / `marked` | open it on that view |
| `:NvimProcMgr kill-orphans` | SIGTERM every orphan, after the same confirm; no window |
| `:NvimProcMgr close` | close the window (the escape hatch of a modal window) |

## Default keymaps

None are installed unless `keymaps = true`, which maps `<leader>sP` to `:NvimProcMgr`. In a config
that keeps its maps in one file:

```lua
map("n", "<leader>sP", "<cmd>NvimProcMgr<cr>", { desc = "nvim processes (inspect, kill)" })
```

## The window

Views, picked with `1`-`4` (or `[` and `]`):

- **All**: every nvim, as a tree: a TUI client, its `--embed` server and the language servers and
  jobs below it. Biggest tree first.
- **This project**: processes whose working directory is inside the directory you opened it from.
- **Orphans and stale**: what is worth cleaning up.
- **Marked**: what the next kill would hit.

The title says how many processes there are, their memory, and what is marked.

### Kinds

| Kind | Meaning | Colour |
|---|---|---|
| `this` | the instance you are in (the TUI client and its server). Cannot be marked or killed from here | ok |
| `ui` | a terminal or a GUI is attached | text |
| `embed` | `--embed` under a UI or a plugin host | muted |
| `headless` | `--headless`, `-l` or `-es`, usually a script or a test | text |
| `job` | not an nvim: a language server or a job one started | muted |
| `orphan` | parent is init (or a systemd user manager) and no UI is attached | warn |
| `stale` | the working directory is deleted, or no CPU for `stale_after` with no terminal | danger |
| `zombie` | already dead, waiting for its parent. Cannot be killed | muted |

### Keys

The legend at the bottom of the window lists what fits and drops the rest by priority; `?` and this table list all of it.

| Key | Does |
|---|---|
| `j` `k` `gg` `G` `<C-d>` `<C-u>` | move |
| `⏎` | fold or unfold the process tree under the row |
| `␣` | mark the row and move down |
| `V` | start a range, then `V` again marks every row between |
| `a` / `u` | mark everything in the view (the whole view, even with a search active) / clear the marks |
| `m` | Mark by…: orphans, stale, deleted cwd, older than…, this project, matching the filter |
| `x` | SIGTERM, to the marks or the row under the cursor |
| `X` | SIGKILL to the whole tree (children first) |
| `o` | attach: a new tab running `nvim --server <socket> --remote-ui` (needs an RPC socket) |
| `g` | open the process's working directory in a new tab (`c` on a core without `free_keys`) |
| `y` / `Y` | yank the pid / the command line |
| `?` | every key, including the ones the legend had no room for |
| `s` `S` | sort: cycles every column ascending and descending, then back to tree order; `S` reverses |
| `⇥` `za` `l` `h` `zR` `zM` | fold the process tree: the core's tree table (`⏎` folds on an older core) |
| `/` `n` `N` | search by pid, kind, command or directory; it jumps to a match (the core does not filter) |
| `p` | pause the refresh, so rows stop moving while you select (`P` on a core without `free_keys`, where `p` toggles the preview pane) |
| `C-f` `C-b` | scroll the preview pane (the core's keys: its legend does not list them, `?` does) |
| `r` | refresh now |
| `1`-`4`, `[` `]` | views |
| `q` | close |

### The preview

For the row under the cursor, without touching the process. First what a kill would do and what is inside it (so a short pane still shows them), then pid and parents, user, start and
running time, CPU, memory (tree, PSS, RSS), threads, working directory (a deleted one is flagged)
and command line. If its RPC socket can be found (`--listen`, or
`$XDG_RUNTIME_DIR/nvim.<user>/*/nvim.<pid>.*`) it adds a read-only peek: mode, current buffer
and line, listed and modified buffers, UIs attached, jobs and terminals, the last messages. Each
peek is its own short-lived `nvim -l` child with a timeout, so a stuck target cannot stall this
editor. Only one peek runs at a time (each child is a whole nvim): moving quickly shows "looking…"
for the rows passed, an answer is reused for 3 seconds, and closing the window kills a running
peek. Without a socket it lists open files and children from `/proc`. The bottom says what `x`
and `X` would do right now.

### Killing

- `x` and `X` always ask first: a danger confirm that lists every process, the memory freed, and a
  warning line for each one with modified buffers or a UI attached. The answer is No by default.
- The editor you are in, everything above and below it, and zombies are never in a selection.
- Before sending, each pid's start time is checked against the sample, so a recycled pid is
  skipped. Signals go through `vim.uv.kill`.
- After `x`, a row still alive after `term_grace_ms` turns `warn` and says `term ✗`: press `X`.

## Configuration

```lua
{
  -- Milliseconds between samples while the window is open. 0 = only `r` refreshes.
  refresh_ms = 2000,
  -- "pss" (proportional set size, what a process really costs) or "rss".
  memory = "pss",
  -- An nvim with no terminal attached that has used no CPU for this many seconds is `stale`.
  stale_after = 6 * 3600,
  -- Rows still alive this many milliseconds after SIGTERM turn `warn`; the legend already offers X.
  term_grace_ms = 3000,
  -- Gather language servers left behind by a dead nvim (found by their mason path) under one row.
  lsp_orphans = true,
  -- Process names that count as a GUI: an `nvim --embed` under one of them has a UI attached.
  gui = { "neovide", "nvim-qt", "nvui", "goneovim", "fvim", "vv", "nvim-gtk" },
  -- How long the read-only RPC peek of the preview may take before it is given up.
  peek_timeout_ms = 1500,
  -- The preview pane: "right", "bottom" or "auto" (right when the editor is at least 120 columns
  -- wide, else bottom, so the table keeps its Kind and Command columns), and the fraction it takes.
  preview = { position = "auto", size = 0.45 },
  -- true installs <leader>sP for :NvimProcMgr. Off by default; the plugin sets no global key unasked.
  keymaps = false,
}
```

Colours come from the theme through the core's tokens (`ok`, `warn`, `danger`, `desc`); there are no
highlight groups of its own and no hex values.

## Tests

```sh
make test          # specs, incl. frame snapshots when OPENTUI_DIR holds a built core
make integration   # fake host, real throwaway nvims, the real peek
make smoke         # tmux
tests/live/procs.sh   # the real config (NVIM_CONFIG_REPO), contrast in three themes
```

The kill tests start their own nvims under `setsid` and signal only pids whose command line
carries their marker.

## Not built yet

- `O`, the live read-only watcher (a `ui.list` that follows the peek data).
- macOS: the collector is behind `procs/collect.lua`, so a `ps`-only version can be added.
