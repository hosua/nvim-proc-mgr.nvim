#!/usr/bin/env bash
# The real config: an nvim started from a shell inside :terminal (nvim -> shell -> nvim) must be one
# row, and the window must open without an error. Signals nothing; the nested nvim carries a marker
# and is the only thing this script stops (by pid, after checking the marker).
#   NVIM_CONFIG_REPO=<config checkout> OPENTUI_DIR=<opentui.nvim> tests/live/nested_terminal.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
PM=$(cd "$HERE/../.." && pwd)
export NVIM_CONFIG_REPO=${NVIM_CONFIG_REPO:-$HOME/.config/nvim}
OT=${OPENTUI_DIR:-$HOME/dev/hosua/nvim/submodules/opentui.nvim}
PU=${POPUP_DIR:-$HOME/dev/hosua/nvim/submodules/popup.nvim}
export LIVE_SUBMODULE_OVERRIDES="opentui.nvim=$OT popup.nvim=$PU nvim-proc-mgr.nvim=$PM ${LIVE_SUBMODULE_OVERRIDES:-}"
# shellcheck disable=SC2034
LIVE_ISOLATE="base46"
# shellcheck source=/dev/null
source "$NVIM_CONFIG_REPO/scripts/live_lib.sh"
[ -x "$OT/bin/opentui-nvim" ] || { echo "nested: opentui binary not built, skipping"; exit 0; }
live_setup
live_config_from_repo
cp -r "$LIVE_REAL_DATA/base46" "$LIVE_TMP/data/nvim/base46"
MARK="pmnest$$"
rx() { nvim --server "$(cat "$LIVE_TMP/server")" --remote-expr "$1"; }
sweep() {
  local d p
  for d in /proc/[0-9]*; do
    p=${d#/proc/}
    [ "$p" = "$$" ] && continue
    if [ -r "$d/cmdline" ] && tr '\0' ' ' <"$d/cmdline" | grep -qF -- "$MARK"; then kill -KILL "$p" 2>/dev/null || true; fi
  done
}
fail() { echo "  FAIL $*"; smoke_screen | sed 's/^/        |/'; sweep; live_teardown; exit 1; }
live_nvim 190 44 --cmd "let g:m='$MARK-outer'"
trap 'sweep; smoke_stop' EXIT
smoke_keys ":call writefile([v:servername], '$LIVE_TMP/server')" Enter
smoke_keys ':terminal' Enter
sleep 2
smoke_keys i
smoke_type "nvim --headless --clean -n --cmd 'let g:m=\"$MARK-nested\"' &"
smoke_keys Enter
sleep 2
smoke_keys C-\\ C-n
sleep 0.5
NESTED=""
for d in /proc/[0-9]*; do
  [ "$(cat "$d/comm" 2>/dev/null)" = nvim ] && tr '\0' ' ' <"$d/cmdline" | grep -qF -- "$MARK-nested" && NESTED=${d#/proc/}
done
[ -n "$NESTED" ] || fail "the nested nvim did not start"
PP=$(awk '{print $4}' "/proc/$NESTED/stat"); PPC=$(cat "/proc/$PP/comm")
[ "$PPC" != nvim ] || fail "the nested nvim's parent is an nvim ($PPC): not the shell shape"
echo "  ok    nested nvim $NESTED has parent $PP ($PPC), which sits under this editor"
smoke_type ' sP'
sleep 4
smoke_screen | grep -qiE 'duplicate|E[0-9]+:|stack traceback' && fail "an error on screen after opening the window"
smoke_screen | grep -q 'nvim processes' || fail "the window did not open"
echo "  ok    the window opens, no error on screen"
n=$(rx "luaeval('(function() local w=require(\"nvim-proc-mgr.ui\")._window() local ids,dup={},0 for _,r in ipairs(require(\"nvim-proc-mgr.model\").visible(w.s.state,\"all\")) do if ids[r.node.id] then dup=dup+1 end ids[r.node.id]=true end return dup end)()')")
[ "$n" = 0 ] || fail "$n duplicate rows in the All view"
has=$(rx "luaeval('(function() local w=require(\"nvim-proc-mgr.ui\")._window() local c=0 for _,r in ipairs(require(\"nvim-proc-mgr.model\").visible(w.s.state,\"all\")) do if r.node.id==\"$NESTED\" then c=c+1 end end return c end)()')")
[ "$has" = 1 ] || fail "the nested nvim is on $has rows, want 1"
echo "  ok    $NESTED is exactly one row, no duplicates"
prot=$(rx "luaeval('(function() local w=require(\"nvim-proc-mgr.ui\")._window() return w.s.state.info[\"$NESTED\"].protected and 1 or 0 end)()')")
[ "$prot" = 1 ] || fail "the nested nvim (inside this editor's tree) is not protected"
echo "  ok    and protected (it is in our own tree)"
smoke_keys q; sleep 1
echo "live nested_terminal: ok"
sweep
live_teardown
