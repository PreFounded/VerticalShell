#!/usr/bin/env bash
# Playback copy of a video wallpaper: the same clip, scaled once (lanczos) to what the screen shows.
#   play.sh <video> <out.mp4>     no-op if <out.mp4> is up to date or the video already fits 2560x1440
# Decoding 4K for a 1440p screen cost ~1.1 GB of the 4 GB GPU, and two of them during a swap ran it
# out of memory. One reference frame and no B-frames keep the decoder's frame pool small. Frame rate,
# length and colours are untouched, frame 0 stays frame 0 (the swap animation relies on it).
set -u
[ "$2" -nt "$1" ] && [ -s "$2" ] && exit 0
[ "$2.skip" -nt "$1" ] && exit 0
wh=$(ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0:s=x "$1" | head -1)
w=${wh%%x*}; h=${wh#*x}; h=${h%%x*}
[ -n "$w" ] && [ -n "$h" ] || exit 1
if [ "$w" -le 2560 ] && [ "$h" -le 1440 ]; then
    mkdir -p "$(dirname "$2")"
    : > "$2.skip"
    exit 0
fi
mkdir -p "$(dirname "$2")"
exec 9>"$2.lock"; flock -n 9 || exit 0          # one encode per clip
nice -n 19 ffmpeg -v error -y -i "$1" -map 0:v:0 -an \
    -vf "scale=2560:1440:force_original_aspect_ratio=increase:force_divisible_by=2:flags=lanczos+accurate_rnd+full_chroma_int" \
    -c:v libx264 -preset slow -crf 16 -bf 0 -refs 1 -pix_fmt yuv420p -fps_mode passthrough \
    -movflags +faststart -f mp4 "$2.tmp.mp4" </dev/null \
    && mv -f "$2.tmp.mp4" "$2" && rm -f "$2.skip"
rc=$?
rm -f "$2.tmp.mp4" "$2.lock"
exit $rc
