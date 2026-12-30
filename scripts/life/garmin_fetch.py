#!/usr/bin/env python3
"""Optional helper to fetch recent Garmin sleep/HRV/body battery via the official Personal API.

Requires the `garmin_personal_api` package and API key at ~/.config/garmin/connect-personal-api-key.
Writes ~/.cache/quickshell-life/garmin.json, read by life_stats.py.
"""
import json
import os
import sys
from datetime import date, datetime, timedelta, timezone

try:
    from garmin_personal_api import GarminPersonalApiClient, PersonalApiAuthenticator, resolve_api_key
except ModuleNotFoundError:
    sys.exit("garmin_personal_api is not installed in this Python environment.\n"
             "Install it in a dedicated venv and run: <venv>/bin/python " + os.path.abspath(__file__))

OUT = os.path.join(os.environ.get("XDG_CACHE_HOME", os.path.expanduser("~/.cache")), "quickshell-life", "garmin.json")
DAYS = 14


def local_hm(ms):
    # Garmin "Local" timestamps are local wall-clock time encoded as if UTC
    if not ms:
        return None
    return datetime.fromtimestamp(ms / 1000, tz=timezone.utc).strftime("%H:%M")


def mins(s):
    return round(s / 60) if s else 0


def main():
    end = date.today()
    start = end - timedelta(days=DAYS - 1)
    with PersonalApiAuthenticator() as auth:
        token = auth.obtain_token(resolve_api_key())
    with GarminPersonalApiClient(token.access_token) as c:
        sleep = c.get_daily_sleep_summaries(start.isoformat(), end.isoformat()) or []
        hrv = (c.get_daily_hrv_summaries(start.isoformat(), end.isoformat()) or {}).get("hrvSummaries", [])
        daily = (c.get_daily_summaries(start.isoformat(), end.isoformat()) or {}).get("data", [])

    hrv_by = {h["calendarDate"]: h for h in hrv if h.get("calendarDate")}
    day_by = {d["calendarDate"]: d for d in daily if d.get("calendarDate")}

    nights = []
    for s in sleep:
        dt = s.get("calendarDate")
        if not dt or not s.get("sleepTimeSeconds"):
            continue
        score = (s.get("sleepScores") or {}).get("overall") or {}
        h = hrv_by.get(dt, {})
        d = day_by.get(dt, {})
        bb = d.get("bodyBattery") or {}
        total = mins(s["sleepTimeSeconds"])
        nights.append({
            "date": dt,
            "score": score.get("value"),
            "quality": (score.get("qualifierKey") or "").title(),
            "totalMin": total,
            "duration": f"{total // 60}h {total % 60:02d}m",
            "bed": local_hm(s.get("sleepStartTimestampLocal")),
            "wake": local_hm(s.get("sleepEndTimestampLocal")),
            "deep": mins(s.get("deepSleepSeconds")),
            "rem": mins(s.get("remSleepSeconds")),
            "light": mins(s.get("lightSleepSeconds")),
            "awake": mins(s.get("awakeSleepSeconds")),
            "hrv": h.get("lastNightAvg"),
            "hrvWeekly": h.get("weeklyAvg"),
            "hrvStatus": (h.get("status") or "").title(),
            "rhr": (d.get("heartRate") or {}).get("restingValue"),
            "bbCharged": bb.get("chargedValue"),
            "bbLatest": bb.get("latestValue"),
            "bbMax": bb.get("maxValue"),
            "spo2": s.get("averageSpO2Value"),
            "stress": s.get("avgSleepStress"),
        })
    nights.sort(key=lambda n: n["date"])

    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    tmp = OUT + ".tmp"
    with open(tmp, "w") as f:
        json.dump({"fetchedAt": datetime.now().astimezone().isoformat(timespec="seconds"), "nights": nights}, f)
    os.replace(tmp, OUT)
    print(f"ok: {len(nights)} nights, latest {nights[-1]['date'] if nights else 'none'}")


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        print(f"garmin fetch failed: {e}", file=sys.stderr)
        sys.exit(1)
