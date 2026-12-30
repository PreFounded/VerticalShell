#!/bin/bash
# dawn_screen.sh [CONNECTOR]: bring the main panel up for the dawn (Gate.qml runs it once a day at wake_screen_on).
# DDC brightness only. Avoids DPMS off/on which can drop the link on some monitors.
# Raises only a panel that is blanked (brightness 0). If a fake-off brightness file exists it restores
# that level; otherwise defaults to 60. Never lowers a panel. Fails silently (exit 0).
conn="${1:-}"
if [ -z "$conn" ] && command -v hyprctl >/dev/null 2>&1; then
    conn=$(hyprctl monitors -j 2>/dev/null | python3 -c 'import json,sys; ms=json.load(sys.stdin); print(ms[0]["name"] if ms else "")' 2>/dev/null || true)
fi
[ -n "$conn" ] || exit 0
STATE="$HOME/.local/state/fake-off"
command -v ddcutil >/dev/null 2>&1 || exit 0

# "Display N" + bus for the connector, from ddcutil's own numbering
read -r disp bus < <(ddcutil detect --brief 2>/dev/null | awk -v c="$conn" '
    /^Display [0-9]+/ { d = $2 }
    /I2C bus:/ { b = $3; sub("/dev/i2c-", "", b) }
    $0 ~ ("DRM[ _]connector:[ \t]+card[0-9]+-" c "$") { print d, b; exit }')
[ -n "$bus" ] || exit 0

cur=$(ddcutil -b "$bus" getvcp 10 --brief 2>/dev/null | awk '{print $4}')
[ -n "$cur" ] || exit 0
[ "$cur" -gt 0 ] 2>/dev/null && exit 0   # already lit: leave it

level=""
if [ -d "$STATE" ] && [ -f "$STATE/brightness-$disp" ]; then
    level=$(cat "$STATE/brightness-$disp" 2>/dev/null)
fi
[[ "$level" =~ ^[0-9]+$ ]] || level=60
[ "$level" -lt 10 ] && level=10
ddcutil -b "$bus" --noverify setvcp 10 "$level" >/dev/null 2>&1
exit 0
