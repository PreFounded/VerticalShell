#!/usr/bin/env python3
"""VerticalShell's music player: songs from a Navidrome (Subsonic API) server through a headless mpv,
shown to the desktop as a normal MPRIS player and to VerticalShell over a unix socket (JSON lines, see
`Daemon.command` / `state_msg`).

Runs as its own user service (verticalshell-music.service), so music outlives a bar reload. It also
outlives an update: after this file changes, `systemctl --user restart verticalshell-music.service`.
- Off unless modules.music is true and music.url is set in config.json. Watches that file: turned off
  there, it stops; another server or login setting, it starts over with it.
- Songs are fetched whole into ~/.cache/verticalshell-music and played from there: instant seeking, and
  whatever was played before still plays with the server away.
- The login: `musicd.py --login` asks for it once and writes a salted token (not the password) to
  music.loginFile, mode 600. Or music.loginCommand prints the same JSON, from a password manager.
  Either {"u","s","t"} or {"username","password"}. It is sent in request bodies only, so it is in
  no URL, log or process list.
- mpv exists only while there is something loaded; a long pause lets it go and keeps the place.
  musicd.py --login     set up or change the login
  musicd.py --check     try the server and the login, say what is wrong
Env for tests: VERTICALSHELL_MUSIC_URL, VERTICALSHELL_MUSIC_LOGIN (as loginCommand), VERTICALSHELL_MUSIC_AO,
VERTICALSHELL_MUSIC_READONLY=1 (no plays or favorites are written back), VERTICALSHELL_MUSIC_RELEASE and
VERTICALSHELL_MUSIC_RETRY (seconds: pause until mpv goes, first retry of a failed login command).
"""
import getpass
import hashlib
import json
import os
import random
import re
import secrets
import socket
import ssl
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

try:
    from gi.repository import Gio, GLib
except ImportError:
    print("needs PyGObject (python-gobject on Arch, python3-gi on Debian)", file=sys.stderr)
    sys.exit(78)             # the unit doesn't restart on this one

HOME = Path.home()
RUN = Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp"))
CACHE = Path(os.environ.get("XDG_CACHE_HOME", HOME / ".cache")) / "verticalshell-music"
STATE = Path(os.environ.get("XDG_STATE_HOME", HOME / ".local/state")) / "verticalshell"
SOCK = RUN / "verticalshell-music.sock"
MPV_SOCK = RUN / "verticalshell-music-mpv.sock"
PAUSE_RELEASE_S = int(os.environ.get("VERTICALSHELL_MUSIC_RELEASE", 20 * 60))
LOGIN_RETRY_S = int(os.environ.get("VERTICALSHELL_MUSIC_RETRY", 60))       # doubles, up to half an hour
COVERS_AHEAD = 1500              # covers fetched before they are asked for; the rest as they come up
QUEUE_SHOWN = 40


def log(*a):
    print(*a, file=sys.stderr, flush=True)


def config():
    try:
        c = json.loads(CONFIG.read_text())
        return c if isinstance(c, dict) else {}
    except (OSError, ValueError):
        return {}


def section(cfg, name):
    v = cfg.get(name)
    return v if isinstance(v, dict) else {}


def wanted(cfg):
    """modules.music, read the way Config.qml reads it."""
    v = section(cfg, "modules").get("music", False)
    return v.strip().lower() in ("true", "1", "yes") if isinstance(v, str) else bool(v)


CONFIG = Path(os.environ.get("VERTICALSHELL_CONFIG") or HOME / ".config/verticalshell/config.json")
CFG = config()
MUSIC = section(CFG, "music")
URL = str(os.environ.get("VERTICALSHELL_MUSIC_URL") or MUSIC.get("url") or "").strip().rstrip("/")
LOGIN_CMD = os.environ.get("VERTICALSHELL_MUSIC_LOGIN") or str(MUSIC.get("loginCommand") or "")
LOGIN_FILE = Path(str(MUSIC.get("loginFile") or CONFIG.with_name("music-login.json"))).expanduser()
try:
    CACHE_MAX = max(64, int(MUSIC.get("cacheMB", 2048))) * 1024 ** 2
except (TypeError, ValueError):
    CACHE_MAX = 2048 * 1024 ** 2
BUILD = hashlib.md5(Path(__file__).read_bytes()).hexdigest()    # the bar compares: is this player old?
READONLY = os.environ.get("VERTICALSHELL_MUSIC_READONLY") == "1"


def write_atomic(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text(text)
    tmp.replace(path)


def safe(s):
    return re.sub(r"[^A-Za-z0-9_-]", "_", str(s))[:120]


class Offline(Exception):
    """The server can't be reached right now."""


class LoginTrouble(Offline):
    """No usable login right now. The text says what to do about it."""


class Refused(Exception):
    """The server answered and said no."""


# ------------------------------------------------------------------ the login
def token(d):
    """{"u","s","t"} as the server wants it, from either form."""
    if d.get("t"):
        return {"u": d["u"], "s": d["s"], "t": d["t"]}
    salt = secrets.token_hex(8)
    return {"u": d["username"], "s": salt, "t": hashlib.md5((d["password"] + salt).encode()).hexdigest()}


def login_from_file():
    name = LOGIN_FILE.name
    try:
        if LOGIN_FILE.stat().st_mode & 0o077:
            raise LoginTrouble(f"{name} is readable by others: chmod 600 it")
        return token(json.loads(LOGIN_FILE.read_text()))
    except FileNotFoundError:
        raise LoginTrouble("No music login yet: run musicd.py --login")
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        raise LoginTrouble(f"{name} can't be read")


def file_stamp():
    try:
        return LOGIN_FILE.stat().st_mtime_ns
    except OSError:
        return 0


# ------------------------------------------------------------------ Navidrome
class NoRedirect(urllib.request.HTTPRedirectHandler):
    """A redirected POST turns into a GET without its body, which looks like a wrong login."""

    def redirect_request(self, *_a):
        return None


WEB = urllib.request.build_opener(NoRedirect)


class Api:
    def __init__(self, url, seen=lambda up: None):
        self.url, self.seen = url, seen     # seen(True/False): the server answered / didn't
        self.auth = None
        self.dead = ""               # the server said the login is wrong: not tried again as it is
        self.stamp = 0               # the login file it was read from
        self.lock = threading.Lock()
        self.retry_at, self.fails = 0.0, 0

    def login(self):
        with self.lock:
            if self.dead and not LOGIN_CMD and file_stamp() != self.stamp:
                self.dead = ""               # a new login file
            if self.dead:
                raise Refused(self.dead)
            if not self.auth:
                if LOGIN_CMD:
                    self.auth = self.ask_command()
                else:
                    self.stamp = file_stamp()
                    self.auth = login_from_file()
            return self.auth

    def ask_command(self):
        if time.monotonic() < self.retry_at:
            raise LoginTrouble("Music login failed, trying again later")
        why = "no reason"
        try:
            r = subprocess.run(["sh", "-c", LOGIN_CMD], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120)
            why = (r.stderr.strip().splitlines() or [why])[-1][:120]
            a = token(json.loads(r.stdout.strip().splitlines()[-1]))
            self.fails = 0
            return a
        except subprocess.TimeoutExpired:
            why = "timed out"
        except (OSError, ValueError, KeyError, IndexError, TypeError, AttributeError):
            pass
        # The password manager was locked, say: wait longer each time. Never log what it printed.
        self.retry_at = time.monotonic() + LOGIN_RETRY_S * min(30, 2 ** self.fails)
        self.fails += 1
        log("music.loginCommand failed:", why)
        raise LoginTrouble("Music login failed, trying again later")

    def open(self, ep, timeout=15, **params):
        body = {**self.login(), "v": "1.16.1", "c": "verticalshell", "f": "json", **params}
        req = urllib.request.Request(f"{self.url}/rest/{ep}", method="POST",
                                     data=urllib.parse.urlencode(body, doseq=True).encode())
        try:
            r = WEB.open(req, timeout=timeout)
        except urllib.error.HTTPError as e:
            if e.code in (301, 302, 303, 307, 308):
                raise Refused(f"music.url redirects to {e.headers.get('Location', '?').split('/rest/')[0]}, use that")
            if e.code in (502, 503, 504):       # the proxy is up, Navidrome isn't
                self.seen(False)
                raise Offline(f"HTTP {e.code}")
            raise Refused(f"{ep}: HTTP {e.code}")
        except (OSError, ValueError) as e:
            self.seen(False)
            if isinstance(getattr(e, "reason", None), ssl.SSLCertVerificationError):
                raise Refused("The music server's certificate isn't trusted")
            raise Offline(type(e).__name__)
        self.seen(True)
        return r

    def __call__(self, ep, **params):
        try:
            with self.open(ep, **params) as r:
                return self.unwrap(ep, r.read())
        except OSError as e:
            raise Offline(type(e).__name__)

    def unwrap(self, ep, raw):
        try:
            r = json.loads(raw)["subsonic-response"]
        except (ValueError, KeyError):
            raise Refused(f"{ep}: not a Subsonic answer")
        if r.get("status") != "ok":
            err = r.get("error", {})
            if err.get("code") in (40, 41, 44):
                self.dead, self.auth = "Music login refused", None
                raise Refused(self.dead)
            raise Refused(f"{ep}: {err.get('message', 'error')}")
        return r

    def fetch(self, ep, dest, **params):
        """Stream a binary answer into dest. Errors come back as JSON with status 200."""
        part = dest.with_name(f"{dest.name}.{threading.get_ident()}.part")
        dest.parent.mkdir(parents=True, exist_ok=True)
        try:
            with self.open(ep, timeout=20, **params) as r:
                if "json" in r.headers.get("Content-Type", "") or "xml" in r.headers.get("Content-Type", ""):
                    self.unwrap(ep, r.read())
                    raise Refused(f"{ep}: no data")
                want = int(r.headers.get("Content-Length") or 0)
                got = 0
                with open(part, "wb") as f:
                    while chunk := r.read(1 << 18):
                        f.write(chunk)
                        got += len(chunk)
            if want and got != want:
                raise Offline("cut short")
            part.replace(dest)
        except OSError as e:
            raise Offline(type(e).__name__)
        finally:
            part.unlink(missing_ok=True)
        return dest


# ------------------------------------------------------------------ mpv
class Mpv:
    """One mpv over its JSON socket, started on first use."""

    def __init__(self, on_event, on_gone):
        self.on_event, self.on_gone = on_event, on_gone
        self.proc = self.sock = None
        self.watch = 0
        self.buf, self.backlog, self.waiting = b"", [], {}
        self.rid = 0

    @property
    def alive(self):
        return self.proc is not None

    def start(self):
        if self.proc:
            return True
        MPV_SOCK.unlink(missing_ok=True)
        cmd = ["mpv", "--no-config", "--idle=yes", "--no-video", "--no-terminal", "--audio-display=no",
               "--load-scripts=no", "--ytdl=no", "--input-media-keys=no", "--volume-max=100",
               "--audio-client-name=Music", f"--input-ipc-server={MPV_SOCK}"]
        if os.environ.get("VERTICALSHELL_MUSIC_AO"):
            cmd.append("--ao=" + os.environ["VERTICALSHELL_MUSIC_AO"])
        try:
            self.proc = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except OSError as e:
            log("mpv:", e.strerror)
            return False
        GLib.child_watch_add(GLib.PRIORITY_DEFAULT, self.proc.pid, self._exited, self.proc)
        self.tries = 0
        GLib.timeout_add(25, self._connect, self.proc)
        return True

    def _connect(self, proc):
        if proc is not self.proc:
            return False
        s = socket.socket(socket.AF_UNIX)
        try:
            s.connect(str(MPV_SOCK))
        except OSError:
            s.close()
            self.tries += 1
            if self.tries > 200:
                log("mpv never opened its socket")
                self.stop()
                self.on_gone()
                return False
            return True
        self.sock, self.buf = s, b""
        self.watch = GLib.io_add_watch(s.fileno(), GLib.PRIORITY_DEFAULT, GLib.IO_IN | GLib.IO_HUP, self._read, s)
        for line in self.backlog:
            s.sendall(line)
        self.backlog = []
        return False

    def _read(self, _fd, _cond, s):
        if s is not self.sock:
            return False
        try:
            data = s.recv(65536)
        except OSError:
            data = b""
        if not data:
            self.watch = 0
            return False
        self.buf += data
        *lines, self.buf = self.buf.split(b"\n")
        for ln in lines:
            try:
                m = json.loads(ln)
            except ValueError:
                continue
            if "event" in m:
                self.on_event(m)
            else:
                cb = self.waiting.pop(m.get("request_id"), None)
                if cb:
                    cb(m.get("data") if m.get("error") == "success" else None)
        return True

    def _exited(self, _pid, _status, proc):
        proc.returncode = proc.returncode if proc.returncode is not None else 0
        if proc is self.proc:            # it died on its own
            self._forget()
            self.on_gone()

    def _forget(self):
        # the watch first: left on a closed socket it wakes the loop without end
        if self.watch:
            GLib.source_remove(self.watch)
            self.watch = 0
        if self.sock:
            self.sock.close()
        self.proc = self.sock = None
        self.backlog, self.waiting = [], {}

    def stop(self):
        p = self.proc
        self._forget()
        if p:
            p.terminate()

    def cmd(self, *args, cb=None):
        self.rid += 1
        if cb:
            self.waiting[self.rid] = cb
        line = json.dumps({"command": list(args), "request_id": self.rid, "async": False}).encode() + b"\n"
        if self.sock:
            try:
                self.sock.sendall(line)
            except OSError:
                pass
        elif self.proc:
            self.backlog.append(line)


# ------------------------------------------------------------------ the player
class Daemon:
    def __init__(self):
        self.api = Api(URL, lambda up: GLib.idle_add(self.heard, up))
        self.pool = ThreadPoolExecutor(3)
        self.mpv = Mpv(self.mpv_event, self.mpv_gone)
        self.clients, self.watches = {}, {}
        self.songs = {}                  # id -> song
        self.online = None               # None = not known yet
        self.error = self.setup_error = ""
        self.refreshed = -1e9
        self.refreshing = False
        self.queue, self.idx = [], -1
        self.status = "stopped"          # stopped | loading | playing | paused
        self.gen = 0                     # which play request is current
        self.entry_now = self.entry_next = None
        self.next_idx = -1
        self.dur = 0.0
        self.anchor = (0.0, None)        # position, monotonic time it was true (None = standing still)
        self.volume = 1.0
        self.listened, self.counted = 0.0, False
        self.count_timer = self.release_timer = 0
        self.lyrics_for, self.lyrics = None, []
        self.refusals = 0                # songs in a row the server wouldn't hand over
        self.hold = False                # pause asked for while the song was still loading
        self.lined = 0                   # how many of the songs after this one were lined up by hand
        self.repeat = False
        self.say_timer = self.save_timer = 0
        self.no_cover = set()            # songs the server has no picture for
        self.pending = []                # plays the server hasn't heard about yet
        self.sleeping = True             # nothing in mpv; the place is kept
        self.load_saved()
        self.mpris = Mpris(self)

    # -------------------------------------------------------------- helpers
    def bg(self, fn, done=None):
        """fn in a worker, done(result, error) back on the main loop."""
        def run():
            try:
                res, err = fn(), None
            except (Offline, Refused) as e:
                res, err = None, e
            except Exception as e:  # noqa: BLE001 - a worker must never vanish silently
                log("worker:", type(e).__name__, e)
                res, err = None, Refused("Something went wrong")
            GLib.idle_add(lambda: (done and done(res, err), False)[-1])
        self.pool.submit(run)

    def heard(self, up):
        if self.online != up:
            self.online = up
            self.push_state()
        return False

    @property
    def shown(self):
        """The status to tell others: a song held while it loads is as good as paused."""
        return "paused" if self.status == "loading" and self.hold else self.status

    @property
    def current(self):
        return self.queue[self.idx] if 0 <= self.idx < len(self.queue) else None

    def audio_path(self, sid):
        return CACHE / "audio" / f"{safe(sid)}.{safe(self.songs.get(sid, {}).get('suffix') or 'mp3')}"

    def art_path(self, song):
        return CACHE / "art" / f"{safe(song['cover'])}.jpg" if song and song.get("cover") else None

    def position(self):
        pos, since = self.anchor
        if since is not None:
            pos += time.monotonic() - since
        return max(0.0, min(pos, self.dur or pos))

    def set_anchor(self, pos, running):
        if self.anchor[1] is not None:
            self.listened += time.monotonic() - self.anchor[1]
        self.anchor = (max(0.0, pos), time.monotonic() if running else None)
        self.arm_count()

    # -------------------------------------------------------------- saved place and library
    def load_saved(self):
        try:
            self.songs = {s["id"]: s for s in json.loads((CACHE / "library.json").read_text())}
        except (OSError, ValueError, KeyError, TypeError):
            pass
        try:
            d = json.loads((STATE / "music.json").read_text())
            self.queue = [q for q in d["queue"] if q in self.songs]
            cur = d.get("current")
            self.idx = self.queue.index(cur) if cur in self.queue else (0 if self.queue else -1)
            if cur in self.queue:
                self.anchor = (float(d.get("pos", 0)), None)
                self.lined = max(0, min(int(d.get("lined", 0)), len(self.queue) - 1 - self.idx))
            self.volume = max(0.0, min(1.0, float(d.get("volume", 1))))
            self.repeat = bool(d.get("repeat"))
            self.pending = [p for p in d.get("pending", []) if len(p) == 2][-500:]
        except (OSError, ValueError, KeyError, TypeError):
            pass
        self.dur = float(self.songs.get(self.current, {}).get("dur", 0))

    def save(self):
        # the queue from the last few songs on: enough to go back, never growing without end
        lo = max(0, self.idx - 20)
        write_atomic(STATE / "music.json", json.dumps({
            "queue": self.queue[lo:lo + 600], "current": self.current, "pos": round(self.position(), 1),
            "volume": self.volume, "pending": self.pending, "lined": self.lined, "repeat": self.repeat}))

    def refresh(self, force=False):
        if self.refreshing or not URL or (not force and time.monotonic() - self.refreshed < 600):
            return
        self.refreshing = True

        def work():
            out, step = [], 500
            while True:
                r = self.api("search3", query="", songCount=step, songOffset=len(out), albumCount=0, artistCount=0)
                got = r.get("searchResult3", {}).get("song", [])
                out += got
                if len(got) < step:
                    return out

        def done(res, err):
            self.refreshing = False
            if err:
                if isinstance(err, (Refused, LoginTrouble)):
                    self.say(str(err), stay=True)
                    self.setup_error = str(err)
                return
            if self.error and self.error == self.setup_error:
                self.error = ""
            self.refreshed = time.monotonic()
            self.songs = {s["id"]: {
                "id": s["id"], "title": s.get("title", ""), "artist": s.get("artist", ""), "album": s.get("album", ""),
                "dur": s.get("duration", 0), "suffix": s.get("suffix", "mp3"), "cover": s.get("coverArt", ""),
                "plays": s.get("playCount", 0), "star": bool(s.get("starred")), "added": s.get("created", ""),
            } for s in res if not s.get("isDir")}
            cur = self.current
            self.queue = [q for q in self.queue if q in self.songs]
            self.idx = self.queue.index(cur) if cur in self.queue else min(self.idx, len(self.queue) - 1)
            self.publish_library()
            self.push_state()
            self.flush_plays()
            self.fetch_art()
        self.bg(work, done)

    def publish_library(self):
        write_atomic(CACHE / "library.json", json.dumps(list(self.songs.values())))
        self.broadcast(self.library_msg())

    def fetch_art(self, sids=None):
        """Covers for these songs, or for the ones most likely to be looked at."""
        if sids is None:
            some = sorted(self.songs.values(), key=lambda s: s["added"], reverse=True)
            some.sort(key=lambda s: (s["star"], s["plays"]), reverse=True)
        else:
            some = [self.songs[i] for i in sids if i in self.songs]
        todo = {s["cover"]: self.art_path(s) for s in some[:COVERS_AHEAD] if s.get("cover")}
        todo = {c: p for c, p in todo.items() if not p.exists() and c not in self.no_cover}
        if not todo:
            return

        def work():
            for c, p in todo.items():
                if p.exists():
                    continue
                try:
                    self.api.fetch("getCoverArt", p, id=c, size=300)
                except Refused:
                    self.no_cover.add(c)
        self.bg(work, lambda _r, _e: (self.broadcast(self.library_msg()), self.mpris.changed("Metadata")))

    def trim_cache(self):
        keep = {self.audio_path(s) for s in self.queue[max(0, self.idx):self.idx + 3]}
        files = sorted((f for f in (CACHE / "audio").glob("*") if f.is_file()), key=lambda f: f.stat().st_mtime)
        total = sum(f.stat().st_size for f in files)
        for f in files:
            if total <= CACHE_MAX:
                break
            if f not in keep:
                total -= f.stat().st_size
                f.unlink(missing_ok=True)

    def with_audio(self, sid, done):
        path = self.audio_path(sid)
        if path.exists():
            os.utime(path)
            done(path, None)
            return

        def work():
            try:
                return self.api.fetch("download", path, id=sid)
            except Refused:
                if self.api.dead:
                    raise
                # downloads can be switched off for a user; the untouched file streams all the same
                return self.api.fetch("stream", path, id=sid, format="raw")
        self.bg(work, done)

    # -------------------------------------------------------------- playing
    def play_index(self, i, start=0.0, paused=False):
        if not 0 <= i < len(self.queue):
            return
        self.count_now()
        self.gen += 1
        self.moved(i)
        gen, self.idx = self.gen, i
        sid = self.current
        self.dur = float(self.songs[sid].get("dur", 0))
        self.anchor = (start, None)
        self.listened, self.counted = 0.0, False
        self.entry_next, self.next_idx = None, -1
        self.opened, self.seek_to = False, None
        self.error = ""
        self.sleeping, self.hold = False, paused
        self.status = "loading"
        if self.mpv.alive:
            self.mpv.cmd("stop")
        self.want_lyrics(sid)
        self.fetch_art(self.queue[max(0, i - 3):i + 9])
        self.push_state()
        self.mpris.track()

        def ready(path, err):
            if gen != self.gen:
                return
            if err:
                self.unplayable(i, err)
                return
            if not self.mpv.start():
                self.status, self.sleeping = "stopped", True
                self.mpris.track()
                self.say("mpv is not installed")
                return
            self.mpv.cmd("set_property", "volume", round(self.volume * 100, 1))
            self.mpv.cmd("set_property", "pause", self.hold)
            self.status = "paused" if self.hold else "playing"
            opts = {"start": f"{start:.2f}"} if start > 0 else {}

            def loaded(d):
                if gen == self.gen:
                    self.entry_now = (d or {}).get("playlist_entry_id")
            self.mpv.cmd("loadfile", str(path), "replace", -1, opts, cb=loaded)
            self.push_state()
            self.mpris.track()
            self.save()
            self.trim_cache()
        self.with_audio(sid, ready)

    def moved(self, i):
        """Going to song i of the queue: how many hand-picked ones are still ahead?"""
        if self.lined and i != self.idx:
            self.lined = max(0, self.lined - (i - self.idx))

    def unplayable(self, i, err):
        """Not here and the server can't give it: go on with the next one that is here."""
        if isinstance(err, Refused) and not self.api.dead:      # just this song: step over it
            self.refusals += 1
            if self.refusals < 4 and i + 1 < len(self.queue):
                title = self.songs.get(self.queue[i], {}).get("title", "a song")
                self.play_index(i + 1)
                self.say(f"Skipped {title}")
                return
        else:
            for j in range(i + 1, len(self.queue)):
                if self.audio_path(self.queue[j]).exists():
                    self.play_index(j)
                    self.say("Server offline, playing saved songs")
                    return
        self.status = "stopped"
        self.sleeping = True
        self.mpris.track()
        self.say("Server offline" if type(err) is Offline else str(err))

    def line_up(self):
        """Hand mpv the song after this one, so the change has no gap."""
        gen, i = self.gen, self.idx + (not self.repeat)
        self.extend()
        if i >= len(self.queue):
            return
        sid = self.queue[i]

        def ready(path, err):
            if err or gen != self.gen or i >= len(self.queue) or self.queue[i] != sid or i != self.idx + (not self.repeat):
                return

            def added(d):
                if gen == self.gen:
                    self.entry_next, self.next_idx = (d or {}).get("playlist_entry_id"), i
            self.mpv.cmd("playlist-clear")
            self.mpv.cmd("loadfile", str(path), "append", cb=added)
        self.with_audio(sid, ready)

    def extend(self):
        """Never run dry: after the last queued songs the rest of the library follows, shuffled."""
        if self.idx + 6 < len(self.queue) or not self.songs:
            return
        recent = set(self.queue[-30:])
        rest = [s for s in self.songs if s not in recent] or list(self.songs)
        random.shuffle(rest)
        self.queue += rest

    def mpv_event(self, m):
        ev = m["event"]
        if ev == "start-file":
            e = m.get("playlist_entry_id")
            if e is not None and e == self.entry_next and self.next_idx < len(self.queue):   # rolled on by itself
                self.count_now()
                self.gen += 1
                self.moved(self.next_idx)
                self.idx, self.entry_now, self.entry_next = self.next_idx, e, None
                self.dur = float(self.songs[self.current].get("dur", 0))
                self.anchor = (0.0, None)
                self.listened, self.counted = 0.0, False
                self.want_lyrics(self.current)
                self.push_state()
                self.mpris.track()
                self.save()
        elif ev == "file-loaded":
            gen = self.gen
            self.opened, self.refusals = True, 0
            if self.seek_to is not None:        # asked for while it was still opening
                self.mpv.cmd("seek", round(self.seek_to, 2), "absolute")
                self.seek_to = None

            def got(d):
                if d and gen == self.gen:
                    self.dur = float(d)
                    self.mpris.changed("Metadata")
            self.mpv.cmd("get_property", "duration", cb=got)
            self.tell("scrobble", id=self.current, submission="false")
            self.line_up()
        elif ev == "playback-restart":
            self.sync_position()
        elif ev == "end-file" and m.get("reason") == "error":
            if m.get("playlist_entry_id") == self.entry_now:
                self.audio_path(self.current).unlink(missing_ok=True)
                self.say("Couldn't play that song")
                bad = self.gen
                GLib.timeout_add(400, lambda: (bad == self.gen and self.next(), False)[-1])
        elif ev == "end-file" and m.get("reason") == "eof" and self.entry_next is None:
            if m.get("playlist_entry_id") == self.entry_now and self.status == "playing":
                self.play_index(self.idx) if self.repeat else self.next()    # the next one wasn't here in time

    def mpv_gone(self):
        if self.status in ("playing", "loading"):
            self.error = "The player stopped"
        self.fall_asleep()

    def sync_position(self):
        def got(d):
            if d is not None and self.status in ("playing", "paused"):
                self.set_anchor(float(d), self.status == "playing")
                self.mpris.seeked()
                self.push_state()
        self.mpv.cmd("get_property", "time-pos", cb=got)

    def set_paused(self, p):
        if self.sleeping or self.status == "stopped":
            if not p:
                self.resume()
            return
        if self.status == "loading":
            self.hold = p
            self.push_state()
            self.mpris.changed("PlaybackStatus")
            return
        self.status = "paused" if p else "playing"
        self.set_anchor(self.position(), not p)
        self.mpv.cmd("set_property", "pause", p)
        if self.release_timer:
            GLib.source_remove(self.release_timer)
            self.release_timer = 0
        if p:
            self.release_timer = GLib.timeout_add_seconds(PAUSE_RELEASE_S, self.fall_asleep)
            self.save()
        self.push_state()
        self.mpris.changed("PlaybackStatus")

    def fall_asleep(self):
        """Let mpv go, keep the place."""
        self.release_timer = 0
        self.gen += 1
        self.anchor = (self.position(), None)
        self.status, self.sleeping = "stopped", True
        self.mpv.stop()
        self.save()
        self.push_state()
        self.mpris.track()
        return False

    def resume(self):
        if self.current:
            pos = self.position()
            self.play_index(self.idx, start=pos if pos < self.dur - min(5, self.dur * 0.1) else 0.0)
        else:
            self.shuffle_all()

    def shuffle_all(self):
        ids = list(self.songs)
        if not ids:
            self.say("No songs yet")
            return
        random.shuffle(ids)
        self.start_queue(ids, 0, self.queue[self.idx + 1:self.idx + 1 + self.lined])

    def next(self):
        self.extend()
        self.play_index(self.idx + 1)

    def prev(self):
        if self.position() > 4 or self.idx <= 0:
            self.seek(0)
        else:
            self.play_index(self.idx - 1)

    def seek(self, pos):
        pos = max(0.0, min(pos, max(0.0, self.dur - 1)))
        self.set_anchor(pos, self.status == "playing")
        if self.sleeping:
            self.push_state()
        elif not self.opened:                   # mpv refuses to seek before the file is open
            self.seek_to = pos
        else:
            self.mpv.cmd("seek", round(pos, 2), "absolute")

    def play(self, sid, ids=None):
        if sid not in self.songs:
            return
        if ids:                          # from a list: carry on down it
            mine = self.queue[self.idx + 1:self.idx + 1 + self.lined]
            queue = [i for i in ids if i in self.songs]
            if sid not in queue:
                queue.insert(0, sid)
            self.start_queue(queue, queue.index(sid), mine)
            return
        # on its own: now, and what was lined up stays lined up behind it
        at = self.idx + 1 if self.current else 0
        self.queue.insert(at, sid)
        self.drop_later(at, sid)
        lined = self.lined
        self.play_index(at)
        self.lined = lined
        self.push_state()

    def start_queue(self, queue, i, mine):
        """A new queue; the songs lined up by hand still come first."""
        self.count_now()                 # the old song, while it is still the current one
        self.counted = True
        queue[i + 1:i + 1] = mine
        self.queue, self.idx, self.lined = queue, i, len(mine)
        self.play_index(i)

    def drop_later(self, at, sid):
        """Song `at` was picked by hand: it needn't come round again right after by itself."""
        lo = max(at, self.idx + self.lined) + 1
        self.queue[lo:] = [q for q in self.queue[lo:] if q != sid]

    def remove(self, n):
        at = self.idx + 1 + n
        if n < 0 or at >= len(self.queue):
            return
        del self.queue[at]
        if n < self.lined:
            self.lined -= 1
        self.extend()
        self.push_state()
        self.realign()

    def realign(self):
        """What comes next has changed: tell mpv."""
        if not self.sleeping and self.status != "loading":
            self.entry_next = None
            self.line_up()

    def set_repeat(self, on):
        self.repeat = on
        self.push_state()
        self.realign()

    def play_next(self, sid):
        if sid not in self.songs:
            return
        if not self.current:
            self.play(sid)
            return
        self.queue.insert(self.idx + 1, sid)
        self.lined += 1
        self.drop_later(self.idx + 1, sid)
        self.push_state()
        self.realign()

    def set_volume(self, v):
        """The music's own level, next to the system volume. mpv's scale is cubic, like PipeWire's."""
        v = round(max(0.0, min(1.0, v)), 3)
        if v != self.volume:
            self.volume = v
            if self.mpv.alive:
                self.mpv.cmd("set_property", "volume", round(v * 100, 1))
            self.mpris.changed("Volume")
            if not self.save_timer:          # a knob turns in many small steps
                self.save_timer = GLib.timeout_add(800, self.save_soon)
        self.push_state()

    def save_soon(self):
        self.save_timer = 0
        self.save()
        return False

    # -------------------------------------------------------------- written back to Navidrome
    def tell(self, ep, **params):
        if not READONLY:
            self.bg(lambda: self.api(ep, **params))

    def arm_count(self):
        """A play counts after half the song or four minutes, whichever is first."""
        if self.count_timer:
            GLib.source_remove(self.count_timer)
            self.count_timer = 0
        if self.counted or self.anchor[1] is None or not self.dur:
            return
        left = min(self.dur / 2, 240) - self.listened
        self.count_timer = GLib.timeout_add(max(50, int(left * 1000)), self.count_due)

    def count_due(self):
        self.count_timer = 0
        self.count_now()
        return False

    def count_now(self):
        """Called when the time is up and whenever a song is left."""
        if self.count_timer:
            GLib.source_remove(self.count_timer)
            self.count_timer = 0
        heard = self.listened + (time.monotonic() - self.anchor[1] if self.anchor[1] is not None else 0)
        if self.counted or not self.current or not self.dur or heard + 0.2 < min(self.dur / 2, 240):
            return
        self.counted = True
        self.songs[self.current]["plays"] = self.songs[self.current].get("plays", 0) + 1
        self.pending.append([self.current, int(time.time() * 1000)])
        self.flush_plays()

    def flush_plays(self):
        if READONLY or not self.pending:
            return
        batch = self.pending[:]
        self.pending = []

        def work():
            self.api("scrobble", id=[b[0] for b in batch], time=[b[1] for b in batch], submission="true")

        def done(_r, err):
            if isinstance(err, Offline):
                self.pending = batch + self.pending
            self.save()
        self.bg(work, done)

    def star(self, sid):
        s = self.songs.get(sid)
        if not s or READONLY:
            return
        on = s["star"] = not s["star"]
        self.publish_library()

        def done(_r, err):
            if err:
                self.songs.get(sid, {})["star"] = not on
                self.publish_library()
                self.say("Server offline, favorite not saved" if isinstance(err, Offline) else str(err))
        self.bg(lambda: self.api("star" if on else "unstar", id=sid), done)

    # -------------------------------------------------------------- lyrics
    def want_lyrics(self, sid):
        self.lyrics_for, self.lyrics = sid, []
        path = CACHE / "lyrics" / f"{safe(sid)}.json"

        def work():
            try:
                d = json.loads(path.read_text())
                if d["lines"] or time.time() - path.stat().st_mtime < 7 * 86400:
                    return d["lines"]
            except (OSError, ValueError, KeyError, TypeError):
                pass
            r = self.api("getLyricsBySongId", id=sid)
            best = next((x for x in r.get("lyricsList", {}).get("structuredLyrics", []) if x.get("synced")), None)
            off = (best or {}).get("offset") or 0
            lines = [[max(0, ln.get("start", 0) - off), ln.get("value", "").strip()] for ln in (best or {}).get("line", [])]
            write_atomic(path, json.dumps({"lines": lines}))
            return lines

        def done(res, _err):
            if self.lyrics_for == sid:
                self.lyrics = res or []
                self.broadcast(self.lyrics_msg())
        self.bg(work, done)
        self.broadcast(self.lyrics_msg())

    # -------------------------------------------------------------- the bar's socket
    def say(self, text, stay=False):
        self.error = text
        log(text)
        self.push_state()
        if self.say_timer:
            GLib.source_remove(self.say_timer)
            self.say_timer = 0
        if not stay:
            self.say_timer = GLib.timeout_add_seconds(8, self.unsay)

    def unsay(self):
        self.say_timer, self.error = 0, ""
        self.push_state()
        return False

    def library_msg(self):
        out = []
        for s in self.songs.values():
            p = self.art_path(s)
            out.append({**{k: s[k] for k in ("id", "title", "artist", "album", "dur", "plays", "star", "added")},
                        "art": str(p) if p and p.exists() else ""})
        return {"t": "library", "songs": out}

    def state_msg(self):
        return {"t": "state", "status": self.shown, "id": self.current or "", "pos": round(self.position(), 2),
                "dur": self.dur, "next": self.queue[self.idx + 1:self.idx + 1 + QUEUE_SHOWN],
                "past": self.queue[max(0, self.idx - 8):max(0, self.idx)], "volume": self.volume,
                "online": self.online, "error": self.error, "lined": self.lined, "repeat": self.repeat,
                "build": BUILD}

    def lyrics_msg(self):
        return {"t": "lyrics", "id": self.lyrics_for or "", "lines": self.lyrics}

    def push_state(self):
        self.broadcast(self.state_msg())

    def broadcast(self, msg):
        line = json.dumps(msg).encode() + b"\n"
        for c in list(self.clients):
            self.send(c, line)

    def send(self, c, line):
        try:
            c.sendall(line)
        except OSError:
            self.drop(c)

    def drop(self, c):
        if c in self.clients:
            del self.clients[c]
            w = self.watches.pop(c, 0)
            if w:
                GLib.source_remove(w)
            c.close()

    def listen(self):
        SOCK.unlink(missing_ok=True)
        srv = socket.socket(socket.AF_UNIX)
        srv.bind(str(SOCK))
        os.chmod(SOCK, 0o600)
        srv.listen(8)
        self.srv = srv
        GLib.io_add_watch(srv.fileno(), GLib.PRIORITY_DEFAULT, GLib.IO_IN, self.accept)

    def accept(self, *_a):
        c, _ = self.srv.accept()
        c.settimeout(1)
        self.clients[c] = b""
        self.watches[c] = GLib.io_add_watch(c.fileno(), GLib.PRIORITY_DEFAULT, GLib.IO_IN | GLib.IO_HUP, self.read_client, c)
        for m in (self.library_msg(), self.state_msg(), self.lyrics_msg()):
            self.send(c, json.dumps(m).encode() + b"\n")
        return True

    def read_client(self, _fd, _cond, c):
        if c not in self.clients:
            return False
        try:
            data = c.recv(65536)
        except OSError:
            data = b""
        if not data:
            self.watches.pop(c, None)       # returning False takes it away
            self.drop(c)
            return False
        *lines, rest = (self.clients[c] + data).split(b"\n")
        self.clients[c] = rest
        for ln in lines:
            try:
                self.command(json.loads(ln))
            except (ValueError, KeyError, TypeError, AttributeError) as e:
                log("bad command:", type(e).__name__)
        return c in self.clients

    def command(self, m):
        c = m["cmd"]
        if c == "play":
            self.play(m["id"], m.get("list"))
        elif c == "skip":                       # nth of the songs lined up
            self.play_index(self.idx + 1 + int(m["n"]))
        elif c == "remove":
            self.remove(int(m["n"]))
        elif c == "repeat":
            self.set_repeat(bool(m["on"]))
        elif c == "playNext":
            self.play_next(m["id"])
        elif c == "toggle":
            self.set_paused(self.shown in ("playing", "loading"))
        elif c == "pause":
            self.set_paused(True)
        elif c == "next":
            self.next()
        elif c == "prev":
            self.prev()
        elif c == "seek":
            self.seek(float(m["pos"]))
        elif c == "volume":
            self.set_volume(float(m["v"]))
        elif c == "shuffle":
            self.shuffle_all()
        elif c == "star":
            self.star(m["id"])
        elif c == "refresh":
            self.refresh(bool(m.get("force")))


# ------------------------------------------------------------------ MPRIS
P, ROOT = "org.mpris.MediaPlayer2.Player", "org.mpris.MediaPlayer2"
XML = f"""<node><interface name='{ROOT}'><method name='Raise'/><method name='Quit'/>
<property name='Identity' type='s' access='read'/><property name='DesktopEntry' type='s' access='read'/>
<property name='CanQuit' type='b' access='read'/><property name='CanRaise' type='b' access='read'/>
<property name='HasTrackList' type='b' access='read'/><property name='SupportedUriSchemes' type='as' access='read'/>
<property name='SupportedMimeTypes' type='as' access='read'/></interface>
<interface name='{P}'><method name='Next'/><method name='Previous'/><method name='Pause'/><method name='PlayPause'/>
<method name='Stop'/><method name='Play'/><method name='Seek'><arg direction='in' type='x'/></method>
<method name='SetPosition'><arg direction='in' type='o'/><arg direction='in' type='x'/></method>
<signal name='Seeked'><arg type='x'/></signal>
<property name='PlaybackStatus' type='s' access='read'/><property name='Rate' type='d' access='read'/>
<property name='MinimumRate' type='d' access='read'/><property name='MaximumRate' type='d' access='read'/>
<property name='Metadata' type='a{{sv}}' access='read'/><property name='Volume' type='d' access='readwrite'/>
<property name='Position' type='x' access='read'/><property name='CanGoNext' type='b' access='read'/>
<property name='CanGoPrevious' type='b' access='read'/><property name='CanPlay' type='b' access='read'/>
<property name='CanPause' type='b' access='read'/><property name='CanSeek' type='b' access='read'/>
<property name='CanControl' type='b' access='read'/></interface></node>"""
PATH = "/org/mpris/MediaPlayer2"


class Mpris:
    def __init__(self, d):
        self.d, self.owner = d, 0
        self.bus = Gio.bus_get_sync(Gio.BusType.SESSION)
        for i in Gio.DBusNodeInfo.new_for_xml(XML).interfaces:
            self.bus.register_object(PATH, i, self.call, self.get, self.put)

    def status(self):
        return {"playing": "Playing", "loading": "Playing", "paused": "Paused"}.get(self.d.shown, "Stopped")

    def metadata(self):
        d, s = self.d, self.d.songs.get(self.d.current)
        if not s:
            return GLib.Variant("a{sv}", {})
        m = {"mpris:trackid": GLib.Variant("o", f"/verticalshell/music/{safe(s['id']).replace('-', '_')}/{d.gen}"),
             "xesam:title": GLib.Variant("s", s["title"]), "xesam:artist": GLib.Variant("as", [s["artist"]]),
             "xesam:album": GLib.Variant("s", s["album"]), "mpris:length": GLib.Variant("x", int(d.dur * 1e6))}
        p = d.art_path(s)
        if p and p.exists():
            m["mpris:artUrl"] = GLib.Variant("s", p.as_uri())
        return GLib.Variant("a{sv}", m)

    def get(self, _c, _s, _p, _i, name):
        d = self.d
        if name == "Metadata":
            return self.metadata()
        t = {"Identity": ("s", "Music"), "DesktopEntry": ("s", "verticalshell-music"), "PlaybackStatus": ("s", self.status()),
             "SupportedUriSchemes": ("as", []), "SupportedMimeTypes": ("as", []), "Rate": ("d", 1.0),
             "MinimumRate": ("d", 1.0), "MaximumRate": ("d", 1.0), "Volume": ("d", d.volume),
             "Position": ("x", int(d.position() * 1e6)), "CanQuit": ("b", False), "CanRaise": ("b", False),
             "HasTrackList": ("b", False)}
        return GLib.Variant(*t.get(name, ("b", True)))

    def put(self, _c, _s, _p, _i, name, value):
        if name == "Volume":
            self.d.set_volume(value.get_double())
        return True

    def call(self, _c, _s, _p, _i, name, args, inv):
        d, a = self.d, args.unpack()
        try:
            if name == "PlayPause":
                d.set_paused(d.shown in ("playing", "loading"))
            elif name == "Play":
                d.set_paused(False)
            elif name in ("Pause", "Stop"):
                d.set_paused(True)
            elif name == "Next":
                d.next()
            elif name == "Previous":
                d.prev()
            elif name == "Seek":
                d.seek(d.position() + a[0] / 1e6)
            elif name == "SetPosition":
                d.seek(a[1] / 1e6)
        finally:
            inv.return_value(None)

    def changed(self, *names):
        if self.owner:
            self.bus.emit_signal(None, PATH, "org.freedesktop.DBus.Properties", "PropertiesChanged", GLib.Variant(
                "(sa{sv}as)", (P, {n: self.get(None, None, None, None, n) for n in names}, [])))

    def track(self):
        """On the bus only while something is loaded: no player, no stale card."""
        if self.d.sleeping:
            if self.owner:
                self.changed("PlaybackStatus")
                Gio.bus_unown_name(self.owner)
                self.owner = 0
            return
        if not self.owner:
            self.owner = Gio.bus_own_name_on_connection(self.bus, ROOT + ".verticalshell_music", Gio.BusNameOwnerFlags.NONE, None, None)
        self.changed("Metadata", "PlaybackStatus")

    def seeked(self):
        if self.owner:
            self.bus.emit_signal(None, PATH, P, "Seeked", GLib.Variant("(x)", (int(self.d.position() * 1e6),)))


def settings(cfg):
    return wanted(cfg), section(cfg, "music")


def main():
    if not wanted(CFG) and not os.environ.get("VERTICALSHELL_MUSIC_URL"):
        log("modules.music is off: nothing to do")
        return 0
    if not URL:
        log(f"no music.url in {CONFIG}: nothing to do")
        return 0
    os.umask(0o077)
    d = Daemon()
    loop = GLib.MainLoop()
    again = []

    def quit_(*_a):
        d.count_now()
        d.save()
        d.mpv.stop()
        SOCK.unlink(missing_ok=True)
        loop.quit()
        return False

    def look():
        now = config()
        # half-written or broken: keep playing
        if now and settings(now) != settings(CFG):
            again.append(True)               # turned off is checked by the next start
            quit_()
        return False
    watch = Gio.File.new_for_path(str(CONFIG)).monitor_file(Gio.FileMonitorFlags.WATCH_MOVES, None)
    watch.connect("changed", lambda *_a: GLib.timeout_add(300, look) if not again else None)
    for sig in (15, 2):
        GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, sig, quit_)
    d.listen()
    GLib.idle_add(lambda: (d.refresh(), False)[-1])
    loop.run()
    if again:
        os.execv(sys.executable, [sys.executable, *sys.argv])
    os._exit(0)          # a worker stuck on the network must not hold up a stop


# ------------------------------------------------------------------ setting it up
def check(api=None):
    if not URL:
        print(f"Set music.url in {CONFIG} first, for example https://music.example.com")
        return 1
    try:
        (api or Api(URL))("ping")
    except Offline as e:
        print(e if isinstance(e, LoginTrouble) else f"No answer from {URL} ({e})")
        return 1
    except Refused as e:
        print(f"{URL}: {e}")
        return 1
    print(f"{URL} answers and the login works." + ("" if wanted(CFG) else " Now set modules.music to true."))
    return 0


def ask_login():
    if not URL:
        return check()
    name = input(f"User name on {URL}: ").strip()
    auth = token({"username": name, "password": getpass.getpass("Password (not stored, only a salted token): ")})
    api = Api(URL)
    api.auth = auth
    if check(api):
        return 1
    LOGIN_FILE.parent.mkdir(parents=True, exist_ok=True)
    tmp = LOGIN_FILE.with_name(LOGIN_FILE.name + ".tmp")
    tmp.unlink(missing_ok=True)
    with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as f:
        json.dump(auth, f)
    tmp.replace(LOGIN_FILE)
    print(f"Saved to {LOGIN_FILE}, readable only by you.")
    return 0


if __name__ == "__main__":
    sys.exit(ask_login() if "--login" in sys.argv else check() if "--check" in sys.argv else main())
