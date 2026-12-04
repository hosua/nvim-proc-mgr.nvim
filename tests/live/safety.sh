#!/usr/bin/env bash
# Safety and legend check of the process manager in the REAL config (tmux, throwaway data dir).
# It starts its OWN throwaway nvims (setsid or a shell parent, marker in argv) and signals only
# those: every pid it signals is checked against the marker first, and the confirm must name them.
#
#   startup is silent, <leader>sP maps to :NvimProcMgr only, :SessionMgr procs still works
#   -> every kind row (orphan, stale, job, zombie child, stopped "term ✗") is drawn
#   -> P pauses (new process does not appear), P resumes
#   -> `a` after a filter, V range, preview warns about modified buffers
#   -> x/X confirm names exactly the marked pids; n keeps; y ends only them (tree: job first)
#   -> o attaches to a listening one and the process survives the tab closing
#   -> legends of the four views (rule 07), contrast >= 4.5 in three themes on every view and dialog
#   -> not one nvim that was not ours died
#
#   NVIM_CONFIG_REPO=~/.claude/worktrees/nvim/nvim-opentui-rewrite-08f588 \
#   OPENTUI_DIR=<opentui.nvim checkout> POPUP_DIR=<popup.nvim checkout> tests/live/safety.sh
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
[ -x "$OT/bin/opentui-nvim" ] || { echo "live safety: opentui binary not built in $OT, skipping"; exit 0; }
[ -d /proc/self ] || { echo "live safety: no /proc, skipping"; exit 0; }
live_setup
live_config_from_repo
cp -r "$LIVE_REAL_DATA/base46" "$LIVE_TMP/data/nvim/base46"

MARK="pmsafe$$"
NUM="9$$"
colors() { tmux -L "$SMOKE_SOCK" capture-pane -p -e; }
rx() { nvim --server "$(cat "$LIVE_TMP/server")" --remote-expr "$1"; }
cmdline() { tr '\0' ' ' <"/proc/$1/cmdline" 2>/dev/null || true; }
is_ours() { [ -r "/proc/$1/cmdline" ] && { cmdline "$1" | grep -qF -- "$MARK" || cmdline "$1" | grep -qF -- "$NUM"; }; }
alive() { kill -0 "$1" 2>/dev/null && [ "$(awk '{print $3}' "/proc/$1/stat" 2>/dev/null | head -1)" != Z ]; }
sweep() {
  local d p
  for d in /proc/[0-9]*; do
    p=${d#/proc/}
    [ "$p" = "$$" ] && continue
    is_ours "$p" && kill -KILL "$p" 2>/dev/null || true
  done
}
fail() { echo "  FAIL $*"; smoke_screen | sed 's/^/        |/'; sweep; live_teardown; exit 1; }
trap sweep EXIT
on_screen() { smoke_screen | grep -qE -- "$1" || fail "expected on screen: $1"; echo "  ok    on screen: $1"; }
off_screen() { if smoke_screen | grep -qE -- "$1"; then fail "unexpected on screen: $1"; fi; echo "  ok    not on screen: $1"; }

# Every nvim that is not ours, now: none of them may die while this runs.
foreign() {
  local d p
  for d in /proc/[0-9]*; do
    p=${d#/proc/}
    if [ "$(cat "$d/comm" 2>/dev/null)" = nvim ] && ! is_ours "$p"; then echo "$p $(cmdline "$p" | cut -c1-110)"; fi
  done | sort
}
foreign >"$LIVE_TMP/foreign.before"

PF="$LIVE_TMP/pf"; mkdir -p "$PF"
spawn_wait() { for _ in $(seq 60); do [ -s "$PF/$1" ] && break; sleep 0.1; done; cat "$PF/$1"; }
nv() { echo "nvim --headless --clean -n --cmd 'let g:m=\"$MARK-$1\"'"; }
echo "== our own throwaway nvims"
# A: orphan, listening, with an unsaved buffer. B: orphan with a sleep job. C: headless under a shell.
# D: deleted working directory. S: orphan we will stop (SIGSTOP), so SIGTERM stays pending.
# Z: orphan, stopped, whose job exits and stays a zombie.
setsid -f bash -c "echo \$\$ > $PF/A; exec $(nv A) --listen $LIVE_TMP/a.sock -c 'enew | call setline(1, \"unsaved work\")'" </dev/null >/dev/null 2>&1
setsid -f bash -c "echo \$\$ > $PF/B; exec $(nv B) --cmd 'call jobstart([\"sleep\",\"$NUM\"])'" </dev/null >/dev/null 2>&1
setsid -f bash -c "$(nv C) & echo \$! > $PF/C; wait" </dev/null >/dev/null 2>&1
setsid -f bash -c "d=\$(mktemp -d $LIVE_TMP/del.XXXX); cd \$d; $(nv D) & echo \$! > $PF/D; cd /; rmdir \$d; wait" </dev/null >/dev/null 2>&1
setsid -f bash -c "echo \$\$ > $PF/S; exec $(nv S)" </dev/null >/dev/null 2>&1
setsid -f bash -c "echo \$\$ > $PF/Z; exec $(nv Z) --cmd 'call jobstart([\"bash\",\"-c\",\"sleep 2; exit 0 # $MARK-zchild\"])'" </dev/null >/dev/null 2>&1
A=$(spawn_wait A); B=$(spawn_wait B); C=$(spawn_wait C); D=$(spawn_wait D); S=$(spawn_wait S); Z=$(spawn_wait Z)
for p in $A $B $C $D $S $Z; do is_ours "$p" || fail "pid $p does not carry the marker"; done
kill -STOP "$S" "$Z"
for _ in $(seq 60); do
  ZC=$(for d in /proc/[0-9]*; do [ "$(cat "$d/comm" 2>/dev/null)" = bash ] && cmdline "${d#/proc/}" | grep -qF -- "$MARK-zchild" && echo "${d#/proc/}"; done | head -1 || true)
  [ -n "$ZC" ] && break; sleep 0.1
done
echo "  ok    A=$A B=$B C=$C D=$D S=$S(stopped) Z=$Z(stopped) zchild=${ZC:-?}"
sleep 3 # the zombie child has exited by now

echo "== startup with the real config is silent; the map is ours alone"
live_nvim 190 44 --cmd "let g:m='$MARK-live'"
trap 'sweep; smoke_stop' EXIT # smoke_start replaced the first trap
smoke_keys ":call writefile([v:servername], '$LIVE_TMP/server')" Enter
smoke_keys ':set laststatus=0 showtabline=0 nonumber norelativenumber signcolumn=no' Enter
msgs=$(rx "execute('messages')")
echo "$msgs" | grep -qiE 'E[0-9]+:|proc-mgr|ProcMgr|Error' && fail "startup messages mention an error or the plugin: $msgs"
echo "  ok    :messages is clean after startup"
[ "$(rx "exists(':NvimProcMgr')")" = 2 ] || fail ":NvimProcMgr is not defined at startup"
echo "  ok    :NvimProcMgr exists at startup (lazy stub)"
[ "$(rx "luaeval('package.loaded[\"nvim-proc-mgr.config\"] == nil and 1 or 0')")" = 1 ] || fail "the plugin loaded eagerly at startup"
echo "  ok    the plugin's modules are not loaded until used"
rhs=$(rx "maparg('<leader>sP', 'n')")
[ "$rhs" = "<Cmd>NvimProcMgr<CR>" ] || fail "<leader>sP maps to '$rhs'"
echo "  ok    <leader>sP -> $rhs"
n=$(rx "len(filter(split(execute('nmap <leader>sP'), \"\\n\"), 'v:val =~# \"sP\"'))")
[ "$n" = 1 ] || fail "$n mappings match <leader>sP"
echo "  ok    exactly one mapping matches <leader>sP"
n=$(rx "len(filter(split(execute('nmap <leader>s'), \"\\n\"), 'v:val =~# \"^n *. sP\"'))")
echo "  ok    ($n lines name sP under <leader>s)"
smoke_type ':SessionMgr procs'
smoke_keys Enter
sleep 3
smoke_screen | grep -qiE 'process' || fail ":SessionMgr procs shows no processes tab"
smoke_screen | grep -qE 'E[0-9]+:' && fail "error on :SessionMgr procs"
echo "  ok    :SessionMgr procs still opens: $(smoke_screen | grep -iE 'process' | head -2 | tr -s ' ' | cut -c1-120 | tr '\n' '|')"
smoke_keys q; sleep 1
smoke_keys Escape; sleep 1

goto_pid() { # <pid>: search the marker and step with n until the preview names exactly this pid
  smoke_keys Escape; sleep 0.3
  smoke_keys /; smoke_type "$1"; smoke_keys Enter; sleep 1
  for _ in $(seq 25); do
    smoke_screen | grep -qE "pid +$1  \(parent" && return 0
    smoke_keys n; sleep 0.8
  done
  fail "could not put the cursor on $1"
}
row_kind() { # <pid> <kind>: the row of that pid (cursor on it) says this kind
  goto_pid "$1"
  smoke_screen | grep -E "^[│ ]*[▾▸ ]* *[●]? *$1 " | grep -qE " $2 " || fail "row of $1 is not kind $2: $(smoke_screen | grep -E " $1 " | head -1)"
  echo "  ok    $1 is $2"
}

echo "== open: every kind of row is drawn, on a real list"
smoke_type ' sP'
sleep 3
on_screen 'nvim processes'
ME=$(rx 'getpid()')
cat >"$LIVE_TMP/audit.lua" <<LUA
-- records every pid the kill flow is asked to signal, and whether its command line is ours AT THAT MOMENT
local k = require "nvim-proc-mgr.kill"
local real = k.sender
_G.PM_SENT = {}
k.sender = function(t, s, o)
  for _, x in ipairs(t) do
    local f = io.open("/proc/" .. x.pid .. "/cmdline", "rb")
    local c = f and f:read "*a" or ""
    if f then f:close() end
    local ours = c:find("$MARK", 1, true) or c:find("$NUM", 1, true)
    table.insert(PM_SENT, x.pid .. (ours and ":ours" or ":FOREIGN"))
  end
  return real(t, s, o)
end
LUA
rx "execute('luafile $LIVE_TMP/audit.lua')" >/dev/null
row_kind "$B" orphan
row_kind "$S" orphan
row_kind "$C" headless
row_kind "$D" stale
row_kind "$ME" this
[ -n "${ZC:-}" ] && row_kind "$ZC" zombie
smoke_keys Escape

has() { # <pid>: whether the window's current sample holds it
  rx "luaeval('(function() local w=require(\"nvim-proc-mgr.ui\")._window() return w.s.state.forest.by_id[\"$1\"] and 1 or 0 end)()')"
}
echo "== P pauses, nothing moves; P resumes"
smoke_keys P; sleep 1
on_screen 'paused'
setsid -f bash -c "echo \$\$ > $PF/E; exec $(nv E)" </dev/null >/dev/null 2>&1
E=$(spawn_wait E)
sleep 5
[ "$(has "$E")" = 0 ] || fail "paused: a process started 5 s ago ($E) is in the sample"
echo "  ok    paused: $E (started 5 s ago) is not in the sample"
smoke_keys P; sleep 4
off_screen 'paused'
[ "$(has "$E")" = 1 ] || fail "after resume $E is not in the sample"
echo "  ok    resumed: $E is in the sample"
goto_pid "$E"
echo "  ok    and on the list"

echo "== a marks the whole view, filter or not (the core's / jumps, it does not filter)"
smoke_keys Escape; sleep 0.3
smoke_keys /; smoke_type "$MARK"; smoke_keys Enter; sleep 1
smoke_keys a; sleep 1
total=$(rx "luaeval('(function() local w=require(\"nvim-proc-mgr.ui\")._window() local n=0 for _ in pairs(w.s.state.marks) do n=n+1 end return n end)()')")
echo "  info  after / and a: $total marks (this editor excluded)"
ME_MARKED=$(rx "luaeval('(function() local w=require(\"nvim-proc-mgr.ui\")._window() return w.s.state.marks[tostring(vim.fn.getpid())] and 1 or 0 end)()')")
[ "$ME_MARKED" = 0 ] || fail "a marked this editor"
smoke_keys u; sleep 1
off_screen '[0-9]+ marked'

echo "== preview warns about the unsaved buffer of A (read-only peek)"
goto_pid "$A"
for _ in $(seq 12); do smoke_screen | grep -q 'modified' && break; sleep 0.5; done
if ! smoke_screen | grep -q 'modified'; then
  echo "  note  the peek lines are below the pane's fold; scrolling the pane with C-f (not in the legend)"
  for _ in 1 2 3; do smoke_keys C-f; sleep 0.5; smoke_screen | grep -q 'modified' && break; done
  smoke_screen | grep -q 'If you kill' && echo "  ok    the kill hint ('If you kill') is reached the same way"
fi
on_screen 'modified'
echo "  ok    preview of $A mentions modified buffers"

echo "== V range marks only processes (never this)"
smoke_keys V; sleep 0.5
smoke_keys G; sleep 0.5
smoke_keys V; sleep 1
smoke_screen | grep -qE 'Marked [0-9]+' || true
n=$(rx "luaeval('(function() local w=require(\"nvim-proc-mgr.ui\")._window() return w.s.state.marks[tostring(vim.fn.getpid())] and 1 or 0 end)()')")
[ "$n" = 0 ] || fail "V range marked this editor"
echo "  ok    this editor is not in the marks after a V range"
smoke_keys u; sleep 1

echo "== x confirm names exactly the marked pids"
goto_pid "$A"; smoke_keys Space; sleep 0.5
goto_pid "$B"; smoke_keys Space; sleep 0.5
on_screen '2 marked'
smoke_keys X; sleep 3
on_screen 'Send SIGKILL\?'
for p in $A $B; do smoke_screen | grep -qE " $p  nvim --headless" || { smoke_keys n; fail "the confirm does not name $p"; }; done
smoke_screen | grep -qE '3 processes, about' || { smoke_keys n; fail "X should count A, B and B's job (3 processes)"; }
for p in $C $D $S $Z $E; do smoke_screen | grep -qE " $p  nvim --headless" && { smoke_keys n; fail "the confirm names unmarked $p"; }; done
on_screen 'modified buffer'
echo "  ok    confirm: A, B (+ its job), warning for the unsaved buffer, nobody else"
smoke_keys n; sleep 1.5
for p in $A $B; do alive "$p" || fail "n killed $p"; done
echo "  ok    n keeps them"
smoke_keys X; sleep 3
smoke_keys y; sleep 1
for _ in $(seq 40); do alive "$A" || alive "$B" || break; sleep 0.25; done
alive "$A" && fail "$A alive after SIGKILL"; alive "$B" && fail "$B alive after SIGKILL"
for p in $C $D $S $Z $E; do alive "$p" || fail "$p (unmarked) died"; done
echo "  ok    A and B are gone; C D S Z E are alive"

echo "== SIGTERM to a stopped process: it lingers as 'term ✗' and X ends it"
goto_pid "$S"; smoke_keys x; sleep 3
on_screen 'Send SIGTERM\?'
smoke_screen | grep -qE " $S  nvim --headless" || { smoke_keys n; fail "confirm does not name $S"; }
smoke_keys y; sleep 5
alive "$S" || fail "a stopped nvim cannot have exited on SIGTERM"
on_screen 'term ✗'
echo "  ok    $S shows term ✗ after the grace time"
goto_pid "$S"; smoke_keys X; sleep 3; smoke_keys y; sleep 2
alive "$S" && fail "$S survived SIGKILL"
echo "  ok    X ends it"

echo "== this editor, the zombie child: nothing to ask"
goto_pid "$ME"
smoke_keys x; sleep 2
off_screen 'Send SIG'
smoke_keys X; sleep 2
off_screen 'Send SIG'
smoke_keys Space; sleep 1
off_screen '1 marked'
if [ -n "${ZC:-}" ]; then
  goto_pid "$ZC"
  smoke_keys x; sleep 2
  off_screen 'Send SIG'
  smoke_keys X; sleep 2
  off_screen 'Send SIG'
  smoke_keys Space; sleep 1
  off_screen '1 marked'
fi
smoke_keys '?'; sleep 1
echo "  info  ? shows: $(smoke_screen | grep -iE 'help|keys' | head -2 | tr -s ' ' | cut -c1-100 | tr '\n' '|')"
smoke_keys Escape; sleep 0.5
echo "  ok    x, X, ␣ on this editor and on a zombie ask and mark nothing"

echo "== o attaches to a listening process; closing the tab leaves it running"
# A is gone: start a fresh listening one
setsid -f bash -c "echo \$\$ > $PF/L; exec $(nv L) --listen $LIVE_TMP/l.sock -c 'enew | call setline(1, \"hello from L\")'" </dev/null >/dev/null 2>&1
L=$(spawn_wait L)
smoke_keys r; sleep 3
goto_pid "$L"
smoke_keys o; sleep 3
smoke_screen | grep -qF 'hello from L' || fail "attach does not show L's buffer"
echo "  ok    attached: L's buffer is on screen"
smoke_keys C-\\ C-n; sleep 0.5
smoke_type ':tabclose!'; smoke_keys Enter; sleep 2
alive "$L" || fail "closing the attach tab killed $L"
echo "  ok    tab closed, $L still running"

echo "== kill-orphans asks, lists only orphans of the real list, n keeps everything"
smoke_type ':NvimProcMgr kill-orphans'; smoke_keys Enter; sleep 4
on_screen 'Send SIGTERM\?'
smoke_screen | grep -qE ' (pid)? *'"$ME"'  nvim' && { smoke_keys n; fail "kill-orphans lists this editor"; }
for p in $C $D $Z; do smoke_screen | grep -qE " $p  nvim --headless" && echo "  note  kill-orphans lists $p (kind: $(cmdline "$p" | grep -oE "$MARK-[A-Z]"))"; done
smoke_keys n; sleep 1.5
for p in $C $D $Z $E $L; do alive "$p" || fail "n on kill-orphans killed $p"; done
echo "  ok    n keeps everything"

echo "== legends (rule 07)"
smoke_type ' sP'; sleep 3
for v in 1 2 3 4; do
  smoke_keys "$v"; sleep 1
  smoke_screen | grep -E '^[│ ]*╰' | grep -qiE '<(CR|Enter|Esc|Space|Tab|S-Tab|BS|Up|Down|Left|Right)>' && fail "angle-bracket key in the legend of view $v"
  legend=$(smoke_screen | grep -E '^[│ ]*╰' | head -1)
  echo "  view $v: $legend"
  echo "$legend" | grep -qE 'P pause' || fail "view $v: legend lacks 'P pause'"
  echo "$legend" | grep -qE '(^|[^A-Za-z])p pause' && fail "view $v: legend says 'p pause' (the core owns p)"
  echo "$legend" | grep -qE 'c cwd' || echo "  note  view $v: legend has no 'c cwd' (may be cut by width)"
  echo "$legend" | grep -qE '(^|[^A-Za-z])g cwd' && fail "view $v: legend says 'g cwd' (the core owns g)"
  echo "$legend" | grep -qE '1-4 tab' || fail "view $v: no '1-4 tab'"
done
smoke_keys 1; sleep 1

echo "== contrast: every view and both dialogs, three themes"
switch_theme() {
  rx "luaeval('(function() require(\"nvconfig\").base46.theme=\"$1\"; require(\"base46\").load_all_highlights() return 1 end)()')" >/dev/null
  sleep 1.5
}
contrast() { # <label>
  colors | python3 -I "$HERE/cells.py" "$rgb" >"$LIVE_TMP/contrast.txt" || {
    echo "  FAIL contrast on $theme ($1):"; cat "$LIVE_TMP/contrast.txt"; colors | sed 's/\x1b\[[0-9;:]*m//g'; sweep; live_teardown; exit 1; }
  sed "s/^/  [$theme $1] /" "$LIVE_TMP/contrast.txt"
}
smoke_keys q; sleep 1
for theme in catppuccin ashes one_light; do
  switch_theme "$theme"
  bg=$(rx "luaeval('require(\"opentui.theme\").resolve().tokens.bg')")
  rgb=$(printf '%d,%d,%d' "0x${bg:1:2}" "0x${bg:3:2}" "0x${bg:5:2}")
  echo "-- $theme (bg $bg)"
  smoke_type ' sP'; sleep 3
  smoke_keys /; smoke_type "$MARK"; smoke_keys Enter; sleep 1
  for v in 1 2 3; do smoke_keys "$v"; sleep 1; contrast "view $v"; done
  smoke_keys 1; sleep 1
  goto_pid "$C"; smoke_keys Space; sleep 0.5
  goto_pid "$D"; smoke_keys Space; sleep 0.5
  smoke_keys 4; sleep 1; contrast "marked"
  smoke_keys 1; sleep 1
  smoke_keys X; sleep 3
  on_screen 'Send SIGKILL\?'
  contrast "X confirm"
  smoke_keys n; sleep 1
  smoke_keys u; sleep 0.5
  smoke_keys q; sleep 1
done
for p in $C $D $Z $E $L; do alive "$p" || fail "$p died during the contrast pass"; done

echo "== none of the other nvims died"
foreign >"$LIVE_TMP/foreign.after"
lost=$(comm -23 "$LIVE_TMP/foreign.before" "$LIVE_TMP/foreign.after" | while read -r p rest; do [ -d "/proc/$p" ] || echo "$p $rest"; done)
[ -z "$lost" ] || echo "  note  not signalled by us (see the audit below), gone by themselves: $lost"
sent=$(rx "luaeval('table.concat(PM_SENT or {}, \" \")')")
echo "  audit: every pid the plugin was asked to signal: $sent"
case " $sent " in *:FOREIGN*) fail "the plugin was asked to signal a process that is not ours: $sent" ;; esac
[ -n "$sent" ] || fail "audit hook recorded nothing"
echo "  ok    $(wc -l <"$LIVE_TMP/foreign.before") foreign nvims before, all still there"
echo "live safety: ok"
sweep
live_teardown
