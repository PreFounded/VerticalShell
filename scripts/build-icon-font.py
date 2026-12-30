#!/usr/bin/env python3
"""Build VerticalShell's subsetted Material Symbols variable font (fonts/VerticalShellSymbols.ttf).

Scans all .qml/.js files in the repository for Material Symbols ligature names,
merges them with a curated safety set of common UI icons, subsets the variable
MaterialSymbolsRounded[FILL,GRAD,opsz,wght].ttf while preserving GSUB ligatures
and all 4 variable axes (FILL, GRAD, opsz, wght) + FILL=1 FeatureVariations,
and verifies every requested icon resolves in the output font's GSUB table.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

from fontTools.subset import Options, Subsetter
from fontTools.ttLib import TTFont

DEFAULT_SOURCE = Path(
    "/usr/share/fonts/ttf-material-symbols-variable/MaterialSymbolsRounded[FILL,GRAD,opsz,wght].ttf"
)
REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_OUTPUT = REPO_ROOT / "fonts" / "VerticalShellSymbols.ttf"

# Curated safety set of common Material Symbols icons so dynamic/config/future
# UI states work without shipping all 4,200+ glyphs.
SAFETY_ICONS = [
    # battery
    "battery_0_bar",
    "battery_1_bar",
    "battery_2_bar",
    "battery_3_bar",
    "battery_4_bar",
    "battery_5_bar",
    "battery_6_bar",
    "battery_full",
    "battery_charging_full",
    "battery_alert",
    "battery_unknown",
    "battery_saver",
    # wifi / network
    "wifi",
    "wifi_off",
    "wifi_find",
    "wifi_lock",
    "wifi_1_bar",
    "wifi_2_bar",
    "signal_wifi_0_bar",
    "signal_wifi_4_bar",
    "signal_wifi_off",
    "signal_wifi_bad",
    "network_wifi_1_bar",
    "network_wifi_2_bar",
    "network_wifi_3_bar",
    # volume / audio / mic
    "volume_off",
    "volume_mute",
    "volume_down",
    "volume_up",
    "mic",
    "mic_off",
    "mic_none",
    # brightness
    "brightness_1",
    "brightness_2",
    "brightness_3",
    "brightness_4",
    "brightness_5",
    "brightness_6",
    "brightness_7",
    "brightness_auto",
    "brightness_high",
    "brightness_low",
    "brightness_medium",
    # media
    "play_arrow",
    "pause",
    "stop",
    "skip_next",
    "skip_previous",
    # notifications / dnd
    "notifications",
    "notifications_active",
    "notifications_none",
    "notifications_off",
    "notifications_paused",
    "do_not_disturb_on",
    "do_not_disturb_off",
    # bluetooth
    "bluetooth",
    "bluetooth_connected",
    "bluetooth_disabled",
    "bluetooth_searching",
    "bluetooth_audio",
    # theme / time / actions / UI
    "dark_mode",
    "light_mode",
    "nightlight",
    "bedtime",
    "wb_twilight",
    "check",
    "check_circle",
    "check_box",
    "check_box_outline_blank",
    "task_alt",
    "radio_button_unchecked",
    "close",
    "edit",
    "delete",
    "add",
    "remove",
    "undo",
    "redo",
    "refresh",
    "folder",
    "folder_open",
    "terminal",
    "camera",
    "photo_camera",
    "videocam",
    "videocam_off",
    "power_settings_new",
    "lock",
    "lock_open",
    "expand_more",
    "expand_less",
    "chevron_left",
    "chevron_right",
    "arrow_back",
    "arrow_forward",
    "arrow_upward",
    "arrow_downward",
    "arrow_drop_down",
    "arrow_drop_up",
    "draw",
    "ink_eraser",
    "water_drop",
    "visibility",
    "visibility_off",
    "coffee",
    "palette",
    "wallpaper",
    "colorize",
    "screenshot",
    "screenshot_monitor",
    "screenshot_region",
    "content_copy",
    "open_in_new",
    "snooze",
    "alarm",
    "schedule",
    "error",
    "warning",
    "info",
    "search",
    "settings",
    "tune",
    "home",
    "keyboard",
    "mouse",
    "monitor",
    "laptop",
    "tv",
]

QUOTED_TOKEN_RE = re.compile(r"""["']([a-z0-9_]+)["']""")


def extract_ligatures(font: TTFont) -> dict[str, str]:
    """Return mapping of ASCII ligature name -> target glyph name from GSUB."""
    cmap = font.getBestCmap() or {}
    glyph_to_char = {g: chr(cp) for cp, g in cmap.items() if 32 <= cp < 127}
    lig_map: dict[str, str] = {}
    if "GSUB" not in font:
        return lig_map
    gsub = font["GSUB"].table
    for lk in gsub.LookupList.Lookup:
        for st in lk.SubTable:
            sub = st.ExtSubTable if lk.LookupType == 7 else st
            if not hasattr(sub, "ligatures"):
                continue
            for first_glyph, lig_list in sub.ligatures.items():
                if first_glyph not in glyph_to_char:
                    continue
                first_ch = glyph_to_char[first_glyph]
                for lig in lig_list:
                    if all(c in glyph_to_char for c in lig.Component):
                        name = first_ch + "".join(glyph_to_char[c] for c in lig.Component)
                        lig_map[name] = lig.LigGlyph
    return lig_map


def extract_single_subst(font: TTFont) -> dict[str, set[str]]:
    """Return SingleSubst mappings (e.g., FILL=1 *.fill glyph substitutions)."""
    out: dict[str, set[str]] = {}
    if "GSUB" not in font:
        return out
    gsub = font["GSUB"].table
    for lk in gsub.LookupList.Lookup:
        for st in lk.SubTable:
            sub = st.ExtSubTable if lk.LookupType == 7 else st
            if hasattr(sub, "mapping") and isinstance(sub.mapping, dict):
                for src, dst in sub.mapping.items():
                    out.setdefault(src, set()).add(dst)
    return out


def scan_repo_icons(repo_root: Path, all_ligatures: dict[str, str]) -> set[str]:
    """Scan all .qml and .js files in repo_root for quoted Material Symbols names."""
    found: set[str] = set()
    for pattern in ("*.qml", "*.js"):
        for path in sorted(repo_root.rglob(pattern)):
            if ".git" in path.parts:
                continue
            text = path.read_text(encoding="utf-8", errors="ignore")
            for m in QUOTED_TOKEN_RE.finditer(text):
                tok = m.group(1)
                if tok in all_ligatures:
                    found.add(tok)
    return found


def rename_font_family(font: TTFont, family: str, full_name: str, ps_name: str) -> None:
    """Rename font family so Qt FontLoader never collides with system Material Symbols."""
    name_tbl = font["name"]
    updates = {
        1: family,
        4: full_name,
        6: ps_name,
        16: family,
    }
    for rec in list(name_tbl.names):
        if rec.nameID in updates:
            name_tbl.setName(
                updates[rec.nameID],
                rec.nameID,
                rec.platformID,
                rec.platEncID,
                rec.langID,
            )


def build_font(source: Path, output: Path, repo_root: Path) -> int:
    if not source.is_file():
        print(f"ERROR: source font not found: {source}", file=sys.stderr)
        return 1

    src_size = source.stat().st_size
    font = TTFont(source)
    all_ligatures = extract_ligatures(font)
    single_subst = extract_single_subst(font)

    scanned = scan_repo_icons(repo_root, all_ligatures)
    safety = {name for name in SAFETY_ICONS if name in all_ligatures}
    requested = sorted(scanned | safety)

    target_glyphs: set[str] = set()
    ascii_chars: set[str] = {" "}
    for name in requested:
        glyph = all_ligatures[name]
        target_glyphs.add(glyph)
        # Preserve FILL=1 FeatureVariations substitutions (e.g. delete -> delete.fill)
        for alt in single_subst.get(glyph, ()):
            target_glyphs.add(alt)
        ascii_chars.update(name)

    unicodes = [ord(c) for c in sorted(ascii_chars)]

    opts = Options()
    opts.layout_features = ["*"]
    # Critical: disable layout_closure so ASCII letters don't pull in all 4,200+ ligatures!
    opts.layout_closure = False
    opts.name_IDs = ["*"]
    opts.name_legacy = True
    opts.name_languages = ["*"]
    opts.notdef_outline = True
    opts.glyph_names = True

    subsetter = Subsetter(options=opts)
    subsetter.populate(glyphs=target_glyphs, unicodes=unicodes)
    subsetter.subset(font)

    rename_font_family(
        font,
        family="VerticalShell Symbols",
        full_name="VerticalShell Symbols Regular",
        ps_name="VerticalShellSymbols-Regular",
    )

    output.parent.mkdir(parents=True, exist_ok=True)
    font.save(output)
    out_size = output.stat().st_size

    # Verify every requested icon resolves in the output font's GSUB table
    verify_font = TTFont(output)
    out_ligatures = extract_ligatures(verify_font)
    missing = [name for name in requested if name not in out_ligatures]
    axes = [(a.axisTag, a.minValue, a.defaultValue, a.maxValue) for a in verify_font["fvar"].axes]

    if missing:
        print(f"ERROR: {len(missing)} icons missing from output GSUB: {missing[:20]}", file=sys.stderr)
        return 1

    print(
        f"Built {output.relative_to(repo_root) if output.is_relative_to(repo_root) else output}\n"
        f"  Source:   {src_size / (1024 * 1024):.2f} MiB ({len(all_ligatures)} ligatures)\n"
        f"  Output:   {out_size / 1024:.1f} KiB ({out_size:,} bytes) — {(1 - out_size / src_size) * 100:.1f}% smaller\n"
        f"  Icons:    {len(requested)} verified ({len(scanned)} scanned from QML/JS, {len(safety - scanned)} safety-set)\n"
        f"  Glyphs:   {len(verify_font.getGlyphOrder())} total (incl. ASCII + FILL=1 alternates)\n"
        f"  Axes:     {', '.join(f'{tag}({mn:g}..{mx:g})' for tag, mn, _, mx in axes)}"
    )
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=DEFAULT_SOURCE, help="Path to MaterialSymbolsRounded variable TTF")
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT, help="Output subset TTF path")
    parser.add_argument("--repo", type=Path, default=REPO_ROOT, help="VerticalShell repository root to scan")
    args = parser.parse_args()
    return build_font(args.source, args.output, args.repo)


if __name__ == "__main__":
    raise SystemExit(main())
