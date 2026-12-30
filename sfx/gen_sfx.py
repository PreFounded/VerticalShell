#!/usr/bin/env python3
"""Generate VerticalShell's UI sounds: 16-bit mono 44.1 kHz, peak about -18 dBFS. stdlib only."""
import math
import random
import struct
import sys
import wave
from pathlib import Path

SR = 44100
PEAK = 10 ** (-18 / 20)  # -18 dBFS
OUT = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent
OUT.mkdir(parents=True, exist_ok=True)


def write(name, samples, peak_db=None, fade=0.004):
    m = max(1e-9, max(abs(s) for s in samples))
    k = (PEAK if peak_db is None else 10 ** (peak_db / 20)) / m
    # 4 ms fade in/out so nothing clicks (notebook thocks use a shorter one to keep the click)
    f = int(fade * SR)
    n = len(samples)
    data = bytearray()
    for i, s in enumerate(samples):
        g = min(1.0, i / f, (n - 1 - i) / f) if f else 1.0
        data += struct.pack("<h", int(max(-1, min(1, s * k * g)) * 32767))
    with wave.open(str(OUT / f"{name}.wav"), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(bytes(data))


def blip(dur, f0, f1):
    n = int(dur * SR)
    out, ph = [], 0.0
    for i in range(n):
        t = i / n
        f = f0 * (f1 / f0) ** t          # exponential glide
        ph += 2 * math.pi * f / SR
        env = math.sin(math.pi * min(1, t * 1.6)) ** 2 if t < 0.3 else math.exp(-(t - 0.3) * 7)
        out.append(env * (math.sin(ph) + 0.25 * math.sin(2 * ph)))
    return out


def tone(dur, f, decay=5.0, attack=0.006):
    n = int(dur * SR)
    out = []
    for i in range(n):
        t = i / SR
        env = min(1, t / attack) * math.exp(-t * decay)
        out.append(env * (math.sin(2 * math.pi * f * t) + 0.3 * math.sin(4 * math.pi * f * t) * math.exp(-t * 8)
                          + 0.12 * math.sin(6 * math.pi * f * t) * math.exp(-t * 12)))
    return out


def seq(notes, total):
    out = [0.0] * int(total * SR)
    for start, dur, f, decay in notes:
        s = tone(dur, f, decay)
        o = int(start * SR)
        for i, v in enumerate(s):
            if o + i < len(out):
                out[o + i] += v
    return out


def whoosh(dur, rising):
    random.seed(7 if rising else 11)
    n = int(dur * SR)
    out, lp, bp_lo = [], 0.0, 0.0
    for i in range(n):
        t = i / n
        # cutoff sweeps up (in) or down (out); one-pole low-pass minus a slower one = soft band
        c = 0.02 + 0.10 * (t if rising else 1 - t)
        x = random.uniform(-1, 1)
        lp += c * (x - lp)
        bp_lo += 0.004 * (lp - bp_lo)
        env = math.sin(math.pi * t) ** 1.5
        out.append((lp - bp_lo) * env)
    return out


def tick(dur=0.04):
    random.seed(3)
    n = int(dur * SR)
    out, lp = [], 0.0
    for i in range(n):
        t = i / SR
        lp += 0.25 * (random.uniform(-1, 1) - lp)
        out.append(math.exp(-t * 140) * (0.6 * lp + 0.4 * math.sin(2 * math.pi * 1800 * t)))
    return out


def book_thud(dur=0.32):
    """A closed hardcover landing: a low body thump plus a short papery knock."""
    random.seed(21)
    n = int(dur * SR)
    out, ph, lp, lp2 = [], 0.0, 0.0, 0.0
    for i in range(n):
        t = i / SR
        f = 48 + 60 * math.exp(-t * 30)          # pitch drops as the board settles
        ph += 2 * math.pi * f / SR
        body = math.sin(ph) * math.exp(-t * 16)
        x = random.uniform(-1, 1)
        lp += 0.18 * (x - lp)
        lp2 += 0.05 * (lp - lp2)
        knock = (lp - lp2) * math.exp(-t * 55) * 1.6
        out.append(body + knock)
    return out


def book_open(dur=0.5):
    """The cover swinging over: a slow air swell with a soft leathery creak in it."""
    random.seed(33)
    n = int(dur * SR)
    out, lp, lo = [], 0.0, 0.0
    for i in range(n):
        u = i / n
        c = 0.015 + 0.05 * math.sin(math.pi * u)
        lp += c * (random.uniform(-1, 1) - lp)
        lo += 0.003 * (lp - lo)
        air = (lp - lo) * math.sin(math.pi * u) ** 1.2
        # creak: a few rough grains of a low tone near the start
        t = i / SR
        cr = 0.0
        if t < 0.16:
            g = 0.5 + 0.5 * math.sin(2 * math.pi * 38 * t)
            cr = 0.22 * math.sin(2 * math.pi * 210 * t + 3 * math.sin(2 * math.pi * 17 * t)) * g * math.sin(math.pi * t / 0.16)
        out.append(air * 2.2 + cr)
    return out


def page_flip(dur=0.34):
    """Paper turning: a bright fluttery swish that rises and falls, ending in a soft lay-down."""
    random.seed(45)
    n = int(dur * SR)
    out, lp, lo = [], 0.0, 0.0
    for i in range(n):
        u = i / n
        t = i / SR
        c = 0.10 + 0.25 * math.sin(math.pi * min(1.0, u * 1.3))
        lp += c * (random.uniform(-1, 1) - lp)
        lo += 0.02 * (lp - lo)
        flutter = 0.65 + 0.35 * math.sin(2 * math.pi * (24 + 30 * u) * t)
        env = math.sin(math.pi * u) ** 1.6
        land = math.exp(-max(0.0, t - dur * 0.82) * 90) * (1 if t > dur * 0.82 else 0) * 0.5
        out.append((lp - lo) * flutter * env + (lp - lo) * land)
    return out


def thock(dur, f, decay=55.0, click=0.3, seed=1, drop=0.22, case=0.25, partial=0.35,
          clickf=0.28, lp=0.45, paper=0.0, sub=0.0):
    """A soft keyboard / wooden-desk thock: a short low-mid body with a quick pitch settle, a dull
    'case' knock, a tiny band-limited click on top (no harsh highs), all rounded by a low-pass.
    paper adds a dry rustle tick (eraser), sub adds a low thump under it."""
    rng = random.Random(seed)
    n = int(dur * SR)
    out, ph, ph2 = [], 0.0, 0.0
    c1 = ca = cb = pl = pb = fl = 0.0
    for i in range(n):
        t = i / SR
        fi = f * (1 + drop * math.exp(-t * 70))
        ph += 2 * math.pi * fi / SR
        ph2 += 2 * math.pi * fi * 2.31 / SR
        body = math.sin(ph) * math.exp(-t * decay) + partial * math.sin(ph2) * math.exp(-t * decay * 2.2)
        if sub:
            body += sub * math.sin(2 * math.pi * f * 0.5 * t) * math.exp(-t * decay * 0.7)
        x = rng.uniform(-1, 1)
        c1 += 0.06 * (x - c1)
        kn = c1 * math.exp(-t * decay * 0.9) * case * 3.0
        x2 = rng.uniform(-1, 1)
        ca += clickf * (x2 - ca)
        cb += 0.05 * (ca - cb)
        ck = (ca - cb) * math.exp(-t * 850) * click * 2.0
        pp = 0.0
        if paper:
            x3 = rng.uniform(-1, 1)
            pl += 0.30 * (x3 - pl)
            pb += 0.06 * (pl - pb)
            pp = (pl - pb) * math.exp(-t * 260) * paper * 2.0
        v = body + kn + ck + pp
        fl += lp * (v - fl)
        out.append(fl)
    return out


def mix(parts, total):
    out = [0.0] * int(total * SR)
    for start, s, g in parts:
        o = int(start * SR)
        for i, v in enumerate(s):
            if o + i < len(out):
                out[o + i] += v * g
    return out


def nb(name, samples, db):
    write(name, samples, db, fade=0.0007)


def notebook_sounds():
    R = random.Random(404)

    def jit(base, k, spread=0.06):
        return base * (1 + spread * (-1 + 2 * ((k * 0.6180339887) % 1.0)))

    # pen: down is a soft low thock, up is lighter and shorter
    for k in range(1, 5):
        nb(f"nb_pen_down_{k}", thock(0.12, jit(205, k, 0.12), decay=44, click=0.32, seed=100 + k), -22)
    for k in range(1, 4):
        nb(f"nb_pen_up_{k}", thock(0.075, jit(285, k, 0.10), decay=78, click=0.22, seed=110 + k, case=0.18), -27)
    # highlighter: softer and duller (less click, more low-pass)
    for k in range(1, 4):
        nb(f"nb_hl_down_{k}", thock(0.13, jit(170, k, 0.10), decay=40, click=0.10, seed=120 + k, lp=0.30, case=0.3), -24)
    for k in range(1, 3):
        nb(f"nb_hl_up_{k}", thock(0.08, jit(235, k, 0.10), decay=70, click=0.07, seed=130 + k, lp=0.28), -29)
    # eraser: papery tick-thock per stroke removed
    for k in range(1, 5):
        nb(f"nb_erase_{k}", thock(0.07, jit(330, k, 0.15), decay=95, click=0.12, seed=140 + k, paper=0.5, case=0.2, lp=0.5), -27)
    # tool switch: one thock per tool class, pitch stepping up the pill (pen .. select)
    for i in range(6):
        f = 175 * 2 ** (i * 0.085)
        for k in range(1, 3):
            nb(f"nb_tool_{i}_{k}", thock(0.11, jit(f, k, 0.03), decay=50, click=0.26, seed=200 + i * 3 + k), -23)
    # colour 1-5: small high-ish tick-thock, rising with the index
    for i in range(5):
        f = 290 * 2 ** (i * 0.105)
        for k in range(1, 3):
            nb(f"nb_color_{i}_{k}", thock(0.075, jit(f, k, 0.02), decay=82, click=0.34, seed=300 + i * 3 + k, clickf=0.34), -26)
    # size step: small = higher, big = lower
    for i in range(5):
        f = 360 * 2 ** (-i * 0.20)
        for k in range(1, 3):
            nb(f"nb_size_{i}_{k}", thock(0.10 + 0.012 * i, jit(f, k, 0.02), decay=60 - i * 4, click=0.2, seed=400 + i * 3 + k), -24)
    # typing: light keyboard thocks, deeper for space / enter / backspace
    for k in range(1, 6):
        nb(f"nb_key_{k}", thock(0.07, jit(250, k, 0.18), decay=85, click=0.30, seed=500 + k, case=0.2), -28)
    for k in range(1, 4):
        nb(f"nb_key_deep_{k}", thock(0.11, jit(158, k, 0.10), decay=50, click=0.2, seed=520 + k, case=0.3), -24)
    # placing a text block
    for k in range(1, 3):
        nb(f"nb_place_{k}", thock(0.10, jit(215, k, 0.06), decay=55, click=0.25, seed=540 + k), -25)
    # image / screenshot arrives: a heavier, rounder thump (not the book thud)
    for k in range(1, 3):
        nb(f"nb_thump_{k}", thock(0.30, jit(118, k, 0.06), decay=24, click=0.12, seed=560 + k, drop=0.5,
                                  case=0.5, partial=0.2, lp=0.22, sub=0.5), -20)
    # delete: short, dull
    for k in range(1, 3):
        nb(f"nb_del_{k}", thock(0.08, jit(135, k, 0.06), decay=85, click=0.04, seed=580 + k, lp=0.24, case=0.35), -25)
    # undo: down two-tone, redo: up two-tone
    for k in range(1, 3):
        hi, lo = jit(310, k, 0.04), jit(225, k, 0.04)
        nb(f"nb_undo_{k}", mix([(0, thock(0.07, hi, decay=85, click=0.25, seed=600 + k), 1.0),
                                (0.05, thock(0.09, lo, decay=65, click=0.12, seed=610 + k), 1.0)], 0.15), -25)
        nb(f"nb_redo_{k}", mix([(0, thock(0.07, lo, decay=85, click=0.25, seed=620 + k), 1.0),
                                (0.05, thock(0.09, hi, decay=65, click=0.12, seed=630 + k), 1.0)], 0.15), -25)
    # arrow commit / select drop: light
    for k in range(1, 3):
        nb(f"nb_arrow_{k}", thock(0.085, jit(265, k, 0.05), decay=70, click=0.22, seed=640 + k), -26)
        nb(f"nb_drop_{k}", thock(0.09, jit(195, k, 0.05), decay=62, click=0.16, seed=650 + k, lp=0.35), -26)


def band(dur, seed, lo, hi, env, grain=0.0, gain=1.0):
    """Filtered-noise body: two cascaded one-pole low-passes at hi(u) minus a slower one at lo(u), so
    it is a soft, rounded band (no hiss). env(u) shapes it, grain adds slow friction flutter."""
    rng = random.Random(seed)
    n = int(dur * SR)
    out = []
    a = b = lo_ = g = 0.0
    for i in range(n):
        u = i / n
        x = rng.uniform(-1, 1)
        c = hi(u)
        a += c * (x - a)
        b += c * (a - b)
        lo_ += lo(u) * (b - lo_)
        if grain:
            g += 0.01 * (rng.uniform(-1, 1) - g)
        out.append((b - lo_) * env(u) * (1 + grain * g * 12) * gain)
    return out


def sine_drop(dur, f0, f1, decay, rate=40.0, att=0.002, harm=0.0):
    """A low sine that settles from f0 to f1 (rate = how fast), exponential decay."""
    n = int(dur * SR)
    out, ph = [], 0.0
    for i in range(n):
        t = i / SR
        f = f1 + (f0 - f1) * math.exp(-t * rate)
        ph += 2 * math.pi * f / SR
        env = min(1.0, t / att) * math.exp(-t * decay)
        out.append(env * (math.sin(ph) + harm * math.sin(2 * ph + 0.6) * math.exp(-t * 10)))
    return out


def crackle(dur, seed, rate, decay=900.0, lp=0.22, gain=1.0, shape=lambda u: 1.0):
    """Sparse soft paper ticks (band-limited noise grains) scattered over dur."""
    rng = random.Random(seed)
    n = int(dur * SR)
    out = [0.0] * n
    for i in range(n):
        u = i / n
        if rng.random() < rate * shape(u) / SR:
            amp = rng.uniform(0.3, 1.0) * gain
            lp1 = lp2 = 0.0
            for j in range(int(0.012 * SR)):
                if i + j >= n:
                    break
                lp1 += lp * (rng.uniform(-1, 1) - lp1)
                lp2 += 0.05 * (lp1 - lp2)
                out[i + j] += (lp1 - lp2) * amp * math.exp(-j / SR * decay) * 2.0
    return out


def soften(samples, c):
    out, y = [], 0.0
    for v in samples:
        y += c * (v - y)
        out.append(y)
    return out


def bs(name, samples, db, fade=0.006):
    write(name, samples, db, fade=fade)


def book_sounds():
    """The notebook launch / close sequence, beat by beat. Same family as the thocks: low, rounded,
    soft highs. Levels: landing thud loudest (-19), everything else -24 .. -31."""
    sm = lambda x: x * x * (3 - 2 * x)
    # 1. mouth: the notch unlatches into a wide thin mouth. low rounded swell, faint sub, no tone sweep
    n = int(0.46 * SR)
    sw = band(0.46, 801, lambda u: 0.004, lambda u: 0.05 + 0.04 * u, lambda u: math.sin(math.pi * min(1, u * 1.25)) ** 2.2, gain=3.0)
    sub = sine_drop(0.46, 70, 56, 6.5, rate=9, att=0.09)
    latch = thock(0.07, 150, decay=70, click=0.05, seed=802, lp=0.2, case=0.4)
    bs("nb_mouth", mix([(0, sw, 0.8), (0, sub, 0.9), (0.20, latch, 0.45)], 0.46), -27, fade=0.02)
    # 2. slide: book leaves the lip. cloth/leather on wood (low-mid friction) + short airy paper-stack whoosh,
    # rising with the emerge velocity. 3 variants (length, grain, brightness)
    for k, (d, sd, br) in enumerate([(0.40, 811, 1.0), (0.34, 812, 1.15), (0.46, 813, 0.88)], 1):
        fr = band(d, sd, lambda u: 0.006, lambda u: (0.03 + 0.035 * u) * br, lambda u: sm(min(1, u * 5)) * (1 - u) ** 1.3, grain=0.5, gain=2.2)
        ar = band(d, sd + 20, lambda u: 0.05, lambda u: (0.12 + 0.18 * u) * br, lambda u: math.sin(math.pi * u ** 0.8) ** 2 * 0.5, gain=2.4)
        bs(f"nb_slide_{k}", mix([(0, fr, 1.0), (0.02, ar, 0.55)], d + 0.03), -27, fade=0.008)
    # 3. land: weighty soft thud on a wooden desk. 70-110 Hz body, quick decay, tiny felt top, small settle bounce
    def land_hit(f, seed):
        body = sine_drop(0.34, f * 1.35, f, 19, rate=38, att=0.0015, harm=0.25)
        sub = sine_drop(0.34, f * 0.62, f * 0.55, 15, rate=20, att=0.003)
        felt = band(0.1, seed, lambda u: 0.02, lambda u: 0.14, lambda u: math.exp(-u * 26), gain=3.0)
        wood = thock(0.16, f * 1.7, decay=34, click=0.0, seed=seed + 1, lp=0.16, case=0.5, partial=0.2)
        return mix([(0, body, 1.0), (0, sub, 0.7), (0, felt, 0.22), (0, wood, 0.35)], 0.34)
    bs("nb_land", mix([(0, land_hit(92, 821), 1.0), (0.125, land_hit(86, 825), 0.30)], 0.42), -19, fade=0.0015)
    # 4. seat: the notch tucks away: a quiet soft click-seat
    bs("nb_seat", mix([(0, thock(0.06, 235, decay=85, click=0.12, seed=831, lp=0.26, case=0.3), 1.0),
                       (0.02, sine_drop(0.08, 120, 100, 50, rate=30), 0.4)], 0.09), -31, fade=0.001)
    # 5. cover swings open: soft air swell as it lifts, then a thick 'fwump' of the board falling open,
    # with a faint spine flex (low band tick) just after
    sw = band(0.30, 841, lambda u: 0.008, lambda u: 0.03 + 0.05 * u, lambda u: math.sin(math.pi * u) ** 1.4, grain=0.4, gain=2.0)
    fw = sine_drop(0.36, 105, 64, 14, rate=26, att=0.012, harm=0.2)
    fw2 = band(0.18, 842, lambda u: 0.01, lambda u: 0.08, lambda u: math.sin(math.pi * min(1, u * 1.5)) ** 2 * math.exp(-u * 5), gain=3.2)
    spine = band(0.12, 843, lambda u: 0.02, lambda u: 0.07, lambda u: math.sin(math.pi * u) ** 2, gain=2.0)
    bs("nb_cover_open", mix([(0, sw, 0.55), (0.17, fw, 1.0), (0.17, fw2, 0.5), (0.27, spine, 0.35)], 0.58), -23, fade=0.01)
    # 6. first page curls over: crisp but soft paper turn, then a short rustle tail
    d = 0.52
    cu = band(d, 851, lambda u: 0.03, lambda u: 0.10 + 0.14 * math.sin(math.pi * min(1, u * 1.4)),
              lambda u: (math.sin(math.pi * min(1, u / 0.62)) ** 1.6 if u < 0.62 else 0.0), grain=0.9, gain=2.4)
    rt = crackle(d, 852, 260, lp=0.2, gain=0.9, shape=lambda u: 0.0 if u < 0.45 else math.exp(-(u - 0.45) * 7))
    lay = thock(0.06, 190, decay=80, click=0.05, seed=853, lp=0.22, case=0.3)
    bs("nb_page_first", mix([(0, cu, 1.0), (0, rt, 0.9), (0.30, lay, 0.35)], d), -26, fade=0.008)
    # 7. ribbon flick (cheap): a barely there silky puff
    bs("nb_ribbon", band(0.16, 861, lambda u: 0.04, lambda u: 0.2, lambda u: math.sin(math.pi * u) ** 2, gain=2.0), -37, fade=0.01)
    # page flips: lift tick, curl swish, soft settle. Forward and back are different swishes
    for k, (d, sd, f, fw) in enumerate([(0.34, 871, 205, 26), (0.30, 872, 225, 32), (0.38, 873, 190, 22)], 1):
        lift = crackle(0.06, sd + 5, 600, gain=1.0, shape=lambda u: 1.0 - u)
        sw = band(d, sd, lambda u: 0.03, lambda u: 0.07 + 0.2 * math.sin(math.pi * min(1, u * 1.2)),
                  lambda u: math.sin(math.pi * u) ** 1.6, grain=0.8, gain=2.6)
        tail = crackle(d, sd + 9, 160, gain=0.6, shape=lambda u: 0.0 if u < 0.6 else 1.0)
        st = thock(0.06, f, decay=75, click=0.04, seed=sd + 11, lp=0.24, case=0.3)
        bs(f"nb_flip_{k}", mix([(0, lift, 0.7), (0.02, sw, 1.0), (0, tail, 0.5), (d * 0.8, st, 0.35)], d + 0.04), -27 + k * 0.0, fade=0.006)
        # back (previous day): the swish sweeps the other way (bright first, closing duller)
        sw = band(d, sd + 100, lambda u: 0.03, lambda u: 0.07 + 0.2 * math.sin(math.pi * min(1, (1 - u) * 1.2 + 0.0)),
                  lambda u: math.sin(math.pi * u) ** 1.6, grain=0.8, gain=2.6)
        bs(f"nb_flipb_{k}", mix([(0, lift, 0.7), (0.02, sw, 1.0), (0, tail, 0.5), (d * 0.8, st, 0.35)], d + 0.04), -27, fade=0.006)
    # bump: nothing that way: a dull soft tap
    bs("nb_bump", thock(0.10, 112, decay=58, click=0.02, seed=881, lp=0.2, case=0.45, partial=0.15), -27, fade=0.002)
    # close: cover shuts: soft thump with a short air puff
    puff = band(0.14, 891, lambda u: 0.01, lambda u: 0.07, lambda u: math.exp(-u * 6) * math.sin(math.pi * min(1, u * 8)), gain=3.0)
    th = sine_drop(0.3, 88, 62, 21, rate=30, att=0.002, harm=0.2)
    bs("nb_close_shut", mix([(0, puff, 0.5), (0.01, th, 1.0),
                             (0, thock(0.1, 130, decay=40, click=0.0, seed=892, lp=0.16, case=0.5), 0.4)], 0.32), -22, fade=0.002)
    # close: book lifts and flies up into the notch: the slide in reverse: airy, rising, ends quick
    d = 0.52
    fa = band(d, 901, lambda u: 0.01, lambda u: 0.04 + 0.14 * u, lambda u: (sm(min(1, u * 1.6)) ** 1.5) * (0.5 + 0.5 * u) * (1 - sm(max(0, (u - 0.88) / 0.12))), grain=0.4, gain=2.6)
    fb = band(d, 902, lambda u: 0.05, lambda u: 0.12 + 0.2 * u, lambda u: u ** 1.6 * (1 - sm(max(0, (u - 0.9) / 0.1))) * 0.5, gain=2.4)
    bs("nb_close_fly", mix([(0, fa, 1.0), (0, fb, 0.5)], d), -27, fade=0.008)
    # close: the notch swallows with a small bounce: a short low gulp / bloop and a tiny seat click
    n = int(0.26 * SR)
    gp, ph = [], 0.0
    for i in range(n):
        t = i / SR
        f = 78 + 70 * math.exp(-t * 22) + 14 * math.exp(-((t - 0.11) / 0.03) ** 2)   # dips, then a small bounce
        ph += 2 * math.pi * f / SR
        env = min(1.0, t / 0.006) * math.exp(-t * 15)
        gp.append(env * (math.sin(ph) + 0.18 * math.sin(2 * ph)))
    bs("nb_swallow", mix([(0, gp, 1.0), (0.0, soften(band(0.05, 911, lambda u: 0.02, lambda u: 0.12, lambda u: math.exp(-u * 6), gain=2.0), 0.5), 0.3),
                          (0.115, thock(0.06, 230, decay=85, click=0.1, seed=912, lp=0.26, case=0.3), 0.3)], 0.26), -25, fade=0.002)



def launcher_sounds():
    """Launcher chrysalis emergence sequence: organic, warm, tactile, clearly audible.
    Beat 1 (lc_bud): soft velvety stretch as the bud pushes out of the notch.
    Beat 2 (lc_pop): rounded liquid droplet pinch-off + silky low-mid wing-unfurl bloom.
    Close (lc_tuck): soft fold-in air slip -> muted dock thump as the notch swallows it."""
    # 0. lc_bud: soft organic push/swell out of the chrysalis (~160ms)
    bud_air = band(0.16, 891, lambda u: 0.012, lambda u: 0.06 + 0.10 * u,
                   lambda u: math.sin(math.pi * u) ** 1.6, gain=2.6)
    bud_sub = sine_drop(0.15, 82, 128, 12.0, rate=14.0, att=0.025, harm=0.14)
    bs("lc_bud", mix([(0.0, bud_air, 0.70), (0.0, bud_sub, 0.85)], 0.165), -19, fade=0.008)

    # 1. lc_pop: crisp rounded droplet detach + silky wing-unfurl bloom (~210ms)
    pop_drop = sine_drop(0.085, 190, 370, 38.0, rate=62.0, att=0.002, harm=0.22)
    pop_body = thock(0.105, 235, decay=40.0, click=0.14, seed=902, drop=0.24, case=0.40, partial=0.28, lp=0.34)
    wing_air = band(0.16, 903, lambda u: 0.025, lambda u: 0.12 + 0.14 * (1 - u),
                    lambda u: math.sin(math.pi * u) ** 1.4, gain=2.2)
    pop_settle = sine_drop(0.12, 140, 112, 24.0, rate=18.0, att=0.006, harm=0.12)
    bs("lc_pop", mix([
        (0.000, pop_drop, 1.00),
        (0.002, pop_body, 0.92),
        (0.018, wing_air, 0.45),
        (0.022, pop_settle, 0.48),
    ], 0.21), -14, fade=0.005)

    # 2. lc_tuck: soft fold-in air slip -> muted dock/gulp thump (~230ms)
    fold_air = band(0.13, 911, lambda u: 0.018, lambda u: 0.14 - 0.08 * u,
                    lambda u: math.sin(math.pi * u) ** 1.5, gain=2.4)
    gulp_drop = sine_drop(0.11, 250, 120, 30.0, rate=42.0, att=0.006, harm=0.16)
    dock = thock(0.10, 142, decay=44.0, click=0.08, seed=912, drop=0.22, case=0.45, partial=0.18, lp=0.26)
    bs("lc_tuck", mix([
        (0.000, fold_air, 0.60),
        (0.085, gulp_drop, 0.80),
        (0.115, dock, 1.00),
    ], 0.23), -16, fade=0.005)

    # 3. lc_tick_1..3: subtle damped felt/wood micro-ticks for arrow/Tab navigation
    for k, (f, sd) in enumerate([(225, 941), (245, 942), (210, 943)], 1):
        tk = thock(0.032, f, decay=115.0, click=0.18, seed=sd, drop=0.14, case=0.22, partial=0.20, lp=0.34)
        bs(f"lc_tick_{k}", tk, -22, fade=0.001)

    # 4. lc_chip: crisp mechanical keycap lock-in for prefix chips
    chip_body = thock(0.055, 320, decay=75.0, click=0.28, seed=951, drop=0.16, case=0.25, partial=0.25, lp=0.38)
    chip_ping = sine_drop(0.045, 420, 510, 65.0, rate=60.0, att=0.002, harm=0.12)
    bs("lc_chip", mix([(0.0, chip_body, 1.0), (0.006, chip_ping, 0.45)], 0.065), -18, fade=0.002)

    # 5. lc_go: solid warm physical confirmation thock + subtle upward bloom
    go_hit = thock(0.11, 195, decay=38.0, click=0.18, seed=961, drop=0.20, case=0.40, partial=0.28, lp=0.32)
    go_lift = sine_drop(0.12, 220, 330, 26.0, rate=34.0, att=0.008, harm=0.18)
    bs("lc_go", mix([(0.0, go_hit, 1.0), (0.015, go_lift, 0.60)], 0.165), -15, fade=0.004)

def chrono_sounds():
    """Chrono (timer & stopwatch) tactile thocks: warm mechanical crown clicks,
    damped felt pauses, crisp split clicks, and a warm wooden triple-knock cadence."""
    # 0. chrono_open: soft low-mid tactile notch open thock (~140ms, -16 dBFS)
    open_body = thock(0.12, 185, decay=36.0, click=0.14, seed=971, drop=0.22, case=0.42, partial=0.26, lp=0.32)
    open_lift = sine_drop(0.11, 130, 175, 24.0, rate=28.0, att=0.008, harm=0.14)
    bs("chrono_open", mix([(0.0, open_body, 1.0), (0.012, open_lift, 0.55)], 0.14), -16, fade=0.003)

    # 1. chrono_start: crisp mechanical stopwatch crown click + warm wood/case thock (~95ms, -15 dBFS)
    start_crown = thock(0.04, 420, decay=110.0, click=0.42, seed=972, drop=0.16, case=0.18, partial=0.30, clickf=0.42, lp=0.48)
    start_body = thock(0.09, 215, decay=44.0, click=0.16, seed=973, drop=0.22, case=0.40, partial=0.28, lp=0.34)
    bs("chrono_start", mix([(0.0, start_crown, 0.85), (0.004, start_body, 1.0)], 0.095), -15, fade=0.0015)

    # 2. chrono_pause: softer, slightly lower damped felt thock (~80ms, -17 dBFS)
    pause_body = thock(0.08, 162, decay=52.0, click=0.08, seed=974, drop=0.18, case=0.44, partial=0.16, lp=0.25)
    bs("chrono_pause", pause_body, -17, fade=0.002)

    # 3. chrono_lap_1..2: crisp high-mid mechanical split clicks (~45ms, -18 dBFS)
    for k, (f, sd) in enumerate([(360, 975), (395, 976)], 1):
        lap_ck = thock(0.045, f, decay=115.0, click=0.40, seed=sd, drop=0.15, case=0.18, partial=0.28, clickf=0.40, lp=0.48)
        bs(f"chrono_lap_{k}", lap_ck, -18, fade=0.001)

    # 4. chrono_done: distinctive warm tactile triple-thock / wooden knock cadence (~0.75s, -13 dBFS)
    done_parts = []
    for offset, f, sd, gain in [
        (0.00, 210, 981, 0.92),
        (0.16, 240, 982, 0.96),
        (0.34, 275, 983, 1.00),
    ]:
        knock = thock(0.18, f, decay=28.0, click=0.22, seed=sd, drop=0.20, case=0.46, partial=0.30, lp=0.36, sub=0.25)
        res = sine_drop(0.28, f * 1.04, f, 14.0, rate=32.0, att=0.003, harm=0.18)
        done_parts.append((offset, knock, gain))
        done_parts.append((offset + 0.003, res, gain * 0.58))
    bs("chrono_done", mix(done_parts, 0.75), -13, fade=0.003)

    # 5. chrono_dismiss: gentle muted settle thock (~105ms, -17 dBFS)
    dis_drop = sine_drop(0.095, 195, 118, 30.0, rate=36.0, att=0.005, harm=0.12)
    dis_body = thock(0.09, 148, decay=48.0, click=0.07, seed=985, drop=0.20, case=0.42, partial=0.16, lp=0.24)
    bs("chrono_dismiss", mix([(0.0, dis_drop, 0.65), (0.012, dis_body, 1.0)], 0.105), -17, fade=0.003)

    # 6. chrono_tick_1..3: precision Braun/Leica knurled dial-detent micro-ticks (~25-27ms, -23 dBFS)
    for k, (dur, f, sd) in enumerate([(0.026, 260, 987), (0.025, 285, 988), (0.027, 240, 989)], 1):
        tk = thock(dur, f, decay=145.0, click=0.32, seed=sd, drop=0.14, case=0.24, partial=0.22, clickf=0.38, lp=0.40)
        bs(f"chrono_tick_{k}", tk, -16, fade=0.0007)


write("book_thud", book_thud())
write("book_open", book_open())
write("page_flip", page_flip())
write("bubble_fill", blip(0.12, 420, 980))
write("bubble_undo", blip(0.12, 900, 380))
write("flood_in", whoosh(0.6, True))
write("flood_out", whoosh(0.6, False))
write("goal_chime", seq([(0.00, 0.6, 659.25, 5), (0.11, 0.6, 830.61, 5), (0.22, 0.9, 987.77, 4)], 1.1))   # E5 G#5 B5
write("eye_start", seq([(0.0, 1.2, 523.25, 3.2)], 1.2))                                                   # C5
write("eye_end", seq([(0.0, 0.7, 783.99, 4.5), (0.18, 1.0, 523.25, 3.5)], 1.2))                          # G5 -> C5
write("blink", tick())
# the dawn (day/Dawn.qml): on time = a slow, open Dmaj9 rise that rings out; late = two soft low notes
write("dawn_chime", seq([(0.00, 2.2, 293.66, 1.6), (0.16, 2.0, 440.00, 1.8), (0.32, 1.9, 554.37, 2.0),
                         (0.48, 1.8, 659.25, 2.1), (0.70, 1.8, 880.00, 2.4)], 2.6), peak_db=-16)   # D4 A4 C#5 E5 A5
write("dawn_soft", seq([(0.0, 1.6, 392.00, 2.4), (0.22, 1.7, 293.66, 2.2)], 2.0), peak_db=-20)          # G4 -> D4
# the clean dawn (day/DawnClean.qml): one crisp, glassy rising fifth with a quiet octave on top; late = one soft fifth down
write("dawn_clean", seq([(0.00, 1.5, 659.25, 3.6), (0.085, 1.6, 987.77, 3.2), (0.17, 1.4, 1318.51, 4.2)], 1.8), peak_db=-17)  # E5 B5 E6
write("dawn_clean_soft", seq([(0.0, 1.3, 587.33, 4.0), (0.12, 1.4, 392.00, 3.6)], 1.6), peak_db=-21)                        # D5 -> G4
def shelf_sounds():
    """Music shelf (bar/NotchShelf.qml): a pawl dropping into a detent per cover, a key switch to pick."""
    for k, (f, tink, sd) in enumerate([(300, 2650, 1101), (322, 2780, 1102), (286, 2560, 1103), (338, 2900, 1104)], 1):
        snap = thock(0.034, f, decay=150.0, click=0.55, seed=sd, drop=0.12, case=0.30, partial=0.30, clickf=0.50, lp=0.55)
        body = sine_drop(0.04, 205, 150, 70.0, rate=60.0, att=0.001)
        ring = sine_drop(0.03, tink * 1.02, tink, 170.0, rate=50.0, att=0.0005)
        bs(f"shelf_tick_{k}", mix([(0.0, snap, 1.0), (0.0015, body, 0.55), (0.001, ring, 0.10)], 0.04), -17, fade=0.0007)
    down = thock(0.05, 362, decay=120.0, click=0.55, seed=1141, drop=0.16, case=0.24, partial=0.30, clickf=0.50, lp=0.50)
    bottom = thock(0.16, 140, decay=32.0, click=0.15, seed=1142, drop=0.22, case=0.50, partial=0.22, lp=0.30, sub=0.45)
    up = thock(0.035, 420, decay=160.0, click=0.35, seed=1143, drop=0.12, case=0.18, partial=0.26, clickf=0.45, lp=0.50)
    bs("shelf_pick", mix([(0.0, down, 0.8), (0.006, bottom, 1.0), (0.11, up, 0.45)], 0.2), -14, fade=0.002)


notebook_sounds()
book_sounds()
launcher_sounds()
chrono_sounds()
shelf_sounds()
print("ok", sorted(p.name for p in OUT.glob("*.wav")))
