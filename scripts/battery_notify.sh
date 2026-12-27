#!/bin/bash

# Battery notification script for Hyprland with SwayNC
# Dependencies: upower, libnotify
#
# It used to log every pass to /tmp/battery_notify.log: one line a second, and
# /tmp is tmpfs, so that was RAM. Measured 2026-11-06: 16.6 MB after three days
# of uptime, growing ~5.5 MB a day until reboot, and nothing ever read the file.

# Thresholds for low battery notifications
notify_levels=(20 10 5)
BAT0=$(ls /sys/class/power_supply | grep BAT0 | head -n 1)
last_notify=100
announced=0
tick=0
told_bar=""
SHELL_DIR="$(dirname "$(dirname "$(readlink -f "$0")")")/shell"
CARE="$(dirname "$(readlink -f "$0")")/battery-care.sh"

# Check if BAT0 was found
if [ -z "$BAT0" ]; then
    echo "battery_notify: no BAT0 in /sys/class/power_supply" >&2
    exit 1
fi

# Check if required files exist
if [ ! -f "/sys/class/power_supply/$BAT0/capacity" ] || [ ! -f "/sys/class/power_supply/$BAT0/status" ]; then
    echo "battery_notify: capacity or status file missing for $BAT0" >&2
    exit 1
fi

while true; do
    # Battery care's safety check, every 30 s: frees a pack the 80% limit has
    # left stopped. Detached, so nothing it does can delay a low-battery warning.
    if [ $((tick % 30)) -eq 0 ] && [ -x "$CARE" ]; then
        setsid "$CARE" guard </dev/null >/dev/null 2>&1 &
    fi
    tick=$((tick + 1))

    # Get battery percentage and status
    bat_lvl=$(cat /sys/class/power_supply/$BAT0/capacity 2>/dev/null)
    status=$(cat /sys/class/power_supply/$BAT0/status 2>/dev/null)

    # Check if reading was successful
    if [ -z "$bat_lvl" ] || [ -z "$status" ]; then
        sleep 60
        continue
    fi

    # The bar hears each change from here: UPower can be 30 s behind.
    if [ "$status" != "$told_bar" ]; then
        told_bar="$status"
        setsid timeout 5 qs -p "$SHELL_DIR" ipc call battery status "$status" </dev/null >/dev/null 2>&1 &
    fi

    # Once per plug-in. It was once per change of status, but a pack held at
    # the 80% limit can go between "Not charging" and "Charging" by itself.
    [ "$status" = "Discharging" ] && announced=0
    if [ "$status" = "Charging" ] && [ "$announced" -eq 0 ]; then
        announced=1
        notify-send -u normal -t 3000 "Charging Started ⚡️" "$bat_lvl% battery, now charging." -h string:x-canonical-private-synchronous:battery
    fi

    # Only send low battery notifications when discharging
    if [ "$status" = "Discharging" ]; then
        # Check if battery level has increased above last_notify
        if [ "$bat_lvl" -gt "$last_notify" ]; then
            last_notify=$bat_lvl
        fi

        # Check each notification level
        for notify_level in "${notify_levels[@]}"; do
            if [ "$bat_lvl" -le "$notify_level" ] && [ "$notify_level" -lt "$last_notify" ]; then
                notify-send -u critical -t 3000 "Low Battery ❗" "$bat_lvl% battery remaining." -h string:x-canonical-private-synchronous:battery
                last_notify=$bat_lvl
            fi
        done
    else
        # Reset last_notify when not discharging to allow notifications when discharging again
        last_notify=100
    fi

    # Sleep for 60 seconds
    sleep 1
done
