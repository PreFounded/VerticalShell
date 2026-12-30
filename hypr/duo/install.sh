#!/usr/bin/env bash
# Build and install the Duo workspace fold, or remove it. Safe to re-run. It does not load anything into
# your running Hyprland and does not edit your Hyprland config.
#   ./install.sh [--dry-run] [--uninstall]
set -euo pipefail

TESTED="0.56.2"
HERE="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
DEST="$HOME/.local/share/verticalshell/duo"
SO="$DEST/duo.so"
LOADER="$HOME/.local/bin/verticalshell-duo-load"
OFF="$HOME/.local/state/verticalshell/duo-off"
PKGS="hyprland pixman-1 libdrm pangocairo libinput wayland-server xkbcommon glesv2"

DRY_RUN=0
UNINSTALL=0
for arg in "$@"; do
    case "$arg" in
        --dry-run|-n) DRY_RUN=1 ;;
        --uninstall) UNINSTALL=1 ;;
        -h|--help) sed -n '2,4s/^# \{0,1\}//p' "$0"; exit 0 ;;
        *) echo "Unknown option: $arg (use --dry-run, --uninstall or --help)" >&2; exit 2 ;;
    esac
done

run() {
    if [ "$DRY_RUN" = "1" ]; then
        printf '  [dry-run] %s\n' "$*"
    else
        "$@"
    fi
}

if [ "$UNINSTALL" = 1 ]; then
    if [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && [[ "$(hyprctl duo ping 2>/dev/null)" == ok* ]]; then
        run hyprctl plugin unload "$SO"
    fi
    if [ -L "$LOADER" ] && [ "$(readlink -f "$LOADER")" = "$HERE/load.sh" ]; then
        run rm -f "$LOADER"
    fi
    run rm -f "$SO" "$SO.new" "$OFF" "$HERE/duo.so" "$HERE/duo.so.tmp"
    [ -d "$DEST" ] && run rmdir --ignore-fail-on-non-empty "$DEST"
    echo "Duo fold removed. Delete the verticalshell-duo-load line from your Hyprland config."
    exit 0
fi

missing=()
for bin in g++ make pkg-config; do
    command -v "$bin" >/dev/null 2>&1 || missing+=("$bin")
done
if command -v pkg-config >/dev/null 2>&1; then
    for p in $PKGS; do
        pkg-config --exists "$p" || missing+=("$p")
    done
fi
if [ ${#missing[@]} -gt 0 ]; then
    echo "Duo fold: missing build dependencies: ${missing[*]}" >&2
    echo "  sudo pacman -S --needed base-devel hyprland pixman libdrm pango libinput wayland libxkbcommon libglvnd" >&2
    exit 1
fi

have="$(pkg-config --modversion hyprland)"
if [ "$have" != "$TESTED" ]; then
    echo "Note: your Hyprland headers are $have. The fold was built and tested only against $TESTED."
    echo "      It may not compile, or may behave differently. Nothing else in VerticalShell depends on it."
fi

echo "Building the Duo fold (about half a minute on a small laptop)..."
run make -C "$HERE" duo.so
run make -C "$HERE" install "DEST=$DEST"
run mkdir -p "$(dirname "$LOADER")"
if [ -e "$LOADER" ] && [ ! -L "$LOADER" ]; then
    echo "$LOADER is an existing file, left alone. Run $HERE/load.sh instead." >&2
else
    run ln -sfn "$HERE/load.sh" "$LOADER"
fi

cat <<EOT

Installed: $SO

To load it at login:
  hyprland.conf:  exec-once = ~/.local/bin/verticalshell-duo-load
  hyprland.lua:   hl.on("hyprland.start", function() hl.exec_cmd("~/.local/bin/verticalshell-duo-load") end)
To try it now:    ~/.local/bin/verticalshell-duo-load     (off again: hyprctl duo off)
After a rebuild, log out and in: a loaded plugin keeps running its old code.
EOT
