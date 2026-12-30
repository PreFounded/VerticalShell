#!/usr/bin/env python3
"""A small Navidrome stand-in: fake_navidrome.py PORT DIR SECONDS COUNT. Makes tones and covers with
ffmpeg and ImageMagick (magick, or convert) in DIR, logs every write to DIR/writes.jsonl. Login: any user with token "good".
DIR/refuse lists song ids it won't hand over; DIR/nodownload = downloads switched off (streams still work);
DIR/moved = answer every request with a redirect. Passwords work too: user "ann", password "tea and toast".
A DIR/catalog.json ([{title, artist, secs, plays, star, lyrics: [[ms, text]]}]) replaces the made-up songs."""
import colorsys, hashlib, json, shutil, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs

port, d, secs, count = int(sys.argv[1]), Path(sys.argv[2]), float(sys.argv[3]), int(sys.argv[4])
d.mkdir(parents=True, exist_ok=True)
NAMES = [("Paper Lanterns", "The Night Ferry"), ("Slow Tide", "Oru"), ("Copper Wire", "Hazel & Finch"), ("Low Battery", "Marigold"),
         ("Bicycle Bell Bell Bell", "Tiny Parade"), ("Static Garden", "Vera Lumen"), ("After the Rain Stops", "Kite Season"),
         ("A Title That Is Really Quite Long So It Has to Be Cut Somewhere", "Unknown Artist"), ("First Snow", "Plum"),
         ("Wool Socks", "The Neighbours Upstairs"), ("Red Kettle", "Otis Vale"), ("Small Hours", "Juno Park")]
CATALOG = json.loads((d / "catalog.json").read_text()) if (d / "catalog.json").exists() else []
count = len(CATALOG) or count
COVER = shutil.which("magick") or shutil.which("convert") or "magick"


def make(i):
    a, c = d / f"s{i}.mp3", d / f"s{i}.jpg"
    secs = CATALOG[i]["secs"] if CATALOG else globals()["secs"]
    if not a.exists():
        subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", f"sine=frequency={220 + 40 * i}:duration={secs}",
                        "-af", "volume=0.2", str(a)], check=True)
    if not c.exists():
        rgb = lambda h, v: "#%02x%02x%02x" % tuple(int(x * 255) for x in colorsys.hsv_to_rgb(h % 1, 0.7, v))
        subprocess.run([COVER, "-size", "300x300", f"gradient:{rgb(i / count, .95)}-{rgb(i / count + .15, .35)}", str(c)], check=True)


with ThreadPoolExecutor(6) as ex:
    list(ex.map(make, range(count)))
songs = [{"id": f"s{i}", "title": NAMES[i % 12][0], "artist": NAMES[i % 12][1], "album": NAMES[i % 12][0], "duration": int(secs),
          "suffix": "mp3", "coverArt": f"mf-s{i}", "playCount": (i * 7) % 23, "created": f"2026-12-{1 + i % 28:02d}T10:00:00Z",
          **({"starred": "2026-01-01T00:00:00Z"} if i % 4 == 1 else {})} for i in range(count)]
for s, c in zip(songs, CATALOG):
    s.update(title=c["title"], artist=c["artist"], album=c["title"], duration=c["secs"], playCount=c["plays"])
    s.pop("starred", None)
    if c["star"]:
        s["starred"] = "2026-01-01T00:00:00Z"
LRC = ["Lights along the harbour wall", "Someone hums a tune I knew", "The ferry turns, the lanterns fall", "", "And every window follows you",
       "All the way across the blue"]


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a): pass

    def out(self, body, ctype):
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def ok(self, **kw):
        self.out(json.dumps({"subsonic-response": {"status": "ok", "version": "1.16.1", **kw}}).encode(), "application/json")

    def do_POST(self):
        q = parse_qs(self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode(), keep_blank_values=True)
        ep = self.path.rsplit("/", 1)[-1]
        one = lambda k: q.get(k, [""])[0]
        if "?" in self.path:
            (d / "LEAK").write_text(self.path)
        if (d / "moved").exists():
            self.send_response(301)
            self.send_header("Location", "https://music.example.com" + self.path)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        real = one("u") == "ann" and one("t") == hashlib.md5(("tea and toast" + one("s")).encode()).hexdigest()
        if one("t") != "good" and not real:
            self.out(json.dumps({"subsonic-response": {"status": "failed", "error": {"code": 40, "message": "Wrong username or password"}}}).encode(), "application/json")
        elif ep == "search3":
            o = int(one("songOffset") or 0)
            self.ok(searchResult3={"song": songs[o:o + int(one("songCount"))]})
        elif ep == "download" and (d / "nodownload").exists():
            self.ok(status="failed", error={"code": 50, "message": "downloads are disabled"})
        elif ep in ("download", "stream") and one("id") in ((d / "refuse").read_text().split() if (d / "refuse").exists() else []):
            self.ok(status="failed", error={"code": 70, "message": "not found"})
        elif ep in ("download", "stream"):
            self.out((d / f"{one('id')}.mp3").read_bytes(), "audio/mpeg")
        elif ep == "getCoverArt":
            self.out((d / f"{one('id')[3:]}.jpg").read_bytes(), "image/jpeg")
        elif ep == "getLyricsBySongId":
            own = CATALOG[int(one("id")[1:])].get("lyrics") or [] if CATALOG else \
                [[600 + i * 2500, v] for i, v in enumerate(LRC)] if one("id") == "s0" else []
            lines = [{"start": ms, "value": v} for ms, v in own]
            self.ok(lyricsList={"structuredLyrics": [{"synced": True, "lang": "xxx", "line": lines}]} if lines else {})
        elif ep == "ping":
            self.ok()
        else:
            with open(d / "writes.jsonl", "a") as f:
                f.write(json.dumps({"ep": ep, "id": q.get("id"), "submission": one("submission")}) + "\n")
            self.ok()


(d / "ready").write_text(str(time.time()))
ThreadingHTTPServer(("127.0.0.1", port), H).serve_forever()
