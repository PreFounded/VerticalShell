#!/usr/bin/env bash
# Film a slow-motion contact sheet of the notch: film.sh NAME OUT.png FRAMES GEOM CMD...
# (start the sandbox with SCALE_TIME=0.12 or so first; CMD runs through `sandbox.sh ipc`)
here=$(cd "$(dirname "$0")" && pwd)
n=$1 out=$2 frames=$3 geom=$4; shift 4
d=$(mktemp -d); trap 'rm -rf -- "$d"' EXIT
"$here/sandbox.sh" ipc "$n" "$@" >/dev/null
for i in $(seq -w 1 "$frames"); do "$here/sandbox.sh" shot "$n" "$d/$i.png" -g "$geom"; sleep "${GAP:-0.08}"; done
magick montage "$d"/*.png -tile "${TILE:-2}x" -geometry +4+4 -background white "$out"
