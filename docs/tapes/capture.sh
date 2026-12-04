#!/usr/bin/env bash
# Regenerates the README media in docs/media/ with vhs, no AI needed.
#   overview.tape  -> overview.png     orphans.tape -> orphans.png
#   peek.tape      -> peek.png         confirm.tape -> confirm.png
# Each tape runs the editor inside a fresh PID namespace (unshare -Urpf --mount-proc) holding only
# fixtures under /tmp/pm-demo, so a frame can never show the real process list, user or home.
# Needs: vhs, unshare with user namespaces, nvim, a built opentui.nvim (OPENTUI_DIR), popup.nvim, plenary.
#   OPENTUI_DIR=<built opentui.nvim> bash docs/tapes/capture.sh [overview|orphans|peek|confirm]
set -euo pipefail
REPO="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../.." && pwd)"
ONLY="${1:-}"
command -v vhs >/dev/null || { echo "error: vhs not found" >&2; exit 1; }
OT=${OPENTUI_DIR:-$HOME/dev/hosua/nvim/submodules/opentui.nvim}
PU=${POPUP_DIR:-$HOME/dev/hosua/nvim/submodules/popup.nvim}
PL=${PLENARY_DIR:-$HOME/.local/share/nvim/lazy/plenary.nvim}
[ -x "$OT/bin/opentui-nvim" ] || { echo "error: $OT has no built bin/opentui-nvim" >&2; exit 1; }
cd "$REPO"
for tape in overview orphans peek confirm; do
  [ -z "$ONLY" ] || [ "$ONLY" = "$tape" ] || continue
  rm -rf /tmp/pm-demo
  mkdir -p /tmp/pm-demo/home
  ln -s "$REPO" /tmp/pm-demo/plugin
  ln -s "$OT" /tmp/pm-demo/opentui
  ln -s "$PU" /tmp/pm-demo/popup
  ln -s "$PL" /tmp/pm-demo/plenary
  cp docs/tapes/init.lua /tmp/pm-demo/init.lua
  cp docs/tapes/demo_inner.sh /tmp/pm-demo/inner.sh
  vhs "docs/tapes/$tape.tape"
  # whatever the namespace held died with it; the fixtures are only files
  rm -rf /tmp/pm-demo
done
