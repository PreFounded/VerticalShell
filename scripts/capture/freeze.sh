#!/usr/bin/env bash
# Freeze every enabled monitor to a PNG (grim, parallel) and print monitors + clients as one
# JSON object: {"dir": ..., "monitors": [...], "clients": [...]}. The overlay shows these
# frames instead of the live desktop, so what you select is what you get.
dir="${XDG_RUNTIME_DIR:-/tmp}/verticalshell-capture"
rm -rf "$dir"
mkdir -p "$dir"
mons=$(hyprctl monitors -j)
hyprctl clients -j > "$dir/.clients.json" &
hyprctl cursorpos -j > "$dir/.cursor.json" &
while read -r n; do
    grim -l 1 -o "$n" "$dir/$n.png" &
done < <(jq -r '.[] | select(.disabled | not) | .name' <<<"$mons")
wait
jq -n --arg dir "$dir" --argjson m "$mons" --slurpfile c "$dir/.clients.json" --slurpfile p "$dir/.cursor.json" \
    '{dir: $dir, monitors: $m, clients: $c[0], cursor: $p[0]}'
rm -f "$dir/.clients.json" "$dir/.cursor.json"
