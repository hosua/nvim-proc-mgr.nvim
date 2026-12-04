# docs/tapes/confirm.tape: X asks first: the confirm lists what dies, with the unsaved-buffer warning.
# Regenerate:  bash docs/tapes/capture.sh confirm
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
Sleep 1s
Down
Space
Sleep 400ms
Space
Sleep 600ms
Type "X"
Sleep 3s
Screenshot docs/media/confirm.png
Sleep 500ms
Type "n"
Sleep 500ms
