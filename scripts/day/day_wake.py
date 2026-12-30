"""The sunrise tree: the daily wake habit (press Space before the deadline).

Pure history maths plus the wake.json store. day_core composes it into the snapshot and the `wake` command.

Rules (design 2026-11-25):
- Each logical day (03:00 rollover) gets at most one record: "ontime" (press before the deadline), "late" (press
  after it, before the cutoff) or "rest" (rest day or the DISABLE failsafe seen during the wake window).
- No record by the cutoff (10:00) is a miss. Days with no record before today are misses too (machine off, no press).
- total = on-time mornings, never decreases. run = on-time mornings in a row, best = the longest run.
- Every 7th morning of a run earns a freeze (max 2 banked). A late or missed day spends one if banked: the run is
  kept (not increased). Otherwise the run resets to 0. Rest days change nothing.
- vigour (0.15..1) drives the tree's droop and colour: on-time +0.25, late -0.15, miss -0.35. Freeze or not.
- history: one char per day from `start`: o on time, l late, m miss, L / M late / miss covered by a freeze,
  r rest. The tree is drawn from it (one leaf per o, a fallen leaf per m/M).

wake.json: {"version": 1, "start": "YYYY-MM-DD", "days": {"YYYY-MM-DD": {"outcome": str, "at": ISO}}}.
`start` is the first day that counts; a log created after the cutoff starts the next day.
"""
import json
import os
import re
from contextlib import suppress
from datetime import date, timedelta

WAKE_FILE = "wake.json"
DEFAULT_SCREEN_ON = "06:30"
DEFAULT_DEADLINE = "06:45"
DEFAULT_CUTOFF = "10:00"
FREEZE_EVERY = 7
FREEZE_MAX = 2
OUTCOMES = ("ontime", "late", "rest")
VIGOUR_START = 1.0
VIGOUR_MIN = 0.15
VIGOUR_STEP = {"ontime": 0.25, "late": -0.15, "miss": -0.35}

_HHMM = re.compile(r"^([01]?\d|2[0-3]):([0-5]\d)$")


def _hhmm(value, default):
    if isinstance(value, str) and _HHMM.match(value.strip()):
        h, m = value.strip().split(":")
        return f"{int(h):02d}:{m}"
    return default


def wake_times(cfg):
    """(screen_on, deadline, cutoff) as "HH:MM" from the config. Bad or out-of-order values fall back to the
    defaults as a set, so the window always reads screen_on <= deadline <= cutoff."""
    cfg = cfg if isinstance(cfg, dict) else {}
    on = _hhmm(cfg.get("wake_screen_on"), DEFAULT_SCREEN_ON)
    dl = _hhmm(cfg.get("wake_deadline"), DEFAULT_DEADLINE)
    co = _hhmm(cfg.get("wake_cutoff"), DEFAULT_CUTOFF)
    if not (on <= dl <= co):
        return DEFAULT_SCREEN_ON, DEFAULT_DEADLINE, DEFAULT_CUTOFF
    return on, dl, co


def _iso_day(value):
    try:
        return date.fromisoformat(value) if isinstance(value, str) else None
    except ValueError:
        return None


def clean_log(raw):
    """A valid log from parsed JSON, or None when the shape is wrong. Bad day entries are dropped, not fatal."""
    if not isinstance(raw, dict) or not isinstance(raw.get("days", {}), dict):
        return None
    start = _iso_day(raw.get("start"))
    if start is None:
        return None
    days = {}
    for key, rec in raw.get("days", {}).items():
        if _iso_day(key) is None or not isinstance(rec, dict) or rec.get("outcome") not in OUTCOMES:
            continue
        days[key] = {"outcome": rec["outcome"], "at": rec.get("at") if isinstance(rec.get("at"), str) else None}
    return {"version": 1, "start": start.isoformat(), "days": days}


def new_log(start):
    return {"version": 1, "start": start.isoformat(), "days": {}}


def log_path(state_dir):
    return os.path.join(state_dir, WAKE_FILE)


def load_log(state_dir):
    """(log, status): status "ok", "missing" (log None) or "corrupt" (log None; never overwrite it)."""
    try:
        with open(log_path(state_dir)) as f:
            raw = json.load(f)
    except FileNotFoundError:
        return None, "missing"
    except (OSError, ValueError):
        return None, "corrupt"
    log = clean_log(raw)
    return (log, "ok") if log is not None else (None, "corrupt")


def save_log(state_dir, log):
    """Atomic write: temp file in the same dir, then os.replace."""
    import tempfile
    os.makedirs(state_dir, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=state_dir, prefix=".wake-", suffix=".tmp")
    try:
        with os.fdopen(fd, "w") as f:
            json.dump(log, f, indent=2)
        os.replace(tmp, log_path(state_dir))
    except BaseException:
        with suppress(FileNotFoundError):
            os.unlink(tmp)
        raise


def summarize(log, today, past_cutoff):
    """Run, best, total, freezes, vigour and the history string for `log` up to `today`.

    `past_cutoff`: today without a record already counts as a miss. Otherwise today is pending and left out.
    `today` (the record or None) and `freezeUsedToday` describe today's entry.
    """
    out = {"run": 0, "best": 0, "total": 0, "freezes": 0, "vigour": VIGOUR_START, "history": "",
           "today": None, "freezeUsedToday": False, "misses": 0}
    if not log:
        return out
    start = _iso_day(log.get("start"))
    days = log.get("days") or {}
    if start is None:
        return out
    known = [d for d in (_iso_day(k) for k in days) if d is not None]
    if known:
        start = min(start, min(known))
    run = best = total = freezes = misses = 0
    vigour = VIGOUR_START
    chars = []
    d = start
    while d <= today:
        rec = days.get(d.isoformat())
        if rec:
            outcome = rec["outcome"]
        elif d < today or past_cutoff:
            outcome = "miss"
        else:
            break  # today, still pending
        frozen = False
        if outcome == "ontime":
            run += 1
            total += 1
            if run % FREEZE_EVERY == 0:
                freezes = min(FREEZE_MAX, freezes + 1)
        elif outcome in ("late", "miss"):
            if outcome == "miss":
                misses += 1
            if freezes > 0:
                freezes -= 1
                frozen = True
            else:
                run = 0
        if outcome in VIGOUR_STEP:
            vigour = min(1.0, max(VIGOUR_MIN, vigour + VIGOUR_STEP[outcome]))
        best = max(best, run)
        ch = {"ontime": "o", "late": "l", "miss": "m", "rest": "r"}[outcome]
        chars.append(ch.upper() if frozen else ch)
        if d == today:
            out["today"] = dict(rec) if rec else {"outcome": "miss", "at": None}
            out["freezeUsedToday"] = frozen
        d += timedelta(days=1)
    out.update(run=run, best=best, total=total, freezes=freezes, vigour=round(vigour, 3),
               history="".join(chars), misses=misses)
    return out
