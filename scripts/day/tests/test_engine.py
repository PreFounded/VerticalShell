try:
    import _env  # noqa: F401
except ImportError:
    from . import _env  # noqa: F401
import copy
import json
import unittest
from datetime import date, datetime, timedelta
from unittest import mock

import day_core
from day_core import DayState, TZ, compute
DEFAULT_CONFIG = {
    "prayer_habits": {"Fajr": "h_1", "Dhuhr": "h_2", "Asr": "h_3", "Maghrib": "h_4", "Isha": "h_5"},
    "phases": [
        {
            "id": "morning",
            "name": "Morning",
            "items": [
                {"id": "brush", "label": "Brush", "habit": None, "source": "habit"},
                {"id": "shower", "label": "Shower", "habit": None, "source": "habit"},
                {"id": "fajr", "label": "Fajr", "habit": "h_1", "source": "habit"},
                {"id": "read", "label": "Read 15m", "habit": "h_6", "source": "habit"},
            ],
        },
        {
            "id": "work",
            "name": "Work",
            "items": [
                {"id": "goal_work", "label": "Goal work", "habit": None, "source": "habit"},
                {"id": "lang", "label": "Lang practice", "habit": "h_11", "source": "habit"},
            ],
        },
        {
            "id": "winddown",
            "name": "Winddown",
            "items": [
                {"id": "evening_read", "label": "Evening read", "habit": "h_10", "source": "habit"},
                {"id": "tidy", "label": "Desk reset", "habit": "h_7", "source": "habit"},
            ],
        },
    ],
}

DAY = date(2026, 11, 15)
DAY_ISO = DAY.isoformat()
# Fixed prayer fixture for 2026-11-15, built from the real prayer maths (never hand-typed).
PRAYERS = {p["name"]: p for p in day_core.prayers_for_day(DAY)}
FAJR = PRAYERS["Fajr"]["at"]
ASR = PRAYERS["Asr"]["at"]
ASR_END = PRAYERS["Asr"]["window_end"]
ISHA = PRAYERS["Isha"]["at"]
MIN = timedelta(minutes=1)
SEEN = (FAJR + MIN).isoformat()  # idle-seen recorded just after fajr
ISHA_MARKED = {"Isha": {"marked": "prayed"}}  # from 20:30 an unmarked Isha takes over and outranks wind-down


def local_dt(h, mi=0, d=15):
    return datetime(2026, 11, d, h, mi, tzinfo=TZ)


def ids(phase_id):
    phase = next(p for p in DEFAULT_CONFIG["phases"] if p["id"] == phase_id)
    return [i["id"] for i in phase["items"] if i["source"] != "todo"]


def ticked(*phase_ids, at=None):
    stamp = (at or local_dt(1)).isoformat()
    return {i: stamp for pid in phase_ids for i in ids(pid)}


def state(**kw):
    """A day with the morning list done, so prayer and work tests are not stopped by the morning gate.
    Pass open_morning=True (or your own ticks) for morning-gate tests."""
    open_morning = kw.pop("open_morning", False)
    if not open_morning and "ticks" not in kw:
        kw["ticks"] = ticked("morning")
    return DayState(day=DAY_ISO, **kw)


def run(now, st=None, todos=None, habits=None, cfg=None):
    return compute(now, st or state(), todos or [], habits or {}, cfg or DEFAULT_CONFIG)


def prayer(snap, name):
    return next(p for p in snap["prayers"] if p["name"] == name)


class PhaseGateTests(unittest.TestCase):
    def test_fixture_is_sane(self):
        self.assertEqual(len(PRAYERS), 5)
        self.assertLess(FAJR, ASR)
        self.assertGreater(ASR_END - ASR, timedelta(minutes=60))

    def test_snapshot_is_json_serialisable_with_contract_keys(self):
        snap = run(FAJR + 30 * MIN, state(idle_seen_at=SEEN))
        json.dumps(snap)
        for key in ("now", "day", "phase", "phaseLabel", "progress", "items", "moreCount", "gate",
                    "prayers", "nextPrayer", "wake", "engagedNow"):
            self.assertIn(key, snap)
        self.assertEqual(snap["day"], DAY_ISO)
        self.assertEqual(set(snap["gate"]), {"mode", "reason", "bypassUntil"})
        self.assertEqual(set(snap["progress"]), {"done", "total"})
        for item in snap["items"]:
            self.assertEqual(set(item), {"id", "label", "done", "source"})
        self.assertEqual(len(snap["prayers"]), 5)
        self.assertEqual(snap["wake"], {"target": "05:30", "firstActivity": None})

    def test_wake_target_from_config_and_first_activity(self):
        cfg = copy.deepcopy(DEFAULT_CONFIG)
        cfg["wake_target"] = "06:15"
        snap = run(local_dt(9), state(first_activity="2026-11-15T06:10:00+04:00"), cfg=cfg)
        self.assertEqual(snap["wake"], {"target": "06:15", "firstActivity": "2026-11-15T06:10:00+04:00"})

    def test_before_fajr_no_gate(self):
        snap = run(FAJR - MIN, state(idle_seen_at=SEEN, open_morning=True))
        self.assertEqual(snap["phase"], "morning")
        self.assertEqual(snap["gate"]["mode"], "none")
        self.assertFalse(snap["engagedNow"])

    def test_after_fajr_idle_seen_locks_morning(self):
        snap = run(FAJR + 5 * MIN, state(idle_seen_at=SEEN, open_morning=True))
        self.assertEqual(snap["phase"], "morning")
        self.assertEqual(snap["gate"]["mode"], "morning")
        self.assertTrue(snap["gate"]["reason"])
        self.assertTrue(snap["engagedNow"])

    def test_after_fajr_locks_without_any_idle(self):
        # the old idle trigger never fired on a day he was up before fajr; fajr alone engages now
        snap = run(FAJR + 5 * MIN, state(idle_seen_at=None, open_morning=True))
        self.assertEqual(snap["gate"]["mode"], "morning")
        self.assertTrue(snap["engagedNow"])
        self.assertFalse(snap["gateMissing"])

    def test_before_fajr_gate_is_off_with_reason(self):
        snap = run(FAJR - MIN, state(idle_seen_at=None, open_morning=True))
        self.assertEqual((snap["gate"]["mode"], snap["gate"]["reason"]), ("none", "before fajr"))
        self.assertFalse(snap["gateMissing"])

    def test_restday_is_not_gate_missing(self):
        snap = run(FAJR + 5 * MIN, state(restday=True))
        self.assertEqual(snap["gate"]["mode"], "none")
        self.assertFalse(snap["gateMissing"])  # rest day is deliberate

    def test_engaged_stays_locked_without_idle_and_is_not_engaged_now(self):
        snap = run(FAJR + 90 * MIN, state(idle_seen_at=None, engaged=True, open_morning=True))
        self.assertEqual(snap["gate"]["mode"], "morning")
        self.assertFalse(snap["engagedNow"])

    def test_idle_before_fajr_no_longer_matters(self):
        st = state(idle_seen_at=(FAJR - 70 * MIN).isoformat(), open_morning=True)  # e.g. 04:06, up and away
        snap = run(FAJR + 30 * MIN, st)
        self.assertEqual(snap["gate"]["mode"], "morning")
        self.assertTrue(snap["engagedNow"])

    def test_idle_exactly_at_fajr_engages(self):
        snap = run(FAJR + MIN, state(idle_seen_at=FAJR.isoformat(), open_morning=True))
        self.assertEqual(snap["gate"]["mode"], "morning")
        self.assertTrue(snap["engagedNow"])

    def test_idle_after_fajr_engages(self):
        snap = run(FAJR + 40 * MIN, state(idle_seen_at=(FAJR + 30 * MIN).isoformat(), open_morning=True))
        self.assertEqual(snap["gate"]["mode"], "morning")

    def test_idle_seen_at_return_time_after_a_night_idle_engages(self):
        # idle at 22:05 yesterday was filed under yesterday; the return at 05:30 records idle-seen again
        st = state(idle_seen_at=local_dt(5, 30).isoformat(), open_morning=True)
        self.assertLess(FAJR, local_dt(5, 30))
        snap = run(local_dt(5, 30), st)
        self.assertEqual(snap["gate"]["mode"], "morning")

    def test_junk_idle_seen_at_does_not_break_the_engine(self):
        for junk in ("junk", "", "day"):
            snap = run(FAJR + 5 * MIN, state(idle_seen_at=junk, open_morning=True))
            self.assertEqual(snap["gate"]["mode"], "morning", junk)

    def test_naive_idle_seen_at_is_local_time(self):
        naive = (FAJR + 2 * MIN).replace(tzinfo=None).isoformat()
        snap = run(FAJR + 5 * MIN, state(idle_seen_at=naive, open_morning=True))
        self.assertEqual(snap["gate"]["mode"], "morning")

    def test_morning_items_and_progress(self):
        st = state(idle_seen_at=SEEN, ticks={"brush": "x", "shower": "x"})
        snap = run(FAJR + 5 * MIN, st, habits={"h_6": "done"})
        self.assertEqual([i["id"] for i in snap["items"]], ids("morning"))
        done = {i["id"] for i in snap["items"] if i["done"]}
        self.assertEqual(done, {"brush", "shower", "read"})
        self.assertEqual(snap["progress"], {"done": 3, "total": len(ids("morning"))})

    def test_fajr_item_ticks_via_prayer_marking(self):
        st = state(prayer={"Fajr": {"marked": "prayed"}}, open_morning=True)
        snap = run(FAJR + 5 * MIN, st)
        self.assertTrue(next(i for i in snap["items"] if i["id"] == "fajr")["done"])
        self.assertEqual(prayer(snap, "Fajr")["status"], "done")

    def test_morning_complete_goes_to_work(self):
        st = state(idle_seen_at=SEEN, engaged=True, ticks=ticked("morning"))
        snap = run(local_dt(9), st)
        self.assertEqual(snap["phase"], "work")
        self.assertEqual(snap["gate"]["mode"], "none")
        self.assertFalse(snap["engagedNow"])

    def test_morning_bypass_is_a_window_and_the_list_stays_open(self):
        now = local_dt(9)
        until = now + timedelta(minutes=3)
        st = state(engaged=True, open_morning=True, bypass={"morning": until.isoformat()})
        snap = run(now, st)
        self.assertEqual(snap["phase"], "morning")  # not moved to work
        self.assertEqual(snap["gate"]["mode"], "none")
        self.assertEqual(snap["gate"]["bypassUntil"], until.isoformat())
        self.assertEqual(snap["morningBypassesLeft"], 2)

    def test_gate_comes_back_when_the_morning_bypass_window_ends(self):
        now = local_dt(9)
        st = state(engaged=True, open_morning=True, bypass={"morning": (now - timedelta(seconds=1)).isoformat()})
        snap = run(now, st)
        self.assertEqual(snap["phase"], "morning")
        self.assertEqual(snap["gate"]["mode"], "morning")

    def test_junk_morning_bypass_value_does_not_block_the_gate(self):
        snap = run(FAJR + 5 * MIN, state(open_morning=True, bypass={"morning": "day"}))
        self.assertEqual(snap["gate"]["mode"], "morning")
        self.assertTrue(snap["engagedNow"])

    def test_morning_bypasses_left_counts_down(self):
        st = state(open_morning=True, morning_bypasses=[local_dt(9).isoformat()])
        self.assertEqual(run(local_dt(9, 10), st)["morningBypassesLeft"], 1)

    def test_work_empty_todos_goes_to_free(self):
        st = state(ticks=ticked("morning", "work"))
        snap = run(local_dt(12), st, todos=[])
        self.assertEqual(snap["phase"], "free")
        self.assertEqual(snap["items"], [])
        self.assertEqual(snap["progress"], {"done": 0, "total": 0})
        self.assertEqual(snap["gate"]["mode"], "none")

    def test_todo_does_not_gate_phase_and_lives_in_its_own_block(self):
        st = state(ticks=ticked("morning", "work"))
        snap = run(local_dt(12), st, todos=[{"id": 7, "title": "call bank"}])
        self.assertEqual(snap["phase"], "free")
        self.assertEqual(snap["items"], [])
        block = snap["todoBlock"]
        self.assertEqual((block["items"][0]["label"], block["items"][0]["done"]), ("call bank", False))
        self.assertEqual(block["count"], 1)

    def test_work_zero_todos_but_fixed_items_pending_stays_work(self):
        st = state(ticks=ticked("morning"))
        snap = run(local_dt(12), st, todos=[])
        self.assertEqual(snap["phase"], "work")
        self.assertEqual([i["id"] for i in snap["items"]], ["goal_work", "lang"])
        self.assertEqual(snap["progress"], {"done": 0, "total": 2})

    def test_todo_block_is_uncapped(self):
        todos = [{"id": n, "title": f"t{n}"} for n in range(30)]
        snap = run(local_dt(12), state(ticks=ticked("morning")), todos=todos)
        block = snap["todoBlock"]
        self.assertEqual((len(block["items"]), block["count"]), (30, 30))
        self.assertEqual(snap["progress"]["total"], 2)


    def test_2100_locks_winddown_even_when_items_done(self):
        st = state(ticks=ticked("morning", "work", "winddown"), prayer=ISHA_MARKED)  # Isha takes over from 20:30 (F8)
        snap = run(local_dt(21), st)
        self.assertEqual(snap["phase"], "winddown")
        self.assertEqual(snap["gate"]["mode"], "winddown")
        snap = run(local_dt(23, 30), st)
        self.assertEqual(snap["gate"]["mode"], "winddown")
        snap = run(local_dt(2, 59, d=16), st)
        self.assertEqual(snap["day"], DAY_ISO)
        self.assertEqual(snap["gate"]["mode"], "winddown")

    def test_just_before_2100_is_not_winddown(self):
        snap = run(local_dt(20, 59), state(ticks=ticked("morning", "work"), prayer=ISHA_MARKED))
        self.assertEqual(snap["phase"], "free")
        self.assertEqual(snap["gate"]["mode"], "none")

    def test_winddown_overrides_unfinished_morning(self):
        snap = run(local_dt(21, 5), state(idle_seen_at=SEEN, engaged=True, prayer=ISHA_MARKED))
        self.assertEqual(snap["phase"], "winddown")
        self.assertEqual(snap["gate"]["mode"], "winddown")
        self.assertFalse(snap["engagedNow"])

    def test_winddown_bypass_30min_then_relocks(self):
        start = local_dt(21, 10)
        until = start + timedelta(minutes=30)
        st = state(ticks=ticked("morning", "work"), bypass={"winddown": until.isoformat()}, prayer=ISHA_MARKED)
        snap = run(start + 29 * MIN, st)
        self.assertEqual(snap["gate"]["mode"], "none")
        self.assertEqual(snap["gate"]["bypassUntil"], until.isoformat())
        snap = run(until, st)
        self.assertEqual(snap["gate"]["mode"], "winddown")
        self.assertIsNone(snap["gate"]["bypassUntil"])

    def test_winddown_bypass_garbage_value_is_ignored(self):
        st = state(bypass={"winddown": "not a time"}, prayer=ISHA_MARKED)
        self.assertEqual(run(local_dt(21, 10), st)["gate"]["mode"], "winddown")

    def test_restday_never_gates(self):
        st = state(restday=True, idle_seen_at=SEEN, engaged=True)
        for now in (FAJR + 5 * MIN, ASR_END - 10 * MIN, local_dt(21, 30)):
            snap = run(now, st)
            self.assertEqual(snap["phase"], "free")
            self.assertEqual(snap["gate"]["mode"], "none")
            self.assertEqual(snap["items"], [])
        st = state(restday=True, prayer={"Asr": {"snoozes": 2, "snooze_until": (ASR + 20 * MIN).isoformat()}})
        self.assertEqual(run(ASR + 60 * MIN, st)["gate"]["mode"], "none")

    def test_clock_set_back_does_not_relock_finished_morning(self):
        st = state(idle_seen_at=SEEN, engaged=True, ticks=ticked("morning"))
        self.assertEqual(run(local_dt(10), st)["gate"]["mode"], "none")
        for earlier in (FAJR - 60 * MIN, FAJR + 2 * MIN, local_dt(3, 30)):
            snap = run(earlier, st)
            self.assertEqual(snap["gate"]["mode"], "none", earlier)
            self.assertFalse(snap["engagedNow"], earlier)
            self.assertEqual(snap["phase"], "work", earlier)

    def test_compute_does_not_mutate_inputs(self):
        st = state(idle_seen_at=SEEN)
        before = copy.deepcopy(st)
        todos = [{"id": 1, "title": "a"}]
        cfg = copy.deepcopy(DEFAULT_CONFIG)
        run(FAJR + 5 * MIN, st, todos=todos, cfg=cfg)
        self.assertEqual(st, before)
        self.assertEqual(todos, [{"id": 1, "title": "a"}])
        self.assertEqual(cfg, DEFAULT_CONFIG)

    def test_no_wall_clock_access(self):
        with mock.patch("day_core.datetime", wraps=datetime) as m:
            m.now.side_effect = AssertionError("compute must not call now()")
            m.utcnow.side_effect = AssertionError("compute must not call utcnow()")
            run(FAJR + 5 * MIN, state(idle_seen_at=SEEN))

    def test_foreign_tz_now_is_normalised(self):
        from zoneinfo import ZoneInfo
        utc_now = (FAJR + 5 * MIN).astimezone(ZoneInfo("UTC"))
        snap = run(utc_now, state(idle_seen_at=SEEN, open_morning=True))
        self.assertEqual(snap["gate"]["mode"], "morning")
        self.assertEqual(snap["day"], DAY_ISO)


class LadderTests(unittest.TestCase):
    def test_asr_due_then_snooze_offered_at_10min(self):
        snap = run(ASR, state())
        p = prayer(snap, "Asr")
        self.assertEqual((p["status"], p["snoozesLeft"], p["snoozeOffered"]), ("due", 2, False))
        self.assertEqual(snap["gate"]["mode"], "none")
        self.assertEqual(p["at"], ASR.isoformat())
        self.assertEqual(p["windowEnd"], ASR_END.isoformat())
        self.assertEqual(p["minutesLeft"], int((ASR_END - ASR).total_seconds() // 60))
        self.assertFalse(prayer(run(ASR + 9 * MIN, state()), "Asr")["snoozeOffered"])
        snap = run(ASR + 10 * MIN, state())
        p = prayer(snap, "Asr")
        self.assertEqual((p["status"], p["snoozeOffered"]), ("due", True))
        self.assertEqual(snap["gate"]["mode"], "none")

    def test_future_prayer_status(self):
        p = prayer(run(ASR - MIN, state()), "Asr")
        self.assertEqual((p["status"], p["snoozesLeft"], p["snoozeOffered"]), ("future", 2, False))

    def test_snooze_reports_snoozed_until(self):
        until = ASR + 25 * MIN
        st = state(prayer={"Asr": {"snoozes": 1, "snooze_until": until.isoformat()}})
        snap = run(ASR + 15 * MIN, st)
        p = prayer(snap, "Asr")
        self.assertEqual((p["status"], p["snoozesLeft"], p["snoozeUntil"]), ("snoozed", 1, until.isoformat()))
        self.assertFalse(p["snoozeOffered"])
        self.assertEqual(snap["gate"]["mode"], "none")
        after = prayer(run(until + MIN, st), "Asr")
        self.assertEqual((after["status"], after["snoozeOffered"], after["snoozeUntil"]), ("due", True, None))

    def test_two_snoozes_then_takeover(self):
        until = ASR + 40 * MIN
        st = state(prayer={"Asr": {"snoozes": 2, "snooze_until": until.isoformat()}})
        snap = run(until - MIN, st)
        self.assertEqual(prayer(snap, "Asr")["status"], "snoozed")
        self.assertEqual(snap["gate"]["mode"], "none")
        snap = run(until, st)
        p = prayer(snap, "Asr")
        self.assertEqual((p["status"], p["snoozesLeft"]), ("takeover", 0))
        self.assertEqual(snap["gate"]["mode"], "prayer")
        self.assertIn("Asr", snap["gate"]["reason"])

    def test_takeover_30min_before_window_end_overrides_snoozes(self):
        st = state(prayer={"Asr": {"snoozes": 1, "snooze_until": (ASR_END - 20 * MIN).isoformat()}})
        snap = run(ASR_END - 31 * MIN, st)
        self.assertEqual(prayer(snap, "Asr")["status"], "snoozed")
        self.assertEqual(snap["gate"]["mode"], "none")
        snap = run(ASR_END - 30 * MIN, st)
        p = prayer(snap, "Asr")
        self.assertEqual((p["status"], p["snoozesLeft"]), ("takeover", 0))
        self.assertEqual(snap["gate"]["mode"], "prayer")

    def test_window_already_inside_30min_at_adhan_takes_over_immediately(self):
        short = [dict(p) for p in day_core.prayers_for_day(DAY)]
        asr = next(p for p in short if p["name"] == "Asr")
        asr["window_end"] = asr["at"] + 25 * MIN
        with mock.patch("day_core.prayers_for_day", return_value=short):
            snap = run(asr["at"], state())
            p = prayer(snap, "Asr")
            self.assertEqual((p["status"], p["snoozesLeft"], p["snoozeOffered"]), ("takeover", 0, False))
            self.assertEqual(snap["gate"]["mode"], "prayer")
            before = prayer(run(asr["at"] - MIN, state()), "Asr")
            self.assertEqual(before["status"], "future")

    def test_short_window_no_snooze_possible_before_takeover(self):
        short = [dict(p) for p in day_core.prayers_for_day(DAY)]
        asr = next(p for p in short if p["name"] == "Asr")
        asr["window_end"] = asr["at"] + 35 * MIN  # takeover at +5, lead is 10
        with mock.patch("day_core.prayers_for_day", return_value=short):
            p = prayer(run(asr["at"] + 2 * MIN, state()), "Asr")
            self.assertEqual((p["status"], p["snoozesLeft"], p["snoozeOffered"]), ("due", 0, False))

    def _praying_state(self):
        until = ASR + 40 * MIN
        start = until + 5 * MIN
        end = start + 10 * MIN
        st = state(prayer={"Asr": {"snoozes": 2, "snooze_until": until.isoformat(),
                                   "praying_until": end.isoformat()}})
        return st, end

    def test_praying_keeps_gate_locked_during_timer(self):
        st, end = self._praying_state()
        for now in (end - 10 * MIN, end - 9 * MIN, end - MIN):
            snap = run(now, st)
            p = prayer(snap, "Asr")
            self.assertEqual((p["status"], p["autoMark"]), ("praying", False), now)
            self.assertEqual(snap["gate"]["mode"], "prayer", now)

    def test_praying_expiry_marks_prayer_done_and_lifts_gate(self):
        st, end = self._praying_state()
        for now in (end, end + 30 * MIN, ASR_END + 5 * MIN):
            snap = run(now, st)
            self.assertEqual(prayer(snap, "Asr")["status"], "done", now)
            self.assertEqual(snap["gate"]["mode"], "none", now)

    def test_praying_expiry_sets_auto_mark_flag(self):
        st, end = self._praying_state()
        self.assertTrue(prayer(run(end, st), "Asr")["autoMark"])
        marked = state(prayer={"Asr": dict(st.prayer["Asr"], marked="prayed")})
        p = prayer(run(end, marked), "Asr")
        self.assertEqual((p["status"], p["autoMark"]), ("done", False))
        self.assertFalse(prayer(run(end, state()), "Asr")["autoMark"])

    def test_praying_started_in_last_moments_survives_window_end(self):
        st = state(prayer={"Asr": {"praying_until": (ASR_END + 8 * MIN).isoformat()}})
        snap = run(ASR_END + MIN, st)
        self.assertEqual(prayer(snap, "Asr")["status"], "praying")
        self.assertEqual(snap["gate"]["mode"], "prayer")

    def test_praying_takes_effect_before_takeover_too(self):
        st = state(prayer={"Asr": {"praying_until": (ASR + 20 * MIN).isoformat()}})
        snap = run(ASR + 15 * MIN, st)
        self.assertEqual(prayer(snap, "Asr")["status"], "praying")
        self.assertEqual(snap["gate"]["mode"], "prayer")

    def test_fajr_praying_does_not_gate_but_auto_marks(self):
        st = state(prayer={"Fajr": {"praying_until": (FAJR + 20 * MIN).isoformat()}})
        snap = run(FAJR + 15 * MIN, st)
        self.assertEqual(snap["gate"]["mode"], "none")
        snap = run(FAJR + 21 * MIN, st)
        p = prayer(snap, "Fajr")
        self.assertEqual((p["status"], p["autoMark"]), ("done", True))

    def test_marked_prayer_never_gates(self):
        for mark in ("prayed", "masjid", "qada"):
            st = state(prayer={"Asr": {"snoozes": 2, "marked": mark}})
            for now in (ASR + 5 * MIN, ASR_END - 10 * MIN):
                snap = run(now, st)
                self.assertEqual(prayer(snap, "Asr")["status"], "done")
                self.assertEqual(snap["gate"]["mode"], "none")

    def test_ladder_clears_after_window_end(self):
        st = state(prayer={"Asr": {"snoozes": 2, "snooze_until": (ASR + 40 * MIN).isoformat()}})
        self.assertEqual(run(ASR_END - MIN, st)["gate"]["mode"], "prayer")
        snap = run(ASR_END, st)
        p = prayer(snap, "Asr")
        self.assertEqual((p["status"], p["snoozesLeft"], p["minutesLeft"]), ("missed", 0, 0))
        self.assertEqual(snap["gate"]["mode"], "none")

    def test_fajr_never_takes_over(self):
        st = state(prayer={"Fajr": {"snoozes": 2, "snooze_until": FAJR.isoformat()}})
        window_end = PRAYERS["Fajr"]["window_end"]
        for now in (FAJR + 5 * MIN, window_end - 10 * MIN):
            snap = run(now, st)
            self.assertNotIn(prayer(snap, "Fajr")["status"], ("takeover", "snoozed"))
            self.assertNotEqual(snap["gate"]["mode"], "prayer")

    def test_prayer_takeover_outranks_morning(self):
        st = state(idle_seen_at=SEEN, engaged=True, open_morning=True,
                   prayer={"Asr": {"snoozes": 2, "snooze_until": ASR.isoformat()}})
        snap = run(ASR + 30 * MIN, st)
        self.assertEqual(snap["phase"], "morning")
        self.assertEqual(snap["gate"]["mode"], "prayer")

    def test_prayer_takeover_outranks_winddown(self):
        st = state(prayer={"Isha": {"snoozes": 2, "snooze_until": (ISHA + 40 * MIN).isoformat()}})
        snap = run(local_dt(21, 30), st)
        self.assertEqual(snap["phase"], "winddown")
        self.assertEqual(snap["gate"]["mode"], "prayer")
        bypassed = state(prayer=st.prayer, bypass={"winddown": local_dt(22).isoformat()})
        self.assertEqual(run(local_dt(21, 30), bypassed)["gate"]["mode"], "prayer")

    def test_next_prayer_is_first_future_one(self):
        snap = run(ASR - 30 * MIN, state())
        self.assertEqual(snap["nextPrayer"]["name"], "Asr")
        self.assertEqual(snap["nextPrayer"]["at"], ASR.isoformat())
        self.assertEqual(snap["nextPrayer"]["inSeconds"], 1800)
        snap = run(ASR, state())
        self.assertEqual(snap["nextPrayer"]["name"], "Maghrib")

    def test_next_prayer_after_isha_is_tomorrows_fajr(self):
        snap = run(ISHA + 10 * MIN, state())
        tomorrow = day_core.prayers_for_day(DAY + timedelta(days=1))[0]
        self.assertEqual(snap["nextPrayer"]["name"], "Fajr")
        self.assertEqual(snap["nextPrayer"]["at"], tomorrow["at"].isoformat())
        self.assertGreater(snap["nextPrayer"]["inSeconds"], 0)

    def test_garbage_prayer_state_values_do_not_raise(self):
        st = state(prayer={"Asr": {"snoozes": None, "snooze_until": "junk", "praying_until": 5, "marked": None}})
        snap = run(ASR + 20 * MIN, st)
        self.assertEqual(prayer(snap, "Asr")["status"], "due")

    def test_praying_entry_has_praying_until(self):
        st, end = self._praying_state()
        snap = run(end - 5 * MIN, st)
        p = prayer(snap, "Asr")
        self.assertEqual(p["status"], "praying")
        self.assertEqual(p["prayingUntil"], end.isoformat())
        fajr_end = FAJR + 20 * MIN
        snap = run(FAJR + 15 * MIN, state(prayer={"Fajr": {"praying_until": fajr_end.isoformat()}}))
        p = prayer(snap, "Fajr")
        self.assertEqual((p["status"], p["prayingUntil"]), ("praying", fajr_end.isoformat()))

    def test_non_praying_entries_have_none_praying_until(self):
        st = state(prayer={"Asr": {"snoozes": 1, "snooze_until": (ASR + 25 * MIN).isoformat()}})
        for now in (FAJR - MIN, FAJR + 5 * MIN, ASR - MIN, ASR + 15 * MIN, ASR_END + MIN):
            snap = run(now, st)
            for p in snap["prayers"]:
                self.assertIn("prayingUntil", p, now)
                self.assertIsNone(p["prayingUntil"], (now, p["name"]))
        marked = state(prayer={"Asr": {"marked": "prayed"}})
        self.assertIsNone(prayer(run(ASR + 5 * MIN, marked), "Asr")["prayingUntil"])
        bypassed = state(prayer={"Asr": {"bypassed": True}})
        self.assertIsNone(prayer(run(ASR + 5 * MIN, bypassed), "Asr")["prayingUntil"])

    def test_invalid_praying_timer_has_none_praying_until(self):
        now = ASR + 15 * MIN
        st = state(prayer={"Asr": {"praying_until": (now + 30 * MIN).isoformat()}})
        p = prayer(run(now, st), "Asr")
        self.assertNotEqual(p["status"], "praying")
        self.assertIsNone(p["prayingUntil"])

    def test_expired_praying_has_none_praying_until(self):
        st, end = self._praying_state()
        for now in (end, end + 30 * MIN):
            p = prayer(run(now, st), "Asr")
            self.assertEqual((p["status"], p["autoMark"]), ("done", True), now)
            self.assertIsNone(p["prayingUntil"], now)


class TrackerMarkedPrayerTests(unittest.TestCase):
    """F2: a prayer marked in the tracker (external client) counts as done in the ladder."""

    def test_tracker_done_statuses_stop_the_takeover(self):
        for status in ("prayed", "masjid", "done", "qada"):
            for now in (ASR + 15 * MIN, ASR_END - 10 * MIN):
                snap = run(now, state(), habits={"h_3": status})
                p = prayer(snap, "Asr")
                self.assertEqual((p["status"], p["autoMark"], p["snoozeOffered"]), ("done", False, False), (status, now))
                self.assertEqual(snap["gate"]["mode"], "none", (status, now))

    def test_tracker_status_is_truth_even_with_local_snoozes_used_up(self):
        st = state(prayer={"Asr": {"snoozes": 2, "snooze_until": (ASR + 40 * MIN).isoformat()}})
        self.assertEqual(run(ASR_END - 10 * MIN, st)["gate"]["mode"], "prayer")
        snap = run(ASR_END - 10 * MIN, st, habits={"h_3": "prayed"})
        self.assertEqual(prayer(snap, "Asr")["status"], "done")
        self.assertEqual(snap["gate"]["mode"], "none")

    def test_other_tracker_statuses_do_not_count(self):
        for status in ("", "partial", "missed", "exempt", "skipped", None):
            snap = run(ASR_END - 10 * MIN, state(), habits={"h_3": status})
            self.assertEqual(prayer(snap, "Asr")["status"], "takeover", status)

    def test_each_prayer_reads_its_own_habit(self):
        habits = {"h_2": "prayed", "h_3": "prayed"}  # Dhuhr and Asr only
        snap = run(local_dt(16), state(), habits=habits)
        self.assertEqual(prayer(snap, "Dhuhr")["status"], "done")
        self.assertEqual(prayer(snap, "Asr")["status"], "done")
        self.assertEqual(prayer(snap, "Maghrib")["status"], "future")
        habits = {"h_2": "prayed"}
        self.assertEqual(prayer(run(ASR + 15 * MIN, state(), habits=habits), "Asr")["status"], "due")

    def test_tracker_done_beats_an_expired_praying_timer_no_auto_mark(self):
        st = state(prayer={"Asr": {"praying_until": (ASR + 20 * MIN).isoformat()}})
        p = prayer(run(ASR + 25 * MIN, st, habits={"h_3": "prayed"}), "Asr")
        self.assertEqual((p["status"], p["autoMark"]), ("done", False))

    def test_tracker_done_ends_a_running_praying_timer_gate(self):
        st = state(prayer={"Asr": {"praying_until": (ASR + 20 * MIN).isoformat()}})
        snap = run(ASR + 15 * MIN, st, habits={"h_3": "prayed"})
        self.assertEqual(prayer(snap, "Asr")["status"], "done")
        self.assertEqual(snap["gate"]["mode"], "none")

    def test_fajr_from_the_tracker_is_done(self):
        p = prayer(run(FAJR + 5 * MIN, state(), habits={"h_1": "qada"}), "Fajr")
        self.assertEqual(p["status"], "done")


class IshaTakeoverTests(unittest.TestCase):
    """F8: Isha's window ends at tomorrow's fajr, so its takeover is capped at 30 min before wind-down."""
    WD_TAKEOVER = local_dt(20, 30)

    def test_isha_ignored_takes_over_at_2030(self):
        snap = run(self.WD_TAKEOVER - MIN, state())
        self.assertEqual(prayer(snap, "Isha")["status"], "due")
        self.assertEqual(snap["gate"]["mode"], "none")
        snap = run(self.WD_TAKEOVER, state())
        p = prayer(snap, "Isha")
        self.assertEqual((p["status"], p["snoozesLeft"], p["snoozeOffered"]), ("takeover", 0, False))
        self.assertEqual(snap["gate"]["mode"], "prayer")
        self.assertIn("Isha", snap["gate"]["reason"])

    def test_isha_takeover_persists_into_winddown_until_dealt_with(self):
        snap = run(local_dt(21, 30), state())
        self.assertEqual(snap["phase"], "winddown")
        self.assertEqual(snap["gate"]["mode"], "prayer")
        self.assertEqual(run(local_dt(23), state())["gate"]["mode"], "prayer")
        marked = state(prayer={"Isha": {"marked": "prayed"}})
        self.assertEqual(run(local_dt(21, 30), marked)["gate"]["mode"], "winddown")

    def test_isha_with_snoozes_behaves_like_the_others(self):
        self.assertFalse(prayer(run(ISHA + 9 * MIN, state()), "Isha")["snoozeOffered"])
        p = prayer(run(ISHA + 10 * MIN, state()), "Isha")
        self.assertEqual((p["status"], p["snoozeOffered"], p["snoozesLeft"]), ("due", True, 2))
        until = ISHA + 25 * MIN
        st = state(prayer={"Isha": {"snoozes": 1, "snooze_until": until.isoformat()}})
        p = prayer(run(ISHA + 20 * MIN, st), "Isha")
        self.assertEqual((p["status"], p["snoozesLeft"], p["snoozeUntil"]), ("snoozed", 1, until.isoformat()))
        two = state(prayer={"Isha": {"snoozes": 2, "snooze_until": until.isoformat()}})
        self.assertEqual(prayer(run(until - MIN, two), "Isha")["status"], "snoozed")
        snap = run(until, two)
        self.assertEqual(prayer(snap, "Isha")["status"], "takeover")
        self.assertEqual(snap["gate"]["mode"], "prayer")

    def test_isha_takeover_time_overrides_a_snooze_running_past_2030(self):
        st = state(prayer={"Isha": {"snoozes": 1, "snooze_until": (self.WD_TAKEOVER + 10 * MIN).isoformat()}})
        self.assertEqual(prayer(run(self.WD_TAKEOVER - MIN, st), "Isha")["status"], "snoozed")
        self.assertEqual(prayer(run(self.WD_TAKEOVER, st), "Isha")["status"], "takeover")

    def test_isha_marked_or_bypassed_does_not_take_over(self):
        self.assertEqual(prayer(run(local_dt(21), state(), habits={"h_5": "prayed"}), "Isha")["status"], "done")
        bypassed = state(prayer={"Isha": {"bypassed": True}})
        self.assertEqual(prayer(run(local_dt(21), bypassed), "Isha")["status"], "bypassed")

    def test_other_prayers_keep_window_end_minus_30(self):
        for name in ("Dhuhr", "Asr", "Maghrib"):
            end = PRAYERS[name]["window_end"]
            self.assertEqual(prayer(run(end - 31 * MIN, state()), name)["status"], "due", name)
            self.assertEqual(prayer(run(end - 30 * MIN, state()), name)["status"], "takeover", name)

    def test_summer_isha_after_2030_takes_over_no_earlier_than_adhan_plus_lead(self):
        shifted = [dict(p) for p in day_core.prayers_for_day(DAY)]
        isha = next(p for p in shifted if p["name"] == "Isha")
        isha["at"] = local_dt(20, 43)
        with mock.patch("day_core.prayers_for_day", return_value=shifted):
            before = prayer(run(local_dt(20, 52), state()), "Isha")
            self.assertEqual((before["status"], before["snoozesLeft"], before["snoozeOffered"]), ("due", 0, False))
            snap = run(local_dt(20, 53), state())
            self.assertEqual(prayer(snap, "Isha")["status"], "takeover")
            self.assertEqual(snap["gate"]["mode"], "prayer")
            self.assertEqual(prayer(run(local_dt(20, 42), state()), "Isha")["status"], "future")


if __name__ == "__main__":
    unittest.main()
