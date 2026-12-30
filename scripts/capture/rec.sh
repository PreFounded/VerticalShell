#!/usr/bin/env bash
# Start a Wayland screen recording of one region.
#   rec.sh <WxH+X+Y> <audio:0|1>
# X/Y are global layout coordinates. Stop = SIGINT (Status.stopRecording).
# Auto-detects the lightest available recorder:
#   wl-screenrec (Intel VAAPI) -> wf-recorder -> gpu-screen-recorder
set -euo pipefail

geom="${1:-}"
audio="${2:-0}"
if [ -z "$geom" ]; then
    echo "usage: rec.sh <WxH+X+Y> <audio:0|1>" >&2
    exit 2
fi

dir="$HOME/Videos/ScreenRecords"
mkdir -p "$dir"
out="$dir/rec-$(date +%Y%m%d-%H%M%S).mp4"
on_saved="$(cd "$(dirname "$0")" && pwd)/on-saved.sh"

# Convert WxH+X+Y -> "X,Y WxH" for wl-screenrec / wf-recorder
convert_geom_xywh() {
    local g="$1"
    if [[ "$g" =~ ^([0-9]+x[0-9]+)\+(-?[0-9]+)\+(-?[0-9]+)$ ]]; then
        printf '%s,%s %s\n' "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}" "${BASH_REMATCH[1]}"
    else
        printf '%s\n' "$g"
    fi
}

# Resolve default PipeWire sink monitor so audio=1 records system audio, not the mic
default_audio_monitor() {
    if command -v pactl >/dev/null 2>&1; then
        local sink
        sink="$(pactl get-default-sink 2>/dev/null || true)"
        if [ -n "$sink" ]; then
            printf '%s.monitor\n' "$sink"
            return 0
        fi
    fi
    return 1
}

run_isolated() {
    if command -v systemd-run >/dev/null 2>&1; then
        exec systemd-run --user --collect --quiet --property=Restart=no -- "$@"
    fi
    exec "$@"
}

if command -v wl-screenrec >/dev/null 2>&1; then
    geom_xywh="$(convert_geom_xywh "$geom")"
    args=(-g "$geom_xywh" -f "$out")
    if [ "$audio" = "1" ]; then
        args+=(--audio)
        if mon="$(default_audio_monitor)"; then
            args+=(--audio-device "$mon")
        fi
    fi
    run_isolated bash -c 'on_saved="$1"; out="$2"; shift 2; "$@"; rc=$?; [ -s "$out" ] && "$on_saved" "$out"; exit "$rc"' _ "$on_saved" "$out" wl-screenrec "${args[@]}"
elif command -v wf-recorder >/dev/null 2>&1; then
    geom_xywh="$(convert_geom_xywh "$geom")"
    args=(-g "$geom_xywh" -f "$out")
    if [ "$audio" = "1" ]; then
        if mon="$(default_audio_monitor)"; then
            args+=("--audio=$mon")
        else
            args+=(-a)
        fi
    fi
    run_isolated bash -c 'on_saved="$1"; out="$2"; shift 2; "$@"; rc=$?; [ -s "$out" ] && "$on_saved" "$out"; exit "$rc"' _ "$on_saved" "$out" wf-recorder "${args[@]}"
elif command -v gpu-screen-recorder >/dev/null 2>&1; then
    args=(-w region -region "$geom" -f 60 -k h264 -c mp4 -q very_high -cursor yes
          -sc "$on_saved" -o "$out")
    [ "$audio" = "1" ] && args+=(-a default_output)
    run_isolated gpu-screen-recorder "${args[@]}"
else
    echo "rec.sh: no supported screen recorder found (install wl-screenrec, wf-recorder, or gpu-screen-recorder)" >&2
    exit 1
fi
