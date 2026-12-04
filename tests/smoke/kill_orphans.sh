#!/usr/bin/env bash
# `:NvimProcMgr kill-orphans` with no orphans of ours present still asks nothing and says so, and
# never signals without the confirm. Answers n if a confirm does appear (the box may hold orphans).
set -euo pipefail
cd "$(dirname "$0")/../.."
source tests/smoke/lib.sh
[ -d /proc/self ] || { echo "  skip  no /proc"; exit 0; }
OT=${OPENTUI_DIR:-$HOME/dev/hosua/opentui.nvim}
[ -d "$OT" ] || OT=$HOME/dev/hosua/nvim/submodules/opentui.nvim
[ -x "$OT/bin/opentui-nvim" ] || { echo "  skip  opentui-nvim binary not built in $OT"; exit 0; }
rc=0
smoke_start 140 30 env OPENTUI_DIR="$OT" nvim --clean -u tests/smoke/init.lua
sleep 1
smoke_keys ':NvimProcMgr kill-orphans' Enter
sleep 4
if smoke_screen | grep -q 'Send SIGTERM?'; then
  echo "  ok    a confirm appeared (this box has orphans); answering n"
  smoke_expect 'process(es)?, about' || rc=1
  smoke_keys n
  sleep 1
  smoke_reject 'Send SIGTERM' || rc=1
else
  smoke_expect 'No orphans found' || rc=1
fi
smoke_reject 'E[0-9]+:' || rc=1
smoke_stop
exit $rc
