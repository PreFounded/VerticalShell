try:
    import _env  # noqa: F401
except ImportError:
    from . import _env  # noqa: F401
import json
import os
import tempfile
import unittest
from datetime import date, datetime, timedelta

import day_core
from day_core import TZ


def local_dt(y, mo, d, h=0, mi=0):
    return datetime(y, mo, d, h, mi, tzinfo=TZ)


class DayKeyTests(unittest.TestCase):
    def test_day_key_rolls_over_at_3am(self):
        self.assertEqual(day_core.day_key(local_dt(2026, 11, 16, 2, 59)), date(2026, 11, 15))
        self.assertEqual(day_core.day_key(local_dt(2026, 11, 16, 3, 0)), date(2026, 11, 16))


class SunriseTests(unittest.TestCase):
    def test_sunrise_is_after_fajr_and_before_dhuhr(self):
        for d in (date(2026, 11, 15), date(2027, 6, 21)):
            ps = {p["name"]: p for p in day_core.prayers_for_day(d)}
            sunrise = day_core.sunrise_for(d)
            self.assertIsNotNone(sunrise.tzinfo)
            self.assertGreater(sunrise, ps["Fajr"]["at"])
            self.assertLess(sunrise, ps["Dhuhr"]["at"])

    def test_sunrise_june_near_0530(self):
        sunrise = day_core.sunrise_for(date(2027, 6, 21))
        self.assertEqual(sunrise.date(), date(2027, 6, 21))
        self.assertGreaterEqual(sunrise, local_dt(2027, 6, 21, 5, 15))
        self.assertLessEqual(sunrise, local_dt(2027, 6, 21, 5, 45))


class PrayerWindowTests(unittest.TestCase):
    def test_window_ends(self):
        d = date(2026, 11, 15)
        ps = {p["name"]: p for p in day_core.prayers_for_day(d)}
        self.assertEqual(ps["Fajr"]["window_end"], day_core.sunrise_for(d))
        self.assertEqual(ps["Asr"]["window_end"], ps["Maghrib"]["at"])
        tomorrow_fajr = day_core.prayers_for_day(d + timedelta(days=1))[0]["at"]
        self.assertEqual(ps["Isha"]["window_end"], tomorrow_fajr)

    def test_each_window_ends_at_next_prayer(self):
        prayers = day_core.prayers_for_day(date(2026, 11, 15))
        self.assertEqual([p["name"] for p in prayers], ["Fajr", "Dhuhr", "Asr", "Maghrib", "Isha"])
        for cur, nxt in zip(prayers[1:4], prayers[2:5]):
            self.assertEqual(cur["window_end"], nxt["at"], cur["name"])


class ConfigTests(unittest.TestCase):
    def test_load_config_creates_default_when_missing(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "sub", "config.json")
            cfg = day_core.load_config(path)
            self.assertEqual(cfg, day_core.DEFAULT_CONFIG)
            self.assertTrue(os.path.exists(path))
            with open(path) as f:
                self.assertEqual(json.load(f), day_core.DEFAULT_CONFIG)

    def test_load_config_corrupt_returns_default(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "config.json")
            with open(path, "w") as f:
                f.write("{not json")
            self.assertEqual(day_core.load_config(path), day_core.DEFAULT_CONFIG)

    def test_default_config_phases_and_habit_ids(self):
        self.assertEqual(day_core.DEFAULT_CONFIG.get("prayer_habits"), {})
        phases = {p["id"]: p for p in day_core.DEFAULT_CONFIG["phases"]}
        self.assertEqual(list(phases), ["morning", "work", "winddown"])
        items = {i["id"]: i for p in phases.values() for i in p["items"]}
        self.assertGreater(len(items), 0)
        for item in items.values():
            self.assertIsNone(item["habit"])
            self.assertIn(item["source"], ("habit", "todo"))


if __name__ == "__main__":
    unittest.main()
