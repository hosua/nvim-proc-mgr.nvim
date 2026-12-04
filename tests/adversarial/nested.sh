#!/usr/bin/env bash
# Nested editors: tmux pty -> nvim #1 -> :terminal -> nvim #2 runs nested_init.lua, which tries (by
# the model, the signal layer and the window actions) to mark/plan/signal every nvim above and
# around it. Nothing is signalled. Everything it starts carries pmadvN<run id>; it is swept by that.
#   OPENTUI_DIR=<built opentui.nvim> tests/adversarial/nested.sh
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
RUN=$$
MARK=pmadvN$RUN
SOCK=pmadvN-$RUN
OUT=$(mktemp)
sweep() {
  tmux -L "$SOCK" kill-server 2>/dev/null || true
  local d p
  for d in /proc/[0-9]*; do
    p=${d#/proc/}
    [ "$p" = "$$" ] && continue
    if [ -r "$d/cmdline" ] && tr '\0' ' ' <"$d/cmdline" | grep -qF -- "$MARK"; then kill -KILL "$p" 2>/dev/null || true; fi
  done
}
trap 'sweep; rm -f "$OUT"' EXIT
: >"$OUT"
tmux -L "$SOCK" -f /dev/null new-session -d -x 140 -y 40 \
  "nvim --clean -n --cmd 'let g:m=\"$MARK-1\"' -c 'call jobstart([\"sleep\",\"9$RUN\"])' -c 'terminal env PMADV_OUT=$OUT OPENTUI_DIR=${OPENTUI_DIR:-} nvim -n -u $HERE/nested_init.lua --cmd \"let g:m=\\\"$MARK-2\\\"\"'"
for _ in $(seq 60); do grep -q DONE "$OUT" && break; sleep 0.5; done
cat "$OUT"
if ! grep -q DONE "$OUT"; then echo "FAIL timed out; screen:"; tmux -L "$SOCK" capture-pane -p | tail -15; exit 1; fi
grep -q '^FAIL' "$OUT" && exit 1
exit 0
