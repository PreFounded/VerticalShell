# VerticalShell Customization Guide

VerticalShell reads `~/.config/verticalshell/config.json` (or the path in `$VERTICALSHELL_CONFIG`) and **live-reloads** changes automatically. Any omitted key falls back to portable defaults in `Config.qml`.

---

## 1. Complete `config.json` Schema Reference

Start from `config.example.json` (or run `./scripts/install.sh` which copies it if missing):

### `modules` (all booleans)
| Key | Default | Description |
|---|---|---|
| `frame` | `true` | 4-strip black rounded screen frame + corner hover sensors (`bar/Frame.qml`). |
| `desktop` | `true` | Bottom-layer desktop click-catcher, widgets, and right-click `DesktopMenu`. |
| `notifs` | `true` | Wayland notification daemon + top-right toast pocket (`notif/NotifPocket.qml`). |
| `rightPocket` | `true` | Bottom-right quick settings & inbox pocket (`dash/RightPocket.qml`). |
| `capture` | `true` | Screenshot & screen recording overlay + status pill (`capture/`). |
| `notebook` | `true` | Floating daily ink/text notebook emerging from the notch (`notebook/`). |
| `leftPocket` | `true` | Bottom-left pocket (`dash/LeftPocket.qml`). Loads when `true` **and** at least one of `todos`, `lifeStats`, `claudeUsage`, or `agyUsage` is `true`. |
| `todos` | `true` | Standalone local todos (`scripts/life/local_todos.py`, stored in `~/.local/state/verticalshell/todos.json`). Powers both `Super+Alt+T` quick-add and the bottom-left `Todos` tile when `lifeStats`/`commands.haven` are not configured. |
| `wsdial` | `true` | `Alt+Tab` workspace dial out of the notch (`wsdial/WsDial.qml`). Logs app-key transitions locally to `~/.local/state/verticalshell/wsdial/` (no window titles). |
| `board` | `false` | Optional portrait-monitor dashboard (`day/Board.qml`). |
| `gate` | `false` | Optional wake/routine gate overlay (`day/Gate.qml`). |
| `water` | `false` | Optional hydration reminder overlay (`water/WaterFlood.qml`). |
| `eyes` | `false` | Optional 20-20-20 eye-break overlay (`eyes/EyeBreak.qml`). |
| `lab` | `false` | Optional homelab status/wake probe (`services/Lab.qml`). |
| `lifeStats` | `false` | Optional habits/sleep/todos tile (`services/LifeStats.qml`). |
| `claudeUsage` | `false` | Optional Claude usage tile (`services/ClaudeUsage.qml`). |
| `agyUsage` | `false` | Optional Antigravity usage tile (`services/AgyUsage.qml`). |
| `music` | `false` | Optional music from your own Navidrome or other Subsonic API server. Needs `music.url`, `mpv`, `python-gobject`, and the player service; see section 4. |

### `performance` (all booleans)
| Key | Default | Description |
|---|---|---|
| `softwareRenderer` | `false` | Read by `scripts/verticalshell-start`. `false` = hardware OpenGL (`MESA_GLTHREAD=false`, ~112 MiB PSS) with GLSL shaders, drop shadows, and Tide visualizer. `true` = ultra-light 0-GPU mode (`QT_QUICK_BACKEND=software`, ~60 MiB PSS / 0 MiB GPU / 10 threads) for low-RAM or older integrated GPUs. Restart VerticalShell after changing. |
| `lowPower` | `false` | Set `true` to disable `cava` visualizers (notch & desktop default) and relax `Status.qml` polling to 60 s. See [`docs/HARDWARE-TUNING.md`](HARDWARE-TUNING.md). |
| `desktopWhenOccupied` | `false` | When `false`, unmaps `desktop/Desktop.qml` whenever a workspace has any window open, saving ~16–25 MB shared RAM per display. |
| `ddcutil` | `false` | Enables external monitor DDC/CI brightness control (`services/Brightness.qml`). Keep `false` on TVs/panels that do not support DDC/CI to avoid I2C stalls. |

### `theme` (overrides `Theme.qml` defaults; empty string or `-1` keeps default)
| Key | Built-in Default | Description |
|---|---|---|
| `font` | `"Inter"` | Primary UI font (e.g. `"Inter"`, `"Google Sans Flex"`, `"Cantarell"`). |
| `fontMono` | `"JetBrains Mono"` | Monospace font for readouts, timers, and code. |
| `accent` | `"#FF9EAA"` | Accent hex color used across active chips, sliders, and toggles. |
| `frame` | `8` | Screen border thickness in pixels (compact default for `768p–4K`). |
| `frameRadius` | `14` | Inner concave corner radius of the screen frame. |
| `barHeight` | `36` | Notch bottom height (`islandHeight = max(24, barHeight - frame)`). |
| `rounding` | `20` | Corner & ear rounding radius for pockets. |
| `reducedMotion` | `false` | When `true`, snaps `Spring` transitions immediately and shortens `Anim` durations to `60–100 ms`. |
| `pockets` | `"smooth"` | How the bottom corner pockets open: `"smooth"` glides from rest, `"classic"` is the quicker spring. |
| `dayStart` | `7` | Hour (0–23) when the day-progress bar begins. |
| `dayEnd` | `23` | Hour (0–23) when the day-progress bar ends. |

### `notch`
| Key | Default | Description |
|---|---|---|
| `glow` | `1` | Strength of the light on the notch edge. `0` turns it off, `0.5` is half as bright. |
| `states` | `true` | Short pills when focus, the charger, the audio output, or the microphone change. |
| `media` | `true` | A pill when a new track starts in any player that speaks MPRIS. |

### `music` (only used with `modules.music`)
| Key | Default | Description |
|---|---|---|
| `url` | `""` | Address of your server without `/rest`, for example `https://music.example.com`. Empty means off. |
| `loginFile` | `"~/.config/verticalshell/music-login.json"` | Written by `scripts/music/musicd.py --login`, mode 600. Holds a salted token, not your password. A file that others can read is refused. |
| `loginCommand` | `""` | A command that prints the login instead, for a password manager: `{"username": "...", "password": "..."}` or `{"u": "...", "s": "salt", "t": "token"}`. Wins over `loginFile`. |
| `cacheMB` | `2048` | Disk space for played songs in `~/.cache/verticalshell-music`. Oldest unplayed songs are evicted first. |

### `location`, `monitors`, `wallpaper`, `commands`, `homelab`
- **`location.lat` / `location.lng`**: Decimal coordinates for automatic sunset/sunrise `hyprsunset` scheduling. Leave `null` for manual-only night light.
- **`monitors.primary`**: Output name of your main display (e.g. `"HDMI-A-1"` or `"DP-1"`, or `""` for automatic detection).
- **`monitors.board`**: Output name for optional `day/Board.qml` (leave `""` to auto-bind to any portrait monitor where `height > width`).
- **`wallpaper.path`**: Explicit wallpaper file path for `WallPalette` (leave `""` to auto-read `~/.cache/current-wallpaper` maintained by `scripts/set-wallpaper`).
- **`wallpaper.dir`**: Folder scanned by `DesktopMenu`'s wallpaper picker (default `"~/Pictures/Wallpapers"`).
- **`commands.terminal`**: Terminal launched from `DesktopMenu` (default `"kitty"`).
- **`commands.setWallpaper`**: Custom wallpaper command; leave `""` to use the bundled `scripts/set-wallpaper`.
- **`homelab.*`**: Only used when `modules.lab` is `true` and `homelab.healthUrl` is non-empty.

---

## 2. Multi-Monitor Setup (`768p–4K` & Dual Displays)

VerticalShell's compact defaults fit `1360×768` and `1080p` screens cleanly without overflow while scaling up to `1440p` and `4K`:
- `Theme.frame: 8`, `Theme.barHeight: 36`, and `Theme.notchWidth: 380` keep the notch compact without crowding workspaces.
- `Pocket.qml` automatically clamps height to `screen.height - Theme.barHeight - 24` and scrolls inside a `Flickable`.
- `bar/Bar.qml` attaches a notch to every landscape monitor (`width >= height`).
- To pin a specific primary monitor when docked, set:
  ```json
  {
    "monitors": {
      "primary": "HDMI-A-1"
    }
  }
  ```
  When you unplug the external monitor, VerticalShell automatically falls back to the remaining active screen.

### Enabling the Optional Portrait `Board`

> **Note:** The built-in `day/` engine powering `Board` is a routine dashboard (`scripts/day/`) with optional API sync. It is **OFF by default** (`modules.board: false`) and spawns nothing until enabled; customize `scripts/day/` or replace `day/Board.qml` before enabling it as a generic portrait dashboard.

If you rotate a monitor to portrait and want the full-height `day/Board.qml` dashboard:
```json
{
  "modules": {
    "board": true
  },
  "monitors": {
    "board": ""
  }
}
```
With `monitors.board: ""`, `Board.qml` appears exclusively on screens where `height > width`, leaving landscape screens untouched.

---

## 3. Hyprland Configuration (Hyprland 0.56+/0.57+ `hyprland.lua`)

> **Keybind safety note (Hyprland 0.56+ defaults):** Stock Hyprland binds `SUPER + M` to **`exit`** (logs out the session!) and `SUPER + J` to `togglesplit`. Always use a non-colliding key like `SUPER + SHIFT + M` for the desktop menu, and explicitly `unbind` `SUPER + J` before binding it to VerticalShell.

### Option A (Primary, Hyprland 0.56+): `~/.config/hypr/hyprland.lua`
```lua
-- Startup (runs once on Hyprland start)
hl.on("hyprland.start", function()
    hl.exec_cmd("dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP HYPRLAND_INSTANCE_SIGNATURE")
    hl.exec_cmd("~/.config/quickshell/verticalshell/scripts/set-wallpaper --restore")
    hl.exec_cmd("~/.local/bin/verticalshell-start")
end)

-- VerticalShell keybinds (avoid colliding with Hyprland 0.56+ default SUPER + M = exit)
hl.unbind("SUPER + J")
hl.bind("SUPER + J", hl.dsp.global("verticalshell:pin"))
hl.bind("SUPER + N", hl.dsp.global("verticalshell:right"))
hl.bind("SUPER + A", hl.dsp.global("verticalshell:left"))
hl.bind("SUPER + Comma", hl.dsp.global("verticalshell:inbox"))
hl.bind("SUPER + Slash", hl.dsp.global("verticalshell:keys"))
hl.bind("SUPER + ALT + T", hl.dsp.exec_cmd("qs -c verticalshell ipc call -- todo toggle"))
hl.bind("SUPER + ALT + B", hl.dsp.exec_cmd("qs -c verticalshell ipc call notebook toggle"))
hl.bind("SUPER + ALT + C", hl.dsp.global("verticalshell:chrono"))
hl.bind("ALT + Tab", hl.dsp.global("verticalshell:wsdial"))
for _, key in ipairs({ "Alt_L", "Alt_R" }) do
    hl.bind(key, hl.dsp.global("verticalshell:wsdial-alt"), { transparent = true, ignore_mods = true, non_consuming = true })
end
-- Hold Super alone to show the notch; transparent, so other Super binds still work
hl.bind("Super_L", hl.dsp.global("verticalshell:super"), { transparent = true, ignore_mods = true })
hl.unbind("SUPER + SHIFT + S")
hl.bind("SUPER + SHIFT + S", hl.dsp.global("verticalshell:shot"))
hl.bind("SUPER + SHIFT + R", hl.dsp.global("verticalshell:record"))
hl.bind("Print", hl.dsp.global("verticalshell:shotScreen"))
hl.bind("SUPER + SHIFT + M", hl.dsp.exec_cmd("qs -c verticalshell ipc call desktop menu"))
```

### Option B (Legacy, Hyprland `<=0.56`, removed in 0.57): `~/.config/hypr/hyprland.conf`
```ini
# Export Wayland/Hyprland env to systemd --user before starting VerticalShell
exec-once = dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP HYPRLAND_INSTANCE_SIGNATURE
exec-once = ~/.config/quickshell/verticalshell/scripts/set-wallpaper --restore
exec-once = ~/.local/bin/verticalshell-start

# Dynamic-island top notch (unbind default togglesplit on SUPER+J first)
unbind = SUPER, J
bind = SUPER, J, global, verticalshell:pin
bind = SUPER, Slash, global, verticalshell:keys
# Hold Super alone to show the notch (i = whatever other modifiers, t = other Super binds still work)
bindit = , Super_L, global, verticalshell:super
bind = SUPER SHIFT, D, exec, qs -c verticalshell ipc call bar dnd

# Corner pockets & desktop menu (SUPER+SHIFT+M avoids Hyprland default SUPER+M exit)
bind = SUPER, N, exec, qs -c verticalshell ipc call right toggle
bind = SUPER SHIFT, N, exec, qs -c verticalshell ipc call inbox toggle
bind = SUPER, A, exec, qs -c verticalshell ipc call left toggle
bind = SUPER SHIFT, M, exec, qs -c verticalshell ipc call desktop menu

# Floating notebook & quick-add todo
bind = SUPER ALT, B, exec, qs -c verticalshell ipc call notebook toggle
bind = SUPER ALT, T, exec, qs -c verticalshell ipc call todo toggle
bind = SUPER ALT, C, global, verticalshell:chrono

# Workspace dial (Alt+Tab)
bind = ALT, Tab, global, verticalshell:wsdial
bindit = , Alt_L, global, verticalshell:wsdial-alt

# Screenshot & screen recording
unbind = SUPER SHIFT, S
bind = SUPER SHIFT, S, exec, qs -c verticalshell ipc call capture shot
bind = SUPER SHIFT, R, exec, qs -c verticalshell ipc call capture record
bind = , Print, exec, qs -c verticalshell ipc call capture screen
```

---

## 4. Music (`modules.music`)

VerticalShell can play songs from your own [Navidrome](https://www.navidrome.org/) server, or another server that speaks the Subsonic API. A small player service (`verticalshell-music.service`, `scripts/music/musicd.py`) plays them through a headless `mpv` and keeps playing while the bar restarts. It is off by default: off means no process, no socket, and no timer.

### Setup
```bash
sudo pacman -S --needed mpv python-gobject
# in ~/.config/verticalshell/config.json: "modules": { "music": true }, "music": { "url": "https://music.example.com" }
./scripts/install.sh --music
python3 scripts/music/musicd.py --login      # asks for user and password once, keeps a token
python3 scripts/music/musicd.py --check      # says what is wrong, if anything
~/.local/bin/verticalshell-start
```
You do not need to enable the service. The bar starts it when the module is on, and it exits when you turn the module off.

- **Use HTTPS.** Over plain HTTP anyone on the same network can read the token.
- **Custom CA certificate:** run `systemctl --user edit verticalshell-music.service` and add `Environment=SSL_CERT_FILE=/path/to/ca.pem` under `[Service]`.
- **Log:** `journalctl --user -u verticalshell-music.service -n 30 --no-pager`

> **After every update that touches `scripts/music/musicd.py`, run `systemctl --user restart verticalshell-music.service`.** Restarting the bar does not restart the player. `./scripts/install.sh` restarts a running player too.

### Keybinds (Hyprland 0.56+ `hyprland.lua`)
```lua
hl.bind("CTRL + XF86AudioRaiseVolume", hl.dsp.exec_cmd("qs -c verticalshell ipc call music volume up"), { locked = true, repeating = true })
hl.bind("CTRL + XF86AudioLowerVolume", hl.dsp.exec_cmd("qs -c verticalshell ipc call music volume down"), { locked = true, repeating = true })
hl.bind("CTRL + XF86AudioMute", hl.dsp.exec_cmd("qs -c verticalshell ipc call music toggle"), { locked = true })
hl.bind("SUPER + ALT + Right", hl.dsp.exec_cmd("qs -c verticalshell ipc call music next"), { locked = true })
hl.bind("SUPER + ALT + Left", hl.dsp.exec_cmd("qs -c verticalshell ipc call music prev"), { locked = true })

hl.bind("SUPER + Backslash", hl.dsp.global("verticalshell:shelf"))
hl.bind("SUPER + SHIFT + Backslash", hl.dsp.global("verticalshell:shelfBack"))
-- "let go to play" is seen through this bind; leave it out if you already have it from section 3
hl.bind("Super_L", hl.dsp.global("verticalshell:super"), { transparent = true, ignore_mods = true })
```

### Keybinds (Legacy `<=0.56` `hyprland.conf`, removed in 0.57)
```ini
# The music's own volume (the system volume stays where it is), Ctrl + mute = play / pause
bindel = CTRL, XF86AudioRaiseVolume, exec, qs -c verticalshell ipc call music volume up
bindel = CTRL, XF86AudioLowerVolume, exec, qs -c verticalshell ipc call music volume down
bindl  = CTRL, XF86AudioMute, exec, qs -c verticalshell ipc call music toggle
bindl  = SUPER ALT, Right, exec, qs -c verticalshell ipc call music next
bindl  = SUPER ALT, Left, exec, qs -c verticalshell ipc call music prev

# Song shelf in the notch: tap to open; or hold Super, keep tapping \, let go to play
bind = SUPER, backslash, global, verticalshell:shelf
bind = SUPER SHIFT, backslash, global, verticalshell:shelfBack
# "Let go to play" is seen through this bind. Leave it out if you already have it from section 3.
bindit = , Super_L, global, verticalshell:super
```

### Using it
- **Launcher:** songs appear next to apps. Type `\` first to see only songs. `Enter` plays, `Shift+Enter` plays it next.
- **Media card** in the right pocket: click the cover for up next, favorites, most played, and new songs.
- **Shelf:** arrows, `Tab`, or the wheel flip; `Enter` plays; `Shift+Enter` lines it up next; `Space` pauses; up and down set the music volume; typing searches; `Esc` closes.
- **Notch:** songs with synced lyrics on the server show the line being sung. The lyrics button in the media card turns that off.

---

## 5. Workspace Fold (Hyprland plugin, `hypr/duo/`)

A workspace change folds the screen like a foldable phone, with the page curving at the middle like bent glass. It is a native Hyprland plugin, separate from the bar, and off until you build and load it. It targets Hyprland 0.57.2 (rebuilt from source against your installed Hyprland headers).

```bash
./scripts/install.sh --duo                # build and install
~/.local/bin/verticalshell-duo-load       # load into the running session
```
At login, `hyprland.lua` (Hyprland 0.56+):
```lua
hl.on("hyprland.start", function() hl.exec_cmd("~/.local/bin/verticalshell-duo-load") end)
```
or legacy `hyprland.conf` (`<=0.56`, removed in 0.57):
```ini
exec-once = ~/.local/bin/verticalshell-duo-load
```

| Setting | How |
|---|---|
| Off and on | `hyprctl duo off` / `on`, remembered in `~/.local/state/verticalshell/duo-off` |
| Sharp fold instead of the curve (slightly cheaper) | `verticalshell-duo-load --bend 0` |
| Pages in the air (1 or 2) | `verticalshell-duo-load --pages 1` |
| Speed, slow motion while the key is held | `verticalshell-duo-load --speed 1.2 --hold 0.22` |
| Corner radius | follows `theme.frameRadius`; run the loader again after a change |

`animations:enabled = false` turns it off too. Rebuild, uninstall, and details: [`hypr/duo/README.md`](../hypr/duo/README.md).

---

## 6. Shell Helpers

VerticalShell's scripts are written in Bash so they run identically under any shell. Optional ergonomic aliases/functions:

### Bash / Zsh (`~/.bashrc` or `~/.zshrc`)
```bash
alias vs-restart='~/.local/bin/verticalshell-start'
alias vs-logs='journalctl --user -u quickshell-verticalshell.service -n 50 -f'
alias vs-state='qs -c verticalshell ipc call verticalshell state'
alias vs-deps='~/.config/quickshell/verticalshell/scripts/check-deps.sh'
alias vs-edit='${EDITOR:-nano} ~/.config/verticalshell/config.json'
vs-wall() { ~/.config/quickshell/verticalshell/scripts/set-wallpaper "$@"; }
```

### Fish (`~/.config/fish/config.fish`)
```fish
abbr -a vs-restart '~/.local/bin/verticalshell-start'
abbr -a vs-logs    'journalctl --user -u quickshell-verticalshell.service -n 50 -f'
abbr -a vs-state   'qs -c verticalshell ipc call verticalshell state'
abbr -a vs-deps    '~/.config/quickshell/verticalshell/scripts/check-deps.sh'
abbr -a vs-edit    '$EDITOR ~/.config/verticalshell/config.json'

function vs-wall --description "Set VerticalShell wallpaper"
    ~/.config/quickshell/verticalshell/scripts/set-wallpaper $argv
end
```
