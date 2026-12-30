#!/usr/bin/env bash
# cava-run.sh <cava.conf>
# Runs cava listening to the sink that is actually playing, not just the default one.
# (cava's `source = auto` only hears the default sink's monitor: music on the laptop speakers
# while HDMI is default came through as silence.) Picks the sink of the first uncorked playback
# stream, falls back to the default sink, and restarts cava when that sink changes.
conf="$1"
[ -f "$conf" ] || { echo "no config: $conf" >&2; exit 1; }
base="${XDG_RUNTIME_DIR:-/tmp}/verticalshell-cava-$(basename "$conf" .conf)-$$"
tmp="${base}.conf"
fifo="${base}.fifo"

pick_sink() {
    local id
    id=$(pactl list sink-inputs 2>/dev/null | awk '
        /^Sink Input #/ { sink = ""; corked = "" }
        /^\tSink:/      { sink = $2 }
        /^\tCorked: no/ { if (sink != "") { print sink; exit } }')
    if [ -n "$id" ]; then
        pactl list short sinks 2>/dev/null | awk -v id="$id" '$1 == id { print $2; exit }'
    else
        pactl get-default-sink 2>/dev/null
    fi
}

pid=""
sub_pid=""
current=""

cleanup() {
    trap - TERM INT HUP EXIT
    [ -n "$pid" ] && kill "$pid" 2>/dev/null
    [ -n "$sub_pid" ] && kill "$sub_pid" 2>/dev/null
    exec 3<&- 2>/dev/null
    rm -f "$tmp" "$fifo"
    exit 0
}
trap cleanup TERM INT HUP EXIT

sync_cava() {
    local sink src
    sink=$(pick_sink)
    if [ -z "$pid" ] || [ "$sink" != "$current" ] || ! kill -0 "$pid" 2>/dev/null; then
        [ -n "$pid" ] && kill "$pid" 2>/dev/null && wait "$pid" 2>/dev/null
        current="$sink"
        if [ -n "$sink" ]; then
            # cava's pipewire backend resolves a bare ALSA sink name to the DEVICE and links its
            # capture (mic) ports, which are muted -> silence. It needs the sink's monitor source.
            case "$sink" in
                *.monitor) src="$sink" ;;
                *) src="${sink}.monitor" ;;
            esac
            sed -E "s|^source *=.*|source = $src|" "$conf" > "$tmp"
        else
            cp "$conf" "$tmp"
        fi
        cava -p "$tmp" &
        pid=$!
    fi
}

start_sub() {
    [ -n "$sub_pid" ] && kill "$sub_pid" 2>/dev/null && wait "$sub_pid" 2>/dev/null
    exec 3<&- 2>/dev/null
    rm -f "$fifo"
    mkfifo "$fifo"
    pactl subscribe > "$fifo" 2>/dev/null &
    sub_pid=$!
    exec 3< "$fifo"
}

sync_cava
start_sub

while :; do
    if IFS= read -r -t 30 -u 3 line; then
        case "$line" in
            *"sink-input"*|*"server"*)
                # Coalesce rapid event bursts before re-checking sink state.
                while IFS= read -r -t 0.05 -u 3 _; do :; done
                sync_cava
                ;;
        esac
    else
        rc=$?
        if [ "$rc" -gt 128 ]; then
            # Read timed out: make sure cava is still alive.
            sync_cava
        else
            # pactl subscribe exited (e.g. PipeWire restart): reconnect after a brief pause.
            sleep 1
            start_sub
            sync_cava
        fi
    fi
done
