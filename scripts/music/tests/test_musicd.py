#!/usr/bin/env python3
"""End-to-end checks for musicd: real mpv (no sound), private D-Bus, a fake Navidrome.
  python3 scripts/music/tests/test_musicd.py      about a minute, needs mpv, ffmpeg, ImageMagick (magick or convert), playerctl"""
import json, os, shutil, signal, socket, subprocess, sys, tempfile, time, unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
SECS = 4.0


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class Client:
    def __init__(self, path):
        self.s = socket.socket(socket.AF_UNIX)
        self.s.connect(str(path))
        self.buf, self.last = b"", {}

    def pump(self, t=0.05):
        self.s.settimeout(t)
        try:
            while True:
                self.buf += self.s.recv(65536)
                *lines, self.buf = self.buf.split(b"\n")
                for ln in lines:
                    m = json.loads(ln)
                    self.last[m["t"]] = m
        except TimeoutError:
            pass

    def close(self):
        self.s.close()

    def cmd(self, c, **kw):
        self.s.sendall(json.dumps({"cmd": c, **kw}).encode() + b"\n")

    def wait(self, f, what, secs=8):
        end = time.time() + secs
        while time.time() < end:
            self.pump()
            try:
                if f(self.last):
                    return self.last
            except KeyError:
                pass
        raise AssertionError(f"timed out: {what}; state={self.last.get('state')}")


class Rig(unittest.TestCase):
    token = "good"
    extra = {}

    def setUp(self):
        self.d = Path(tempfile.mkdtemp(prefix="vsm-", dir="/tmp"))
        self.port = free_port()
        self.srv = None
        self.bus = subprocess.Popen(["dbus-daemon", "--session", "--print-address=1", "--nofork"], stdout=subprocess.PIPE, text=True)
        (self.d / "run").mkdir(mode=0o700)
        self.env = {**os.environ, "HOME": str(self.d), "XDG_RUNTIME_DIR": str(self.d / "run"), "XDG_CACHE_HOME": str(self.d / "cache"),
                    "XDG_STATE_HOME": str(self.d / "state"), "DBUS_SESSION_BUS_ADDRESS": self.bus.stdout.readline().strip(),
                    "VERTICALSHELL_MUSIC_URL": f"http://127.0.0.1:{self.port}", "VERTICALSHELL_MUSIC_AO": "null", "PYTHONDONTWRITEBYTECODE": "1",
                    "VERTICALSHELL_MUSIC_LOGIN": 'echo \'{"u":"x","s":"y","t":"%s"}\'' % self.token, **{k: v.format(d=self.d) for k, v in self.extra.items()}}
        self.server()
        self.start()

    def server(self):
        (self.d / "nd").mkdir(exist_ok=True)
        (self.d / "nd/ready").unlink(missing_ok=True)
        self.srv = subprocess.Popen([sys.executable, str(HERE / "fake_navidrome.py"), str(self.port), str(self.d / "nd"), str(SECS), "12"])
        for _ in range(400):
            if (self.d / "nd/ready").exists():
                break
            time.sleep(0.05)
        time.sleep(0.1)

    def start(self):
        self.err = open(self.d / "err", "a")
        self.p = subprocess.Popen([sys.executable, str(HERE.parent / "musicd.py")], env=self.env, stderr=self.err)
        sock = self.d / "run/verticalshell-music.sock"
        for _ in range(100):
            if sock.exists():
                break
            time.sleep(0.05)
        self.c = Client(sock)

    def stop(self):
        self.c.close()
        self.p.send_signal(signal.SIGTERM)
        self.assertEqual(self.p.wait(5), 0)

    def tearDown(self):
        self.c.close()
        for p in (self.p, self.srv, self.bus):
            p.kill()
            p.wait()
        subprocess.run(["pkill", "-f", f"input-ipc-server={self.d}/"])
        self.bus.stdout.close()
        self.err.close()
        shutil.rmtree(self.d, ignore_errors=True)

    def library(self):
        return self.c.wait(lambda m: len(m["library"]["songs"]) == 12, "library")["library"]["songs"]

    def writes(self):
        f = self.d / "nd/writes.jsonl"
        return [json.loads(x) for x in f.read_text().splitlines()] if f.exists() else []

    def mpris(self, *a):
        return subprocess.run(["playerctl", "-p", "verticalshell_music", *a], env=self.env, capture_output=True, text=True).stdout.strip()


class Musicd(Rig):
    def test_plays_rolls_on_and_counts(self):
        self.library()
        self.c.cmd("play", id="s0", list=["s0", "s3", "s5"])
        m = self.c.wait(lambda m: m["state"]["status"] == "playing" and m["state"]["id"] == "s0", "s0 plays")
        self.assertEqual(m["state"]["next"][:2], ["s3", "s5"])
        self.c.wait(lambda m: len(m["lyrics"]["lines"]) == 6, "lyrics")
        self.c.wait(lambda m: all(s["art"] for s in m["library"]["songs"]), "covers")
        self.assertEqual(self.mpris("status"), "Playing")
        self.assertEqual(self.mpris("metadata", "title"), "Paper Lanterns")
        self.assertTrue(self.mpris("metadata", "mpris:artUrl").startswith("file://"))
        t0 = time.time()
        self.c.wait(lambda m: m["state"]["id"] == "s3", "rolls on")
        self.assertLess(time.time() - t0, SECS + 1.5)
        time.sleep(1)
        self.assertGreater(float(self.mpris("position")), 0.6)      # its clock runs after a gapless change
        self.assertEqual(self.c.last["lyrics"]["lines"], [])
        subs = [w["id"] for w in self.writes() if w["ep"] == "scrobble" and w["submission"] == "true"]
        self.assertEqual(subs, [["s0"]])
        # the last of the list: the rest of the library follows by itself
        self.c.cmd("next")
        m = self.c.wait(lambda m: m["state"]["id"] == "s5" and len(m["state"]["next"]) > 3, "library follows")
        self.assertNotIn("s5", m["state"]["next"][:5])
        self.assertFalse((self.d / "nd/LEAK").exists(), "login in a URL")

    def test_pause_seek_queue_and_restart_keep_the_place(self):
        self.library()
        self.c.cmd("play", id="s1", list=["s1", "s2"])
        self.c.wait(lambda m: m["state"]["status"] == "playing" and m["state"]["pos"] >= 0, "plays")
        self.c.cmd("playNext", id="s7")
        self.c.wait(lambda m: m["state"]["next"][:2] == ["s7", "s2"], "queued next")
        self.c.cmd("seek", pos=2.0)
        self.c.wait(lambda m: m["state"]["pos"] >= 1.9, "seeks")
        self.mpris("play-pause")
        pos = self.c.wait(lambda m: m["state"]["status"] == "paused", "pauses")["state"]["pos"]
        time.sleep(0.5)
        self.assertAlmostEqual(float(self.mpris("position")), pos, delta=0.15)
        self.stop()
        self.start()
        m = self.c.wait(lambda m: m["state"]["id"] == "s1", "place kept")
        self.assertEqual(m["state"]["status"], "stopped")
        self.assertAlmostEqual(m["state"]["pos"], pos, delta=0.2)
        self.assertEqual(self.mpris("status"), "")          # not on the bus until it plays
        self.c.cmd("toggle")
        self.c.wait(lambda m: m["state"]["status"] == "playing" and m["state"]["pos"] >= pos - 0.2, "resumes there")
        # jumped over a second of it: the queued one comes next
        self.c.wait(lambda m: m["state"]["id"] == "s7", "queued song plays")

    def test_seek_while_opening_is_kept(self):
        self.library()
        self.c.cmd("play", id="s1")
        self.c.cmd("seek", pos=2.0)
        self.c.wait(lambda m: m["state"]["status"] == "playing" and m["state"]["pos"] >= 1.9, "seeks", 3)
        self.assertGreater(float(self.mpris("position")), 1.8)

    def test_lined_up_songs_removal_and_repeat(self):
        self.library()
        self.c.cmd("play", id="s1", list=["s1", "s2", "s3"])
        self.c.wait(lambda m: m["state"]["status"] == "playing", "plays")
        self.c.cmd("playNext", id="s7")
        self.c.cmd("playNext", id="s8")
        self.c.wait(lambda m: m["state"]["next"][:3] == ["s8", "s7", "s2"] and m["state"]["lined"] == 2, "lined up")
        self.c.cmd("play", id="s4", list=["s4", "s5"])                      # another list: they still come first
        self.c.wait(lambda m: m["state"]["id"] == "s4" and m["state"]["next"][:3] == ["s8", "s7", "s5"], "kept")
        self.c.cmd("playNext", id="s5")
        self.c.wait(lambda m: m["state"]["next"][0] == "s5" and m["state"]["next"][:12].count("s5") == 1, "not twice")
        self.c.cmd("remove", n=0)
        self.c.cmd("remove", n=0)
        self.c.wait(lambda m: m["state"]["next"][:1] == ["s7"] and m["state"]["lined"] == 1, "removed")
        self.c.cmd("shuffle")
        self.c.wait(lambda m: m["state"]["id"] != "s4" and m["state"]["next"][0] == "s7", "kept through shuffle")
        self.c.cmd("next")
        self.c.wait(lambda m: m["state"]["id"] == "s7" and m["state"]["lined"] == 0 and m["state"]["status"] == "playing", "its turn")
        self.c.cmd("repeat", on=True)
        time.sleep(0.3)
        self.c.cmd("seek", pos=SECS - 1)
        self.c.wait(lambda m: m["state"]["pos"] > 1, "near the end")
        self.c.wait(lambda m: m["state"]["pos"] < 0.5, "starts over", 4)
        time.sleep(0.4)
        self.c.pump()
        self.assertEqual((self.c.last["state"]["id"], self.c.last["state"]["status"]), ("s7", "playing"))

    def test_own_volume_and_what_came_before(self):
        self.library()
        self.c.cmd("volume", v=0.4)                                         # before anything plays
        self.c.wait(lambda m: m["state"]["volume"] == 0.4, "volume")
        self.c.cmd("play", id="s1", list=["s1", "s2", "s3"])
        self.c.wait(lambda m: m["state"]["status"] == "playing" and m["state"]["past"] == [], "plays")
        self.c.cmd("skip", n=1)
        self.c.wait(lambda m: m["state"]["id"] == "s3" and m["state"]["past"] == ["s1", "s2"], "past")
        self.c.cmd("volume", v=7)
        self.c.wait(lambda m: m["state"]["volume"] == 1.0, "never past full")
        self.c.cmd("volume", v=0.25)
        time.sleep(1.1)
        saved = json.loads((self.d / "state/verticalshell/music.json").read_text())
        self.assertEqual(saved["volume"], 0.25)

    def test_refused_song_is_stepped_over(self):
        self.library()
        (self.d / "nd/refuse").write_text("s2")
        self.c.cmd("play", id="s2", list=["s2", "s3"])
        m = self.c.wait(lambda m: m["state"]["id"] == "s3" and m["state"]["status"] == "playing", "goes on")
        self.assertTrue(m["state"]["error"].startswith("Skipped"))
        (self.d / "nd/refuse").write_text(" ".join(f"s{i}" for i in range(12) if i != 3))
        self.c.cmd("play", id="s5")
        self.c.wait(lambda m: m["state"]["status"] == "stopped", "gives up when nothing works")

    def test_pause_while_loading_is_kept(self):
        self.library()
        self.c.cmd("play", id="s6")
        self.c.cmd("pause")
        time.sleep(1)
        self.c.pump()
        self.assertEqual(self.c.last["state"]["status"], "paused")
        self.assertLess(self.c.last["state"]["pos"], 0.2)
        self.c.cmd("toggle")
        self.c.wait(lambda m: m["state"]["status"] == "playing", "goes on")

    def test_star_and_server_offline(self):
        self.library()
        self.c.cmd("star", id="s2")
        self.c.wait(lambda m: next(s for s in m["library"]["songs"] if s["id"] == "s2")["star"], "starred")
        self.c.cmd("play", id="s4", list=["s4", "s6"])
        self.c.wait(lambda m: m["state"]["status"] == "playing", "plays")
        for _ in range(60):
            if (self.d / "cache/verticalshell-music/audio/s6.mp3").exists():
                break
            time.sleep(0.05)
        self.assertIn({"ep": "star", "id": ["s2"], "submission": ""}, self.writes())
        self.srv.kill(); self.srv.wait()
        # s8 was never fetched: say so and go on with a saved one
        self.c.cmd("play", id="s8", list=["s8", "s9", "s6"])
        self.c.wait(lambda m: m["state"]["id"] == "s6" and m["state"]["status"] == "playing", "saved song offline")
        self.assertIs(self.c.last["state"]["online"], False)
        self.c.cmd("star", id="s8")
        self.c.wait(lambda m: "favorite not saved" in m["state"]["error"], "star rolled back")
        self.assertFalse(next(s for s in self.c.last["library"]["songs"] if s["id"] == "s8")["star"])
        # a play heard while offline reaches the server once it is back
        time.sleep(SECS / 2 + 0.3)
        self.server()
        self.c.cmd("refresh", force=True)
        for _ in range(80):
            if any(w["submission"] == "true" and "s6" in w["id"] for w in self.writes()):
                return
            time.sleep(0.05)
        self.fail("offline play was lost")

    def test_player_dying_is_survived(self):
        self.library()
        self.c.cmd("play", id="s0")
        self.c.wait(lambda m: m["state"]["status"] == "playing", "plays")
        subprocess.run(["pkill", "-KILL", "-f", f"input-ipc-server={self.d}/"])
        self.c.wait(lambda m: m["state"]["status"] == "stopped", "notices")
        self.c.cmd("toggle")
        self.c.wait(lambda m: m["state"]["status"] == "playing", "comes back")

    def test_no_mpv(self):
        self.stop()
        (self.d / "bin").mkdir()
        (self.d / "bin/sh").symlink_to(shutil.which("sh"))
        self.env["PATH"] = str(self.d / "bin")
        self.start()
        self.library()
        self.c.cmd("play", id="s1")
        self.c.wait(lambda m: m["state"]["error"] == "mpv is not installed" and m["state"]["status"] == "stopped", "says so")


class Asleep(Rig):
    extra = {"VERTICALSHELL_MUSIC_RELEASE": "1"}

    def cpu(self):
        a = open(f"/proc/{self.p.pid}/stat").read().rsplit(")", 1)[1].split()
        return (int(a[11]) + int(a[12])) / os.sysconf("SC_CLK_TCK")

    def test_costs_nothing_after_a_long_pause(self):
        self.library()
        self.c.cmd("play", id="s1")
        self.c.wait(lambda m: m["state"]["status"] == "playing", "plays")
        gone = Client(self.d / "run/verticalshell-music.sock")       # a bar that reloaded
        gone.close()
        self.c.cmd("pause")
        self.c.wait(lambda m: m["state"]["status"] == "stopped", "lets mpv go", 4)
        time.sleep(0.3)
        a = self.cpu()
        time.sleep(1.5)
        self.assertLess(self.cpu() - a, 0.05)
        self.c.cmd("toggle")
        self.c.wait(lambda m: m["state"]["status"] == "playing", "comes back")


class LoginLate(Rig):
    """The login command only works the second time (a locked password manager, say)."""
    extra = {"VERTICALSHELL_MUSIC_RETRY": "1", "VERTICALSHELL_MUSIC_LOGIN":
             """if [ -e {d}/up ]; then echo '{{"username":"ann","password":"tea and toast"}}'; else echo no >&2; exit 1; fi"""}

    def test_login_is_tried_again(self):
        self.c.wait(lambda m: m["state"]["error"].startswith("Music login failed"), "says so")
        (self.d / "up").touch()
        time.sleep(1.1)
        self.c.cmd("refresh")
        self.library()
        self.c.wait(lambda m: m["state"]["error"] == "", "message gone")


class FromConfig(Rig):
    """The way it runs for real: everything from config.json and the login file."""
    drop = ("VERTICALSHELL_MUSIC_URL", "VERTICALSHELL_MUSIC_LOGIN")

    def configure(self, **music):
        f = self.d / ".config/verticalshell/config.json"
        f.parent.mkdir(parents=True, exist_ok=True)
        on = music.pop("on", True)
        f.write_text(json.dumps({"modules": {"music": on}, "music": {"url": f"http://127.0.0.1:{self.port}/", **music}}))
        return f.with_name("music-login.json")

    def start(self):
        for k in self.drop:
            self.env.pop(k, None)
        self.configure()
        super().start()

    def tool(self, *a, **kw):
        return subprocess.run([sys.executable, str(HERE.parent / "musicd.py"), *a], env=self.env, capture_output=True, text=True, timeout=10, **kw)

    def test_login_file(self):
        self.c.wait(lambda m: m["state"]["error"].startswith("No music login yet"), "says what is missing")
        f = self.configure()
        f.write_text('{"username": "ann", "password": "tea and toast"}')
        f.chmod(0o644)
        self.c.cmd("refresh")
        self.c.wait(lambda m: "chmod 600" in m["state"]["error"], "refuses an open file")
        self.assertIn("chmod 600", self.tool("--check").stdout)
        f.write_text('{"username": "ann", "password": "wrong"}')
        f.chmod(0o600)
        self.c.cmd("refresh")
        self.c.wait(lambda m: m["state"]["error"] == "Music login refused", "wrong password")
        f.write_text('{"username": "ann", "password": "tea and toast"}')
        self.c.cmd("refresh")
        self.library()
        self.assertIn("login works", self.tool("--check").stdout)
        self.assertFalse((self.d / "nd/LEAK").exists(), "login in a URL")

    def test_config_is_followed(self):
        f = self.configure()
        f.write_text('{"username": "ann", "password": "tea and toast"}')
        f.chmod(0o600)
        self.c.cmd("refresh")
        self.library()
        self.c.cmd("play", id="s1")
        self.c.wait(lambda m: m["state"]["status"] == "playing", "plays")
        self.configure(cacheMB=100)                             # same process, new settings
        time.sleep(1.5)
        self.assertIsNone(self.p.poll())
        self.c.close()
        self.c = Client(self.d / "run/verticalshell-music.sock")
        self.c.wait(lambda m: m["state"]["id"] == "s1" and m["state"]["status"] == "stopped", "place kept")
        self.configure(on=False)
        self.assertEqual(self.p.wait(5), 0)
        self.assertFalse((self.d / "run/verticalshell-music.sock").exists())
        self.assertEqual(self.tool().returncode, 0)             # and stays off quietly

    def test_redirect_is_explained(self):
        (self.d / "nd/moved").touch()
        self.configure().write_text('{"u": "x", "s": "y", "t": "good"}')
        (self.d / ".config/verticalshell/music-login.json").chmod(0o600)
        self.assertIn("redirects to https://music.example.com, use that", self.tool("--check").stdout)
        (self.d / "nd/moved").unlink()


class Odd(Rig):
    def test_downloads_switched_off(self):
        self.library()
        (self.d / "nd/nodownload").touch()
        self.c.cmd("play", id="s1")
        self.c.wait(lambda m: m["state"]["status"] == "playing" and m["state"]["id"] == "s1", "streams instead")

    def test_no_mpv(self):
        self.stop()
        (self.d / "bin").mkdir()
        (self.d / "bin/sh").symlink_to(shutil.which("sh"))
        self.env["PATH"] = str(self.d / "bin")
        self.start()
        self.library()
        self.c.cmd("play", id="s1")
        self.c.wait(lambda m: m["state"]["error"] == "mpv is not installed" and m["state"]["status"] == "stopped", "says so")
        self.env["PATH"] = os.environ["PATH"]


class WrongLogin(Rig):
    token = "bad"

    def test_refused_login_is_said_once_and_not_retried(self):
        self.c.wait(lambda m: m["state"]["error"] == "Music login refused", "says so")
        self.c.cmd("refresh", force=True)
        time.sleep(0.4)
        self.assertNotIn("bad", (self.d / "err").read_text())


if __name__ == "__main__":
    unittest.main()
