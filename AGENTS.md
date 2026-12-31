# AGENTS.md — VerticalShell Engineering Handbook

This document is the authoritative engineering reference for AI coding agents (Claude Code, Codex, Antigravity/Agy, Cursor, etc.) developing, debugging, or extending **VerticalShell**. Read this file before modifying QML, services, or scripts.

---

## 1. Project Identity & Design Constraints

**VerticalShell** is a standalone [Quickshell](https://quickshell.outfoxxed.me/) desktop shell for **Hyprland** (Arch Linux / Wayland), designed to look sharp with hardware OpenGL shaders out of the box while remaining light enough for older integrated-GPU laptops with the low-power preset.

### Platform & Defaults
- **OS / Shell:** Arch Linux (Wayland), any interactive shell (Bash, Zsh, Fish). Helper scripts use `#!/usr/bin/env bash` so they work everywhere.
- **Renderer defaults:** `performance.softwareRenderer: false` and `performance.lowPower: false` (hardware OpenGL shaders, Tide visualizer, and drop shadows enabled out of the box). For low-RAM or older integrated-GPU machines, set both to `true` (`QT_QUICK_BACKEND=software`, ~60 MiB PSS / 0 MiB GPU). See [`docs/HARDWARE-TUNING.md`](docs/HARDWARE-TUNING.md).
- **Display range:** `768p–4K` (compact defaults fit `1360×768` and `1080p` without overflow and scale cleanly to `1440p` and `4K`).
- **Optional Portrait Dashboard (`day/Board.qml`):** Kept in the repo and **disabled by default** (`modules.board: false`). Enable with one config flag when a portrait monitor is attached.

### Key Architectural Constraints
1. **Minimize always-mapped full-screen Wayland surfaces.** Even on discrete GPUs, hidden full-screen `PanelWindow`s (`visible: true` with `opacity: 0`) waste compositor buffers and shared RAM on integrated GPUs. Always unmap (`visible: false`) and lazy-load when closed or idle.
2. **Minimum supported height is `768 px`.** Pockets, menus, and notch popups must clamp to screen height and scroll cleanly via `Flickable` rather than overflowing off-screen.
3. **Zero idle CPU bloat:** No `cava` subprocesses, no 60 FPS shaders, and no tight polling loops when `Config.performance.lowPower` is `true` or when `BarState.perfMode` (fullscreen app on a landscape monitor) is active.
4. **Core shell vs. optional integrations:** Core desktop shell modules default to `true`; optional/personal integrations (`board`, `gate`, `water`, `eyes`, `lab`, `lifeStats`, `claudeUsage`, `agyUsage`, `music`) default to `false` and must spawn **zero** processes when disabled. The workspace fold (`hypr/duo/`) has no `modules` flag: it is off until built and loaded.

---

## 2. Repository Map

```text
VerticalShell/
├── shell.qml                   # ShellRoot entry point; LazyLoader gates every optional module
├── Config.qml                  # Singleton: live-reloading ~/.config/verticalshell/config.json
├── Theme.qml                   # Singleton: geometry, palette, typography, M3 curves, springs
├── BarState.qml                # Singleton: perfMode, pinned, holds, caffeine, IPC `verticalshell`
├── DesktopState.qml            # Singleton: desktop menu state, persisted widget toggles, IPC `desktop`
├── Pocket.qml                  # Reusable spring-animated corner pocket (lazy-unmapped + Flickable)
├── Spring.qml                  # Damped harmonic oscillator (interruptible open/close motion)
├── Anim.qml                    # Standard Material 3 animation helper
├── MaterialSymbol.qml          # Material Symbols Rounded icon wrapper (loads fonts/VerticalShellSymbols.ttf)
├── fonts/VerticalShellSymbols.ttf  # ~560 KiB bundled subsetted Material Symbols font (rebuilt via scripts/build-icon-font.py)
├── Press.qml / MorphText.qml / Defocus.qml  # Press feedback, rolling labels, focus-in (Defocus is a no-op in software mode)
├── RoundImage.qml              # Rounded picture that also works without shaders (use it instead of ClippingRectangle)
├── StyledRectangularShadow.qml # Soft drop-shadow helper for floating cards
├── config.example.json         # Documented starter config (copied to ~/.config/verticalshell/config.json)
├── AGENTS.md                   # This handbook
├── CLAUDE.md                   # Claude Code quick-pointer card
├── DESIGN.md                   # Design system, visual tokens, motion physics
├── README.md                   # User quickstart (Arch Linux)
├── CONTRIBUTING.md             # Contributor guide (if present in repo root)
├── LICENSE                     # MIT License
├── .github/workflows/ci.yml    # Automated CI checks
├── docs/
│   ├── ARCHITECTURE.md         # Layer-shell stack, Frame, Pocket, Bar/Notch hosts, IPC table
│   ├── CUSTOMIZATION.md        # Full config.json reference, multi-monitor, shells, Hyprland binds
│   ├── UPGRADING.md            # Pulling upstream updates, conflict spots, font rebuild, rollback
│   └── HARDWARE-TUNING.md      # Low-spec integrated GPU & low-RAM tuning & profiling
├── bar/                        # Dynamic-island top notch + 4-strip screen frame
│   ├── Bar.qml                 # Top-layer notch PanelWindow per landscape monitor + IPC `bar`
│   ├── Frame.qml               # 4-strip edge frame + concave fillets + corner hover sensors
│   ├── FrameCorner.qml         # Concave corner fillet Shape
│   ├── NotchShape.qml          # Dynamic-island organic ear/pill silhouette
│   ├── NotchContent.qml        # Open notch interior (Workspaces, clock, status chips, Visualizer)
│   ├── NotchEvents.qml         # Live-activity & transient swell event router
│   ├── NotchActivity.qml       # Recording/mic/OSD/agent/notebook swell pill UI
│   ├── NotchPillHost.qml       # Host container for swell pills
│   ├── NotchTodoHost.qml       # Host container for quick-add todo card & confirmation pill
│   ├── NotchBookHost.qml       # Host container for floating Notebook emergence from notch
│   ├── NotchChronoHost.qml     # Host container for notch timer/chrono card
│   ├── NotchLauncherHost.qml   # Host container for notch launcher
│   ├── NotchShelf.qml / NotchShelfHost.qml  # Song shelf in the notch (modules.music)
│   ├── NotchRim.qml / NotchRimSoft.qml      # Light on the notch edge: GPU shader / software gradients
│   ├── notch.js                # Pill order, light and color rules (pure JS, tested)
│   ├── NotchTriggers.qml       # Super-hold, workspace-change peek, fullscreen suppression
│   ├── NotchChip.qml / NotchKeycap.qml / NotchStatus.qml / NotchTodo.qml / NotchTodoPill.qml
│   ├── Workspaces.qml          # Hyprland workspace indicator strip
│   ├── Visualizer.qml          # Notch audio visualizer (cava gated by lowPower & perfMode)
│   └── DayProgress.qml / Chip.qml / ChipText.qml / AgyLogo.qml / ClaudeLogo.qml
├── dash/                       # Corner pockets (RightPocket = quick settings; LeftPocket = todos & optional tiles)
│   ├── RightPocket.qml         # Bottom-right pocket (ControlsPage + InboxPage) + IPC `right`
│   ├── LeftPocket.qml          # Bottom-left pocket (gated by Config.leftPocketActive) + IPC `left`
│   ├── ControlsPage.qml        # Audio, Brightness, Wi-Fi, Night Light, Awake, Capture, Media
│   ├── InboxPage.qml           # Notification history inside RightPocket
│   ├── MediaCard.qml / PillSlider.qml / ToggleTile.qml / WheelScroll.qml
│   ├── left/                   # Tile, TileLabel, HabitsTile, SleepTile, TodosTile, UsageTile, ClaudeTile, AgyTile
│   └── right/                  # Expander, ListRow, Switch, SwapSymbol, Touch, MusicBrowser
├── desktop/                    # Bottom-layer desktop widgets & Overlay right-click menu
│   ├── Desktop.qml             # Landscape-only Bottom-layer click catcher + widgets (unmapped when occupied)
│   ├── DesktopMenu.qml         # Overlay right-click menu (wallpapers, quick actions, widget toggles)
│   └── DesktopVisualizer.qml   # Bottom-edge 300px Tide shader strip (separate surface, gated)
├── wsdial/                     # Alt+Tab workspace dial (`WsDial.qml`)
├── light/                      # The light on the edge of every popup (`EdgeLight.qml`, `CardLight.qml`, `Glow.qml`)
├── notif/                      # Wayland NotificationServer toast stack (`NotifPocket`, `NotifList`, `NotifCard`)
├── capture/                    # Region screenshot & screen recording (`CaptureOverlay`, `CaptureCard`, `CapturePill`, `CaptureReadout`, shaders/)
├── notebook/                   # Floating daily ink/text notebook (`Book`, `Board`, `Page`, `PageCanvas`, `PageStack`, `Paper`, `Leaf`, `Ribbon`, `TitlePage`, `ToolPill`, `ink.js`, shaders/)
├── day/                        # Optional routine/wake-gate engine (`Board.qml`, `Gate.qml`, `Dawn*.qml`, shaders/) — OFF by default
├── water/                      # Optional hydration reminder overlay (`WaterFlood.qml`) — OFF by default
├── eyes/                       # Optional 20-20-20 eye-break overlay (`EyeBreak.qml`) — OFF by default
├── services/                   # QML singletons (see Section 3)
├── sfx/                        # Pre-generated quiet WAV UI sounds + `gen_sfx.py`
├── hypr/duo/                   # Optional Hyprland plugin (C++): workspace change folds the screen. Not QML. OFF unless built and loaded
│   ├── main.cpp                # Hyprland hooks, buffers, `hyprctl duo ...`
│   ├── book.hpp / shaders.hpp  # Page turns and their spring (no Hyprland types) / the look (GLSL)
│   └── install.sh / load.sh    # Build, install, uninstall / loader linked as `verticalshell-duo-load`
└── scripts/
    ├── install.sh              # Idempotent installer (symlinks + starter config + dep check)
    ├── verticalshell-start     # Starts/restarts `quickshell-verticalshell.service` via systemd-run
    ├── check-deps.sh           # Checks required/optional binaries, fonts, Hyprland, config.json
    ├── set-wallpaper           # Portable wallpaper setter (hyprpaper -> swaybg; mpvpaper for video)
    ├── palette.py              # Extracts wallpaper accent/surface palette (Pillow)
    ├── build-icon-font.py      # Rebuilds fonts/VerticalShellSymbols.ttf from QML icon references
    ├── cava-run.sh / cava.conf / cava-desktop.conf
    ├── capture/                # `rec.sh`, `shot.sh`, `freeze.sh`, `on-saved.sh`
    ├── day/                    # Python routine engine + `tests/` (unit tests)
    ├── music/                  # Optional player: musicd.py, verticalshell-music.service, tests/ (mock server)
    └── life/ / claude/ / agy/  # Standalone todos + optional integration helper scripts
```

---

## 3. Singleton Dependency Graph

All singletons live in the root (`qs`) or `services/` (`qs.services`). Load order is lazy in QtQuick, so never assume a singleton is instantiated unless imported and referenced.

```text
Config (root)  <── read by almost every singleton and shell.qml LazyLoaders
 ├── Theme (root)           # Reads Config.theme.* -> geometry, colors, fonts, springs, reducedMotion, dayStart, dayEnd
 ├── BarState (root)        # Hyprland fullscreen -> perfMode; pinned, holds, caffeine; IPC `verticalshell`
 ├── DesktopState (root)    # Reads Config.performance.lowPower, UPower/ACAD -> onBattery; IPC `desktop`
 └── services/
      ├── Audio             # PipeWire default sink volume/mute, sink list, micInUse
      ├── Brightness        # Optional external monitor DDC/CI (gated by Config.performance.ddcutil)
      ├── Capture           # Screenshot/recording state + scripts/capture/* + IPC `capture`
      ├── Notifs            # Wayland NotificationServer + DND + history
      ├── Status            # Battery (UPower), recording probe (60s in lowPower), in-notch OSD
      ├── Sys               # Wi-Fi (nmcli), built-in backlight (brightnessctl), night light (hyprsunset) — polls only while `watching`
      ├── WallPalette       # Reads Config.wallpaper.path / ~/.cache/current-wallpaper -> palette.py
      ├── Sfx               # Plays sfx/*.wav via pw-play
      ├── Notebook          # Floating notebook open/day state + IPC `notebook`
      ├── NotebookStore     # Persists daily ink/text pages to ~/.local/state/verticalshell/
      ├── TodoDrop          # Quick-add todo card/pill state + IPC `todo`
      ├── Switches          # Tracks workspace switches for wsdial
      ├── Agents            # Optional waiting AI agent orbs
      ├── Lab               # Gated by Config.modules.lab && Config.homelab.healthUrl
      ├── LifeStats         # Gated by Config.modules.lifeStats
      ├── ClaudeUsage       # Gated by Config.modules.claudeUsage
      ├── AgyUsage          # Gated by Config.modules.agyUsage
      ├── DayConfig         # Optional day-plan local config reader
      ├── DayPlan           # Gated by Config.modules.board || Config.modules.gate
      ├── Music             # Gated by Config.modules.music && Config.music.url; socket to verticalshell-music.service + IPC `music`
      ├── MusicShelf        # Song shelf state, `Super+\` shortcuts + IPC `shelf`; does nothing while Music is off
      └── Water             # Gated by Config.modules.water
```

---

## 4. Non-Negotiable QML / Quickshell / Wayland Rules & Gotchas

1. **`pragma ComponentBehavior: Bound` at the top of every new or edited QML file.**
   Required for strict delegate/component scoping in Qt 6.8+ / Quickshell. Never access parent scope implicitly inside `Repeater`/`Variants` delegates without `required property`.
2. **Keep `//@ pragma Env QSG_RENDER_LOOP=basic` in `shell.qml`.**
   Single-threaded Qt Scene Graph render loop prevents Mesa integrated-GPU driver stalls, multi-thread GL context bloat, and Wayland layer-shell deadlocks. Do not remove or switch to `threaded`.
3. **Gate every optional module with `LazyLoader` in `shell.qml` AND gate its backing service.**
   `LazyLoader { active: Config.modules.foo; Foo {} }` prevents QML instantiation, but if another active component imports `qs.services` and touches `FooService`, `FooService` will still instantiate — so every optional service must also guard its `Timer`/`Process` with `Config.modules.<name>`.
4. **Keep idle `PanelWindow`s behind `LazyLoader` (never pre-allocate hidden surfaces).**
   All idle/transient `PanelWindow`s (`Pocket`, `Desktop`, `DesktopVisualizer`, `CaptureOverlay`, `EyeBreak`, `WaterFlood`, `Gate`, `KeySheet`) must be wrapped in `LazyLoader` (not merely `visible: false`) so closed/occupied overlays allocate zero Wayland shm/dmabuf buffers and zero scene-graph nodes.
   - **Dual renderer support (`performance.softwareRenderer`):** Default is `false` (`MESA_GLTHREAD=false`, hardware OpenGL shaders & Tide visualizer). When `true`, `scripts/verticalshell-start` launches with `QT_QUICK_BACKEND=software` (~60 MiB PSS / 0 MiB GPU / 10 threads). Every `ShaderEffect`, `RectangularShadow`, and `MultiEffect` must be gated on `Theme.software` or `GraphicsInfo.api !== GraphicsInfo.Software` (with clean `Rectangle`/plain-`Image` fallbacks) so software mode emits zero shader warnings. The same goes for `ClippingRectangle` (invisible in software mode; use `RoundImage`), `layer.effect`, and `Rotation` around the x or y axis.
   - **Subsetted icon font (`fonts/VerticalShellSymbols.ttf`, ~560 KiB):** Bundled in the repo. Whenever you add a new Material Symbol icon name anywhere in QML, run `python3 scripts/build-icon-font.py` (requires `ttf-material-symbols-variable-git` and `python-fonttools`) to regenerate it. On a merge conflict in this file, never merge the binary: finish the QML files, then rebuild it.
5. **Respect `768 px` minimum viewport height.**
   On `1360×768` displays, `Pocket.qml` computes `implicitHeight: (screen?.height ?? 1080) - Theme.barHeight - 24` and wraps pocket content in a `Flickable` (`clip: true`, `boundsBehavior: Flickable.StopAtBounds`). Any new pocket content must report accurate `implicitHeight` and never assume `1080 px` or `1440 px` vertical room.
6. **Isolate spawned long-lived processes with `systemd-run --user --collect --quiet --property=Restart=no -- ...`.**
   VerticalShell itself runs inside `quickshell-verticalshell.service`. If VerticalShell spawns terminals, apps, `hyprsunset`, `swaybg`/`mpvpaper`, or screen recorders (`rec.sh`) directly as child processes, restarting VerticalShell kills them. Always wrap long-lived spawns in `systemd-run --user` (with `nohup` fallback if `systemd-run` is absent).
7. **System audio for screen recording (`scripts/capture/rec.sh`).**
   For `wl-screenrec` and `wf-recorder`, resolve the default PipeWire sink's `.monitor` via `pactl get-default-sink` when `audio=1` so recordings capture desktop audio instead of the microphone.
8. **Never poll in idle.**
   - `Sys.qml` only polls while `Sys.watching` is bound to `RightPocket.open`.
   - `Status.qml` uses `60000 ms` polling when `Config.performance.lowPower` is `true`.
   - `bar/Visualizer.qml` gates `cava` off when `Config.performance.lowPower` or `BarState.perfMode` is `true`; `DesktopState.visualizer` defaults to `false` in `lowPower` (can still be toggled manually, and pauses in `perfMode`).
9. **No personal paths or hardcoded user hosts.**
   Use `Quickshell.shellDir`, `Quickshell.env("HOME")`, `Config.expandPath(...)`, and `~/.local/state/verticalshell/`, `~/.cache/verticalshell/`, or `~/.config/verticalshell/`.
10. **The workspace fold runs inside Hyprland.** A bug in `hypr/duo/` can take the whole session down. Never load a test build into the session you work in: use a nested Hyprland (the sandbox in `tests/notch/sandbox.sh` is a starting point) and look at it with `hyprctl duo scrub <0..1>`. There must be no line at the spine and no step where the curve (`FRAG_BEND`) meets a leaf, `bend 0` must stay the plain sharp fold, and allocate nothing while a page turns (buffers kept = pages + 1). `render()` skips what the front curve and the leaves cover; if you change the shape of either, compare stills with `coverL`/`coverR`/`CURVEL`/`CURVER` set to 0: they must be identical.
11. **The music player outlives the bar and outlives an update.**
    `scripts/music/musicd.py` runs as `verticalshell-music.service`. After ANY change to that file run `systemctl --user restart verticalshell-music.service`, or you will test new QML against an old player: the bar shows a change that nobody can hear. Check with `qs -c verticalshell ipc call music status`: `"stale":true` means the old one is still running.
12. **Never put a server address or login in the repo.** `music.url` is empty by default. The login lives in `music.loginFile` (mode 600) or comes from `music.loginCommand`. Do not log it, and do not put it in a URL or on a command line.

---

## 5. Step-by-Step Recipes for Agents

### Recipe A: Add a New Feature Module
1. **Config schema (`Config.qml` + `config.example.json`):**
   - Add `<myModule>: false` (or `true` if core desktop) to `_defaultModules` in `Config.qml`.
   - Document the key in `config.example.json`.
2. **Service (`services/MyModule.qml`):**
   - Start with `pragma Singleton` and `pragma ComponentBehavior: Bound`.
   - Gate all `Timer` / `Process` activity with `readonly property bool enabled: Config.modules.myModule`.
3. **UI (`mymodule/MyModule.qml`):**
   - Start with `pragma ComponentBehavior: Bound`.
   - Choose the right `WlrLayershell.layer` (`Bottom`, `Top`, or `Overlay`) and `WlrLayershell.namespace: "quickshell:verticalshell-mymodule"`.
   - Set `visible` to `false` whenever closed so zero compositor buffers are held idle.
4. **Wire into `shell.qml`:**
   - Add `import "mymodule"` and `LazyLoader { active: Config.modules.myModule; MyModule {} }`.
5. **Verify:** Toggle `"myModule": true/false` in `~/.config/verticalshell/config.json` (live-reloaded) and inspect `hyprctl layers`.

### Recipe B: Add a New Pocket Tile or Right-Pocket Control
- **Right Pocket control (`dash/ControlsPage.qml`):**
  - Reuse `dash/ToggleTile.qml`, `dash/PillSlider.qml`, or `dash/right/Expander.qml` + `ListRow.qml` + `Switch.qml`.
  - Keep vertical height compact so the page fits cleanly on `768 px`-tall displays (or scrolls smoothly inside `Pocket.qml`'s `Flickable`).
  - If your control needs live telemetry, bind its polling to `Sys.watching` (which is true only while `RightPocket` is open).
- **Left Pocket tile (`dash/left/`):**
  - Inherit from `dash/left/Tile.qml` and use `dash/left/TileLabel.qml`.
  - Mount it inside `dash/LeftPocket.qml` gated by its `Config.modules.<flag>`, and add that flag to `Config.leftPocketActive` in `Config.qml` so `LeftPocket` stays completely uninstantiated when all its tiles are off.

### Recipe C: Add a New Notch Live-Activity Pill or IPC Command
- **Notch live-activity pill:**
  1. Emit or expose state from a singleton in `services/` (e.g., `Status.qml` or a new service).
  2. Connect to it in `bar/NotchEvents.qml` to trigger `swell` (the temporary pill expansion when the notch is tucked).
  3. Render the pill content in `bar/NotchActivity.qml` (mounted inside `bar/NotchPillHost.qml`).
  4. For a short state change, call `pushState({ id, icon, text, tint })` in `bar/NotchEvents.qml` instead, and add its place in the order and its light in `bar/notch.js`.
  5. Respect `fullscreenActive` and `BarState.perfMode` so pills do not interrupt fullscreen video/games.
- **IPC command:**
  1. Add a typed `function myAction(...): void` (or `: string`) inside an existing `IpcHandler` (e.g., `target: "bar"` in `bar/Bar.qml`, `target: "verticalshell"` in `BarState.qml`) or create a new `IpcHandler { target: "..." }`.
  2. Call it from shell/Hyprland via `qs -c verticalshell ipc call <target> <function> [args...]`.
  3. Document it in `docs/ARCHITECTURE.md` (IPC Reference table) and `README.md` if user-facing.

### Recipe D: Enable & Customize the Optional Portrait `Board`
1. In `~/.config/verticalshell/config.json`:
   ```json
   {
     "modules": { "board": true },
     "monitors": { "board": "" }
   }
   ```
2. By default (`monitors.board: ""`), `day/Board.qml` automatically binds to any screen with `height > width` (portrait orientation). To pin it to a specific output name (e.g. `"DP-1"`), set `monitors.board`.
3. `Board.qml` runs on `WlrLayer.Bottom`, takes zero keyboard focus except while typing a snooze reason, and polls every 30 s only while its workspace has no windows covering it.

---

## 6. Verification & Debug Commands

Run these after every non-trivial change:

```bash
# 1. Syntax-check every shell script in the repo
for s in scripts/*.sh scripts/set-wallpaper scripts/verticalshell-start scripts/capture/*.sh scripts/day/*.sh tests/notch/*.sh; do
    bash -n "$s" && echo "OK: $s"
done

# 2. Check runtime dependencies & config status
./scripts/check-deps.sh

# 3. Run the Python day-engine unit test suite (isolated HOME)
HOME=/tmp/verticalshell-test-empty PYTHONDONTWRITEBYTECODE=1 \
    PYTHONPATH=scripts/day python3 -m unittest discover -s scripts/day/tests

# 3b. Try the shell in a hidden, throwaway Hyprland before restarting the real one
tests/notch/smoke.sh                      # opens every surface once; must end with "smoke: clean"
env RENDER=software tests/notch/smoke.sh  # the same with the software renderer
python3 tests/notch/run.py                # notch behavior end to end (a few minutes)
python3 tests/light/run.py                # light on the popups, pixel checks (about two minutes, needs a GPU)
tests/notch/music_check.sh                # music surfaces with real key presses, mock server, no sound
python3 scripts/music/tests/test_musicd.py # the player alone

# 4. Restart & inspect live service logs (when running VerticalShell on Hyprland)
~/.local/bin/verticalshell-start
journalctl --user -u quickshell-verticalshell.service -n 50 --no-pager

# 5. Inspect live Wayland layer-shell surfaces & internal state
hyprctl layers | grep -E "verticalshell|namespace|w:|h:"
qs -c verticalshell ipc call verticalshell state
qs -c verticalshell ipc call bar status
qs -c verticalshell ipc call right status

# 6. Profile memory (PSS), threads, and open FDs
PID=$(pgrep -f "qs -c verticalshell" | head -n1)
grep -E "VmRSS|RssAnon|RssFile|RssShmem|Threads" /proc/"$PID"/status
awk '/^Pss:/{s+=$2} END{printf "PSS: %.1f MB\n", s/1024}' /proc/"$PID"/smaps
ls /proc/"$PID"/fd | wc -l
```
