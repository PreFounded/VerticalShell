#!/usr/bin/env python3
"""Habits, todos and sleep summary for the Quickshell "Today" bar widget.

Sources (all optional, read-only, configured via LIFE_HOST / config.json):
- Habit Tracker     :7476 /data/<user>      full month history (streaks, 30-day rate)
- Status API        :8889 /api/habits       today's statuses
                          /api/habits/weekly
- Todo API          :9393 /todos            open todos
Sleep data comes from ~/.cache/quickshell-life/garmin.json when present
(optionally populated by garmin_fetch.py).
"""
import json
import math
import os
import re
import sys
import time
import urllib.request
from datetime import date, datetime, timedelta, timezone
from zoneinfo import ZoneInfo

def _verticalshell_cfg():
    cfg_path = os.environ.get("VERTICALSHELL_CONFIG") or os.path.expanduser("~/.config/verticalshell/config.json")
    try:
        with open(cfg_path) as f:
            return json.load(f)
    except Exception:
        return {}


_CFG = _verticalshell_cfg()
HOST = os.environ.get("LIFE_HOST") or _CFG.get("homelab", {}).get("lifeApiHost", "")
LIFE_USER = os.environ.get("VERTICALSHELL_USER") or os.environ.get("USER") or "user"
URLS = {
    "tracker": f"http://{HOST}:7476/data/{LIFE_USER}",
    "today": f"http://{HOST}:8889/api/habits",
    "weekly": f"http://{HOST}:8889/api/habits/weekly",
    "todos": f"http://{HOST}:9393/todos",  # scripts/day builds its own URLs from this one: keep it bare
    "todos_all": f"http://{HOST}:9393/todos?include_upcoming=true",
}
CACHE_DIR = os.path.join(os.environ.get("XDG_CACHE_HOME", os.path.expanduser("~/.cache")), "quickshell-life")
GARMIN_FILE = os.path.join(CACHE_DIR, "garmin.json")

KEPT = {"done", "prayed", "masjid", "qada", "partial"}  # counts toward streaks
DONE_STATUSES = {"done", "masjid", "prayed", "qada"}  # /api/habits/weekly parity
NEUTRAL = {"exempt"}  # skipped, doesn't break a streak


def get(url, timeout=6):
    req = urllib.request.Request(url, headers={"Accept-Encoding": "gzip"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        raw = r.read()
        if (r.headers.get("Content-Encoding") or "").lower() == "gzip":
            import gzip
            raw = gzip.decompress(raw)
        return json.loads(raw)


def safe(name):
    try:
        return get(URLS[name])
    except Exception as e:
        return {"_error": str(e)[:80]}


def get_garmin():
    try:
        with open(GARMIN_FILE) as f:
            return json.load(f)
    except Exception:
        return {}


def status_on(tracker, d, hid):
    m = tracker.get("months", {}).get(f"{d.year:04d}-{d.month:02d}")
    if not m:
        return None
    entries = m.get("entries", {})
    # Tracker writes zero-padded day keys ("01"). Unpadded fallback covers legacy data.
    day = entries.get(f"{d.day:02d}") or entries.get(str(d.day)) or {}
    return day.get(hid)


def habits_on(tracker, d):
    m = tracker.get("months", {}).get(f"{d.year:04d}-{d.month:02d}")
    return [h["id"] for h in (m or {}).get("habits", [])]


def streak(tracker, hid, today):
    """Consecutive kept days, counting today only if already kept."""
    d = today if status_on(tracker, today, hid) in KEPT else today - timedelta(days=1)
    n = 0
    for _ in range(400):
        s = status_on(tracker, d, hid)
        if s in KEPT:
            n += 1
        elif s not in NEUTRAL:
            break
        d -= timedelta(days=1)
    return n


def perfect_streak(tracker, today):
    def perfect(d):
        ids = habits_on(tracker, d)
        return bool(ids) and all(status_on(tracker, d, h) in KEPT | NEUTRAL for h in ids)
    d = today if perfect(today) else today - timedelta(days=1)
    n = 0
    while n < 400 and perfect(d):
        n += 1
        d -= timedelta(days=1)
    return n


def rate(tracker, today, days=30):
    kept = total = 0
    for i in range(1, days + 1):  # completed days only
        d = today - timedelta(days=i)
        for h in habits_on(tracker, d):
            s = status_on(tracker, d, h)
            if s in NEUTRAL:
                continue
            total += 1
            kept += s in KEPT
    return round(kept * 100 / total) if total else None


def day_pct(tracker, d):
    """Kept / all habits that day. Same rule as out["habits"]["pct"] (exempt counts in the total)."""
    ids = habits_on(tracker, d)
    if not ids:
        return None
    return round(sum(status_on(tracker, d, h) in KEPT for h in ids) * 100 / len(ids))


def short_name(n):
    # "Read Book (15m)" -> "Read Book"; "30m Language Practice - Core" -> "Language Practice Core"
    n = n.split(" (")[0].strip()
    n = re.sub(r"^\d+\s*(?:m|min|h)\s+", "", n)
    return re.sub(r"\s+[-–—]\s+", " ", n).strip()


def parse_due(s):
    if not s or s.startswith("0001"):
        return None
    try:
        return datetime.fromisoformat(s.replace("Z", "+00:00"))
    except Exception:
        return None


# ------------------------------------------------------------------ prayer times
# Local astronomical calculation (praytimes.org method), no network.
# Fajr/Isha twilight angles default to 18.2 deg (configurable via env or config.json),
# Asr uses Shafi'i (shadow factor 1), and Maghrib is at sunset.
_LOC = _CFG.get("location", {})
_lat_raw = os.environ.get("VERTICALSHELL_LAT")
_lng_raw = os.environ.get("VERTICALSHELL_LNG")
_tz_name = os.environ.get("VERTICALSHELL_TZ") or _LOC.get("tz") or ""
LAT = float(_lat_raw) if _lat_raw else (_LOC.get("lat") if _LOC.get("lat") is not None else None)
LNG = float(_lng_raw) if _lng_raw else (_LOC.get("lng") if _LOC.get("lng") is not None else None)
if _tz_name:
    TZ = datetime.now(ZoneInfo(_tz_name)).utcoffset().total_seconds() / 3600.0
else:
    TZ = datetime.now().astimezone().utcoffset().total_seconds() / 3600.0
_fajr_raw = os.environ.get("VERTICALSHELL_FAJR_ANGLE")
_isha_raw = os.environ.get("VERTICALSHELL_ISHA_ANGLE")
FAJR_ANGLE = float(_fajr_raw) if _fajr_raw else float(_LOC.get("fajrAngle", 18.2))
ISHA_ANGLE = float(_isha_raw) if _isha_raw else float(_LOC.get("ishaAngle", 18.2))
PRAYERS = ("Fajr", "Dhuhr", "Asr", "Maghrib", "Isha")


def _sun(jd):
    d = jd - 2451545.0
    g = math.radians((357.529 + 0.98560028 * d) % 360)
    q = (280.459 + 0.98564736 * d) % 360
    lam = math.radians((q + 1.915 * math.sin(g) + 0.020 * math.sin(2 * g)) % 360)
    e = math.radians(23.439 - 0.00000036 * d)
    ra = math.degrees(math.atan2(math.cos(e) * math.sin(lam), math.cos(lam))) / 15
    eqt = q / 15 - (ra % 24)
    decl = math.asin(math.sin(e) * math.sin(lam))
    return decl, eqt


_PRAYER_TIMES_CACHE = {}


def prayer_times(day):
    """Local wall-clock hours (float) for the five prayers on `day`, then sunrise at index 5."""
    if LAT is None or LNG is None:
        raise ValueError("location lat/lng not configured")
    ckey = (day, LAT, LNG, TZ)
    cached = _PRAYER_TIMES_CACHE.get(ckey)
    if cached is not None:
        return list(cached)
    a = (14 - day.month) // 12
    y, m = day.year + 4800 - a, day.month + 12 * a - 3
    jd = day.day + (153 * m + 2) // 5 + 365 * y + y // 4 - y // 100 + y // 400 - 32045 - 0.5  # midnight UT
    jd -= LNG / (15 * 24)
    lat = math.radians(LAT)

    def noon(h):
        return (12 - _sun(jd + h / 24)[1]) % 24

    def angle_time(angle, h, before):
        decl, _ = _sun(jd + h / 24)
        c = (-math.sin(math.radians(angle)) - math.sin(decl) * math.sin(lat)) / (math.cos(decl) * math.cos(lat))
        t = math.degrees(math.acos(max(-1, min(1, c)))) / 15
        return noon(h) + (-t if before else t)

    def asr(h):
        decl, _ = _sun(jd + h / 24)
        ang = -math.degrees(math.atan(1 / (1 + math.tan(abs(lat - decl)))))
        return angle_time(ang, h, False)

    raw = [angle_time(FAJR_ANGLE, 5, True), noon(12), asr(13), angle_time(0.833, 18, False), angle_time(ISHA_ANGLE, 18, False), angle_time(0.833, 6, True)]
    res = [t + TZ - LNG / 15 for t in raw]
    if len(_PRAYER_TIMES_CACHE) >= 16:
        _PRAYER_TIMES_CACHE.clear()
    _PRAYER_TIMES_CACHE[ckey] = tuple(res)
    return res


def sunrise_hour(day):
    """Local wall-clock hour (float) of sunrise on `day`, angle 0.833."""
    return prayer_times(day)[5]


def prayers_for(today):
    if LAT is None or LNG is None:
        return None
    def at(day, h):
        base = datetime(day.year, day.month, day.day, tzinfo=timezone(timedelta(hours=TZ)))
        return base + timedelta(minutes=round(h * 60))
    out = []
    for name, h in zip(PRAYERS, prayer_times(today)):
        t = at(today, h)
        out.append({"name": name, "short": name[0], "time": t.strftime("%H:%M"), "at": int(t.timestamp() * 1000)})
    tmr = today + timedelta(days=1)
    fajr = at(tmr, prayer_times(tmr)[0])
    return {"list": out, "fajrTomorrow": {"name": "Fajr", "time": fajr.strftime("%H:%M"), "at": int(fajr.timestamp() * 1000)}}


# ------------------------------------------------------------------ todos
MONTHS = "January|February|March|April|May|June|July|August|September|October|November|December"
DATE_PREFIX = re.compile(rf"^\W*\s*(?:{MONTHS})\s+\d{{1,2}}\s*:\s*", re.I)


def is_recurring(title):
    # Some todo backends omit recurrence fields and stamp a date prefix or "Daily Challenge"
    return bool(DATE_PREFIX.match(title)) or "daily challenge" in title.lower()


def _derive_today_weekly(tracker, today):
    """Derive /api/habits and /api/habits/weekly shapes directly from tracker."""
    month_key = f"{today.year:04d}-{today.month:02d}"
    month = (tracker.get("months") or {}).get(month_key) or {}
    habits_list = month.get("habits") or []
    entries = month.get("entries") or {}
    today_ent = entries.get(f"{today.day:02d}") or entries.get(str(today.day)) or {}

    today_habits = []
    for h in habits_list:
        today_habits.append({
            "id": h["id"],
            "name": h["name"],
            "status": today_ent.get(h["id"]) or "null",
            "color": h.get("color", "#89dceb"),
        })

    week_dates = [today - timedelta(days=i) for i in range(6, -1, -1)]
    day_labels = [d.strftime("%a") for d in week_dates]
    day_ents = []
    for d in week_dates:
        m = (tracker.get("months") or {}).get(f"{d.year:04d}-{d.month:02d}") or {}
        me = m.get("entries") or {}
        day_ents.append(me.get(f"{d.day:02d}") or me.get(str(d.day)) or {})

    weekly_habits = []
    for h in habits_list:
        hid = h["id"]
        day_statuses = [de.get(hid) or "null" for de in day_ents]
        done_count = sum(1 for st in day_statuses if st in DONE_STATUSES)
        weekly_habits.append({
            "name": h["name"],
            "color": h.get("color", "#89dceb"),
            "days": day_statuses,
            "pct": round(done_count / len(week_dates) * 100),
        })

    daily_pct = []
    n_habits = len(habits_list)
    for de in day_ents:
        done = sum(1 for h in habits_list if de.get(h["id"]) in DONE_STATUSES)
        daily_pct.append(round(done / n_habits * 100) if n_habits else 0)

    return {"habits": today_habits}, {"days": day_labels, "dailyPct": daily_pct, "habits": weekly_habits}


def _fetch_parallel(keys):
    import threading
    res = {}
    def _run(k):
        res[k] = safe(k)
    threads = [threading.Thread(target=_run, args=(k,)) for k in keys]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    return res


def main():
    res = _fetch_parallel(("tracker", "todos_all"))
    res["todos"] = res.pop("todos_all")
    sleep = get_garmin()

    today = date.today()
    tracker = res["tracker"] if "_error" not in res["tracker"] else {}

    if tracker:
        t, weekly_raw = _derive_today_weekly(tracker, today)
    else:
        fb = _fetch_parallel(("today", "weekly"))
        res.update(fb)
        t = fb["today"]
        weekly_raw = fb["weekly"] if "_error" not in fb["weekly"] else {}

    out = {"now": time.time(), "errors": {k: v["_error"] for k, v in res.items() if "_error" in v}}

    # Habits today + per-habit 7-day strip and streak
    weekly = {h["name"]: h for h in weekly_raw.get("habits", [])}
    habits = []
    for h in t.get("habits", []):
        w = weekly.get(h["name"], {})
        habits.append({
            "id": h["id"],
            "name": short_name(h["name"]),
            "prayer": h["name"] in ("Fajr", "Dhuhr", "Asr", "Maghrib", "Isha"),
            "status": h.get("status") or "null",
            "week": w.get("days", []),
            "weekPct": w.get("pct"),
            "streak": streak(tracker, h["id"], today) if tracker else None,
        })
    kept_today = sum(1 for h in habits if h["status"] in KEPT)
    rate30_v = rate(tracker, today) if tracker else None
    out["habits"] = {
        "list": habits,
        "kept": kept_today,
        "total": len(habits),
        "pct": round(kept_today * 100 / len(habits)) if habits else 0,
        "weekDays": weekly_raw.get("days", []),
        "weekPct": weekly_raw.get("dailyPct", []),
        "perfectStreak": perfect_streak(tracker, today) if tracker else None,
        "rate30": rate30_v,
        "best": max(habits, key=lambda h: h["streak"] or 0)["name"] if habits and tracker else None,
        "bestStreak": max((h["streak"] or 0) for h in habits) if habits and tracker else None,
    }

    out["prayers"] = prayers_for(today)

    # Todos: keep all items, ordered with no-due/due-today newest first, then upcoming by date.
    # Strip leading date stamps, split off a "Daily" tag, and label the due state.
    todos = []
    now = datetime.now().astimezone()
    raw = res["todos"] if "_error" not in res["todos"] else {}
    def order(td):
        due = parse_due(td.get("due_date"))
        later = due is not None and due.astimezone().date() > now.date()
        return (1, due.timestamp()) if later else (0, -td["id"])

    for td in sorted(raw.get("todos", []), key=order):
        if td.get("done"):
            continue
        due = parse_due(td.get("due_date"))
        title = td["title"]
        recurring = is_recurring(title)
        title = DATE_PREFIX.sub("", title).strip() or title
        tag = ""
        m = re.match(r"^daily challenge\s*[-–—:]\s*", title, re.I)
        if m and title[m.end():].strip():
            title, tag = title[m.end():].strip(), "Daily"
        state = ""
        if due:
            local = due.astimezone()
            if local.date() == now.date():
                state = "today"  # due later today, even if the exact hour passed
            elif local < now:
                state = "overdue"
            else:
                state = local.strftime("%a %-d %b")
        todos.append({"id": td["id"], "ids": [td["id"]], "title": title, "due": state,
                      "recurring": recurring, "tag": tag})
    out["todos"] = {"list": todos, "count": len(todos)}

    # Sleep: latest night + last 7 scores; stale if latest night is older than 1 day
    nights = sleep.get("nights") or []
    if nights:
        night = dict(nights[-1])
        nd = date.fromisoformat(night["date"])
        night["dateLabel"] = "Last night" if (today - nd).days <= 0 else nd.strftime("%a %b %-d")
        night["ageDays"] = (today - nd).days
        # Garmin dates a night by its wake-up day, so last night is today's date
        night["stale"] = night["ageDays"] > 0
        night["history"] = [{"label": date.fromisoformat(n["date"]).strftime("%a")[0], "score": n.get("score") or 0,
                             "isLast": n is nights[-1]} for n in nights[-7:]]
        scores = [n["score"] for n in nights[-7:] if n.get("score")]
        night["avg7"] = round(sum(scores) / len(scores)) if scores else None
        night["fetchedAt"] = sleep.get("fetchedAt", "")
        out["sleep"] = night
    else:
        out["sleep"] = None
    json.dump(out, sys.stdout)


if __name__ == "__main__":
    main()
