#!/usr/bin/env bash
# capture-probe.sh  mics | meter <source> | unmute <source> | camera
#
# What the floating capture bar (shell/CaptureBar.qml) asks the machine while
# it is open. Nothing here records or changes a default; the one write is
# `unmute`, which is the bar's "this mic is muted — click to unmute" flag.
#
#   mics    one JSON object: {"default": <source>, "mics": [{name,label,mute}]}
#           Real inputs only. pactl lists every sink's .monitor as a source
#           too (five of them on this machine against two microphones), and
#           a "mic" that is the speaker's monitor is desktop audio with the
#           wrong name — the bar already has a Desktop toggle for that.
#   meter   a peak level 0..1 per line, ~20 lines a second, until killed. The
#           bar runs it only while it is open with the mic armed.
#   camera  the first V4L2 capture node, or nothing. A UVC camera registers
#           two nodes (frames + metadata); gsr lists only capture modes, so
#           its first line is the one gsr can actually open.
set -u

case "${1:-}" in
mics)
    def=$(pactl get-default-source 2>/dev/null)
    # Labels shortened the way the bar has room for: "Raptor Lake-P/U/H
    # cAVS Digital Microphone" is the codec's name, and only its last words
    # tell two of them apart.
    pactl -f json list sources 2>/dev/null | jq -c --arg def "$def" '
        { default: $def,
          mics: [ .[] | select(.monitor_source == "" and (.properties["device.class"] // "") != "monitor")
                  | { name, mute,
                      label: (.description
                              | sub("^.*cAVS "; "") | sub(" Microphone$"; " mic")) } ] }' \
        || printf '{"default":"","mics":[]}\n'
    ;;
meter)
    [ -n "${2:-}" ] || exit 2
    exec python3 -I "$(dirname "$(readlink -f "$0")")/mic-meter.py" "$2"
    ;;
unmute)
    [ -n "${2:-}" ] || exit 2
    pactl set-source-mute "$2" 0
    ;;
camera)
    gpu-screen-recorder --list-v4l2-devices 2>/dev/null | head -n1 | cut -d'|' -f1
    ;;
*)
    printf 'usage: %s mics | meter <source> | unmute <source> | camera\n' "${0##*/}" >&2
    exit 2
    ;;
esac
