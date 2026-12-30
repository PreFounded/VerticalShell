#!/usr/bin/env python3
"""Standalone local todo store for VerticalShell (no homelab or external CLI required).

Stores todos in ~/.local/state/verticalshell/todos.json (override with $VERTICALSHELL_TODOS).
Implements the JSON protocols expected by services/TodoDrop.qml and services/LifeStats.qml:
  local_todos.py --parse TEXT [--preset today|tonight|tomorrow|next week]
  local_todos.py add-json                 (JSON object on stdin: {text, preset?, id?})
  local_todos.py flush --json
  local_todos.py list
  local_todos.py complete ID [ID...]
"""
import json
import os
import re
import sys
import tempfile
import uuid
from datetime import date, datetime, timedelta
from pathlib import Path

STORE = Path(os.environ.get("VERTICALSHELL_TODOS") or (Path.home() / ".local/state/verticalshell/todos.json"))

WEEKDAYS = {
    "mon": 0, "monday": 0,
    "tue": 1, "tues": 1, "tuesday": 1,
    "wed": 2, "wednesday": 2,
    "thu": 3, "thur": 3, "thurs": 3, "thursday": 3,
    "fri": 4, "friday": 4,
    "sat": 5, "saturday": 5,
    "sun": 6, "sunday": 6,
}

PRESETS = {
    "today": (0, "Today"),
    "tonight": (0, "Tonight"),
    "tomorrow": (1, "Tomorrow"),
    "next week": (7, "Next week"),
}


def load_store():
    try:
        data = json.loads(STORE.read_text(encoding="utf-8"))
        if isinstance(data, dict) and isinstance(data.get("items"), list):
            return data
    except (OSError, ValueError):
        pass
    return {"items": []}


def save_store(data):
    STORE.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".todos-", suffix=".tmp", dir=str(STORE.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2, ensure_ascii=False)
            f.write("\n")
        os.chmod(tmp, 0o600)
        os.replace(tmp, STORE)
    except Exception:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def _chip_for_date(d, today=None, time_label=""):
    today = today or date.today()
    delta = (d - today).days
    if delta == 0:
        base = "Tonight" if time_label == "tonight" else "Today"
    elif delta == 1:
        base = "Tomorrow"
    elif delta == -1:
        base = "Yesterday"
    elif 2 <= delta <= 6:
        base = d.strftime("%a")
    else:
        base = d.strftime("%b %-d")
    if time_label and time_label != "tonight":
        return f"{base} {time_label}"
    return base


def _extract_time(text):
    m = re.search(r"\b(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)\b", text, re.I)
    if m:
        hr, mn, ap = int(m.group(1)), int(m.group(2) or 0), m.group(3).lower()
        if 1 <= hr <= 12 and 0 <= mn <= 59:
            h24 = (hr % 12) + (12 if ap == "pm" else 0)
            label = f"{hr}:{mn:02d}{ap}" if mn else f"{hr}{ap}"
            return (h24, mn), label, text[:m.start()] + text[m.end():]
    m2 = re.search(r"\bat\s+(\d{1,2}):(\d{2})\b", text, re.I)
    if m2:
        hr, mn = int(m2.group(1)), int(m2.group(2))
        if 0 <= hr <= 23 and 0 <= mn <= 59:
            return (hr, mn), f"{hr:02d}:{mn:02d}", text[:m2.start()] + text[m2.end():]
    return None, "", text


def parse_todo(raw_text, preset="", today=None):
    today = today or date.today()
    work = " ".join(str(raw_text or "").strip().split())
    if not work:
        if preset in PRESETS:
            days, chip = PRESETS[preset]
            d = today + timedelta(days=days)
            due_iso = f"{d.isoformat()}T21:00:00" if preset == "tonight" else f"{d.isoformat()}T09:00:00"
            return {"title": "", "due": due_iso, "chip": chip, "phrase": False, "error": ""}
        return {"title": "", "due": None, "chip": "", "phrase": False, "error": ""}

    due_date = None
    time_hm = None
    time_label = ""
    phrase = False

    # ISO date YYYY-MM-DD
    m = re.search(r"\b(\d{4}-\d{2}-\d{2})\b", work)
    if m:
        try:
            due_date = date.fromisoformat(m.group(1))
            work = work[:m.start()] + work[m.end():]
            phrase = True
        except ValueError:
            pass

    # "in N days/weeks"
    if due_date is None:
        m = re.search(r"\bin\s+(\d+)\s+(day|days|week|weeks)\b", work, re.I)
        if m:
            n = int(m.group(1))
            mult = 7 if m.group(2).lower().startswith("week") else 1
            due_date = today + timedelta(days=n * mult)
            work = work[:m.start()] + work[m.end():]
            phrase = True

    # "next week" / "tomorrow" / "tonight" / "today"
    if due_date is None:
        for pat, days, is_tonight in (
            (r"\bnext\s+week\b", 7, False),
            (r"\btomorrow\b|\btmrw\b|\btmr\b", 1, False),
            (r"\btonight\b", 0, True),
            (r"\btoday\b", 0, False),
        ):
            m = re.search(pat, work, re.I)
            if m:
                due_date = today + timedelta(days=days)
                if is_tonight:
                    time_hm = (21, 0)
                    time_label = "tonight"
                work = work[:m.start()] + work[m.end():]
                phrase = True
                break

    # "next monday" / "on friday" / "monday"
    if due_date is None:
        m = re.search(
            r"\b(?:(next|on)\s+)?(monday|mon|tuesday|tues|tue|wednesday|wed|thursday|thurs|thur|thu|friday|fri|saturday|sat|sunday|sun)\b",
            work,
            re.I,
        )
        if m:
            target = WEEKDAYS[m.group(2).lower()]
            delta = (target - today.weekday()) % 7
            if delta == 0 or (m.group(1) and m.group(1).lower() == "next"):
                delta += 7
            due_date = today + timedelta(days=delta)
            work = work[:m.start()] + work[m.end():]
            phrase = True

    t_hm, t_lbl, work_after_t = _extract_time(work)
    if t_hm is not None:
        time_hm = t_hm
        time_label = t_lbl
        work = work_after_t
        phrase = True
        if due_date is None:
            due_date = today

    # Clean dangling prepositions/spaces
    title = re.sub(r"\s+(?:on|by|at|for)$", "", work.strip(), flags=re.I)
    title = " ".join(title.split()).strip(" ,;-")

    if not phrase and preset in PRESETS:
        days, chip = PRESETS[preset]
        due_date = today + timedelta(days=days)
        if preset == "tonight":
            time_hm = (21, 0)
            time_label = "tonight"
        due_iso = f"{due_date.isoformat()}T{(time_hm or (9, 0))[0]:02d}:{(time_hm or (9, 0))[1]:02d}:00"
        return {"title": title, "due": due_iso, "chip": chip, "phrase": False, "error": ""}

    if due_date is not None:
        hm = time_hm or (9, 0)
        due_iso = f"{due_date.isoformat()}T{hm[0]:02d}:{hm[1]:02d}:00"
        chip = _chip_for_date(due_date, today, time_label)
        return {
            "title": title,
            "due": due_iso,
            "chip": chip,
            "phrase": phrase,
            "error": "Add a title" if not title else "",
        }

    return {"title": title, "due": None, "chip": "", "phrase": False, "error": ""}


def _fmt_due(due_iso, today):
    if not due_iso:
        return "", False
    try:
        dt = datetime.fromisoformat(due_iso)
    except ValueError:
        return "", False
    delta = (dt.date() - today).days
    if delta < 0:
        return f"{-delta}d late", False
    if delta == 0:
        return "today", False
    if delta == 1:
        return "tmrw", True
    if delta <= 6:
        return dt.strftime("%a").lower(), True
    return dt.strftime("%b %-d"), True


def list_todos(today=None):
    today = today or date.today()
    data = load_store()
    open_items = [it for it in data["items"] if not it.get("done")]

    def sort_key(it):
        due = it.get("due")
        if due:
            try:
                d = datetime.fromisoformat(due).date()
                return (0 if d <= today else 2, due, it.get("created", ""))
            except ValueError:
                pass
        return (1, "", it.get("created", ""))

    open_items.sort(key=sort_key)
    out = []
    for it in open_items:
        label, upcoming = _fmt_due(it.get("due"), today)
        out.append({
            "id": it["id"],
            "ids": [it["id"]],
            "title": it.get("title", ""),
            "due": label,
            "dueIso": it.get("due"),
            "upcoming": upcoming,
        })
    return {"count": len(out), "list": out}


def add_todo(req):
    text = str(req.get("text") or "")
    preset = str(req.get("preset") or "")
    p = parse_todo(text, preset=preset)
    if p["error"]:
        return {"ok": False, "error": p["error"], "pending": 0}
    if not p["title"]:
        return {"ok": False, "error": "Add a title", "pending": 0}
    data = load_store()
    tid = str(req.get("id") or uuid.uuid4().hex[:12])
    if not any(it.get("id") == tid for it in data["items"]):
        data["items"].append({
            "id": tid,
            "title": p["title"],
            "due": p["due"],
            "done": False,
            "created": datetime.now().isoformat(timespec="seconds"),
        })
        save_store(data)
    return {"ok": True, "id": tid, "title": p["title"], "due": p["due"], "pending": 0}


def complete_todos(ids):
    want = set(str(i) for i in ids)
    data = load_store()
    changed = False
    now = datetime.now().isoformat(timespec="seconds")
    for it in data["items"]:
        if str(it.get("id")) in want and not it.get("done"):
            it["done"] = True
            it["doneAt"] = now
            changed = True
    if changed:
        save_store(data)
    return {"ok": True}


def main(argv):
    if not argv:
        print(json.dumps(list_todos()))
        return 0
    if argv[0] == "--parse":
        text = argv[1] if len(argv) > 1 else ""
        preset = ""
        if "--preset" in argv:
            i = argv.index("--preset")
            if i + 1 < len(argv):
                preset = argv[i + 1]
        print(json.dumps(parse_todo(text, preset=preset)))
        return 0
    if argv[0] == "add-json":
        try:
            req = json.loads(sys.stdin.read() or "{}")
        except ValueError:
            print(json.dumps({"ok": False, "error": "bad json", "pending": 0}))
            return 1
        print(json.dumps(add_todo(req)))
        return 0
    if argv[0] == "flush":
        print(json.dumps({"ok": True, "pending": 0}))
        return 0
    if argv[0] == "list":
        print(json.dumps(list_todos()))
        return 0
    if argv[0] == "complete":
        print(json.dumps(complete_todos(argv[1:])))
        return 0
    print(json.dumps({"ok": False, "error": f"unknown command: {argv[0]}"}))
    return 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
