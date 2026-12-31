# VerticalShell Design System

`VerticalShell` is a standalone Quickshell desktop shell for Hyprland built around a **hardware-bezel aesthetic** (pitch-black frame, dynamic-island top notch, liquid corner pockets, and zero-chrome overlays) guided by **Apple's Human Interface Guidelines**.

---

## 1. Core Principles

| Principle | How `VerticalShell` applies it |
|---|---|
| **Craft** | Interruptible critically-damped springs (`Spring.qml`), seamless single-`ShapePath` pockets with concave fillets (`Pocket.qml`, `Frame.qml`), tactile SFX, and zero QML warnings. |
| **Simplicity** | Tucked notch stays plain black when idle. Calm glass when everything is normal; only abnormal or active states get tinted. |
| **Agency** | Hold-to-peek (`Super`, `Super+A/N/,`, `Super+/`) keeps the shell out of the way. Destructive actions require explicit targets or offer recovery (explicit Stop button on `REC`, 5s Undo on `Clear all`, non-trapping Bypass on `WaterFlood`). |
| **Familiarity** | Established desktop patterns: Dynamic Island live activities, Control Center sliders/tiles, macOS-style capture overlay, and `Super+/` shortcut sheet. |
| **Responsibility** | Unmistakable privacy signals (`NotchStatus` orange mic glyph with hover tooltip naming `Audio.micUsers`, red recording indicator) and fail-open safety on modal gates. |
| **Delight** | Purposeful defining moments (notch-as-book-mouth, iris capture cutout, liquid ink eye break) — never gratuitous decoration that gets in the way of a task. |

---

## 2. Visual Language & Tokens (`Theme.qml`)

**Rule:** Never hardcode hex colors or arbitrary font sizes inside components. Always read from `Theme.qml`.

### Surfaces & Material Hierarchy
- **Hardware Bezel (`Theme.bg = #000000`)**: Screen frame (`8px` default), top notch, corner pockets, and floating cards (`DesktopMenu`, `KeySheet`).
- **Calm Glass Washes**: Subtle white alpha layers over `#000000`:
  - Section card fill: `rgba(1, 1, 1, 0.045)` with `rgba(1, 1, 1, 0.05)` hairline border
  - Control rest / hover / expanded: `0.07` / `0.11` / `0.16`
  - Keycaps: `rgba(1, 1, 1, 0.10)` fill + `rgba(1, 1, 1, 0.13)` border
- **Shadows & Hairlines**: `StyledRectangularShadow` + `Theme.border` (`rgba(1, 1, 1, 0.08)`) and `Theme.separator` (`rgba(1, 1, 1, 0.12)`).

### Semantic Color Tokens
Avoid using the same color to mean conflicting things:

| Token | Value | Meaning |
|---|---|---|
| `Theme.text` | `#F5F5F7` | Primary foreground |
| `Theme.textDim` | `rgba(0.96,0.96,0.97,0.55)` | Secondary labels & metadata |
| `Theme.textDisabled` | `rgba(0.96,0.96,0.97,0.42)` | Unavailable items (`ListRow` disabled floor: `0.58` opacity) |
| `Theme.inkOnLight` | `#0B0B0C` | Foreground on bright/filled pills (`PillSlider`, `MediaCard` play button) |
| `Theme.accent` | `#FF9EAA` *(configurable)* | Primary highlight & active emphasis |
| `Theme.red` | `#FF453A` | Recording, critical alerts, offline/error |
| `Theme.orange` | `#FF9F0A` | Live mic warning, low battery, end-of-day nudge |
| `Theme.green` | `#30D158` | Switch ON, connected checkmark, charging recovery |
| `Theme.claude` | `#D97757` | Claude agent waiting / usage |
| `Theme.focus` | `#8E8CFF` | Focus / Do Not Disturb |
| `Theme.sleep` | `#7D7AFF` | Asleep / bedtime window |
| `Theme.cyan` | `#64D2FF` | Habits / next target |
| `Theme.gemini` | `#6AA8FF` | Antigravity / Gemini brand |
| `Theme.purple` | `#B4A8FF` | Secondary usage tier |

### Typography
- **UI Font**: `Inter` (`Theme.font`), **Mono**: `JetBrains Mono` (`Theme.fontMono`), both overridable in `~/.config/verticalshell/config.json`.
- **Type Scale** *(desktop legibility floor: `11px` — do not use `10px` or smaller)*:
  - `Theme.textCaption` (`11px`): Badges, timestamps, keycaps, tile subtitles
  - `Theme.textSub` (`12px`): Secondary rows, search fields, section headers
  - `Theme.textBody` (`13px`): Primary UI copy (`Theme.fontSize`)
  - `Theme.textTitle` (`14px`): Card/overlay headers, media titles
  - `Theme.textHero` (`24px`): Quick-entry inputs, prominent figures
- **Tabular Figures**: Always set `font.features: { "tnum": 1 }` on any live or changing number (clocks, percentages, countdowns, timers, stats) so layouts never jitter.

### Iconography
- **`Material Symbols Rounded`** (`MaterialSymbol.qml`, bundled subset at `fonts/VerticalShellSymbols.ttf`) everywhere.
- Use `fill: 0` for resting/inactive controls and animate `fill: 0 -> 1` (`Theme.durSmall`) for active or selected states.

---

## 3. Motion & Physics (`Spring.qml`, `Anim.qml`)

- **Frame-Emerging Surfaces** (notch, pockets, `KeySheet`, `DesktopMenu`, notification resize): Use `Spring.qml` — exact closed-form damped spring, velocity-preserving when reversed mid-flight.
  - Open: expressive liquid swell (`omega: 16.5`, `damping: 0.78`, `kick: 0.25`)
  - Retract: straight into the frame (`retract: true`, `closeDamping: 1`, `closeOmega: 22`)
- **In-Place Transitions** (colors, opacity, hover fills): Use `Anim.qml` (`Theme.curveStandard`) with `Theme.durSmall` (`200ms`) or `Theme.durNormal` (`400ms`).
- **Reduce Motion**: `Config.theme.reducedMotion` (`Theme.reducedMotion`) snaps `Spring` immediately and compresses `durSmall`/`durNormal`/`durSpatial` to `60–100ms`.

---

## 4. Interaction & Ergonomics Patterns

### Hold-to-Peek vs. Tap-to-Toggle (`250ms` threshold)
Shared across `Pocket.qml` (`Super+A`, `Super+N`, `Super+,`) and `KeySheet.qml` (`Super+/`):
- **Tap (`< 250ms`)**: Pins the surface open with keyboard focus until dismissed (`Esc`, repeat shortcut, or click outside).
- **Hold (`>= 250ms`)**: Peeks the surface without grabbing keyboard focus; closes immediately on release.

### Keyboard Navigation
Every pinned overlay and pocket must be operable without touching the mouse:
- `Esc`: Layered dismiss (clears active search/input first, then closes the surface).
- `Tab` / `Shift+Tab`: Cycles interactive controls (`PillSlider`, `ToggleTile`, `ListRow`, `DesktopMenu` actions/widgets) with a crisp focus ring (`1–1.5px` `rgba(1,1,1,0.35–0.45)`).
- `Space` / `Enter`: Activates focused tiles, rows, or mutes `PillSlider`.
- `Left` / `Right` (and scroll wheel): Steps `PillSlider` in `5%` increments.

### Safety, Recovery & Transparency
- **No accidental stops**: The `REC` live-activity pill (`NotchActivity.qml`) uses explicit **Pause/Resume** and red **Stop** buttons; clicking the pill body does not stop recording.
- **Undo destructive clears**: `Notifs.clearAll()` stashes notifications for 5 seconds and surfaces `Cleared N · Undo` in `InboxPage.qml` before finalizing dismissal.
- **Hover transparency**: Micro-glyphs in `NotchStatus.qml` provide `ToolTip`s (e.g., `Mic live: <app>`).
- **Friction, not traps**: Modal focus overlays (`Gate.qml`, `WaterFlood.qml`) use typed-reason friction rather than un-escapable lockouts.

---

## 5. Copy & Voice

- **US English** consistently (`Color`, `Visualizer`, `Silenced`).
- **Human, scannable labels**: Prefer plain language over technical jargon (`Keep Awake` / `Screen stays on` instead of `Awake` / `Idle blocked`; `Password` detail on unknown secured Wi-Fi instead of a mystery disabled row).
- **Concise**: No filler words; every label should fit comfortably without truncating at default pocket widths.

---

## 6. Performance Guardrails

- **Idle budget:** `0.00%` idle CPU, minimal PSS (~60 MiB in software mode / ~112 MiB in default hardware OpenGL mode), **0 QML warnings**.
- **Unmap when closed**: Every non-persistent overlay (`KeySheet`, `DesktopMenu`, `CaptureOverlay`, `WaterFlood`, `EyeBreak`, `Gate`) must wrap its `PanelWindow` in a `LazyLoader` gated on `open || spring.value > 0.01`.
- **Zero idle timers**: Never add polling `Timer`s for features that only matter during user interaction (e.g., `Notifs` undo timer only runs for 5s after `clearAll()`; `DayProgress` clock reuses its existing `SystemClock`).
- **Process isolation**: Spawned apps and scripts (`DesktopMenu`, `Capture`, `Sys`) must run detached via `systemd-run --user --collect --quiet --` so `quickshell-verticalshell.service`'s cgroup stays clean.

---

## 7. Notch Animation & Wayland Layer-Shell Guardrails

Rules for any notch-morphing card or live-activity pill (`Bar.qml`, `Notch*Host.qml`, `NotchActivity.qml`):

- **Never resize `PanelWindow.implicitHeight` on open/close of notch modes.** Changing a `zwlr_layer_surface_v1` height mid-flight or at the end of a retract causes Hyprland to vertically squish the old GPU buffer into the new surface box for 1–2 frames. Keep `PanelWindow.implicitHeight` constant at the notch ceiling on `isMain` (`Theme.frame + 162 + 30`) and rely on `mask: Region` for 100% transparent click-through.
- **Keep morphing notch cards at a fixed geometry while open.** Changing `implicitWidth`/`implicitHeight` dynamically while a card is open causes `Bar.qml`'s `near()` curve to dip and flash content mid-interaction. Cross-fade internal views inside a fixed aspect ratio instead.
- **Reveal only after the notch has nearly arrived; retract content first.** For tall notch cards, gate reveal on `near(...) > 0.62` (never `0.25`, which exposes a clipped bottom sliver while the notch is still ~60 px tall) and give the gate `Spring` a fast `closeOmega` (`~42`) so content vanishes cleanly before the notch shrinks. Match `transformOrigin: Item.Bottom` on bottom-anchored layers.
- **Suppress `NotchTriggers` + add a release cooldown on `Super+...` overlays.** Any notch card bound to `Super+...` must be included in `NotchTriggers.suppressed` and `forced`, clear `revealTimer`/`hideTimer`/`win.open` on open/close, and hold a brief (~380 ms) cooldown on close so releasing `Super` never flashes the workspace bar.
- **Latch view state while retracting.** If an action (like starting a timer) both closes the card and mutates state that would switch views, call `hide()` first and latch the outgoing view while `!active` so it never cross-fades mid-retract.
- **No closed border boxes inside the top bezel.** The notch is an extension of the physical pitch-black frame; use borderless layouts, open tick-bars, and edge-faded vignettes rather than closed rectangles.
- **GPU vectors & QJSEngine safety.** Prefer `QtQuick.Shapes` (`Shape.CurveRenderer`) over CPU `Canvas` for live rings/arcs, and avoid ES2019+ methods absent in QJSEngine (`trimStart`, `trimEnd`, `replaceAll`, `Array.prototype.at`).

---

## 8. The Notch's Light and State Pills (`NotchRim.qml`, `NotchRimSoft.qml`, `notch.js`)

- **The light says something or it is off.** It takes the color of what the notch shows (the cover of the new song, green for the charger, orange for the microphone) and fades with the pill. At rest there is no light, except for a live microphone, a battery below 10 percent, or a waiting agent.
- **One place for the rules.** `bar/notch.js` decides which pill wins, which light it gets, and how bright. Do not put colors or priorities into the QML files.
- **State pills are short** (about 2 seconds): one icon, one or two words, no buttons. They only report changes, never the state at startup.
- **Both renderers must look intended.** With a GPU (default) the light is a shader: a new color sweeps in from the side. With the software renderer it is a gradient along the same edge that fades in. Neither draws anything while the notch rests.
- `notch.glow`, `notch.states`, and `notch.media` in `config.json` turn each part off.

---

## 9. Software Renderer Counterparts

Hardware OpenGL is the default (`performance.softwareRenderer: false`), but every visual effect must also have a clean counterpart for users who enable `softwareRenderer: true` on low-spec hardware:

| With a GPU (default) | Software renderer (`softwareRenderer: true`) |
|---|---|
| Content comes into focus out of a blur (`Defocus`) | The same content fades and scales, no layer is made (`Theme.defocus()` returns 0) |
| Shader light on the notch edge | Gradient strokes on the same outline |
| The blurred cover as the media card's background | A plain gradient in the cover's most vivid color |
| Rounded pictures through `ClippingRectangle` | Corners painted over in the background color (`RoundImage`, set `backdrop`) |
| Shelf covers turned in space, faded with transparency | Covers narrower and darker (on black this looks the same as transparency and costs less) |
| List edges faded with a mask | A gradient in the background color on top |

---

## 10. Music Surfaces

- **Music is content, not a status.** The bar never shows a permanent player. A new song gets a pill for a moment, and synced lyrics stay as one quiet line in a lower notch.
- **The music has its own volume.** It is shown with a note icon, never with the speaker icon, so that it cannot be mistaken for the system volume.
- **The library opens in place.** The media card grows, nothing new is stacked on top. Screens lower than 860 px get a shorter list.
- **The shelf is for the keyboard.** The front cover is large and flat, words sit below it, and nothing needs a click. A picked cover travels to its place in the pill, so you see where it went.
- **Errors are one plain sentence** in the media card (`Music.notice`). With the module off there is no trace of music, also not in the key sheet.

---

## 11. Every popup speaks in the same light (`light/`)

`EdgeLight.qml` is section 8's light for every other silhouette: corner pocket, strip panel, dial, free card
(`CardLight.qml`). `Glow.qml` holds the behaviour, `shaders/edge.frag` the look.

- **It pools, it doesn't outline.** Bright where the surface came from or where you are looking (free corner,
  the dial's pick, the click point, under the notch), thin away from it, gone before the frame. No 1 px borders
  on a surface that has it.
- **Colour = meaning, else the wallpaper.** Notifications: red for critical, else the app's own colour
  (`tints.js`). Controls and inbox: focus colour in Focus. Capture: red for recording, green when copied.
  Workspace dial: the pick. Notebook tools: the ink.
- **It runs in and back out.** Once the surface is about 60 % out, a comet runs along the edge from one frame end
  to the other (left to right on cards) and leaves the light behind it; on close it runs back the way it came.
  Never start it earlier: on a surface that is still growing nobody sees it.
- **The launcher leaves dark** (`runsOut: false`, `launcherHost.leaving`): lit on the way out of the notch only.
- **It can carry a value** (`charge`): a lone notification and the capture card drain it as their time runs out.
- **The pointer carries a second pool** along the edge (`lampOn` / `lampAt`); in the workspace panel it is the pick.
- Bind `tint` to plain colours (`WallPalette.rawA`, not `.a`): an animated one restarts the sweep every frame.
- `notch.glow` in `config.json` scales all of it; 0 = off.
- `ipc call launcher show` is swallowed by `qs` itself; use `toggle`.
- Tests: `tests/light/run.py`. Shader: same qsb line as section 8, bump N in `EdgeLight.qml`.

## 12. The bottom pockets glide (`Pocket.qml`, `smooth`)

- **Same shape as always, calmer motion.** From rest, no launch kick, no overshoot: about 0.38 s out, 0.3 s back.
- **The light waits until the pocket is 94 % home**, so its run along the edge is seen.
- **A stall is a pause, never a jump** (`Spring.maxStep`): the first open of a session stalls about 120 ms while it
  is first drawn; with the old spring that was a 119 px leap in one frame.
- `theme.pockets: "classic"` in `config.json` brings the quick spring back, live. The top-right pocket keeps it.

