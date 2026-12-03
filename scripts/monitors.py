#!/usr/bin/env python3
# monitors.py — every connected display's resolution, refresh rate, scale,
# rotation, arrangement, mirroring and adaptive sync, as a preference store the
# settings menu drives (Setup › Monitors).
#
#   monitors.py list                      rows for Settings.qml (format below)
#   monitors.py set   <output> <KEY> <V>  change one thing, persist it, apply it
#   monitors.py reset <output>            forget the monitor, re-parse the config
#
# ── Why this exists ────────────────────────────────────────────────────────
# Setup › Monitors used to launch nwg-displays. It wrote ~/.config/hypr/
# monitors.lua, and NOTHING reads that file: hyprland.lua has never required
# it (checked 2026-11-18, grep finds no reference), so every change made there
# lasted until the next `hyprctl reload` at best. The only monitor rule in
# force was the primary's, built from hardware.env. An external screen had no
# rule at all and no way to get one.
#
# ── The store ──────────────────────────────────────────────────────────────
# ~/.config/scripts/monitors.conf, KEY="value" — the shape hardware.env,
# ui.conf and window.conf share, read by the same read_env_file() in
# hyprland.lua, so a stray line can never execute anything. One block per
# monitor, numbered from 1 and renumbered on every write:
#
#   MON_1_MATCH     what hl.monitor's `output` is given: "desc:<EDID desc>",
#                   so a screen keeps its settings on whichever port it is
#                   plugged into, or the port name when the description is
#                   empty or shared by two connected screens (two identical
#                   monitors with no serial would otherwise be one rule)
#   MON_1_NAME      the port it was last seen on; how hyprland.lua knows a
#                   record covers PRIMARY_MONITOR and skips hardware.env's rule
#   MON_1_MODE      WxH@rate        MON_1_POSITION  XxY (logical px)
#   MON_1_SCALE     decimal; hyprland.lua snaps it to the 1/120 grid
#   MON_1_TRANSFORM 0..3, 4..7 kept MON_1_VRR       0 off, 1 on, 2 fullscreen
#   MON_1_MIRROR    port name or "" MON_1_DISABLED  1 or 0
#   MON_1_PLACE     this script's only private key: "right:eDP-1" etc., or
#                   "fixed". POSITION is what Hyprland is given; PLACE is why,
#                   so a change of size or rotation can recompute it.
#
# The basename is deliberate: backup_configs.sh excludes "monitors.conf" at
# any depth (it was nwg-displays' file), so this machine-specific store stays
# out of the public mirror without that script changing.
#
# A monitor with no record is described by hyprctl, live. A record appears
# the first time something about that monitor is set — or when a neighbour's
# change moves it, since its new position has to survive a reload too.
#
# ── Both halves of a set, in this order ────────────────────────────────────
# Write the store, then `hyprctl eval 'hl.monitor{...}'`: window-rules.sh's
# order and its reason. A value that applies but does not persist reverts on
# the next reload (a wallpaper change reloads), which is the failure this
# file exists to prevent.
#
# Live applies use the record's own selector (desc: where it has one), the
# same string the config will hand hl.monitor at the next parse. A runtime
# rule for "eDP-1" beating the config's "eDP-1" rule is measured (the display
# panel's scale buttons, since 2026-09); whether a newer NAME rule beats an
# older desc: one is not, so nothing here depends on it. Each apply is read
# back, and one the compositor did not take is retried by port name with a
# warning — so a desc: that fails to match shows up as a message, not as a
# menu that silently does nothing. (Not measured on the live session when
# written, 2026-11-18: testing it means changing a live screen.)
#
# ── Scale ──────────────────────────────────────────────────────────────────
# The display panel's arithmetic (Bar.qml dispCleanScale), not a second
# opinion: Hyprland needs a whole-pixel logical size, toasts "Invalid scale
# passed to monitor" and snaps otherwise. So the offered scales are the ones
# on the 1/120 grid that divide both dimensions, searched outward from each
# preset, and eval is handed the exact fraction ("160/120"), never 1.3333,
# which is 0.05 px short of whole on a 2880-wide panel.
#
# Python rather than bash because the arrangement is arithmetic over every
# connected screen (logical sizes, relations, normalising away negative
# coordinates) and jq + awk for that is unreadable. Run from a terminal with
# no Quickshell, like every other script the menu drives.
#
# ── Listing format ─────────────────────────────────────────────────────────
# window-rules.sh's columns, so Settings.qml parses both with one branch,
# plus an 11th:
#   id  label  description  kind  value  unit  min  max  step  group  group-trail
# id is "<port>|<KEY>". kind is "bool" or "enum:v=Label|v=Label"; the labels
# are why "=" was added to the enum syntax — "right:eDP-1" is a value, not
# something to show. group is the monitor's sub-page, "" when only one is
# connected (one screen gets its settings directly, no door in front).

import json
import os
import re
import subprocess
import sys
import tempfile
import time

CONF_DIR = os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config"), "scripts")
STORE = os.path.join(CONF_DIR, "monitors.conf")
FIELDS = ["MATCH", "NAME", "MODE", "POSITION", "PLACE", "SCALE", "TRANSFORM", "VRR", "MIRROR", "DISABLED"]

# Hyprland's transform takes 0..7: the four rotations, then the same four
# mirrored. Only the rotations are offered. Mirrored output is for rear
# projection and teleprompter glass, neither of which this machine has, and
# picking one by accident reverses the pointer, so clicking back out is hard
# (Ahaan, 2026-11-19: "flipping seems very crazy"). A screen already at 4..7
# -- set by hand, or by the 8-value list this replaced -- still lists its
# value, like an unlisted resolution does, so it can be moved off.
TRANSFORMS = ["Normal", "90°", "180°", "270°"]
MIRRORED = ["Flipped", "Flipped 90°", "Flipped 180°", "Flipped 270°"]
VRRS = {"0": "Off", "1": "On", "2": "Fullscreen only"}
# Presets the scale row offers, before cleaning. Each is snapped to the
# nearest clean scale for the mode, duplicates dropped, so a 1920x1080 panel
# and a 2880x1620 one each get their own true ladder.
PRESETS = [1, 1.25, 4 / 3, 1.5, 1.6, 5 / 3, 1.75, 1.8, 2, 2.25, 2.4, 2.5, 8 / 3, 3]
# Smallest logical height offered. Below ~600 logical px the bar, the dock
# and a window's title row leave nothing to work in: 2880x1620 tops out at
# 2.5 (648), a 2560x1440 at 2.13 (675), 1920x1080 at 1.8 (600).
MIN_LOGICAL_H = 600


def die(msg):
    print("monitors: " + msg, file=sys.stderr)
    sys.exit(1)


def warn(msg):
    print("monitors: " + msg, file=sys.stderr)


# ── reading the compositor ────────────────────────────────────────────────
def live_monitors():
    try:
        out = subprocess.run(["hyprctl", "-j", "monitors", "all"], capture_output=True,
                             text=True, timeout=5).stdout
        return json.loads(out or "[]")
    except (OSError, ValueError, subprocess.SubprocessError):
        return []


def parse_modes(m):
    """[(w, h, rate_str)] from availableModes ("2880x1620@120.00Hz")."""
    out = []
    for s in m.get("availableModes") or []:
        mm = re.match(r"^(\d+)x(\d+)@([\d.]+)Hz$", s)
        if mm:
            out.append((int(mm.group(1)), int(mm.group(2)), mm.group(3)))
    return out


def fmt_num(v, places=4):
    s = ("%." + str(places) + "f") % v
    return s.rstrip("0").rstrip(".")


def builtin(name):
    return re.match(r"^(eDP|LVDS|DSI)", name) is not None


def short_label(m):
    if builtin(m["name"]):
        return "Built-in"
    model = (m.get("model") or "").strip()
    make = (m.get("make") or "").strip()
    # A model that is a bare hex id ("0x4180") says nothing; the make does.
    if model and not re.match(r"^0x[0-9A-Fa-f]+$", model):
        return model
    return make or m["name"]


def group_title(m):
    return short_label(m) + " (" + m["name"] + ")"


# ── the store ─────────────────────────────────────────────────────────────
def read_store():
    recs = {}
    try:
        with open(STORE) as f:
            for line in f:
                mm = re.match(r'^MON_(\d+)_([A-Z]+)="(.*)"\s*$', line)
                if mm:
                    recs.setdefault(int(mm.group(1)), {})[mm.group(2)] = mm.group(3)
    except FileNotFoundError:
        pass
    return [recs[k] for k in sorted(recs) if recs[k].get("MATCH")]


def write_store(records):
    os.makedirs(CONF_DIR, exist_ok=True)
    lines = [
        "# Written by scripts/monitors.py (Settings > Setup > Monitors). Read by",
        "# hyprland.lua at parse time; one block per monitor, matched by MATCH.",
        "# Edit through the menu or `monitors.py set`, not by hand: the numbering",
        "# is rewritten on every save.",
    ]
    for i, r in enumerate(records, 1):
        lines.append("")
        for k in FIELDS:
            v = str(r.get(k, "")).replace('"', "")
            lines.append('MON_%d_%s="%s"' % (i, k, v))
    # Atomic, as every writer of a file hyprland.lua parses is: a reload racing
    # a half-written store would parse half the monitors.
    fd, tmp = tempfile.mkstemp(prefix=".monitors.", dir=CONF_DIR)
    with os.fdopen(fd, "w") as f:
        f.write("\n".join(lines) + "\n")
    os.chmod(tmp, 0o644)
    os.replace(tmp, STORE)


def selector(m, mons):
    desc = (m.get("description") or "").strip()
    if not desc or '"' in desc or "'" in desc:
        return m["name"]
    if sum(1 for o in mons if (o.get("description") or "").strip() == desc) > 1:
        return m["name"]
    return "desc:" + desc


def find_record(records, m):
    desc = "desc:" + (m.get("description") or "").strip()
    for r in records:
        if r.get("MATCH") == desc:
            return r
    for r in records:
        if r.get("MATCH") == m["name"]:
            return r
    return None


def nearest_rate(modes, w, h, rate):
    cands = [r for (mw, mh, r) in modes if mw == w and mh == h]
    if not cands:
        return fmt_num(rate, 2) if rate else "60"
    return min(cands, key=lambda r: abs(float(r) - float(rate or 0)))


def seed(m, mons):
    """A record describing what the monitor is doing right now."""
    modes = parse_modes(m)
    w, h = int(m.get("width") or 0), int(m.get("height") or 0)
    if (w <= 0 or h <= 0) and modes:          # disabled: hyprctl may report 0x0
        w, h = modes[0][0], modes[0][1]
    rate = nearest_rate(modes, w, h, m.get("refreshRate") or 0)
    mirror = str(m.get("mirrorOf") or "none")
    if mirror == "none":
        mirror = ""
    elif mirror.isdigit():                     # an id rather than a port name
        hit = [o["name"] for o in mons if str(o.get("id")) == mirror]
        mirror = hit[0] if hit else ""
    return {
        "MATCH": selector(m, mons), "NAME": m["name"],
        "MODE": "%dx%d@%s" % (w, h, rate),
        "POSITION": "%dx%d" % (int(m.get("x") or 0), int(m.get("y") or 0)),
        "PLACE": "fixed",
        "SCALE": fmt_num(float(m.get("scale") or 1)),
        "TRANSFORM": str(int(m.get("transform") or 0)),
        "VRR": "1" if m.get("vrr") else "0",
        "MIRROR": mirror,
        "DISABLED": "1" if m.get("disabled") else "0",
    }


def effective(records, m, mons):
    r = find_record(records, m)
    if r is None:
        return seed(m, mons)
    s = seed(m, mons)
    out = dict(s)
    out.update({k: v for k, v in r.items() if k in FIELDS})
    out["NAME"] = m["name"]
    # A record written before a field existed falls back to what is live.
    for k in FIELDS:
        if out.get(k) is None:
            out[k] = s[k]
    return out


# ── geometry ──────────────────────────────────────────────────────────────
def mode_wh(rec):
    mm = re.match(r"^(\d+)x(\d+)", rec.get("MODE", ""))
    return (int(mm.group(1)), int(mm.group(2))) if mm else (1920, 1080)


def mode_rate(rec):
    mm = re.match(r"^\d+x\d+@([\d.]+)", rec.get("MODE", ""))
    return mm.group(1) if mm else ""


def s120(v):
    return int(round(float(v) * 120))


def clean_scale(w, h, v):
    """Bar.qml's dispCleanScale: nearest 1/120 step that divides both sides."""
    want = s120(v)
    for off in range(0, 61):
        for cand in ([want] if off == 0 else [want + off, want - off]):
            if cand > 0 and (w * 120) % cand == 0 and (h * 120) % cand == 0:
                return cand
    return want


def scale_options(rec):
    w, h = mode_wh(rec)
    seen = {}
    for p in PRESETS:
        c = clean_scale(w, h, p)
        if h * 120 / c >= MIN_LOGICAL_H:
            seen[c] = True
    seen[clean_scale(w, h, float(rec["SCALE"]))] = True   # the one in force, always
    return sorted(seen)


def logical(rec):
    w, h = mode_wh(rec)
    sc = clean_scale(w, h, float(rec["SCALE"])) / 120
    lw, lh = int(round(w / sc)), int(round(h / sc))
    if int(rec.get("TRANSFORM") or 0) % 2 == 1:
        lw, lh = lh, lw
    return lw, lh


def parse_pos(rec):
    mm = re.match(r"^(-?\d+)x(-?\d+)$", rec.get("POSITION", ""))
    return (int(mm.group(1)), int(mm.group(2))) if mm else (0, 0)


def in_layout(rec):
    return rec.get("DISABLED") != "1" and not rec.get("MIRROR")


def relayout(states):
    """Resolve every PLACE into a POSITION, then shift the whole arrangement so
    nothing sits at a negative coordinate. Mutates states (name -> record)."""
    active = [n for n in states if in_layout(states[n])]
    pos = {}

    def resolve(n, stack):
        if n in pos:
            return
        rec = states[n]
        place = rec.get("PLACE") or "fixed"
        mm = re.match(r"^(right|left|above|below):(.+)$", place)
        if mm and mm.group(2) in active and mm.group(2) not in stack:
            ref = mm.group(2)
            resolve(ref, stack + [n])
            rx, ry = pos[ref]
            rw, rh = logical(states[ref])
            w, h = logical(rec)
            pos[n] = {"right": (rx + rw, ry), "left": (rx - w, ry),
                      "above": (rx, ry - h), "below": (rx, ry + h)}[mm.group(1)]
        else:
            pos[n] = parse_pos(rec)

    for n in active:
        resolve(n, [])
    if pos:
        minx = min(p[0] for p in pos.values())
        miny = min(p[1] for p in pos.values())
        dx, dy = (-minx if minx < 0 else 0), (-miny if miny < 0 else 0)
        for n, (x, y) in pos.items():
            states[n]["POSITION"] = "%dx%d" % (x + dx, y + dy)


def infer_place(n, states):
    """The relation the current geometry already satisfies, so the Position
    row reads "Right of Built-in" instead of "At 1440, 0" for a screen nobody
    has arranged through this menu yet."""
    rec = states[n]
    if not in_layout(rec):
        return "fixed"
    x, y = parse_pos(rec)
    w, h = logical(rec)
    for o, orec in states.items():
        if o == n or not in_layout(orec):
            continue
        ox, oy = parse_pos(orec)
        ow, oh = logical(orec)
        if (x, y) == (ox + ow, oy):
            return "right:" + o
        if (x, y) == (ox - w, oy):
            return "left:" + o
        if (x, y) == (ox, oy - h):
            return "above:" + o
        if (x, y) == (ox, oy + oh):
            return "below:" + o
    return "fixed"


# ── applying ──────────────────────────────────────────────────────────────
def lua_str(v):
    return "'" + str(v).replace("\\", "\\\\").replace("'", "\\'") + "'"


def lua_spec(rec, output):
    if rec.get("DISABLED") == "1":
        return "hl.monitor({ output = %s, disabled = true })" % lua_str(output)
    w, h = mode_wh(rec)
    sc = clean_scale(w, h, float(rec["SCALE"]))
    parts = ["output = %s" % lua_str(output),
             "mode = '%s'" % rec["MODE"],
             "position = '%s'" % rec["POSITION"],
             "scale = %d/120" % sc,
             "transform = %d" % int(rec.get("TRANSFORM") or 0),
             "vrr = %d" % int(rec.get("VRR") or 0)]
    if rec.get("MIRROR"):
        parts.append("mirror = '%s'" % rec["MIRROR"])
    return "hl.monitor({ " + ", ".join(parts) + " })"


def _eval(lua):
    try:
        r = subprocess.run(["hyprctl", "eval", lua], capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.SubprocessError) as e:
        return "could not reach hyprctl (%s)" % e
    out = (r.stdout + r.stderr).strip()
    if r.returncode != 0 or (out and out.lower() != "ok"):
        return out or "exit %d" % r.returncode
    return ""


def apply(rec):
    name = rec["NAME"]
    sel = rec.get("MATCH") or name
    err = _eval(lua_spec(rec, sel))
    if err:
        warn("Hyprland said: %s (saved; applies at the next reload)" % err)
        return
    if sel == name:
        return
    # Read back. Mode changes land within the eval on this machine; the short
    # wait is for a slow external panel's modeset.
    for _ in range(4):
        live = {m["name"]: m for m in live_monitors()}
        if name not in live or same_live(rec, live[name]):
            return
        time.sleep(0.15)
    err = _eval(lua_spec(rec, name))
    warn("the %s rule did not take, so it was applied by port name%s"
         % (sel, (": " + err) if err else "; it may not survive a reload"))


def same_live(rec, m):
    """Would applying rec change anything this monitor is showing?"""
    if (rec.get("DISABLED") == "1") != bool(m.get("disabled")):
        return False
    if rec.get("DISABLED") == "1":
        return True
    w, h = mode_wh(rec)
    if (w, h) != (int(m.get("width") or 0), int(m.get("height") or 0)):
        return False
    if abs(float(mode_rate(rec) or 0) - float(m.get("refreshRate") or 0)) > 0.5:
        return False
    if parse_pos(rec) != (int(m.get("x") or 0), int(m.get("y") or 0)):
        return False
    if abs(clean_scale(w, h, float(rec["SCALE"])) / 120 - float(m.get("scale") or 0)) > 0.001:
        return False
    if int(rec.get("TRANSFORM") or 0) != int(m.get("transform") or 0):
        return False
    return True


# ── commands ──────────────────────────────────────────────────────────────
def connected():
    mons = live_monitors()
    if not mons:
        die("hyprctl reported no monitors (is Hyprland running?)")
    # Built-in first, then left to right, so the page reads like the desk.
    mons.sort(key=lambda m: (0 if builtin(m["name"]) else 1, int(m.get("x") or 0), m["name"]))
    return mons


def states_for(mons, records):
    return {m["name"]: effective(records, m, mons) for m in mons}


def cmd_list():
    mons = connected()
    records = read_store()
    states = states_for(mons, records)
    many = len(mons) > 1
    lines = []

    def row(m, key, label, kind, value, gtrail):
        desc = "%s %s %s" % (m.get("description") or "", m["name"], label)
        lines.append("\t".join([m["name"] + "|" + key, label, desc, kind, value,
                                "", "", "", "", group_title(m) if many else "", gtrail]))

    def enum(pairs):
        return "enum:" + "|".join("%s=%s" % (v, l) for v, l in pairs)

    for m in mons:
        rec = states[m["name"]]
        w, h = mode_wh(rec)
        rate = mode_rate(rec)
        sc = clean_scale(w, h, float(rec["SCALE"]))
        if rec.get("DISABLED") == "1":
            gtrail = "off"
        elif rec.get("MIRROR"):
            gtrail = "mirroring " + rec["MIRROR"]
        else:
            gtrail = "%d×%d · %s Hz · %s×" % (w, h, fmt_num(float(rate or 0), 2), fmt_num(sc / 120, 2))

        if many:
            row(m, "ENABLED", "Enabled", "bool", "false" if rec.get("DISABLED") == "1" else "true", gtrail)
        if rec.get("DISABLED") == "1":
            continue

        modes = parse_modes(m)
        sizes = sorted({(mw, mh) for (mw, mh, _) in modes}, key=lambda s: (-s[0] * s[1], -s[0]))
        if (w, h) not in sizes:
            sizes.insert(0, (w, h))
        row(m, "RESOLUTION", "Resolution",
            enum([("%dx%d" % s, "%d×%d" % s) for s in sizes]), "%dx%d" % (w, h), gtrail)

        rates = sorted({r for (mw, mh, r) in modes if (mw, mh) == (w, h)}, key=float, reverse=True)
        if rate and rate not in rates:
            rates.insert(0, rate)
        row(m, "REFRESH", "Refresh rate",
            enum([(r, fmt_num(float(r), 2) + " Hz") for r in rates]), rate, gtrail)

        row(m, "SCALE", "Scale",
            enum([(fmt_num(c / 120), fmt_num(c / 120, 2) + "×") for c in scale_options(rec)]),
            fmt_num(sc / 120), gtrail)

        tf = int(rec.get("TRANSFORM") or 0)
        tfs = list(enumerate(TRANSFORMS))
        if 4 <= tf <= 7:
            tfs.append((tf, MIRRORED[tf - 4]))
        row(m, "ROTATION", "Rotation",
            enum([(str(i), t) for i, t in tfs]), str(tf), gtrail)

        others = [o for o in mons if o["name"] != m["name"]]
        layout_others = [o for o in others if in_layout(states[o["name"]])]
        if many and not rec.get("MIRROR") and layout_others:
            place = rec.get("PLACE") or "fixed"
            if place == "fixed":
                place = infer_place(m["name"], states)
            pairs = []
            for o in layout_others:
                lab = short_label(o)
                if not builtin(o["name"]):
                    lab += " (" + o["name"] + ")"
                for rel, word in (("right", "Right of"), ("left", "Left of"),
                                  ("above", "Above"), ("below", "Below")):
                    pairs.append(("%s:%s" % (rel, o["name"]), "%s %s" % (word, lab)))
            if place == "fixed" or place not in [p[0] for p in pairs]:
                x, y = parse_pos(rec)
                place = "fixed"
                pairs.insert(0, ("fixed", "At %d, %d" % (x, y)))
            row(m, "POSITION", "Position", enum(pairs), place, gtrail)

        if many:
            targets = [o for o in others if in_layout(states[o["name"]])]
            # "Mirror ‹ Built-in ›": the row title already says what it does.
            pairs = [("none", "Off")] + [(o["name"], short_label(o) +
                                          ("" if builtin(o["name"]) else " (" + o["name"] + ")"))
                                         for o in targets]
            cur = rec.get("MIRROR") or "none"
            if cur not in [p[0] for p in pairs]:
                pairs.append((cur, cur))
            row(m, "MIRROR", "Mirror", enum(pairs), cur, gtrail)

        # Adaptive sync only where the panel can do it: this laptop's eDP-1
        # reports vrrCapable false, and a switch that does nothing is a lie.
        if (m.get("hardwareDetails") or {}).get("vrrCapable"):
            row(m, "VRR", "Adaptive sync", enum(list(VRRS.items())), rec.get("VRR") or "0", gtrail)

    sys.stdout.write("\n".join(lines) + ("\n" if lines else ""))


def cmd_set(name, key, value):
    mons = connected()
    by = {m["name"]: m for m in mons}
    if name not in by:
        die("%s is not connected" % name)
    m = by[name]
    records = read_store()
    states = states_for(mons, records)
    before = states_for(mons, records)       # the arrangement as it stands
    rec = states[name]
    label = short_label(m)
    w, h = mode_wh(rec)
    modes = parse_modes(m)

    if key == "ENABLED":
        on = value == "true"
        if not on:
            if not any(in_layout(states[o]) for o in states if o != name):
                die("%s is the only screen on; turn another one on first" % label)
            if any(states[o].get("MIRROR") == name for o in states):
                die("another screen is mirroring %s; stop that first" % label)
        rec["DISABLED"] = "0" if on else "1"
    elif key == "RESOLUTION":
        mm = re.match(r"^(\d+)x(\d+)$", value)
        if not mm:
            die("resolution must look like 1920x1080")
        nw, nh = int(mm.group(1)), int(mm.group(2))
        if (nw, nh) not in {(a, b) for (a, b, _) in modes}:
            die("%s does not offer %dx%d" % (label, nw, nh))
        # Keep the refresh rate where the new size has it, else the fastest.
        rates = [r for (a, b, r) in modes if (a, b) == (nw, nh)]
        cur = mode_rate(rec)
        rate = min(rates, key=lambda r: abs(float(r) - float(cur or 0))) \
            if cur and any(abs(float(r) - float(cur)) < 0.5 for r in rates) \
            else max(rates, key=float)
        rec["MODE"] = "%dx%d@%s" % (nw, nh, rate)
        # A scale clean at the old size may not be at the new one.
        rec["SCALE"] = fmt_num(clean_scale(nw, nh, float(rec["SCALE"])) / 120)
    elif key == "REFRESH":
        rates = [r for (a, b, r) in modes if (a, b) == (w, h)]
        if value not in rates:
            die("%s does not offer %s Hz at %dx%d" % (label, value, w, h))
        rec["MODE"] = "%dx%d@%s" % (w, h, value)
    elif key == "SCALE":
        try:
            v = float(value)
        except ValueError:
            die("scale must be a number")
        if not 0.5 <= v <= 4:
            die("scale must be between 0.5 and 4")
        rec["SCALE"] = fmt_num(clean_scale(w, h, v) / 120)
    elif key == "ROTATION":
        if value not in [str(i) for i in range(len(TRANSFORMS))]:
            die("rotation must be 0 to 3")
        rec["TRANSFORM"] = value
    elif key == "POSITION":
        mm = re.match(r"^(right|left|above|below):(.+)$", value)
        if value == "fixed":
            rec["PLACE"] = "fixed"
        elif not mm or mm.group(2) not in states or mm.group(2) == name:
            die("position must be right|left|above|below:<another screen>")
        else:
            ref = mm.group(2)
            if not in_layout(states[ref]):
                die("%s is off or mirroring, so nothing can sit beside it" % ref)
            # Two screens each placed beside the other is a loop; the one being
            # placed against keeps where it is instead.
            if (states[ref].get("PLACE") or "").endswith(":" + name):
                states[ref]["PLACE"] = "fixed"
            rec["PLACE"] = value
    elif key == "MIRROR":
        if value in ("none", ""):
            rec["MIRROR"] = ""
        else:
            if value not in states or value == name:
                die("mirror must name another connected screen")
            if not in_layout(states[value]):
                die("%s is off or itself a mirror" % value)
            if any(states[o].get("MIRROR") == name for o in states):
                die("another screen is mirroring %s; stop that first" % label)
            if not any(in_layout(states[o]) for o in states if o != name):
                die("%s is the only screen on" % label)
            rec["MIRROR"] = value
    elif key == "VRR":
        if value not in VRRS:
            die("adaptive sync must be 0, 1 or 2")
        rec["VRR"] = value
    else:
        die("unknown setting %s" % key)

    # A screen that was simply sitting against this one stays against it when
    # this one changes size or turns, rather than being left where it was and
    # overlapped (or stranded with a gap). Only relations that point AT the
    # target, and never on a Position change: there the user is saying where
    # the target goes, and inferring the neighbour's side of the same edge
    # would make the two screens reference each other.
    if key in ("RESOLUTION", "SCALE", "ROTATION", "ENABLED", "MIRROR"):
        for n in states:
            if n != name and (states[n].get("PLACE") or "fixed") == "fixed":
                p = infer_place(n, before)
                if p.endswith(":" + name):
                    states[n]["PLACE"] = p
    relayout(states)
    # Whatever a relation could not be honoured as (its reference turned off,
    # or a loop broken in resolve()), it must not be stored as if it were: the
    # next change would act on a relation the screen does not have.
    for n in states:
        p = states[n].get("PLACE") or "fixed"
        if p != "fixed" and (not in_layout(states[n]) or infer_place(n, states) != p):
            states[n]["PLACE"] = "fixed"

    # Persist every monitor whose state is now different from the compositor's
    # (and the target, always), so the arrangement survives a reload as a
    # whole. Untouched screens with no record stay unrecorded.
    touched = [n for n in states if n == name or not same_live(states[n], by[n])]
    for n in touched:
        r = find_record(records, by[n])
        if r is None:
            r = {}
            records.append(r)
        r.update(states[n])
        r["MATCH"] = selector(by[n], mons)
    write_store(records)

    # Disables last, so a screen being turned off never strands the cursor or
    # its workspaces before the screen taking them is in place.
    for n in sorted(touched, key=lambda n: states[n].get("DISABLED") == "1"):
        if n == name or not same_live(states[n], by[n]):
            apply(states[n])
    print("%s %s" % (key, value))


def cmd_reset(name):
    mons = live_monitors()
    by = {m["name"]: m for m in mons}
    records = read_store()
    if name in by:
        r = find_record(records, by[name])
        keep = [x for x in records if x is not r]
    else:
        keep = [x for x in records if x.get("NAME") != name and x.get("MATCH") != name]
    if len(keep) == len(records):
        return
    write_store(keep)
    # The only true reset: runtime rules from this session's sets are newer
    # than the config's and would otherwise keep winning.
    subprocess.run(["hyprctl", "reload"], capture_output=True, timeout=10)


def main(argv):
    if len(argv) < 2:
        die("usage: monitors.py list | set <output> <KEY> <value> | reset <output>")
    cmd = argv[1]
    if cmd == "list":
        cmd_list()
    elif cmd == "set" and len(argv) == 5:
        cmd_set(argv[2], argv[3], argv[4])
    elif cmd == "reset" and len(argv) == 3:
        cmd_reset(argv[2])
    else:
        die("usage: monitors.py list | set <output> <KEY> <value> | reset <output>")


if __name__ == "__main__":
    main(sys.argv)
