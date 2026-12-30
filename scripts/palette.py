#!/usr/bin/env python3
"""Glow palette from the current wallpaper, for verticalshell (services/Palette.qml).

  palette.py <wallpaper path>   ->  one JSON line: {"source": ..., "colors": ["#rrggbb", x3], "base": "#rrggbb"}

Videos: uses a thumbnail in ~/.cache/verticalshell/video-thumbs when one is already
there (a missing directory is left alone), else grabs a frame with ffmpeg
(cached in ~/.cache/verticalshell/). Picks the three most present *vivid* hues (weighted by
saturation * brightness * area, so a dark wall with neon signs gives the neon, not the grey),
then lifts them for glowing on pitch black: high value, saturation clamped to stay classy.
"""
import colorsys
import hashlib
import json
import os
import sys

VIDEO = {".mp4", ".mkv", ".webm", ".mov", ".avi", ".gif", ".m4v"}
THUMBS = os.path.expanduser("~/.cache/verticalshell/video-thumbs")
CACHE = os.path.expanduser("~/.cache/verticalshell")
WALLS_CACHE = os.path.join(CACHE, "walls")
PALETTE_CACHE = os.path.join(CACHE, "palette-cache.json")


def _load_cache():
    try:
        with open(PALETTE_CACHE) as f:
            data = json.load(f)
            return data if isinstance(data, dict) else {}
    except Exception:
        return {}


def _save_cache(data):
    try:
        os.makedirs(CACHE, exist_ok=True)
        tmp = f"{PALETTE_CACHE}.{os.getpid()}.tmp"
        with open(tmp, "w") as f:
            json.dump(data, f)
        os.replace(tmp, PALETTE_CACHE)
    except Exception:
        pass


def frame_for(path):
    if os.path.splitext(path)[1].lower() not in VIDEO:
        return path
    wall_thumb = os.path.join(WALLS_CACHE, hashlib.md5(path.encode()).hexdigest() + ".jpg")
    if os.path.isfile(wall_thumb) and os.path.getsize(wall_thumb) > 0:
        return wall_thumb
    thumb = os.path.join(THUMBS, os.path.basename(path) + ".jpg")
    if os.path.isfile(thumb):
        return thumb
    os.makedirs(CACHE, exist_ok=True)
    out = os.path.join(CACHE, "frame-" + hashlib.sha1(path.encode()).hexdigest()[:12] + ".jpg")
    if not os.path.isfile(out):
        import subprocess
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-ss", "2", "-i", path, "-frames:v", "1",
                        "-vf", "scale=320:-1", out], timeout=20, check=False)
    return out


def hexc(rgb):
    return "#%02x%02x%02x" % tuple(max(0, min(255, round(c * 255))) for c in rgb)


def main():
    path = sys.argv[1]
    sig = None
    cache = None
    try:
        st = os.stat(path)
        sig = [st.st_mtime_ns, st.st_size]
        cache = _load_cache()
        hit = cache.get(path)
        if isinstance(hit, dict) and hit.get("sig") == sig and isinstance(hit.get("val"), dict):
            print(json.dumps(hit["val"]))
            return
    except OSError:
        pass

    from PIL import Image
    img = Image.open(frame_for(path))
    img.draft("RGB", (64, 64))
    img = img.convert("RGB")
    img.thumbnail((64, 64))
    px = list(img.get_flattened_data() if hasattr(img, "get_flattened_data") else img.getdata())

    # 36 hue buckets (10 deg), weighted by vividness
    buckets = [[0.0, 0.0, 0.0, 0.0] for _ in range(36)]   # weight, sum s, sum v, sum h-vector
    hx = [0.0] * 36
    hy = [0.0] * 36
    import math
    total_v = 0.0
    for r, g, b in px:
        h, s, v = colorsys.rgb_to_hsv(r / 255, g / 255, b / 255)
        total_v += v
        w = (s ** 1.5) * (v ** 1.2)
        if s < 0.18 or v < 0.12:
            continue
        i = int(h * 36) % 36
        bk = buckets[i]
        bk[0] += w
        bk[1] += s * w
        bk[2] += v * w
        hx[i] += math.cos(h * 2 * math.pi) * w
        hy[i] += math.sin(h * 2 * math.pi) * w

    # smooth over neighbours so one hue split across two buckets still wins
    score = [buckets[i][0] + 0.5 * (buckets[(i - 1) % 36][0] + buckets[(i + 1) % 36][0]) for i in range(36)]
    picks = []
    for i in sorted(range(36), key=lambda k: -score[k]):
        if buckets[i][0] <= 0:
            break
        # keep picks at least 40 deg apart
        if all(min(abs(i - j), 36 - abs(i - j)) >= 4 for j in picks):
            picks.append(i)
        if len(picks) == 3:
            break

    cols = []
    for i in picks:
        w = buckets[i][0]
        h = (math.atan2(hy[i], hx[i]) / (2 * math.pi)) % 1.0
        s = buckets[i][1] / w
        cols.append((h, s))

    if not cols:                       # monochrome wallpaper: cool silver
        cols = [(0.6, 0.08)]
    while len(cols) < 3:               # fill with analogous neighbours of the strongest hue
        h0, s0 = cols[0]
        cols.append(((h0 + (0.08 if len(cols) == 1 else -0.08)) % 1.0, s0 * 0.85))

    out = []
    for h, s in cols:
        s = min(0.70, max(0.08, s * 0.9))     # lifted, not neon
        v = 1.0
        out.append(hexc(colorsys.hsv_to_rgb(h, s, v)))
    # deep tint of the strongest hue, for faint fills
    base = hexc(colorsys.hsv_to_rgb(cols[0][0], min(0.9, cols[0][1]), 0.22))
    res = {"source": path, "colors": out, "base": base,
           "brightness": round(total_v / max(1, len(px)), 3)}
    if sig is not None and cache is not None:
        cache[path] = {"sig": sig, "val": res}
        _save_cache(cache)
    print(json.dumps(res))


if __name__ == "__main__":
    main()
