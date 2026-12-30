"""Core data model, config, sunrise and day key for the day-structure tool.

Prayer and sunrise maths live in ../life/life_stats.py; this module only wraps them.

compute() prayer entries carry fields the actions and the UI must use rather than re-derive:
- snoozeOffered: True when a snooze may be taken right now (status "due", at least
  SNOOZE_LEAD_MIN after adhan, snoozes left, window not too short). The snooze action must
  check this (or status "due" plus snoozesLeft > 0 and the lead) and reject otherwise.
- autoMark: True when the [praying] timer has expired and the prayer is not yet marked. The
  status is already "done" and the gate lifted; the CLI must write the tracker mark and persist
  `marked` so the flag clears on the next call.
- status "praying" keeps gate mode "prayer" up (countdown) until the timer ends.
- prayingUntil: ISO-8601 end of the active praying timer when status is "praying"; None in every
  other case (no timer, invalid timer, expired timer).
- status "bypassed": the "prayer:NAME" bypass skipped this window's ladder; never gates.
- a prayer whose tracker habit (configured via `prayer_habits` in config.json) has a PRAYER_DONE status is "done" whatever the local
  state says (even when marked from another client).
- Isha's takeover is capped at 30 min before WINDDOWN_START (see _takeover_at): its window ends after the rollover.
- The morning gate engages at fajr while the morning list is open (idle_seen_at no longer matters).
- snapshot.gateMissing is true when morning is open after fajr and the gate is still none (not rest day, not
  disabled, not stale clock). That should not happen; the CLI logs a gate_missing event once per day.
- `state` returns gate {"mode": "none", "reason": "stale_clock"} when the saved state is from a later day than
  the clock (every action is refused then, so a gate would have no bypass).
"""
import copy
import inspect
import json
import os
import re
import subprocess
import sys
import tempfile
import uuid
from concurrent.futures import ThreadPoolExecutor
import fcntl
from contextlib import contextmanager, suppress
from dataclasses import asdict, dataclass, field
from dataclasses import fields as dataclass_fields
from datetime import datetime, timedelta
from zoneinfo import ZoneInfo

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "life"))
import life_stats  # noqa: E402
import day_wake  # noqa: E402

_tz_name = os.environ.get("VERTICALSHELL_TZ")
TZ = ZoneInfo(_tz_name) if _tz_name else datetime.now().astimezone().tzinfo
DAY_ROLLOVER = timedelta(hours=3)
CONFIG_PATH = os.path.expanduser("~/.config/verticalshell-day/config.json")
STATE_DIR = os.path.expanduser("~/.local/state/verticalshell/day")  # default; state_dir() honours VERTICALSHELL_DAY_DIR
STATE_FILE = "state.json"
EVENTS_FILE = "events.jsonl"

# Prayer ladder and gate timings. Shared by the engine (compute) and the actions (Task 4).
SNOOZE_LEAD_MIN = 10  # first snooze is offered this long after adhan
SNOOZE_MIN = 15  # length of one snooze
MAX_SNOOZES = 2
TAKEOVER_BEFORE_END_MIN = 30  # takeover this long before the window ends, whatever snoozes are left
PRAYING_MIN = 10  # length of the [praying] timer
WINDDOWN_BYPASS_MIN = 30
MORNING_BYPASS_MIN = 5    # a morning bypass is a short laptop window, the list stays open
MORNING_BYPASS_MAX = 2    # per day
WINDDOWN_START = "21:00"
WAKE_FLOOR_BEFORE_FAJR_MIN = 90  # activity earlier than this before fajr is not a wake (night session past the rollover)

DEFAULT_CONFIG = {
    "prayer_habits": {},
    "phases": [
        {
            "id": "morning",
            "name": "Morning",
            "items": [
                {"id": "hydrate", "label": "Water", "habit": None, "source": "habit"},
                {"id": "breakfast", "label": "Breakfast", "habit": None, "source": "habit"},
                {"id": "plan", "label": "Plan the day", "habit": None, "source": "habit"},
            ],
        },
        {
            "id": "work",
            "name": "Work",
            "items": [
                {"id": "focus", "label": "Focus block", "habit": None, "source": "habit"},
                {"id": "review", "label": "Inbox review", "habit": None, "source": "habit"},
            ],
        },
        {
            "id": "winddown",
            "name": "Winddown",
            "items": [
                {"id": "tidy", "label": "Desk reset", "habit": None, "source": "habit"},
                {"id": "read", "label": "Read", "habit": None, "source": "habit"},
                {"id": "sleep_prep", "label": "Sleep prep", "habit": None, "source": "habit"},
            ],
        },
    ],
}


def day_key(now):
    """The logical day a moment belongs to. Days roll over at 03:00 local time."""
    return (now.astimezone(TZ) - DAY_ROLLOVER).date()


def _local(day, hour):
    base = datetime(day.year, day.month, day.day, tzinfo=TZ)
    return base + timedelta(minutes=round(hour * 60))


def sunrise_for(day):
    return _local(day, life_stats.sunrise_hour(day))


def _valid_config(cfg):
    return isinstance(cfg, dict) and isinstance(cfg.get("phases"), list) and len(cfg["phases"]) > 0


def load_config(path=None):
    """Read the config, writing DEFAULT_CONFIG first if the file is missing.

    A corrupt, wrong-shaped or unwritable config returns the defaults without raising.
    """
    path = path or CONFIG_PATH
    try:
        with open(path) as f:
            cfg = json.load(f)
    except FileNotFoundError:
        cfg = copy.deepcopy(DEFAULT_CONFIG)
        try:
            os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
            with open(path, "w") as f:
                json.dump(cfg, f, indent=2)
        except OSError:
            pass
        return cfg
    except (OSError, ValueError):
        return copy.deepcopy(DEFAULT_CONFIG)
    if _valid_config(cfg):
        return cfg
    return copy.deepcopy(DEFAULT_CONFIG)


def prayers_for_day(day):
    """Five prayers for `day` as {name, at, window_end}, all aware datetimes in local TZ.

    window_end is the next prayer's start. Fajr ends at sunrise, Isha ends at tomorrow's Fajr.
    """
    data = life_stats.prayers_for(day)
    prayers = [{"name": p["name"], "at": datetime.fromtimestamp(p["at"] / 1000, TZ)} for p in data["list"]]
    fajr_tomorrow = datetime.fromtimestamp(data["fajrTomorrow"]["at"] / 1000, TZ)
    ends = [sunrise_for(day)] + [p["at"] for p in prayers[2:]] + [fajr_tomorrow]
    for prayer, end in zip(prayers, ends):
        prayer["window_end"] = end
    return prayers


def state_dir():
    return os.environ.get("VERTICALSHELL_DAY_DIR") or STATE_DIR


@dataclass
class DayState:
    day: str
    ticks: dict = field(default_factory=dict)  # item id -> ISO time
    prayer: dict = field(default_factory=dict)  # name -> {snoozes, snooze_until, praying_until, marked}
    bypass: dict = field(default_factory=dict)  # scope -> ISO until ("day" for morning)
    restday: bool = False
    first_activity: str | None = None
    idle_seen_at: str | None = None  # ISO (local TZ) of the latest idle-seen; the morning gate needs it >= fajr
    engaged: bool = False
    morning_bypasses: list = field(default_factory=list)  # ISO times of morning bypasses taken today (max MORNING_BYPASS_MAX)
    # todo id -> {"title", "done_at"}: todos completed from the board today. Recorded only after the backend
    # confirmed; _rows shows them as done rows after the open todos until the day rolls over.
    todos_done: dict = field(default_factory=dict)
    # Legacy: state files written before idle_seen_at carried `idle_seen: bool`. load_state ignores the key.


def load_state(now):
    """Today's state, or a fresh empty one if the file is missing, corrupt or from another day."""
    today = day_key(now).isoformat()
    fresh = DayState(day=today)
    try:
        with open(os.path.join(state_dir(), STATE_FILE)) as f:
            raw = json.load(f)
    except (OSError, ValueError):
        return fresh
    if not isinstance(raw, dict) or raw.get("day") != today:
        return fresh
    names = {f.name for f in dataclass_fields(DayState)}
    known = {k: v for k, v in raw.items() if k in names}
    if not _state_types_ok(known):
        return fresh
    return DayState(**known)


def _state_types_ok(fields):
    """True when every present DayState field has the right type. Any mismatch means a corrupt file."""
    for key in ("ticks", "bypass", "prayer", "todos_done"):
        if key in fields and not isinstance(fields[key], dict):
            return False
    for v in fields.get("todos_done", {}).values():
        if not isinstance(v, dict) or not isinstance(v.get("title"), str):
            return False
    if any(not isinstance(v, dict) for v in fields.get("prayer", {}).values()):
        return False
    for key in ("restday", "engaged"):
        if key in fields and not isinstance(fields[key], bool):
            return False
    if "morning_bypasses" in fields and not isinstance(fields["morning_bypasses"], list):
        return False
    for key in ("first_activity", "idle_seen_at"):
        value = fields.get(key)
        if value is not None and not isinstance(value, str):
            return False
    return True


@contextmanager
def state_lock():
    """Blocking exclusive flock on state_dir()/.state.lock (created if missing).

    Every read-modify-write of state.json holds it: apply_action (all mutating commands) around the whole
    load, mutate, save, and cmd_state around its persist block only. Hold it for local disk work only, never
    for network or ssh. Lock order: state lock first, then day_sync's outbox append.lock (enqueue_habit);
    nothing takes them the other way round. Not re-entrant: never nest it.
    """
    d = state_dir()
    os.makedirs(d, exist_ok=True)
    fd = os.open(os.path.join(d, ".state.lock"), os.O_CREAT | os.O_RDWR, 0o600)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        yield
    finally:
        os.close(fd)  # closing the descriptor releases the lock


def save_state(s):
    """Write atomically: temp file in the same dir, then os.replace."""
    d = state_dir()
    os.makedirs(d, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=d, prefix=".state-", suffix=".tmp")
    try:
        with os.fdopen(fd, "w") as f:
            json.dump(asdict(s), f, indent=2)
        os.replace(tmp, os.path.join(d, STATE_FILE))
    except BaseException:
        with suppress(FileNotFoundError):
            os.unlink(tmp)
        raise


def append_event(kind, t=None, **fields):
    """Append one JSON line to events.jsonl and to outbox/events.jsonl.

    `t` is the event time (aware datetime or ISO string); default is the real clock.
    """
    if t is None:
        t = datetime.now(TZ)
    t = t.isoformat() if isinstance(t, datetime) else str(t)
    record = {"t": t, "kind": kind, **fields}
    d = state_dir()
    # a fake-clock event is flagged in the outbox so the flush drops it instead of sending it to the lab
    outbox_record = {**record, "fake": True} if os.environ.get("DAY_FAKE_NOW") else record
    for path, rec in ((os.path.join(d, EVENTS_FILE), record), (os.path.join(d, "outbox", EVENTS_FILE), outbox_record)):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "a") as f:
            f.write(json.dumps(rec) + "\n")


# ---------------------------------------------------------------------------
# Phase and gate engine. Pure: the clock is always passed in, there is no file
# or network access. compute() composes _phase, _ladder and _gate.
# ---------------------------------------------------------------------------

TODO_CAP = 5
HABIT_DONE = {"done", "prayed", "masjid", "qada", "exempt"}  # tracker statuses that tick an item
PRAYER_DONE = {"prayed", "masjid", "done", "qada"}  # tracker statuses that count a prayer as marked elsewhere


def _ts(value):
    """Aware datetime from an ISO string, or None for anything else ("day", junk, None)."""
    if not isinstance(value, str):
        return None
    try:
        t = datetime.fromisoformat(value)
    except ValueError:
        return None
    return t if t.tzinfo else t.replace(tzinfo=TZ)


def _count(value):
    try:
        return max(0, int(value))
    except (TypeError, ValueError):
        return 0


def _at(day, hhmm):
    hour, minute = hhmm.split(":")
    return _local(day, int(hour) + int(minute) / 60)


def _prayer_state(state, name):
    ps = state.prayer.get(name) if isinstance(state.prayer, dict) else None
    return ps if isinstance(ps, dict) else {}


def _item_done(item, state, tracker_habits):
    """Done by a local tick, the prayer path (fajr), or the tracker's status for its habit."""
    if item["id"] in state.ticks:
        return True
    if item["id"] == "fajr" and _prayer_state(state, "Fajr").get("marked"):
        return True
    habit = item.get("habit")
    return bool(habit) and tracker_habits.get(habit) in HABIT_DONE


def _rows(phase_cfg, state, tracker_habits, todos):
    """Every row of a phase, uncapped. The source-"todo" placeholder expands into the todos."""
    rows = []
    for item in (phase_cfg or {}).get("items", []):
        if item.get("source") == "todo":
            for t in todos:
                if not isinstance(t, dict):
                    continue
                rid = f"todo:{t.get('id')}"
                rows.append({
                    "id": rid,
                    "label": str(t.get("title") or t.get("label") or ""),
                    "done": bool(t.get("done")),  # backend is the only source of truth for todos
                    "source": "todo",
                })
            # todos finished on the board today stay as done rows, after the open ones
            open_ids = {str(t.get("id")) for t in todos if isinstance(t, dict)}
            done_map = state.todos_done if isinstance(state.todos_done, dict) else {}
            for tid, entry in done_map.items():
                if str(tid) in open_ids or not isinstance(entry, dict):
                    continue
                rows.append({
                    "id": f"todo:{tid}",
                    "label": str(entry.get("title") or ""),
                    "done": True,
                    "source": "todo",
                })
        else:
            rows.append({
                "id": item["id"],
                "label": item.get("label", item["id"]),
                "done": _item_done(item, state, tracker_habits),
                "source": item.get("source", "habit"),
            })
    return rows


def _cap_todos(rows):
    """Keep TODO_CAP todo rows, open ones first so done rows never push an open row out.

    Returns (rows, number of open todos left out). Row order is kept.
    """
    todo_rows = [r for r in rows if r["source"] == "todo"]
    ranked = [r for r in todo_rows if not r["done"]] + [r for r in todo_rows if r["done"]]
    keep = {id(r) for r in ranked[:TODO_CAP]}
    kept = [r for r in rows if r["source"] != "todo" or id(r) in keep]
    left_out = sum(1 for r in ranked[TODO_CAP:] if not r["done"])
    return kept, left_out


def _phase(now, day, state, cfg, tracker_habits, todos):
    """Which phase applies: {id, label, rows (uncapped), morning_open}.

    Rest day forces free. From WINDDOWN_START it is always winddown. Otherwise morning until its
    items are all done or bypassed, then work until its rows are done, then free. Morning
    completion is derived from ticks every call, so a clock set back never reopens it.
    """
    by_id = {p.get("id"): p for p in cfg.get("phases", [])}

    def rows(pid):
        return _rows(by_id.get(pid), state, tracker_habits, todos)

    def result(pid, pid_rows, morning_open):
        label = "Free" if pid == "free" else by_id.get(pid, {}).get("name") or pid.title()
        return {"id": pid, "label": label, "rows": pid_rows, "morning_open": morning_open}

    if state.restday:
        return result("free", [], False)
    morning = rows("morning")
    morning_open = not all(r["done"] for r in morning)  # a morning bypass is a window, not a skip
    if now >= _at(day, WINDDOWN_START):
        return result("winddown", rows("winddown"), morning_open)
    if morning_open:
        return result("morning", morning, True)
    work = rows("work")
    if all(r["done"] for r in work):
        return result("free", [], False)
    return result("work", work, False)


def _takeover_at(p):
    """When the overlay takes over whatever snoozes are left: TAKEOVER_BEFORE_END_MIN before the window ends.

    Isha's window ends at tomorrow's fajr, after the 03:00 rollover, so it would never take over. For Isha
    the time is capped at TAKEOVER_BEFORE_END_MIN before WINDDOWN_START, but never earlier than the first
    snooze offer (adhan + SNOOZE_LEAD_MIN).
    """
    at, end = p["at"], p["window_end"]
    takeover = end - timedelta(minutes=TAKEOVER_BEFORE_END_MIN)
    if p["name"] == "Isha":
        winddown = _at(day_key(at), WINDDOWN_START) - timedelta(minutes=TAKEOVER_BEFORE_END_MIN)
        takeover = max(min(takeover, winddown), at + timedelta(minutes=SNOOZE_LEAD_MIN))
    return takeover


def _prayer_row(now, p, ps, laddered, tracker_done=False):
    """One prayer's ladder position. `laddered` False (Fajr) means no snooze or takeover steps.

    `tracker_done`: the habit tracker already has this prayer as prayed/masjid/done/qada (even when marked
    from another client). That is truth over the local state: the prayer is done.
    """
    at, end = p["at"], p["window_end"]
    offer_at = at + timedelta(minutes=SNOOZE_LEAD_MIN)
    takeover_at = _takeover_at(p)
    snoozes = _count(ps.get("snoozes"))
    snooze_until = _ts(ps.get("snooze_until"))
    praying_until = _ts(ps.get("praying_until"))
    if praying_until and praying_until - now > timedelta(minutes=PRAYING_MIN):
        # More time left than a timer can ever have: the clock was set back. The timer is invalid, so
        # ignore it (the prayer falls back to its ladder status); never auto-mark a prayer that did
        # not happen. Pressing [praying] again starts a fresh timer.
        praying_until = None

    auto_mark = False
    if ps.get("marked") or tracker_done:
        status = "done"
    elif now < at:
        status = "future"
    elif praying_until and praying_until > now:
        status = "praying"  # timer running (<= PRAYING_MIN left); for laddered prayers the gate stays up
    elif praying_until:
        status = "done"  # timer expired unmarked: counts as prayed, the caller writes the mark
        auto_mark = True
    elif now >= end:
        status = "missed"  # ladder cleared: unmarked, no gate
    elif ps.get("bypassed"):
        status = "bypassed"  # "prayer:NAME" bypass: ladder skipped for this window, no gate
    elif not laddered:
        status = "due"
    elif now >= takeover_at:
        status = "takeover"  # window end overrides any snoozes left
    elif snooze_until and snooze_until > now:
        status = "snoozed"
    elif snoozes >= MAX_SNOOZES:
        status = "takeover"
    else:
        status = "due"

    snooze_possible = laddered and takeover_at > offer_at
    left = 0
    if snooze_possible and status not in ("takeover", "done", "missed", "bypassed"):
        left = max(0, MAX_SNOOZES - snoozes)
    return {
        "name": p["name"],
        "at": at.isoformat(),
        "windowEnd": end.isoformat(),
        "status": status,
        "snoozesLeft": left,
        "snoozeOffered": status == "due" and left > 0 and now >= offer_at,
        "snoozeUntil": snooze_until.isoformat() if snooze_until and snooze_until > now else None,
        "prayingUntil": praying_until.isoformat() if status == "praying" else None,
        "autoMark": auto_mark,
        "minutesLeft": max(0, int((end - now).total_seconds() // 60)),
    }


def _ladder(now, raw_prayers, state, tracker_habits=None, cfg=None):
    """Per-prayer ladder rows. Fajr is covered by the Morning gate, so it never snoozes or takes over.

    `tracker_habits` is {habit_id: status}; a prayer whose habit has a done status counts as marked.
    """
    tracker_habits = tracker_habits or {}
    ph = prayer_habits(cfg)
    return [
        _prayer_row(
            now, p, _prayer_state(state, p["name"]), p["name"] != "Fajr",
            bool(ph.get(p["name"]) and tracker_habits.get(ph[p["name"]]) in PRAYER_DONE),
        )
        for p in raw_prayers
    ]


def _gate(now, phase, state, prayers, fajr_at):
    """(gate, engaged_now). Priority: rest day, prayer takeover, winddown, morning. compute() puts the dawn
    (see _with_dawn) over winddown and morning."""

    def gate(mode, reason="", bypass_until=None):
        return {"mode": mode, "reason": reason, "bypassUntil": bypass_until}

    if state.restday:
        return gate("none"), False
    for p in prayers:
        if p["name"] == "Fajr":
            continue  # covered by the morning gate
        if p["status"] == "takeover":
            return gate("prayer", f"{p['name']} prayer"), False
        if p["status"] == "praying":
            return gate("prayer", f"{p['name']} prayer: praying"), False
    if phase["id"] == "winddown":
        until = _ts(state.bypass.get("winddown"))
        if until and until > now:
            return gate("none", "", until.isoformat()), False
        return gate("winddown", "Wind-down"), False
    if phase["id"] == "morning":
        until = _ts(state.bypass.get("morning"))
        if until and until > now:
            return gate("none", "", until.isoformat()), False  # short laptop window; the gate comes back after
        if state.engaged:
            return gate("morning", "Morning checklist"), False
        # engages at fajr while the list is open. Idle is no longer needed: the old idle trigger never
        # fired on a day he was up before fajr, so the screen stayed open all morning.
        if now >= fajr_at:
            return gate("morning", "Morning checklist"), True
        return gate("none", "before fajr"), False
    return gate("none"), False


def _next_prayer(now, day, raw_prayers):
    upcoming = next((p for p in raw_prayers if p["at"] > now), None)
    if upcoming is None:
        upcoming = prayers_for_day(day + timedelta(days=1))[0]
    return {
        "name": upcoming["name"],
        "at": upcoming["at"].isoformat(),
        "inSeconds": int((upcoming["at"] - now).total_seconds()),
    }


def wake_floor(day):
    """Earliest moment that counts as waking on `day`: WAKE_FLOOR_BEFORE_FAJR_MIN before fajr, never before 03:00.
    Earlier activity is a night session carrying over the rollover."""
    fajr = next(p for p in prayers_for_day(day) if p["name"] == "Fajr")["at"]
    return max(fajr - timedelta(minutes=WAKE_FLOOR_BEFORE_FAJR_MIN), _at(day, "03:00"))


def _wake_window(day, cfg):
    on, dl, co = day_wake.wake_times(cfg)
    return {"floor": wake_floor(day), "screen_on": _at(day, on), "deadline": _at(day, dl), "cutoff": _at(day, co),
            "hhmm": (on, dl, co)}


def _wake_block(now, day, state, cfg, wake_log):
    """The snapshot's wake section with the sunrise tree. `wake_log` None means the feature is off (legacy
    two-key block). dawn: the press is pending and now is inside [floor, cutoff); screenWake: dawn and past
    the screen-on time (the shell brightens the primary display once)."""
    base = {"target": cfg.get("wake_target", "05:30"), "firstActivity": state.first_activity}
    if wake_log is None:
        return base
    w = _wake_window(day, cfg)
    past_cutoff = now >= w["cutoff"]
    s = day_wake.summarize(wake_log, day, past_cutoff)
    started = day_wake._iso_day(wake_log.get("start")) is not None and day_wake._iso_day(wake_log["start"]) <= day
    pending = started and s["today"] is None and not past_cutoff and not state.restday
    dawn = pending and now >= w["floor"]
    on, dl, co = w["hhmm"]
    return {
        **base,
        "screenOn": on, "deadline": dl, "cutoff": co,
        "floorAt": w["floor"].isoformat(), "screenOnAt": w["screen_on"].isoformat(),
        "deadlineAt": w["deadline"].isoformat(), "cutoffAt": w["cutoff"].isoformat(),
        "pending": pending, "dawn": dawn, "screenWake": dawn and now >= w["screen_on"],
        "late": now >= w["deadline"],
        "today": s["today"], "freezeUsedToday": s["freezeUsedToday"],
        "run": s["run"], "best": s["best"], "total": s["total"], "freezes": s["freezes"],
        "misses": s["misses"], "vigour": s["vigour"], "history": s["history"],
    }


def _with_dawn(gate_engaged, state, wake):
    """The dawn is the gate's pre-morning state: while the wake press is pending inside today's window it
    replaces the morning (or winddown, or no) gate. Rest day and a prayer takeover keep priority. The morning
    gate does not count as engaged while the dawn holds the screen; it engages after the press."""
    gate, engaged_now = gate_engaged
    if not wake.get("dawn") or state.restday or gate["mode"] == "prayer":
        return gate, engaged_now
    return {"mode": "dawn", "reason": "Dawn", "bypassUntil": None}, False


def compute(now, state, todos, tracker_habits, cfg, wake_log=None):
    """The day snapshot (plain JSON-serialisable dict) for `now` given local state and fetched data.

    Reads state.idle_seen_at and state.engaged. `engagedNow` is true on the first call in which the
    morning gate engages; the caller persists `engaged`. Does not touch the state it is given.
    `wake_log` (day_wake log dict) turns on the sunrise tree and the dawn gate; None leaves both off.
    """
    now = now.astimezone(TZ)
    day = day_key(now)
    todos = todos or []
    tracker_habits = tracker_habits or {}
    raw = prayers_for_day(day)

    phase = _phase(now, day, state, cfg, tracker_habits, todos)
    prayers = _ladder(now, raw, state, tracker_habits, cfg)
    wake = _wake_block(now, day, state, cfg, wake_log)
    gate, engaged_now = _with_dawn(_gate(now, phase, state, prayers, raw[0]["at"]), state, wake)
    items, more = _cap_todos(phase["rows"])
    todo_block = _todo_block(todos, state, now)
    gate_missing = (phase["id"] == "morning" and now >= raw[0]["at"] and gate["mode"] == "none"
                    and not state.restday)
    return {
        "gateMissing": gate_missing,
        "morningBypassesLeft": max(0, MORNING_BYPASS_MAX - len(state.morning_bypasses)),
        "now": now.isoformat(),
        "day": day.isoformat(),
        "phase": phase["id"],
        "phaseLabel": phase["label"],
        "progress": {"done": sum(r["done"] for r in phase["rows"]), "total": len(phase["rows"])},
        "items": items,
        "moreCount": more,
        "todoBlock": todo_block,
        "habitsToday": _habits_today(tracker_habits),
        "gate": gate,
        "engagedNow": engaged_now,
        "restday": bool(state.restday),
        "prayers": prayers,
        "nextPrayer": _next_prayer(now, day, raw),
        "wake": wake,
    }


# ---------------------------------------------------------------------------
# Actions and CLI. Actions are act_<name>(state, now, *args) -> (state, event | None, enqueue | None):
# they mutate and return the state, raise ActionError to reject, and never touch the network or
# disk. apply_action() wraps one with load, enqueue, save and event logging.
#
# DAY_FAKE_NOW (ISO datetime, local time if naive) overrides "now" for every command. Test only.
# ---------------------------------------------------------------------------

PRAYER_NAMES = ("Fajr", "Dhuhr", "Asr", "Maghrib", "Isha")
HABIT_BY_PRAYER = {}


def prayer_habits(cfg=None):
    """Return prayer -> habit_id mapping from config, defaulting to {}."""
    if isinstance(cfg, dict) and isinstance(cfg.get("prayer_habits"), dict):
        return cfg["prayer_habits"]
    return HABIT_BY_PRAYER
PRAYED_STATUSES = ("prayed", "masjid", "qada")
FETCH_TIMEOUT = 6
OUTBOX_HABITS = "habits.jsonl"


class ActionError(Exception):
    """An action was rejected. The message is shown to the user."""


def _prayer_name(value):
    for name in PRAYER_NAMES:
        if str(value).strip().lower() == name.lower():
            return name
    raise ActionError(f"unknown prayer {value!r}, expected one of {', '.join(PRAYER_NAMES)}")


def _prayer_writable(state, name):
    ps = state.prayer.get(name)
    if not isinstance(ps, dict):
        ps = state.prayer[name] = {}
    return ps


def _prayer_snapshot(state, now, name):
    """The engine's ladder row for one prayer, so actions agree with what the UI shows."""
    rows = _ladder(now, prayers_for_day(day_key(now)), state)
    return next(r for r in rows if r["name"] == name)


def _find_item(item_id, cfg):
    """The config item for `item_id`, or a synthetic local row for "todo:<id>"."""
    if item_id.startswith("todo:") and len(item_id) > len("todo:"):
        return {"id": item_id, "habit": None, "source": "todo"}
    for phase in (cfg or {}).get("phases", []):
        for item in phase.get("items", []):
            if item.get("id") == item_id and item.get("source") != "todo":
                return item
    raise ActionError(f"unknown item {item_id!r}")


def _is_fajr_item(item, cfg=None):
    fajr_h = prayer_habits(cfg).get("Fajr")
    return item.get("id") == "fajr" or (bool(fajr_h) and item.get("habit") == fajr_h)


def act_tick(state, now, item_id, cfg=None):
    if str(item_id).startswith("todo:"):
        # todos are completed via the todo API; a local tick would drift from it
        raise ActionError("todo rows finish via the todo API, not as a local tick")
    item = _find_item(item_id, cfg)
    if _is_fajr_item(item, cfg):
        # fajr ticks via the prayer path; its window ends at sunrise, so a later tick is a qada
        fajr = next(p for p in prayers_for_day(day_key(now)) if p["name"] == "Fajr")
        return act_prayed(state, now, "Fajr", "qada" if now >= fajr["window_end"] else "prayed", cfg=cfg)
    if item_id in state.ticks:
        return state, None, None
    state.ticks[item_id] = now.isoformat()
    habit = item.get("habit")
    enqueue = {"habit": habit, "status": "done"} if habit else None
    return state, {"kind": "tick", "item": item_id, "habit": habit}, enqueue


def act_untick(state, now, item_id, cfg=None):
    item = _find_item(item_id, cfg)
    if item.get("habit") or _is_fajr_item(item, cfg):
        raise ActionError("untick is not supported for habit-backed items")
    if item_id not in state.ticks:
        return state, None, None
    del state.ticks[item_id]
    return state, {"kind": "untick", "item": item_id}, None


def act_prayed(state, now, prayer, status="prayed", cfg=None):
    name = _prayer_name(prayer)
    status = str(status).strip().lower()
    if status not in PRAYED_STATUSES:
        raise ActionError(f"status must be one of {', '.join(PRAYED_STATUSES)}")
    ps = _prayer_writable(state, name)
    if ps.get("marked"):
        return state, None, None
    if now < next(p for p in prayers_for_day(day_key(now)) if p["name"] == name)["at"]:
        raise ActionError(f"{name} is not due yet")
    ps["marked"] = status
    habit = prayer_habits(cfg).get(name)
    return (
        state,
        {"kind": "prayed", "prayer": name, "status": status},
        {"habit": habit, "status": status} if habit else None,
    )


def act_praying(state, now, prayer):
    name = _prayer_name(prayer)
    if name == "Fajr":
        raise ActionError("Fajr has no praying timer, mark it prayed")
    if _prayer_state(state, name).get("marked"):
        raise ActionError(f"{name} is already marked")
    snap = _prayer_snapshot(state, now, name)
    if snap["status"] not in ("due", "takeover", "snoozed"):
        raise ActionError(f"{name} is not due (status {snap['status']})")
    until = now + timedelta(minutes=PRAYING_MIN)
    ps = _prayer_writable(state, name)
    ps["praying_until"] = until.isoformat()
    if snap["status"] == "snoozed":
        ps["snooze_until"] = None  # starting the timer ends the snooze; the used snooze stays counted
    return state, {"kind": "praying", "prayer": name, "until": until.isoformat()}, None


def act_snooze(state, now, prayer, what_this_is):
    name = _prayer_name(prayer)
    what = str(what_this_is).strip()
    if not what:
        raise ActionError("say what this is, snooze needs a reason")
    snap = _prayer_snapshot(state, now, name)
    if snap["status"] in ("takeover", "praying"):
        raise ActionError(f"{name} is in {snap['status']}, no snooze")
    if not snap["snoozeOffered"]:
        if snap["status"] != "due":
            raise ActionError(f"{name} cannot be snoozed now (status {snap['status']})")
        if snap["snoozesLeft"] <= 0:
            raise ActionError(f"no snoozes left for {name}")
        raise ActionError(f"snooze opens {SNOOZE_LEAD_MIN} minutes after the adhan")
    ps = _prayer_writable(state, name)
    until = now + timedelta(minutes=SNOOZE_MIN)
    ps["snoozes"] = _count(ps.get("snoozes")) + 1
    ps["snooze_until"] = until.isoformat()
    event = {"kind": "snooze", "prayer": name, "what": what, "n": ps["snoozes"], "until": until.isoformat()}
    return state, event, None


def act_bypass(state, now, scope, reason):
    if not str(reason).strip():
        raise ActionError("bypass needs a reason")
    scope = str(scope).strip()
    if scope == "morning":
        if len(state.morning_bypasses) >= MORNING_BYPASS_MAX:
            raise ActionError(f"no morning bypasses left today ({MORNING_BYPASS_MAX} used)")
        until = now + timedelta(minutes=MORNING_BYPASS_MIN)
        state.morning_bypasses.append(now.isoformat())
        state.bypass["morning"] = until.isoformat()
        return state, {"kind": "bypass", "scope": scope, "reason": reason, "until": until.isoformat()}, None
    elif scope == "winddown":
        state.bypass["winddown"] = (now + timedelta(minutes=WINDDOWN_BYPASS_MIN)).isoformat()
    elif scope.lower().startswith("prayer:"):
        name = _prayer_name(scope.split(":", 1)[1])
        if name == "Fajr":
            raise ActionError("Fajr is covered by the morning bypass")
        status = _prayer_snapshot(state, now, name)["status"]
        if status not in ("due", "takeover", "snoozed"):
            raise ActionError(f"nothing to bypass for {name} (status {status})")
        _prayer_writable(state, name)["bypassed"] = True
        scope = f"prayer:{name}"
    else:
        raise ActionError("scope must be morning, winddown or prayer:NAME")
    return state, {"kind": "bypass", "scope": scope, "reason": reason}, None


def act_restday(state, now, mode, reason=""):
    mode = str(mode).strip().lower()
    if mode not in ("on", "off"):
        raise ActionError("restday takes on or off")
    on = mode == "on"
    if on and not str(reason).strip():
        raise ActionError("restday on needs a reason")
    if state.restday == on:
        return state, None, None
    state.restday = on
    return state, {"kind": "restday", "on": on, "reason": reason}, None


def act_activity(state, now):
    """Record the day's first activity (the wake time). Activity before the wake floor is ignored: it is a
    night session carrying over the 03:00 rollover, not a wake. Ignored = no state change, no event, changed:false."""
    if state.first_activity:
        return state, None, None
    if now < wake_floor(day_key(now)):
        return state, None, None
    state.first_activity = now.isoformat()
    return state, {"kind": "first_activity"}, None


def act_gate_restart(state, now, *detail):
    event = {"kind": "gate_restart"}
    if detail:
        event["detail"] = " ".join(detail)
    return state, event, None


def act_idle_seen(state, now):
    """Record the moment of the latest idle start or end (latest wins). The morning gate compares it to fajr."""
    state.idle_seen_at = now.isoformat()
    return state, None, None


ACTIONS = {
    "tick": act_tick,
    "untick": act_untick,
    "snooze": act_snooze,
    "praying": act_praying,
    "prayed": act_prayed,
    "bypass": act_bypass,
    "restday": act_restday,
    "activity": act_activity,
    "gate-restart": act_gate_restart,
    "idle-seen": act_idle_seen,
}


def enqueue_habit(day, habit, status):
    """Queue one tracker write for the outbox flush (Task 5). No network here."""
    import day_sync  # lazy: day_sync imports this module

    path = os.path.join(state_dir(), "outbox", OUTBOX_HABITS)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    record = {"id": uuid.uuid4().hex, "date": day.isoformat(), "habit": habit, "status": status}
    if os.environ.get("DAY_FAKE_NOW"):
        record["fake"] = True  # never posted: flush_habits drops it
    line = json.dumps(record)
    with day_sync.append_lock(), open(path, "a") as f:  # the lock keeps an outbox rewrite from dropping this line
        f.write(line + "\n")


def _log_event(now, event):
    """Append an event with the given clock. An OSError becomes a warning string, never a crash."""
    try:
        fields = {k: v for k, v in event.items() if k != "kind"}
        append_event(event["kind"], t=now, **fields)
    except OSError as e:
        return f"event log failed: {e}"
    return None


def _load_for(now):
    """(state, stale) where stale is the stored day when it is newer than day_key(now).

    A clock set back must not overwrite the newer file: the caller gets an empty in-memory state
    and, when `stale` is set, must not save.
    """
    state = load_state(now)
    try:
        with open(os.path.join(state_dir(), STATE_FILE)) as f:
            stored = json.load(f).get("day")
    except (OSError, ValueError, AttributeError):
        stored = None
    if isinstance(stored, str) and stored > state.day:
        return DayState(day=state.day), stored
    return state, None


def _fake_clock_unsandboxed():
    """True for a dev run with a fake clock whose writes would land in the real state dir."""
    return bool(os.environ.get("DAY_FAKE_NOW")) and not os.environ.get("VERTICALSHELL_DAY_DIR")


def apply_action(name, args, now, cfg=None):
    """Run one action against the stored state. Returns the CLI result dict."""
    fn = ACTIONS.get(name)
    if fn is None:
        return {"ok": False, "error": f"unknown command {name!r}"}
    if _fake_clock_unsandboxed():
        return {"ok": False, "error": "refusing to write: DAY_FAKE_NOW is set but VERTICALSHELL_DAY_DIR is not (it would write the real state)"}
    params = inspect.signature(fn).parameters
    kwargs = {}
    if "cfg" in params:
        kwargs["cfg"] = cfg if cfg is not None else load_config()
    try:
        inspect.signature(fn).bind(None, now, *args, **kwargs)
    except TypeError:
        return {"ok": False, "error": f"wrong arguments for {name}"}
    try:
        with state_lock():  # the whole load, mutate, save: no other writer can slip in between
            return _apply_locked(fn, args, now, kwargs)
    except OSError as e:
        return {"ok": False, "error": f"could not lock or save the state: {e}"}


def _apply_locked(fn, args, now, kwargs):
    """The body of apply_action. Runs with state_lock held."""
    state, stale = _load_for(now)
    if stale:
        return {"ok": False, "error": f"clock is behind the saved state (day {stale}); refusing to write"}
    before = copy.deepcopy(asdict(state))
    try:
        state, event, enqueue = fn(state, now, *args, **kwargs)
    except ActionError as e:
        return {"ok": False, "error": str(e)}
    warnings = []
    if enqueue:
        try:
            enqueue_habit(day_key(now), enqueue["habit"], enqueue["status"])
        except OSError as e:
            return {"ok": False, "error": f"could not queue the tracker write: {e}"}
    changed = bool(event or enqueue) or asdict(state) != before
    if changed:
        save_state(state)
    if event:
        warn = _log_event(now, event)
        if warn:
            warnings.append(warn)
    out = {"ok": True, "changed": changed}
    if warnings:
        out["warning"] = "; ".join(warnings)
    return out


LIFE_ACTION = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "life", "life_action.py")
TODO_DONE_TIMEOUT = 15


def _vikunja_complete(tid):
    """Complete one todo through life_action.py. Returns (ok, error). Network, so never under state_lock."""
    try:
        p = subprocess.run([sys.executable, LIFE_ACTION, "todo", tid], capture_output=True, text=True,
                           timeout=TODO_DONE_TIMEOUT)
        lines = (p.stdout or "").strip().splitlines()
        r = json.loads(lines[-1]) if lines else {}
    except (OSError, subprocess.SubprocessError, ValueError) as e:
        return False, f"vikunja call failed: {str(e)[:80]}"
    if isinstance(r, dict) and r.get("ok") is True:
        return True, None
    return False, str((r.get("error") if isinstance(r, dict) else None) or "vikunja did not confirm")[:120]


def cmd_todo_done(now, tid, title):
    """`todo-done <id> <title...>`: complete the todo via the backend, then (only on ok:true) keep it on today's
    board as a done row. A failed backend call records nothing."""
    tid = str(tid)
    if not (tid.isascii() and tid.isdigit()):
        return {"ok": False, "error": f"bad todo id {tid!r}"}
    if _fake_clock_unsandboxed():
        return {"ok": False, "error": "refusing to write: DAY_FAKE_NOW is set but VERTICALSHELL_DAY_DIR is not (it would write the real state)"}
    ok, error = _vikunja_complete(tid)
    if not ok:
        return {"ok": False, "error": error}
    title = str(title).strip() or f"todo {tid}"
    try:
        with state_lock():
            state, stale = _load_for(now)
            if stale:
                return {"ok": False, "error": f"clock is behind the saved state (day {stale}); refusing to write"}
            state.todos_done[tid] = {"title": title, "done_at": now.isoformat()}
            save_state(state)
            warn = _log_event(now, {"kind": "todo_done", "todo": tid, "title": title})
    except OSError as e:
        return {"ok": False, "error": f"could not lock or save the state: {e}"}
    out = {"ok": True, "changed": True}
    if warn:
        out["warning"] = warn
    return out


def _vikunja_reopen(tid):
    """Reopen one todo through life_action.py. Returns (ok, error). Network, never under state_lock."""
    try:
        p = subprocess.run([sys.executable, LIFE_ACTION, "todo-undo", tid], capture_output=True, text=True,
                           timeout=TODO_DONE_TIMEOUT)
        lines = (p.stdout or "").strip().splitlines()
        r = json.loads(lines[-1]) if lines else {}
    except (OSError, subprocess.SubprocessError, ValueError) as e:
        return False, f"vikunja call failed: {str(e)[:80]}"
    if isinstance(r, dict) and r.get("ok") is True:
        return True, None
    return False, str((r.get("error") if isinstance(r, dict) else None) or "vikunja did not confirm")[:120]


def cmd_todo_undo(now, tid, title):
    """`todo-undo <id> <title...>`: reopen the todo via the backend, then drop its done row from today."""
    tid = str(tid)
    if not (tid.isascii() and tid.isdigit()):
        return {"ok": False, "error": f"bad todo id {tid!r}"}
    if _fake_clock_unsandboxed():
        return {"ok": False, "error": "refusing to write: DAY_FAKE_NOW is set but VERTICALSHELL_DAY_DIR is not (it would write the real state)"}
    ok, error = _vikunja_reopen(tid)
    if not ok:
        return {"ok": False, "error": error}
    try:
        with state_lock():
            state, stale = _load_for(now)
            if stale:
                return {"ok": False, "error": f"clock is behind the saved state (day {stale}); refusing to write"}
            removed = state.todos_done.pop(tid, None)
            if removed is not None:
                save_state(state)
            warn = _log_event(now, {"kind": "todo_undo", "todo": tid,
                                    "title": str(title).strip() or str(removed.get("title") if isinstance(removed, dict) else "")})
    except OSError as e:
        return {"ok": False, "error": f"could not lock or save the state: {e}"}
    out = {"ok": True, "changed": removed is not None}
    if warn:
        out["warning"] = warn
    return out


# ------------------------------------------------------------------ the `state` command

_DAILY = re.compile(r"^daily challenge\s*[-–—:]\s*", re.I)  # same pattern as life_stats.main


def _todo_row(td, now):
    title = td["title"]
    title = life_stats.DATE_PREFIX.sub("", title).strip() or title
    tag = ""
    m = _DAILY.match(title)
    if m and title[m.end():].strip():
        title, tag = title[m.end():].strip(), "Daily"
    due_label = ""
    due = life_stats.parse_due(td.get("due_date"))
    if due:
        local = due.astimezone(TZ)
        if local.date() == now.date():
            due_label = "today"
        elif local < now:
            due_label = "overdue"
        else:
            due_label = local.strftime("%a %-d %b")
    return {"id": td["id"], "ids": [td["id"]], "label": title, "title": title, "tag": tag, "due": due_label,
            "done": False, "source": "todo"}


def _todo_block(todos, state, now):
    """The phase-independent todo section: every open todo, uncapped (the board scrolls), then
    today's board completions.

    Always present in the snapshot regardless of which phase is active.
    """
    open_rows = []
    for t in (todos or []):
        if not isinstance(t, dict) or "id" not in t or t.get("done"):
            continue
        row = _todo_row(t, now)
        row["id"] = f"todo:{t['id']}"
        open_rows.append(row)
    open_ids = {str(r["id"]).removeprefix("todo:") for r in open_rows}
    done_map = state.todos_done if isinstance(state.todos_done, dict) else {}
    done_rows = []
    for tid, entry in done_map.items():
        if str(tid) in open_ids or not isinstance(entry, dict):
            continue
        done_rows.append({
            "id": f"todo:{tid}",
            "ids": [int(tid)] if str(tid).isdigit() else [],
            "label": str(entry.get("title") or ""),
            "title": str(entry.get("title") or ""),
            "tag": "",
            "due": "",
            "done": True,
            "source": "todo",
        })
    return {
        "items": open_rows + done_rows,
        "count": len(open_rows),
        "doneCount": len(done_rows),
    }


def _fetch_todos(now):
    raw = life_stats.get(life_stats.URLS["todos"] + "/all", timeout=FETCH_TIMEOUT)
    if not isinstance(raw, dict) or not isinstance(raw.get("todos"), list):
        raise ValueError("unexpected todos response")
    return [
        _todo_row(td, now)
        for td in raw["todos"]
        if isinstance(td, dict) and not td.get("done") and "id" in td and isinstance(td.get("title"), str)
        and td.get("personal", True)  # personal list only when the backend flags projects
    ]


class TrackerDay(dict):
    """Today's tracker statuses ({habit_id: status}). `habit_ids` is the month's habit list (None when
    unknown, e.g. a cache written before it was kept). A dict subclass, so equality and lookups are plain."""

    def __init__(self, statuses=(), habit_ids=None):
        super().__init__(statuses)
        self.habit_ids = habit_ids


def _fetch_tracker(day):
    raw = life_stats.get(life_stats.URLS["tracker"], timeout=FETCH_TIMEOUT)
    if not isinstance(raw, dict):
        raise ValueError("unexpected tracker response")
    month = (raw.get("months") or {}).get(day.strftime("%Y-%m")) or {}
    entries = month.get("entries") or {}
    # zero-padded day keys, unpadded fallback for legacy data (same as life_stats.status_on)
    today = entries.get(day.strftime("%d")) or entries.get(str(day.day)) or {}
    statuses = {k: v for k, v in today.items() if isinstance(k, str) and isinstance(v, str)}
    ids = [h["id"] for h in month.get("habits") or []
           if isinstance(h, dict) and isinstance(h.get("id"), str)]
    return TrackerDay(statuses, ids)


# Same fair rule as life_stats.duel_side: kept statuses count, exempt is left out of the total.
HABIT_KEPT = {"done", "prayed", "masjid", "qada", "partial"}
HABIT_NEUTRAL = {"exempt"}


def _habits_today(tracker_habits):
    """{"kept", "total"} for the day: kept over the habits the tracker lists, exempt left out."""
    ids = getattr(tracker_habits, "habit_ids", None)
    if not ids:
        return {"kept": 0, "total": 0}
    counted = [h for h in ids if tracker_habits.get(h) not in HABIT_NEUTRAL]
    kept = sum(1 for h in counted if tracker_habits.get(h) in HABIT_KEPT)
    return {"kept": kept, "total": len(counted)}


INPUTS_CACHE = "inputs_cache.json"
INPUTS_CACHE_MAX_AGE = timedelta(hours=3)


def _cache_usable():
    """Test and replay runs (DAY_FAKE_NOW) never read or write the cache."""
    return not os.environ.get("DAY_FAKE_NOW")


def _cache_read():
    try:
        with open(os.path.join(state_dir(), INPUTS_CACHE)) as f:
            data = json.load(f)
    except (OSError, ValueError):
        return {}
    return data if isinstance(data, dict) else {}


def _cache_store(now, day, todos, habits):
    """Remember the last good fetches. Best effort: a write failure never breaks a poll."""
    data = _cache_read()
    stamp = now.isoformat()
    if todos is not None:
        data["todos"] = {"saved": stamp, "value": todos}
    if habits is not None:
        ids = getattr(habits, "habit_ids", None)
        data["tracker"] = {"saved": stamp, "day": day.isoformat(), "value": dict(habits),
                           "ids": ids if isinstance(ids, list) else None}
    d = state_dir()
    try:
        os.makedirs(d, exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=d, prefix=".inputs-", suffix=".tmp")
        try:
            with os.fdopen(fd, "w") as f:
                json.dump(data, f)
            os.replace(tmp, os.path.join(d, INPUTS_CACHE))
        except BaseException:
            with suppress(FileNotFoundError):
                os.unlink(tmp)
            raise
    except OSError:
        pass


def _cache_fresh(entry, now, day=None):
    """The cached value of `entry`, or None when missing, malformed, from the future, older than
    INPUTS_CACHE_MAX_AGE, or (for the tracker) from another day."""
    try:
        age = now - datetime.fromisoformat(entry["saved"])
        if not timedelta(0) <= age <= INPUTS_CACHE_MAX_AGE:
            return None
        if day is not None and entry.get("day") != day.isoformat():
            return None
        return entry["value"]
    except (KeyError, TypeError, ValueError):
        return None


def fetch_inputs(day, now=None):
    """(todos, tracker_habits, errors). Network reads only.

    A failed read reports its error and falls back to the last good value (up to INPUTS_CACHE_MAX_AGE;
    the tracker only for the same day), else to empty. Without the fallback a slow lab made a failed
    todo fetch look like "no todos", so the work phase read as done and the board flipped to Free.
    """
    now = now or datetime.now(TZ)
    jobs = {"todos": (lambda: _fetch_todos(now), []), "tracker": (lambda: _fetch_tracker(day), {})}
    with ThreadPoolExecutor(2) as ex:
        futures = {name: ex.submit(fn) for name, (fn, _) in jobs.items()}
    results, errors = {}, {}
    for name, fut in futures.items():
        try:
            results[name] = fut.result()
        except Exception as e:
            results[name] = jobs[name][1]
            errors[name] = str(e)[:80] or type(e).__name__
    if _cache_usable():
        cached = _cache_read() if errors else {}
        if "todos" in errors:
            value = _cache_fresh(cached.get("todos") or {}, now)
            if isinstance(value, list) and all(isinstance(t, dict) for t in value):
                results["todos"] = value
        if "tracker" in errors:
            entry = cached.get("tracker") or {}
            value = _cache_fresh(entry, now, day)
            if isinstance(value, dict):
                ids = entry.get("ids")
                results["tracker"] = TrackerDay(value, ids if isinstance(ids, list) else None)
        if len(errors) < len(jobs):
            _cache_store(now, day,
                         results["todos"] if "todos" not in errors else None,
                         results["tracker"] if "tracker" not in errors else None)
    return results["todos"], results["tracker"], errors


def _persist_poll(now, state, todos, habits, cfg, disabled, warnings, wake_log=None):
    """The poll's idempotent side effects, applied to `state` (a fresh copy, state_lock held): set `engaged`
    when the morning gate engages now, and mark prayers whose praying timer ran out. A prayer already marked
    in this copy (an action landed during the fetch) is left alone: no overwrite, no second tracker line.
    Returns the snapshot of the resulting state."""
    snap = compute(now, state, todos, habits, cfg, wake_log)
    changed, events = False, []
    if snap["engagedNow"] and not disabled:
        state.engaged = True
        changed = True
    for p in snap["prayers"]:
        if not p["autoMark"] or _prayer_state(state, p["name"]).get("marked"):
            continue
        habit = prayer_habits(cfg).get(p["name"])
        if habit:
            try:
                enqueue_habit(day_key(now), habit, "prayed")  # takes append_lock inside the state lock
            except OSError as e:
                warnings.append(f"could not queue {p['name']} tracker write: {e}")
                continue
        _prayer_writable(state, p["name"])["marked"] = "prayed"
        events.append({"kind": "praying", "prayer": p["name"], "completed": True, "autoMark": True})
        changed = True
    if not changed:
        return snap
    try:
        save_state(state)
    except OSError as e:
        warnings.append(f"could not save state: {e}")
    for event in events:
        warn = _log_event(now, event)
        if warn:
            warnings.append(warn)
    return compute(now, state, todos, habits, cfg, wake_log)


def _note_gate_missing(now, warnings):
    """Self-check: the morning list is open after fajr but the gate is off. Logged once per day (marker file)."""
    marker = os.path.join(state_dir(), f"gate_missing-{day_key(now).isoformat()}")
    warnings.append("morning gate should be on but is off")
    if os.path.exists(marker):
        return
    try:
        os.makedirs(state_dir(), exist_ok=True)
        open(marker, "w").close()
    except OSError as e:
        warnings.append(f"could not write gate_missing marker: {e}")
        return
    warn = _log_event(now, {"kind": "gate_missing", "day": day_key(now).isoformat()})
    if warn:
        warnings.append(warn)


def _rest_due(log, day, now, window, state, disabled):
    """A rest day or the DISABLE failsafe inside the wake window, with no record yet: today counts as rest."""
    started = log["start"] <= day.isoformat()
    return (started and (disabled or state.restday) and day.isoformat() not in log["days"]
            and window["floor"] <= now < window["cutoff"])


def _poll_wake_log(now, state, cfg, disabled, stale, warnings):
    """The wake log for this poll, or None (dawn off). Starts wake.json on first use (today if before the cutoff,
    else tomorrow) and records a rest day (restday or DISABLE seen in the wake window). Local disk only; takes
    state_lock for the write, so the caller must not hold it. A corrupt file is never overwritten: dawn off."""
    log, status = day_wake.load_log(state_dir())
    if status == "corrupt":
        warnings.append("wake.json unreadable; the dawn is off until it is fixed")
        return None
    day = day_key(now)
    window = _wake_window(day, cfg)
    if log is None:
        log = day_wake.new_log(day if now < window["cutoff"] else day + timedelta(days=1))
        need_write = True
    else:
        need_write = False
    rest = _rest_due(log, day, now, window, state, disabled)
    if rest:
        log["days"][day.isoformat()] = {"outcome": "rest", "at": now.isoformat()}
    if not (need_write or rest) or stale or _fake_clock_unsandboxed():
        return log
    try:
        with state_lock():
            fresh, fresh_status = day_wake.load_log(state_dir())
            if fresh_status == "corrupt":
                return None
            if fresh is None:
                fresh = day_wake.new_log(day if now < window["cutoff"] else day + timedelta(days=1))
            wrote_rest = False
            if _rest_due(fresh, day, now, window, state, disabled):
                fresh["days"][day.isoformat()] = {"outcome": "rest", "at": now.isoformat()}
                wrote_rest = True
            day_wake.save_log(state_dir(), fresh)
            if wrote_rest:
                warn = _log_event(now, {"kind": "wake", "outcome": "rest",
                                        "why": "disabled" if disabled else "restday"})
                if warn:
                    warnings.append(warn)
            return fresh
    except OSError as e:
        warnings.append(f"could not save wake.json: {e}")
        return log


def cmd_wake(now, cfg):
    """`wake`: the Space press on the dawn. Records today's outcome (ontime before the deadline, late after it)
    in wake.json, makes the press the day's first_activity (authoritative wake time), and returns the tree
    numbers. A second press the same day changes nothing and returns the same numbers (changed:false)."""
    if _fake_clock_unsandboxed():
        return {"ok": False, "error": "refusing to write: DAY_FAKE_NOW is set but VERTICALSHELL_DAY_DIR is not (it would write the real state)"}
    if os.path.exists(os.path.join(state_dir(), "DISABLE")):
        return {"ok": False, "error": "the day system is disabled (DISABLE)"}
    day = day_key(now)
    window = _wake_window(day, cfg)
    try:
        with state_lock():
            state, stale = _load_for(now)
            if stale:
                return {"ok": False, "error": f"clock is behind the saved state (day {stale}); refusing to write"}
            log, status = day_wake.load_log(state_dir())
            if status == "corrupt":
                return {"ok": False, "error": "wake.json is unreadable; not recording"}
            if log is None:
                log = day_wake.new_log(day)
            existing = log["days"].get(day.isoformat())
            if existing is None:
                if state.restday:
                    return {"ok": False, "error": "rest day: no wake to record"}
                if now < window["floor"]:
                    return {"ok": False, "error": "too early: the wake window opens at " + window["floor"].strftime("%H:%M")}
                if now >= window["cutoff"]:
                    return {"ok": False, "error": "after " + window["hhmm"][2] + " the morning counts as missed"}
                if log["start"] > day.isoformat():
                    log["start"] = day.isoformat()  # pressed on the day the log was started late: count it
                outcome = "ontime" if now < window["deadline"] else "late"
                log["days"][day.isoformat()] = {"outcome": outcome, "at": now.isoformat()}
                day_wake.save_log(state_dir(), log)
                state.first_activity = now.isoformat()  # the press is the wake time, whatever input said before
                save_state(state)
            s = day_wake.summarize(log, day, now >= window["cutoff"])
            rec = log["days"][day.isoformat()]
            result = {"outcome": rec["outcome"], "at": rec.get("at"), "run": s["run"], "best": s["best"],
                      "total": s["total"], "freezes": s["freezes"], "freezeUsed": s["freezeUsedToday"],
                      "vigour": s["vigour"], "history": s["history"]}
            warn = None
            if existing is None:
                warn = _log_event(now, {"kind": "wake", "outcome": rec["outcome"], "run": s["run"],
                                        "total": s["total"], "freezeUsed": s["freezeUsedToday"]})
    except OSError as e:
        return {"ok": False, "error": f"could not lock or save the state: {e}"}
    out = {"ok": True, "changed": existing is None, "wake": result}
    if warn:
        out["warning"] = warn
    return out


def cmd_state(now, cfg):
    """Snapshot plus the idempotent side effects of compute: persist `engaged`, apply autoMark."""
    state, stale = _load_for(now)
    disabled = os.path.exists(os.path.join(state_dir(), "DISABLE"))
    todos, habits, errors = fetch_inputs(day_key(now), now)
    warnings = []
    wake_log = _poll_wake_log(now, state, cfg, disabled, stale, warnings)
    snap = compute(now, state, todos, habits, cfg, wake_log)
    if stale:
        warnings.append(f"clock is behind the saved state (day {stale}); nothing was saved")
        # every action is refused in this situation, so no gate may come up: it would have no bypass
        snap["gate"] = {"mode": "none", "reason": "stale_clock", "bypassUntil": None}
        snap["engagedNow"] = False
    elif _fake_clock_unsandboxed():
        warnings.append("DAY_FAKE_NOW without VERTICALSHELL_DAY_DIR: read-only, nothing was saved")
    elif snap["engagedNow"] or any(p["autoMark"] for p in snap["prayers"]):
        # The fetch above was slow and ran outside the lock, so `state` may be out of date. Persist onto a
        # FRESH copy loaded under the lock, deciding from a snapshot of that copy (local disk work only).
        try:
            with state_lock():
                fresh, fresh_stale = _load_for(now)
                if fresh_stale:
                    warnings.append(f"clock is behind the saved state (day {fresh_stale}); nothing was saved")
                else:
                    snap = _persist_poll(now, fresh, todos, habits, cfg, disabled, warnings, wake_log)
        except OSError as e:
            warnings.append(f"could not save state: {e}")
    if disabled and not stale:
        snap["gate"] = {"mode": "none", "reason": "disabled", "bypassUntil": None}
    if disabled or stale:
        snap["gateMissing"] = False  # a deliberate off, not a failure
        if "dawn" in snap["wake"]:
            snap["wake"]["dawn"] = snap["wake"]["screenWake"] = False  # DISABLE turns the dawn off too
    elif snap.get("gateMissing"):
        _note_gate_missing(now, warnings)
    snap["errors"] = errors
    out = {"ok": True, "snapshot": snap}
    if warnings:
        out["warning"] = "; ".join(warnings)
    return out


# ------------------------------------------------------------------ CLI

def _now():
    fake = os.environ.get("DAY_FAKE_NOW")
    if not fake:
        return datetime.now(TZ)
    try:
        t = datetime.fromisoformat(fake)
    except ValueError:
        raise ActionError(f"DAY_FAKE_NOW is not an ISO datetime: {fake!r}") from None
    return t if t.tzinfo else t.replace(tzinfo=TZ)


def _dispatch(argv):
    if not argv:
        return {"ok": False, "error": "usage: day.py <state|sync|wake|todo-done|todo-undo|" + "|".join(ACTIONS) + "> [args]"}
    cmd, args = argv[0], argv[1:]
    if cmd == "sync":
        if args:
            return {"ok": False, "error": "sync takes no arguments"}
        import day_sync
        return day_sync.cmd_sync()
    if cmd == "todo-done":
        if len(args) < 1:
            return {"ok": False, "error": "usage: todo-done <id> <title...>"}
        return cmd_todo_done(_now(), args[0], " ".join(args[1:]))
    if cmd == "todo-undo":
        if len(args) < 1:
            return {"ok": False, "error": "usage: todo-undo <id> <title...>"}
        return cmd_todo_undo(_now(), args[0], " ".join(args[1:]))
    if cmd == "wake":
        if args:
            return {"ok": False, "error": "wake takes no arguments"}
        return cmd_wake(_now(), load_config())
    if cmd != "state" and cmd not in ACTIONS:
        return {"ok": False, "error": f"unknown command {cmd!r}"}
    now = _now()
    if cmd == "state":
        if args:
            return {"ok": False, "error": "state takes no arguments"}
        return cmd_state(now, load_config())
    return apply_action(cmd, args, now)


def main(argv=None):
    """Run one command and print exactly one JSON line. Exit code 0 when ok, else 1."""
    argv = sys.argv[1:] if argv is None else list(argv)
    try:
        out = _dispatch(argv)
    except ActionError as e:
        out = {"ok": False, "error": str(e)}
    except Exception as e:  # never a traceback on stdout
        out = {"ok": False, "error": f"{type(e).__name__}: {e}"}
    sys.stdout.write(json.dumps(out) + "\n")
    sys.stdout.flush()
    try:  # best-effort: spawn a detached `day.py sync` and return at once; never changes the JSON or exit code
        import day_sync
        day_sync.auto_sync(argv, out)
    except Exception:
        pass
    return 0 if out.get("ok") else 1
