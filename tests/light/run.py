#!/usr/bin/env python3
"""Pixel checks for the light on the popups (light/EdgeLight.qml), in the hidden sandbox.
    tests/light/run.py [test ...]"""
import colorsys, json, os, subprocess, sys, tempfile, time
from pathlib import Path
from PIL import Image

HERE = Path(__file__).resolve().parent
BOX = str(HERE.parent / "notch/sandbox.sh")
NAME, W, H = os.environ.get("VBT_NAME", "light"), 1920, 1080     # groups side by side: VBT_NAME=a run.py test_x
ROOT = Path(f"/tmp/bst-{NAME}")
tests = []


def box(*a, **kw):
    r = subprocess.run([BOX, *a], capture_output=True, text=True, timeout=60, **kw)
    if r.returncode:
        raise RuntimeError(f"{a}: {r.stdout}{r.stderr}")
    return r.stdout.strip()


def ipc(*a): return box("ipc", NAME, *a)
def notify(*a): box("run", NAME, "notify-send", *a)
def test(f): tests.append(f); return f


def shot(*area):
    with tempfile.NamedTemporaryFile(suffix=".png") as f:
        box("shot", NAME, f.name, *area)
        return Image.open(f.name).convert("RGB").copy()


def glow(img, x0, y0, x1, y1):
    """hue, saturation and value of the strongest light in a strip (the wallpaper is a flat dark grey)"""
    px = max((img.getpixel((x, y)) for x in range(x0, x1) for y in range(y0, y1)), key=max)
    h, s, v = colorsys.rgb_to_hsv(*[c / 255 for c in px])
    return round(h * 360), round(s, 2), round(v, 2)


def near(a, b, tol=20): return abs((a - b + 180) % 360 - 180) <= tol


# strips across an edge, clear of anything drawn on the surface
RIGHT = (1518 - 6, 780, 1518 + 3, 800)          # controls pocket: left side near the free corner
NOTIF = (1534 - 6, 40, 1534 + 3, 60)            # notifications: left side


@test
def notification_takes_the_apps_colour_and_drains():
    notify("-a", "Telegram", "-t", "5000", "Trio", "hello")
    time.sleep(1.2)
    a = glow(shot(), *NOTIF)
    assert near(a[0], 201) and a[2] > 0.5, a
    row = lambda im: sum(max(im.getpixel((x, y))[2] - im.getpixel((x, y))[0] for y in range(84, 100)) > 60
                         for x in range(1560, 1880))
    first = row(shot()); time.sleep(2); second = row(shot())
    assert second < first - 40, ("the edge does not carry the time left", first, second)
    time.sleep(3)
    img = shot()
    assert max(img.getpixel((1700, 100))) < 60, "closed, but light left behind"


@test
def critical_is_red():
    notify("-u", "critical", "-a", "Lab", "Disk almost full", "4 GB left")
    time.sleep(1.4)
    a = glow(shot(), *NOTIF)
    assert near(a[0], 3) and a[1] > 0.6, a
    ipc("inbox", "toggle"); time.sleep(0.8); ipc("inbox", "close"); time.sleep(0.8)
    for i in range(1, 6):
        subprocess.run([BOX, "run", NAME, "gdbus", "call", "--session", "--dest", "org.freedesktop.Notifications",
                        "--object-path", "/org/freedesktop/Notifications", "--method",
                        "org.freedesktop.Notifications.CloseNotification", str(i)], capture_output=True)
    time.sleep(1)


@test
def pointer_carries_light_along_the_edge():
    ptr = [BOX, "run", NAME, sys.executable, str(HERE.parent / "notch/ptr.py"), f"{W}x{H}"]
    subprocess.run([*ptr, "move", "960", "400", "wait", "0.2"], check=True)
    ipc("right", "toggle"); time.sleep(1.4)
    far = (1494 - 6, 940, 1518 + 3, 960)
    before = glow(shot(), *far)[2]
    p = subprocess.Popen([*ptr, "move", "1520", "950", "wait", "2"]); time.sleep(1.3)
    after = glow(shot(), *far)[2]
    p.wait()
    ipc("right", "close"); time.sleep(0.8)
    assert after > before + 0.15, (before, after)


@test
def focus_mode_shows_on_the_controls_pocket():
    ipc("bar", "dnd"); ipc("right", "toggle"); time.sleep(1.6)
    a = glow(shot(), *RIGHT)
    ipc("right", "close"); ipc("bar", "dnd"); time.sleep(3)
    assert near(a[0], 241) and a[1] > 0.3, a


@test
def recording_pill_is_red_and_shot_is_not():
    top = (880, 1080 - 14 - 72 - 4, 1040, 1080 - 14 - 72 + 6)
    ipc("capture", "record"); time.sleep(1.6)
    rec = glow(shot(), *top)
    ipc("capture", "cancel"); time.sleep(0.8)
    ipc("capture", "shot"); time.sleep(1.6)
    sh = glow(shot(), *top)
    ipc("capture", "cancel"); time.sleep(0.8)
    assert near(rec[0], 3) and not near(sh[0], 3, 40), (rec, sh)


@test
def light_runs_in_and_back_out():
    """slowed down: it reaches the frame end of the top edge first, the left side last; reversed on close"""
    box("down", NAME); up("0.12")
    # a small grab, so the comet cannot pass between two of them; positions are relative to it
    grab = lambda: shot("-g", "1504,720 240x170")
    lit = lambda im: (glow(im, 215, 8, 235, 34)[2] > 0.45, glow(im, 6, 140, 18, 160)[2] > 0.45)
    seen = []
    ipc("right", "toggle")
    order = []
    end = time.time() + 15
    while time.time() < end:
        im = grab(); a, b = lit(im); seen.append((glow(im, 215, 8, 235, 34)[2], glow(im, 6, 140, 18, 160)[2]))
        for n, on in (("top", a), ("side", b)):
            if on and n not in order: order.append(n)
        if len(order) == 2: break
    assert order == ["top", "side"], (order, seen[-12:])
    box("down", NAME); up("1")
    for _ in range(3):                      # called back halfway: it must come back on
        ipc("right", "toggle"); time.sleep(0.12)
    time.sleep(1.6)
    assert glow(shot(), *RIGHT)[2] > 0.4, "stayed dark after a quick reopen"
    ipc("right", "close"); time.sleep(1)


@test
def launcher_leaves_dark():
    """slowed down: lit while it is open, and nothing brightens at any point on the way back into the notch"""
    box("down", NAME); up("0.15")
    peak = lambda: glow(shot(), 560, 26, 1360, 330)[2]
    ipc("launcher", "toggle"); time.sleep(6)
    rest = peak()
    ipc("launcher", "toggle"); way = []
    end = time.time() + 5
    while time.time() < end: way.append(peak())
    box("down", NAME); up("1")
    assert rest > 0.4, ("not lit while open", rest)
    assert max(way) <= rest + 0.03 and max(way[len(way) // 3:]) < 0.3, (rest, way)


@test
def glow_zero_turns_it_all_off():
    p = ROOT / "home/.config/verticalshell/config.json"
    old = p.read_text(); c = json.loads(old); c["notch"] = {"glow": 0}
    p.write_text(json.dumps(c)); time.sleep(0.6)
    ipc("right", "toggle"); time.sleep(1.4)
    a = glow(shot(), *RIGHT)
    ipc("right", "close"); p.write_text(old); time.sleep(1)
    assert a[2] < 0.2, a


def up(scale="1"):
    box("up", NAME, env={**os.environ, "SNAPSHOT": "1", "RENDER": "gpu", "SIZE": f"{W}x{H}", "BG": "1b2229", "SCALE_TIME": scale})
    p = ROOT / "home/.config/verticalshell/config.json"
    c = json.loads(p.read_text()); c["modules"].update(capture=True, desktop=True)
    c["theme"].update(frame=14, frameRadius=24, rounding=24); p.write_text(json.dumps(c))
    time.sleep(3)


def main():
    up()
    bad = 0
    try:
        for t in tests:
            if sys.argv[1:] and t.__name__ not in sys.argv[1:]:
                continue
            try: t(); print("ok  ", t.__name__)
            except Exception as e: bad += 1; print("FAIL", t.__name__, repr(e))
        errs = [l for l in box("log", NAME).splitlines() if "TypeError" in l or "ReferenceError" in l or "/light/" in l]
        if errs: bad += 1; print("FAIL qml warnings", errs[:5])
    finally:
        box("down", NAME)
    sys.exit(bool(bad))


main()
