#!/usr/bin/env python3
"""Write actions for the Today widget.

  life_action.py habit <habit_id> <status|clear>   set today's status (habit tracker patch API)
  life_action.py todo <task_id> [id...]             mark todos done (todo API :9393)
  life_action.py todo-undo <task_id> [id...]        reopen todos
Prints one JSON line: {"ok": bool, "error"?: str}
"""
import json
import os
import sys
import urllib.request
from datetime import datetime

def _verticalshell_host():
    if os.environ.get("LIFE_HOST"):
        return os.environ["LIFE_HOST"]
    try:
        cfg_path = os.environ.get("VERTICALSHELL_CONFIG") or os.path.expanduser("~/.config/verticalshell/config.json")
        with open(cfg_path) as f:
            return json.load(f).get("homelab", {}).get("lifeApiHost", "")
    except Exception:
        return ""


HOST = _verticalshell_host()
STATUSES = {"done", "prayed", "masjid", "qada", "partial", "missed", "exempt"}


def post(url, payload=None):
    data = json.dumps(payload or {}).encode()
    req = urllib.request.Request(url, data=data, method="POST", headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=8) as r:
        body = r.read()
    try:
        return json.loads(body)
    except Exception:
        return {}


def main(argv):
    try:
        if len(argv) == 3 and argv[0] == "habit":
            hid, status = argv[1], argv[2]
            if status != "clear" and status not in STATUSES:
                raise ValueError(f"bad status {status}")
            today = datetime.now().astimezone().strftime("%Y-%m-%d")
            user = os.environ.get("VERTICALSHELL_USER", os.environ.get("USER", "user"))
            r = post(f"http://{HOST}:7476/habits/entries",
                     {"user": user, "entries": {today: {hid: None if status == "clear" else status}}})
            ok = r.get("ok", False)
            out = {"ok": ok} if ok else {"ok": False, "error": r.get("error", "unknown")}
        elif len(argv) >= 2 and argv[0] in ("todo", "todo-undo"):
            suffix = "done" if argv[0] == "todo" else "undo"
            for tid in argv[1:]:  # duplicates of the same title are closed together
                r = post(f"http://{HOST}:9393/todos/{int(tid)}/{suffix}")
                if not r.get("ok"):
                    raise RuntimeError(f"todo {suffix} failed for {tid}: {str(r)[:80]}")
            out = {"ok": True}
        else:
            raise ValueError("usage: habit <id> <status|clear> | todo <id> [id...] | todo-undo <id> [id...]")
    except Exception as e:
        out = {"ok": False, "error": str(e)[:120]}
    print(json.dumps(out))
    return 0 if out["ok"] else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
