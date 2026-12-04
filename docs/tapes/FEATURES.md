Window, preview and kill confirm only; the kill flow itself is covered by tests/integration and tests/live.

| Row | Feature | Media | Tape |
|---|---|---|---|
| P01 | The All view: tree, kinds (this, orphan, stale, job, headless), header, legend | docs/media/overview.png | docs/tapes/overview.tape |
| P02 | Orphans and stale view | docs/media/orphans.png | docs/tapes/orphans.tape |
| P03 | Preview: read-only peek (modified buffers, UIs, jobs) and "If you kill" | docs/media/peek.png | docs/tapes/peek.tape |
| P04 | Danger confirm after marking: lists the pids, the unsaved-buffer warning, No is the default | docs/media/confirm.png | docs/tapes/confirm.tape |
| P05 | `o` attach (a terminal buffer running `nvim --remote-ui`) | excluded: a live terminal, asserted in tests/live/safety.sh | |
| P06 | Mark by… picker, `/` search jump, `P` pause | excluded: asserted in tests/integration/window_spec.lua and tests/live/safety.sh | |
