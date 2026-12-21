import Quickshell

// Dev entry point: the floating capture bar ALONE, so it runs from the repo
// as a second Quickshell instance beside the live shell (about-dev.qml's
// arrangement). Only the "capture" IPC target; its scripts are the repo's
// (scriptDir is this directory's sibling), so a take from here exercises the
// repo's screenrecord.sh / capture-wait.sh / capture-probe.sh, not the live ones.
//
//   setsid quickshell -p ~/projects/hyprahaan/shell/capture-dev.qml </dev/null >/tmp/capture-dev.log 2>&1 &
//   qs -p ~/projects/hyprahaan/shell/capture-dev.qml ipc call capture open
ShellRoot {
    CaptureBar {}
}
