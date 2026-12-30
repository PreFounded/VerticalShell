#!/usr/bin/env python3
"""Day-structure CLI: `python3 day.py <state|tick|untick|snooze|praying|prayed|bypass|restday|activity|gate-restart|idle-seen|todo-done|todo-undo|sync> [args]`.
`todo-done <id> <title...>` completes the todo via the backend (life_action.py) and, only when that succeeds, keeps it
on today's board as a done row (state.todos_done, reset with the day). `todo-undo <id> <title...>` reopens it
and removes that done row.
`wake` is the Space press on the dawn (day_wake.py): records today as on time or late in wake.json, sets the
day's first_activity to the press, and returns the sunrise tree numbers (run, best, total, freezes, history).

Every command prints exactly one JSON line and exits 0 when ok, 1 otherwise.
Env: VERTICALSHELL_DAY_DIR overrides the state dir. DAY_FAKE_NOW (ISO datetime, local time if naive)
overrides "now" for every command; test only.
`sync` flushes the outbox (tracker writes, then events, state and config to the lab); it refuses under
DAY_FAKE_NOW. `state` and every action also try a best-effort sync (8 s budget) unless DAY_FAKE_NOW,
VERTICALSHELL_DAY_NO_SYNC or VERTICALSHELL_DAY_DIR is set. LIFE_HOST and VERTICALSHELL_DAY_LAB_DIR (path under the lab home) override targets.
"""
from day_core import main

raise SystemExit(main())
