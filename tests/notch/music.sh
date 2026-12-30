#!/usr/bin/env bash
# A sandbox with music in it: a made-up Navidrome on localhost, the real player (silent), the shell.
#   tests/notch/music.sh NAME [PORT] [SECONDS] [COUNT]     then drive it with sandbox.sh ... NAME
# Env as for sandbox.sh. `sandbox.sh down NAME` ends all of it. Needs mpv, ffmpeg, magick.
set -u
here=$(cd "$(dirname "$0")" && pwd); box=$here/sandbox.sh
n=$1 port=${2:-18601} secs=${3:-60} count=${4:-12}
cfg=$(mktemp); trap 'rm -f "$cfg"' EXIT
python3 - "${CONFIG:-$here/smoke.json}" "$port" > "$cfg" <<'PY'
import json, sys
c = json.load(open(sys.argv[1]))
c["modules"]["music"] = True
c["music"] = {"url": f"http://127.0.0.1:{sys.argv[2]}"}
print(json.dumps(c))
PY
CONFIG=$cfg SNAPSHOT=1 "$box" up "$n" || exit 1
music=/tmp/bst-$n/src/scripts/music
"$box" run "$n" setsid python3 "$music/tests/fake_navidrome.py" "$port" "/tmp/bst-$n/nd" "$secs" "$count" >/dev/null 2>&1 &
for _ in $(seq 200); do [ -e "/tmp/bst-$n/nd/ready" ] && break; sleep 0.1; done
"$box" run "$n" env VERTICALSHELL_MUSIC_AO=null VERTICALSHELL_MUSIC_LOGIN='echo "{\"u\":\"x\",\"s\":\"y\",\"t\":\"good\"}"' \
    PYTHONDONTWRITEBYTECODE=1 setsid python3 "$music/musicd.py" 2> "/tmp/bst-$n/musicd.log" >/dev/null &
for _ in $(seq 100); do "$box" ipc "$n" music status 2>/dev/null | grep -q '"ready":true' && break; sleep 0.2; done
"$box" ipc "$n" music status
