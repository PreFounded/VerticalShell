# Contributing to VerticalShell

VerticalShell is authored by Vertical (@Vertical / @VerticalSkills on YouTube, https://cozybits.site) and released under the MIT License. See [LICENSE](LICENSE).

## Development setup

Work from a git clone of the repository on a Hyprland + Quickshell system. Before running the installer, preview what it will do:

```bash
./scripts/install.sh --dry-run
```

Then run it without `--dry-run`. The installer links `~/.config/quickshell/verticalshell` to your clone, links `~/.local/bin/verticalshell-start` to `scripts/verticalshell-start`, and copies `config.example.json` to `~/.config/verticalshell/config.json` if that config does not exist yet.

If you prefer to link manually, create the symlink yourself and start the shell with `scripts/verticalshell-start`:

```bash
mkdir -p ~/.config/quickshell
ln -sfn "$PWD" ~/.config/quickshell/verticalshell
```

Do not commit your local `~/.config/verticalshell/config.json` or any secrets.

## Running checks

Run these before opening a pull request:

```bash
# Shell syntax
for f in $(find . -type f -name '*.sh' -not -path './.git/*') scripts/verticalshell-start; do
  bash -n "$f"
done

# Python syntax
find . -type f -name '*.py' -not -path '*/__pycache__/*' -not -path './.git/*' \
  -print0 | xargs -0 python3 -m py_compile

# JSON validation
for f in config.example.json tests/notch/*.json; do
  python3 -m json.tool "$f" > /dev/null
done

# Unit tests
HOME=/tmp/verticalshell-test-empty PYTHONDONTWRITEBYTECODE=1 \
  python3 -m unittest discover -s scripts/day/tests
HOME=/tmp/verticalshell-test-empty PYTHONDONTWRITEBYTECODE=1 \
  python3 -m unittest discover -s scripts/music/tests
```

If you have Hyprland available, also try the notch tests under `tests/notch/`. When touching the music player, restart `verticalshell-music.service` after editing `scripts/music/musicd.py` so the running player is not stale.

## Icon font

`fonts/VerticalShellSymbols.ttf` is a subset of Material Symbols Rounded generated from icon names used in QML. When you add a new Material Symbols icon name, regenerate it:

```bash
python3 scripts/build-icon-font.py
```

This needs the Material Symbols variable font and `fonttools` installed. Never edit or merge the binary TTF by hand. If the font file conflicts during an update, finish the QML changes and rebuild it.

## Optional integrations

Keep optional personal or external integrations disabled by default in `config.example.json`. Personal and homelab features, third-party service connections, and optional modules should default to `false` unless they are part of the core desktop shell, and they must not spawn processes while disabled. Never add real server URLs, credentials, private hostnames, or personal paths to the example config or source files.

## Pull requests

- Keep commits small and focused, with a clear message.
- Describe what you changed and how you tested it.
- Include screenshots or short clips for visible UI changes, taken at both compact (768 px tall) and larger screen sizes when relevant.
- If your change touches shaders, layout, or rendering fallbacks, test with both `performance.softwareRenderer: false` (hardware OpenGL) and `performance.softwareRenderer: true` (software renderer).
- Avoid unrelated formatting or refactors in the same pull request.
