#!/usr/bin/env bash
# Open and close every surface once and report any QML warning. For checking an update or a merge:
#   tests/notch/smoke.sh [NAME] [SRC]      RENDER=hardware for the GPU path, SHOTS=dir keeps pictures
#   CONFIG=file.json to try your own config (default: smoke.json, every surface on).
# Everything happens in a throwaway sandbox (sandbox.sh); your running shell is not touched.
set -u
box=$(cd "$(dirname "$0")" && pwd)/sandbox.sh
n=${1:-smoke}; src=${2:-}
trap '"$box" down "$n"' EXIT      # also when the shell does not load
CONFIG=${CONFIG:-$(dirname "$box")/smoke.json} SNAPSHOT=1 "$box" up "$n" $src || exit 1
sleep 3.5
snap() { [ -n "${SHOTS:-}" ] && mkdir -p "$SHOTS" && "$box" shot "$n" "$SHOTS/$n-$1.png"; }
ipc() { "$box" ipc "$n" "$@" >/dev/null; }
targets=$("$box" run "$n" qs -c verticalshell ipc show | sed -n 's/^target //p')
has() { grep -qx "$1" <<<"$targets"; }
snap rest
"$box" run "$n" notify-send -a Mail "Lunch on Thursday" "Does one o'clock still work for you? I can book the table." ; sleep 0.7; snap notif
"$box" run "$n" notify-send -a Mail "Second message" "A longer body that has to wrap onto more than one line, so that the card is taller than usual." ; sleep 0.3
for t in "right toggle" "inbox toggle" "left toggle" "notebook toggle" "keys toggle" "launcher toggle" "chrono toggle" "todo toggle" "desktop menu"; do
    set -- $t; has "$1" || continue
    ipc "$1" "$2"; sleep 0.8; snap "$1"
    if [ "$1" = desktop ]; then ipc desktop close; else ipc "$1" toggle; fi; sleep 0.45
done
ipc chrono start "20s tea"; sleep 0.7; snap timer; ipc chrono clear; ipc bar osd true; sleep 0.4; snap osd
if has notch; then for d in focus charge critical media; do ipc notch demo "$d"; sleep 0.6; snap "pill-$d"; done; fi
sleep 0.5
# Session noise, plus an optional local helper from commands.haven.
noise='pipewire|PulseAudio|portal|FileViewOperation|dropped operation|textinput|dbus.properties|ServiceUnknown|not activatable|local/bin/haven'
bad=$("$box" log "$n" | grep -E 'WARN|ERROR|TypeError|ReferenceError' | grep -viE "$noise")
[ -z "$bad" ] && echo "smoke: clean (${RENDER:-software})" || { echo "smoke: warnings (${RENDER:-software})"; echo "$bad" | sort | uniq -c | head -40; exit 1; }
