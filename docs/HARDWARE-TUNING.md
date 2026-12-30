# Low-RAM & Integrated GPU Tuning Guide

VerticalShell defaults to hardware OpenGL with shaders, the Tide desktop visualizer, and drop shadows enabled (`performance.softwareRenderer: false`, `performance.lowPower: false`). That is the right baseline for most desktops and laptops.

On low-RAM machines or older integrated-GPU laptops, turn on the opt-in low-spec preset by setting both `performance.softwareRenderer` and `performance.lowPower` to `true`. The measurements in this guide are example measurements on Skylake-class integrated graphics (a 2C/4T laptop CPU, shared-RAM integrated GPU, and about 8 GB RAM); use them as a reference point and profile your own machine.

---

## 1. Low-Spec Preset (`config.json`)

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

### What Each Flag Does
1. **`performance.softwareRenderer: true` (opt-in low-spec preset; default is `false`)**
   - Read by `scripts/verticalshell-start` on launch:
     - **`false` (default):** runs hardware OpenGL with `MESA_GLTHREAD=false`, enabling GLSL shaders (Tide desktop visualizer, book cloth/paper/curl, drop shadows, blurred media art wash). Example measurement on Skylake-class integrated graphics: **~112.2 MiB PSS / ~205 MiB RSS / ~7 MiB VRAM / 10 threads**.
     - **`true`:** sets `QT_QUICK_BACKEND=software` for ultra-light **0-GPU mode**. Example measurement on the same class of machine: **~59.5 MiB PSS / ~102 MiB RSS / 0 MiB GPU / 10 threads / 49 FDs**. All `ShaderEffect`, `RectangularShadow`, and `MultiEffect` items cleanly fall back via `GraphicsInfo.api === GraphicsInfo.Software` with zero warnings (for example, 4-rect capture dimming, curtain eye break, crisp plain images).
   - Changing `softwareRenderer` requires restarting VerticalShell (`verticalshell-start`).
2. **`performance.lowPower: true` (opt-in low-spec preset; default is `false`)**
   - **Disables `cava` in `bar/Visualizer.qml`:** Clicking or scrolling the visualizer chip still controls MPRIS playback and volume, but `cava` never spawns in the notch (renders a calm flat line instead).
   - **Defaults desktop visualizer (`DesktopState.visualizer`) to `false`:** Prevents the bottom-edge Tide GLSL shader and `cava` from running unless you explicitly toggle it on.
   - **Relaxes `services/Status.qml` polling to `60000 ms`** (instead of `15000 ms`).
3. **`performance.desktopWhenOccupied: false`**
   - `desktop/Desktop.qml` is a full-screen `WlrLayer.Bottom` surface per landscape monitor.
   - On shared-RAM integrated graphics, a mapped transparent surface at typical desktop resolutions consumes **~16-25 MB of shared system RAM** in compositor/Qt buffers.
   - When `desktopWhenOccupied` is `false`, `Desktop.qml` sets `visible: false` (completely unmapping the Wayland surface) the instant any window opens on that monitor's workspace, and remaps immediately when you switch to an empty workspace.
4. **`performance.ddcutil: false`**
   - Prevents `services/Brightness.qml` from probing I2C buses with `ddcutil detect` on startup.
   - Many TVs and older displays either ignore DDC/CI or stall I2C queries for several seconds. Keep `ddcutil: false` unless you have a DDC/CI-capable desktop monitor; laptop backlight control via `brightnessctl` still works independently.

---

## 2. Scene Graph & Rendering (`QSG_RENDER_LOOP=basic`)

`shell.qml` sets:
```qml
//@ pragma UseQApplication
//@ pragma Env QSG_RENDER_LOOP=basic
//@ pragma Env QS_NO_RELOAD_POPUP=1
//@ pragma Env QT_QUICK_CONTROLS_STYLE=Basic
```

- **`QSG_RENDER_LOOP=basic`** keeps Qt Quick's scene graph on a single thread. On Mesa integrated-GPU drivers, this avoids multi-context GL synchronization overhead, reduces thread count and RSS, and eliminates Wayland layer-shell resize deadlocks.
- **`BarState.perfMode`:** Whenever any landscape monitor has a fullscreen window (video, browser fullscreen, game), `BarState.perfMode` automatically turns `true`, stopping visualizers, pausing background probes, and keeping pockets/notch out of the way.
- **Lazy-loaded idle `PanelWindow`s:** `Pocket`, `Desktop`, `DesktopVisualizer`, `CaptureOverlay`, `EyeBreak`, `WaterFlood`, `Gate`, and `KeySheet` wrap their `PanelWindow`s in `LazyLoader` so closed/idle surfaces allocate **zero** Wayland buffers and zero scene-graph nodes.
- **Subsetted icon font (`fonts/VerticalShellSymbols.ttf`):** VerticalShell ships an approximately `560 KiB` subset of Material Symbols Rounded instead of loading the full `~14.1 MiB` system variable font. Regenerate it with `python3 scripts/build-icon-font.py` whenever you add a new icon glyph.

---

## 3. Hardware-Accelerated Screen Recording (Intel VAAPI)

`scripts/capture/rec.sh` automatically selects the lightest installed recorder in priority order:

1. **`wl-screenrec` (recommended on Intel integrated graphics):**
   - Uses Intel VAAPI hardware H.264 encoding directly on the iGPU with minimal CPU load, which matters most on low-power dual-core CPUs.
   - Ensure `intel-media-driver` or `libva-intel-driver` is installed (`intel-media-driver` is generally the better choice on Skylake-class and newer graphics; verify with `vainfo`).
   - When recording with audio (`audio=1`), `rec.sh` resolves your default PipeWire sink's `.monitor` via `pactl get-default-sink` so it captures **system audio**, not the microphone.
2. **`wf-recorder`** (fallback Wayland recorder; also resolves `.monitor` via `pactl`).
3. **`gpu-screen-recorder`** (fallback).

Verify Intel VAAPI on Arch Linux:
```bash
vainfo | grep -E "Driver version|H264"
```

---

## 4. Wallpapers: Static (`hyprpaper` / `swaybg`) vs. Video (`mpvpaper`)

- **`scripts/set-wallpaper`** automatically prefers **`hyprpaper`** if it is already running, otherwise falls back to **`swaybg`** (or starts `hyprpaper` if `swaybg` is absent). Both use negligible idle CPU and RAM for static images.
- Video wallpapers (`.mp4`, `.webm`, `.gif`) use `mpvpaper` with `hwdec=auto scale=bilinear interpolation=no` to stay light, but on a 2C/4T machine with 8 GB RAM, **static wallpapers are strongly recommended** for daily battery life and thermal headroom.

---

## 5. Profiling Memory (PSS), Threads, FDs, and CPU

Use these commands to verify VerticalShell stays lean after making changes:

```bash
# Find VerticalShell PID
PID=$(pgrep -f "qs -c verticalshell" | head -n1)

# 1. RSS & thread count
grep -E "Name|VmRSS|RssAnon|RssFile|RssShmem|Threads" /proc/"$PID"/status

# 2. Proportional Set Size (true memory footprint including shared libs)
awk '/^Pss:/{s+=$2} END{printf "PSS: %.1f MB\n", s/1024}' /proc/"$PID"/smaps

# 3. Open file descriptors (watch for FD leaks across pocket open/close cycles)
ls /proc/"$PID"/fd | wc -l

# 4. Active Wayland layer-shell surfaces (verify closed pockets & occupied desktops are unmapped)
hyprctl layers | grep -E "Monitor|namespace|w:|h:"

# 5. Live CPU % (should sit near 0.0%-0.5% when idle)
ps -p "$PID" -o pid,pcpu,pmem,nlwp,etime,cmd
```

### Example Baselines (Core Modules Only, Idle, Skylake-Class Integrated Graphics)
- **Hardware GL (`softwareRenderer: false`, default, `MESA_GLTHREAD=false`):** **~112 MiB PSS / ~205 MiB RSS / ~7 MiB VRAM / 10 threads**
- **Software renderer (`softwareRenderer: true`, low-spec preset):** **~60 MiB PSS / ~102 MiB RSS / 0 MiB GPU / 10 threads / ~49 FDs**
- **Idle CPU:** `< 1%` (0.0%-0.5% typical)
- **Mapped surfaces per monitor when idle and workspace occupied:** 4 thin `Frame` strips plus 1 tucked `Bar` strip (`Pocket` and `Desktop` unmapped via `LazyLoader`)
- **Music (`modules.music`, off by default):** the player service adds about 24 MiB PSS, and `mpv` about 33 MiB while a song is loaded. Both idle at 0.0% CPU. The bar uses a little CPU while a song with synced lyrics plays; the lyrics button in the media card turns those off. (Measured on a faster development laptop, not the Skylake-class reference.)
- **Child processes when idle:** `0` (`cava`, `ddcutil`, `hyprsunset`, and optional module scripts only spawn when explicitly active)

---

## 6. Workspace fold (`hypr/duo/`, optional, off by default)

The fold is a Hyprland plugin and runs inside the compositor, so `softwareRenderer` does not affect it.

**Memory.** It keeps `pages + 1` screen sized buffers with mipmaps per monitor (arithmetic: width x height x 4 bytes x 4/3):

| Setting | 1360x768 | 1920x1080 | Both |
|---|---|---|---|
| `pages 2` (default) | 17 MB | 33 MB | 50 MB |
| `pages 1` (`verticalshell-duo-load --pages 1`) | 11 MB | 22 MB | 33 MB |

`hyprctl duo off` and `animations:enabled = false` free them.

**GPU time per frame for the fold alone**, measured with its own shaders in a standalone EGL program on an Intel UHD (Tiger Lake GT1, Mesa 26.2), worst position of the turn, median of three runs. The Skylake-class column is an estimate at two to three times that, not a measurement:

| Screen | Turns in the air | Bent (default), measured | Sharp (`--bend 0`), measured | Bent, Skylake-class estimate | Sharp, Skylake-class estimate |
|---|---|---|---|---|---|
| 1360x768 | one | 1.1 ms | 1.0 ms | 2 to 3 ms | 2 to 3 ms |
| 1360x768 | two | 1.3 ms | 1.3 ms | 3 to 4 ms | 3 to 4 ms |
| 1920x1080 | one | 2.1 ms | 2.0 ms | 4 to 6 ms | 4 to 6 ms |
| 1920x1080 | two | 2.4 ms | 2.2 ms | 5 to 7 ms | 4 to 7 ms |

A frame at 60 Hz is 16.7 ms. **Not included:** while a page turns Hyprland redraws the whole screen every frame (with window blur and shadows if you use them), and once per workspace change it renders the old workspace into a buffer. Neither was measured on integrated graphics. If turns stutter, try `decoration:blur:enabled = false` first, then `--pages 1`, then `--bend 0` (it saves little). To count late frames on your machine, see the end of [`hypr/duo/README.md`](../hypr/duo/README.md).
