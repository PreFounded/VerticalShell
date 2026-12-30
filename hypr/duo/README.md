# Duo: the workspace fold

On a workspace change the screen folds like a foldable phone: the half on the side you are going to lifts as a page, turns over the middle and lands. The page curves at the middle like bent frosted glass. The other half stays put. This is an optional native Hyprland plugin. It is not part of the Quickshell bar, needs no change in `config.json`, and is off until you build and load it.

Ported and compile-tested against **Hyprland 0.57.2**. It is compiled on your machine against your headers and uses internals of Hyprland, so another version may not compile or may draw wrongly. It refuses to load if it was built for a different Hyprland than the one running.

## Install

Bash or Zsh:

```bash
./hypr/duo/install.sh          # or ./scripts/install.sh --duo ; --dry-run shows the steps
~/.local/bin/verticalshell-duo-load
```

Fish:

```fish
./hypr/duo/install.sh
~/.local/bin/verticalshell-duo-load
```

Needs `base-devel` (g++, make, pkg-config) and the `hyprland` headers. `scripts/check-deps.sh` lists what is missing. The build goes to `~/.local/share/verticalshell/duo/duo.so`.

## Load at login

`~/.config/hypr/hyprland.lua` (Hyprland 0.56+/0.57+):
```lua
hl.on("hyprland.start", function() hl.exec_cmd("~/.local/bin/verticalshell-duo-load") end)
```
On legacy Hyprland `<= 0.56` `.conf` configs (removed in 0.57): `exec-once = ~/.local/bin/verticalshell-duo-load`.
If your config has `ecosystem:enforce_permissions` on, you also have to allow the plugin (not tested).

## Use

| | |
|---|---|
| `hyprctl duo off` / `on` / `toggle` | remembered in `~/.local/state/verticalshell/duo-off`. Off frees the buffers |
| `hyprctl duo status` | version, settings, buffers held, turns so far |
| `verticalshell-duo-load --bend 0` | the sharp fold, without the curve. Slightly cheaper on the GPU. 1 is the default, up to 2 |
| `verticalshell-duo-load --pages 1` | one page in the air instead of two, one buffer less per screen |
| `verticalshell-duo-load --speed 1.3` | 0.05 to 3, 1 is the normal pace |
| `verticalshell-duo-load --hold 0.22` | pace while you keep the workspace key down. 1 = no slow motion |
| `hyprctl duo scrub 0.4`, then `release` | freeze the next turn at a position, to look at it |

Add the options to the login line to keep them. The page corners follow `theme.frameRadius` from your VerticalShell config (square if `modules.frame` is off). Run `verticalshell-duo-load` again after changing it.

With `animations:enabled = false` there is no fold and no buffers are kept.

## Behaviour

- Focus and input switch at once. Only the picture folds.
- The page you leave is a still picture. The page you go to is live.
- Tap twice quickly and two pages are in the air. A third tap while both are still up goes onto the newer one.
- A screen taller than wide folds across, like a flip phone.
- Windows in the scratchpad (special workspace) do not fold on their own.

## Memory and speed

Per screen it keeps `pages + 1` full screen buffers with mipmaps: about 17 MB at 768p and 33 MB at 1080p with the default of 2 pages, about 50 MB of shared RAM for both. While a page turns, Hyprland redraws the whole screen every frame. See `docs/HARDWARE-TUNING.md` for measurements.

## After a Hyprland update

Bash or Zsh:

```bash
./hypr/duo/install.sh
```

Fish:

```fish
./hypr/duo/install.sh
```

Then log out and in. Until the new version is both running and built for, the plugin does not load and shows a red notification. The rest of VerticalShell is not affected.

## Uninstall

Bash or Zsh:

```bash
./hypr/duo/install.sh --uninstall
```

Fish:

```fish
./hypr/duo/install.sh --uninstall
```

Then delete the `verticalshell-duo-load` line from your Hyprland config.

## Files

- `book.hpp`: pages, page turns and their spring (`STuning` is the feel). No Hyprland types.
- `shaders.hpp`: the look. The leaf is a thin wedge ray cast per pixel: glass, dark metal edge, focus pull. `FRAG_BEND` draws the curve at the spine, and `LOOK` is shared so both sides of the join match.
- `main.cpp`: the Hyprland hooks.

For measuring on your own machine: `make -C hypr/duo -B CXXFLAGS="-O2 -DDUO_PACE" install`, log out and in, switch around, then `hyprctl duo profile` counts late frames. Build again without the flag afterwards.
