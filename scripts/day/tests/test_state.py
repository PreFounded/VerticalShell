try:
    import _env  # noqa: F401
except ImportError:
    from . import _env  # noqa: F401
import json
import os
import tempfile
import unittest
from datetime import datetime, timedelta
from unittest import mock

import day_core
from day_core import TZ


def local_dt(y, mo, d, h=0, mi=0):
    return datetime(y, mo, d, h, mi, tzinfo=TZ)


class StateTestCase(unittest.TestCase):
    """Points VERTICALSHELL_DAY_DIR at a fresh temp dir for every test."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.dir = self._tmp.name
        self._old_env = os.environ.get("VERTICALSHELL_DAY_DIR")
        os.environ["VERTICALSHELL_DAY_DIR"] = self.dir

    def tearDown(self):
        if self._old_env is None:
            os.environ.pop("VERTICALSHELL_DAY_DIR", None)
        else:
            os.environ["VERTICALSHELL_DAY_DIR"] = self._old_env
        self._tmp.cleanup()


class StateStoreTests(StateTestCase):
    def test_save_load_roundtrip(self):
        s = day_core.DayState(
            day="2026-11-15",
            ticks={"brush": "2026-11-15T07:01:00+04:00"},
            prayer={"Fajr": {"snoozes": 1, "snooze_until": None, "praying_until": "2026-11-15T05:30:00+04:00", "marked": None}},
            bypass={"morning": "day"},
            restday=True,
            first_activity="2026-11-15T06:10:00+04:00",
            idle_seen_at="2026-11-15T05:40:00+04:00",
            engaged=True,
        )
        day_core.save_state(s)
        loaded = day_core.load_state(local_dt(2026, 11, 15, 12))
        self.assertEqual(loaded, s)

    def test_new_day_resets_state(self):
        s = day_core.DayState(day="2026-11-15", ticks={"brush": "x"}, idle_seen_at="2026-11-15T05:40:00+04:00", engaged=True)
        day_core.save_state(s)
        loaded = day_core.load_state(local_dt(2026, 11, 16, 3, 0))
        self.assertEqual(loaded.day, "2026-11-16")
        self.assertEqual(loaded.ticks, {})
        self.assertIsNone(loaded.idle_seen_at)
        self.assertFalse(loaded.engaged)

    def test_corrupt_file_returns_empty_state(self):
        with open(os.path.join(self.dir, "state.json"), "w") as f:
            f.write('{"day":')
        loaded = day_core.load_state(local_dt(2026, 11, 15, 12))
        self.assertEqual(loaded, day_core.DayState(day="2026-11-15"))

    def test_wrong_typed_state_falls_back_to_empty_day(self):
        bad_fields = [
            {"bypass": []},
            {"ticks": []},
            {"prayer": []},
            {"prayer": {"Asr": "x"}},
            {"restday": "yes"},
            {"restday": 1},
            {"idle_seen_at": 5},
            {"idle_seen_at": True},
            {"engaged": None},
            {"first_activity": 5},
            {"ticks": "x", "bypass": [], "prayer": []},
        ]
        for extra in bad_fields:
            with open(os.path.join(self.dir, "state.json"), "w") as f:
                json.dump({"day": "2026-11-15", **extra}, f)
            loaded = day_core.load_state(local_dt(2026, 11, 15, 12))
            self.assertEqual(loaded, day_core.DayState(day="2026-11-15"), extra)

    def test_well_typed_state_with_unknown_key_still_loads(self):
        with open(os.path.join(self.dir, "state.json"), "w") as f:
            json.dump({"day": "2026-11-15", "ticks": {"a": "t"}, "first_activity": None, "future_key": [1]}, f)
        loaded = day_core.load_state(local_dt(2026, 11, 15, 12))
        self.assertEqual(loaded.ticks, {"a": "t"})

    def test_legacy_idle_seen_bool_loads_and_means_nothing(self):
        # state files written before idle_seen_at existed carry `idle_seen`; they must still load
        for legacy in (True, False, "no"):
            with open(os.path.join(self.dir, "state.json"), "w") as f:
                json.dump({"day": "2026-11-15", "ticks": {"a": "t"}, "idle_seen": legacy, "engaged": False}, f)
            loaded = day_core.load_state(local_dt(2026, 11, 15, 12))
            self.assertEqual(loaded.ticks, {"a": "t"}, legacy)
            self.assertIsNone(loaded.idle_seen_at, legacy)
        # the legacy flag means nothing: after fajr the morning gate engages from the open list alone
        fajr = day_core.prayers_for_day(day_core.day_key(local_dt(2026, 11, 15, 12)))[0]["at"]
        snap = day_core.compute(fajr + timedelta(minutes=30), loaded, [], {}, day_core.DEFAULT_CONFIG)
        self.assertEqual(snap["gate"]["mode"], "morning")
        self.assertTrue(snap["engagedNow"])

    def test_missing_file_returns_empty_state(self):
        loaded = day_core.load_state(local_dt(2026, 11, 15, 12))
        self.assertEqual(loaded, day_core.DayState(day="2026-11-15"))

    def test_atomic_write_leaves_no_tmp_on_success(self):
        day_core.save_state(day_core.DayState(day="2026-11-15"))
        self.assertEqual(sorted(os.listdir(self.dir)), ["state.json"])

    def test_event_line_is_valid_json_with_newline_in_reason(self):
        reason = 'a "b"\nc'
        day_core.append_event("bypass", reason=reason)
        for path in (
            os.path.join(self.dir, "events.jsonl"),
            os.path.join(self.dir, "outbox", "events.jsonl"),
        ):
            with open(path) as f:
                lines = f.read().split("\n")
            self.assertEqual(lines[-1], "", path)
            self.assertEqual(len(lines), 2, path)
            event = json.loads(lines[0])
            self.assertEqual(event["kind"], "bypass")
            self.assertEqual(event["reason"], reason)
            self.assertIn("t", event)


class ConfigHardeningTests(unittest.TestCase):
    def test_load_config_wrong_shape_returns_default(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "config.json")
            for bad in ("[]", '"text"', '{"phases": []}', '{"phases": "nope"}', '{"other": 1}'):
                with open(path, "w") as f:
                    f.write(bad)
                self.assertEqual(day_core.load_config(path), day_core.DEFAULT_CONFIG, bad)

    def test_load_config_unwritable_dir_returns_default(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "sub", "config.json")
            with mock.patch("day_core.os.makedirs", side_effect=PermissionError("read-only")):
                self.assertEqual(day_core.load_config(path), day_core.DEFAULT_CONFIG)


if __name__ == "__main__":
    unittest.main()
