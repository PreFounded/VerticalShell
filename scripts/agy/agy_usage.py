#!/usr/bin/env python3
"""Antigravity (agy) usage limits for the Quickshell verticalshell widget.

Prints one JSON object:
- limits: Gemini + Claude/GPT 5h session & weekly utilization, fetched from an optional remote
  usage cache when fresh (<100ms), or from native `agy usage --json`.
  Converted from remaining_fraction to used % so it matches ClaudeTile's visual mental model.
  Adaptive cache TTL: 180s while an interactive `agy` session is running, 900s while idle.
- running: combined live interactive `agy` session count (local + remote).
- running_local / running_remote: per-machine counts.
- heavy_sessions: optional list of heavy sessions reported by the remote host.
- model: configured default model from ~/.gemini/antigravity-cli/settings.json.
"""
import json
import os
import sys
import time

HOME = os.path.expanduser("~")
SETTINGS = os.path.join(HOME, ".gemini", "antigravity-cli", "settings.json")
CACHE_DIR = os.path.join(os.environ.get("XDG_CACHE_HOME", os.path.join(HOME, ".cache")), "quickshell-agy")
API_CACHE = os.path.join(CACHE_DIR, "api.json")
REMOTE_USAGE_URL = os.environ.get("AGY_REMOTE_USAGE_URL") or os.environ.get("AGY_LAB_USAGE_URL", "")
REMOTE_TIMEOUT = 1.0
ACTIVE_TTL = 180
IDLE_TTL = 900
MIN_RETRY = 60

NON_SESSION_SUBCMDS = {
    "acp", "agent", "agents", "changelog", "help", "install",
    "mcp", "mic-serve", "models", "plugin", "plugins", "quota",
    "remote-control", "update", "usage",
}


def load_json(path, default):
    try:
        with open(path) as f:
            return json.load(f)
    except Exception:
        return default


def save_json(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        json.dump(data, f)
    os.replace(tmp, path)


def running_sessions():
    uid = os.getuid()
    me = os.getpid()
    count = 0
    try:
        entries = os.listdir("/proc")
    except Exception:
        return 0
    for name in entries:
        if not name.isdigit():
            continue
        pid = int(name)
        if pid == me:
            continue
        proc_dir = f"/proc/{name}"
        try:
            if os.stat(proc_dir).st_uid != uid:
                continue
            with open(f"{proc_dir}/cmdline", "rb") as f:
                raw = f.read()
        except Exception:
            continue
        if not raw or b"agy" not in raw:
            continue
        args = [a.decode("utf-8", "ignore") for a in raw.rstrip(b"\0").split(b"\0") if a]
        if not args or os.path.basename(args[0]) != "agy":
            continue
        # Skip non-session subcommands and headless /usage or /quota probes
        rest = args[1:]
        if any(a in ("/usage", "/quota", "--help", "-h", "--version") for a in rest):
            continue
        first_pos = next((a for a in rest if not a.startswith("-")), None)
        if first_pos in NON_SESSION_SUBCMDS:
            continue
        if "-p" in rest or "--print" in rest or "--prompt" in rest:
            continue
        count += 1
    return count


def parse_iso_epoch(iso):
    if not iso:
        return None
    from datetime import datetime
    try:
        return datetime.fromisoformat(iso.replace("Z", "+00:00")).timestamp()
    except Exception:
        return None


def window_reset_passed(cached, now):
    fetched = cached.get("_fetched", 0)
    if now - fetched < MIN_RETRY:
        return False
    for group_key in ("gemini", "models_3p"):
        grp = cached.get(group_key) or {}
        for win_key in ("session", "weekly"):
            ts = parse_iso_epoch((grp.get(win_key) or {}).get("resets_at"))
            if ts and fetched < ts <= now:
                return True
    return False


def parse_response_tsv(resp):
    """Fallback map {(group_lower, bucket_lower): rem_fraction} from text TSV."""
    fallback = {}
    for line in (resp or "").splitlines():
        parts = [p.strip() for p in line.split("\t")]
        if len(parts) >= 3 and parts[2].endswith("%"):
            try:
                fallback[(parts[0].lower(), parts[1].lower())] = float(parts[2][:-1]) / 100.0
            except ValueError:
                pass
    return fallback


def parse_usage_payload(d):
    groups = ((d.get("command") or {}).get("data") or {}).get("groups") or []
    tsv_map = parse_response_tsv(d.get("response", ""))
    parsed = {}
    for g in groups:
        gname = (g.get("name") or "").strip()
        gl = gname.lower()
        if "gemini" in gl:
            gkey = "gemini"
        elif "claude" in gl or "gpt" in gl or "3p" in gl:
            gkey = "models_3p"
        else:
            continue
        gout = {}
        for b in g.get("buckets") or []:
            if b.get("disabled"):
                continue
            bid = (b.get("id") or "").lower()
            bname = (b.get("name") or "").strip()
            bl = bname.lower()
            win = (b.get("window") or "").lower()
            if win == "5h" or "5h" in bid or "five hour" in bl:
                wkey = "session"
            elif win == "weekly" or "weekly" in bid or "weekly" in bl:
                wkey = "weekly"
            else:
                continue
            if "remaining_fraction" in b and b["remaining_fraction"] is not None:
                rem = float(b["remaining_fraction"])
            else:
                rem = tsv_map.get((gl, bl), 0.0)
            rem = max(0.0, min(1.0, rem))
            used_pct = round((1.0 - rem) * 100.0, 1)
            gout[wkey] = {
                "pct": used_pct,
                "rem_pct": round(rem * 100.0, 1),
                "resets_at": b.get("reset_time") or "",
            }
        if gout:
            parsed[gkey] = gout
    return parsed


def iso_utc(epoch):
    from datetime import datetime, timezone
    return datetime.fromtimestamp(epoch, timezone.utc).isoformat().replace("+00:00", "Z")


def fetch_remote():
    """Fetch optional remote usage cache if configured and reachable within REMOTE_TIMEOUT."""
    if not REMOTE_USAGE_URL:
        return None
    import urllib.request
    try:
        req = urllib.request.Request(REMOTE_USAGE_URL, headers={"Accept": "application/json"})
        with urllib.request.urlopen(req, timeout=REMOTE_TIMEOUT) as resp:
            if resp.status != 200:
                return None
            data = json.loads(resp.read().decode("utf-8", "ignore"))
            return data if isinstance(data, dict) else None
    except Exception:
        return None


def extract_remote_meta(remote_data):
    """Return (running_remote, heavy_sessions) from remote response."""
    if not isinstance(remote_data, dict):
        return 0, []
    agy_data = remote_data.get("agy") if isinstance(remote_data.get("agy"), dict) else {}
    raw_run = remote_data.get("running_remote")
    if raw_run is None:
        raw_run = agy_data.get("running_remote")
    if raw_run is None:
        raw_run = agy_data.get("running")
    try:
        if isinstance(raw_run, list):
            running_remote = len(raw_run)
        else:
            running_remote = max(0, int(raw_run)) if raw_run is not None else 0
    except (TypeError, ValueError):
        running_remote = 0

    heavy = remote_data.get("heavy_sessions")
    if heavy is None:
        heavy = agy_data.get("heavy_sessions")
    if not isinstance(heavy, list):
        heavy = []
    return running_remote, heavy


def limits_from_remote(remote_data, now):
    """Convert fresh remote agy limits to our local schema, or return None if unavailable/stale."""
    if not isinstance(remote_data, dict) or not remote_data.get("ok"):
        return None
    agy_data = remote_data.get("agy")
    if not isinstance(agy_data, dict) or not agy_data.get("ok"):
        return None
    agy_stale = agy_data.get("stale") if "stale" in agy_data else remote_data.get("stale")
    if agy_stale is not False:
        return None
    gemini = agy_data.get("gemini")
    models_3p = agy_data.get("models_3p")
    if not gemini and not models_3p:
        return None
    fetched_at = agy_data.get("fetched_at") or remote_data.get("pushed_at") or ""
    fetched_ts = parse_iso_epoch(fetched_at)
    if fetched_ts is not None and (now - fetched_ts) > IDLE_TTL:
        return None
    ts = fetched_ts if fetched_ts is not None else now
    out = {
        "ok": True,
        "source": "remote",
        "stale": False,
        "fetched_at": fetched_at if fetched_at else iso_utc(ts),
        "_fetched": ts,
    }
    if gemini:
        out["gemini"] = gemini
    if models_3p:
        out["models_3p"] = models_3p
    return out


def fetch_limits(running, cached_only=False, force=False, remote_data=None):
    cached = load_json(API_CACHE, None)
    now = time.time()
    if cached_only:
        if cached:
            out = dict(cached)
            fetched_ts = out.get("_fetched", 0) or parse_iso_epoch(out.get("fetched_at")) or 0
            if "fetched_at" not in out and fetched_ts:
                out["fetched_at"] = iso_utc(fetched_ts)
            out["stale"] = bool(out.get("stale")) or (out.get("ok") is True and fetched_ts > 0 and (now - fetched_ts) > IDLE_TTL)
            return out
        return {"ok": False, "pending": True, "stale": False, "fetched_at": ""}

    # Prefer fresh remote cache (<100ms) when not forcing a local probe
    if not force:
        remote_limits = limits_from_remote(remote_data, now)
        if remote_limits:
            running_remote, heavy = extract_remote_meta(remote_data)
            remote_limits["_running_remote"] = running_remote
            remote_limits["_heavy_sessions"] = heavy
            if cached != remote_limits:
                try:
                    save_json(API_CACHE, remote_limits)
                except Exception:
                    pass
            return dict(remote_limits)

    ttl = ACTIVE_TTL if running > 0 else IDLE_TTL
    if not force and cached and cached.get("ok") and (now - cached.get("_fetched", 0) < ttl) and not window_reset_passed(cached, now):
        out = dict(cached)
        fetched_ts = out.get("_fetched", 0) or parse_iso_epoch(out.get("fetched_at")) or 0
        if "fetched_at" not in out and fetched_ts:
            out["fetched_at"] = iso_utc(fetched_ts)
        out["stale"] = bool(out.get("stale")) or (fetched_ts > 0 and (now - fetched_ts) > IDLE_TTL)
        return out

    out = {"ok": False, "source": "local", "stale": False, "fetched_at": iso_utc(now), "_fetched": now}
    try:
        import shutil
        import subprocess
        agy_bin = shutil.which("agy") or os.path.join(HOME, ".local", "bin", "agy")
        if not os.path.exists(agy_bin):
            raise RuntimeError("agy binary not found")
        proc = subprocess.run(
            [agy_bin, "usage", "--json"],
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=15,
        )
        if proc.returncode != 0:
            err = (proc.stderr or proc.stdout or f"exit {proc.returncode}").strip()
            raise RuntimeError(err.splitlines()[-1][:80] if err else f"exit {proc.returncode}")
        raw = proc.stdout.strip()
        # Handle any leading spinner/log lines before JSON object
        idx = raw.find("{")
        if idx < 0:
            raise RuntimeError("empty usage response")
        d = json.loads(raw[idx:])
        if d.get("status") != "SUCCESS":
            raise RuntimeError(str(d.get("error") or d.get("status") or "usage failed")[:80])
        parsed = parse_usage_payload(d)
        if not parsed:
            raise RuntimeError("no quota groups returned")
        out.update(parsed)
        out["ok"] = True
        out["stale"] = False
        out["fetched_at"] = iso_utc(now)
    except Exception as e:
        if cached and cached.get("ok"):
            cached = dict(cached)
            cached["stale"] = True
            cached["error"] = str(e)[:80]
            if "fetched_at" not in cached and cached.get("_fetched"):
                cached["fetched_at"] = iso_utc(cached["_fetched"])
            cached["_fetched"] = now - ttl + MIN_RETRY
            out = cached
        else:
            out["error"] = str(e)[:80]
    try:
        save_json(API_CACHE, out)
    except Exception:
        pass
    return dict(out)


def main():
    cached_only = "--cached" in sys.argv
    force = "--force" in sys.argv
    running_local = running_sessions()
    remote_data = None if cached_only else fetch_remote()
    running_remote, heavy_sessions = extract_remote_meta(remote_data)
    limits = fetch_limits(running_local + running_remote, cached_only=cached_only, force=force, remote_data=remote_data)
    if cached_only:
        running_remote = int(limits.get("_running_remote", 0) or 0)
        heavy_sessions = limits.get("_heavy_sessions") if isinstance(limits.get("_heavy_sessions"), list) else []
    limits.pop("_fetched", None)
    limits.pop("_running_remote", None)
    limits.pop("_heavy_sessions", None)
    settings = load_json(SETTINGS, {})
    now = time.time()
    result = {
        "limits": limits,
        "running": running_local + running_remote,
        "running_local": running_local,
        "running_remote": running_remote,
        "heavy_sessions": heavy_sessions,
        "model": settings.get("model") or "",
        "now": now,
    }
    json.dump(result, sys.stdout)


if __name__ == "__main__":
    main()
