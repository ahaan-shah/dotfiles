#!/usr/bin/env bash
# screenrecord.sh  {start|stop|toggle|pause|hold on|off} [--target=full|region|window]
#                  [--audio=none|desktop|mic|both] [--mic=<pulse source>]
#                  [--camera=off|s|m|l] [--geometry="X,Y WxH"]
#
# --mic picks the microphone for THIS take only (a PipeWire source name, as
# `pactl list sources` gives it); the system default is never touched. Absent,
# the mic is default_input. --camera lays the webcam over the bottom-right
# corner at one of three sizes. Both exist for the floating capture bar
# (shell/CaptureBar.qml), which is where they are chosen.
#
# --geometry skips the picker for region/window and records that rectangle
# (logical, slurp's own format). It is how jarvis records a window it found by
# name ("record discord with sound") with no click.
#
# Screen recording, via gpu-screen-recorder.  Bound to SUPER+Print (toggle) and
# reachable from Settings -> Tools -> Capture, which opens the floating capture
# bar (shell/CaptureBar.qml) where the target, the soundtrack, the mic and the
# webcam are chosen; the keybind takes the defaults below.
#
# ── Why gpu-screen-recorder and not wf-recorder / wl-screenrec ────────────
# Two reasons, and the second one is the one that actually decided it.
#
# Capture path: both alternatives go through wlr-screencopy, which is a full
# framebuffer readback per frame.  This panel is 2880x1620 at 120Hz -- at 4
# bytes a pixel that is 2.2 GB/s off the GPU before anything is encoded.  gsr's
# kms backend reads the scanout plane directly and never makes that copy.
#
# Audio: the menu offers "video + audio + mic", and NEITHER alternative can do
# it.  wl-screenrec has no audio at all; wf-recorder takes one -a device, so
# desktop+mic means hand-building a PipeWire combined sink and tearing it down
# afterwards.  gsr takes  -a "default_output|default_input"  and merges them
# into one track.  See the MERGED comment in build_audio_args below for why one
# track and not two.
#
# ── The encoder, measured on this machine ────────────────────────────────
# `vainfo` on the Iris Xe (Raptor Lake-P, 0000:00:02.0 -- the iGPU that owns
# the internal panel; the RTX 3050 never renders this desktop) reports
# VAEntrypointEncSlice for H264 Main/High/ConstrainedBaseline and HEVC
# Main/Main10.  It does NOT report AV1: AV1 encode arrived with Arc and Meteor
# Lake, and Raptor Lake-P is neither.  So `-k h264` is a hardware path here and
# `-k av1` would silently fall back to the CPU, which at this resolution is the
# whole reason for using gsr in the first place.
#
# h264 over hevc deliberately, though hevc is also hardware here and about a
# third smaller: GitHub will not play HEVC, and the README preview video is the
# main thing these recordings get used for.
#
# ── 60fps on a 120Hz panel ───────────────────────────────────────────────
# Deliberate.  120fps at 2880x1620 roughly doubles the bitrate for something no
# player and no browser is going to show at 120.  It is also already the case
# that a 60fps recording at this resolution passes GitHub's 10 MB attachment
# limit in about eight seconds, so the README video needs an ffmpeg downscale
# regardless -- doubling the source framerate only makes that pass slower.
set -u

RECORDER=gpu-screen-recorder

# ── State, and why it is written the way it is ───────────────────────────
# The bar's indicator (Bar.qml, the `srec` block) and the Settings row that
# turns into "Stop recording" both watch STATE_FILE with one Quickshell
# FileView each, armed once at shell startup and never re-armed.
#
# FLAT FILES IN THE RUNTIME DIR, not a screenrecord/ subdirectory, and that is
# the whole point of this block.  Measured on Quickshell 0.3.1 with a stub
# shell (idle -> create -> rewrite -> mv-replace -> delete -> recreate):
# `FileView { watchChanges: true }` arms its inotify watch on the file's PARENT
# DIRECTORY, so a file that does not exist yet is fine -- its creation arrives
# as fileChanged -- and so is a mv that swaps the inode.  What is NOT fine is
# the parent directory itself being absent when the watch is armed: nothing is
# watched, nothing is re-armed, and the FileView is deaf for the life of the
# process.
#
# That is exactly what a screenrecord/ subdirectory did here.  $XDG_RUNTIME_DIR
# is tmpfs and empty at boot; the subdirectory was created by the first
# recording, which is always AFTER the shell has started and armed its watches.
# So the indicator never appeared -- not once per boot, not after the first
# recording, never -- while every recording itself worked perfectly.  It looked
# fine when it was written only because that session had already made a test
# recording before the shell was relaunched.  $XDG_RUNTIME_DIR itself always
# exists, so watching files directly in it cannot reproduce this.
#
# (The in-place rewrite below is kept, but it is NOT what that measurement
# says is required: state_write uses `printf >`, which truncates and rewrites
# the existing path, and a mv would in fact also be seen.  Cheap, and it keeps
# this identical to voxtype's state file beside it.)
#
# In the per-user runtime dir, which is 0700.  STATE_FILE holds a path that is
# read back on stop and handed to ffmpeg and mv, so a fixed name in
# world-writable /tmp is a name any other local account could create first and
# point wherever it liked.
RUNTIME_DIR="${XDG_RUNTIME_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}}"
STATE_FILE="$RUNTIME_DIR/screenrecord.state"       # idle | recording  (the bar reads this)
FILE_FILE="$RUNTIME_DIR/screenrecord.filename"     # path of the recording in flight
START_FILE="$RUNTIME_DIR/screenrecord.started-at"  # epoch seconds, for the bar's timer
# Epoch seconds gsr was ACTUALLY paused at; empty while it records. On
# resume the pause's length is added to START_FILE, so every clock reading
# started-at (the bar's dot, the capture bar) stays the RECORDED length
# without knowing pauses exist; while paused they freeze at this moment.
PAUSE_FILE="$RUNTIME_DIR/screenrecord.paused-at"
# Two reasons gsr can be paused, and it is paused while EITHER holds:
#   USER_FILE  the epoch of the user's Pause (the capture bar's button) while
#              it holds, empty otherwise; the epoch is also the expiry's token
#   HOLD_FILE  "1" while the capture bar is on screen mid-take. The bar is a
#              layer on the screen being filmed, and gsr's kms capture cannot
#              leave a layer out, so the take holds while the bar is up and
#              carries on once it is gone (released through capture-wait.sh,
#              which waits for the bar's layer to leave the screen). This is
#              what keeps the bar out of the video; the trim-at-stop that came
#              before it cut everything after a resume, because a resumed take
#              had the bar on screen until Stop (Ahaan: "The video seems to
#              cut off after a pause").
USER_FILE="$RUNTIME_DIR/screenrecord.user-paused"
HOLD_FILE="$RUNTIME_DIR/screenrecord.held"
# Epoch seconds the machine began going to sleep; see on_sleep / on_lock.
SLEEP_FILE="$RUNTIME_DIR/screenrecord.sleeping"
# Process-group id of the idle inhibitor held while gsr records; see inhibit_on.
INHIBIT_FILE="$RUNTIME_DIR/screenrecord.inhibit"

OUT_DIR="${SCREENRECORD_DIR:-$HOME/Videos/Screencasts}"

TARGET=full
AUDIO=none
MIC=""
CAMERA=off
HOLD_ARG=""
STAMP_ARG=""
# How long a take may sit paused before it is thrown away (seconds).
# Overridable for testing; Ahaan's number is fifteen minutes.
PAUSE_LIMIT="${SCREENRECORD_PAUSE_LIMIT:-900}"
GEOMETRY=""
ACTION="${1:-toggle}"
shift 2>/dev/null || true

for arg in "$@"; do
    case "$arg" in
        --target=*) TARGET="${arg#*=}" ;;
        --audio=*)  AUDIO="${arg#*=}"  ;;
        --mic=*)    MIC="${arg#*=}"    ;;
        --camera=*) CAMERA="${arg#*=}" ;;
        on|off)     HOLD_ARG="$arg" ;;     # `hold on|off`
        [0-9]*)     STAMP_ARG="$arg" ;;    # `expire <stamp>`
        --geometry=*) GEOMETRY="${arg#*=}" ;;
        *) printf '%s: unknown option %s\n' "${0##*/}" "$arg" >&2; exit 2 ;;
    esac
done

case "$TARGET" in full|region|window) ;; *)
    printf '%s: --target must be full, region or window\n' "${0##*/}" >&2; exit 2 ;; esac
case "$AUDIO" in none|desktop|mic|both) ;; *)
    printf '%s: --audio must be none, desktop, mic or both\n' "${0##*/}" >&2; exit 2 ;; esac
case "$CAMERA" in off|s|m|l) ;; *)
    printf '%s: --camera must be off, s, m or l\n' "${0##*/}" >&2; exit 2 ;; esac
# The source name goes into gsr's -a string, where | splits devices. A name
# carrying one would quietly become two devices; PipeWire's never do, so a
# name that does is not a source and is refused rather than passed on.
case "$MIC" in *'|'*|*';'*)
    printf '%s: --mic is not a source name\n' "${0##*/}" >&2; exit 2 ;; esac

note() { notify-send -a "Screen recording" "$@"; }

# ── Is one running? ──────────────────────────────────────────────────────
# `pgrep -f "^..."`, and both halves are the result of a measurement.
#
# NOT `pgrep -x`.  -x matches against the process NAME, which the kernel keeps
# in comm -- and comm is TASK_COMM_LEN, 16 bytes, so 15 characters plus a NUL.
# "gpu-screen-recorder" is 19.  The name on the process is therefore
# "gpu-screen-reco" and -x can never match the real one; pgrep says so out
# loud ("pattern that searches for process name longer than 15 characters will
# result in zero matches") and then returns nothing.
#
# That is not a cosmetic failure.  recording_active() would have answered
# "idle" while a recording was running, so `stop` would exit 0 having done
# nothing and `toggle` would start a SECOND recorder on top of the first --
# two encoders writing two files, and the bar stuck showing the first.
#
# -f matches the full command line, which is not truncated.  Anchoring it to
# ^ is what keeps it safe: this script's own command line is
# `bash .../screenrecord.sh stop`, which does not START with the pattern, so
# the anchored form cannot match the caller.  Verified -- an unanchored
# `pkill -f gpu-screen-recorder` from inside this script would match the
# script itself and kill the calling shell, which is a mistake this repo has
# made before and written down.
RECORDER_PAT="^gpu-screen-recorder"
recording_active() { pgrep -f "$RECORDER_PAT" >/dev/null; }

state_write() {
    mkdir -p "$RUNTIME_DIR" || return 1
    # Only in the no-XDG_RUNTIME_DIR fallback, where these land in
    # ~/.local/state rather than in the 0700 runtime dir.  0700 is systemd's
    # own mode for that directory, so this tightens rather than surprises --
    # and it is the mode FILE_FILE needs, since it holds a path that is read
    # back and handed to ffmpeg and mv.
    [ -n "${XDG_RUNTIME_DIR:-}" ] || chmod 700 "$RUNTIME_DIR" 2>/dev/null
    printf '%s' "$1" > "$STATE_FILE"      # in place -- see the note above
}

# The wait-for-the-menu-to-close gate is NOT here. It lives in
# scripts/capture-wait.sh, which the settings menu wraps every capture tool in
# — see that file's header for why it is a poll on `hyprctl layers` and why it
# is a wrapper rather than a function copied into four scripts. The keybind
# path calls this script directly and needs no gate: there is no menu open.

# ── Picking what to record ───────────────────────────────────────────────
# Prints the gsr -w argument, or exits non-zero when the user cancelled.
#
# Full screen resolves to the MONITOR NAME, not to its geometry.  Same kms
# backend either way, but naming the monitor skips the scaling arithmetic
# entirely and gsr captures the panel at its native 2880x1620.  Handing it a
# region instead would mean getting that arithmetic right, and there is no
# reason to take the risk on the one case that does not need it.
focused_monitor() {
    hyprctl monitors -j | jq -r '.[] | select(.focused == true) | .name'
}

# slurp returns LOGICAL coordinates -- 1440x810 on this 2x panel, not 2880x1620.
# gsr wants the region in the compositor's logical space too and scales to
# physical itself, so the numbers pass through untouched.  (grim does NOT work
# this way: it writes physical pixels, which is why ocr-region.sh has to divide
# and this does not.  The two are not interchangeable.)
#
# Rounded to even.  H.264 chroma subsampling needs even dimensions, and an odd
# logical width doubles to an even physical one only while the scale is exactly
# 2 -- which is true today and is not a thing to depend on.
#
# ── No screen freeze under the picker, unlike the screenshot path ────────
# omarchy freezes (hyprpicker -r -z) before every slurp, screenshots and
# recordings alike, and for a SCREENSHOT that is right: the thing being framed
# is the thing being captured, so it must not move between the drag and the
# grab.  A recording is the opposite case.  What is being framed is a region
# that is about to hold several seconds of MOVING content, and freezing it
# means choosing that region against a still of a moment that has already
# passed -- you cannot see the thing you are trying to fit in the box.  So the
# picker here runs over live content deliberately.
select_region() {
    local sel
    sel=$(slurp 2>/dev/null) || return 1
    [ -n "$sel" ] || return 1
    [[ $sel =~ ^(-?[0-9]+),(-?[0-9]+)[[:space:]]([0-9]+)x([0-9]+)$ ]] || return 1
    local x=${BASH_REMATCH[1]} y=${BASH_REMATCH[2]}
    local w=$(( BASH_REMATCH[3] - BASH_REMATCH[3] % 2 ))
    local h=$(( BASH_REMATCH[4] - BASH_REMATCH[4] % 2 ))
    [ "$w" -ge 2 ] && [ "$h" -ge 2 ] || return 1
    printf '%dx%d+%d+%d' "$w" "$h" "$x" "$y"
}

# ── Window capture is a fixed rectangle, and that is a real limitation ───
# gsr's kms backend cannot follow a window: only the xdg-desktop-portal backend
# (-w portal) can capture one as a window, and that path fails EGL DMA-BUF
# modifier import on some configurations and then cannot start recording at all
# -- which is why omarchy, where this approach came from, ships it off by
# default.  Not worth trading "records nothing" for "follows the window".
#
# So this reads the window's rectangle once and records that rectangle.  If the
# window is moved or resized mid-recording, the capture does not follow it; it
# keeps filming the patch of screen the window used to be on.  The notification
# on start says so, because a user who does not know that will only find out
# after the take.
# The same even-rounding as select_region, for a rectangle handed in rather
# than picked.
geometry_arg() {
    [[ $1 =~ ^(-?[0-9]+),(-?[0-9]+)[[:space:]]([0-9]+)x([0-9]+)$ ]] || return 1
    local w=$(( BASH_REMATCH[3] - BASH_REMATCH[3] % 2 ))
    local h=$(( BASH_REMATCH[4] - BASH_REMATCH[4] % 2 ))
    [ "$w" -ge 2 ] && [ "$h" -ge 2 ] || return 1
    printf '%dx%d+%d+%d' "$w" "$h" "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
}

select_window() {
    local sel
    sel=$(hyprctl clients -j | jq -r --arg ws "$(hyprctl monitors -j | jq -r '.[] | select(.focused == true) | .activeWorkspace.id')" \
        '[.[] | select(.workspace.id == ($ws | tonumber) and .hidden != true)
              | "\(.at[0]),\(.at[1]) \(.size[0])x\(.size[1])"] | unique[]' \
        | slurp -r 2>/dev/null) || return 1
    [ -n "$sel" ] || return 1
    [[ $sel =~ ^(-?[0-9]+),(-?[0-9]+)[[:space:]]([0-9]+)x([0-9]+)$ ]] || return 1
    local w=$(( BASH_REMATCH[3] - BASH_REMATCH[3] % 2 ))
    local h=$(( BASH_REMATCH[4] - BASH_REMATCH[4] % 2 ))
    printf '%dx%d+%d+%d' "$w" "$h" "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
}

# ── The soundtrack ───────────────────────────────────────────────────────
# MERGED, with a pipe, into ONE track -- not two -a flags.  Two -a flags give
# gsr two separate audio STREAMS in the mp4, and most players (mpv included,
# and every browser) play the first one and ignore the rest.  A recording made
# with "video + audio + mic" would then play back with the microphone silent
# and look like the mic capture had failed.  The pipe tells gsr to mix them.
build_audio_args() {
    local devices="" mic="${MIC:-default_input}"
    case "$AUDIO" in
        none)    return 0 ;;
        desktop) devices="default_output" ;;
        mic)     devices="$mic" ;;
        both)    devices="default_output|$mic" ;;
    esac
    printf '%s' "$devices"
}

# ── The webcam ───────────────────────────────────────────────────────────
# gsr 6 composites it itself: -w takes several sources joined by |, each with
# ;key=value options. The camera is the second source, pinned to the bottom-
# right corner (halign/valign=end) and pulled in off the edge by a negative
# x/y. Width and height are both a percentage of the VIDEO, so the box keeps
# the video's 16:9, which is also what this machine's UVC camera delivers.
# Measured 2026-12-21 on gsr 6.2.3: "1280x720+0+0|v4l2:/dev/video0;…" gives a
# 2560x1440 file with the camera in the corner; "monitor:eDP-1|v4l2:…" the
# full 2880x1620. Sizing it lets gsr pick the smallest mjpeg mode that covers
# the box (man page), which is the CPU-cheap path.
#
# First capture node only: a UVC camera registers two (video0 frames, video1
# metadata), and only the first is a capture device. Not hardware.env material
# — a camera is plugged and unplugged, so it is read at the moment of use.
camera_device() {
    gpu-screen-recorder --list-v4l2-devices 2>/dev/null | head -n1 | cut -d'|' -f1
}
camera_source() {
    local pct dev
    case "$CAMERA" in s) pct=18 ;; m) pct=24 ;; l) pct=32 ;; *) return 0 ;; esac
    dev=$(camera_device)
    [ -n "$dev" ] || return 1
    printf '|v4l2:%s;halign=end;valign=end;x=-2%%;y=-3%%;width=%d%%;height=%d%%' "$dev" "$pct" "$pct"
}

start_recording() {
    if ! command -v "$RECORDER" >/dev/null; then
        note -u critical "gpu-screen-recorder is not installed" \
             "sudo pacman -S gpu-screen-recorder"
        exit 1
    fi

    mkdir -p "$OUT_DIR" || { note -u critical "Cannot create $OUT_DIR"; exit 1; }
    mkdir -p "$RUNTIME_DIR"

    local w_arg
    case "$TARGET" in
        full)   w_arg=$(focused_monitor) ;;
        region|window) [ -n "$GEOMETRY" ] && { w_arg=$(geometry_arg "$GEOMETRY") || exit 1; } ;;&
        region) [ -n "$GEOMETRY" ] || w_arg=$(select_region) || exit 0 ;;   # cancelled: say nothing
        window) [ -n "$GEOMETRY" ] || w_arg=$(select_window) || exit 0 ;;
    esac
    [ -n "$w_arg" ] || { note -u critical "Nothing to record"; exit 1; }

    # The camera goes on AFTER the picker: a missing camera should cost the
    # take its overlay, not the take. The monitor needs gsr's monitor: prefix
    # once it is one of several sources; a region needs none.
    if [ "$CAMERA" != off ]; then
        local cam
        if cam=$(camera_source) && [ -n "$cam" ]; then
            [ "$TARGET" = full ] && w_arg="monitor:$w_arg"
            w_arg="$w_arg$cam"
        else
            note "No camera found" "Recording without the webcam"
        fi
    fi

    local file="$OUT_DIR/recording-$(date +'%Y-%m-%d_%H-%M-%S').mp4"
    local audio_args=()
    local devices
    devices=$(build_audio_args)
    [ -n "$devices" ] && audio_args=(-a "$devices" -ac aac)

    # -fm cfr: constant framerate.  gsr's default is variable, and a VFR mp4 is
    # what makes an otherwise fine recording stutter in browsers and refuse to
    # scrub cleanly in most editors.
    # -fallback-cpu-encoding yes: if VAAPI init fails for any reason, produce a
    # recording anyway rather than exiting.  It will be slow; it will exist.
    "$RECORDER" -w "$w_arg" -k h264 -f 60 -fm cfr -fallback-cpu-encoding yes \
                -o "$file" "${audio_args[@]}" >/dev/null 2>&1 &
    local pid=$!

    # ── State goes out NOW, not when the file appears ───────────────────
    # Ahaan, 2026-12-21: "The dot in the bar comes delayed. Should show up
    # the instant recording starts." It waited for gsr's output file, which
    # gsr creates only once the first frame is muxed — and on a still screen
    # its damage-driven capture can sit for seconds before that (observed:
    # state file still absent 4.5 s into a take). gsr is capturing from the
    # moment it runs, so the dot is told at spawn, and the poll below is
    # demoted to a failure check that takes it back down.
    printf '%s' "$file"        > "$FILE_FILE"
    printf '%s' "$(date +%s)"  > "$START_FILE"
    : > "$PAUSE_FILE"; : > "$USER_FILE"; : > "$HOLD_FILE"
    state_write recording

    # gsr creates the output file once it has actually opened the encoder, so
    # the file appearing is the signal that the recording really started --
    # checking only that the process is alive would call a VAAPI failure a
    # success for the second or so it takes to die.
    local i=0
    while [ "$i" -lt 50 ] && kill -0 "$pid" 2>/dev/null && [ ! -f "$file" ]; do
        sleep 0.1
        i=$((i + 1))
    done

    if ! kill -0 "$pid" 2>/dev/null; then
        note -u critical "Screen recording failed to start" \
             "gpu-screen-recorder exited immediately"
        state_write idle
        rm -f "$FILE_FILE" "$START_FILE"
        exit 1
    fi
    inhibit_on

    # No "recording started" notification.  The bar indicator appears in the
    # same moment this returns and says the same thing without covering a
    # corner of the screen you may be about to record.  It is also the only one
    # of the two that is still there ten seconds later, when the question is
    # "am I still recording?" rather than "did it start?".
}

stop_recording() {
    # ── Never stop a paused gsr ──────────────────────────────────────────
    # Measured on 6.2.3: SIGINT while paused exits 0 and leaves a file with
    # no moov atom ("moov atom not found") — the whole take unplayable. So a
    # paused take is unpaused and stopped in the same breath; 50 ms later
    # SIGINT added nothing measurable (2 s recorded, pause, unpause, stop →
    # 1.95 s file).
    if [ -n "$(cat "$PAUSE_FILE" 2>/dev/null)" ]; then
        pkill -SIGUSR2 -f "$RECORDER_PAT"
        sleep 0.05
    fi

    inhibit_off

    # SIGINT, not SIGTERM: gsr finalises the mp4 container on SIGINT and simply
    # dies on SIGTERM, leaving a file with no moov atom that nothing will play.
    pkill -SIGINT -f "$RECORDER_PAT"

    local i=0
    while pgrep -f "$RECORDER_PAT" >/dev/null && [ "$i" -lt 50 ]; do
        sleep 0.1
        i=$((i + 1))
    done

    state_write idle

    local file
    file=$(cat "$FILE_FILE" 2>/dev/null)
    rm -f "$FILE_FILE" "$START_FILE"
    : > "$PAUSE_FILE"; : > "$USER_FILE"; : > "$HOLD_FILE"

    if pgrep -f "$RECORDER_PAT" >/dev/null; then
        pkill -9 -f "$RECORDER_PAT"
        note -u critical "Screen recording error" \
             "Had to be force-killed after 5s — the video may be unplayable"
        return 1
    fi

    [ -n "$file" ] && [ -f "$file" ] || { note -u critical "Recording not saved"; return 1; }

    finalize "$file"

    # ── No thumbnail, deliberately ───────────────────────────────────────
    # An earlier version pulled a still out of the recording with ffmpeg and
    # passed it as -i.  Ahaan asked for text only, on both this and the
    # screenshot notification, and that removes a whole class of problem
    # rather than just some work: the thumbnail had to be written somewhere,
    # kept alive for as long as any card might re-resolve it, and cleaned up
    # afterwards.  Getting the lifetime wrong is what put Qt's broken-image
    # checkerboard in the toast -- Bar.qml's card is a plain `Image` bound to
    # iconFor(notif) and the same card is reused by the history list, so the
    # source is read again long after the toast appeared.  No image, no
    # lifetime, nothing to clean up.
    #
    # The body is the DURATION and the directory, and it is short because the
    # card wraps and then clips: the first version put the full timestamped
    # basename plus the directory in there and lost the end of it off the
    # bottom of the box.  The duration is also the one fact worth reading --
    # it is what says the take was the one you meant.
    local secs
    secs=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$file" 2>/dev/null)
    secs=${secs%.*}
    local dur="${secs:-0}s"
    [ "${secs:-0}" -ge 60 ] 2>/dev/null && dur="$((secs / 60))m $((secs % 60))s"

    note "Recording saved" "$dur · ~/Videos/Screencasts"
}

# ── The post-pass ────────────────────────────────────────────────────────
# Two fixes, one ffmpeg run, and it only touches what needs touching.
#
# The first frame is dropped.  gsr's first GOP can carry discardable warmup
# packets; a stream copy cannot trim those, because -ss on a copy rewinds to
# the keyframe and brings them back.  So the video is re-encoded ONLY when
# ffprobe actually finds a discardable packet in the first 200ms -- a clean
# recording stays on the fast copy path and finishes in well under a second.
#
# The audio, when there is any, gets the first 400ms hard-muted.  Opening a
# PipeWire capture makes a near-clipping transient around 130-200ms in, and it
# is loud enough that a fade-in cannot attenuate it; it has to be zeroed.  The
# 50ms fade after it is there so the step back to full gain is not itself a
# click.  loudnorm then brings the rest to -14 LUFS, which is roughly what
# every platform normalises to anyway.
finalize() {
    local file="$1"
    [ -f "$file" ] || return

    local vcodec=(-c:v copy)
    if [ "$(ffprobe -v error -select_streams v:0 -read_intervals %+0.2 \
                    -show_entries packet=flags -of csv=p=0 "$file" 2>/dev/null \
            | grep -c D)" -gt 0 ]; then
        vcodec=(-c:v libx264 -preset veryfast -crf 20)
    fi

    # +faststart moves the moov atom to the FRONT of the file.  gsr writes it
    # at the end, which is correct for a recorder (the index is not known until
    # the recording stops) but means a player has to seek to the end of the
    # file before it can start.  Locally that costs one seek and is invisible;
    # over HTTP it means a browser downloads the whole file before the first
    # frame, which is exactly what these recordings are for -- the README
    # preview video is served by GitHub.  Verified on a recording here: ftyp,
    # mdat, then moov at the very end.
    #
    # (It is NOT the reason mpv feels slow to open one.  Measured: mpv reaches
    # the first frame of a full 2880x1620 recording in 0.32s, and its window
    # takes ~1.1s to map for ANY file -- a 1280x720 clip measured slightly
    # slower than the big recording.  That is mpv's own startup, not the
    # container.)
    local args=(-y -ss 0.1 -i "$file" "${vcodec[@]}" -movflags +faststart)
    if [ "$(ffprobe -v error -select_streams a -show_entries stream=codec_type \
                    -of csv=p=0 "$file" 2>/dev/null | grep -c audio)" -gt 0 ]; then
        args+=(-af "volume=enable='lt(t,0.4)':volume=0,afade=t=in:st=0.4:d=0.05,loudnorm=I=-14:TP=-1.5:LRA=11")
    fi

    local tmp="${file%.mp4}-processed.mp4"
    if ffmpeg "${args[@]}" "$tmp" -loglevel quiet 2>/dev/null; then
        mv "$tmp" "$file"
    else
        # The unprocessed recording is a real recording.  A failed post-pass
        # must not cost the user the take.
        rm -f "$tmp"
    fi
}

# ── No idle lock while recording ─────────────────────────────────────────
# A lock discards the take (on_lock), and hypridle locks after 120 s with no
# input — so a hands-off recording (a demo, a video, a build) would be thrown
# away two minutes in. Ahaan, 2026-12-21: "block idle lock while recording
# ... While paused it works as usual." So a logind IDLE inhibitor is held
# exactly while gsr is actually recording: taken at start and on every
# un-pause, dropped on every pause (the bar's hold included — the user is at
# the bar then anyway), on stop and on discard. hypridle honours systemd
# inhibitors (ignore_systemd_inhibit is not set in hypridle.conf).
#
# The inhibitor's command is `tail --pid=<gsr> -f /dev/null`, not `sleep
# infinity`: if gsr dies some way this script never sees, the inhibitor
# ends with it rather than keeping the screen awake for good. setsid gives
# it its own process group (it is not a group leader here, so setsid does
# not fork and $! is that group), and the group is what gets killed, so
# systemd-inhibit and its tail go together.
inhibit_off() {
    local pg
    pg=$(cat "$INHIBIT_FILE" 2>/dev/null)
    [[ $pg =~ ^[0-9]+$ ]] && kill -- "-$pg" 2>/dev/null
    : > "$INHIBIT_FILE"
}
inhibit_on() {
    inhibit_off
    local gpid
    gpid=$(pgrep -f "$RECORDER_PAT" | head -n1)
    [ -n "$gpid" ] || return 0
    setsid systemd-inhibit --what=idle --mode=block --who="Screen recording" \
        --why="A screen recording is running" \
        tail --pid="$gpid" -f /dev/null </dev/null >/dev/null 2>&1 &
    printf '%s' "$!" > "$INHIBIT_FILE"
}

# ── Pause ────────────────────────────────────────────────────────────────
# gsr pauses and resumes on SIGUSR2 (man page, Signals) — a TOGGLE, so it is
# sent only when the wanted state differs from PAUSE_FILE's record of the
# actual one. The paused stretch is simply not in the file.
flag() { [ -n "$(cat "$1" 2>/dev/null)" ]; }
gsr_sync() {
    local want=0 now start since
    { flag "$USER_FILE" || flag "$HOLD_FILE"; } && want=1
    since=$(cat "$PAUSE_FILE" 2>/dev/null)
    if [ "$want" = 1 ] && [ -z "$since" ]; then
        pkill -SIGUSR2 -f "$RECORDER_PAT" || return 1
        date +%s > "$PAUSE_FILE"
        inhibit_off
    elif [ "$want" = 0 ] && [ -n "$since" ]; then
        pkill -SIGUSR2 -f "$RECORDER_PAT" || return 1
        # Slide the start forward by the pause, so started-at's readers
        # keep showing recorded time.
        start=$(cat "$START_FILE" 2>/dev/null)
        now=$(date +%s)
        [[ $start =~ ^[0-9]+$ && $since =~ ^[0-9]+$ ]] \
            && printf '%s' "$(( start + now - since ))" > "$START_FILE"
        : > "$PAUSE_FILE"
        inhibit_on
    fi
}
pause_toggle() {
    if flag "$USER_FILE"; then
        : > "$USER_FILE"
    else
        local stamp
        stamp=$(date +%s%N)
        printf '%s' "$stamp" > "$USER_FILE"
        # The expiry watch, detached (setsid + stdio on /dev/null: the
        # SIGPIPE rule) so it outlives this call. It is told the pause's
        # stamp and does nothing unless that same pause is still standing
        # when it wakes — a resume empties the file, a later pause writes
        # a new stamp, and either way this watcher just exits.
        setsid "$0" expire "$stamp" </dev/null >/dev/null 2>&1 &
    fi
    gsr_sync
}

# ── A pause left standing is thrown away ─────────────────────────────────
# Ahaan, 2026-12-21: "if I don't play a video after pausing it for longer
# than fifteen minutes throw that copy away and close the recording." A
# paused gsr is cheap but not free — measured over 10 s, full screen 60 fps
# with audio: 8.4% of one core recording, 1.7% paused, and ~220 MB resident
# either way — and a take nobody came back to for a quarter of an hour was
# abandoned. The file is deleted, not finalised: no "Recording saved" for a
# video nobody chose to finish. A bar hold does not count; only a Pause.
expire() {
    sleep "$PAUSE_LIMIT"
    [ -n "$STAMP_ARG" ] && [ "$(cat "$USER_FILE" 2>/dev/null)" = "$STAMP_ARG" ] || return 0
    discard "Paused for over $(( PAUSE_LIMIT / 60 )) min"
}

# ── Sleep, wake and lock ─────────────────────────────────────────────────
# Ahaan, 2026-12-21, in two asks: "If i hibernate/sleep while its paused, it
# should discard immediately", then "Even if its recording and i
# hibernate/sleep, recording should stop and be saved. And if screen locks
# while recording, stop and discard."
#
#   sleep, take paused     → discard
#   sleep, take recording  → stop and SAVE (a held take — the capture bar up —
#                            counts as recording; stop_recording un-pauses)
#   lock, not for a sleep  → discard
#
# The catch is that sleep LOCKS too: hypridle's before_sleep_cmd launches the
# lockscreen. So on_sleep runs first in that command, synchronously, and its
# only synchronous work is to write SLEEP_FILE; on_lock (called by
# lockscreen-launch.sh when it starts a new lock) leaves the take alone while
# that marker is under a minute old. The real work is forked detached, because
# hypridle does not wait for before_sleep_cmd and the lock must not wait on
# gsr. It may be frozen half done by the suspend; it carries on after wake,
# and on_wake (after_sleep_cmd) waits for it on the same flock before
# finishing anything it did not get to.
sleep_work() {
    exec 8>"$RUNTIME_DIR/screenrecord.sleep.lock"
    flock -w 30 8 || return 0
    recording_active || return 0
    if flag "$USER_FILE"; then
        discard "Paused when the machine went to sleep"
    else
        stop_recording
    fi
}
on_sleep() {
    date +%s > "$SLEEP_FILE"
    setsid "$0" sleep-work </dev/null >/dev/null 2>&1 &
}
on_wake() {
    sleep_work
    rm -f "$SLEEP_FILE"
}
on_lock() {
    local since
    since=$(cat "$SLEEP_FILE" 2>/dev/null)
    [[ $since =~ ^[0-9]+$ ]] && [ $(( $(date +%s) - since )) -lt 60 ] && return 0
    discard "The screen was locked"
}

# Stop gsr and delete the take: no finalise, no "Recording saved".
discard() {
    recording_active || return 0
    local file
    file=$(cat "$FILE_FILE" 2>/dev/null)
    inhibit_off
    pkill -SIGTERM -f "$RECORDER_PAT"
    local i=0
    while pgrep -f "$RECORDER_PAT" >/dev/null && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
    pgrep -f "$RECORDER_PAT" >/dev/null && pkill -9 -f "$RECORDER_PAT"
    [ -n "$file" ] && rm -f "$file"
    rm -f "$FILE_FILE" "$START_FILE"
    : > "$PAUSE_FILE"; : > "$USER_FILE"; : > "$HOLD_FILE"
    state_write idle
    note "Recording discarded" "$1"
}
hold() {
    case "$1" in
        on)  printf 1 > "$HOLD_FILE" ;;
        off) : > "$HOLD_FILE" ;;
        *)   return 2 ;;
    esac
    gsr_sync
}

case "$ACTION" in
    pause)  recording_active || exit 0; pause_toggle ;;
    hold)   recording_active || exit 0; hold "$HOLD_ARG" ;;
    expire) expire ;;
    on-sleep)   on_sleep ;;
    sleep-work) sleep_work ;;
    on-wake)    on_wake ;;
    on-lock)    on_lock ;;
    start)  recording_active && exit 0; start_recording ;;
    stop)   recording_active || exit 0; stop_recording  ;;
    toggle) if recording_active; then stop_recording; else start_recording; fi ;;
    status) recording_active && echo recording || echo idle ;;
    *) printf 'usage: %s {start|stop|toggle|pause|hold on|off|on-sleep|on-wake|on-lock|status} [--target=full|region|window] [--audio=none|desktop|mic|both] [--mic=SRC] [--camera=off|s|m|l]\n' \
              "${0##*/}" >&2; exit 2 ;;
esac
