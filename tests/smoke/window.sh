#!/usr/bin/env bash
# Screen-level smoke test of the process manager in a real TUI (tmux): it opens, shows the four
# views, the table and the legend, survives a resize to 80x24 and shows no error. It marks nothing
# and signals nothing. Linux only (/proc).
set -euo pipefail
cd "$(dirname "$0")/../.."
source tests/smoke/lib.sh
[ -d /proc/self ] || { echo "  skip  no /proc"; exit 0; }
OT=${OPENTUI_DIR:-$HOME/dev/hosua/opentui.nvim}
[ -d "$OT" ] || OT=$HOME/dev/hosua/nvim/submodules/opentui.nvim
[ -x "$OT/bin/opentui-nvim" ] || { echo "  skip  opentui-nvim binary not built in $OT"; exit 0; }
export OPENTUI_DIR=$OT
rc=0
smoke_start 160 32 env OPENTUI_DIR="$OT" nvim --clean -u tests/smoke/init.lua
sleep 1
smoke_keys ':NvimProcMgr' Enter
sleep 3
smoke_expect '1 All +2 This project +3 Orphans and stale +4 Marked' || rc=1
smoke_expect 'PID +Tree +PSS +Thr +CPU% +Age +Kind +Command' || rc=1
smoke_expect '␣ mark' || rc=1
smoke_expect 'x term' || rc=1
smoke_expect 'X kill tree' || rc=1
smoke_reject 'ps -eo' || rc=1
smoke_keys 4
smoke_expect 'Nothing marked' || rc=1
smoke_keys q
sleep 1
# the pane position is chosen when the window opens: a narrow editor gets it below the table
smoke_resize 80 24
sleep 1
smoke_keys ':NvimProcMgr' Enter
sleep 3
smoke_expect 'Kind +Command' || rc=1
smoke_expect 'q close' || rc=1
smoke_keys m
sleep 1.5
smoke_expect 'Mark by' || rc=1
smoke_keys Escape
sleep 1
smoke_keys q
sleep 1
smoke_reject 'nvim processes' || rc=1
smoke_reject 'E[0-9]+:' || rc=1
smoke_stop
exit $rc
