#!/usr/bin/env bash
# Runs as PID 1 of a throwaway PID namespace (capture.sh: unshare -Urpf --mount-proc), so `ps`
# and /proc show only what this script starts and the owner's real process list never reaches a
# frame. It builds a believable set of editors under a fake home, then runs the editor the
# tape drives (that one is the `this` row).
set -u
export HOME=/tmp/pm-demo/home USER=dev LOGNAME=dev
cd "$HOME" || exit 1
mkdir -p work/api work/web scratch/old-notes
echo 'export const port = 8080' >work/api/server.ts
echo '<h1>web</h1>' >work/web/index.html

# One editor per shape. `exec -a nvim` keeps the command line short and the same on every machine.
start() { # <dir> <args...>: setsid, so this shell (PID 1) adopts it: an orphan
  local dir=$1; shift
  (cd "$dir" && setsid -f bash -c 'exec -a nvim nvim --headless --clean -n "$@"' _ "$@" </dev/null >/dev/null 2>&1)
}
# an orphan with an unsaved buffer and a language server job, listening (so the preview can look inside)
start "$HOME/work/api" --listen /tmp/pm-demo/api.sock \
  --cmd 'call jobstart(["bash","-c","exec -a typescript-language-server sleep 99999"])' \
  -c 'edit server.ts | call setline(1, "export const port = 9090")' server.ts
sleep 0.3
# an orphan with a clean buffer
start "$HOME/work/web" --listen /tmp/pm-demo/web.sock index.html
# a stale one: its directory is deleted
(cd "$HOME/scratch/old-notes" && setsid -f bash -c 'exec -a nvim nvim --headless --clean -n notes.md' </dev/null >/dev/null 2>&1)
sleep 0.5
rmdir "$HOME/scratch/old-notes"
# a headless test run under a live shell (not an orphan)
(cd "$HOME/work/api" && bash -c 'exec -a nvim nvim --headless --clean -n -c "sleep 1d"' </dev/null >/dev/null 2>&1 &) 
sleep 1
cd "$HOME/work/web" && clear
# Not `exec`: PID 1 must stay a shell. An nvim as PID 1 would adopt the fixtures and become their parent,
# and a nested nvim under a shell under an nvim hits the duplicate-row bug (see the tester report).
nvim --clean -n -u /tmp/pm-demo/init.lua
