# CLAUDE.md — VerticalShell Quick Reference

> **Read [`AGENTS.md`](AGENTS.md) first** for the complete engineering handbook, singleton dependency graph, non-negotiable QML/Wayland rules, and step-by-step recipes.

## Documentation Map
- [`AGENTS.md`](AGENTS.md) — Full agent handbook (architecture constraints, repo map, singletons, rules, recipes, verification commands)
- [`DESIGN.md`](DESIGN.md) — Visual tokens, motion physics, accessibility, and software-renderer counterparts
- [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) — Wayland layer-shell stack, 4-strip `Frame.qml`, `Pocket.qml` lazy-unmap + `Flickable`, `Bar.qml` & `Notch*.qml` hosts, `Config.qml` live-reload, complete IPC reference
- [`docs/CUSTOMIZATION.md`](docs/CUSTOMIZATION.md) — Full `~/.config/verticalshell/config.json` schema (including `reducedMotion`, `dayStart`, `dayEnd`), `Theme.qml` overrides, multi-monitor setup, Bash/Zsh & Fish helpers, Hyprland keybinds
- [`docs/UPGRADING.md`](docs/UPGRADING.md) — Pulling upstream updates, resolving conflicts, rebuilding `fonts/VerticalShellSymbols.ttf`, rollback
- [`docs/HARDWARE-TUNING.md`](docs/HARDWARE-TUNING.md) — Low-RAM & integrated GPU tuning (`softwareRenderer`, `lowPower`, `desktopWhenOccupied`, `ddcutil`, `QSG_RENDER_LOOP=basic`, `wl-screenrec` VAAPI, PSS/FD profiling)

## Critical Invariants (Never Violate)
1. **Viewport support:** Compact defaults fit `768p–4K` displays (`1360×768`, `1080p`, `1440p`, `4K`). Minimum supported height is `768 px`; pockets must clamp height and scroll inside `Flickable`.
2. **Every new/edited QML file** starts with `pragma ComponentBehavior: Bound`. Keep `//@ pragma Env QSG_RENDER_LOOP=basic` in `shell.qml`.
3. **Lazy-load idle `PanelWindow`s and optional modules.** Wrap idle/transient `PanelWindow`s (`Pocket`, `Desktop`, `DesktopVisualizer`, `CaptureOverlay`, `EyeBreak`, `WaterFlood`, `Gate`, `KeySheet`) in `LazyLoader`, gate optional modules in `shell.qml` with `LazyLoader`, and gate their services in `services/`.
4. **Isolate long-lived spawned processes** (`systemd-run --user --collect --quiet --property=Restart=no -- ...`) so restarting `quickshell-verticalshell.service` never kills user apps, wallpapers, or recordings.
5. **Support both renderers.** Defaults are `performance.softwareRenderer: false` and `performance.lowPower: false` (hardware OpenGL + `MESA_GLTHREAD=false`, Tide visualizer, shaders). When `softwareRenderer: true` (`QT_QUICK_BACKEND=software`, ~60 MiB PSS / 0 MiB GPU), every `ShaderEffect`, `RectangularShadow`, and `MultiEffect` must be gated on `Theme.software` / `GraphicsInfo.api !== GraphicsInfo.Software` with clean fallbacks. Use `RoundImage` instead of `ClippingRectangle`.
6. **Subsetted icon font (`fonts/VerticalShellSymbols.ttf`, ~560 KiB):** It is bundled so end users do not need `ttf-material-symbols-variable-git` or `python-fonttools`. Only when adding a new Material Symbol icon in QML, run `python3 scripts/build-icon-font.py` to rebuild it. Never merge that binary on conflict; rebuild it.
7. **After any change to `scripts/music/musicd.py`: `systemctl --user restart verticalshell-music.service`.** The player outlives bar restarts, so the old code keeps running until then.

## Fast Verification
```bash
for s in scripts/*.sh scripts/set-wallpaper scripts/verticalshell-start scripts/capture/*.sh scripts/day/*.sh tests/notch/*.sh; do bash -n "$s"; done
./scripts/check-deps.sh
HOME=/tmp/verticalshell-test-empty PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=scripts/day python3 -m unittest discover -s scripts/day/tests
tests/notch/smoke.sh      # every surface once in a hidden sandbox, must end with "smoke: clean"
```
