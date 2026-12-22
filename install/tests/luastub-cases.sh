#!/usr/bin/env bash
# luastub-cases.sh — prove install/lib/luastub.lua can see an ungated plugin
#
# The stub once passed a config that cost the live session every keybind: it
# answered hl.plugin.hyprbars although the plugin was not loaded. The first two
# cases are that failure, pinned both ways: the plain run must still miss it
# (that is what the plain run is), and --no-plugins must catch it.
set -uo pipefail

SELF="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
STUB="$SELF/../lib/luastub.lua"
REAL="$SELF/../../hypr/hyprland.lua"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0

# t <label> <expected exit> <text the output must contain> <args...>
t() {
    local label="$1" want="$2" text="$3" out rc; shift 3
    out="$(lua5.4 "$STUB" "$@" 2>&1)"; rc=$?
    if [ "$rc" = "$want" ] && [[ "$out" == *"$text"* ]]; then
        pass=$((pass + 1)); echo "ok    $label"
    else
        fail=$((fail + 1)); echo "FAIL  $label (exit $rc, wanted $want): $out"
    fi
}

cat >"$TMP/ungated.lua" <<'EOF'
hl.bind("SUPER + A", hl.dsp.exec_cmd("a"))
hl.plugin.hyprbars.add_button({ size = 12 })
hl.bind("SUPER + B", hl.dsp.exec_cmd("b"))
EOF
cat >"$TMP/gated.lua" <<'EOF'
hl.bind("SUPER + A", hl.dsp.exec_cmd("a"))
local p = hl.plugin and hl.plugin.hyprbars
if p then p.add_button({ size = 12 }) end
hl.bind("SUPER + B", hl.dsp.exec_cmd("b"))
EOF
echo 'hl.plugin.load("/some/plugin.so") hl.bind("SUPER + A", 1)' >"$TMP/load.lua"
echo 'hl.bind("SUPER + A", ' >"$TMP/syntax.lua"

t "ungated plugin, plain run: missed"        0 "calls = 2"   "$TMP/ungated.lua"
t "ungated plugin, --no-plugins: caught"     1 "hyprbars"    --no-plugins "$TMP/ungated.lua"
t "gated plugin, --no-plugins"               0 "calls = 2"   --no-plugins "$TMP/gated.lua"
t "hl.plugin.load exists with none loaded"   0 "calls = 1"   --no-plugins "$TMP/load.lua"
t "syntax error"                             1 "FAIL"        "$TMP/syntax.lua"
t "expected count, right"                    0 "calls = 2"   --no-plugins "$TMP/gated.lua" 2
t "expected count, wrong"                    1 "expected 3"  "$TMP/gated.lua" 3
t "a mistyped flag is not taken for a path"  2 "usage"       --no-plugin "$TMP/gated.lua"
t "this repo's hyprland.lua"                 0 "OK"          "$REAL"
t "this repo's hyprland.lua, --no-plugins"   0 "OK"          --no-plugins "$REAL"

echo; echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
