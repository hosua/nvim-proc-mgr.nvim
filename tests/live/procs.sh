#!/usr/bin/env bash
# Live check of the process manager on the OpenTUI core: the real config of NVIM_CONFIG_REPO, this
# checkout of the plugin and a built opentui-nvim binary, in a throwaway data dir.
#
# It starts its OWN throwaway nvims (setsid, so init adopts them, marker in their command line)
# and kills only those: every pid it signals is checked against the marker first, and the confirm
# must name exactly one process and its pid before the test answers y.
#
#   open (<leader>sP) -> every view and the preview pane -> search the marker -> mark ->
#   x asks (n keeps it) -> x y ends only the marked one -> the other is alive -> legends and
#   contrast (>= 4.5:1) in catppuccin, ashes and one_light
#
#   NVIM_CONFIG_REPO=~/.claude/worktrees/nvim/nvim-opentui-rewrite-08f588 \
#   OPENTUI_DIR=<opentui.nvim checkout> POPUP_DIR=<popup.nvim checkout> tests/live/procs.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
PM=$(cd "$HERE/../.." && pwd)
export NVIM_CONFIG_REPO=${NVIM_CONFIG_REPO:-$HOME/.config/nvim}
OT=${OPENTUI_DIR:-$HOME/dev/hosua/opentui.nvim}
[ -d "$OT" ] || OT=$HOME/dev/hosua/nvim/submodules/opentui.nvim
PU=${POPUP_DIR:-$HOME/dev/hosua/nvim/submodules/popup.nvim}
export LIVE_SUBMODULE_OVERRIDES="opentui.nvim=$OT popup.nvim=$PU nvim-proc-mgr.nvim=$PM ${LIVE_SUBMODULE_OVERRIDES:-}"
# shellcheck disable=SC2034
LIVE_ISOLATE="base46"
# shellcheck source=/dev/null
source "$NVIM_CONFIG_REPO/scripts/live_lib.sh"
[ -x "$OT/bin/opentui-nvim" ] || { echo "live procs: opentui binary not built in $OT, skipping"; exit 0; }
[ -d /proc/self ] || { echo "live procs: no /proc, skipping"; exit 0; }
live_setup
live_config_from_repo
cp -r "$LIVE_REAL_DATA/base46" "$LIVE_TMP/data/nvim/base46"
echo "resolved nvim-proc-mgr -> $(readlink -f "$LIVE_CONFIG_HOME/nvim/submodules/nvim-proc-mgr.nvim")"

MARK="pmlive$$"
PIDS="$LIVE_TMP/pids"
: >"$PIDS"
colors() { tmux -L "$SMOKE_SOCK" capture-pane -p -e; }
rx() { nvim --server "$(cat "$LIVE_TMP/server")" --remote-expr "$1"; }
is_ours() { [ -r "/proc/$1/cmdline" ] && tr '\0' ' ' <"/proc/$1/cmdline" | grep -qF -- "$MARK"; }
alive() { kill -0 "$1" 2>/dev/null; }
cleanup() { while read -r p; do is_ours "$p" && kill -KILL "$p" 2>/dev/null || true; done <"$PIDS"; }
fail() { echo "  FAIL $*"; smoke_screen | sed 's/^/        |/'; cleanup; live_teardown; exit 1; }
# smoke_start installs `trap smoke_stop EXIT`, which would replace this trap and leave the throwaway
# nvims running after a failure: wrap it so both run, ours first.
eval "$(declare -f smoke_start | sed '1s/^smoke_start/_smoke_start_orig/')"
smoke_start() {
  _smoke_start_orig "$@"
  trap 'cleanup; smoke_stop' EXIT
}
trap 'cleanup' EXIT
on_screen() { smoke_screen | grep -qE -- "$1" || fail "expected on screen: $1"; echo "  ok    on screen: $1"; }
off_screen() { if smoke_screen | grep -qE -- "$1"; then fail "unexpected on screen: $1"; fi; echo "  ok    not on screen: $1"; }

spawn() { # <name>: a throwaway nvim outside this script's tree; prints its pid
  local f="$LIVE_TMP/$1.pid"
  setsid -f sh -c "echo \$\$ > '$f'; exec nvim --headless --clean -n --cmd 'let g:m = \"$MARK-$1\"'" </dev/null >/dev/null 2>&1
  for _ in $(seq 50); do [ -s "$f" ] && break; sleep 0.1; done
  cat "$f" | tee -a "$PIDS"
}
echo "== two throwaway nvims"
A=$(spawn a)
B=$(spawn b)
{ is_ours "$A" && is_ours "$B"; } || fail "the throwaway nvims do not carry the marker"
echo "  ok    $A and $B"

legend_ok() { # rule 07: icons not <CR>/<Space>, q close, the view numbers
  smoke_screen | grep -E '^[│ ]*╰' | grep -qiE '<(CR|Enter|Esc|Space|Tab|S-Tab|BS|Up|Down|Left|Right)>' && fail "angle-bracket key name in the legend (rule 07: icons)"
  on_screen 'q (close|/Esc close)'
  on_screen '1-4 tab'
}
switch_theme() {
  rx "luaeval('(function() require(\"nvconfig\").base46.theme=\"$1\"; require(\"base46\").load_all_highlights() return 1 end)()')" >/dev/null
  sleep 1.5
}
contrast() { # <label>
  colors >"$LIVE_TMP/last_capture.txt"
  colors | python3 -I "$HERE/cells.py" "$rgb" >"$LIVE_TMP/contrast.txt" || {
    echo "  FAIL contrast on $theme ($1):"; cat "$LIVE_TMP/contrast.txt"; colors | sed 's/\x1b\[[0-9;:]*m//g'; cleanup; live_teardown; exit 1; }
  sed "s/^/  [$theme $1] /" "$LIVE_TMP/contrast.txt"
}

echo "== open"
live_nvim 190 44
smoke_keys ":call writefile([v:servername], '$LIVE_TMP/server')" Enter
smoke_keys ':set laststatus=0 showtabline=0 nonumber norelativenumber signcolumn=no' Enter
smoke_type ' sP'
sleep 3
on_screen 'nvim processes'
on_screen '1 All +2 This project +3 Orphans and stale +4 Marked'
on_screen 'PID +Tree +PSS'
on_screen 'x term'
on_screen 'X kill tree'
legend_ok
for v in 2 3 4 1; do smoke_keys "$v"; sleep 1; done
smoke_keys 4; sleep 1
on_screen 'Nothing marked'
smoke_keys 1; sleep 1

echo "== find ours, mark, ask, keep"
smoke_keys /
smoke_type "$A"
smoke_keys Enter
sleep 1
# the search is fuzzy: step to the next match until the preview shows exactly our pid
for _ in $(seq 25); do
  smoke_screen | grep -qE "pid +$A  \(parent" && break
  smoke_keys n
  sleep 0.8
done
smoke_screen | grep -qE "pid +$A  \(parent" || fail "could not put the cursor on $A"
smoke_keys Space
sleep 1
on_screen '1 marked'
smoke_keys x
sleep 3
on_screen 'Send SIGTERM\?'
confirm_names() { smoke_screen | grep -qE " $1  nvim --headless"; }
confirm_names "$A" || { smoke_keys n; fail "the confirm does not name $A (search jumped to another row?)"; }
echo "  ok    the confirm names $A"
on_screen '1 process, about'
smoke_keys Enter          # Enter answers the default, which is No
sleep 1.5
alive "$A" || fail "Enter on the confirm killed $A"
echo "  ok    Enter keeps it (No is the default)"

echo "== term, then only the marked one is gone"
smoke_keys x
sleep 3
on_screen 'Send SIGTERM\?'
confirm_names "$A" || { smoke_keys n; fail "the second confirm does not name $A"; }
smoke_screen | grep -qE '1 process, about' || fail "the confirm names more than one process"
smoke_keys y
sleep 1
for _ in $(seq 40); do alive "$A" || break; sleep 0.25; done
alive "$A" && fail "$A is still alive after SIGTERM ($(ps -o stat=,args= -p "$A" | cut -c1-60))"
alive "$B" || fail "$B (not marked) died"
echo "  ok    $A is gone, $B is alive"

echo "== the editor itself is never offered"
smoke_keys 4; sleep 1
smoke_keys 1; sleep 1
smoke_keys q; sleep 1
off_screen 'nvim processes'
smoke_type ' sP'; sleep 3
ME=$(rx 'getpid()')
smoke_keys /
smoke_type "$ME"
smoke_keys Enter
sleep 1
smoke_screen | grep -E "^[│ ]*[▾▸ ]* *$ME " | grep -q ' this ' || fail "our own row ($ME) is not shown as this"
echo "  ok    $ME is shown as this"
smoke_keys Space
sleep 1
off_screen '1 marked'
echo "  ok    ␣ on the editor itself marks nothing"
smoke_keys x
sleep 2
off_screen 'Send SIG'
echo "  ok    x on the editor itself asks nothing"
alive "$ME" || fail "this editor died"
smoke_keys q; sleep 1

echo "== legends and contrast"
first=1
for theme in catppuccin ashes one_light; do
  switch_theme "$theme"
  bg=$(rx "luaeval('require(\"opentui.theme\").resolve().tokens.bg')")
  rgb=$(printf '%d,%d,%d' "0x${bg:1:2}" "0x${bg:3:2}" "0x${bg:5:2}")
  echo "-- $theme (bg $bg)"
  smoke_type ' sP'
  sleep 3
  on_screen 'nvim processes'
  legend_ok
  contrast "all"
  smoke_keys 3; sleep 1; contrast "orphans"
  smoke_keys 1; sleep 1
  if [ "$first" = 1 ]; then
    smoke_keys m; sleep 2          # the "Mark by…" picker: harmless, and a second dialog to read
    on_screen 'Mark by'
    contrast "mark by"
    smoke_keys Escape; sleep 1
    first=0
  fi
  smoke_keys q; sleep 1
  off_screen 'nvim processes'
done
alive "$B" || fail "$B died during the contrast pass"
echo "live procs: ok"
cleanup
live_teardown
