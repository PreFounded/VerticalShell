#!/usr/bin/env bash
# Crop a frozen frame to the selection, save it, copy it to the clipboard, print the path.
#   shot.sh <frozen.png> <x> <y> <w> <h> <screenLogicalWidth>
# x/y/w/h are logical (screen-local) pixels; the PNG may be larger (fractional/HiDPI scale).
# w or h = 0 means the whole frame.
src="$1"; x="$2"; y="$3"; w="$4"; h="$5"; lw="$6"
dir="$HOME/Pictures/Screenshots"
mkdir -p "$dir"
out="$dir/Screenshot_$(date +%Y-%m-%d_%H.%M.%S).png"
if [ "$w" = "0" ] || [ "$h" = "0" ]; then
    cp "$src" "$out"
else
    read -r b0 b1 b2 b3 < <(od -An -j16 -N4 -tu1 "$src")
    pw=$(( (b0 << 24) | (b1 << 16) | (b2 << 8) | b3 ))
    read -r cw ch cx cy < <(awk -v pw="$pw" -v lw="$lw" -v x="$x" -v y="$y" -v w="$w" -v h="$h" \
        'BEGIN { s = pw / lw; printf "%d %d %d %d\n", w * s + 0.5, h * s + 0.5, x * s + 0.5, y * s + 0.5 }')
    magick "$src" -crop "${cw}x${ch}+${cx}+${cy}" +repage -define png:compression-level=3 "$out" || exit 1
fi
wl-copy --type image/png <"$out" >/dev/null 2>&1
echo "$out"
