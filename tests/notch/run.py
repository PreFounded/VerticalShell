#!/usr/bin/env python3
"""End-to-end tests for the notch: the real shell in a hidden nested Hyprland (sandbox.sh), driven
over IPC and D-Bus, checked by its own state and by the pixels it puts on screen.
    tests/notch/run.py            rules + end to end
    tests/notch/run.py --keep     leave the sandbox running afterwards (name: test)
    RENDER=hardware SIZE=1536x864 tests/notch/run.py      the GPU path, another screen size
"""
import colorsys
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from PIL import Image

HERE = Path(__file__).resolve().parent
BOX = str(HERE / "sandbox.sh")
NAME = os.environ.get("BST_NAME", "test")     # run groups side by side: BST_NAME=a run.py test_x test_y
ROOT = Path(f"/tmp/bst-{NAME}")
SIZE = os.environ.get("SIZE", "1360x768")  # 768p-class default window; override with SIZE=1920x1080
W, H = map(int, SIZE.split("x"))
SOFT = os.environ.get("RENDER", "software") == "software"      # RENDER=hardware for the GPU path
FRAME = 8                                                      # Theme.frame's default
PILL_H = FRAME + 30
results = []
ENV = {**os.environ, "SNAPSHOT": "1", "SIZE": SIZE}


def box(*a, check=True, **kw):
    r = subprocess.run([BOX, *a], capture_output=True, text=True, timeout=40, **kw)
    if check and r.returncode:
        raise RuntimeError(f"{a}: {r.stdout}{r.stderr}")
    return r.stdout.strip()


def ipc(*a, on=NAME):
    return box("ipc", on, *a)


def state():
    return json.loads(ipc("notch", "state"))


def demo(n):
    ipc("notch", "demo", n)


def wait(cond, secs=3.0, what=""):
    end = time.time() + secs
    s = state()
    while time.time() < end:
        s = state()
        if cond(s):
            return s
        time.sleep(0.04)
    raise AssertionError(f"timed out waiting for {what or 'condition'}: {s}")


def shown(kind, secs=2.0):
    return wait(lambda s: s["mode"] == "swell" and s["kind"] == kind and s["reveal"] > 0.99 and s["settled"], secs, kind)


def dark(secs=9.0):
    return wait(lambda s: s["mode"] == "tucked" and not s["lit"] and s["settled"], secs, "a dark tucked notch")


def shot(on=NAME):
    with tempfile.NamedTemporaryFile(suffix=".png") as f:
        box("shot", on, f.name, "-g", f"0,0 {W}x120")
        return Image.open(f.name).convert("RGB").copy()


def lip(s, img=None, dx=0):
    """colour of the light in the middle of the notch's lower edge: (hue 0..360, saturation, value)"""
    img = img or shot()
    px = max((img.getpixel((W // 2 + dx, s["h"] - k)) for k in (1, 2)), key=max)
    h, sat, v = colorsys.rgb_to_hsv(*[c / 255 for c in px])
    return h * 360, sat, v


def hue_near(a, b, tol=22):
    return abs((a - b + 180) % 360 - 180) <= tol


def test(fn):
    results.append(fn)
    return fn


def config(**notch):
    p = ROOT / "home/.config/verticalshell/config.json"
    c = json.loads((HERE / "config.json").read_text())
    c["theme"].update(notch.pop("theme", {}))
    c["notch"] = notch
    p.write_text(json.dumps(c))
    time.sleep(0.5)


# ------------------------------------------------------------------------------ tests
@test
def idle_notch_is_plain_black():
    s = dark()
    assert s["energy"] == 0
    img = shot()
    # the sliver and the strip right under it: black, then wallpaper, no light in between
    assert max(img.getpixel((W // 2, s["h"] - 2))) <= 3
    under, below = img.getpixel((W // 2, s["h"] + 3)), img.getpixel((W // 2, s["h"] + 14))
    assert all(abs(a - b) < 24 for a, b in zip(under, below)), (under, below)


@test
def every_activity_arrives_in_its_colour():
    for name, kind, tint, hue in [
        ("focus", "state", "focus", 241), ("charge", "state", "green", 135), ("low", "state", "red", 3),
        ("micoff", "state", "red", 3), ("micon", "state", "orange", 37), ("laboff", "state", "red", 3),
        ("labon", "state", "green", 135), ("output", "state", "text", None), ("volume", "osd", "text", None),
        ("mute", "osd", "red", 3), ("critical", "critical", "red", 3), ("claude", "claude", "claude", 15),
        ("media", "media", "art", None), ("notebook", "notebook", "wall", None)]:
        dark()
        demo(name)
        s = shown(kind)
        assert s["tint"] == tint, (name, s)
        assert 170 <= s["w"] <= 470 and s["h"] == PILL_H, (name, s)
        time.sleep(0.75)     # the sweep has passed
        h, sat, v = lip(state())
        assert v > 0.12, (name, "no light on the edge", v)
        if hue is not None:
            assert sat > 0.3 and hue_near(h, hue), (name, h, sat, v)


@test
def colour_sweeps_from_the_leading_side():
    if SOFT:
        return "skipped: the software renderer crosses the colours over instead"
    slow = NAME + "slow"
    box("up", slow, env={**ENV, "SCALE_TIME": "0.12"})
    try:
        time.sleep(3)
        ipc("notch", "demo", "critical", on=slow)
        order = []
        for _ in range(40):
            s, img = json.loads(ipc("notch", "state", on=slow)), shot(slow)
            red = lambda dx: (lambda p: p[0] - p[2])(max((img.getpixel((W // 2 + dx, y)) for y in range(FRAME + 6, PILL_H + 6)),
                                                         key=lambda p: p[0] - p[2]))
            for side, dx in (("left", -45), ("right", 45)):
                if side not in order and red(dx) > 70:
                    order.append(side)
            if len(order) == 2:
                break
        assert order == ["left", "right"], order
    finally:
        box("down", slow)


@test
def same_state_updates_in_place():
    dark()
    demo("focus")
    a = shown("state")
    demo("focusoff")
    for _ in range(8):
        s = state()
        assert s["mode"] == "swell" and s["reveal"] > 0.99 and s["key"] == a["key"], s
    assert wait(lambda s: s["tint"] == "text", 1)["text"] == "Focus Off"


@test
def handing_over_never_blinks():
    dark()
    demo("volume")
    shown("osd")
    demo("output")
    for _ in range(12):
        s = state()
        assert s["mode"] == "swell" and s["reveal"] > 0.9 and s["h"] >= PILL_H - 4, s
    assert shown("state")["text"] == "Wireless headphones"


@test
def important_things_are_not_cut_short():
    dark()
    demo("critical")
    shown("critical")
    demo("volume")
    demo("media")
    time.sleep(0.2)
    assert state()["kind"] == "critical"
    dark()
    demo("focus")
    shown("state")
    demo("volume")           # the knob answers at once
    assert shown("osd")


@test
def end_stop_gives_a_little():
    dark()
    demo("volume")
    w = shown("osd")["w"]
    demo("volumemax")
    widest = max(state()["w"] for _ in range(14))
    assert widest >= w + 3, (w, widest)
    assert wait(lambda s: s["settled"], 2)["w"] == w


@test
def timer_drains_the_rim():
    dark()
    ipc("chrono", "start", "8s tea")
    a = shown("chrono")
    assert a["tint"] == "orange"
    time.sleep(3)
    b = state()
    assert b["charge"] < a["charge"] - 0.2, (a["charge"], b["charge"])
    ipc("chrono", "pause")
    assert wait(lambda s: s["tint"] == "text", 1)["energy"] < 0.5
    ipc("chrono", "pause")
    r = shown("chronoRinging", 8)
    assert r["tint"] == "orange" and r["charge"] == 1
    ipc("chrono", "clear")
    dark()


@test
def focus_switch_speaks_for_itself():
    dark()
    ipc("bar", "dnd")
    s = shown("state")
    assert (s["key"], s["text"], s["tint"]) == ("state:focus", "Focus On", "focus")
    ipc("bar", "dnd")
    assert wait(lambda s: s["text"] == "Focus Off", 1)
    dark()


@test
def waiting_agent_leaves_a_light_on():
    dark()
    box("run", NAME, "notify-send", "-a", "kitty", "Claude Code", "Claude is waiting for your input")
    shown("claude", 4)
    s = wait(lambda s: s["mode"] == "tucked" and s["settled"], 8, "tucked")
    assert s["lit"] and s["tint"] == "claude" and 0 < s["energy"] < 0.7, s
    # answered (its notification goes away) = dark again
    box("run", NAME, "gdbus", "call", "--session", "--dest", "org.freedesktop.Notifications", "--object-path",
        "/org/freedesktop/Notifications", "--method", "org.freedesktop.Notifications.CloseNotification", "1")
    for i in range(2, 6):
        box("run", NAME, "gdbus", "call", "--session", "--dest", "org.freedesktop.Notifications", "--object-path",
            "/org/freedesktop/Notifications", "--method", "org.freedesktop.Notifications.CloseNotification", str(i), check=False)
    dark()


@test
def new_track_shows_cover_colour_once():
    dark()
    art = ROOT / "cover.png"
    Image.new("RGB", (64, 64), (20, 160, 90)).save(art)
    p = subprocess.Popen([BOX, "run", NAME, sys.executable, "-I", str(HERE / "fake_player.py"),
                          "Example Song (Official Video)", "Example Artist - Topic", f"file://{art}"], stdin=subprocess.PIPE, text=True)
    try:
        s = shown("media", 6)
        assert s["text"] == "Example Song", s
        time.sleep(0.8)
        h, sat, _ = lip(state())
        assert sat > 0.3 and hue_near(h, 150, 25), (h, sat)
        dark()
        p.stdin.write("Example Song (Official Video)|Example Artist - Topic\n")      # same track, new metadata push
        p.stdin.flush()
        time.sleep(1.2)
        assert state()["mode"] == "tucked"
        ipc("bar", "dnd")                                                   # focus: no track pills
        time.sleep(3)
        p.stdin.write("Wait|Example Artist\n")
        p.stdin.flush()
        time.sleep(1.2)
        assert state()["kind"] != "media" or state()["mode"] == "tucked"
        ipc("bar", "dnd")
        time.sleep(3)
    finally:
        p.stdin.close()
        p.wait(5)
    dark()


@test
def cards_open_and_close_dark():
    for target, mode in (("chrono", "chrono"), ("todo", "todo")):
        dark()
        ipc(target, "toggle")
        s = wait(lambda s: s["mode"] == mode and s["settled"] and s["h"] > 100, 3, mode)
        time.sleep(0.4)
        assert not state()["lit"], "a card must not keep an outline"
        ipc(target, "toggle")
    dark()


@test
def hovering_a_pill_lifts_it():
    dark()
    demo("claude")
    w = shown("claude")["w"]
    box("hc", NAME, "dispatch", f"hl.dsp.cursor.move({{ x = {W // 2}, y = {FRAME + 18} }})")
    box("hc", NAME, "dispatch", f"hl.dsp.cursor.move({{ x = {W // 2 + 1}, y = {FRAME + 19} }})")
    try:
        wait(lambda s: s["w"] == w + 8 and s["settled"], 0.6, "lift")
    finally:
        box("hc", NAME, "dispatch", f"hl.dsp.cursor.move({{ x = {W // 2}, y = {H - 120} }})")
    dark()


@test
def fullscreen_stays_clear():
    dark()
    k = subprocess.Popen([BOX, "run", NAME, "kitty", "-c", "NONE", "-o", "confirm_os_window_close=0", "sleep", "60"], stderr=subprocess.DEVNULL)
    try:
        for _ in range(60):
            if "class: kitty" in box("hc", NAME, "clients"):
                break
            time.sleep(0.1)
        box("hc", NAME, "dispatch", 'hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle" })')
        time.sleep(1.0)
        demo("critical")
        time.sleep(0.8)
        s = state()
        assert s["mode"] == "tucked" and not s["lit"], s
    finally:
        box("hc", NAME, "dispatch", 'hl.dsp.window.close({ window = "class:kitty" })')
        k.wait(10)
    time.sleep(0.6)
    # it was still current when the fullscreen window left: fine, but it must end dark
    dark()


@test
def settings_are_respected():
    config(glow=0, states=False)
    try:
        dark()
        demo("critical")
        assert not shown("critical")["lit"]
        dark()
        demo("focus")
        time.sleep(0.4)
        assert state()["mode"] == "tucked"
        config(theme={"reducedMotion": True})
        demo("critical")
        time.sleep(0.12)
        s = state()
        assert s["h"] == PILL_H and s["settled"] and s["reveal"] == 1, s
    finally:
        config()
    dark()


@test
def storm_of_events_ends_dark():
    for i in range(40):
        demo(["focus", "volume", "output", "focusoff", "mute", "charge", "media", "volumemax"][i % 8])
    dark(8)


@test
def idle_costs_nothing():
    dark()
    time.sleep(1.5)
    pid = (ROOT / "verticalshell.pid").read_text().strip()

    def ticks():
        f = Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()
        return int(f[11]) + int(f[12])
    a = ticks()
    time.sleep(8)
    pct = (ticks() - a) / os.sysconf("SC_CLK_TCK") / 8 * 100
    print(f"      idle CPU {pct:.2f}%")
    assert pct < 1.0, pct


@test
def log_is_clean():
    # Session noise, plus an optional local helper from commands.haven.
    noise = r"pipewire|PulseAudio|portal|FileViewOperation|dropped operation|textinput|dbus.properties|ServiceUnknown|not activatable|local/bin/haven"
    bad = [l for l in box("log", NAME).splitlines() if re.search(r"WARN|ERROR", l) and not re.search(noise, l, re.I)]
    assert not bad, "\n".join(bad[:10])


# ------------------------------------------------------------------------------ main
def main():
    r = subprocess.run(["/usr/lib/qt6/bin/qmltestrunner", "-input", str(HERE / "tst_notch.qml")],
                       env={**os.environ, "QT_QPA_PLATFORM": "offscreen"}, capture_output=True, text=True)
    print(next((l for l in r.stdout.splitlines() if l.startswith("Totals")), r.stdout[-400:]))
    failed = int(r.returncode != 0)
    only = [a for a in sys.argv[1:] if not a.startswith("--")]
    box("up", NAME, env=ENV)
    config()
    wait(lambda s: "mode" in s, 20, "the bar to start")
    time.sleep(3)           # Status.armed
    try:
        for fn in results:
            if only and fn.__name__ not in only:
                continue
            t = time.time()
            try:
                note = fn()
                print(f"PASS  {fn.__name__}  ({time.time() - t:.1f}s)" + (f"  {note}" if note else ""), flush=True)
            except Exception as e:  # noqa: BLE001 - report and go on
                failed += 1
                print(f"FAIL  {fn.__name__}: {type(e).__name__} {e}", flush=True)
    finally:
        if "--keep" not in sys.argv:
            box("down", NAME)
    print("all good" if not failed else f"{failed} failed")
    return failed


if __name__ == "__main__":
    sys.exit(main())
