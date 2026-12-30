#!/usr/bin/env bash
# The music surfaces from end to end, with real key presses, a made-up server and a silent player:
#   tests/notch/music_check.sh [NAME] [PORT]     RENDER=hardware for the GPU path, SHOTS=dir keeps pictures
# Needs alacritty, kitty or foot for the fullscreen check. Your running shell and player are not touched.
set -u
here=$(cd "$(dirname "$0")" && pwd); box=$here/sandbox.sh
# 768p-class default window. Override with SIZE=1920x1080 for a 1080p window.
W=${SIZE:-1360x768}; n=${1:-mcheck} port=${2:-18611}; fails=0
binds=$(mktemp)
cat > "$binds" <<'B'
hl.bind("Super_L", hl.dsp.global("verticalshell:super"), { transparent = true, ignore_mods = true })
hl.bind("SUPER + Backslash", hl.dsp.global("verticalshell:shelf"))
hl.bind("SUPER + SHIFT + Backslash", hl.dsp.global("verticalshell:shelfBack"))
B
trap '"$box" down "$n"; rm -f "$binds"' EXIT
BINDS=$binds "$here/music.sh" "$n" "$port" | grep -q '"ready":true' || { echo "FAIL the player has no songs"; exit 1; }

ipc() { "$box" ipc "$n" "$@"; }
kbd() { "$box" run "$n" python3 "$here/kbd.py" "$@" >/dev/null; }
snap() { [ -z "${SHOTS:-}" ] || { mkdir -p "$SHOTS"; "$box" shot "$n" "$SHOTS/$n-$1.png"; }; }
val() { ipc "$1" status | python3 -c 'import json,sys; print(json.load(sys.stdin)[sys.argv[1]])' "$2"; }
want() {    # want "what" expected target key: waits a little for it
    local got; for _ in $(seq 25); do got=$(val "$3" "$4"); [ "$got" = "$2" ] && { echo "PASS $1"; return; }; sleep 0.1; done
    echo "FAIL $1: $4 is '$got', wanted '$2'"; fails=1
}

"$box" run "$n" python3 - <<'P'
import json, os, socket
s = socket.socket(socket.AF_UNIX); s.connect(os.environ["XDG_RUNTIME_DIR"] + "/verticalshell-music.sock")
s.sendall(json.dumps({"cmd": "play", "id": "s0", "list": ["s0", "s3", "s5"]}).encode() + b"\n"); s.recv(100)
P
want "a song plays" playing music status
sleep 0.9; snap newtrack
sleep 3.4; snap lyrics
ipc music volume 55 >/dev/null; ipc music volume up >/dev/null; want "the music has its own volume" 0.6 music volume; sleep 0.3; snap volume
sleep 1.6
kbd down super tap backslash up super; want "Super+\\ opens the shelf" True shelf open; sleep 0.8; snap shelf
kbd tap right; sleep 0.05; snap shelf-flip; want "arrows flip" 1 shelf sel
second=$(val shelf title)
kbd tap enter; want "Enter plays it" "$second" music title; want "and closes the shelf" False shelf open
sleep 0.6; kbd down super tap backslash wait 0.4 tap backslash wait 0.3 up super
want "letting go of Super plays" False shelf open; [ "$(val music title)" != "$second" ] && echo "PASS on to another song" || { echo "FAIL still the same song"; fails=1; }
sleep 0.6; kbd down super tap backslash up super wait 0.5 tap esc; want "Esc closes it" False shelf open
sleep 0.5; kbd down super tap backslash up super wait 0.5 tap s wait 0.05 tap t wait 0.05 tap a; sleep 0.7; snap search; want "typing leaves the shelf for the search" False shelf open
kbd tap enter; want "and Enter plays the song found" "Static Garden" music title
term=$(command -v alacritty || command -v kitty || command -v foot)
if [ -n "$term" ]; then
    "$box" run "$n" "$term" -e sleep 60 >/dev/null 2>&1 & sleep 1.5; "$box" hc "$n" dispatch 'hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle" })' >/dev/null; sleep 0.6
    kbd down super tap backslash up super; want "it opens over a fullscreen window" True shelf open; sleep 0.7; snap shelf-fullscreen
    kbd tap esc; "$box" hc "$n" dispatch 'hl.dsp.window.close()' >/dev/null; sleep 0.5
fi
ipc right toggle >/dev/null; sleep 0.8; snap card; "$box" run "$n" python3 "$here/ptr.py" "$W" move $((${W%x*} - 344)) $((${W#*x} - 328)) click >/dev/null 2>&1; sleep 1; snap card-library; ipc right toggle >/dev/null
ipc keys toggle >/dev/null; sleep 0.8; snap keys; ipc keys toggle >/dev/null; sleep 0.4
sed -i 's/"music": true/"music": false/' "/tmp/bst-$n/home/.config/verticalshell/config.json"
want "off empties it" False music ready
sleep 1; "$box" run "$n" sh -c 'test ! -e "$XDG_RUNTIME_DIR/verticalshell-music.sock"' && echo "PASS off ends the player" || { echo "FAIL the player is still there"; fails=1; }
kbd down super tap backslash up super; sleep 0.4; want "off keeps the shelf shut" False shelf open
bad=$("$box" log "$n" | grep -E 'WARN|ERROR|TypeError|ReferenceError' | grep -viE 'pipewire|PulseAudio|portal|FileViewOperation|dropped operation|textinput|dbus.properties|ServiceUnknown|not activatable|qt.svg|ServerNotFoundError')
[ -z "$bad" ] && echo "PASS no warnings" || { echo "FAIL warnings"; echo "$bad" | sort | uniq -c | head -20; fails=1; }
[ $fails = 0 ] && echo "music: all good (${RENDER:-software})"; exit $fails
