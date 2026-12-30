try:
    import _env  # noqa: F401
except ImportError:
    from . import _env  # noqa: F401
import contextlib
import copy
import io
import json
import os
import tempfile
import threading
import unittest
from datetime import datetime, timedelta
from unittest import mock

import day_core
from day_core import TZ

DAY = datetime(2026, 11, 15, tzinfo=TZ).date()
TEST_PRAYER_HABITS = {"Fajr": "h_1", "Dhuhr": "h_2", "Asr": "h_3", "Maghrib": "h_4", "Isha": "h_5"}
CFG = {
    "prayer_habits": dict(TEST_PRAYER_HABITS),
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


def prayer_at(name):
    return next(p for p in day_core.prayers_for_day(DAY) if p["name"] == name)


def after_adhan(name, minutes):
    return prayer_at(name)["at"] + timedelta(minutes=minutes)


def read_lines(path):
    try:
        with open(path) as f:
            return [json.loads(line) for line in f.read().splitlines()]
    except FileNotFoundError:
        return []


class ActionTestCase(unittest.TestCase):
    """Fresh VERTICALSHELL_DAY_DIR and a throwaway config path per test. No network, no real state."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.dir = self._tmp.name
        self._env = {k: os.environ.get(k) for k in ("VERTICALSHELL_DAY_DIR", "DAY_FAKE_NOW")}
        os.environ["VERTICALSHELL_DAY_DIR"] = self.dir
        os.environ.pop("DAY_FAKE_NOW", None)
        self._cfg = mock.patch.object(day_core, "CONFIG_PATH", os.path.join(self.dir, "cfg", "config.json"))
        self._cfg.start()
        os.makedirs(os.path.join(self.dir, "cfg"), exist_ok=True)
        with open(os.path.join(self.dir, "cfg", "config.json"), "w") as f:
            json.dump(CFG, f)
        self._ph = mock.patch.dict(day_core.HABIT_BY_PRAYER, TEST_PRAYER_HABITS)
        self._ph.start()
        if self.dawn_off:
            # These gate tests predate the dawn: a wake log that only starts in 2100 keeps the dawn out of the way.
            with open(os.path.join(self.dir, "wake.json"), "w") as f:
                json.dump({"version": 1, "start": "2100-01-01", "days": {}}, f)

    dawn_off = True

    def tearDown(self):
        self._ph.stop()
        self._cfg.stop()
        for k, v in self._env.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
        self._tmp.cleanup()

    def outbox(self):
        return read_lines(os.path.join(self.dir, "outbox", "habits.jsonl"))

    def events(self):
        return read_lines(os.path.join(self.dir, "events.jsonl"))

    def stored(self):
        with open(os.path.join(self.dir, "state.json")) as f:
            return json.load(f)

    def do(self, name, *args, now):
        return day_core.apply_action(name, args, now, cfg=CFG)

    def fresh(self, now, **kw):
        s = day_core.DayState(day=day_core.day_key(now).isoformat(), **kw)
        day_core.save_state(s)
        return s


class BypassTests(ActionTestCase):
    def test_bypass_requires_reason(self):
        now = after_adhan("Fajr", 30)
        r = self.do("bypass", "morning", "", now=now)
        self.assertFalse(r["ok"])
        self.assertIn("reason", r["error"])
        self.assertEqual(self.events(), [])
        self.assertFalse(os.path.exists(os.path.join(self.dir, "state.json")))

    def test_bypass_whitespace_only_rejected(self):
        now = after_adhan("Fajr", 30)
        for reason in ("   ", "\n\t "):
            self.assertFalse(self.do("bypass", "winddown", reason, now=now)["ok"])
        self.assertEqual(self.events(), [])

    def test_bypass_reason_with_quotes_and_newline_is_stored_intact(self):
        now = after_adhan("Fajr", 30)
        reason = 'told him "later"\nand it\'s urgent'
        self.assertTrue(self.do("bypass", "morning", reason, now=now)["ok"])
        for path in (os.path.join(self.dir, "events.jsonl"), os.path.join(self.dir, "outbox", "events.jsonl")):
            ev = read_lines(path)
            self.assertEqual(len(ev), 1)
            self.assertEqual(ev[0]["kind"], "bypass")
            self.assertEqual(ev[0]["scope"], "morning")
            self.assertEqual(ev[0]["reason"], reason)

    def test_bypass_morning_is_a_five_minute_window(self):
        now = after_adhan("Fajr", 30)
        self.assertTrue(self.do("bypass", "morning", "check a file", now=now)["ok"])
        until = datetime.fromisoformat(self.stored()["bypass"]["morning"])
        self.assertEqual(until - now, timedelta(minutes=day_core.MORNING_BYPASS_MIN))
        self.assertEqual(len(self.stored()["morning_bypasses"]), 1)

    def test_morning_bypass_is_capped_at_two_per_day(self):
        now = after_adhan("Fajr", 30)
        self.assertTrue(self.do("bypass", "morning", "one", now=now)["ok"])
        self.assertTrue(self.do("bypass", "morning", "two", now=now + timedelta(minutes=10))["ok"])
        third = self.do("bypass", "morning", "three", now=now + timedelta(minutes=20))
        self.assertFalse(third["ok"])
        self.assertIn("no morning bypasses left", third["error"])
        self.assertEqual(len(self.stored()["morning_bypasses"]), 2)

    def test_bypass_winddown_30_minutes(self):
        now = datetime(2026, 11, 15, 21, 5, tzinfo=TZ)
        self.assertTrue(self.do("bypass", "winddown", "call", now=now)["ok"])
        until = datetime.fromisoformat(self.stored()["bypass"]["winddown"])
        self.assertEqual(until, now + timedelta(minutes=day_core.WINDDOWN_BYPASS_MIN))

    def test_bypass_bad_scope_rejected(self):
        now = after_adhan("Fajr", 30)
        for scope in ("everything", "prayer:", "prayer:Zuhr", "prayer:Fajr"):
            r = self.do("bypass", scope, "x", now=now)
            self.assertFalse(r["ok"], scope)

    def test_bypass_prayer_skips_ladder(self):
        now = after_adhan("Asr", 20)
        self.assertTrue(self.do("bypass", "prayer:asr", "in a meeting", now=now)["ok"])
        self.assertTrue(self.stored()["prayer"]["Asr"]["bypassed"])
        snap = day_core.compute(now, day_core.load_state(now), [], {}, CFG)
        asr = next(p for p in snap["prayers"] if p["name"] == "Asr")
        self.assertEqual(asr["status"], "bypassed")
        self.assertFalse(asr["snoozeOffered"])
        # even at takeover time the bypassed ladder does not gate
        late = prayer_at("Asr")["window_end"] - timedelta(minutes=5)
        snap = day_core.compute(late, day_core.load_state(late), [], {}, CFG)
        self.assertNotEqual(snap["gate"]["mode"], "prayer")

    def test_bypass_prayer_before_adhan_rejected(self):
        now = prayer_at("Asr")["at"] - timedelta(minutes=5)
        self.assertFalse(self.do("bypass", "prayer:Asr", "x", now=now)["ok"])


class SnoozeTests(ActionTestCase):
    def test_snooze_before_ten_minute_lead_rejected(self):
        now = after_adhan("Asr", day_core.SNOOZE_LEAD_MIN - 1)
        r = self.do("snooze", "Asr", "email", now=now)
        self.assertFalse(r["ok"])
        self.assertEqual(self.events(), [])

    def test_snooze_at_lead_sets_until_and_logs_what(self):
        now = after_adhan("Asr", day_core.SNOOZE_LEAD_MIN + 1)
        self.assertTrue(self.do("snooze", "Asr", "  finishing a commit ", now=now)["ok"])
        ps = self.stored()["prayer"]["Asr"]
        self.assertEqual(ps["snoozes"], 1)
        self.assertEqual(datetime.fromisoformat(ps["snooze_until"]), now + timedelta(minutes=day_core.SNOOZE_MIN))
        ev = self.events()
        self.assertEqual(ev[0]["kind"], "snooze")
        self.assertEqual(ev[0]["prayer"], "Asr")
        self.assertEqual(ev[0]["what"], "finishing a commit")

    def test_snooze_requires_what_this_is(self):
        now = after_adhan("Asr", 12)
        for what in ("", "   "):
            self.assertFalse(self.do("snooze", "Asr", what, now=now)["ok"])
        self.assertEqual(self.events(), [])

    def test_third_snooze_rejected(self):
        t1 = after_adhan("Asr", 11)
        t2 = t1 + timedelta(minutes=day_core.SNOOZE_MIN + 1)
        t3 = t2 + timedelta(minutes=day_core.SNOOZE_MIN + 1)
        self.assertTrue(self.do("snooze", "Asr", "a", now=t1)["ok"])
        self.assertTrue(self.do("snooze", "Asr", "b", now=t2)["ok"])
        r = self.do("snooze", "Asr", "c", now=t3)
        self.assertFalse(r["ok"])
        self.assertEqual(self.stored()["prayer"]["Asr"]["snoozes"], day_core.MAX_SNOOZES)

    def test_snooze_rejected_during_takeover(self):
        now = prayer_at("Asr")["window_end"] - timedelta(minutes=day_core.TAKEOVER_BEFORE_END_MIN - 1)
        r = self.do("snooze", "Asr", "x", now=now)
        self.assertFalse(r["ok"])
        self.assertIn("takeover", r["error"])

    def test_snooze_rejected_while_praying(self):
        now = after_adhan("Asr", 12)
        self.assertTrue(self.do("praying", "Asr", now=now)["ok"])
        r = self.do("snooze", "Asr", "x", now=now + timedelta(minutes=1))
        self.assertFalse(r["ok"])

    def test_snooze_rejected_while_already_snoozed(self):
        now = after_adhan("Asr", 12)
        self.assertTrue(self.do("snooze", "Asr", "x", now=now)["ok"])
        self.assertFalse(self.do("snooze", "Asr", "y", now=now + timedelta(minutes=2))["ok"])

    def test_snooze_fajr_and_unknown_prayer_rejected(self):
        now = after_adhan("Fajr", 20)
        self.assertFalse(self.do("snooze", "Fajr", "x", now=now)["ok"])
        self.assertFalse(self.do("snooze", "Zuhr", "x", now=now)["ok"])


class TickTests(ActionTestCase):
    def test_tick_is_idempotent(self):
        now = after_adhan("Fajr", 40)
        self.assertTrue(self.do("tick", "brush", now=now)["ok"])
        first = self.stored()["ticks"]["brush"]
        r = self.do("tick", "brush", now=now + timedelta(minutes=5))
        self.assertTrue(r["ok"])
        self.assertEqual(self.stored()["ticks"]["brush"], first)
        self.assertEqual(len(self.events()), 1)

    def test_tick_habit_item_enqueues_done(self):
        now = after_adhan("Fajr", 40)
        self.assertTrue(self.do("tick", "read", now=now)["ok"])  # h_6
        ob = self.outbox()
        self.assertEqual(len(ob), 1)
        self.assertEqual(ob[0]["habit"], "h_6")
        self.assertEqual(ob[0]["status"], "done")
        self.assertEqual(ob[0]["date"], "2026-11-15")
        self.assertRegex(ob[0]["id"], r"^[0-9a-f]{32}$")
        self.do("tick", "read", now=now)
        self.assertEqual(len(self.outbox()), 1)

    def test_tick_local_item_enqueues_nothing(self):
        now = after_adhan("Fajr", 40)
        self.assertTrue(self.do("tick", "brush", now=now)["ok"])
        self.assertEqual(self.outbox(), [])

    def test_tick_fajr_uses_prayer_path(self):
        now = after_adhan("Fajr", 20)
        self.assertTrue(self.do("tick", "fajr", now=now)["ok"])
        st = self.stored()
        self.assertEqual(st["prayer"]["Fajr"]["marked"], "prayed")
        self.assertNotIn("fajr", st["ticks"])
        ob = self.outbox()
        self.assertEqual([(o["habit"], o["status"]) for o in ob], [("h_1", "prayed")])
        self.do("tick", "fajr", now=now)
        self.assertEqual(len(self.outbox()), 1)

    def test_tick_todo_row_is_refused_no_local_tick(self):
        now = after_adhan("Fajr", 90)
        self.assertFalse(self.do("tick", "todo:42", now=now)["ok"])
        self.assertEqual(self.outbox(), [])

    def test_tick_unknown_item_rejected(self):
        self.assertFalse(self.do("tick", "nonsense", now=after_adhan("Fajr", 40))["ok"])
        self.assertFalse(self.do("tick", "todos", now=after_adhan("Fajr", 40))["ok"])

    def test_untick_local_item_works(self):
        now = after_adhan("Fajr", 40)
        self.do("tick", "brush", now=now)
        self.assertTrue(self.do("untick", "brush", now=now)["ok"])
        self.assertNotIn("brush", self.stored()["ticks"])
        self.assertEqual([e["kind"] for e in self.events()], ["tick", "untick"])

    def test_untick_habit_backed_item_unsupported(self):
        now = after_adhan("Fajr", 40)
        self.do("tick", "read", now=now)
        for item in ("read", "fajr"):
            r = self.do("untick", item, now=now)
            self.assertFalse(r["ok"], item)
            self.assertIn("not supported", r["error"])
        self.assertIn("read", self.stored()["ticks"])


class PrayerActionTests(ActionTestCase):
    def test_prayed_enqueues_habit_write(self):
        now = after_adhan("Asr", 20)
        self.assertTrue(self.do("prayed", "Asr", now=now)["ok"])
        ob = self.outbox()
        self.assertEqual(len(ob), 1)
        self.assertEqual({k: ob[0][k] for k in ("habit", "status", "date")}, {"habit": "h_3", "status": "prayed", "date": "2026-11-15"})
        self.assertEqual(self.stored()["prayer"]["Asr"]["marked"], "prayed")
        self.assertEqual(self.events()[0]["kind"], "prayed")

    def test_prayed_habit_ids_by_name(self):
        for i, name in enumerate(("Fajr", "Dhuhr", "Asr", "Maghrib", "Isha"), start=1):
            self.assertEqual(day_core.HABIT_BY_PRAYER[name], f"h_{i}")

    def test_prayed_is_idempotent(self):
        now = after_adhan("Asr", 20)
        self.do("prayed", "Asr", now=now)
        self.do("prayed", "Asr", now=now + timedelta(minutes=3))
        self.assertEqual(len(self.outbox()), 1)
        self.assertEqual(len(self.events()), 1)

    def test_prayed_status_variants_and_validation(self):
        now = after_adhan("Asr", 20)
        self.assertFalse(self.do("prayed", "Asr", "skipped", now=now)["ok"])
        self.assertTrue(self.do("prayed", "Dhuhr", "masjid", now=now)["ok"])
        self.assertEqual(self.outbox()[0]["status"], "masjid")

    def test_prayed_before_adhan_rejected(self):
        now = prayer_at("Asr")["at"] - timedelta(minutes=1)
        self.assertFalse(self.do("prayed", "Asr", now=now)["ok"])
        self.assertEqual(self.outbox(), [])

    def test_qada_allowed_after_window_end(self):
        now = prayer_at("Asr")["window_end"] + timedelta(minutes=20)
        self.assertTrue(self.do("prayed", "Asr", "qada", now=now)["ok"])
        self.assertEqual(self.outbox()[0]["status"], "qada")

    def test_prayed_clears_takeover(self):
        now = prayer_at("Asr")["window_end"] - timedelta(minutes=10)
        st = day_core.load_state(now)
        snap = day_core.compute(now, st, [], {}, CFG)
        self.assertEqual(snap["gate"]["mode"], "prayer")
        self.do("prayed", "Asr", now=now)
        st = day_core.load_state(now)
        self.assertNotEqual(day_core.compute(now, st, [], {}, CFG)["gate"]["mode"], "prayer")

    def test_praying_sets_timer(self):
        now = after_adhan("Asr", 12)
        self.assertTrue(self.do("praying", "Asr", now=now)["ok"])
        ps = self.stored()["prayer"]["Asr"]
        self.assertEqual(datetime.fromisoformat(ps["praying_until"]), now + timedelta(minutes=day_core.PRAYING_MIN))
        self.assertEqual(self.events()[0]["kind"], "praying")

    def test_praying_rejections(self):
        now = after_adhan("Asr", 12)
        self.assertFalse(self.do("praying", "Fajr", now=after_adhan("Fajr", 5))["ok"])  # Fajr
        self.assertFalse(self.do("praying", "Isha", now=now)["ok"])  # not yet due
        self.assertTrue(self.do("praying", "Asr", now=now)["ok"])
        self.assertFalse(self.do("praying", "Asr", now=now + timedelta(minutes=1))["ok"])  # already running
        self.do("prayed", "Dhuhr", now=now)
        self.assertFalse(self.do("praying", "Dhuhr", now=now)["ok"])  # marked

    def test_praying_restarts_after_invalid_timer(self):
        now = prayer_at("Asr")["window_end"] - timedelta(minutes=10)
        self.fresh(now, prayer={"Asr": {"praying_until": (now + timedelta(hours=3)).isoformat()}})
        self.assertTrue(self.do("praying", "Asr", now=now)["ok"])
        until = datetime.fromisoformat(self.stored()["prayer"]["Asr"]["praying_until"])
        self.assertEqual(until, now + timedelta(minutes=day_core.PRAYING_MIN))

    def test_praying_allowed_at_takeover(self):
        now = prayer_at("Asr")["window_end"] - timedelta(minutes=10)
        self.assertTrue(self.do("praying", "Asr", now=now)["ok"])

    def test_praying_allowed_while_snoozed_and_cancels_the_snooze(self):
        # F2 (intent changed: it used to be rejected): [praying] ends a snooze early
        now = after_adhan("Asr", 12)
        self.do("snooze", "Asr", "x", now=now)
        later = now + timedelta(minutes=1)
        self.assertEqual(day_core.compute(later, day_core.load_state(later), [], {}, CFG)["prayers"][2]["status"], "snoozed")
        self.assertTrue(self.do("praying", "Asr", now=later)["ok"])
        ps = self.stored()["prayer"]["Asr"]
        self.assertIsNone(ps["snooze_until"])
        self.assertEqual(ps["snoozes"], 1)  # the used snooze stays used
        self.assertEqual(datetime.fromisoformat(ps["praying_until"]), later + timedelta(minutes=day_core.PRAYING_MIN))
        snap = day_core.compute(later, day_core.load_state(later), [], {}, CFG)
        asr = next(p for p in snap["prayers"] if p["name"] == "Asr")
        self.assertEqual((asr["status"], asr["snoozeUntil"]), ("praying", None))
        self.assertEqual(snap["gate"]["mode"], "prayer")

    def test_prayed_allowed_while_snoozed_and_at_takeover(self):
        now = after_adhan("Asr", 12)
        self.do("snooze", "Asr", "x", now=now)
        r = self.do("prayed", "Asr", "prayed", now=now + timedelta(minutes=1))
        self.assertTrue(r["ok"])
        self.assertEqual(self.stored()["prayer"]["Asr"]["marked"], "prayed")
        self.assertEqual([(o["habit"], o["status"]) for o in self.outbox()], [("h_3", "prayed")])
        late = prayer_at("Maghrib")["window_end"] - timedelta(minutes=10)
        self.assertTrue(self.do("prayed", "Maghrib", "prayed", now=late)["ok"])
        snap = day_core.compute(late, day_core.load_state(late), [], {}, CFG)
        self.assertNotEqual(snap["gate"]["mode"], "prayer")


class FajrTickQadaTests(ActionTestCase):
    """F6: Fajr's window ends at sunrise; a tick after it is a qada, before it a prayed."""

    def fajr_status(self, now):
        self.assertTrue(self.do("tick", "fajr", now=now)["ok"])
        ps = self.stored()["prayer"]["Fajr"]
        self.assertEqual([(o["habit"], o["status"]) for o in self.outbox()], [("h_1", ps["marked"])])
        self.assertEqual(self.events()[0]["status"], ps["marked"])
        return ps["marked"]

    def test_tick_before_sunrise_is_prayed(self):
        end = prayer_at("Fajr")["window_end"]
        self.assertEqual(self.fajr_status(end - timedelta(minutes=1)), "prayed")

    def test_tick_at_the_sunrise_minute_is_qada(self):
        end = prayer_at("Fajr")["window_end"]
        self.assertEqual(self.fajr_status(end), "qada")

    def test_tick_well_after_sunrise_is_qada(self):
        end = prayer_at("Fajr")["window_end"]
        self.assertEqual(self.fajr_status(end + timedelta(hours=3)), "qada")

    def test_tick_via_config_habit_id_follows_the_same_rule(self):
        # the item is recognised by habit h_1 as well as by id
        cfg = {
            "prayer_habits": dict(TEST_PRAYER_HABITS),
            "phases": [{"id": "morning", "items": [{"id": "pray", "label": "Pray", "habit": "h_1", "source": "habit"}]}],
        }
        end = prayer_at("Fajr")["window_end"]
        r = day_core.apply_action("tick", ("pray",), end + timedelta(minutes=5), cfg=cfg)
        self.assertTrue(r["ok"])
        self.assertEqual(self.stored()["prayer"]["Fajr"]["marked"], "qada")

    def test_explicit_prayed_command_is_unchanged(self):
        end = prayer_at("Fajr")["window_end"]
        self.assertTrue(self.do("prayed", "Fajr", "prayed", now=end + timedelta(hours=1))["ok"])
        self.assertEqual(self.stored()["prayer"]["Fajr"]["marked"], "prayed")


class MorningGateIdleTests(ActionTestCase):
    """F1: the morning gate keys off an idle-seen recorded at or after fajr."""

    def state(self, now):
        with mock.patch.object(day_core, "fetch_inputs", return_value=([], {}, {})):
            return day_core.cmd_state(now, CFG)["snapshot"]

    def test_night_idle_then_return_with_idle_seen_engages_after_fajr(self):
        night = datetime(2026, 11, 14, 22, 5, tzinfo=TZ)
        self.assertTrue(self.do("idle-seen", now=night)["ok"])
        back = datetime(2026, 11, 15, 5, 30, tzinfo=TZ)
        self.assertLess(prayer_at("Fajr")["at"], back)
        self.assertTrue(self.do("activity", now=back)["ok"])
        snap = self.state(back + timedelta(seconds=30))  # fajr has passed and the list is open: engages now
        self.assertEqual(snap["gate"]["mode"], "morning")
        self.assertTrue(self.stored()["engaged"])

    def test_idle_before_fajr_does_not_block_the_fajr_gate(self):
        early = datetime(2026, 11, 15, 4, 0, tzinfo=TZ)
        self.assertTrue(self.do("idle-seen", now=early)["ok"])
        self.assertEqual(self.state(after_adhan("Fajr", 1))["gate"]["mode"], "morning")
        self.assertTrue(self.stored()["engaged"])

    def test_idle_at_or_after_fajr_engages(self):
        at = prayer_at("Fajr")["at"]
        self.do("idle-seen", now=at)
        self.assertEqual(self.state(at + timedelta(minutes=1))["gate"]["mode"], "morning")

    def test_later_idle_seen_replaces_an_earlier_pre_fajr_one(self):
        self.do("idle-seen", now=datetime(2026, 11, 15, 4, 0, tzinfo=TZ))
        self.do("idle-seen", now=after_adhan("Fajr", 20))
        self.assertEqual(self.state(after_adhan("Fajr", 21))["gate"]["mode"], "morning")

    def test_legacy_state_file_with_idle_seen_bool_is_ignored(self):
        with open(os.path.join(self.dir, "state.json"), "w") as f:
            json.dump({"day": "2026-11-15", "idle_seen": True, "engaged": False}, f)
        self.assertEqual(self.state(after_adhan("Fajr", 30))["gate"]["mode"], "morning")
        self.assertTrue(self.do("idle-seen", now=after_adhan("Fajr", 31))["ok"])  # and the file is upgraded on save
        self.assertNotIn("idle_seen", self.stored())


class FakeClockGuardTests(ActionTestCase):
    """S6: a fake clock without a temp state dir must never write the real state."""

    def setUp(self):
        super().setUp()
        os.environ["DAY_FAKE_NOW"] = "2026-11-15T12:00:00"
        os.environ.pop("VERTICALSHELL_DAY_DIR")

    def test_every_mutating_action_refuses(self):
        writes = []
        with mock.patch.object(day_core, "save_state", side_effect=lambda s: writes.append("save")), \
                mock.patch.object(day_core, "enqueue_habit", side_effect=lambda *a: writes.append("enqueue")), \
                mock.patch.object(day_core, "append_event", side_effect=lambda *a, **k: writes.append("event")):
            for name in day_core.ACTIONS:
                r = day_core.apply_action(name, ("brush",), after_adhan("Fajr", 40), cfg=CFG)
                self.assertFalse(r["ok"], name)
                self.assertIn("VERTICALSHELL_DAY_DIR", r["error"], name)
        self.assertEqual(writes, [])

    def test_cli_refuses_every_mutating_command_but_not_state(self):
        for argv in (["tick", "brush"], ["idle-seen"], ["activity"], ["gate-restart"], ["restday", "off"]):
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf), mock.patch.object(day_core, "save_state") as save:
                code = day_core.main(argv)
            out = json.loads(buf.getvalue())
            self.assertEqual(code, 1, argv)
            self.assertFalse(out["ok"], argv)
            self.assertIn("VERTICALSHELL_DAY_DIR", out["error"], argv)
            self.assertEqual(save.call_count, 0, argv)
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf), mock.patch.object(day_core, "fetch_inputs", return_value=([], {}, {})), \
                mock.patch.object(day_core, "save_state") as save:
            code = day_core.main(["state"])
        self.assertEqual(code, 0)
        self.assertTrue(json.loads(buf.getvalue())["ok"])
        self.assertEqual(save.call_count, 0)

    def test_fake_clock_with_a_state_dir_still_works(self):
        os.environ["VERTICALSHELL_DAY_DIR"] = self.dir
        r = day_core.apply_action("tick", ("brush",), after_adhan("Fajr", 40), cfg=CFG)
        self.assertTrue(r["ok"], r)


class EngineCapTests(unittest.TestCase):
    def test_praying_remaining_time_never_exceeds_cap(self):
        # clock set back: the timer is invalid, ignored, never an auto-mark and never holds the gate
        now = after_adhan("Asr", 20)
        st = day_core.DayState(
            day="2026-11-15",
            prayer={"Asr": {"praying_until": (now + timedelta(hours=3)).isoformat()}},
        )
        snap = day_core.compute(now, st, [], {}, CFG)
        asr = next(p for p in snap["prayers"] if p["name"] == "Asr")
        self.assertNotIn(asr["status"], ("done", "praying"))
        self.assertEqual(asr["status"], "due")
        self.assertFalse(asr["autoMark"])
        self.assertNotEqual(snap["gate"]["mode"], "prayer")

    def test_invalid_praying_timer_falls_back_to_takeover_and_can_restart(self):
        now = prayer_at("Asr")["window_end"] - timedelta(minutes=10)
        st = day_core.DayState(
            day="2026-11-15",
            prayer={"Asr": {"praying_until": (now + timedelta(hours=3)).isoformat()}},
        )
        snap = day_core.compute(now, st, [], {}, CFG)
        asr = next(p for p in snap["prayers"] if p["name"] == "Asr")
        self.assertEqual(asr["status"], "takeover")
        self.assertFalse(asr["autoMark"])
        self.assertEqual(snap["gate"]["mode"], "prayer")

    def test_normal_expiry_still_auto_marks(self):
        now = after_adhan("Asr", 20)
        st = day_core.DayState(
            day="2026-11-15",
            prayer={"Asr": {"praying_until": (now - timedelta(minutes=1)).isoformat()}},
        )
        asr = next(p for p in day_core.compute(now, st, [], {}, CFG)["prayers"] if p["name"] == "Asr")
        self.assertEqual(asr["status"], "done")
        self.assertTrue(asr["autoMark"])

    def test_praying_exact_cap_still_running(self):
        now = after_adhan("Asr", 20)
        st = day_core.DayState(
            day="2026-11-15",
            prayer={"Asr": {"praying_until": (now + timedelta(minutes=day_core.PRAYING_MIN)).isoformat()}},
        )
        snap = day_core.compute(now, st, [], {}, CFG)
        self.assertEqual(next(p for p in snap["prayers"] if p["name"] == "Asr")["status"], "praying")


class MiscActionTests(ActionTestCase):
    def test_restday_on_off_logged(self):
        now = after_adhan("Fajr", 40)
        self.assertFalse(self.do("restday", "on", "  ", now=now)["ok"])
        self.assertFalse(self.do("restday", "maybe", "x", now=now)["ok"])
        self.assertTrue(self.do("restday", "on", "sick", now=now)["ok"])
        self.assertTrue(self.stored()["restday"])
        self.assertTrue(self.do("restday", "off", "", now=now)["ok"])
        self.assertFalse(self.stored()["restday"])
        ev = self.events()
        self.assertEqual([(e["kind"], e["on"]) for e in ev], [("restday", True), ("restday", False)])
        self.assertEqual(ev[0]["reason"], "sick")

    def test_restday_repeat_is_noop(self):
        now = after_adhan("Fajr", 40)
        self.do("restday", "on", "sick", now=now)
        self.do("restday", "on", "sick again", now=now)
        self.assertEqual(len(self.events()), 1)

    def test_activity_recorded_once(self):
        t1 = after_adhan("Fajr", 40)
        self.assertTrue(self.do("activity", now=t1)["ok"])
        self.do("activity", now=t1 + timedelta(minutes=9))
        self.assertEqual(datetime.fromisoformat(self.stored()["first_activity"]), t1)
        self.assertEqual([e["kind"] for e in self.events()], ["first_activity"])

    def test_activity_before_wake_floor_ignored(self):
        floor = prayer_at("Fajr")["at"] - timedelta(minutes=day_core.WAKE_FLOOR_BEFORE_FAJR_MIN)
        r = self.do("activity", now=floor - timedelta(minutes=30))  # still after the 03:00 rollover
        self.assertTrue(r["ok"])
        self.assertFalse(r["changed"])
        self.assertEqual(self.events(), [])
        self.assertFalse(os.path.exists(os.path.join(self.dir, "state.json")))

    def test_activity_ignored_then_recorded_after_floor(self):
        fajr = prayer_at("Fajr")["at"]
        early = fajr - timedelta(hours=2)  # 03:20, after the rollover
        later = fajr - timedelta(minutes=30)
        self.assertFalse(self.do("activity", now=early)["changed"])
        r = self.do("activity", now=later)
        self.assertTrue(r["changed"])
        self.assertEqual(datetime.fromisoformat(self.stored()["first_activity"]), later)
        self.assertEqual([e["kind"] for e in self.events()], ["first_activity"])

    def test_activity_at_floor_recorded(self):
        floor = prayer_at("Fajr")["at"] - timedelta(minutes=day_core.WAKE_FLOOR_BEFORE_FAJR_MIN)
        self.assertTrue(self.do("activity", now=floor)["changed"])
        self.assertEqual(datetime.fromisoformat(self.stored()["first_activity"]), floor)

    def test_activity_rollover_continuation_ignored(self):
        # a night session: previous day's state on disk, first idle-end right after the 03:00 rollover
        self.fresh(datetime(2026, 11, 14, 22, 0, tzinfo=TZ))
        rollover = datetime(2026, 11, 15, 3, 0, 9, tzinfo=TZ)
        self.assertEqual(day_core.day_key(rollover), DAY)
        r = self.do("activity", now=rollover)
        self.assertTrue(r["ok"])
        self.assertFalse(r["changed"])
        self.assertEqual(self.events(), [])
        self.assertIsNone(self.stored().get("first_activity"))

    def test_activity_floor_clamps_to_rollover_when_fajr_is_early(self):
        # summer: fajr about 03:59, so fajr minus 90 min is before the rollover. 03:00:09 is a real morning then.
        day = datetime(2026, 6, 21, tzinfo=TZ).date()
        now = datetime(2026, 6, 21, 3, 0, 9, tzinfo=TZ)
        self.assertLess(day_core.prayers_for_day(day)[0]["at"] - timedelta(minutes=day_core.WAKE_FLOOR_BEFORE_FAJR_MIN),
                        datetime(2026, 6, 21, 3, 0, tzinfo=TZ))
        self.assertTrue(self.do("activity", now=now)["changed"])
        self.assertEqual(datetime.fromisoformat(self.stored()["first_activity"]), now)

    def test_gate_restart_appends_event(self):
        self.assertTrue(self.do("gate-restart", now=after_adhan("Fajr", 40))["ok"])
        self.assertEqual([e["kind"] for e in self.events()], ["gate_restart"])

    def test_idle_seen_persisted_as_timestamp_latest_wins(self):
        now = after_adhan("Fajr", 40)
        self.assertTrue(self.do("idle-seen", now=now)["ok"])
        self.assertEqual(self.stored()["idle_seen_at"], now.isoformat())
        self.assertNotIn("idle_seen", self.stored())
        self.assertEqual(day_core.load_state(now).idle_seen_at, now.isoformat())
        later = now + timedelta(minutes=20)
        self.assertTrue(self.do("idle-seen", now=later)["ok"])
        self.assertEqual(self.stored()["idle_seen_at"], later.isoformat())
        self.assertEqual(self.events(), [])  # idle-seen logs no event

    def test_unknown_action_and_bad_arity_rejected(self):
        now = after_adhan("Fajr", 40)
        self.assertFalse(self.do("explode", now=now)["ok"])
        self.assertFalse(self.do("tick", now=now)["ok"])
        self.assertFalse(self.do("tick", "a", "b", now=now)["ok"])

    def test_event_timestamps_use_given_clock(self):
        now = after_adhan("Fajr", 40)
        self.do("tick", "brush", now=now)
        self.assertEqual(datetime.fromisoformat(self.events()[0]["t"]), now)
        self.assertEqual(datetime.fromisoformat(read_lines(os.path.join(self.dir, "outbox", "events.jsonl"))[0]["t"]), now)

    def outbox_events(self):
        return read_lines(os.path.join(self.dir, "outbox", "events.jsonl"))

    def test_outbox_lines_are_not_flagged_on_the_real_clock(self):
        now = after_adhan("Asr", 20)
        self.assertTrue(self.do("prayed", "Asr", now=now)["ok"])
        self.assertTrue(self.outbox() and self.outbox_events())
        for rec in self.outbox() + self.outbox_events():
            self.assertNotIn("fake", rec)

    def test_fake_now_flags_every_outbox_line_but_not_the_local_event_log(self):
        os.environ["DAY_FAKE_NOW"] = after_adhan("Asr", 20).isoformat()
        self.assertTrue(self.do("prayed", "Asr", now=after_adhan("Asr", 20))["ok"])
        self.assertEqual(self.outbox()[0]["habit"], "h_3")
        self.assertTrue(all(rec.get("fake") is True for rec in self.outbox()))
        self.assertTrue(self.outbox_events())
        self.assertTrue(all(rec.get("fake") is True for rec in self.outbox_events()))
        self.assertTrue(self.events())
        self.assertTrue(all("fake" not in rec for rec in self.events()))  # events.jsonl stays a clean local log

    def test_enqueue_habit_and_append_event_flag_fake_directly(self):
        day_core.enqueue_habit(DAY, "h_7", "done")
        day_core.append_event("probe", x=1)
        self.assertNotIn("fake", self.outbox()[-1])
        self.assertNotIn("fake", self.outbox_events()[-1])
        os.environ["DAY_FAKE_NOW"] = "2026-11-15T10:00:00"
        day_core.enqueue_habit(DAY, "h_7", "done")
        day_core.append_event("probe", x=2)
        self.assertIs(self.outbox()[-1]["fake"], True)
        self.assertIs(self.outbox_events()[-1]["fake"], True)
        self.assertEqual(self.outbox_events()[-1]["x"], 2)
        self.assertEqual(len(self.outbox()), 2)

    def test_event_oserror_becomes_warning_not_crash(self):
        now = after_adhan("Fajr", 40)
        with mock.patch.object(day_core, "append_event", side_effect=OSError("disk full")):
            r = self.do("tick", "brush", now=now)
        self.assertTrue(r["ok"])
        self.assertIn("warning", r)
        self.assertIn("brush", self.stored()["ticks"])

    def test_outbox_failure_rejects_without_marking(self):
        now = after_adhan("Asr", 20)
        with mock.patch.object(day_core, "enqueue_habit", side_effect=OSError("ro fs")):
            r = self.do("prayed", "Asr", now=now)
        self.assertFalse(r["ok"])
        self.assertFalse(os.path.exists(os.path.join(self.dir, "state.json")))

    def test_clock_set_back_does_not_overwrite_newer_state(self):
        newer = day_core.DayState(day="2026-11-16", ticks={"brush": "2026-11-16T06:00:00+04:00"}, engaged=True)
        day_core.save_state(newer)
        with open(os.path.join(self.dir, "state.json")) as f:
            before = f.read()
        now = after_adhan("Fajr", 40)  # 2026-11-15, a day behind
        r = self.do("tick", "shower", now=now)
        self.assertFalse(r["ok"])
        self.assertIn("clock", r["error"])
        with mock.patch.object(day_core, "fetch_inputs", return_value=([], {}, {})):
            out = day_core.cmd_state(now, CFG)
        self.assertTrue(out["ok"])
        self.assertIn("warning", out)
        self.assertEqual(out["snapshot"]["day"], "2026-11-15")
        with open(os.path.join(self.dir, "state.json")) as f:
            self.assertEqual(f.read(), before)
        self.assertEqual(self.events(), [])


class WrongTypedStateFileTests(ActionTestCase):
    def test_state_and_tick_survive_wrong_typed_file_and_save_replaces_it(self):
        now = after_adhan("Fajr", 40)
        path = os.path.join(self.dir, "state.json")
        with open(path, "w") as f:
            json.dump({"day": "2026-11-15", "bypass": [], "ticks": [], "restday": "yes", "prayer": []}, f)
        with mock.patch.object(day_core, "fetch_inputs", return_value=([], {}, {})):
            out = day_core.cmd_state(now, CFG)
        self.assertTrue(out["ok"], out)
        self.assertEqual(out["snapshot"]["day"], "2026-11-15")
        r = self.do("tick", "brush", now=now)
        self.assertTrue(r["ok"], r)
        st = self.stored()  # tick saved over the bad file
        self.assertEqual(st["ticks"], {"brush": now.isoformat()})
        self.assertEqual(st["bypass"], {})
        self.assertIs(st["restday"], False)
        self.assertEqual(day_core.load_state(now).ticks, {"brush": now.isoformat()})

    def test_cli_main_ok_on_wrong_typed_file(self):
        os.environ["DAY_FAKE_NOW"] = after_adhan("Fajr", 40).isoformat()
        with open(os.path.join(self.dir, "state.json"), "w") as f:
            json.dump({"day": "2026-11-15", "bypass": [], "ticks": []}, f)
        for argv in (["state"], ["tick", "brush"]):
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf), mock.patch.object(day_core, "fetch_inputs", return_value=([], {}, {})):
                code = day_core.main(argv)
            self.assertEqual(code, 0, buf.getvalue())
            self.assertTrue(json.loads(buf.getvalue())["ok"])


class StateCommandTests(ActionTestCase):
    def state(self, now, todos=None, habits=None, errors=None):
        with mock.patch.object(day_core, "fetch_inputs", return_value=(todos or [], habits or {}, errors or {})):
            return day_core.cmd_state(now, CFG)

    def test_state_returns_snapshot_and_errors_key(self):
        out = self.state(after_adhan("Fajr", 40), errors={"todos": "timed out"})
        self.assertTrue(out["ok"])
        snap = out["snapshot"]
        self.assertEqual(snap["errors"], {"todos": "timed out"})
        self.assertEqual(snap["phase"], "morning")
        self.assertIn("prayers", snap)
        json.dumps(out)

    def test_state_is_read_only_when_nothing_to_persist(self):
        self.state(after_adhan("Fajr", -10))  # before fajr: the gate has nothing to engage or mark
        self.assertFalse(os.path.exists(os.path.join(self.dir, "state.json")))

    def test_state_persists_engaged_once(self):
        now = after_adhan("Fajr", 30)
        self.fresh(now, idle_seen_at=after_adhan("Fajr", 20).isoformat())
        out = self.state(now)
        self.assertEqual(out["snapshot"]["gate"]["mode"], "morning")
        self.assertTrue(self.stored()["engaged"])
        out2 = self.state(now + timedelta(minutes=1))
        self.assertFalse(out2["snapshot"]["engagedNow"])
        self.assertEqual(out2["snapshot"]["gate"]["mode"], "morning")

    def test_state_automark_marks_enqueues_logs_idempotently(self):
        now = after_adhan("Dhuhr", 20)
        self.fresh(now, prayer={"Dhuhr": {"praying_until": (now - timedelta(minutes=1)).isoformat()}})
        out = self.state(now)
        dh = next(p for p in out["snapshot"]["prayers"] if p["name"] == "Dhuhr")
        self.assertEqual(dh["status"], "done")
        self.assertEqual(self.stored()["prayer"]["Dhuhr"]["marked"], "prayed")
        ob = self.outbox()
        self.assertEqual([(o["habit"], o["status"], o["date"]) for o in ob], [("h_2", "prayed", "2026-11-15")])
        ev = self.events()
        self.assertEqual([e["kind"] for e in ev], ["praying"])
        self.assertEqual(ev[0]["prayer"], "Dhuhr")
        # second call does nothing new
        self.state(now + timedelta(seconds=30))
        self.assertEqual(len(self.outbox()), 1)
        self.assertEqual(len(self.events()), 1)

    def test_state_automark_outbox_failure_leaves_prayer_unmarked(self):
        now = after_adhan("Dhuhr", 20)
        self.fresh(now, prayer={"Dhuhr": {"praying_until": (now - timedelta(minutes=1)).isoformat()}})
        with mock.patch.object(day_core, "enqueue_habit", side_effect=OSError("ro")):
            out = self.state(now)
        self.assertTrue(out["ok"])
        self.assertIn("warning", out)
        self.assertFalse(self.stored()["prayer"]["Dhuhr"].get("marked"))

    def test_disable_file_forces_gate_none(self):
        now = after_adhan("Asr", 5)
        self.fresh(now)
        late = prayer_at("Asr")["window_end"] - timedelta(minutes=5)
        self.assertEqual(self.state(late)["snapshot"]["gate"]["mode"], "prayer")
        with open(os.path.join(self.dir, "DISABLE"), "w") as f:
            f.write("")
        out = self.state(late)
        self.assertEqual(out["snapshot"]["gate"]["mode"], "none")
        self.assertEqual(out["snapshot"]["gate"]["reason"], "disabled")
        # winddown and morning engagement are also off
        wd = datetime(2026, 11, 15, 22, 0, tzinfo=TZ)
        self.assertEqual(self.state(wd)["snapshot"]["gate"]["mode"], "none")
        morning = after_adhan("Fajr", 30)
        self.fresh(morning, idle_seen_at=after_adhan("Fajr", 20).isoformat())
        self.assertEqual(self.state(morning)["snapshot"]["gate"]["reason"], "disabled")
        self.assertFalse(self.stored()["engaged"])

    def test_stale_clock_state_has_gate_none_with_reason(self):
        # F5: stored day newer than the clock: no gate may come up while every action is refused
        newer = day_core.DayState(day="2026-11-16")
        day_core.save_state(newer)
        for now in (after_adhan("Asr", 5), prayer_at("Asr")["window_end"] - timedelta(minutes=5),
                    datetime(2026, 11, 15, 21, 30, tzinfo=TZ), after_adhan("Fajr", 30)):
            out = self.state(now)
            self.assertTrue(out["ok"])
            self.assertEqual(out["snapshot"]["gate"], {"mode": "none", "reason": "stale_clock", "bypassUntil": None}, now)
            self.assertIn("warning", out)
            self.assertIn("prayers", out["snapshot"])
            self.assertEqual(out["snapshot"]["day"], "2026-11-15")

    def test_fake_clock_without_state_dir_state_is_read_only(self):
        # S6: state may run under DAY_FAKE_NOW without VERTICALSHELL_DAY_DIR but must not save, enqueue or log
        os.environ["DAY_FAKE_NOW"] = "2026-11-15T12:00:00"
        os.environ.pop("VERTICALSHELL_DAY_DIR")
        calls = []
        with mock.patch.object(day_core, "save_state", side_effect=lambda s: calls.append(s)), \
                mock.patch.object(day_core, "enqueue_habit", side_effect=lambda *a: calls.append(a)), \
                mock.patch.object(day_core, "append_event", side_effect=lambda *a, **k: calls.append(a)):
            # an autoMark and an engagement are both pending; neither may be persisted
            now = after_adhan("Dhuhr", 20)
            st = day_core.DayState(day="2026-11-15", idle_seen_at=after_adhan("Fajr", 20).isoformat(),
                                   prayer={"Dhuhr": {"praying_until": (now - timedelta(minutes=1)).isoformat()}})
            with mock.patch.object(day_core, "_load_for", return_value=(st, None)), \
                    mock.patch.object(day_core, "fetch_inputs", return_value=([], {}, {})):
                out = day_core.cmd_state(now, CFG)
        self.assertTrue(out["ok"])
        self.assertEqual(calls, [])
        self.assertIn("warning", out)


class StatePersistLockTests(ActionTestCase):
    """Lost updates: a `state` poll loads, fetches (slow), then saves. Writers must serialise on the state
    lock and the poll must persist onto a FRESH copy. Threads and events only, no sleeps."""

    WAIT = 5

    def poll_with_blocked_fetch(self, now, between):
        """Run cmd_state in a thread whose fetch blocks; run `between()` on this thread while it is blocked;
        then let the fetch finish and return cmd_state's result."""
        fetching, release = threading.Event(), threading.Event()
        box = {}

        def fetch(day, now=None):
            fetching.set()
            if not release.wait(self.WAIT):
                raise AssertionError("fetch was never released")
            return [], {}, {}

        def target():
            try:
                box["out"] = day_core.cmd_state(now, CFG)
            except BaseException as e:  # surfaced in the main thread
                box["exc"] = e

        with mock.patch.object(day_core, "fetch_inputs", side_effect=fetch):
            t = threading.Thread(target=target)
            t.start()
            self.assertTrue(fetching.wait(self.WAIT))
            try:
                between()
            finally:
                release.set()
                t.join(self.WAIT)
        self.assertFalse(t.is_alive())
        if "exc" in box:
            raise box["exc"]
        return box["out"]

    def engaging(self, now):
        """A state in which the poll has something to persist (the morning gate engages)."""
        self.fresh(now, idle_seen_at=after_adhan("Fajr", 5).isoformat())

    def test_state_poll_does_not_overwrite_concurrent_activity(self):
        now = after_adhan("Fajr", 30)
        self.engaging(now)
        out = self.poll_with_blocked_fetch(now, lambda: self.assertTrue(self.do("activity", now=now)["ok"]))
        self.assertTrue(out["ok"])
        st = self.stored()
        self.assertEqual(st["first_activity"], now.isoformat())
        self.assertTrue(st["engaged"])  # the poll still persisted its own change
        self.assertEqual(out["snapshot"]["wake"]["firstActivity"], now.isoformat())

    def test_state_poll_does_not_lose_bypass_made_during_fetch(self):
        now = after_adhan("Fajr", 30)
        self.engaging(now)
        self.poll_with_blocked_fetch(now, lambda: self.assertTrue(self.do("bypass", "morning", "x", now=now)["ok"]))
        self.assertIn("morning", self.stored()["bypass"])
        self.assertEqual(len(self.stored()["morning_bypasses"]), 1)

    def test_action_and_poll_serialise_on_lock(self):
        # while one writer is inside its save, the lock is held and a second writer cannot reach its save
        import fcntl

        inside, proceed, second_in = threading.Event(), threading.Event(), threading.Event()
        order, lock = [], threading.Lock()
        real_save = day_core.save_state
        now = after_adhan("Fajr", 40)

        def slow_save(s):
            who = "first" if not inside.is_set() else "second"
            with lock:
                order.append(f"{who}-enter")
            if who == "first":
                inside.set()
                if not proceed.wait(self.WAIT):
                    raise AssertionError("never released")
            else:
                second_in.set()
            real_save(s)
            with lock:
                order.append(f"{who}-exit")

        errors = []

        def run(item):
            try:
                self.assertTrue(self.do("tick", item, now=now)["ok"])
            except BaseException as e:
                errors.append(e)

        with mock.patch.object(day_core, "save_state", side_effect=slow_save):
            t1 = threading.Thread(target=run, args=("brush",))
            t1.start()
            self.assertTrue(inside.wait(self.WAIT))
            # the lock file is held by the first writer
            probe = os.open(os.path.join(self.dir, ".state.lock"), os.O_RDWR)
            try:
                with self.assertRaises(BlockingIOError):
                    fcntl.flock(probe, fcntl.LOCK_EX | fcntl.LOCK_NB)
            finally:
                os.close(probe)
            t2 = threading.Thread(target=run, args=("shower",))
            t2.start()
            self.assertFalse(second_in.wait(0.3))  # blocked on the lock, not interleaving
            proceed.set()
            t1.join(self.WAIT)
            t2.join(self.WAIT)
        self.assertEqual(errors, [])
        self.assertEqual(order, ["first-enter", "first-exit", "second-enter", "second-exit"])
        self.assertEqual(set(self.stored()["ticks"]), {"brush", "shower"})  # no lost update

    def test_poll_persist_skips_when_state_is_stale(self):
        now = after_adhan("Fajr", 30)
        self.engaging(now)

        def clock_set_back_leaves_a_newer_file():
            day_core.save_state(day_core.DayState(day="2026-11-16", ticks={"brush": "x"}))

        out = self.poll_with_blocked_fetch(now, clock_set_back_leaves_a_newer_file)
        self.assertTrue(out["ok"])
        st = self.stored()
        self.assertEqual((st["day"], st["ticks"], st["engaged"]), ("2026-11-16", {"brush": "x"}, False))
        self.assertEqual(self.events(), [])

    def test_autoMark_not_duplicated_when_fresh_state_already_marked(self):
        now = after_adhan("Dhuhr", 20)
        self.fresh(now, prayer={"Dhuhr": {"praying_until": (now - timedelta(minutes=1)).isoformat()}})
        out = self.poll_with_blocked_fetch(now, lambda: self.assertTrue(self.do("prayed", "Dhuhr", "qada", now=now)["ok"]))
        self.assertTrue(out["ok"])
        self.assertEqual([(o["habit"], o["status"]) for o in self.outbox()], [("h_2", "qada")])  # one line only
        self.assertEqual(self.stored()["prayer"]["Dhuhr"]["marked"], "qada")  # the action's mark is not overwritten
        self.assertEqual([e["kind"] for e in self.events()], ["prayed"])  # no extra autoMark event

    def test_poll_without_competition_still_persists_engaged_and_automark(self):
        now = after_adhan("Dhuhr", 20)
        self.fresh(now, idle_seen_at=after_adhan("Fajr", 5).isoformat(),
                   prayer={"Dhuhr": {"praying_until": (now - timedelta(minutes=1)).isoformat()}})
        out = self.poll_with_blocked_fetch(now, lambda: None)
        st = self.stored()
        self.assertEqual(st["prayer"]["Dhuhr"]["marked"], "prayed")
        self.assertEqual([(o["habit"], o["status"]) for o in self.outbox()], [("h_2", "prayed")])
        self.assertEqual(next(p for p in out["snapshot"]["prayers"] if p["name"] == "Dhuhr")["status"], "done")


class FetchTests(ActionTestCase):
    def test_fetch_failures_set_errors_and_leave_inputs_empty(self):
        with mock.patch.object(day_core.life_stats, "get", side_effect=OSError("unreachable")):
            todos, habits, errors = day_core.fetch_inputs(DAY)
        self.assertEqual(todos, [])
        self.assertEqual(habits, {})
        self.assertEqual(set(errors), {"todos", "tracker"})

    def test_fetch_maps_todos_and_tracker_habits(self):
        def fake(url, timeout=6):
            self.assertEqual(timeout, 6)
            if url.endswith(":9393/todos/all"):
                return {"todos": [
                    {"id": 7, "title": "\U0001F4C5 November 8: Daily Challenge - do pushups", "done": False},
                    {"id": 8, "title": "Plain task", "done": False, "due_date": "0001-01-01T00:00:00Z"},
                    {"id": 9, "title": "Finished", "done": True},
                ]}
            return {"months": {"2026-11": {"entries": {"15": {"h_1": "prayed", "h_6": "done"}}}}}
        with mock.patch.object(day_core.life_stats, "get", side_effect=fake):
            todos, habits, errors = day_core.fetch_inputs(DAY)
        self.assertEqual(errors, {})
        self.assertEqual([t["id"] for t in todos], [7, 8])
        self.assertEqual(todos[0]["title"], "do pushups")
        self.assertEqual(todos[0]["tag"], "Daily")
        self.assertEqual(todos[0]["ids"], [7])
        self.assertEqual(todos[1]["title"], "Plain task")
        self.assertEqual(habits, {"h_1": "prayed", "h_6": "done"})

    def test_fetch_one_failure_keeps_the_other(self):
        def fake(url, timeout=6):
            if url.endswith(":9393/todos/all"):
                raise OSError("down")
            return {"months": {"2026-11": {"entries": {"05": {"h_1": "done"}}}}}
        with mock.patch.object(day_core.life_stats, "get", side_effect=fake):
            todos, habits, errors = day_core.fetch_inputs(datetime(2026, 11, 5, tzinfo=TZ).date())
        self.assertEqual(todos, [])
        self.assertEqual(habits, {"h_1": "done"})
        self.assertEqual(set(errors), {"todos"})

    def test_fetch_junk_responses_are_errors(self):
        with mock.patch.object(day_core.life_stats, "get", return_value=["not", "a", "dict"]):
            todos, habits, errors = day_core.fetch_inputs(DAY)
        self.assertEqual((todos, habits), ([], {}))
        self.assertEqual(set(errors), {"todos", "tracker"})

    def test_habits_today_counts_kept_over_listed_habits(self):
        month = {"habits": [{"id": "h_1"}, {"id": "h_8"}, {"id": "h_9"}, {"id": "h_10"}],
                 "entries": {"15": {"h_1": "prayed", "h_8": "done", "h_9": "exempt"}}}
        def fake(url, timeout=6):
            if url.endswith(":9393/todos/all"):
                return {"todos": []}
            return {"months": {"2026-11": month}}
        with mock.patch.object(day_core.life_stats, "get", side_effect=fake):
            todos, habits, errors = day_core.fetch_inputs(DAY)
        self.assertEqual(errors, {})
        # h_9 exempt is left out, h_10 has no mark so it is a miss: kept 2 of 3
        self.assertEqual(day_core._habits_today(habits), {"kept": 2, "total": 3})
        self.assertEqual(habits, {"h_1": "prayed", "h_8": "done", "h_9": "exempt"})

    def test_habits_today_unknown_without_habit_list(self):
        self.assertEqual(day_core._habits_today({"h_1": "done"}), {"kept": 0, "total": 0})
        self.assertEqual(day_core._habits_today(day_core.TrackerDay({"h_1": "done"}, None)), {"kept": 0, "total": 0})

    def test_habit_list_survives_the_cache_fallback(self):
        now = datetime(2026, 11, 15, 12, 0, tzinfo=TZ)
        entry = {"saved": now.isoformat(), "day": DAY.isoformat(), "value": {"h_8": "done"}, "ids": ["h_1", "h_8"]}
        with mock.patch.object(day_core, "_cache_read", return_value={"tracker": entry}), \
                mock.patch.object(day_core, "_cache_usable", return_value=True), \
                mock.patch.object(day_core.life_stats, "get", side_effect=OSError("down")), \
                mock.patch.object(day_core, "_cache_store"):
            _, habits, errors = day_core.fetch_inputs(DAY, now)
        self.assertEqual(set(errors), {"todos", "tracker"})
        self.assertEqual(day_core._habits_today(habits), {"kept": 1, "total": 2})


class FetchCacheTests(ActionTestCase):
    NOW = datetime(2026, 11, 15, 17, 0, tzinfo=TZ)

    @staticmethod
    def good(url, timeout=6):
        if url.endswith(":9393/todos/all"):
            return {"todos": [{"id": 7, "title": "Tax", "done": False}]}
        return {"months": {"2026-11": {"entries": {"15": {"h_6": "done"}}}}}

    @staticmethod
    def down(url, timeout=6):
        raise OSError("timed out")

    def prime(self):
        with mock.patch.object(day_core.life_stats, "get", side_effect=self.good):
            return day_core.fetch_inputs(DAY, self.NOW)

    def test_failed_fetch_reuses_last_good_values_and_still_reports_the_error(self):
        first = self.prime()
        with mock.patch.object(day_core.life_stats, "get", side_effect=self.down):
            todos, habits, errors = day_core.fetch_inputs(DAY, self.NOW + timedelta(minutes=5))
        self.assertEqual(todos, first[0])
        self.assertEqual([t["id"] for t in todos], [7])
        self.assertEqual(habits, {"h_6": "done"})
        self.assertEqual(set(errors), {"todos", "tracker"})

    def test_todo_failure_keeps_the_phase_on_work_instead_of_free(self):
        # the reported bug: todos fail -> no todo rows -> only done habits remain -> "Free"
        cfg = copy.deepcopy(day_core.load_config())
        cfg["phases"] = [
            {"id": "morning", "name": "Morning", "items": []},
            {"id": "work", "name": "Work", "items": [
                {"id": "todos", "label": "Todos", "habit": None, "source": "todo"},
                {"id": "goal_work", "label": "Goal work", "habit": None, "source": "habit"},
            ]},
        ]
        state = day_core.DayState(day="2026-11-15", ticks={"goal_work": "x"})
        self.prime()
        with mock.patch.object(day_core.life_stats, "get", side_effect=self.down):
            kept = day_core.fetch_inputs(DAY, self.NOW)[0]
        self.assertEqual(day_core.compute(self.NOW, state, kept, {}, cfg)["phase"], "work")
        self.assertEqual(day_core.compute(self.NOW, state, [], {}, cfg)["phase"], "free")  # what used to happen

    def test_cache_expires_after_three_hours(self):
        self.prime()
        with mock.patch.object(day_core.life_stats, "get", side_effect=self.down):
            todos, habits, errors = day_core.fetch_inputs(DAY, self.NOW + timedelta(hours=3, minutes=1))
        self.assertEqual((todos, habits), ([], {}))

    def test_tracker_cache_is_for_the_same_day_only(self):
        late = datetime(2026, 11, 15, 23, 30, tzinfo=TZ)
        with mock.patch.object(day_core.life_stats, "get", side_effect=self.good):
            day_core.fetch_inputs(DAY, late)
        tomorrow = datetime(2026, 11, 16, 1, 0, tzinfo=TZ)
        with mock.patch.object(day_core.life_stats, "get", side_effect=self.down):
            todos, habits, errors = day_core.fetch_inputs(tomorrow.date(), tomorrow)
        self.assertEqual(habits, {})
        self.assertEqual([t["id"] for t in todos], [7])  # todos are not day-bound

    def test_clock_set_back_ignores_the_cache(self):
        self.prime()
        with mock.patch.object(day_core.life_stats, "get", side_effect=self.down):
            todos, habits, errors = day_core.fetch_inputs(DAY, self.NOW - timedelta(minutes=1))
        self.assertEqual((todos, habits), ([], {}))

    def test_one_failure_does_not_overwrite_the_other_cached_input(self):
        self.prime()
        def todos_down(url, timeout=6):
            if url.endswith(":9393/todos/all"):
                raise OSError("slow")
            return {"months": {"2026-11": {"entries": {"15": {"h_6": "done", "h_11": "done"}}}}}
        with mock.patch.object(day_core.life_stats, "get", side_effect=todos_down):
            day_core.fetch_inputs(DAY, self.NOW + timedelta(minutes=1))
        with mock.patch.object(day_core.life_stats, "get", side_effect=self.down):
            todos, habits, _ = day_core.fetch_inputs(DAY, self.NOW + timedelta(minutes=2))
        self.assertEqual([t["id"] for t in todos], [7])
        self.assertEqual(habits, {"h_6": "done", "h_11": "done"})

    def test_corrupt_cache_file_is_ignored(self):
        with open(os.path.join(self.dir, day_core.INPUTS_CACHE), "w") as f:
            f.write("{not json")
        with mock.patch.object(day_core.life_stats, "get", side_effect=self.down):
            todos, habits, errors = day_core.fetch_inputs(DAY, self.NOW)
        self.assertEqual((todos, habits), ([], {}))

    def test_fake_clock_never_touches_the_cache(self):
        os.environ["DAY_FAKE_NOW"] = self.NOW.isoformat()
        with mock.patch.object(day_core.life_stats, "get", side_effect=self.good):
            day_core.fetch_inputs(DAY, self.NOW)
        self.assertFalse(os.path.exists(os.path.join(self.dir, day_core.INPUTS_CACHE)))


class CliTests(ActionTestCase):
    def run_cli(self, *argv):
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            code = day_core.main(list(argv))
        return code, buf.getvalue()

    def test_cli_prints_single_json_line(self):
        os.environ["DAY_FAKE_NOW"] = after_adhan("Fajr", 40).isoformat()
        with mock.patch.object(day_core, "fetch_inputs", return_value=([], {}, {})):
            for argv in (("state",), ("tick", "brush"), ("bypass", "morning", ""), ("nope",), ()):
                code, out = self.run_cli(*argv)
                self.assertTrue(out.endswith("\n"), argv)
                self.assertEqual(out.count("\n"), 1, argv)
                parsed = json.loads(out)
                self.assertIn("ok", parsed)
                self.assertEqual(code, 0 if parsed["ok"] else 1, argv)
                if not parsed["ok"]:
                    self.assertIn("error", parsed)

    def test_cli_honours_day_fake_now_for_actions(self):
        fake = after_adhan("Asr", 20)
        os.environ["DAY_FAKE_NOW"] = fake.isoformat()
        code, out = self.run_cli("prayed", "Asr")
        self.assertEqual(code, 0, out)
        self.assertEqual(datetime.fromisoformat(self.events()[0]["t"]), fake)
        self.assertEqual(self.outbox()[0]["date"], "2026-11-15")

    def test_cli_naive_fake_now_is_local_tz(self):
        os.environ["DAY_FAKE_NOW"] = "2026-11-15T21:05:00"
        code, _ = self.run_cli("bypass", "winddown", "x")
        self.assertEqual(code, 0)
        until = datetime.fromisoformat(self.stored()["bypass"]["winddown"])
        self.assertEqual(until, datetime(2026, 11, 15, 21, 35, tzinfo=TZ))

    def test_cli_bad_fake_now_is_json_error(self):
        os.environ["DAY_FAKE_NOW"] = "not a time"
        code, out = self.run_cli("state")
        self.assertEqual(code, 1)
        self.assertFalse(json.loads(out)["ok"])

    def test_cli_unexpected_exception_is_json_not_traceback(self):
        os.environ["DAY_FAKE_NOW"] = after_adhan("Fajr", 40).isoformat()
        with mock.patch.object(day_core, "compute", side_effect=RuntimeError("boom")), \
                mock.patch.object(day_core, "fetch_inputs", return_value=([], {}, {})):
            code, out = self.run_cli("state")
        self.assertEqual(code, 1)
        parsed = json.loads(out)
        self.assertFalse(parsed["ok"])
        self.assertIn("boom", parsed["error"])
        self.assertNotIn("Traceback", out)

    def test_cli_state_snapshot_round_trip(self):
        os.environ["DAY_FAKE_NOW"] = after_adhan("Fajr", 40).isoformat()
        with mock.patch.object(day_core, "fetch_inputs", return_value=([{"id": 1, "ids": [1], "title": "t", "tag": "", "due": ""}], {}, {})):
            code, out = self.run_cli("state")
        self.assertEqual(code, 0)
        self.assertEqual(json.loads(out)["snapshot"]["day"], "2026-11-15")


class GateMissingSelfCheckTests(ActionTestCase):
    """The morning gate should engage at fajr. If it is off anyway, the poll says so, once a day."""

    def poll(self, now):
        with mock.patch.object(day_core, "fetch_inputs", return_value=([], {}, {})):
            return day_core.cmd_state(now, CFG)

    def test_gate_off_after_fajr_is_flagged_and_logged_once(self):
        now = after_adhan("Fajr", 5)
        real_gate = day_core._gate
        def forced_off(now_, phase, state, prayers, fajr_at):
            return {"mode": "none", "reason": "", "bypassUntil": None}, False
        with mock.patch.object(day_core, "_gate", side_effect=forced_off):
            first = self.poll(now)
            second = self.poll(now + timedelta(seconds=15))
        self.assertTrue(first["snapshot"]["gateMissing"])
        self.assertIn("morning gate should be on but is off", first["warning"])
        self.assertIn("morning gate should be on but is off", second["warning"])
        kinds = [e["kind"] for e in self.events()]
        self.assertEqual(kinds.count("gate_missing"), 1)
        self.assertIs(day_core._gate, real_gate)

    def test_real_engine_after_fajr_is_not_flagged(self):
        out = self.poll(after_adhan("Fajr", 5))
        self.assertFalse(out["snapshot"]["gateMissing"])
        self.assertEqual(out["snapshot"]["gate"]["mode"], "morning")
        self.assertNotIn("gate_missing", [e["kind"] for e in self.events()])

    def test_disabled_gate_is_a_deliberate_off_not_flagged(self):
        os.makedirs(self.dir, exist_ok=True)
        open(os.path.join(self.dir, "DISABLE"), "w").close()
        with mock.patch.object(day_core, "_gate", return_value=({"mode": "none", "reason": "", "bypassUntil": None}, False)):
            out = self.poll(after_adhan("Fajr", 5))
        self.assertFalse(out["snapshot"]["gateMissing"])
        self.assertNotIn("gate_missing", [e["kind"] for e in self.events()])


class TodoDoneTests(ActionTestCase):
    NOW = datetime(2026, 11, 15, 12, 0, tzinfo=TZ)

    def vikunja(self, ok=True, error=None):
        out = {"ok": ok} if ok else {"ok": False, "error": error or "boom"}
        done = mock.Mock(stdout=json.dumps(out) + "\n", returncode=0 if ok else 1)
        return mock.patch.object(day_core.subprocess, "run", return_value=done)

    def snap(self, now, todos, st=None):
        st = st or day_core.load_state(now)
        morning = {i["id"]: now.isoformat() for i in CFG["phases"][0]["items"]}
        st.ticks.update(morning)
        return day_core.compute(now, st, todos, {}, CFG)

    def test_done_row_after_open_rows_and_counts_as_done(self):
        with self.vikunja() as run:
            out = day_core.cmd_todo_done(self.NOW, "7", "pay rent")
        self.assertEqual(out["ok"], True)
        self.assertEqual(run.call_args[0][0][-2:], ["todo", "7"])
        self.assertEqual(self.stored()["todos_done"]["7"]["title"], "pay rent")
        self.assertIn("todo_done", [e["kind"] for e in self.events()])
        snap = self.snap(self.NOW, [{"id": 8, "title": "call bank"}])
        block = snap["todoBlock"]
        self.assertEqual([t["id"] for t in block["items"]], ["todo:8", "todo:7"])
        self.assertEqual([t["done"] for t in block["items"]], [False, True])
        self.assertEqual(block["items"][1]["label"], "pay rent")
        self.assertEqual((block["count"], block["doneCount"]), (1, 1))
        self.assertNotIn("todo", [i["source"] for i in snap["items"]])

    def test_still_open_in_vikunja_is_not_duplicated(self):
        with self.vikunja():
            day_core.cmd_todo_done(self.NOW, "7", "pay rent")
        snap = self.snap(self.NOW, [{"id": 7, "title": "pay rent"}])
        block = snap["todoBlock"]
        self.assertEqual([i["id"] for i in block["items"]], ["todo:7"])
        self.assertFalse(block["items"][0]["done"])

    def test_fetch_keeps_the_personal_list_only(self):
        raw = {"todos": [{"id": 1, "title": "mine", "personal": True},
                         {"id": 2, "title": "other", "personal": False}]}
        with mock.patch.object(day_core.life_stats, "get", return_value=raw):
            self.assertEqual([t["id"] for t in day_core._fetch_todos(self.NOW)], [1])

    def test_failed_vikunja_records_nothing(self):
        with self.vikunja(ok=False, error="timeout"):
            out = day_core.cmd_todo_done(self.NOW, "7", "pay rent")
        self.assertEqual(out, {"ok": False, "error": "timeout"})
        self.assertFalse(os.path.exists(os.path.join(self.dir, "state.json")))
        self.assertEqual(self.events(), [])

    def test_subprocess_crash_records_nothing(self):
        with mock.patch.object(day_core.subprocess, "run", side_effect=OSError("no python")):
            out = day_core.cmd_todo_done(self.NOW, "7", "pay rent")
        self.assertFalse(out["ok"])
        self.assertFalse(os.path.exists(os.path.join(self.dir, "state.json")))

    def test_yesterdays_entry_is_gone(self):
        with self.vikunja():
            day_core.cmd_todo_done(self.NOW, "7", "pay rent")
        tomorrow = self.NOW + timedelta(days=1)
        self.assertEqual(day_core.load_state(tomorrow).todos_done, {})
        snap = self.snap(tomorrow, [])
        self.assertEqual(snap["todoBlock"]["items"], [])

    def test_bad_ids_rejected_without_calling_vikunja(self):
        for bad in ("abc", "7;rm", "-1", "", "1 2", "٣"):
            with self.vikunja() as run:
                out = day_core.cmd_todo_done(self.NOW, bad, "x")
            self.assertFalse(out["ok"], bad)
            run.assert_not_called()

    def test_act_tick_still_refuses_todo_ids(self):
        out = self.do("tick", "todo:7", now=self.NOW)
        self.assertFalse(out["ok"])

    def test_wrong_typed_todos_done_is_a_fresh_state(self):
        with open(os.path.join(self.dir, "state.json"), "w") as f:
            json.dump({"day": "2026-11-15", "todos_done": {"7": "pay rent"}}, f)
        self.assertEqual(day_core.load_state(self.NOW).todos_done, {})

    def test_cli_dispatch_joins_title(self):
        os.environ["DAY_FAKE_NOW"] = self.NOW.isoformat()  # VERTICALSHELL_DAY_DIR is set, so writes stay in the sandbox
        with self.vikunja():
            out = day_core._dispatch(["todo-done", "9", "buy", "milk"])
        self.assertTrue(out["ok"])
        self.assertEqual(self.stored()["todos_done"]["9"]["title"], "buy milk")


class TodoUndoTests(ActionTestCase):
    NOW = datetime(2026, 11, 15, 12, 0, tzinfo=TZ)

    def vikunja(self, ok=True, error=None):
        out = {"ok": ok} if ok else {"ok": False, "error": error or "boom"}
        done = mock.Mock(stdout=json.dumps(out) + "\n", returncode=0 if ok else 1)
        return mock.patch.object(day_core.subprocess, "run", return_value=done)

    def snap(self, now, todos=None, st=None):
        st = st or day_core.load_state(now)
        return day_core.compute(now, st, todos or [], {}, CFG)

    def test_undo_reopens_in_vikunja_and_drops_done_row(self):
        self.fresh(self.NOW, todos_done={"7": {"title": "pay rent", "done_at": self.NOW.isoformat()}})
        with self.vikunja() as run:
            out = day_core.cmd_todo_undo(self.NOW, "7", "pay rent")
        self.assertTrue(out["ok"])
        self.assertEqual(run.call_args[0][0][-2:], ["todo-undo", "7"])
        self.assertEqual(self.stored()["todos_done"], {})
        self.assertIn("todo_undo", [e["kind"] for e in self.events()])
        block = self.snap(self.NOW)["todoBlock"]
        self.assertEqual(block["items"], [])
        self.assertEqual(block["doneCount"], 0)

    def test_failed_vikunja_keeps_done_row(self):
        self.fresh(self.NOW, todos_done={"7": {"title": "pay rent", "done_at": self.NOW.isoformat()}})
        with self.vikunja(ok=False, error="timeout"):
            out = day_core.cmd_todo_undo(self.NOW, "7", "pay rent")
        self.assertEqual(out, {"ok": False, "error": "timeout"})
        self.assertIn("7", self.stored()["todos_done"])
        self.assertEqual(self.events(), [])

    def test_bad_ids_rejected_without_calling_vikunja(self):
        for bad in ("abc", "7;rm", "-1", "", "1 2", "٣"):
            with self.vikunja() as run:
                out = day_core.cmd_todo_undo(self.NOW, bad, "x")
            self.assertFalse(out["ok"], bad)
            run.assert_not_called()

    def test_cli_dispatch_joins_title(self):
        os.environ["DAY_FAKE_NOW"] = self.NOW.isoformat()
        self.fresh(self.NOW, todos_done={"9": {"title": "buy milk", "done_at": self.NOW.isoformat()}})
        with self.vikunja():
            out = day_core._dispatch(["todo-undo", "9", "buy", "milk"])
        self.assertTrue(out["ok"])
        self.assertEqual(self.stored()["todos_done"], {})


if __name__ == "__main__":
    unittest.main()
