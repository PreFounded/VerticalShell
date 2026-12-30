#!/usr/bin/env python3
"""Claude usage stats for the Quickshell bar widget.

Prints one JSON object:
- limits: 5h session + weekly utilization from the Anthropic OAuth usage endpoint
  (same numbers as /usage in Claude Code). Cached ~60s.
- local: token/message stats parsed from ~/.claude/projects/*.jsonl, cached per file
  by (size, mtime) so only changed transcripts are re-read.
"""
import json
import os
import sys
import time
from collections import defaultdict
from datetime import date, datetime, timedelta

HOME = os.path.expanduser("~")
CREDS = os.path.join(HOME, ".claude", ".credentials.json")
PROJECTS = os.path.join(HOME, ".claude", "projects")
CACHE_DIR = os.path.join(os.environ.get("XDG_CACHE_HOME", os.path.join(HOME, ".cache")), "quickshell-claude")
API_CACHE = os.path.join(CACHE_DIR, "api.json")
FILE_CACHE = os.path.join(CACHE_DIR, "files.json")
API_TTL = 55
DAYS = 7


def load_json(path, default):
    try:
        with open(path) as f:
            return json.load(f)
    except Exception:
        return default


def save_json(path, data):
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        json.dump(data, f)
    os.replace(tmp, path)


def fetch_limits():
    cached = load_json(API_CACHE, None)
    if cached and time.time() - cached.get("_fetched", 0) < API_TTL:
        return cached
    out = {"ok": False, "_fetched": time.time()}
    try:
        import urllib.request
        oauth = load_json(CREDS, {}).get("claudeAiOauth", {})
        token = oauth.get("accessToken")
        out["plan"] = oauth.get("subscriptionType") or ""
        if not token:
            raise RuntimeError("no token")
        if oauth.get("expiresAt", 0) / 1000 < time.time():
            raise RuntimeError("token expired, open Claude Code to refresh")
        req = urllib.request.Request(
            "https://api.anthropic.com/api/oauth/usage",
            headers={
                "Authorization": f"Bearer {token}",
                "anthropic-beta": "oauth-2025-04-20",
                "User-Agent": "claude-code/2.0",
            },
        )
        with urllib.request.urlopen(req, timeout=8) as r:
            d = json.load(r)
        for key, name in (("five_hour", "session"), ("seven_day", "weekly"),
                          ("seven_day_opus", "weekly_opus"), ("seven_day_sonnet", "weekly_sonnet")):
            v = d.get(key)
            if v:
                out[name] = {"pct": v.get("utilization") or 0, "resets_at": v.get("resets_at")}
        ex = d.get("extra_usage") or {}
        out["extra_enabled"] = bool(ex.get("is_enabled"))
        out["ok"] = True
    except Exception as e:  # keep last good numbers, flag stale
        if cached and cached.get("ok"):
            cached["stale"] = str(e)[:80]
            cached["_fetched"] = time.time() - API_TTL + 20  # retry in ~20s
            out = cached
        else:
            out["error"] = str(e)[:80]
    try:
        save_json(API_CACHE, out)
    except Exception:
        pass
    return out


def parse_file(path):
    """Return per-hour buckets keyed 'YYYY-MM-DDTHH' (local time) + session id."""
    buckets = defaultdict(lambda: {"in": 0, "out": 0, "cc": 0, "cr": 0, "msgs": 0, "models": {}})
    seen = set()
    with open(path, "rb") as f:
        for raw in f:
            if b'"usage"' not in raw or b'"assistant"' not in raw:
                continue
            try:
                d = json.loads(raw)
            except Exception:
                continue
            msg = d.get("message") or {}
            u = msg.get("usage")
            ts = d.get("timestamp")
            if not u or not ts:
                continue
            key = (msg.get("id"), d.get("requestId"))
            if key in seen:
                continue
            seen.add(key)
            try:
                t = datetime.fromisoformat(ts.replace("Z", "+00:00")).astimezone()
            except Exception:
                continue
            b = buckets[t.strftime("%Y-%m-%dT%H")]
            b["in"] += u.get("input_tokens", 0) or 0
            b["out"] += u.get("output_tokens", 0) or 0
            b["cc"] += u.get("cache_creation_input_tokens", 0) or 0
            b["cr"] += u.get("cache_read_input_tokens", 0) or 0
            b["msgs"] += 1
            m = msg.get("model") or "?"
            if m != "<synthetic>":
                b["models"][m] = b["models"].get(m, 0) + (u.get("output_tokens", 0) or 0)
    return dict(buckets)


def local_stats():
    os.makedirs(CACHE_DIR, exist_ok=True)
    cache = load_json(FILE_CACHE, {})
    cutoff = time.time() - (DAYS + 1) * 86400
    new_cache = {}
    dirty = False
    for root, _, files in os.walk(PROJECTS):
        for fn in files:
            if not fn.endswith(".jsonl"):
                continue
            p = os.path.join(root, fn)
            try:
                st = os.stat(p)
            except OSError:
                continue
            if st.st_mtime < cutoff:
                continue
            c = cache.get(p)
            if c and c["size"] == st.st_size and c["mtime"] == st.st_mtime:
                new_cache[p] = c
                continue
            try:
                rel = os.path.relpath(p, PROJECTS).split(os.sep)
                new_cache[p] = {"size": st.st_size, "mtime": st.st_mtime, "project": rel[0],
                                "sub": "subagents" in rel, "b": parse_file(p)}
                dirty = True
            except Exception:
                pass
    if dirty or len(new_cache) != len(cache):
        try:
            save_json(FILE_CACHE, new_cache)
        except Exception:
            pass

    now = datetime.now().astimezone()
    today = now.strftime("%Y-%m-%d")
    days = [(now - timedelta(days=i)).strftime("%Y-%m-%d") for i in range(DAYS - 1, -1, -1)]
    hourly = [0] * 24
    daily = {d: 0 for d in days}
    tot = {"in": 0, "out": 0, "cc": 0, "cr": 0, "msgs": 0}
    models = defaultdict(int)
    projects = defaultdict(int)
    sessions_today = 0
    last_ts = None
    for p, c in new_cache.items():
        active_today = False
        for hk, b in c["b"].items():
            day, hour = hk[:10], int(hk[11:13])
            work = b["in"] + b["out"] + b["cc"]
            if day in daily:
                daily[day] += work
            if day != today:
                continue
            active_today = True
            hourly[hour] += work
            for k in tot:
                tot[k] += b[k]
            for m, n in b["models"].items():
                models[m] += n
            projects[c["project"]] += work
            if last_ts is None or hk > last_ts:
                last_ts = hk
        # count interactive sessions only (skip subagents and claude-mem observer runs)
        if active_today and not c.get("sub") and "observer" not in c["project"]:
            sessions_today += 1

    def nice_project(name):
        if "claude-mem" in name or "observer" in name:
            return "claude-mem"
        home = HOME.replace("/", "-")
        n = name.replace(home, "~", 1) if name.startswith(home) else name
        return n.replace("-", "/") if n != "~" else "~"

    def nice_model(m):
        m = m.replace("claude-", "")
        parts = m.split("-")
        if parts and parts[-1].isdigit() and len(parts[-1]) == 8:  # drop date suffix
            parts = parts[:-1]
        if len(parts) >= 3 and parts[1].isdigit():
            return f"{parts[0].capitalize()} {'.'.join(parts[1:])}"
        return m

    top_models = sorted(models.items(), key=lambda x: -x[1])[:3]
    msum = sum(n for _, n in top_models) or 1
    return {
        "today": tot,
        "today_tokens": tot["in"] + tot["out"] + tot["cc"],
        "sessions_today": sessions_today,
        "hourly": hourly,
        "current_hour": now.hour,
        "daily": [{"day": d, "label": date.fromisoformat(d).strftime("%a")[0], "tokens": daily[d]} for d in days],
        "week_tokens": sum(daily.values()),
        "models": [{"name": nice_model(m), "share": round(n * 100 / msum)} for m, n in top_models],
        "projects": [{"name": nice_project(k), "tokens": v} for k, v in sorted(projects.items(), key=lambda x: -x[1])[:3]],
    }


def running_sessions():
    count = 0
    try:
        for name in os.listdir("/proc"):
            if not name.isdigit():
                continue
            try:
                with open(f"/proc/{name}/comm", "rb") as f:
                    if f.read() == b"claude\n":
                        count += 1
            except OSError:
                continue
    except OSError:
        return 0
    return count


def main():
    result = {"limits": fetch_limits(), "running": running_sessions(), "now": time.time()}
    try:
        result["local"] = local_stats()
    except Exception as e:
        result["local"] = None
        result["local_error"] = str(e)[:80]
    result["limits"].pop("_fetched", None)
    json.dump(result, sys.stdout)


if __name__ == "__main__":
    main()
