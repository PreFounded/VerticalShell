#!/usr/bin/env bash
# Load the Duo workspace fold into the running Hyprland. Safe to re-run: it loads once and re-applies
# the settings. Put it in your Hyprland config to load at login (see README.md in this folder).
#   verticalshell-duo-load [--bend 0..2] [--pages 1|2] [--speed 0.05..3] [--hold 0.05..1]
set -euo pipefail

SO="$HOME/.local/share/verticalshell/duo/duo.so"
CFG="${VERTICALSHELL_CONFIG:-$HOME/.config/verticalshell/config.json}"

opts=()
while [ $# -gt 0 ]; do
    case "$1" in
        --bend|--pages|--speed|--hold)
            [ $# -ge 2 ] || { echo "verticalshell-duo-load: $1 needs a value" >&2; exit 2; }
            opts+=("${1#--} $2"); shift 2 ;;
        *) echo "usage: verticalshell-duo-load [--bend x] [--pages 1|2] [--speed x] [--hold x]" >&2; exit 2 ;;
    esac
done

loaded() { [[ "$(hyprctl duo ping 2>/dev/null)" == ok* ]]; }

if ! loaded; then
    [ -f "$SO" ] || { echo "verticalshell-duo-load: $SO is not there, run hypr/duo/install.sh first" >&2; exit 1; }
    # a build for another Hyprland version refuses to load and says so
    out="$(hyprctl plugin load "$SO" 2>&1 || true)"
    loaded || { echo "verticalshell-duo-load: not loaded: $out" >&2; exit 1; }
fi

# the corner of a turning page follows the screen frame: theme.frameRadius as in Theme.qml, square without a frame
radius="$(python3 - "$CFG" 2>/dev/null <<'PY' || echo 14
import json, sys
try:
    c = json.load(open(sys.argv[1]))
except Exception:
    c = {}
r = c.get("theme", {}).get("frameRadius", -1)
r = r if isinstance(r, (int, float)) and r >= 0 else 14
print(0 if c.get("modules", {}).get("frame") is False else int(r))
PY
)"
hyprctl duo radius "$radius" >/dev/null

for o in ${opts[@]+"${opts[@]}"}; do
    # shellcheck disable=SC2086  # "name value" is two words on purpose
    reply="$(hyprctl duo $o)"
    [[ "$reply" == ok* ]] || echo "verticalshell-duo-load: $o: $reply" >&2
done
