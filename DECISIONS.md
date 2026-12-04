# Decisions

Newest last. Each entry: what, why, what would change it.

## Marks are ours, not the core's

The core's `multi` marks report nothing until an action fires, and the Marked view and the title
need them live. So the plugin marks with its own `␣` key and sends rows back with a `●` in the
first cell. Revisit when the core has an `on_marks` hook.

## Folding is ours; sorting is the core's, from tree order

`ui.table` has no tree. `⏎`, `h` and `l` fold in `model.lua` and the rows are re-sent. The
default order is the tree (biggest tree first among siblings). `s` is the core's: it cycles every
column ascending and descending and then returns to no sort, which is the tree order again. In a
flat sort a child can sit away from its parent; rows are indented, not drawn with guide glyphs, so
that stays readable. `S` (reverse) is not built: the core cycles direction itself.

## Keys that differ from the spec, and why

- `P` pauses, not `p`: the core owns `p` for the preview pane.
- `c` opens the working directory, not `g`: the core owns `g` (gg).
- Views are tabs, so `1`-`4` work and `[` `]` too.

## Kinds and staleness

- `this` covers the TUI client and its `--embed` server (our pid and the nvim directly above it).
  The whole tree of the instance is protected from selection, not only those two.
- Idle staleness applies only to `headless` and `embed` processes with no UI attached: a TUI nvim
  left in tmux for days is not junk. A deleted working directory is stale for any kind but `job`.
- "Idle" = 0% CPU in the last sample (or none yet) and under 1% CPU over its whole life; the real
  idle time is not recorded by the kernel.
- `job` (not an nvim) and `zombie` are kinds the spec did not list; both are needed to draw the tree.

## Search and `a`

The core's `/` jumps to a match (fuzzy); it does not filter. `a` marks the whole view whatever is
searched, and `?` says so. Making `a` follow a search would mean marking rows the user may have
scrolled past and cannot see; "Mark by… matching the filter" is the deliberate way to act on a
search. `m` → "matching the filter" uses the query text, not the cursor.

## Identity of a process: pid and start time

Marks and SIGTERM stamps are keyed by pid but remember the start time they were made for
(`mark_start`, `term_start`); the next sample drops any whose start time differs, so a mark never
carries to a process that inherits the pid. A process whose start time could not be read cannot be
marked or planned, and `signal.send` refuses a target without a sampled start time (it used to
skip the check). Rows stay keyed by pid: the core needs a stable string id per row.

## Own processes only

`tree.build` lists only processes of the user running the editor (passwd name or uid, as `ps`
prints it). Other users' records stay in the sample so a parent can be named, but are never rows.

## One row per process

A root is an nvim with no nvim anywhere above it, not only no nvim parent: an editor started from
a shell inside another editor is that editor's descendant.

## Keys and the legend

`h`/`l` are gone (`⏎` folds). The core's legend drops entries by priority when narrow, so `?` opens
a notice with every key, the core's `C-f`/`C-b` (preview scroll) included; the core does not list
those itself.

## Preview pane position

`auto`: right at 120 columns or more, below otherwise. The host decides whether a pane fits, but
only by pane width, so at 80 columns it keeps a pane and drops table columns first.

## Gaps in opentui.nvim at 4c41a7b (requests for the core)

1. Per-cell colour in `ui.table`: the kind column cannot be coloured alone, the whole row is.
2. Preview lines with highlight spans: deleted cwd and "modified buffers" cannot be drawn warn/danger.
3. A table that folds (children, tree order kept under sort) and an `S` reverse key.
4. A `marks` event/hook for tables, and a way to rebind `p` (preview) and `g`.
5. Drop the preview pane before dropping the table's Kind and Command columns; re-evaluate on resize.
6. The preview request fires on cursor move only: it does not refresh when rows are patched.
7. The `dim` token is below 4.5:1 in catppuccin; disabled list rows use it.

## Follow-ups

- `O` (live read-only watcher) is not built; `o` (attach) is.
- macOS collector.
- session-mgr drops its Processes tab and the `:SessionMgr procs` map (lead's step).
