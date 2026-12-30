"""The sunrise tree: wake window, press outcomes, miss at the cutoff, freezes, run/total/best, DISABLE."""
try:
    import _env  # noqa: F401
except ImportError:
    from . import _env  # noqa: F401
import contextlib
import copy
import io
import json
import os
from datetime import date, datetime, timedelta
from unittest import mock

import day_core
import day_sync
import day_wake
from day_core import TZ
from tests.test_actions import ActionTestCase

DAY = date(2026, 11, 15)
CFG = copy.deepcopy(day_core.DEFAULT_CONFIG)


def at(hhmm, day=DAY):
    h, m = hhmm.split(":")
    return datetime(day.year, day.month, day.day, int(h), int(m), tzinfo=TZ)


def log_of(start, outcomes):
    """A log starting at `start` with one record per char: o ontime, l late, r rest, '.' no record (miss)."""
    days = {}
    for i, ch in enumerate(outcomes):
        d = (start + timedelta(days=i)).isoformat()
        if ch != ".":
            days[d] = {"outcome": {"o": "ontime", "l": "late", "r": "rest"}[ch], "at": None}
    return {"version": 1, "start": start.isoformat(), "days": days}


def summary(outcomes, past_cutoff=True):
    start = date(2026, 1, 1)
    today = start + timedelta(days=len(outcomes) - 1)
    return day_wake.summarize(log_of(start, outcomes), today, past_cutoff)


class SummarizeTests(ActionTestCase):
    def test_empty_log(self):
        s = day_wake.summarize(None, DAY, False)
        self.assertEqual((s["run"], s["best"], s["total"], s["freezes"], s["history"]), (0, 0, 0, 0, ""))

    def test_run_total_best(self):
        s = summary("ooo.oo")
        self.assertEqual((s["run"], s["best"], s["total"]), (2, 3, 5))
        self.assertEqual(s["history"], "ooomoo")
        self.assertEqual(s["misses"], 1)

    def test_total_never_decreases(self):
        totals = [summary("oooo.l.o"[:n])["total"] for n in range(1, 9)]
        self.assertEqual(totals, sorted(totals))

    def test_freeze_earned_every_seven_and_capped_at_two(self):
        self.assertEqual(summary("o" * 6)["freezes"], 0)
        self.assertEqual(summary("o" * 7)["freezes"], 1)
        self.assertEqual(summary("o" * 14)["freezes"], 2)
        self.assertEqual(summary("o" * 28)["freezes"], 2)

    def test_freeze_covers_a_miss_and_keeps_the_run(self):
        s = summary("o" * 7 + ".")
        self.assertEqual((s["run"], s["freezes"], s["history"][-1]), (7, 0, "M"))
        self.assertTrue(s["freezeUsedToday"])
        s = summary("o" * 7 + ".o")
        self.assertEqual(s["run"], 8)

    def test_freeze_covers_a_late_press(self):
        s = summary("o" * 7 + "l")
        self.assertEqual((s["run"], s["freezes"], s["history"][-1]), (7, 0, "L"))

    def test_late_without_freeze_resets_the_run(self):
        s = summary("ooool")
        self.assertEqual((s["run"], s["best"], s["total"], s["history"]), (0, 4, 4, "oooo" + "l"))
        self.assertFalse(s["freezeUsedToday"])

    def test_second_miss_after_freeze_spent_resets(self):
        s = summary("o" * 7 + "..")
        self.assertEqual((s["run"], s["history"][-2:]), (0, "Mm"))

    def test_rest_changes_nothing(self):
        a, b = summary("ooo"), summary("oorro")
        self.assertEqual((a["run"], a["total"]), (b["run"], b["total"]))
        self.assertEqual(b["history"], "oorro")

    def test_today_pending_before_cutoff_is_left_out(self):
        s = summary("oo.", past_cutoff=False)
        self.assertEqual((s["run"], s["history"], s["today"]), (2, "oo", None))

    def test_today_without_press_after_cutoff_is_a_miss(self):
        s = summary("oo.", past_cutoff=True)
        self.assertEqual((s["run"], s["history"], s["today"]["outcome"]), (0, "oom", "miss"))

    def test_vigour_droops_on_misses_and_recovers(self):
        self.assertEqual(summary("ooo")["vigour"], 1.0)
        low = summary("o....")["vigour"]
        self.assertEqual(low, day_wake.VIGOUR_MIN)
        self.assertGreater(summary("o....oo")["vigour"], low)
        self.assertLess(summary("ool")["vigour"], 1.0)

    def test_start_reaches_back_to_the_earliest_record(self):
        log = log_of(date(2026, 1, 5), "o")
        log["days"]["2026-01-03"] = {"outcome": "ontime", "at": None}
        s = day_wake.summarize(log, date(2026, 1, 5), True)
        self.assertEqual(s["history"], "omo")


class WakeTimesTests(ActionTestCase):
    def test_defaults(self):
        self.assertEqual(day_wake.wake_times({}), ("06:30", "06:45", "10:00"))

    def test_from_config(self):
        self.assertEqual(day_wake.wake_times({"wake_screen_on": "6:10", "wake_deadline": "06:20"}),
                         ("06:10", "06:20", "10:00"))

    def test_bad_or_out_of_order_falls_back(self):
        self.assertEqual(day_wake.wake_times({"wake_deadline": "25:00"}), ("06:30", "06:45", "10:00"))
        self.assertEqual(day_wake.wake_times({"wake_screen_on": "07:00", "wake_deadline": "06:45"}),
                         ("06:30", "06:45", "10:00"))

    def test_clean_log_drops_bad_entries_and_rejects_bad_shape(self):
        self.assertIsNone(day_wake.clean_log({"days": {}}))
        self.assertIsNone(day_wake.clean_log([1, 2]))
        log = day_wake.clean_log({"start": "2026-11-01", "days": {
            "2026-11-02": {"outcome": "ontime", "at": "x"}, "junk": {"outcome": "ontime"},
            "2026-11-03": {"outcome": "nope"}, "2026-11-04": "o"}})
        self.assertEqual(list(log["days"]), ["2026-11-02"])


class DawnEngineTests(ActionTestCase):
    """compute() with a wake log: the dawn gate and the snapshot's wake block."""

    def snap(self, now, log=None, **state_fields):
        st = day_core.DayState(day=day_core.day_key(now).isoformat(), **state_fields)
        return day_core.compute(now, st, [], {}, CFG, log if log is not None else day_wake.new_log(DAY))

    def test_without_a_log_the_wake_block_is_legacy_and_no_dawn(self):
        snap = day_core.compute(at("06:35"), day_core.DayState(day=DAY.isoformat()), [], {}, CFG)
        self.assertEqual(snap["wake"], {"target": "05:30", "firstActivity": None})
        self.assertEqual(snap["gate"]["mode"], "morning")

    def test_dawn_from_the_wake_floor_until_the_cutoff(self):
        floor = day_core.wake_floor(DAY)
        self.assertEqual(self.snap(floor - timedelta(minutes=1))["gate"]["mode"], "none")
        for t in (floor, at("06:00"), at("06:30"), at("06:44"), at("07:30"), at("09:59")):
            s = self.snap(t)
            self.assertEqual(s["gate"]["mode"], "dawn", t)
            self.assertTrue(s["wake"]["dawn"])
            self.assertFalse(s["engagedNow"])
        after = self.snap(at("10:00"))
        self.assertNotEqual(after["gate"]["mode"], "dawn")
        self.assertFalse(after["wake"]["dawn"])
        self.assertEqual(after["wake"]["today"]["outcome"], "miss")

    def test_screen_wake_from_screen_on_time(self):
        self.assertFalse(self.snap(at("06:29"))["wake"]["screenWake"])
        self.assertTrue(self.snap(at("06:30"))["wake"]["screenWake"])

    def test_late_flag_and_times_in_block(self):
        w = self.snap(at("06:50"))["wake"]
        self.assertTrue(w["late"])
        self.assertEqual((w["screenOn"], w["deadline"], w["cutoff"]), ("06:30", "06:45", "10:00"))
        self.assertEqual(w["deadlineAt"], at("06:45").isoformat())
        self.assertFalse(self.snap(at("06:44"))["wake"]["late"])

    def test_pressed_today_means_morning_gate(self):
        log = day_wake.new_log(DAY)
        log["days"][DAY.isoformat()] = {"outcome": "ontime", "at": at("06:40").isoformat()}
        s = self.snap(at("06:41"), log)
        self.assertEqual(s["gate"]["mode"], "morning")
        self.assertTrue(s["engagedNow"])
        self.assertEqual((s["wake"]["run"], s["wake"]["total"], s["wake"]["history"]), (1, 1, "o"))

    def test_no_dawn_on_a_rest_day(self):
        s = self.snap(at("06:35"), restday=True)
        self.assertEqual(s["gate"]["mode"], "none")
        self.assertFalse(s["wake"]["dawn"])

    def test_log_not_started_yet_means_no_dawn(self):
        s = self.snap(at("06:35"), day_wake.new_log(DAY + timedelta(days=1)))
        self.assertEqual(s["gate"]["mode"], "morning")

    def test_dawn_also_covers_a_finished_morning_list(self):
        st = {"ticks": {i["id"]: at("05:00").isoformat() for i in CFG["phases"][0]["items"]}}
        st["prayer"] = {"Fajr": {"marked": "prayed"}}
        s = self.snap(at("06:35"), **st)
        self.assertEqual(s["gate"]["mode"], "dawn")


class WakeCommandTests(ActionTestCase):
    dawn_off = False

    def wake(self, now):
        return day_core.cmd_wake(now, CFG)

    def log(self):
        with open(os.path.join(self.dir, "wake.json")) as f:
            return json.load(f)

    def test_press_before_deadline_is_on_time_and_sets_first_activity(self):
        st = day_core.DayState(day=DAY.isoformat(), first_activity=at("03:58").isoformat())  # input guess
        day_core.save_state(st)
        r = self.wake(at("06:38"))
        self.assertTrue(r["ok"] and r["changed"])
        self.assertEqual((r["wake"]["outcome"], r["wake"]["run"], r["wake"]["total"]), ("ontime", 1, 1))
        self.assertEqual(day_core.load_state(at("06:38")).first_activity, at("06:38").isoformat())
        self.assertEqual(self.log()["days"][DAY.isoformat()]["outcome"], "ontime")
        ev = [e for e in self.events() if e["kind"] == "wake"]
        self.assertEqual(len(ev), 1)
        self.assertEqual(ev[0]["outcome"], "ontime")

    def test_press_at_deadline_is_late(self):
        r = self.wake(at("06:45"))
        self.assertEqual((r["wake"]["outcome"], r["wake"]["run"], r["wake"]["freezeUsed"]), ("late", 0, False))

    def test_late_press_spends_a_banked_freeze(self):
        log = log_of(DAY - timedelta(days=7), "o" * 7)
        day_wake.save_log(self.dir, log)
        r = self.wake(at("07:20"))
        self.assertEqual((r["wake"]["outcome"], r["wake"]["run"], r["wake"]["freezeUsed"], r["wake"]["freezes"]),
                         ("late", 7, True, 0))

    def test_seventh_on_time_morning_earns_a_freeze(self):
        day_wake.save_log(self.dir, log_of(DAY - timedelta(days=6), "o" * 6))
        r = self.wake(at("06:10"))
        self.assertEqual((r["wake"]["run"], r["wake"]["freezes"], r["wake"]["best"]), (7, 1, 7))

    def test_second_press_is_idempotent(self):
        first = self.wake(at("06:38"))
        second = self.wake(at("06:50"))
        self.assertTrue(second["ok"])
        self.assertFalse(second["changed"])
        self.assertEqual(second["wake"], first["wake"])
        self.assertEqual(len([e for e in self.events() if e["kind"] == "wake"]), 1)
        self.assertEqual(day_core.load_state(at("06:50")).first_activity, at("06:38").isoformat())

    def test_press_before_the_floor_or_after_the_cutoff_is_refused(self):
        early = self.wake(day_core.wake_floor(DAY) - timedelta(minutes=1))
        self.assertFalse(early["ok"])
        self.assertIn("too early", early["error"])
        late = self.wake(at("10:00"))
        self.assertFalse(late["ok"])
        self.assertIn("missed", late["error"])
        self.assertFalse(os.path.exists(os.path.join(self.dir, "wake.json")))

    def test_disable_refuses_the_press(self):
        open(os.path.join(self.dir, "DISABLE"), "w").close()
        r = self.wake(at("06:38"))
        self.assertFalse(r["ok"])
        self.assertIn("DISABLE", r["error"])

    def test_rest_day_refuses_the_press(self):
        day_core.save_state(day_core.DayState(day=DAY.isoformat(), restday=True))
        self.assertFalse(self.wake(at("06:38"))["ok"])

    def test_corrupt_log_refuses_and_is_left_alone(self):
        path = os.path.join(self.dir, "wake.json")
        with open(path, "w") as f:
            f.write("{nope")
        self.assertFalse(self.wake(at("06:38"))["ok"])
        with open(path) as f:
            self.assertEqual(f.read(), "{nope")

    def test_fake_clock_without_sandbox_refuses(self):
        os.environ.pop("VERTICALSHELL_DAY_DIR")
        os.environ["DAY_FAKE_NOW"] = at("06:38").isoformat()
        try:
            self.assertFalse(self.wake(at("06:38"))["ok"])
        finally:
            os.environ["VERTICALSHELL_DAY_DIR"] = self.dir
            os.environ.pop("DAY_FAKE_NOW")

    def test_press_on_a_log_started_tomorrow_counts_today(self):
        day_wake.save_log(self.dir, day_wake.new_log(DAY + timedelta(days=1)))
        r = self.wake(at("06:38"))
        self.assertEqual((r["wake"]["outcome"], r["wake"]["total"]), ("ontime", 1))

    def test_cli_wake_prints_one_json_line(self):
        os.environ["DAY_FAKE_NOW"] = at("06:38").isoformat()
        try:
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf), mock.patch.object(day_core, "load_config", return_value=CFG):
                code = day_core.main(["wake"])
        finally:
            os.environ.pop("DAY_FAKE_NOW")
        out = json.loads(buf.getvalue())
        self.assertEqual(code, 0)
        self.assertEqual(out["wake"]["outcome"], "ontime")
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(day_core.main(["wake", "x"]), 1)


class WakePollTests(ActionTestCase):
    """cmd_state: starts wake.json, shows the dawn, records rest days, counts the 10:00 miss."""
    dawn_off = False

    def setUp(self):
        super().setUp()
        self._fetch = mock.patch.object(day_core, "fetch_inputs", return_value=([], {}, {}))
        self._fetch.start()

    def tearDown(self):
        self._fetch.stop()
        super().tearDown()

    def poll(self, now):
        return day_core.cmd_state(now, CFG)

    def log(self):
        with open(os.path.join(self.dir, "wake.json")) as f:
            return json.load(f)

    def test_first_poll_before_cutoff_starts_today_and_shows_dawn(self):
        out = self.poll(at("06:31"))
        self.assertEqual(out["snapshot"]["gate"]["mode"], "dawn")
        self.assertTrue(out["snapshot"]["wake"]["screenWake"])
        self.assertEqual(self.log()["start"], DAY.isoformat())

    def test_first_poll_after_cutoff_starts_tomorrow(self):
        out = self.poll(at("12:30"))
        self.assertEqual(self.log()["start"], (DAY + timedelta(days=1)).isoformat())
        self.assertEqual(out["snapshot"]["wake"]["history"], "")

    def test_after_the_press_the_morning_gate_takes_over(self):
        self.poll(at("06:31"))
        day_core.cmd_wake(at("06:40"), CFG)
        snap = self.poll(at("06:41"))["snapshot"]
        self.assertEqual(snap["gate"]["mode"], "morning")
        self.assertEqual(snap["wake"]["today"]["outcome"], "ontime")
        self.assertTrue(day_core.load_state(at("06:41")).engaged)

    def test_no_press_by_ten_is_a_miss_that_resets_the_run(self):
        day_wake.save_log(self.dir, log_of(DAY - timedelta(days=3), "ooo"))
        self.assertEqual(self.poll(at("09:59"))["snapshot"]["wake"]["run"], 3)
        snap = self.poll(at("10:00"))["snapshot"]
        self.assertEqual((snap["wake"]["run"], snap["wake"]["total"], snap["wake"]["history"]), (0, 3, "ooom"))
        self.assertNotEqual(snap["gate"]["mode"], "dawn")

    def test_disable_turns_the_dawn_off_and_records_rest(self):
        day_wake.save_log(self.dir, log_of(DAY - timedelta(days=2), "oo"))
        open(os.path.join(self.dir, "DISABLE"), "w").close()
        snap = self.poll(at("06:35"))["snapshot"]
        self.assertEqual(snap["gate"]["mode"], "none")
        self.assertFalse(snap["wake"]["dawn"])
        self.assertFalse(snap["wake"]["screenWake"])
        self.assertEqual(self.log()["days"][DAY.isoformat()]["outcome"], "rest")
        os.remove(os.path.join(self.dir, "DISABLE"))
        snap = self.poll(at("10:30"))["snapshot"]
        self.assertEqual((snap["wake"]["run"], snap["wake"]["history"]), (2, "oor"))

    def test_rest_day_records_rest_once(self):
        day_core.save_state(day_core.DayState(day=DAY.isoformat(), restday=True))
        self.poll(at("06:35"))
        self.poll(at("06:50"))
        self.assertEqual(self.log()["days"][DAY.isoformat()]["outcome"], "rest")
        self.assertEqual(len([e for e in self.events() if e["kind"] == "wake"]), 1)

    def test_corrupt_log_means_no_dawn_and_is_not_overwritten(self):
        path = os.path.join(self.dir, "wake.json")
        with open(path, "w") as f:
            f.write("[")
        out = self.poll(at("06:35"))
        self.assertEqual(out["snapshot"]["gate"]["mode"], "morning")
        self.assertIn("wake.json", out["warning"])
        with open(path) as f:
            self.assertEqual(f.read(), "[")

    def test_fake_clock_poll_without_sandbox_writes_nothing(self):
        os.environ.pop("VERTICALSHELL_DAY_DIR")
        os.environ["DAY_FAKE_NOW"] = at("06:35").isoformat()
        with mock.patch.object(day_core, "STATE_DIR", self.dir + "/real"):
            try:
                out = self.poll(at("06:35"))
            finally:
                os.environ["VERTICALSHELL_DAY_DIR"] = self.dir
                os.environ.pop("DAY_FAKE_NOW")
        self.assertEqual(out["snapshot"]["gate"]["mode"], "dawn")
        self.assertFalse(os.path.exists(self.dir + "/real/wake.json"))

    def test_wake_log_goes_to_the_lab(self):
        self.poll(at("06:31"))
        self.assertIn("wake.json", day_sync._lab_sources(at("06:31")))
        self.assertIn("wake.json", day_sync.LAB_FILES)
