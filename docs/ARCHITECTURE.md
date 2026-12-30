# VerticalShell Architecture

This document explains how VerticalShell composes Wayland layer-shell surfaces, manages animations and memory, live-reloads configuration, and exposes IPC endpoints.

---

## 1. Wayland Layer-Shell Stack

VerticalShell uses `Quickshell.Wayland` (`WlrLayershell`) to place each component on the exact layer it needs, minimizing surface area and avoiding full-screen permanent buffers.

```text
┌──────────────────────────────────────────────────────────────────────┐
│ WlrLayer.Overlay                                                     │
│  • desktop/DesktopMenu.qml    (right-click menu, unmapped when shut) │
│  • capture/CaptureOverlay.qml (region shot/rec, unmapped when idle)  │
│  • day/Gate.qml               (optional wake/routine gate, OFF def.) │
│  • water/WaterFlood.qml       (optional hydration overlay, OFF def.) │
│  • eyes/EyeBreak.qml          (optional eye-break overlay, OFF def.) │
├──────────────────────────────────────────────────────────────────────┤
│ WlrLayer.Top                                                         │
│  • bar/Frame.qml              (4 thin strips/screen + corner fillets)│
│  • bar/Bar.qml                (dynamic-island notch)                 │
│  • bar/NotchBookHost.qml      (dedicated lazy notebook PanelWindow)  │
│  • Pocket.qml instances       (RightPocket, NotifPocket, LeftPocket) │
│    └─ unmapped (visible: false) whenever closed!                     │
├──────────────────────────────────────────────────────────────────────┤
│ (Normal Hyprland Application Windows)                                │
├──────────────────────────────────────────────────────────────────────┤
│ WlrLayer.Bottom                                                      │
│  • desktop/Desktop.qml        (landscape click-catcher + widgets;    │
│                                unmapped when workspace occupied      │
│                                unless performance.desktopWhenOccupied│
│                                is true)                              │
│  • desktop/DesktopVisualizer  (separate 300px bottom-edge strip)     │
│  • day/Board.qml              (optional portrait dashboard, OFF def.)│
├──────────────────────────────────────────────────────────────────────┤
│ WlrLayer.Background                                                  │
│  • External wallpaper daemon  (hyprpaper / swaybg / mpvpaper)        │
└──────────────────────────────────────────────────────────────────────┘
```

### Namespace Convention
Every `PanelWindow` sets `WlrLayershell.namespace` with the prefix `quickshell:verticalshell-*` (for example `quickshell:verticalshell-frame`, `quickshell:verticalshell-desktop`, `quickshell:verticalshell-right`, `quickshell:verticalshell-board`). This allows targeted Hyprland `hl.layer_rule` configuration and quick inspection via `hyprctl layers`.

---

## 2. Four-Strip Frame & Corner Hover Architecture (`bar/Frame.qml`)

Rather than allocating a full-screen hollow overlay around each monitor (which wastes GPU memory and risks intercepting input), `bar/Frame.qml` creates **4 thin `PanelWindow` strips per monitor**:
- **Top & Bottom strips:** Reserve `exclusiveZone: Theme.frame` (default `8 px`), extend inward by `Theme.frameRadius` (`14 px`) to render concave corner fillets (`FrameCorner.qml`), and host lightweight corner hover sensors.
- **Left & Right strips:** Thin `Theme.frame`-wide bars along the vertical edges.
- **Corner hover routing:** When the pointer enters a landscape monitor's bottom-right (`"br"`), bottom-left (`"bl"`), or top-right (`"tr"`) corner (and `!fullscreenActive`), `Frame.qml` emits `BarState.cornerHover(screenName, corner)`.
- **Why this matters:** Only 4 small strips per monitor are permanently mapped, instead of 8+ corner windows or a full-screen transparent overlay.

---

## 3. Pocket Architecture (`Pocket.qml`)

`RightPocket.qml` (`"br"`), `NotifPocket.qml` (`"tr"`), and `LeftPocket.qml` (`"bl"`) all wrap the shared `Pocket.qml` primitive:

1. **Lazy-unmap (`visible: win.open || win.outH > 0.5`):**
   When a pocket is closed and its retract spring has settled, its Wayland `PanelWindow` is completely **unmapped** (`visible: false`). Corner hover detection is handled by `Frame.qml` (`BarState.cornerHover`), so closed pockets hold **zero** compositor buffers.
2. **Interruptible Spring Motion (`Spring.qml`):**
   - `openness` spring: swells out along a single axis (height) with expressive spatial overshoot (`omega: 16.5`, `damping: 0.78`), then retracts straight into the frame edge (`damping: 1`, no bounce). Reversing mid-flight preserves velocity.
   - `size` spring: smoothly resizes when inner content changes while open, frozen during close so closing never double-shrinks.
3. **768px-Safe Clamping & `Flickable` Scrolling:**
   - `implicitHeight` clamps to `(screen?.height ?? 1080) - Theme.barHeight - 24`.
   - `effContentWidth` clamps to available screen width.
   - Inner content is wrapped in a `Flickable` (`clip: true`, `boundsBehavior: Flickable.StopAtBounds`), ensuring pockets remain completely usable on `1360×768` displays as well as `1080p–4K`.
4. **Hold-to-Peek + Tap-to-Pin:**
   Wired via `keyPressed()` / `keyReleased()`: tapping `< 250 ms` toggles pin; holding `>= 250 ms` peeks until release. Pinned pockets use `HyprlandFocusGrab` so clicking outside or pressing `Esc` closes cleanly.

---

## 4. Dynamic-Island Top Notch (`bar/Bar.qml` & `Notch*.qml` Modules)

`bar/Bar.qml` creates one `WlrLayer.Top` `PanelWindow` per landscape monitor (`Quickshell.screens.filter(s => s.width >= s.height)`) and coordinates mutually exclusive modes (`tucked`, `swell`, `open`, `todo`, `todoPill`, `chrono`, `shelf`, `book`, `launcher`) driven by damped springs (`wSpring`, `hSpring`, and per-mode gate springs).

### Modular Breakdown
| File | Responsibility |
|---|---|
| `bar/Bar.qml` | Top-level notch `PanelWindow`, mode state machine, spring geometry, `IpcHandler` (`target: "bar"`). |
| `bar/NotchShape.qml` | Draws the pitch-black organic island silhouette with concave ears (`Theme.earRadius`) seamlessly fused to the top frame. |
| `bar/NotchContent.qml` | Interior of the `open` notch: `Workspaces`, clock/date, `Visualizer` (left), `NotchStatus` chips (right). |
| `bar/NotchTriggers.qml` | Input triggers: edge hover, Super-key hold reveal, workspace-switch peek, fullscreen suppression (`fullscreenActive`). |
| `bar/NotchEvents.qml` | Subscribes to `Agents`, `Status`, `Brightness`, `NotebookStore`, `Notebook`, and `Music` to drive transient `swell` live-activity pills. Which pill wins is decided in `bar/notch.js`. |
| `bar/NotchActivity.qml` | Renders live-activity pill UI (recording timer/controls, mic-in-use dot, volume/brightness OSD bar, waiting agent alert). |
| `bar/NotchPillHost.qml` | Hosts `NotchActivity` inside the notch geometry during `swell` mode. |
| `bar/NotchTodoHost.qml` | Hosts `NotchTodo` (quick-add todo input card) and `NotchTodoPill` (confirmation pill) on the main screen. |
| `bar/NotchChronoHost.qml` | Hosts `NotchChrono` (focus timer/chrono card). |
| `bar/NotchLauncherHost.qml` | Hosts the notch app/song launcher. |
| `bar/NotchBookHost.qml` | Dedicated lazy host for `notebook/Book.qml`, allowing the daily ink/text notebook to emerge organically from the notch mouth (`book` mode). |
| `bar/NotchShelfHost.qml` | Hosts `NotchShelf` (the song shelf, `shelf` mode). Only built while the shelf is up and `modules.music` is on. |
| `bar/NotchRim.qml` / `bar/NotchRimSoft.qml` | The light on the notch edge: one shader on the GPU path (default), plain gradient strokes under the software renderer. |
| `bar/notch.js` | Pure rules without QML: pill order, light per state, the most vivid color of a cover. Tested by `tests/notch/tst_notch.qml`. |

### Music (`modules.music`, off by default)

```text
your server  <-- HTTPS -->  scripts/music/musicd.py  --  mpv (headless, only while a song is loaded)
                            verticalshell-music.service         |
                                 |                       PipeWire
                 unix socket, one JSON object per line
                 $XDG_RUNTIME_DIR/verticalshell-music.sock      MPRIS (any media key or widget)
                                 |
                            services/Music.qml
              +------------------+------------------+---------------------+
        services/Launcher   dash/MediaCard     bar/NotchEvents     services/MusicShelf
```
- The player is a separate user service so that music survives a bar restart. **It also survives an update:** after a change to `musicd.py`, restart `verticalshell-music.service`. The player reports the checksum of the code it runs, and `Music.stale` is true when that differs from the file on disk.
- `Music.qml` only opens the socket while `Music.enabled`. Without an answer it retries with exponential backoff (4 s up to 60 s). Opening the shelf tries again at once.
- `musicd.py` watches `config.json`. It exits when the module goes off and restarts when the server or login changes. The login is only sent in request bodies, so it never appears in a URL, log, or process list.

---

## 5. Configuration Live-Reload Lifecycle (`Config.qml`)

`Config.qml` is a root `Singleton` backed by Quickshell's `FileView` watching `$VERTICALSHELL_CONFIG` or `~/.config/verticalshell/config.json`:
1. On startup (`blockLoading: true`), it parses JSON if present; missing files silently use built-in portable defaults (`_defaultModules`, `_defaultPerformance`, `_defaultTheme`, etc.).
2. Unknown keys or invalid booleans log a `[Config]` warning to `journalctl` and fall back safely without crashing the shell.
3. On file modification (`watchChanges: true`), `Config.qml` reloads and re-merges all property maps reactively:
   - `shell.qml` `LazyLoader`s dynamically load or destroy modules on the fly.
   - `Theme.qml` bindings update geometry, accent color, fonts, `reducedMotion`, `dayStart`, and `dayEnd` immediately.
   - `performance.*` flags (`lowPower`, `desktopWhenOccupied`, `ddcutil`) take effect immediately. (`softwareRenderer` requires restarting `verticalshell-start`.)

---

## 6. Complete IPC Target Reference

Invoke any command via `qs -c verticalshell ipc call <target> <method> [args...]`:

| Target | Source File | Methods |
|---|---|---|
| `verticalshell` | `BarState.qml` | `state()` — JSON dump of `perfMode`, `mainScreens`, `screens`, `monitors`, `onBattery`, `visualizer` |
| `bar` | `bar/Bar.qml` | `togglePin()`, `pin()`, `unpin()`, `peek()`, `osd(bool)`, `dnd()`, `status()` |
| `notch` | `bar/Bar.qml` | `demo(name)`, `state()` — show a pill for testing, dump mode and geometry as JSON |
| `right` | `dash/RightPocket.qml` | `toggle()`, `close()`, `status()` |
| `left` | `dash/LeftPocket.qml` | `toggle()`, `close()`, `status()` (when `Config.leftPocketActive`) |
| `inbox` | `notif/NotifPocket.qml` | `toggle()`, `close()` |
| `desktop` | `DesktopState.qml` | `menu()`, `toggle(name)`, `demo()`, `fake()`, `fakeSet(k, v)`, `isFake()` |
| `wsdial` | `wsdial/WsDial.qml` | `toggle()`, `show()`, `hide()` (when `modules.wsdial`) |
| `capture` | `services/Capture.qml` | `shot()`, `record()`, `screen()`, `cancel()`, `pause()`, `stop()`, `saved(path, type)` |
| `notebook` | `services/Notebook.qml` | `toggle()`, `open()`, `close()`, `goToday()`, `next()`, `prev()`, `state()` |
| `todo` | `services/TodoDrop.qml` | `show()`, `hide()`, `toggle()`, `prefill(text)` |
| `music` | `services/Music.qml` | `toggle()`, `next()`, `prev()`, `shuffle()`, `lyrics()`, `volume(up, down or 0-100)`, `status()` (when `modules.music`) |
| `shelf` | `services/MusicShelf.qml` | `toggle()`, `close()`, `next()`, `prev()`, `play()`, `status()` (when `modules.music`) |
| `brightness` | `services/Brightness.qml` | `up()`, `down()`, `rescan()`, `status()` |
| `water` | `water/WaterFlood.qml` | `show()`, `remind()`, `hide()`, `toggle()`, `set(n)` (when `modules.water`) |
| `eyes` | `eyes/EyeBreak.qml` | `show()`, `hide()`, `toggle()` (when `modules.eyes`) |
| `captureDev` | `capture/CaptureOverlay.qml` | `region(screen, x, y, w, h)` (dev/test harness) |
| `dawnDev` | `day/Gate.qml` | `press()`, `state()` (only when `DAY_FAKE_NOW` is set) |
