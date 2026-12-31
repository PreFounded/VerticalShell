# VerticalShell

[![CI](https://github.com/PreFounded/VerticalShell/actions/workflows/ci.yml/badge.svg)](https://github.com/PreFounded/VerticalShell/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Hyprland](https://img.shields.io/badge/Hyprland-0.56%2B-58E1FF)](https://hyprland.org/)
[![Quickshell](https://img.shields.io/badge/Quickshell-Wayland-9D7CD8)](https://quickshell.outfoxxed.me/)

A lightweight, modular [Quickshell](https://quickshell.outfoxxed.me/) desktop shell for **Hyprland** (Arch Linux, Wayland): dynamic-island top notch, 4-strip rounded screen frame with spring-animated corner pockets, Wayland notification stack, desktop right-click menu & wallpaper picker, region screenshot & screen recording overlay, `Alt+Tab` workspace dial, standalone local todos, a floating daily ink/text notebook, and optional music from your own Navidrome server.

Hardware OpenGL rendering is **enabled out of the box** (`performance.softwareRenderer: false`, `performance.lowPower: false`), giving you GPU shaders, the Tide bottom-edge visualizer, and drop shadows on modern GPUs. For low-RAM laptops or older integrated GPUs, enable the **low-power preset** (`softwareRenderer: true`, `lowPower: true`) for ~60 MiB PSS / 0 MiB GPU. See [`docs/HARDWARE-TUNING.md`](docs/HARDWARE-TUNING.md).

---

## Demo & Screenshots

![VerticalShell live tour](docs/screenshots/demo.webp)

*15-second tour (right pocket with media card, notch song shelf, floating notebook, launcher, keybinds sheet, and local todos). [Watch or download full 1280×800 30 fps MP4](docs/screenshots/demo.mp4).*

### One light for every popup

![The light on the popups](docs/screenshots/light.webp)

Pockets, notifications, the launcher, the workspace dial, and the capture bar carry the notch's light on their edge. It takes the color of the app or the wallpaper, turns red while recording, and drains as a notification runs out. `notch.glow` in `config.json` sets its strength (`0` = off). It needs the GPU renderer. [Watch the 31-second film](docs/screenshots/light.mp4).

| Dynamic Notch Song Shelf (`Super+\`) | Right Pocket & Media Card (`Super+N`) | Desktop Menu & Wallpaper Picker |
| :---: | :---: | :---: |
| ![Song shelf in the notch](docs/screenshots/shelf.webp) | ![Right pocket and media card](docs/screenshots/right-media.webp) | ![Desktop right-click menu](docs/screenshots/desktop-menu.webp) |

| Local Todos Pocket (`Super+A`) | Quick-Add Todo Drop (`Super+Alt+T`) | Focus Timer Pill (`Super+Alt+C`) |
| :---: | :---: | :---: |
| ![Left pocket todos](docs/screenshots/left-todos.webp) | ![Quick-add todo drop](docs/screenshots/todo-drop.webp) | ![Focus timer pill](docs/screenshots/timer.webp) |

| Keybinds Sheet (`Super+/`) | Floating Notebook (`Super+Alt+B`) | Synced Lyrics & Toast |
| :---: | :---: | :---: |
| ![Keybinds sheet](docs/screenshots/keybinds.webp) | ![Floating daily notebook](docs/screenshots/notebook.webp) | ![Synced lyrics and notification toast](docs/screenshots/notif.webp) |

| Launcher | Quick Settings & Notification |
| :---: | :---: |
| ![Launcher](docs/screenshots/launcher.webp) | ![Right corner pocket and notification](docs/screenshots/right-pocket.webp) |

*Captured inside an isolated nested Hyprland 1440×900 hardware-OpenGL session using procedural sample wallpapers, synthetic Navidrome tracks, and sample local todos.*

---

## Quick Start (Arch Linux)

### 1. Install Dependencies

**Required core packages (official Arch repos):**
```bash
sudo pacman -S --needed hyprland python python-pillow inter-font ttf-jetbrains-mono \
    swaybg grim imagemagick jq wl-clipboard brightnessctl hyprsunset pipewire \
    libpulse kitty
```
*(Replace `kitty` with your preferred terminal in `commands.terminal` inside `~/.config/verticalshell/config.json`.)*

**Required AUR package (`quickshell-git`):**
```bash
yay -S --needed quickshell-git
```

**Optional packages (enable extra features):**
```bash
# Official repos: audio visualizer, video wallpapers, music player, color picker, external DDC/CI brightness
sudo pacman -S --needed cava mpvpaper mpv python-gobject hyprpicker ddcutil

# AUR: hardware-accelerated region screen recording
yay -S --needed wl-screenrec

# ONLY needed if you rebuild the bundled icon font (fonts/VerticalShellSymbols.ttf)
sudo pacman -S --needed python-fonttools
yay -S --needed ttf-material-symbols-variable-git
```

> **Note:** A subsetted Material Symbols font (`fonts/VerticalShellSymbols.ttf`, ~560 KiB) is already bundled in the repo, so you do **not** need `ttf-material-symbols-variable-git` or `python-fonttools` just to run VerticalShell.

### 2. Clone & Run the Idempotent Installer

**Bash / Zsh:**
```bash
git clone https://github.com/PreFounded/VerticalShell ~/Projects/VerticalShell
cd ~/Projects/VerticalShell
./scripts/install.sh            # use --dry-run first to preview actions
```

**Fish:**
```fish
git clone https://github.com/PreFounded/VerticalShell ~/Projects/VerticalShell
cd ~/Projects/VerticalShell
./scripts/install.sh            # use --dry-run first to preview actions
```

`scripts/install.sh` safely:
- Links `~/.config/quickshell/verticalshell` -> repo root
- Links `~/.local/bin/verticalshell-start` -> `scripts/verticalshell-start`
- Copies `config.example.json` -> `~/.config/verticalshell/config.json` (never overwrites an existing config)
- Runs `scripts/check-deps.sh` and prints ready-to-paste Hyprland Lua startup and keybind snippets

### 3. Add to Hyprland & Launch

Add to `~/.config/hypr/hyprland.lua` (Hyprland 0.56+/0.57+; legacy `.conf` support was removed in Hyprland 0.57 — see [`docs/CUSTOMIZATION.md`](docs/CUSTOMIZATION.md) for keybinds):
```lua
hl.on("hyprland.start", function()
    hl.exec_cmd("dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP HYPRLAND_INSTANCE_SIGNATURE")
    hl.exec_cmd("~/.config/quickshell/verticalshell/scripts/set-wallpaper --restore")
    hl.exec_cmd("~/.local/bin/verticalshell-start")
end)
```

Ensure `~/.local/bin` is on your `PATH` (in Bash/Zsh: `export PATH="$HOME/.local/bin:$PATH"`; in Fish: `fish_add_path ~/.local/bin`) and start immediately:
```bash
verticalshell-start
```

---

## Low-Power Preset (Low-RAM / Older Integrated GPUs)

VerticalShell defaults to hardware OpenGL (`softwareRenderer: false`, `lowPower: false`). If you run on an older integrated GPU or an 8 GB RAM laptop, add the following to `~/.config/verticalshell/config.json` and restart with `verticalshell-start`:

```json
{
  "performance": {
    "softwareRenderer": true,
    "lowPower": true,
    "desktopWhenOccupied": false,
    "ddcutil": false
  }
}
```

This switches to `QT_QUICK_BACKEND=software` (~60 MiB PSS / 0 MiB GPU / 10 threads), disables idle `cava` visualizers, and relaxes background polling. Full profiling and tuning notes live in [`docs/HARDWARE-TUNING.md`](docs/HARDWARE-TUNING.md).

---

## Optional: Your Own Music (`modules.music`, off by default)

With a [Navidrome](https://www.navidrome.org/) or other Subsonic API server, VerticalShell shows your songs in the launcher, the media card, and a keyboard shelf in the notch (`Super+\`), with synced lyrics and its own volume control. Setup and keybinds are in [`docs/CUSTOMIZATION.md`](docs/CUSTOMIZATION.md), section 4.

> **After an update, restart the player as well:** `systemctl --user restart verticalshell-music.service`. Restarting the bar alone leaves the old player running.

---

## Multi-Monitor & Display Notes

- **768p–4K Displays:** Compact defaults (`frame: 8`, `barHeight: 36`, `notchWidth: 380`, `Flickable` scrolling pockets) fit `1360×768` and `1080p` screens cleanly without overflow while scaling up to `1440p` and `4K`. Set `monitors.primary` in `~/.config/verticalshell/config.json` (e.g. `"HDMI-A-1"`) to pin a preferred main display when docked; unplugging automatically falls back to the remaining screen.
- **Optional Portrait Dashboard (`day/Board.qml`):** Kept in the repo and **disabled by default** (`modules.board: false`). To enable it on a portrait monitor, set `"board": true` under `"modules"` in `~/.config/verticalshell/config.json` (live-reloaded automatically).

---

## Useful IPC Commands

```bash
qs -c verticalshell ipc call keys toggle         # Toggle keybinds cheatsheet (Super+/)
qs -c verticalshell ipc call bar togglePin       # Pin / unpin the top notch
qs -c verticalshell ipc call bar dnd             # Toggle Do Not Disturb
qs -c verticalshell ipc call bar status          # Print notch & service status
qs -c verticalshell ipc call verticalshell state # Dump live perfMode, screens, battery, visualizer state
qs -c verticalshell ipc call right toggle        # Toggle right corner pocket (quick settings + inbox)
qs -c verticalshell ipc call left toggle         # Toggle left corner pocket (todos + optional widgets)
qs -c verticalshell ipc call inbox toggle        # Toggle notification pocket
qs -c verticalshell ipc call desktop menu        # Open desktop right-click menu on focused monitor
qs -c verticalshell ipc call notebook toggle     # Open / close floating daily notebook
qs -c verticalshell ipc call todo toggle         # Open / close quick-add todo drop
qs -c verticalshell ipc call wsdial toggle       # Open / close Alt+Tab workspace dial
qs -c verticalshell ipc call capture shot        # Open region screenshot overlay
qs -c verticalshell ipc call capture record      # Open region screen recording overlay
qs -c verticalshell ipc call music toggle        # Play / pause your music (modules.music)
qs -c verticalshell ipc call shelf toggle        # Song shelf in the notch (modules.music)
```

---

## Documentation & AI Agent Context

- **[`AGENTS.md`](AGENTS.md)** — Full engineering handbook (repo map, singleton graph, QML/Wayland invariants, extension recipes, verification commands)
- **[`CLAUDE.md`](CLAUDE.md)** — Concise pointer & invariant quick-card for Claude Code
- **[`DESIGN.md`](DESIGN.md)** — Design system, tokens, motion physics, and software-renderer counterparts
- **[`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)** — Wayland layer-shell stack, 4-strip `Frame.qml`, `Pocket.qml` lazy-unmap + `Flickable`, `Bar.qml` & `Notch*.qml` hosts, `Config.qml` live-reload, complete IPC reference
- **[`docs/CUSTOMIZATION.md`](docs/CUSTOMIZATION.md)** — Full `config.json` schema (including `reducedMotion`, `dayStart`, `dayEnd`), `Theme.qml` overrides, multi-monitor setup, Hyprland keybinds, Bash/Zsh & Fish helpers
- **[`docs/UPGRADING.md`](docs/UPGRADING.md)** — Pulling upstream updates, handling conflicts, and rebuilding `fonts/VerticalShellSymbols.ttf`
- **[`docs/HARDWARE-TUNING.md`](docs/HARDWARE-TUNING.md)** — Low-spec integrated GPU & low-RAM tuning (`softwareRenderer`, `lowPower`, `desktopWhenOccupied`, `ddcutil`, `QSG_RENDER_LOOP=basic`, PSS/FD profiling)

## Credits, Contributing & License

- Built by **Vertical** ([@VerticalSkills on YouTube](https://www.youtube.com/@VerticalSkills)). If you like small, thoughtful tools and apps, check out [CozyBits](https://cozybits.site).
- Contributions are welcome; see `CONTRIBUTING.md` for workflow, testing, and PR checks (automated checks run via `.github/workflows/ci.yml`).
- Licensed under the **MIT License** (`LICENSE`) — Copyright (c) 2026 Vertical (`@Vertical` / `@VerticalSkills`).
