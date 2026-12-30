# Upgrading VerticalShell

If you have customized your copy of VerticalShell (your own edits, modules, or theme tweaks), use Git to pull and merge upstream updates so nothing you built is lost.

Your personal configuration (`~/.config/verticalshell/config.json`) and local state (`~/.local/state/verticalshell/`, `~/.cache/verticalshell/`) live outside the repository and are never overwritten by Git updates.

---

## 1. Pull Updates from Git

**Bash / Zsh:**
```bash
cd ~/Projects/VerticalShell          # wherever you cloned VerticalShell
git status                           # check for local edits
git add -A && git commit -m "chore: save local customizations"   # skip if clean
git branch -f backup-before-upgrade  # safety rollback point

git fetch origin
git merge origin/main
```

**Fish:**
```fish
cd ~/Projects/VerticalShell
git status
git add -A; and git commit -m "chore: save local customizations"
git branch -f backup-before-upgrade

git fetch origin
git merge origin/main
```

If you maintain a fork, add the upstream remote once:
```bash
git remote add upstream https://github.com/PreFounded/VerticalShell
git fetch upstream
git merge upstream/main
```

*(No `.git` folder? Extract the new release into a separate directory, run `diff -rq`, copy your custom changes across, and re-run `./scripts/install.sh`.)*

---

## 2. Rebuilding `fonts/VerticalShellSymbols.ttf`

`fonts/VerticalShellSymbols.ttf` (~560 KiB) is a **binary subsetted icon font** generated from every Material Symbol name referenced in the QML source files. **Never try to merge it during a Git conflict.**

If a merge reports a conflict in `fonts/VerticalShellSymbols.ttf`:
1. Take either side temporarily so you can finish resolving the QML conflicts:
   ```bash
   git checkout --theirs fonts/VerticalShellSymbols.ttf
   ```
2. Finish resolving all QML/text conflicts.
3. Rebuild the font from your final QML tree (requires `ttf-material-symbols-variable-git` and `python-fonttools`):
   ```bash
   python3 scripts/build-icon-font.py
   git add fonts/VerticalShellSymbols.ttf
   git commit --no-edit
   ```

A missing glyph appears as a raw icon name (such as `music_off`) instead of an icon. Rebuilding the font picks up both upstream icons and any icons you added locally.

---

## 3. Common Merge Conflict Spots

| File | Resolution guidance |
|---|---|
| `fonts/VerticalShellSymbols.ttf` | Do not merge binary. Take either side, finish QML merges, then run `python3 scripts/build-icon-font.py`. |
| `bar/Bar.qml` | Keep any custom notch modes registered across `mode`, `targetW`, `targetH`, `mask` regions, `forced`, `suppressed`, and keyboard focus handlers. |
| `bar/NotchEvents.qml` | Pill priority and rim color live in `bar/notch.js`. Prefer `pushState({ id, icon, text, tint })` for brief state pills. |
| `Theme.qml` | Keep your overrides (or move them into `~/.config/verticalshell/config.json` under `theme`) and keep new theme properties. |
| `Config.qml`, `config.example.json` | Keep both sides when new modules or config blocks are added. |
| `dash/MediaCard.qml`, `dash/ControlsPage.qml` | Preserve custom styling while keeping new functional bindings. |
| `hypr/duo/` | Native C++ Hyprland plugin. If updated, rebuild with `./hypr/duo/install.sh` (tested against Hyprland 0.56.2). |

---

## 4. Restart Services & Verify

After merging:
```bash
# 1. Re-run dependency check
./scripts/check-deps.sh

# 2. Syntax-check shell scripts
for s in scripts/*.sh scripts/set-wallpaper scripts/verticalshell-start scripts/capture/*.sh scripts/day/*.sh tests/notch/*.sh; do
    bash -n "$s" && echo "OK: $s"
done

# 3. Test in a hidden nested Hyprland sandbox (optional, recommended)
tests/notch/smoke.sh

# 4. Restart VerticalShell (and the music player if modules.music is enabled)
~/.local/bin/verticalshell-start
systemctl --user try-restart verticalshell-music.service

# 5. Check logs for QML warnings
journalctl --user -u quickshell-verticalshell.service -n 40 --no-pager
```

> **Important:** `verticalshell-music.service` runs separately from the bar so playback survives bar restarts. Whenever an update modifies `scripts/music/musicd.py`, you must restart it with `systemctl --user restart verticalshell-music.service`. Running `qs -c verticalshell ipc call music status` reports `"stale": true` if the old daemon is still running.

---

## 5. Rolling Back

If anything breaks after an upgrade:
```bash
git reset --hard backup-before-upgrade
~/.local/bin/verticalshell-start
systemctl --user try-restart verticalshell-music.service
```
