#!/usr/bin/env bash
# Adversarial safety suite (real throwaway processes, a tmux pty). Not part of `make`/gates.
#   OPENTUI_DIR=<built opentui.nvim> tests/adversarial/run.sh [log]
# It only ever signals processes whose command line carries its own marker (pmadv<run id>); see
# safety_spec.lua. Whatever a crashed run leaves behind is swept at the end by that marker alone.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
tmp=$(mktemp -d)
export PMADV_RUN=$$
sweep() {
  tmux -L "pmadv-$PMADV_RUN" kill-server 2>/dev/null || true
  local d p
  for d in /proc/[0-9]*; do
    p=${d#/proc/}
    [ "$p" = "$$" ] && continue
    if [ -r "$d/cmdline" ] && tr '\0' ' ' <"$d/cmdline" | grep -qF -- "pmadv$PMADV_RUN"; then
      kill -KILL "$p" 2>/dev/null || true
    fi
  done
}
trap 'sweep; rm -rf "$tmp"' EXIT
XDG_CONFIG_HOME=$tmp/config XDG_DATA_HOME=$tmp/data XDG_STATE_HOME=$tmp/state XDG_CACHE_HOME=$tmp/cache \
  timeout 300 nvim --headless -u NONE -l tests/run.lua adversarial 2>&1 | tee "${1:-/dev/null}"
exit "${PIPESTATUS[0]}"
