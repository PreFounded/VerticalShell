#!/usr/bin/env bash
# Idempotent VerticalShell installer (safe, never overwrites existing config.json).
# Usage: ./scripts/install.sh [--dry-run] [--music | --no-music] [--duo | --no-duo]
set -euo pipefail

DRY_RUN=0
MUSIC=auto      # auto = only when modules.music is already on in config.json
DUO=auto        # auto = only rebuild the workspace fold if it is already installed
for arg in "$@"; do
    case "$arg" in
        --dry-run|-n) DRY_RUN=1 ;;
        --music) MUSIC=1 ;;
        --no-music) MUSIC=0 ;;
        --duo) DUO=1 ;;
        --no-duo) DUO=0 ;;
        -h|--help)
            echo "Usage: $0 [--dry-run] [--music | --no-music] [--duo | --no-duo]"
            echo "  Links VerticalShell into ~/.config/quickshell/verticalshell and ~/.local/bin/verticalshell-start,"
            echo "  copies config.example.json to ~/.config/verticalshell/config.json if missing, and checks deps."
            echo "  --music     install the music player's user service, and restart it if it is running"
            echo "              (done by itself when modules.music is already true in your config)"
            echo "  --no-music  stop and remove that service"
            echo "  --duo       build and install the workspace fold, a Hyprland plugin (hypr/duo/README.md)"
            echo "              (rebuilt by itself once it is installed)"
            echo "  --no-duo    unload and remove it"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg (use --dry-run or --help)" >&2
            exit 2
            ;;
    esac
done

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
QS_DIR="$HOME/.config/quickshell"
QS_LINK="$QS_DIR/verticalshell"
BIN_DIR="$HOME/.local/bin"
BIN_LINK="$BIN_DIR/verticalshell-start"
CFG_DIR="$HOME/.config/verticalshell"
CFG_FILE="$CFG_DIR/config.json"

GREEN=$'\033[32m'
YELLOW=$'\033[33m'
BOLD=$'\033[1m'
DIM=$'\033[2m'
RESET=$'\033[0m'

run() {
    if [ "$DRY_RUN" = "1" ]; then
        printf "  ${YELLOW}[dry-run]${RESET} %s\n" "$*"
    else
        "$@"
    fi
}

printf "${BOLD}VerticalShell Installer${RESET}"
[ "$DRY_RUN" = "1" ] && printf " ${YELLOW}(dry-run mode)${RESET}"
printf "\nRepo root: %s\n\n" "$REPO_ROOT"

# 1. Link ~/.config/quickshell/verticalshell -> $REPO_ROOT
if [ -L "$QS_LINK" ] && [ "$(readlink -f "$QS_LINK")" = "$REPO_ROOT" ]; then
    printf "  ${GREEN}✓${RESET} %s already linked to %s\n" "$QS_LINK" "$REPO_ROOT"
elif [ -e "$QS_LINK" ] && [ ! -L "$QS_LINK" ]; then
    if [ "$(cd "$QS_LINK" && pwd)" = "$REPO_ROOT" ]; then
        printf "  ${GREEN}✓${RESET} %s is the repo directory itself\n" "$QS_LINK"
    else
        printf "  ${YELLOW}!${RESET} %s already exists and is not a symlink — skipping (move it aside manually if desired)\n" "$QS_LINK"
    fi
else
    run mkdir -p "$QS_DIR"
    run ln -sfn "$REPO_ROOT" "$QS_LINK"
    printf "  ${GREEN}✓${RESET} Linked %s -> %s\n" "$QS_LINK" "$REPO_ROOT"
fi

# 2. Link ~/.local/bin/verticalshell-start -> $REPO_ROOT/scripts/verticalshell-start
if [ -L "$BIN_LINK" ] && [ "$(readlink -f "$BIN_LINK")" = "$REPO_ROOT/scripts/verticalshell-start" ]; then
    printf "  ${GREEN}✓${RESET} %s already linked\n" "$BIN_LINK"
elif [ -e "$BIN_LINK" ] && [ ! -L "$BIN_LINK" ]; then
    printf "  ${YELLOW}!${RESET} %s is an existing regular file — skipping symlink (move it aside and re-run)\n" "$BIN_LINK"
else
    run mkdir -p "$BIN_DIR"
    run ln -sfn "$REPO_ROOT/scripts/verticalshell-start" "$BIN_LINK"
    printf "  ${GREEN}✓${RESET} Linked %s -> %s/scripts/verticalshell-start\n" "$BIN_LINK" "$REPO_ROOT"
fi

# 3. Copy config.example.json -> ~/.config/verticalshell/config.json (never overwrite!)
if [ -f "$CFG_FILE" ]; then
    printf "  ${GREEN}✓${RESET} %s already exists (kept untouched)\n" "$CFG_FILE"
else
    run mkdir -p "$CFG_DIR"
    run cp "$REPO_ROOT/config.example.json" "$CFG_FILE"
    printf "  ${GREEN}✓${RESET} Created starter config at %s\n" "$CFG_FILE"
fi

# 4. Music player service (optional). The bar starts it when modules.music is on.
UNIT="verticalshell-music.service"
UNIT_LINK="$HOME/.config/systemd/user/$UNIT"
if [ "$MUSIC" = auto ]; then
    MUSIC=0; KEEP=1
    if python3 - "$CFG_FILE" 2>/dev/null <<'PY'
import json, sys
sys.exit(json.load(open(sys.argv[1])).get("modules", {}).get("music") is not True)
PY
    then MUSIC=1; fi
fi
if [ "$MUSIC" = 1 ]; then
    run mkdir -p "$(dirname "$UNIT_LINK")"
    run ln -sfn "$REPO_ROOT/scripts/music/$UNIT" "$UNIT_LINK"
    run systemctl --user daemon-reload || true
    # a running player is still the old code until it restarts
    run systemctl --user try-restart "$UNIT" || true
    printf "  ${GREEN}✓${RESET} Music player service installed (%s)\n" "$UNIT_LINK"
    printf "    1. set modules.music to true and music.url to your server in %s\n" "$CFG_FILE"
    printf "    2. python3 %s/scripts/music/musicd.py --login\n" "$REPO_ROOT"
    printf "    ${YELLOW}After every update that touches musicd.py: systemctl --user restart %s${RESET}\n" "$UNIT"
elif [ -z "${KEEP:-}" ] && { [ -L "$UNIT_LINK" ] || [ -e "$UNIT_LINK" ]; }; then
    run systemctl --user disable --now "$UNIT" || true
    run rm -f "$UNIT_LINK"
    run systemctl --user daemon-reload || true
    printf "  ${GREEN}✓${RESET} Music player service removed (its cache stays in ~/.cache/verticalshell-music)\n"
else
    printf "  ${DIM}○ Music player not installed (optional: --music)${RESET}\n"
fi

# 5. Workspace fold (optional Hyprland plugin). Nothing is built unless asked for or already installed.
DUO_SCRIPT="$REPO_ROOT/hypr/duo/install.sh"
DUO_SO="$HOME/.local/share/verticalshell/duo/duo.so"
DUO_FLAGS=()
[ "$DRY_RUN" = "1" ] && DUO_FLAGS+=(--dry-run)
if [ "$DUO" = 0 ]; then
    if [ -e "$DUO_SO" ]; then
        "$DUO_SCRIPT" --uninstall ${DUO_FLAGS[@]+"${DUO_FLAGS[@]}"}
    fi
elif [ "$DUO" = 1 ] || [ -e "$DUO_SO" ]; then
    "$DUO_SCRIPT" ${DUO_FLAGS[@]+"${DUO_FLAGS[@]}"} \
        || printf "  ${YELLOW}!${RESET} The workspace fold did not build. The rest of VerticalShell is not affected.\n"
else
    printf "  ${DIM}○ Workspace fold not installed (optional: --duo)${RESET}\n"
fi

# 6. Run dependency check
printf "\n"
"$REPO_ROOT/scripts/check-deps.sh" || true

# 7. Print Hyprland and shell setup snippets
cat <<EOF

${BOLD}Next Steps — Hyprland (~/.config/hypr/hyprland.lua, Hyprland 0.56+/0.57+):${RESET}
${DIM}-- Export Wayland/Hyprland env to systemd --user, restore wallpaper, start VerticalShell${RESET}
hl.on("hyprland.start", function()
    hl.exec_cmd("dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP HYPRLAND_INSTANCE_SIGNATURE")
    hl.exec_cmd("$QS_LINK/scripts/set-wallpaper --restore")
    hl.exec_cmd("~/.local/bin/verticalshell-start")
end)

${DIM}-- Recommended keybinds (non-colliding with Hyprland 0.56+/0.57+ defaults)${RESET}
${DIM}-- Note: Hyprland binds SUPER+J to togglesplit and SUPER+M to exit by default.${RESET}
hl.unbind("SUPER + J")
hl.bind("SUPER + J", hl.dsp.global("verticalshell:pin"))
hl.bind("SUPER + SHIFT + D", hl.dsp.exec_cmd("qs -c verticalshell ipc call bar dnd"))
hl.bind("SUPER + N", hl.dsp.exec_cmd("qs -c verticalshell ipc call right toggle"))
hl.bind("SUPER + SHIFT + N", hl.dsp.exec_cmd("qs -c verticalshell ipc call inbox toggle"))
hl.bind("SUPER + SHIFT + M", hl.dsp.exec_cmd("qs -c verticalshell ipc call desktop menu"))
hl.bind("SUPER + ALT + B", hl.dsp.exec_cmd("qs -c verticalshell ipc call notebook toggle"))
hl.unbind("SUPER + SHIFT + S")
hl.bind("SUPER + SHIFT + S", hl.dsp.exec_cmd("qs -c verticalshell ipc call capture shot"))
hl.bind("SUPER + SHIFT + R", hl.dsp.exec_cmd("qs -c verticalshell ipc call capture record"))
${DIM}-- More binds (wsdial, music shelf, Duo plugin): see docs/CUSTOMIZATION.md.${RESET}

${BOLD}Bash / Zsh (~/.bashrc or ~/.zshrc):${RESET}
  export PATH="\$HOME/.local/bin:\$PATH"
  alias vs-restart='~/.local/bin/verticalshell-start'
  alias vs-logs='journalctl --user -u quickshell-verticalshell.service -n 50 -f'
  alias vs-edit='\$EDITOR ~/.config/verticalshell/config.json'

${BOLD}Fish (~/.config/fish/config.fish):${RESET}
  fish_add_path ~/.local/bin
  abbr -a vs-restart '~/.local/bin/verticalshell-start'
  abbr -a vs-logs    'journalctl --user -u quickshell-verticalshell.service -n 50 -f'
  abbr -a vs-edit    '\$EDITOR ~/.config/verticalshell/config.json'

${DIM}Low-RAM or integrated GPU: set "softwareRenderer": true under "performance" in ${CFG_FILE}, then run verticalshell-start.${RESET}

${BOLD}Start VerticalShell now:${RESET}
  ~/.local/bin/verticalshell-start
EOF
