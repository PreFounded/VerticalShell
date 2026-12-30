"""Outbox flush, tracker write-through and lab sync for the day-structure tool.

Outbox layout under state_dir()/outbox/:
  habits.jsonl           queued tracker writes {"id","date","habit","status"}, written by day_core.enqueue_habit
  sent_ids               ids already acknowledged by the tracker (guards the crash window before the rewrite)
  attempts.json          {id: refusals so far} for lines the tracker answered with ok:false or a permanent HTTP 4xx
                         (404, 408, 425 and 429 are outages, never counted)
  habits.rejected.jsonl  lines set aside so they cannot block the queue: malformed ones, and ones the tracker
                         refused MAX_REFUSALS times (the line plus "error": the tracker's text)
  events.jsonl           event lines mirrored by append_event
  events.offset          bytes of events.jsonl already appended on the lab
  lab_copy.json          hashes of the state/config copies already on the lab
  sync_fail              time of the last failed sync (auto-sync backoff marker)
  auto_sync.lock         flock held by the detached auto-sync child (its pid is written in the file)
  *.lock                 flock files: append.lock (enqueue vs rewrite), habits/events.flush.lock

Lines written while DAY_FAKE_NOW is set carry "fake": true (see day_core); the flushes drop them unsent.

Habits go to the habit tracker over HTTP (LIFE_HOST); events, state.json and config.json go to
<ssh_host>:~/<lab_dir()>/ over ssh when configured. Every function here returns a dict
and never raises on network or ssh trouble.

Auto sync: after `state` and every action the CLI calls auto_sync(), which only spawns a detached
`day.py sync` (so the command exits right after printing its JSON) when the guards pass, no recent
failure marker exists, sync_needed() says there is something to do, and no other detached sync holds
auto_sync.lock.
"""
import contextlib
import fcntl
import hashlib
import json
import os
import shlex
import signal
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from dataclasses import asdict
from datetime import datetime

import day_core

DEFAULT_HOST = ""
DEFAULT_SSH_HOST = ""
DEFAULT_LAB_DIR = ""
HTTP_TIMEOUT = 8
SSH_TIMEOUT = 8
MAX_REFUSALS = 3  # a line the tracker refuses this many times is set aside as rejected
TRANSIENT_HTTP = (404, 408, 425, 429)  # 4xx codes that are outages, never refusals of the line
PROC_ROOT = "/proc"  # where the stale-lock killer reads cmdlines (tests point it at a fake tree)
BACKOFF_S = 60  # after a failed sync, skip auto syncs this long
HEARTBEAT_S = 300  # the lab's state.json is re-sent at least this often, so its heartbeat stays fresh
STALE_LOCK_S = 60  # a detached sync still running after this long is wedged and gets killed
LAB_FILES = ("state.json", "config.json", "wake.json")
AUTO_GUARD_VARS = ("DAY_FAKE_NOW", "VERTICALSHELL_DAY_NO_SYNC", "VERTICALSHELL_DAY_DIR")


# ------------------------------------------------------------------ helpers

def outbox_dir():
    return os.path.join(day_core.state_dir(), "outbox")


def _err(e):
    return (str(e) or type(e).__name__)[:120]


def _atomic_write(path, text):
    """Temp file in the same directory, fsync, os.replace: a crash leaves the old file or the new one."""
    d = os.path.dirname(path)
    fd, tmp = tempfile.mkstemp(dir=d, prefix=".", suffix=".tmp")
    try:
        with os.fdopen(fd, "w") as f:
            f.write(text)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    except BaseException:
        with contextlib.suppress(FileNotFoundError):
            os.unlink(tmp)
        raise


def _read_text(path):
    try:
        with open(path) as f:
            return f.read()
    except FileNotFoundError:
        return ""


@contextlib.contextmanager
def _locked(name, block=True):
    """flock on outbox/<name>. Yields True when held; with block=False yields False if someone else holds it."""
    d = outbox_dir()
    os.makedirs(d, exist_ok=True)
    fd = os.open(os.path.join(d, name), os.O_CREAT | os.O_RDWR, 0o600)
    try:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | (0 if block else fcntl.LOCK_NB))
        except BlockingIOError:
            yield False
            return
        try:
            yield True
        finally:
            fcntl.flock(fd, fcntl.LOCK_UN)
    finally:
        os.close(fd)


@contextlib.contextmanager
def append_lock():
    """Held briefly by enqueue_habit and by every outbox rewrite so a rewrite cannot drop a new line."""
    with _locked("append.lock"):
        yield


# ------------------------------------------------------------------ habits -> tracker

def _verticalshell_homelab():
    cfg_path = os.environ.get("VERTICALSHELL_CONFIG") or os.path.expanduser("~/.config/verticalshell/config.json")
    try:
        with open(cfg_path) as f:
            return json.load(f).get("homelab", {})
    except Exception:
        return {}


def life_host():
    return os.environ.get("LIFE_HOST") or _verticalshell_homelab().get("lifeApiHost") or DEFAULT_HOST


def ssh_host():
    return os.environ.get("VERTICALSHELL_LAB_SSH_HOST") or _verticalshell_homelab().get("sshHost") or DEFAULT_SSH_HOST


def post_entries(url, payload):
    """POST JSON, return the parsed reply ({} if it is not JSON). Same request shape as life_action.post."""
    data = json.dumps(payload).encode()
    req = urllib.request.Request(url, data=data, method="POST", headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=HTTP_TIMEOUT) as r:
        body = r.read()
    try:
        return json.loads(body)
    except ValueError:
        return {}


def _parse_entry(line):
    try:
        e = json.loads(line)
    except ValueError:
        return None
    if not isinstance(e, dict):
        return None
    if not all(isinstance(e.get(k), str) and e[k] for k in ("id", "date", "habit")):
        return None
    if "status" not in e or not (e["status"] is None or isinstance(e["status"], str)):
        return None
    return e


def _read_ids(path):
    return {line.strip() for line in _read_text(path).splitlines() if line.strip()}


def _rejected_path(path):
    return os.path.join(os.path.dirname(path), "habits.rejected.jsonl")


def _clean_outbox(path, gone):
    """Atomically rewrite the outbox without the ids in `gone` (delivered or rejected) and without fake lines.

    Malformed lines move to habits.rejected.jsonl. Returns (dropped_fake, malformed) counts.
    """
    with append_lock():
        original = _read_text(path)
        keep, bad, fake = [], [], 0
        for line in original.splitlines():
            if not line.strip():
                continue
            e = _parse_entry(line)
            if e is None:
                bad.append(line)
            elif e.get("fake") is True:
                fake += 1
            elif e["id"] not in gone:
                keep.append(line)
        new = "".join(line + "\n" for line in keep)
        if new == original:
            return 0, 0
        if bad:
            with open(_rejected_path(path), "a") as f:
                f.writelines(line + "\n" for line in bad)
        _atomic_write(path, new)
        return fake, len(bad)


def _load_attempts(path):
    try:
        raw = json.loads(_read_text(path) or "{}")
    except ValueError:
        return {}
    return {k: v for k, v in raw.items() if isinstance(v, int)} if isinstance(raw, dict) else {}


def _http_error_text(e):
    """The tracker's own error text from a 4xx body (JSON {"error": ...} or plain text), else 'HTTP <code>'."""
    try:
        body = e.read().decode("utf-8", "replace").strip()
    except Exception:
        body = ""
    try:
        parsed = json.loads(body)
        if isinstance(parsed, dict) and parsed.get("error"):
            body = str(parsed["error"])
    except ValueError:
        pass
    return (body or f"HTTP {e.code}")[:200]


def _attempt(post, url, payload):
    """One post. ('ok', None), ('refused', text) for ok:false or a permanent HTTP 4xx, ('transport', text) otherwise.

    Only a refusal counts toward rejecting a line. Network errors, timeouts, HTTP 5xx, the 4xx codes in
    TRANSIENT_HTTP (a restarting tracker or a rate limit says nothing about the line) and replies that do
    not say ok one way or the other are outages: the flush stops and nothing is counted.
    """
    try:
        reply = post(url, payload)
    except urllib.error.HTTPError as e:
        try:
            if 400 <= e.code < 500 and e.code not in TRANSIENT_HTTP:
                return "refused", _http_error_text(e)
            return "transport", f"HTTP {e.code}"
        finally:
            e.close()
    except Exception as e:
        return "transport", _err(e)
    if isinstance(reply, dict):
        if reply.get("ok") is True:
            return "ok", None
        if "ok" in reply:
            return "refused", str(reply.get("error") or "tracker refused the write")[:200]
    return "transport", "unexpected tracker reply"


def _queued(path):
    return [e for e in map(_parse_entry, _read_text(path).splitlines()) if e]


def _has_content(path):
    try:
        return os.path.getsize(path) > 0
    except OSError:
        return False


def flush_habits(post=post_entries):
    """Post queued tracker writes one at a time, oldest first.

    A line leaves the outbox only after an `ok: true` reply. An outage (network error, timeout, HTTP 5xx,
    HTTP 404/408/425/429) stops the flush and keeps everything after it. A refusal (`ok: false` or any
    other HTTP 4xx) is counted per id in
    attempts.json: the first MAX_REFUSALS-1 stop the flush like an outage, the MAX_REFUSALS-th moves the line
    to habits.rejected.jsonl with the tracker's error text and the flush goes on with the next line. An id is
    recorded in sent_ids before the line is removed, so a crash between the two cannot send it twice.
    Lines flagged "fake" are dropped unsent.
    """
    base = outbox_dir()
    path = os.path.join(base, "habits.jsonl")
    ids_path = os.path.join(base, "sent_ids")
    attempts_path = os.path.join(base, "attempts.json")
    if not (_has_content(path) or _has_content(ids_path) or _has_content(attempts_path)):
        return {"sent": 0, "kept": 0, "rejected": 0, "dropped_fake": 0}
    sent_n = rejected_n = fake_n = 0
    error = None
    with _locked("habits.flush.lock", block=False) as got:
        if not got:
            return {"sent": 0, "kept": len(_queued(path)), "rejected": 0, "dropped_fake": 0, "busy": True}
        try:
            sent = _read_ids(ids_path)
            rejected = set()
            attempts = _load_attempts(attempts_path)
            while True:
                dropped, bad = _clean_outbox(path, sent | rejected)
                fake_n += dropped
                rejected_n += bad
                queue = _queued(path)
                if not queue:
                    break
                e = queue[0]
                url = f"http://{life_host()}:7476/habits/entries"
                user = os.environ.get("VERTICALSHELL_USER") or os.environ.get("USER") or "user"
                verdict, text = _attempt(post, url, {"user": user, "entries": {e["date"]: {e["habit"]: e["status"]}}})
                if verdict == "transport":
                    error = text
                    break
                if verdict == "refused":
                    attempts[e["id"]] = attempts.get(e["id"], 0) + 1
                    _atomic_write(attempts_path, json.dumps(attempts))
                    if attempts[e["id"]] < MAX_REFUSALS:
                        error = f"tracker refused {e['habit']} ({attempts[e['id']]}/{MAX_REFUSALS}): {text}"
                        break
                    with open(_rejected_path(path), "a") as f:  # keep the real tracker text with the line
                        f.write(json.dumps({**e, "error": text}) + "\n")
                    rejected.add(e["id"])
                    rejected_n += 1
                    del attempts[e["id"]]
                    _atomic_write(attempts_path, json.dumps(attempts))
                    continue
                with open(ids_path, "a") as f:
                    f.write(e["id"] + "\n")
                sent.add(e["id"])
                sent_n += 1
                if attempts.pop(e["id"], None) is not None:
                    _atomic_write(attempts_path, json.dumps(attempts))
            queued_ids = {e["id"] for e in _queued(path)}
            new_ids = "".join(i + "\n" for i in sorted(sent & queued_ids))
            if new_ids != _read_text(ids_path):
                _atomic_write(ids_path, new_ids)
            pruned = {k: v for k, v in attempts.items() if k in queued_ids}
            if pruned != attempts:
                _atomic_write(attempts_path, json.dumps(pruned))
        except Exception as ex:
            error = error or _err(ex)
        out = {"sent": sent_n, "kept": len(_queued(path)), "rejected": rejected_n, "dropped_fake": fake_n}
        if error:
            out["error"] = str(error)[:200]
        return out


# ------------------------------------------------------------------ lab (ssh)

def lab_dir():
    """Directory on the lab, relative to its home. VERTICALSHELL_DAY_LAB_DIR overrides (live checks use a test dir)."""
    rel = os.environ.get("VERTICALSHELL_DAY_LAB_DIR", "").strip() or DEFAULT_LAB_DIR
    parts = rel.split("/")
    if rel.startswith("/") or ".." in parts or "\n" in rel or "\0" in rel:
        raise ValueError(f"bad VERTICALSHELL_DAY_LAB_DIR {rel!r}: must be a path relative to the lab home")
    return rel


def _remote_dir(rel):
    return f'D="$HOME"/{shlex.quote(rel)}'


def _ssh(script, data):
    # BatchMode: never prompt (password, host key); a prompt on a detached sync would just hang until the timeout
    r = subprocess.run(["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5", ssh_host(), script], input=data,
                       capture_output=True, timeout=SSH_TIMEOUT)
    if r.returncode != 0:
        detail = (r.stderr or b"").decode("utf-8", "replace").strip()[:80]
        raise RuntimeError(f"ssh exit {r.returncode}: {detail}")


def ssh_append(rel, data):
    """Append bytes to <remote home>/<rel>/events.jsonl over ssh (creates the directory)."""
    _ssh(f'{_remote_dir(rel)}; mkdir -p "$D" && cat >> "$D/events.jsonl"', data)


def ssh_replace(rel, name, data):
    """Replace <lab home>/<rel>/<name> atomically (temp file then mv). `name` must be one of LAB_FILES.

    A killed transfer can leave a short temp file with `cat` still exiting 0, so the temp file's byte count
    must equal len(data) before the mv; otherwise the temp file is removed and the old file stays.
    """
    if name not in LAB_FILES:
        raise ValueError(f"refusing to write {name!r} on the lab")
    tmp = f'"$D/.{name}.tmp"'
    _ssh(
        f'{_remote_dir(rel)}; mkdir -p "$D" && cat > {tmp} && [ "$(wc -c < {tmp})" -eq {len(data)} ]'
        f' && mv {tmp} "$D/{name}" || {{ rm -f {tmp}; exit 1; }}',
        data,
    )


def flush_events(run=ssh_append):
    """Append the event lines not yet on the lab. The byte offset moves only after the append succeeded."""
    base = outbox_dir()
    path = os.path.join(base, "events.jsonl")
    off_path = os.path.join(base, "events.offset")
    with _locked("events.flush.lock", block=False) as got:
        if not got:
            return {"sent": 0, "dropped_fake": 0, "busy": True}
        try:
            try:
                size = os.path.getsize(path)
            except FileNotFoundError:
                return {"sent": 0, "dropped_fake": 0}
            try:
                offset = int(_read_text(off_path).strip() or 0)
            except ValueError:
                offset = 0
            if offset > size or offset < 0:
                offset = 0  # the log was rotated or truncated
            with open(path, "rb") as f:
                f.seek(offset)
                chunk = f.read(size - offset)
            end = chunk.rfind(b"\n") + 1  # only complete lines
            if end == 0:
                return {"sent": 0, "dropped_fake": 0}
            lines = chunk[:end].split(b"\n")[:-1]
            real = [line for line in lines if not _is_fake_line(line)]
            if real:
                run(lab_dir(), b"".join(line + b"\n" for line in real))
            _atomic_write(off_path, str(offset + end))  # fake lines are skipped but the offset moves past them
            return {"sent": len(real), "dropped_fake": len(lines) - len(real), "offset": offset + end}
        except Exception as ex:
            return {"sent": 0, "dropped_fake": 0, "error": _err(ex)}


def _is_fake_line(line):
    try:
        rec = json.loads(line)
    except ValueError:
        return False
    return isinstance(rec, dict) and rec.get("fake") is True


def _disabled():
    """True when the local failsafe file state_dir()/DISABLE exists (it forces the gate off)."""
    return os.path.exists(os.path.join(day_core.state_dir(), "DISABLE"))


def _state_core_bytes(now):
    """Bytes of today's state.json without heartbeat (carries `disabled` for staleness hashing)."""
    state = {**asdict(day_core.load_state(now)), "disabled": _disabled()}
    return json.dumps(state, indent=2).encode()


def _state_payloads(now):
    """(core, full) bytes of today's state.json. `core` has no heartbeat but does carry `disabled`, so a change
    in either decides whether the copy is stale. `full` is what goes to the lab: the same state plus
    "heartbeat", the ISO time of this sync (local TZ)."""
    state = {**asdict(day_core.load_state(now)), "disabled": _disabled()}
    core = json.dumps(state, indent=2).encode()
    full = json.dumps({**state, "heartbeat": now.isoformat()}, indent=2).encode()
    return core, full


def _config_payload():
    with open(day_core.CONFIG_PATH, "rb") as f:
        return f.read()


def _sent_at(hashes, key):
    """Epoch seconds of the last state.json upload to the lab (0 when unknown or corrupt)."""
    try:
        return float(hashes.get(f"{key}@sent", 0))
    except (TypeError, ValueError):
        return 0.0


def _load_hashes(path):
    """The lab-copy bookkeeping ({"<rel>/<name>": sha256, "<rel>/state.json@sent": epoch}); {} when missing or corrupt."""
    try:
        hashes = json.loads(_read_text(path) or "{}")
    except ValueError:
        return {}
    return hashes if isinstance(hashes, dict) else {}


def _lab_sources(now, need_full=True):
    """{name: (digest source, bytes to send)} for the files that live on the lab."""
    if need_full:
        core, full = _state_payloads(now)
        sources = {"state.json": (core, full)}
    else:
        sources = {"state.json": (_state_core_bytes(now), None)}
    if os.path.exists(day_core.CONFIG_PATH):
        data = _config_payload()
        sources["config.json"] = (data, data)
    wake = os.path.join(day_core.state_dir(), "wake.json")  # the sunrise tree's history (day_wake.py)
    if os.path.exists(wake):
        with open(wake, "rb") as f:
            data = f.read()
        sources["wake.json"] = (data, data)
    return sources


def _copy_due(name, key, digest, hashes, now):
    """True when the lab's copy of `name` is stale: changed since the last copy, or (state.json) heartbeat due."""
    heartbeat_due = name == "state.json" and now.timestamp() - _sent_at(hashes, key) >= HEARTBEAT_S
    return hashes.get(key) != digest or heartbeat_due


def copy_state(run=ssh_replace, clock=None):
    """Put today's state.json and the config on the lab, skipping files unchanged since the last copy.

    state.json is also re-sent when its heartbeat is HEARTBEAT_S old, even if the state itself is unchanged.
    So the heartbeat advances at most once per HEARTBEAT_S, not on every sync run.
    Does nothing under DAY_FAKE_NOW: a fake clock must never overwrite the lab's real state.
    """
    if os.environ.get("DAY_FAKE_NOW"):
        return {"copied": [], "skipped": "DAY_FAKE_NOW"}
    clock = clock or (lambda: datetime.now(day_core.TZ))
    hashes_path = os.path.join(outbox_dir(), "lab_copy.json")
    copied = []
    try:
        rel = lab_dir()
        hashes = _load_hashes(hashes_path)
        now = clock()
        sources = _lab_sources(now)
        error = None
        for name, (digest_src, data) in sources.items():
            digest = hashlib.sha256(digest_src).hexdigest()
            key = f"{rel}/{name}"
            if not _copy_due(name, key, digest, hashes, now):
                continue
            try:
                run(rel, name, data)
            except Exception as ex:
                error = _err(ex)
                break
            hashes[key] = digest
            if name == "state.json":
                hashes[f"{key}@sent"] = now.timestamp()
            copied.append(name)
        if copied:
            os.makedirs(os.path.dirname(hashes_path), exist_ok=True)
            _atomic_write(hashes_path, json.dumps(hashes))
        out = {"copied": copied}
        if error:
            out["error"] = error
        return out
    except Exception as ex:
        return {"copied": copied, "error": _err(ex)}


def _habits_queued():
    """True when habits.jsonl holds any non-blank line (the flush decides what is sendable, fake or rejected)."""
    return any(line.strip() for line in _read_text(os.path.join(outbox_dir(), "habits.jsonl")).splitlines())


def _events_pending():
    """True when events.jsonl has bytes past events.offset (same offset rules as flush_events)."""
    base = outbox_dir()
    try:
        size = os.path.getsize(os.path.join(base, "events.jsonl"))
    except FileNotFoundError:
        return False
    try:
        offset = int(_read_text(os.path.join(base, "events.offset")).strip() or 0)
    except ValueError:
        offset = 0
    if offset > size or offset < 0:
        offset = 0
    return size > offset


def sync_needed(clock=None):
    """Would a sync do anything? True when a habit write is queued, event lines are unsent, or the lab's
    state.json/config.json copy is stale (changed, or its heartbeat is HEARTBEAT_S old). Read-only.

    The auto-sync uses it to skip spawning a python (and an ssh) on every poll when nothing is pending.
    Any trouble while checking answers True: a needless sync is better than a missed one.
    """
    try:
        if _habits_queued() or _events_pending():
            return True
        clock = clock or (lambda: datetime.now(day_core.TZ))
        rel = lab_dir()
        hashes = _load_hashes(os.path.join(outbox_dir(), "lab_copy.json"))
        now = clock()
        for name, (digest_src, _) in _lab_sources(now, need_full=False).items():
            if _copy_due(name, f"{rel}/{name}", hashlib.sha256(digest_src).hexdigest(), hashes, now):
                return True
        return False
    except Exception:
        return True


# ------------------------------------------------------------------ the sync command and the auto sync

def sync_all(post=post_entries, append=ssh_append, replace=ssh_replace):
    """Flush habits, then events, then copy state/config. ok is False when any part reported an error."""
    habits = flush_habits(post=post)
    events = flush_events(run=append)
    state = copy_state(run=replace)
    ok = not any("error" in part for part in (habits, events, state))
    return {"ok": ok, "habits": habits, "events": events, "state": state}


def cmd_sync(env=None):
    """The explicit `day.py sync`. Refuses under DAY_FAKE_NOW so fake-clock data never reaches the real tracker."""
    env = os.environ if env is None else env
    if env.get("DAY_FAKE_NOW"):
        return {"ok": False, "error": "refusing to sync while DAY_FAKE_NOW is set"}
    result = sync_all()
    _mark_result(result)
    return result


def _fail_marker():
    return os.path.join(outbox_dir(), "sync_fail")


def _mark_result(result):
    """Failure marker for the auto-sync backoff: written after a failed sync, cleared after a good one."""
    try:
        if result.get("ok"):
            with contextlib.suppress(FileNotFoundError):
                os.unlink(_fail_marker())
        else:
            os.makedirs(outbox_dir(), exist_ok=True)
            _atomic_write(_fail_marker(), str(time.time()))
    except OSError:
        pass


def auto_sync_allowed(env=None):
    """Auto sync runs only when none of the test/fake-clock guard variables is set."""
    env = os.environ if env is None else env
    return not any(env.get(k) for k in AUTO_GUARD_VARS)


def _backed_off(path):
    try:
        return time.time() - float(_read_text(path)) < BACKOFF_S
    except ValueError:
        return False


def _day_script():
    return os.path.join(os.path.dirname(os.path.abspath(day_core.__file__)), "day.py")


def _spawn(cmd, lock_fd):
    """Start `cmd` fully detached (own session, no stdio). `lock_fd` is passed on, so the child keeps the
    auto_sync.lock flock for as long as it lives. Same environment; returns the pid."""
    if cmd and cmd[0] == sys.executable and "-S" not in cmd:
        cmd = [cmd[0], "-S", *cmd[1:]]
    proc = subprocess.Popen(cmd, start_new_session=True, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL, close_fds=True, pass_fds=(lock_fd,))
    return proc.pid


def _is_detached_sync(pid):
    """True only when `pid` is alive, leads its own process group (start_new_session made it so), and its
    command line is our `day.py sync`. A pid recycled by some other process fails at least one check."""
    try:
        if os.getpgid(pid) != pid:
            return False
        with open(os.path.join(PROC_ROOT, str(pid), "cmdline"), "rb") as f:
            args = [a.decode("utf-8", "replace") for a in f.read().split(b"\0") if a]
    except (OSError, ValueError):
        return False
    return any(os.path.basename(a) == "day.py" for a in args) and "sync" in args[1:]


def _kill_if_stale(lock_fd):
    """The lock is held. A holder whose pid file is older than STALE_LOCK_S is wedged: kill its process group,
    but only after confirming the pid really is our detached sync (see _is_detached_sync)."""
    if time.time() - os.fstat(lock_fd).st_mtime < STALE_LOCK_S:
        return
    try:
        pid = int(os.pread(lock_fd, 32, 0).decode().strip())
    except ValueError:
        return
    if pid > 1 and _is_detached_sync(pid):
        with contextlib.suppress(OSError):
            os.killpg(pid, signal.SIGKILL)


def auto_sync(argv, out, env=None, spawn=None):
    """Best-effort push after `state` and the actions: spawn one detached `day.py sync` and return at once.

    Spawns only after an ok result of `state` or an action, when the guard variables are unset, no failure
    marker is fresh, and no other detached sync holds auto_sync.lock. Never raises, never prints. The child
    runs the explicit `sync` command, which never spawns, so there is no recursion.
    """
    spawn = spawn or _spawn
    try:
        if not argv or not isinstance(out, dict) or not out.get("ok"):
            return
        if argv[0] != "state" and argv[0] not in day_core.ACTIONS:
            return
        if not auto_sync_allowed(env):
            return
        if _backed_off(_fail_marker()):
            return
        try:
            needed = sync_needed()
        except Exception:
            needed = True
        if not needed:
            return  # nothing queued, no heartbeat due, lab copy current: no python and no ssh this poll
        os.makedirs(outbox_dir(), exist_ok=True)
        fd = os.open(os.path.join(outbox_dir(), "auto_sync.lock"), os.O_CREAT | os.O_RDWR, 0o600)
        try:
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                _kill_if_stale(fd)
                return
            pid = spawn([sys.executable, _day_script(), "sync"], fd)
            if isinstance(pid, int):
                os.ftruncate(fd, 0)
                os.pwrite(fd, str(pid).encode(), 0)  # also refreshes the mtime the stale check reads
        finally:
            os.close(fd)  # the child's inherited copy keeps the flock
    except Exception:
        pass
