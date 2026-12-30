#!/usr/bin/env bash
# Run a copy of VerticalShell in its own nested Hyprland, away from the live session: own HOME, own
# runtime dir, own D-Bus, no PipeWire (so nothing plays). The nested compositor's window is
# parked on a hidden special workspace and kept rendering there (render_unfocused).
#   sandbox.sh up NAME [SRC]     start (SRC defaults to this checkout)
#   sandbox.sh ipc NAME ...      qs ipc call ... against it
#   sandbox.sh hc NAME ...       hyprctl against it
#   sandbox.sh shot NAME FILE [grim args]
#   sandbox.sh run NAME CMD...   any command inside its environment (session bus included)
#   sandbox.sh log NAME          verticalshell's log
#   sandbox.sh down NAME
# Env: RENDER=software|hardware (tests default to software so they stay off the GPU)
#      SCALE_TIME=0.2 slow-motion springs, SIZE=1920x1080 to override the 768p default window, MSCALE=2
#      CONFIG=file.json starts with that config, BINDS=file adds Hyprland .lua lines (keybinds)
#      WALL=2 shows Hyprland's stock wallpaper instead of flat BG, SNAPSHOT=1 runs a copy of the tree
set -u
here=$(cd "$(dirname "$0")/../.." && pwd)
cmd=${1:-}; name=${2:-}; shift 2 || { sed -n 2,18p "$0"; exit 2; }
# unix socket paths are capped at 108 bytes, so the runtime dir has to be short
R=/tmp/bst-$name
envs() {
    export HOME=$R/home XDG_RUNTIME_DIR=$R XDG_CONFIG_HOME=$R/home/.config XDG_STATE_HOME=$R/home/.local/state
    export XDG_CACHE_HOME=$R/home/.cache XDG_DATA_HOME=$R/home/.local/share VERTICALSHELL_SANDBOX=1
    unset DISPLAY WAYLAND_DISPLAY HYPRLAND_INSTANCE_SIGNATURE
    [ -f "$R/env" ] && . "$R/env"
    [ -f "$R/bus" ] && export DBUS_SESSION_BUS_ADDRESS=$(head -1 "$R/bus")
}
case $cmd in
up)
    # 768p-class default window. Override with SIZE=1920x1080 for a 1080p window.
    SIZE=${SIZE:-1360x768}
    parent=${WAYLAND_DISPLAY:?needs a running Wayland session}
    case $parent in /*) ;; *) parent=$XDG_RUNTIME_DIR/$parent ;; esac
    # runtime-only rule in the live compositor (gone on its next reload): never show or focus it.
    # `hyprctl eval` needs a Lua config; without one the nested window simply opens on your desktop.
    hyprctl eval 'hl.window_rule({ match = { class = "^aquamarine$" }, workspace = "special:verticalshelltest silent", no_initial_focus = true, float = true, size = "'"${SIZE/x/ }"'", render_unfocused = true })' >/dev/null 2>&1 || true
    hyprctl eval 'hl.config({ misc = { render_unfocused_fps = 60 } })' >/dev/null 2>&1 || true
    src=${1:-$here}
    [ -e "$R" ] && "$0" down "$name"
    mkdir -p -m 700 "$R" "$R/home/.config/quickshell" "$R/home/.config/verticalshell" "$R/home/.local/share" "$R/home/.cache"
    # SNAPSHOT=1: run a copy, so saving files in the tree doesn't reload the shell mid-test
    if [ -n "${SNAPSHOT:-}" ]; then mkdir "$R/src"; tar -C "$src" --exclude=.git -c . | tar -C "$R/src" -x; src=$R/src; fi
    ln -s "$src" "$R/home/.config/quickshell/verticalshell"
    ln -s "$HOME/.local/share/fonts" "$R/home/.local/share/fonts"
    cp "${CONFIG:-$here/tests/notch/config.json}" "$R/home/.config/verticalshell/config.json"
    cat > "$R/hypr.lua" <<C
hl.monitor({ output = "", mode = "${SIZE}@60", position = "0x0", scale = ${MSCALE:-1} })
hl.config({
    misc = {
        disable_hyprland_logo = true,
        disable_splash_rendering = true,
        force_default_wallpaper = ${WALL:-0},
        background_color = "rgb(${BG:-5b6b7c})",
    },
    animations = { enabled = false },
    ecosystem = {
        no_update_news = true,
        no_donation_nag = true,
    },
})
C
    [ -n "${BINDS:-}" ] && cat "$BINDS" >> "$R/hypr.lua"
    ( envs
      unset DBUS_SESSION_BUS_ADDRESS
      setsid dbus-daemon --session --print-address=1 --nofork > "$R/bus" 2> "$R/dbus.log" & echo $! > "$R/dbus.pid"
      for _ in $(seq 50); do [ -s "$R/bus" ] && break; sleep 0.05; done
      export DBUS_SESSION_BUS_ADDRESS=$(head -1 "$R/bus") WAYLAND_DISPLAY=$parent
      export HYPRLAND_NO_SD_VARS=1 HYPRLAND_NO_SD_NOTIFY=1 HYPRLAND_NO_RT=1
      setsid Hyprland -c "$R/hypr.lua" > "$R/hypr.log" 2>&1 & echo $! > "$R/hypr.pid" )
    for _ in $(seq 100); do ls "$R"/hypr/*/.socket.sock "$R"/wayland-? >/dev/null 2>&1 && break; sleep 0.1; done
    sig=$(basename "$(ls -d "$R"/hypr/*/ 2>/dev/null | head -1)"); wl=$(basename "$(ls "$R"/wayland-? 2>/dev/null | head -1)")
    [ -n "$sig" ] && [ -n "$wl" ] || { echo "no compositor"; tail -20 "$R/hypr.log"; exit 1; }
    printf 'export HYPRLAND_INSTANCE_SIGNATURE=%s WAYLAND_DISPLAY=%s\n' "$sig" "$wl" > "$R/env"
    ( envs
      export VERTICALSHELL_MOTION_TIMESCALE=${SCALE_TIME:-1} QT_QPA_PLATFORM=wayland
      if [ "${RENDER:-software}" = software ]; then export QT_QUICK_BACKEND=software; else export MESA_GLTHREAD=false; fi
      setsid qs -c verticalshell > "$R/verticalshell.log" 2>&1 & echo $! > "$R/verticalshell.pid" )
    for _ in $(seq 100); do grep -q "Configuration Loaded" "$R/verticalshell.log" 2>/dev/null && break; sleep 0.1; done
    grep -q "Configuration Loaded" "$R/verticalshell.log" || { tail -30 "$R/verticalshell.log"; exit 1; }
    ( envs; hyprctl dismissnotify >/dev/null )
    echo "up: $R" ;;
ipc)  ( envs; qs -c verticalshell ipc call "$@" ) ;;
hc)   ( envs; hyprctl "$@" ) ;;
run)  ( envs; "$@" ) ;;
shot) out=$1; shift; ( envs; grim "$@" "$out" ) ;;
log)  cat "$R/verticalshell.log" ;;
down)
    for p in verticalshell hypr dbus; do
        pid=$(cat "$R/$p.pid" 2>/dev/null) || continue
        # only ever kill what this sandbox started
        tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null | grep -qx "HOME=$R/home" && kill "$pid" 2>/dev/null
    done
    sleep 0.4
    # anything it launched (a player, an app) carries the sandbox's HOME: end that too
    for p in $(grep -lsz "^HOME=$R/home$" /proc/[0-9]*/environ 2>/dev/null); do
        pid=${p#/proc/}; kill "${pid%/environ}" 2>/dev/null
    done
    ls -d /tmp/bst-*/ 2>/dev/null | grep -qv "^$R/" || hyprctl eval 'hl.config({ misc = { render_unfocused_fps = 15 } })' >/dev/null
    case $R in /tmp/bst-?*) rm -rf -- "$R" ;; esac ;;
*) sed -n 2,18p "$0"; exit 2 ;;
esac
