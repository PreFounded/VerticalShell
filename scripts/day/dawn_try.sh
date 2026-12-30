#!/bin/bash
# dawn_try.sh [style] [time] [run] [monitor] : preview the morning dawn on a screen, safely.
#   style    sunrise (default, the live one) | clean
#   time     fake clock, default 06:36 (on time). Use 07:05 to see a late press.
#   run      on-time mornings in the history, default 12
#   monitor  Hyprland output name (defaults to first detected monitor)
# Uses a throwaway Gate-only shell and a fake state dir in /tmp/dawn-try: real state is never touched.
# Auto-closes after 2 minutes. Close early: pkill -f "qs -p /tmp/dawn-try"
set -e
STYLE=${1:-sunrise}; T=${2:-06:36}; RUN=${3:-12}; MON=${4:-}
if [ -z "$MON" ] && command -v hyprctl >/dev/null 2>&1; then
    MON=$(hyprctl monitors -j 2>/dev/null | python3 -c 'import json,sys; ms=json.load(sys.stdin); print(ms[0]["name"] if ms else "")' 2>/dev/null || true)
fi
V=$HOME/.config/quickshell/verticalshell
D=/tmp/dawn-try
pkill -f "qs -p $D/dev" 2>/dev/null || true
rm -rf "$D"; mkdir -p "$D/dev" "$D/state"
for f in "$V"/*; do ln -s "$f" "$D/dev/$(basename "$f")"; done
rm "$D/dev/shell.qml"
cat > "$D/dev/shell.qml" <<'EOF'
//@ pragma UseQApplication
//@ pragma Env QS_NO_RELOAD_POPUP=1
import QtQuick
import Quickshell
import "day"
ShellRoot { Gate {} }
EOF
TODAY=$(date +%F)
python3 - "$D/state/wake.json" "$TODAY" "$RUN" <<'EOF'
import json, sys, datetime as dt
path, today, run = sys.argv[1], dt.date.fromisoformat(sys.argv[2]), int(sys.argv[3])
start = today - dt.timedelta(days=run)
days = {(start + dt.timedelta(days=i)).isoformat(): {"outcome": "ontime", "at": f"{start + dt.timedelta(days=i)}T06:3{i % 10}:00"} for i in range(run)}
json.dump({"version": 1, "start": start.isoformat(), "days": days}, open(path, "w"), indent=2)
EOF
echo "Dawn preview ($STYLE, ${T}, run $RUN) on ${MON:-default}. Press Space. Auto-closes in 2 min."
VERTICALSHELL_DAY_DIR=$D/state DAY_FAKE_NOW=${TODAY}T${T}:00 VERTICALSHELL_DAY_NO_SYNC=1 VERTICALSHELL_GATE_SCREEN="$MON" \
  VERTICALSHELL_DAWN_SOUND=1 VERTICALSHELL_DAWN_STYLE=$STYLE timeout 120 qs -p "$D/dev" >"$D/qs.log" 2>&1 || true
echo "Closed."
