#!/usr/bin/env bash
# Check required and optional dependencies for VerticalShell.
# Exits 0 when all required dependencies are present, 1 otherwise.
set -u

if [ -t 1 ]; then
    GREEN=$'\033[0;32m'
    YELLOW=$'\033[0;33m'
    RED=$'\033[0;31m'
    BOLD=$'\033[1m'
    DIM=$'\033[2m'
    RESET=$'\033[0m'
else
    GREEN="" YELLOW="" RED="" BOLD="" DIM="" RESET=""
fi

req_missing=0
opt_missing=0
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SYMBOL_FONT="$REPO_ROOT/fonts/VerticalShellSymbols.ttf"
ICON_SOURCE="/usr/share/fonts/ttf-material-symbols-variable/MaterialSymbolsRounded[FILL,GRAD,opsz,wght].ttf"

configured_terminal() {
    local cfg="${VERTICALSHELL_CONFIG:-$HOME/.config/verticalshell/config.json}"
    local term=""
    if [ -f "$cfg" ]; then
        term=$(python3 - "$cfg" 2>/dev/null <<'PY'
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        d = json.load(f)
    t = (d.get("commands") or {}).get("terminal") or ""
    t = str(t).strip()
    print(t.split()[0] if t else "")
except Exception:
    print("")
PY
        ) || term=""
    fi
    if [ -z "$term" ]; then
        term="kitty"
    fi
    printf "%s" "$term"
}

check_bin() {
    local level="$1" bin="$2" desc="$3"
    if command -v "$bin" >/dev/null 2>&1; then
        printf "  ${GREEN}✓${RESET} %-22s ${DIM}%s${RESET}\n" "$bin" "$desc"
    elif [ "$level" = "req" ]; then
        printf "  ${RED}✗${RESET} %-22s ${RED}MISSING${RESET} — %s\n" "$bin" "$desc"
        req_missing=$((req_missing + 1))
    else
        printf "  ${YELLOW}○${RESET} %-22s ${YELLOW}optional${RESET} — %s\n" "$bin" "$desc"
        opt_missing=$((opt_missing + 1))
    fi
}

check_font() {
    local level="$1" font="$2" desc="$3"
    if ! command -v fc-list >/dev/null 2>&1; then
        printf "  ${YELLOW}○${RESET} %-22s ${YELLOW}unchecked (no fc-list)${RESET} — %s\n" "$font" "$desc"
        opt_missing=$((opt_missing + 1))
        return
    fi
    if fc-list : family 2>/dev/null | grep -qiF "$font"; then
        printf "  ${GREEN}✓${RESET} %-22s ${DIM}%s${RESET}\n" "$font" "$desc"
    elif [ "$level" = "req" ]; then
        printf "  ${RED}✗${RESET} %-22s ${RED}MISSING${RESET} — %s\n" "$font" "$desc"
        req_missing=$((req_missing + 1))
    else
        printf "  ${YELLOW}○${RESET} %-22s ${YELLOW}optional${RESET} — %s\n" "$font" "$desc"
        opt_missing=$((opt_missing + 1))
    fi
}

printf "${BOLD}VerticalShell dependency check${RESET}\n\n"

printf "${BOLD}Required (core shell):${RESET}\n"
check_bin req qs "Quickshell runtime"
check_bin req Hyprland "Hyprland Wayland compositor"
check_bin req hyprctl "Hyprland IPC CLI"
check_bin req python3 "Helper scripts (palette, capture, stats)"
check_bin req systemd-run "User service launcher (scripts/verticalshell-start)"
check_bin req pactl "PulseAudio/PipeWire control (libpulse)"
TERM_BIN="$(configured_terminal)"
check_bin req "$TERM_BIN" "Terminal (commands.terminal, default kitty)"

printf "\n${BOLD}Fonts:${RESET}\n"
if [ -f "$SYMBOL_FONT" ]; then
    printf "  ${GREEN}✓${RESET} %-22s ${DIM}bundled subset icon font (fonts/VerticalShellSymbols.ttf)${RESET}\n" "VerticalShellSymbols.ttf"
else
    printf "  ${RED}✗${RESET} %-22s ${RED}MISSING${RESET} — bundled subset icon font (fonts/VerticalShellSymbols.ttf)\n" "VerticalShellSymbols.ttf"
    req_missing=$((req_missing + 1))
fi
check_font opt "Material Symbols Rounded" "Runtime fallback only if the bundled subset fails to load"
check_font opt "Inter" "Default UI font (override via theme.font in config.json)"
check_font opt "Google Sans Flex" "Optional alternative UI font (set theme.font in config.json)"
check_font opt "JetBrains Mono" "Default monospace font (override via theme.fontMono)"

printf "\n${BOLD}Optional — Rebuild the subset icon font (not needed to run):${RESET}\n"
printf "  ${DIM}ttf-material-symbols-variable-git and python-fonttools are only needed to rebuild fonts/VerticalShellSymbols.ttf (scripts/build-icon-font.py).${RESET}\n"
if [ -f "$ICON_SOURCE" ]; then
    printf "  ${GREEN}✓${RESET} %-22s ${DIM}ttf-material-symbols-variable-git (rebuild source only)${RESET}\n" "icon font source"
else
    printf "  ${YELLOW}○${RESET} %-22s ${YELLOW}optional${RESET} — ttf-material-symbols-variable-git (only to rebuild the subset)\n" "icon font source"
    opt_missing=$((opt_missing + 1))
fi
if python3 -c "import fontTools" >/dev/null 2>&1; then
    printf "  ${GREEN}✓${RESET} %-22s ${DIM}python-fonttools (only to rebuild the subset)${RESET}\n" "python-fonttools"
else
    printf "  ${YELLOW}○${RESET} %-22s ${YELLOW}optional${RESET} — python-fonttools (only to rebuild the subset)\n" "python-fonttools"
    opt_missing=$((opt_missing + 1))
fi

printf "\n${BOLD}Optional — Capture (screenshots & screen recording):${RESET}\n"
check_bin opt wl-screenrec "Wayland hardware screen recording (recommended for Intel VAAPI)"
check_bin opt wf-recorder "Wayland screen recording (fallback)"
check_bin opt gpu-screen-recorder "Hardware-accelerated screen recording (fallback)"
check_bin opt grim "Wayland screenshot capture"
check_bin opt magick "ImageMagick (annotation / thumbnail processing)"
check_bin opt jq "JSON parsing in capture scripts"
check_bin opt wl-copy "Wayland clipboard copy"
check_bin opt ffmpeg "Video wallpaper frame sampling & media thumbnails"
check_bin opt curl "Homelab health/wake & API helpers"
if python3 -c "import PIL" >/dev/null 2>&1; then
    printf "  ${GREEN}✓${RESET} %-22s ${DIM}Python Pillow (wallpaper palette sampling)${RESET}\n" "python3-pillow"
else
    printf "  ${YELLOW}○${RESET} %-22s ${YELLOW}MISSING (optional)${RESET} — Python Pillow (wallpaper palette sampling)\n" "python3-pillow"
    opt_missing=$((opt_missing + 1))
fi

printf "\n${BOLD}Optional — Audio, Display & Network:${RESET}\n"
check_bin opt cava "Audio visualizer in notch and desktop edge"
check_bin opt ddcutil "External monitor DDC/CI brightness control"
check_bin opt brightnessctl "Laptop backlight brightness control"
check_bin opt hyprsunset "Night light / blue-light filter"
check_bin opt pw-play "PipeWire UI sound effects"
check_bin opt nmcli "NetworkManager Wi-Fi panel in right pocket"

printf "\n${BOLD}Optional — Music player (modules.music):${RESET}\n"
check_bin opt mpv "Plays the songs (headless, only while something is loaded)"
if python3 -c "from gi.repository import Gio, GLibUnix" >/dev/null 2>&1; then
    printf "  ${GREEN}✓${RESET} %-22s ${DIM}PyGObject (the player's D-Bus and main loop)${RESET}\n" "python-gobject"
else
    printf "  ${YELLOW}○${RESET} %-22s ${YELLOW}optional${RESET} — PyGObject (the player's D-Bus and main loop)\n" "python-gobject"
    opt_missing=$((opt_missing + 1))
fi

printf "\n${BOLD}Optional: Workspace fold (hypr/duo, built from source):${RESET}\n"
check_bin opt g++ "C++ compiler (base-devel)"
check_bin opt make "Build tool (base-devel)"
check_bin opt pkg-config "Finds the headers (base-devel)"
duo_missing=""
for p in hyprland pixman-1 libdrm pangocairo libinput wayland-server xkbcommon glesv2; do
    pkg-config --exists "$p" 2>/dev/null || duo_missing="$duo_missing $p"
done
if [ -z "$duo_missing" ]; then
    printf "  ${GREEN}✓${RESET} %-22s ${DIM}Hyprland %s headers and libraries (tested with 0.56.2)${RESET}\n" "duo headers" "$(pkg-config --modversion hyprland)"
else
    printf "  ${YELLOW}○${RESET} %-22s ${YELLOW}optional${RESET}, missing:%s\n" "duo headers" "$duo_missing"
    opt_missing=$((opt_missing + 1))
fi

printf "\n${BOLD}Optional — Desktop Menu:${RESET}\n"
check_bin opt hyprpicker "Screen colour picker action"
check_bin opt xdg-open "Open home directory / files"

printf "\n${BOLD}Environment:${RESET}\n"
if command -v Hyprland >/dev/null 2>&1; then
    hver=$(Hyprland --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -n 1 || true)
    if [ -n "$hver" ]; then
        printf "  ${GREEN}✓${RESET} %-22s ${DIM}v%s (VerticalShell targets Hyprland >= 0.48)${RESET}\n" "Hyprland version" "$hver"
    fi
fi
if [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] || pgrep -x Hyprland >/dev/null 2>&1; then
    printf "  ${GREEN}✓${RESET} %-22s ${DIM}Hyprland session detected${RESET}\n" "Hyprland session"
else
    printf "  ${YELLOW}○${RESET} %-22s ${YELLOW}not currently running${RESET}\n" "Hyprland session"
fi
if [ -f "$HOME/.config/verticalshell/config.json" ]; then
    printf "  ${GREEN}✓${RESET} %-22s ${DIM}%s${RESET}\n" "config.json" "$HOME/.config/verticalshell/config.json"
else
    printf "  ${YELLOW}○${RESET} %-22s ${YELLOW}not found (using built-in defaults; copy config.example.json)${RESET}\n" "config.json"
fi

printf "\n"
if [ "$req_missing" -gt 0 ]; then
    printf "${RED}Result: %d required dependency(ies) missing${RESET} (%d optional missing).\n" "$req_missing" "$opt_missing"
    exit 1
else
    printf "${GREEN}Result: all required dependencies present${RESET} (%d optional missing).\n" "$opt_missing"
    exit 0
fi
