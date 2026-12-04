# docs/tapes/orphans.tape: the Orphans and stale view.
# Regenerate:  bash docs/tapes/capture.sh orphans
Require bash
Set Shell "bash"
Set FontSize 14
Set Width 1500
Set Height 760
Set Padding 12
Set TypingSpeed 40ms
Set Theme "Catppuccin Mocha"
Set CursorBlink false

Hide
Type "export PS1='$ ' HISTFILE=/dev/null PM_DIR=/tmp/pm-demo/plugin POPUP_DIR=/tmp/pm-demo/popup PLENARY_DIR=/tmp/pm-demo/plenary OPENTUI_DIR=/tmp/pm-demo/opentui"
Enter
Type "clear; exec unshare -Urpf --mount-proc bash /tmp/pm-demo/inner.sh"
Enter
Sleep 4s
Show

Type ":NvimProcMgr"
Enter
Sleep 3s
Type "3"
Sleep 1500ms
Screenshot docs/media/orphans.png
Sleep 500ms
