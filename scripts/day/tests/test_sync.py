try:
    import _env  # noqa: F401
except ImportError:
    from . import _env  # noqa: F401
import contextlib
import io
import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
import urllib.error
from datetime import datetime, timedelta
from unittest import mock

os.environ.setdefault("VERTICALSHELL_DAY_NO_SYNC", "1")  # also when run via `discover -s tests`

import day_core  # noqa: E402
import day_sync  # noqa: E402


def slurp(path):
    with open(path) as f:
        return f.read()


def entry(n, habit="h_7", status="done", date="2026-11-15"):
    return {"id": f"id{n}", "date": date, "habit": habit, "status": status}


class FakePost:
    """Stands in for post_entries. `fail_on` is the 1-based call number that fails."""

    def __init__(self, fail_on=None, response=None, raises=None):
        self.calls = []
        self.fail_on = fail_on
        self.response = response
        self.raises = raises

    def __call__(self, url, payload):
        self.calls.append((url, payload))
        if self.raises:
            raise self.raises
        if self.fail_on == len(self.calls):
            return {"ok": False, "error": "boom"}
        return self.response if self.response is not None else {"ok": True}


class FakeRun:
    def __init__(self, raises=None):
        self.calls = []
        self.raises = raises

    def __call__(self, *args):
        self.calls.append(args)
        if self.raises:
            raise self.raises


class SyncTestCase(unittest.TestCase):
    ENV_KEYS = ("VERTICALSHELL_DAY_DIR", "DAY_FAKE_NOW", "VERTICALSHELL_DAY_NO_SYNC", "VERTICALSHELL_DAY_LAB_DIR", "LIFE_HOST")

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.dir = self._tmp.name
        self._env = {k: os.environ.get(k) for k in self.ENV_KEYS}
        os.environ["VERTICALSHELL_DAY_DIR"] = self.dir
        for k in ("DAY_FAKE_NOW", "VERTICALSHELL_DAY_LAB_DIR", "LIFE_HOST"):
            os.environ.pop(k, None)
        self._cfg = mock.patch.object(day_core, "CONFIG_PATH", os.path.join(self.dir, "cfg", "config.json"))
        self._cfg.start()
        self.ob = os.path.join(self.dir, "outbox")
        os.makedirs(self.ob)

    def tearDown(self):
        self._cfg.stop()
        for k, v in self._env.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
        self._tmp.cleanup()

    def write_outbox(self, entries, name="habits.jsonl"):
        with open(os.path.join(self.ob, name), "w") as f:
            for e in entries:
                f.write((e if isinstance(e, str) else json.dumps(e)) + "\n")

    def outbox_ids(self):
        try:
            with open(os.path.join(self.ob, "habits.jsonl")) as f:
                return [json.loads(line)["id"] for line in f.read().splitlines()]
        except FileNotFoundError:
            return []


class FlushHabitsTests(SyncTestCase):
    def test_flush_habits_in_order(self):
        self.write_outbox([entry(1, "h_7"), entry(2, "h_8", "partial"), entry(3, "h_9", date="2026-11-16")])
        post = FakePost()
        out = day_sync.flush_habits(post=post)
        self.assertEqual((out["sent"], out["kept"]), (3, 0))
        self.assertEqual([p[1]["entries"] for p in post.calls],
                         [{"2026-11-15": {"h_7": "done"}}, {"2026-11-15": {"h_8": "partial"}},
                          {"2026-11-16": {"h_9": "done"}}])
        for url, payload in post.calls:
            self.assertEqual(url, f"http://{day_sync.life_host()}:7476/habits/entries")
            expected_user = os.environ.get("VERTICALSHELL_USER") or os.environ.get("USER") or "user"
            self.assertEqual(payload["user"], expected_user)
        self.assertEqual(self.outbox_ids(), [])

    def test_flush_uses_life_host(self):
        os.environ["LIFE_HOST"] = "10.1.2.3"
        self.write_outbox([entry(1)])
        post = FakePost()
        day_sync.flush_habits(post=post)
        self.assertEqual(post.calls[0][0], "http://10.1.2.3:7476/habits/entries")

    def test_flush_sends_clear_as_null(self):
        self.write_outbox([{"id": "c1", "date": "2026-11-15", "habit": "h_7", "status": None}])
        post = FakePost()
        day_sync.flush_habits(post=post)
        self.assertEqual(post.calls[0][1]["entries"], {"2026-11-15": {"h_7": None}})

    def test_flush_stops_on_failure_and_keeps_rest(self):
        self.write_outbox([entry(1), entry(2), entry(3)])
        post = FakePost(fail_on=2)
        out = day_sync.flush_habits(post=post)
        self.assertEqual((out["sent"], out["kept"]), (1, 2))
        self.assertEqual(len(post.calls), 2)  # never tried line 3
        self.assertEqual(self.outbox_ids(), ["id2", "id3"])
        self.assertIn("error", out)

    def test_ok_false_or_non_dict_response_keeps_line(self):
        for n, response in enumerate(({"ok": False}, {}, {"ok": "yes"}, ["ok"]), start=1):
            self.write_outbox([entry(n)])
            out = day_sync.flush_habits(post=FakePost(response=response))
            self.assertEqual((out["sent"], out["kept"]), (0, 1), response)
            self.assertEqual(self.outbox_ids(), [f"id{n}"])

    def test_no_duplicate_after_partial_flush(self):
        self.write_outbox([entry(1), entry(2)])
        first = FakePost(fail_on=2)
        day_sync.flush_habits(post=first)
        second = FakePost()
        out = day_sync.flush_habits(post=second)
        self.assertEqual([c[1]["entries"] for c in second.calls], [{"2026-11-15": {"h_7": "done"}}])
        self.assertEqual(len(second.calls), 1)  # only line 2 (its id2 posted once more, id1 never again)
        self.assertEqual((out["sent"], out["kept"]), (1, 0))
        all_ids = [c for c in first.calls + second.calls]
        self.assertEqual(len(all_ids), 3)  # id1, id2 (failed), id2 (ok)

    def test_sent_id_still_in_outbox_is_dropped_not_resent(self):
        # crash window: the post succeeded and the id was recorded, but the rewrite never happened
        self.write_outbox([entry(1), entry(2)])
        with open(os.path.join(self.ob, "sent_ids"), "w") as f:
            f.write("id1\n")
        post = FakePost()
        out = day_sync.flush_habits(post=post)
        self.assertEqual(len(post.calls), 1)
        self.assertEqual(post.calls[0][1]["entries"], {"2026-11-15": {"h_7": "done"}})
        self.assertEqual((out["sent"], out["kept"]), (1, 0))

    def test_crash_during_rewrite_loses_nothing_and_sends_once(self):
        self.write_outbox([entry(1), entry(2)])
        post = FakePost()
        real_replace = os.replace
        with mock.patch.object(day_sync.os, "replace", side_effect=OSError("disk gone")):
            out = day_sync.flush_habits(post=post)  # must not raise
        self.assertIn("error", out)
        self.assertEqual(self.outbox_ids(), ["id1", "id2"])  # original untouched, not truncated
        self.assertEqual([f for f in os.listdir(self.ob) if f.endswith(".tmp")], [])
        self.assertEqual(len(post.calls), 1)
        post2 = FakePost()
        with mock.patch.object(day_sync.os, "replace", real_replace):
            out = day_sync.flush_habits(post=post2)
        self.assertEqual(len(post2.calls), 1)  # id1 was recorded as sent: only id2 goes out
        self.assertEqual((out["sent"], out["kept"]), (1, 0))

    def test_outbox_rewrite_is_atomic_temp_then_replace(self):
        self.write_outbox([entry(1), entry(2)])
        seen = []
        real_replace = os.replace

        def spy(src, dst):
            with open(src) as f:  # the new content already sits complete in the temp file
                seen.append((os.path.dirname(src) == os.path.dirname(dst), f.read()))
            return real_replace(src, dst)

        with mock.patch.object(day_sync.os, "replace", side_effect=spy):
            day_sync.flush_habits(post=FakePost(fail_on=2))
        habit_rewrites = [s for s in seen if "id2" in s[1] and "id1" not in s[1]]
        self.assertTrue(habit_rewrites)
        self.assertTrue(all(same_dir for same_dir, _ in seen))

    def test_malformed_lines_are_set_aside_not_blocking(self):
        self.write_outbox(["not json", json.dumps({"id": "x"}), entry(1)])
        post = FakePost()
        out = day_sync.flush_habits(post=post)
        self.assertEqual((out["sent"], out["kept"]), (1, 0))
        with open(os.path.join(self.ob, "habits.rejected.jsonl")) as f:
            self.assertEqual(len(f.read().splitlines()), 2)

    def test_sent_ids_pruned_to_what_is_still_queued(self):
        self.write_outbox([entry(1), entry(2)])
        day_sync.flush_habits(post=FakePost())
        with open(os.path.join(self.ob, "sent_ids")) as f:
            self.assertEqual(f.read().strip(), "")

    def test_empty_or_missing_outbox(self):
        self.assertEqual(day_sync.flush_habits(post=FakePost())["sent"], 0)
        self.write_outbox([])
        self.assertEqual(day_sync.flush_habits(post=FakePost())["kept"], 0)

    def test_concurrent_flush_is_refused_not_duplicated(self):
        self.write_outbox([entry(1)])
        with day_sync._locked("habits.flush.lock", block=False) as got:
            self.assertTrue(got)
            post = FakePost()
            out = day_sync.flush_habits(post=post)
        self.assertEqual(post.calls, [])
        self.assertTrue(out.get("busy"))
        self.assertEqual(out["kept"], 1)


def http_error(code, body=b""):
    return urllib.error.HTTPError("http://x", code, "msg", {}, io.BytesIO(body))


class ScriptPost:
    """post stand-in driven by a function (habit) -> reply dict or an exception to raise."""

    def __init__(self, fn):
        self.fn = fn
        self.habits = []

    def __call__(self, url, payload):
        (habits,) = payload["entries"].values()
        (habit,) = habits
        self.habits.append(habit)
        out = self.fn(habit)
        if isinstance(out, BaseException):
            raise out
        return out


def refuse_bad(habit):
    return {"ok": False, "error": "unknown habit h_bad"} if habit == "h_bad" else {"ok": True}


class RejectionTests(SyncTestCase):
    def rejected_lines(self):
        try:
            with open(os.path.join(self.ob, "habits.rejected.jsonl")) as f:
                return [json.loads(x) for x in f.read().splitlines()]
        except FileNotFoundError:
            return []

    def attempts(self):
        try:
            with open(os.path.join(self.ob, "attempts.json")) as f:
                return json.load(f)
        except FileNotFoundError:
            return {}

    def test_rejected_line_is_skipped_only_after_third_refusal(self):
        self.write_outbox([entry(1, "h_bad"), entry(2, "h_7")])
        post = ScriptPost(refuse_bad)
        for n in (1, 2):
            out = day_sync.flush_habits(post=post)
            self.assertEqual((out["sent"], out["kept"], out["rejected"]), (0, 2, 0), n)
            self.assertIn("error", out)
            self.assertEqual(post.habits, ["h_bad"] * n)  # the good line was not sent before the third refusal
        out = day_sync.flush_habits(post=post)
        self.assertEqual((out["sent"], out["kept"], out["rejected"]), (1, 0, 1))
        self.assertNotIn("error", out)
        self.assertEqual(post.habits, ["h_bad", "h_bad", "h_bad", "h_7"])
        self.assertEqual(self.outbox_ids(), [])
        self.assertEqual(self.attempts(), {})

    def test_remaining_lines_keep_their_order_after_a_rejection(self):
        self.write_outbox([entry(1, "h_bad"), entry(2, "h_8"), entry(3, "h_9")])
        post = ScriptPost(refuse_bad)
        for _ in range(3):
            out = day_sync.flush_habits(post=post)
        self.assertEqual(out["sent"], 2)
        self.assertEqual(post.habits[-2:], ["h_8", "h_9"])

    def test_rejected_file_gets_line_and_tracker_text(self):
        self.write_outbox([entry(1, "h_bad"), entry(2)])
        post = ScriptPost(refuse_bad)
        for _ in range(3):
            day_sync.flush_habits(post=post)
        (line,) = self.rejected_lines()
        self.assertEqual((line["id"], line["habit"], line["status"], line["date"]), ("id1", "h_bad", "done", "2026-11-15"))
        self.assertEqual(line["error"], "unknown habit h_bad")

    def test_http_4xx_counts_and_keeps_the_body_text(self):
        for body, expected in ((b'{"ok": false, "error": "habit h_bad is not defined"}', "habit h_bad is not defined"),
                               (b"plain text refusal", "plain text refusal"), (b"", "HTTP 400")):
            self.write_outbox([entry(1, "h_bad")])
            for path in ("habits.rejected.jsonl", "attempts.json"):
                with contextlib.suppress(FileNotFoundError):
                    os.unlink(os.path.join(self.ob, path))
            post = ScriptPost(lambda h, body=body: http_error(400, body))
            for _ in range(3):
                out = day_sync.flush_habits(post=post)
            self.assertEqual(out["rejected"], 1, body)
            self.assertEqual(self.rejected_lines()[0]["error"], expected)
            self.assertEqual(self.outbox_ids(), [])

    def test_transport_failures_never_count_toward_rejection(self):
        self.write_outbox([entry(1)])
        outages = [urllib.error.URLError("no route"), TimeoutError("slow"), OSError("reset"),
                   ConnectionRefusedError("refused"), http_error(500), http_error(503, b"upstream down"),
                   http_error(502), RuntimeError("weird")]
        for exc in outages * 2:  # far more than MAX_REFUSALS
            out = day_sync.flush_habits(post=ScriptPost(lambda h, exc=exc: exc))
            self.assertEqual((out["sent"], out["kept"], out["rejected"]), (0, 1, 0), repr(exc))
            self.assertIn("error", out)
        self.assertEqual(self.attempts(), {})
        self.assertEqual(self.rejected_lines(), [])
        out = day_sync.flush_habits(post=FakePost())  # still sendable once the outage ends
        self.assertEqual((out["sent"], out["rejected"]), (1, 0))

    def test_tracker_restart_and_rate_limit_statuses_are_transport_errors(self):
        # F9: 404 (route not up yet), 408, 425, 429 say nothing about the line itself
        self.write_outbox([entry(1)])
        for code in (404, 408, 425, 429):
            for _ in range(day_sync.MAX_REFUSALS + 2):
                out = day_sync.flush_habits(post=ScriptPost(lambda h, code=code: http_error(code, b"nope")))
                self.assertEqual((out["sent"], out["kept"], out["rejected"]), (0, 1, 0), code)
                self.assertIn("error", out)
        self.assertEqual(self.attempts(), {})
        self.assertEqual(self.rejected_lines(), [])
        self.assertEqual(day_sync.flush_habits(post=FakePost())["sent"], 1)

    def test_attempt_classification_of_http_codes(self):
        for code in (404, 408, 425, 429, 500, 502, 503):
            verdict, _ = day_sync._attempt(lambda u, p, code=code: (_ for _ in ()).throw(http_error(code)), "u", {})
            self.assertEqual(verdict, "transport", code)
        for code in (400, 401, 403, 405, 409, 410, 413, 422):
            verdict, _ = day_sync._attempt(lambda u, p, code=code: (_ for _ in ()).throw(http_error(code)), "u", {})
            self.assertEqual(verdict, "refused", code)

    def test_other_4xx_and_ok_false_still_count_and_reject_after_three(self):
        bad = {"h_bad"}
        for fn in (lambda h: http_error(422, b"bad status") if h in bad else {"ok": True},
                   lambda h: {"ok": False, "error": "unknown habit"} if h in bad else {"ok": True}):
            for name in ("habits.jsonl", "attempts.json", "habits.rejected.jsonl"):
                with contextlib.suppress(FileNotFoundError):
                    os.unlink(os.path.join(self.ob, name))
            self.write_outbox([entry(1, "h_bad"), entry(2)])
            for _ in range(3):
                out = day_sync.flush_habits(post=ScriptPost(fn))
            self.assertEqual(out["rejected"], 1)
            self.assertEqual(self.outbox_ids(), [])

    def test_reply_without_an_ok_verdict_is_not_a_refusal(self):
        self.write_outbox([entry(1)])
        for reply in ({}, ["ok"], "html", None, {"error": "x"}):
            day_sync.flush_habits(post=ScriptPost(lambda h, reply=reply: reply))
        self.assertEqual(self.attempts(), {})
        self.assertEqual(self.outbox_ids(), ["id1"])

    def test_attempts_survive_a_restart(self):
        self.write_outbox([entry(1, "h_bad"), entry(2)])
        day_sync.flush_habits(post=ScriptPost(refuse_bad))
        self.assertEqual(self.attempts(), {"id1": 1})
        with open(os.path.join(self.ob, "attempts.json")) as f:  # a fresh process reads it back from disk
            self.assertEqual(json.load(f), {"id1": 1})
        post = ScriptPost(refuse_bad)
        day_sync.flush_habits(post=post)
        self.assertEqual(self.attempts(), {"id1": 2})
        out = day_sync.flush_habits(post=post)  # the third refusal overall, not the third in this process
        self.assertEqual((out["rejected"], out["sent"]), (1, 1))

    def test_attempts_file_is_written_atomically(self):
        self.write_outbox([entry(1, "h_bad")])
        seen = []
        real = os.replace

        def spy(src, dst):
            if dst.endswith("attempts.json"):
                seen.append((os.path.dirname(src) == os.path.dirname(dst), json.loads(slurp(src))))
            return real(src, dst)

        with mock.patch.object(day_sync.os, "replace", side_effect=spy):
            day_sync.flush_habits(post=ScriptPost(refuse_bad))
        self.assertEqual(seen, [(True, {"id1": 1})])

    def test_refusal_then_success_clears_the_count(self):
        self.write_outbox([entry(1, "h_7")])
        day_sync.flush_habits(post=ScriptPost(lambda h: {"ok": False, "error": "temporary"}))
        self.assertEqual(self.attempts(), {"id1": 1})
        out = day_sync.flush_habits(post=FakePost())
        self.assertEqual(out["sent"], 1)
        self.assertEqual(self.attempts(), {})

    def test_stale_attempt_entries_are_pruned(self):
        with open(os.path.join(self.ob, "attempts.json"), "w") as f:
            json.dump({"gone": 2}, f)
        self.write_outbox([entry(1)])
        day_sync.flush_habits(post=FakePost())
        self.assertEqual(self.attempts(), {})

    def test_sync_all_stays_ok_after_a_rejection(self):
        self.write_outbox([entry(1, "h_bad"), entry(2)])
        post = ScriptPost(refuse_bad)
        for _ in range(2):
            day_sync.sync_all(post=post, append=FakeRun(), replace=FakeRun())
        out = day_sync.sync_all(post=post, append=FakeRun(), replace=FakeRun())
        self.assertTrue(out["ok"])
        self.assertEqual(out["habits"]["rejected"], 1)


class FakeClockTests(SyncTestCase):
    def call_main(self, *argv):
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            code = day_core.main(list(argv))
        return code, buf.getvalue()

    def test_fake_habit_line_is_never_posted_and_is_removed(self):
        self.write_outbox([dict(entry(1), fake=True), entry(2, "h_8"), dict(entry(3), fake=True)])
        post = FakePost()
        out = day_sync.flush_habits(post=post)
        self.assertEqual([c[1]["entries"] for c in post.calls], [{"2026-11-15": {"h_8": "done"}}])
        self.assertEqual((out["sent"], out["kept"], out["dropped_fake"]), (1, 0, 2))
        self.assertEqual(self.outbox_ids(), [])

    def test_only_fake_lines_post_nothing(self):
        self.write_outbox([dict(entry(1), fake=True)])
        post = FakePost()
        out = day_sync.flush_habits(post=post)
        self.assertEqual(post.calls, [])
        self.assertEqual((out["sent"], out["kept"], out["dropped_fake"]), (0, 0, 1))
        self.assertNotIn("error", out)

    def test_fake_line_behind_a_failing_real_line_stays_unsent(self):
        self.write_outbox([entry(1), dict(entry(2), fake=True)])
        post = FakePost(fail_on=1)
        out = day_sync.flush_habits(post=post)
        self.assertEqual(len(post.calls), 1)
        self.assertEqual(out["dropped_fake"], 1)
        self.assertEqual(self.outbox_ids(), ["id1"])

    def test_fake_event_line_is_never_sent_but_offset_advances(self):
        self.write_outbox([{"kind": "a", "fake": True}, {"kind": "b"}, {"kind": "c", "fake": True}],
                          name="events.jsonl")
        run = FakeRun()
        out = day_sync.flush_events(run=run)
        self.assertEqual((out["sent"], out["dropped_fake"]), (1, 2))
        self.assertEqual([json.loads(x)["kind"] for x in run.calls[0][1].decode().splitlines()], ["b"])
        size = os.path.getsize(os.path.join(self.ob, "events.jsonl"))
        with open(os.path.join(self.ob, "events.offset")) as f:
            self.assertEqual(int(f.read()), size)

    def test_only_fake_events_make_no_ssh_call_and_advance_offset(self):
        self.write_outbox([{"kind": "a", "fake": True}], name="events.jsonl")
        run = FakeRun()
        out = day_sync.flush_events(run=run)
        self.assertEqual((out["sent"], out["dropped_fake"]), (0, 1))
        self.assertEqual(run.calls, [])
        again = day_sync.flush_events(run=run)
        self.assertEqual((again["sent"], again["dropped_fake"]), (0, 0))

    def test_copy_state_skipped_under_fake_now(self):
        os.environ["DAY_FAKE_NOW"] = "2026-11-15T10:00:00"
        run = FakeRun()
        out = day_sync.copy_state(run=run)
        self.assertEqual(out["copied"], [])
        self.assertNotIn("error", out)
        self.assertEqual(run.calls, [])

    def test_fake_clock_action_queues_nothing_that_sync_would_send(self):
        # DAY_FAKE_NOW without VERTICALSHELL_DAY_DIR is the risky case: the outbox is real, the lines are fake
        os.environ["DAY_FAKE_NOW"] = "2026-11-15T05:30:00"
        cfg = {**day_core.DEFAULT_CONFIG, "prayer_habits": {"Fajr": "h_1"}}
        with mock.patch.object(day_core, "load_config", return_value=cfg):
            code, _ = self.call_main("prayed", "Fajr")
        self.assertEqual(code, 0)
        lines = [json.loads(x) for x in slurp(os.path.join(self.ob, "habits.jsonl")).splitlines()]
        events = [json.loads(x) for x in slurp(os.path.join(self.ob, "events.jsonl")).splitlines()]
        self.assertTrue(lines and all(x["fake"] is True for x in lines))
        self.assertTrue(events and all(x["fake"] is True for x in events))
        os.environ.pop("DAY_FAKE_NOW")  # a later real sync, with a clean clock
        post, run = FakePost(), FakeRun()
        out = day_sync.sync_all(post=post, append=run, replace=run)
        self.assertEqual(post.calls, [])
        self.assertEqual([c for c in run.calls if len(c) == 2], [])  # no events appended on the lab
        self.assertEqual(out["habits"]["dropped_fake"], len(lines))
        self.assertEqual(out["events"]["dropped_fake"], len(events))


class OfflineTests(SyncTestCase):
    def test_offline_flush_returns_without_raising(self):
        self.write_outbox([entry(1), entry(2)])
        from urllib.error import URLError
        out = day_sync.flush_habits(post=FakePost(raises=URLError("no route")))
        self.assertEqual((out["sent"], out["kept"]), (0, 2))
        self.assertIn("error", out)
        self.assertEqual(self.outbox_ids(), ["id1", "id2"])
        self.write_outbox([json.dumps({"t": "x", "kind": "k"})], name="events.jsonl")
        ev = day_sync.flush_events(run=FakeRun(raises=TimeoutError("ssh")))
        self.assertEqual(ev["sent"], 0)
        self.assertIn("error", ev)
        st = day_sync.copy_state(run=FakeRun(raises=OSError("ssh")))
        self.assertIn("error", st)

    def test_sync_all_offline_reports_not_ok(self):
        self.write_outbox([entry(1)])
        out = day_sync.sync_all(post=FakePost(raises=OSError("down")), append=FakeRun(raises=OSError("down")),
                                replace=FakeRun(raises=OSError("down")))
        self.assertFalse(out["ok"])
        self.assertEqual(self.outbox_ids(), ["id1"])


class FlushEventsTests(SyncTestCase):
    def test_flush_events_advances_offset(self):
        self.write_outbox([{"t": "1", "kind": "a"}, {"t": "2", "kind": "b"}], name="events.jsonl")
        run = FakeRun()
        out = day_sync.flush_events(run=run)
        self.assertEqual(out["sent"], 2)
        self.assertEqual(len(run.calls), 1)
        lab_dir, data = run.calls[0]
        self.assertEqual(lab_dir, "")
        self.assertEqual([json.loads(x)["kind"] for x in data.decode().splitlines()], ["a", "b"])
        with open(os.path.join(self.ob, "events.offset")) as f:
            self.assertEqual(int(f.read()), len(data))
        # nothing new: no ssh at all
        run2 = FakeRun()
        self.assertEqual(day_sync.flush_events(run=run2)["sent"], 0)
        self.assertEqual(run2.calls, [])
        # a third event: only it is sent
        with open(os.path.join(self.ob, "events.jsonl"), "a") as f:
            f.write(json.dumps({"t": "3", "kind": "c"}) + "\n")
        run3 = FakeRun()
        self.assertEqual(day_sync.flush_events(run=run3)["sent"], 1)
        self.assertEqual(json.loads(run3.calls[0][1])["kind"], "c")

    def test_failed_append_keeps_offset(self):
        self.write_outbox([{"t": "1", "kind": "a"}], name="events.jsonl")
        out = day_sync.flush_events(run=FakeRun(raises=RuntimeError("ssh exit 255")))
        self.assertEqual(out["sent"], 0)
        self.assertFalse(os.path.exists(os.path.join(self.ob, "events.offset")))
        run = FakeRun()
        self.assertEqual(day_sync.flush_events(run=run)["sent"], 1)  # retried in full

    def test_partial_last_line_is_not_sent(self):
        path = os.path.join(self.ob, "events.jsonl")
        with open(path, "w") as f:
            f.write(json.dumps({"kind": "a"}) + "\n" + '{"kind": "par')
        run = FakeRun()
        out = day_sync.flush_events(run=run)
        self.assertEqual(out["sent"], 1)
        self.assertEqual(run.calls[0][1].decode(), json.dumps({"kind": "a"}) + "\n")

    def test_offset_beyond_file_resets(self):
        self.write_outbox([{"kind": "a"}], name="events.jsonl")
        with open(os.path.join(self.ob, "events.offset"), "w") as f:
            f.write("99999")
        self.assertEqual(day_sync.flush_events(run=FakeRun())["sent"], 1)


class LabCommandTests(SyncTestCase):
    def test_ssh_append_command_shape(self):
        with mock.patch.object(day_sync.subprocess, "run") as run:
            run.return_value = mock.Mock(returncode=0, stderr=b"")
            day_sync.ssh_append("day-structure", b"data\n")
        args, kwargs = run.call_args
        cmd = args[0]
        self.assertEqual(cmd[:6], ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5", day_sync.ssh_host()])
        self.assertEqual(kwargs["input"], b"data\n")
        self.assertLessEqual(kwargs["timeout"], 8)
        self.assertIn("mkdir -p", cmd[-1])
        self.assertIn(">>", cmd[-1])
        self.assertIn("events.jsonl", cmd[-1])

    def test_lab_dir_is_shell_quoted(self):
        os.environ["VERTICALSHELL_DAY_LAB_DIR"] = "my dir; rm -rf ~"
        with mock.patch.object(day_sync.subprocess, "run") as run:
            run.return_value = mock.Mock(returncode=0, stderr=b"")
            day_sync.ssh_append(day_sync.lab_dir(), b"x\n")
        script = run.call_args[0][0][-1]
        self.assertIn("'my dir; rm -rf ~'", script)
        self.assertNotIn("; rm -rf ~ ", script.replace("'my dir; rm -rf ~'", ""))

    def test_lab_dir_rejects_escape(self):
        for bad in ("/etc", "../x", "a/../../b", "", "  ", "a\nb"):
            os.environ["VERTICALSHELL_DAY_LAB_DIR"] = bad
            if bad.strip() == "":
                self.assertEqual(day_sync.lab_dir(), "")  # empty means unconfigured default
            else:
                with self.assertRaises(ValueError, msg=bad):
                    day_sync.lab_dir()

    def test_lab_dir_default_and_override(self):
        self.assertEqual(day_sync.lab_dir(), "")
        os.environ["VERTICALSHELL_DAY_LAB_DIR"] = "day-structure-test"
        self.assertEqual(day_sync.lab_dir(), "day-structure-test")

    def test_ssh_failure_raises_for_callers_to_catch(self):
        with mock.patch.object(day_sync.subprocess, "run") as run:
            run.return_value = mock.Mock(returncode=255, stderr=b"ssh: no route")
            with self.assertRaises(RuntimeError):
                day_sync.ssh_append("day-structure", b"x\n")

    def test_ssh_replace_rejects_unknown_name(self):
        with self.assertRaises(ValueError):
            day_sync.ssh_replace("day-structure", "../../.bashrc", b"x")

    def test_ssh_never_prompts_batch_mode(self):
        # S1: a password or host-key prompt must fail fast instead of hanging on a closed stdin
        with mock.patch.object(day_sync.subprocess, "run") as run:
            run.return_value = mock.Mock(returncode=0, stderr=b"")
            day_sync.ssh_append("day-structure", b"x\n")
            day_sync.ssh_replace("day-structure", "state.json", b"{}")
        for call in run.call_args_list:
            cmd = call[0][0]
            self.assertEqual(cmd[0], "ssh")
            self.assertIn("BatchMode=yes", cmd)
            self.assertIn("ConnectTimeout=5", cmd)
            self.assertEqual(cmd[cmd.index("BatchMode=yes") - 1], "-o")


class SshReplaceTruncationTests(SyncTestCase):
    """S2: a killed transfer makes `cat` exit 0 with a short file; the byte count must stop the publish."""

    def run_script_locally(self, script, data):
        """Stand-in for ssh: run the remote script with sh, HOME pointing at a temp dir."""
        env = {**os.environ, "HOME": self.home}
        r = subprocess.run(["sh", "-c", script], input=data, capture_output=True, env=env, timeout=10)
        if r.returncode != 0:
            raise RuntimeError(f"ssh exit {r.returncode}")

    def setUp(self):
        super().setUp()
        self.home = os.path.join(self.dir, "labhome")
        os.makedirs(self.home)
        self.target = os.path.join(self.home, "day-structure", "state.json")

    def test_script_checks_the_byte_count_before_mv(self):
        with mock.patch.object(day_sync, "_ssh") as ssh:
            day_sync.ssh_replace("day-structure", "state.json", b"x" * 123)
        script, _ = ssh.call_args[0]
        self.assertIn("wc -c", script)
        self.assertIn("123", script)
        self.assertLess(script.index("wc -c"), script.index("mv "))

    def test_complete_transfer_is_published(self):
        data = b'{"a": 1}\n' * 50
        with mock.patch.object(day_sync, "_ssh", side_effect=self.run_script_locally):
            day_sync.ssh_replace("day-structure", "state.json", data)
        with open(self.target, "rb") as f:
            self.assertEqual(f.read(), data)
        self.assertEqual(os.listdir(os.path.dirname(self.target)), ["state.json"])  # no temp file left

    def test_truncated_transfer_is_not_published_and_the_old_file_survives(self):
        data = b'{"new": true}\n' * 50
        os.makedirs(os.path.dirname(self.target))
        with open(self.target, "wb") as f:
            f.write(b'{"old": true}')

        def truncated(script, payload):
            self.run_script_locally(script, payload[: len(payload) // 3])  # connection died early, cat exited 0

        with mock.patch.object(day_sync, "_ssh", side_effect=truncated):
            with self.assertRaises(RuntimeError):
                day_sync.ssh_replace("day-structure", "state.json", data)
        with open(self.target, "rb") as f:
            self.assertEqual(f.read(), b'{"old": true}')
        self.assertEqual(os.listdir(os.path.dirname(self.target)), ["state.json"])  # temp file cleaned up

    def test_truncated_first_copy_publishes_nothing(self):
        def truncated(script, payload):
            self.run_script_locally(script, b"")

        with mock.patch.object(day_sync, "_ssh", side_effect=truncated):
            with self.assertRaises(RuntimeError):
                day_sync.ssh_replace("day-structure", "config.json", b'{"phases": []}')
        self.assertFalse(os.path.exists(os.path.join(self.home, "day-structure", "config.json")))


class CopyStateTests(SyncTestCase):
    def test_copies_state_and_config_once_then_only_on_change(self):
        os.makedirs(os.path.dirname(day_core.CONFIG_PATH))
        with open(day_core.CONFIG_PATH, "w") as f:
            f.write('{"phases": []}')
        run = FakeRun()
        out = day_sync.copy_state(run=run)
        self.assertEqual(sorted(c[1] for c in run.calls), ["config.json", "state.json"])
        self.assertEqual(sorted(out["copied"]), ["config.json", "state.json"])
        state = json.loads(next(c[2] for c in run.calls if c[1] == "state.json"))
        self.assertIn("day", state)
        self.assertEqual(next(c[2] for c in run.calls if c[1] == "config.json"), b'{"phases": []}')
        run2 = FakeRun()
        self.assertEqual(day_sync.copy_state(run=run2)["copied"], [])
        self.assertEqual(run2.calls, [])
        with open(day_core.CONFIG_PATH, "w") as f:
            f.write('{"phases": [1]}')
        run3 = FakeRun()
        self.assertEqual(day_sync.copy_state(run=run3)["copied"], ["config.json"])

    def test_failed_copy_is_retried(self):
        day_sync.copy_state(run=FakeRun(raises=OSError("down")))
        run = FakeRun()
        self.assertIn("state.json", day_sync.copy_state(run=run)["copied"])

    def test_different_lab_dir_copies_again(self):
        day_sync.copy_state(run=FakeRun())
        os.environ["VERTICALSHELL_DAY_LAB_DIR"] = "day-structure-test"
        run = FakeRun()
        self.assertIn("state.json", day_sync.copy_state(run=run)["copied"])

    def test_state_copy_contains_heartbeat(self):
        now = datetime(2026, 11, 15, 10, 0, 0, tzinfo=day_core.TZ)
        run = FakeRun()
        day_sync.copy_state(run=run, clock=lambda: now)
        state = json.loads(next(c[2] for c in run.calls if c[1] == "state.json"))
        self.assertEqual(state["heartbeat"], now.isoformat())
        self.assertEqual(state["day"], "2026-11-15")

    def test_heartbeat_advances_when_state_unchanged(self):
        t0 = datetime(2026, 11, 15, 10, 0, 0, tzinfo=day_core.TZ)
        first = FakeRun()
        self.assertIn("state.json", day_sync.copy_state(run=first, clock=lambda: t0)["copied"])
        # 30 s later nothing changed and the heartbeat is still fresh: no upload
        quiet = FakeRun()
        self.assertEqual(day_sync.copy_state(run=quiet, clock=lambda: t0 + timedelta(seconds=30))["copied"], [])
        self.assertEqual(quiet.calls, [])
        # Past HEARTBEAT_S later the unchanged state goes up again, carrying the new heartbeat
        later = t0 + timedelta(seconds=day_sync.HEARTBEAT_S + 1)
        again = FakeRun()
        self.assertEqual(day_sync.copy_state(run=again, clock=lambda: later)["copied"], ["state.json"])
        self.assertEqual(len(again.calls), 1)
        state = json.loads(again.calls[0][2])
        self.assertEqual(state["heartbeat"], later.isoformat())
        self.assertEqual(state["day"], "2026-11-15")

    def test_state_copy_disabled_true_when_disable_file_exists(self):
        disable = os.path.join(self.dir, "DISABLE")
        open(disable, "w").close()
        run = FakeRun()
        day_sync.copy_state(run=run, clock=lambda: datetime(2026, 11, 15, 10, tzinfo=day_core.TZ))
        state = json.loads(next(c[2] for c in run.calls if c[1] == "state.json"))
        self.assertIs(state["disabled"], True)

    def test_state_copy_disabled_false_without_disable_file(self):
        run = FakeRun()
        day_sync.copy_state(run=run, clock=lambda: datetime(2026, 11, 15, 10, tzinfo=day_core.TZ))
        state = json.loads(next(c[2] for c in run.calls if c[1] == "state.json"))
        self.assertIs(state["disabled"], False)

    def test_disabled_flip_forces_upload(self):
        t0 = datetime(2026, 11, 15, 10, 0, 0, tzinfo=day_core.TZ)
        day_sync.copy_state(run=FakeRun(), clock=lambda: t0)
        disable = os.path.join(self.dir, "DISABLE")
        # same instant, nothing changed: no upload
        same = FakeRun()
        self.assertEqual(day_sync.copy_state(run=same, clock=lambda: t0)["copied"], [])
        # same instant, only the DISABLE file appears: the flip alone must upload
        open(disable, "w").close()
        flipped = FakeRun()
        self.assertEqual(day_sync.copy_state(run=flipped, clock=lambda: t0)["copied"], ["state.json"])
        self.assertIs(json.loads(flipped.calls[0][2])["disabled"], True)
        os.unlink(disable)
        back = FakeRun()
        self.assertEqual(day_sync.copy_state(run=back, clock=lambda: t0)["copied"], ["state.json"])
        self.assertIs(json.loads(back.calls[0][2])["disabled"], False)

    def test_heartbeat_not_written_under_fake_now(self):
        os.environ["DAY_FAKE_NOW"] = "2026-11-15T10:00:00"
        run = FakeRun()
        now = datetime(2026, 11, 15, 10, 0, 0, tzinfo=day_core.TZ)
        out = day_sync.copy_state(run=run, clock=lambda: now)
        self.assertEqual(out["copied"], [])
        self.assertEqual(run.calls, [])


class SafetyTests(SyncTestCase):
    def call_main(self, argv):
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            code = day_core.main(list(argv))
        return code, buf.getvalue()

    def clean_env(self):
        """Environment where auto sync is allowed: none of the three guard variables set."""
        patcher = mock.patch.dict(os.environ)
        patcher.start()
        self.addCleanup(patcher.stop)
        for k in ("VERTICALSHELL_DAY_DIR", "DAY_FAKE_NOW", "VERTICALSHELL_DAY_NO_SYNC"):
            os.environ.pop(k, None)
        state_patch = mock.patch.object(day_core, "STATE_DIR", self.dir)
        state_patch.start()
        self.addCleanup(state_patch.stop)

    def test_auto_sync_allowed_only_in_clean_env(self):
        self.assertTrue(day_sync.auto_sync_allowed({}))
        for key in ("DAY_FAKE_NOW", "VERTICALSHELL_DAY_NO_SYNC", "VERTICALSHELL_DAY_DIR"):
            self.assertFalse(day_sync.auto_sync_allowed({key: "1"}), key)

    def test_main_spawns_detached_sync_in_clean_env_without_syncing_inline(self):
        self.clean_env()
        with mock.patch.object(day_sync, "_spawn", return_value=None) as spawn, \
                mock.patch.object(day_sync, "sync_all") as sync_all:
            code, out = self.call_main(["gate-restart", "x"])
        self.assertEqual(code, 0)
        self.assertEqual(spawn.call_count, 1)
        self.assertEqual(sync_all.call_count, 0)  # the command itself does no network or ssh work
        self.assertTrue(json.loads(out)["ok"])

    def test_main_never_auto_syncs_under_guard_vars(self):
        for key, value in (("DAY_FAKE_NOW", "2026-11-15T10:00:00"), ("VERTICALSHELL_DAY_NO_SYNC", "1"),
                           ("VERTICALSHELL_DAY_DIR", self.dir)):
            self.clean_env()
            os.environ[key] = value
            # a fake clock without VERTICALSHELL_DAY_DIR refuses every action now (S6), so exercise it through read-only `state`
            argv = ["state"] if key == "DAY_FAKE_NOW" else ["gate-restart", "x"]
            with mock.patch.object(day_sync, "_spawn") as spawn, \
                    mock.patch.object(day_sync, "sync_all") as sync_all, \
                    mock.patch.object(day_sync, "flush_habits") as fh, \
                    mock.patch.object(day_sync, "flush_events") as fe, \
                    mock.patch.object(day_core, "fetch_inputs", return_value=([], {}, {})):
                code, _ = self.call_main(argv)
            self.assertEqual(code, 0, key)
            self.assertEqual((spawn.call_count, sync_all.call_count, fh.call_count, fe.call_count), (0, 0, 0, 0), key)

    def test_state_command_also_spawns_in_clean_env_and_not_under_guard(self):
        self.clean_env()
        fake = {"ok": True, "snapshot": {}}
        with mock.patch.object(day_core, "cmd_state", return_value=fake), \
                mock.patch.object(day_sync, "_spawn", return_value=None) as spawn:
            self.call_main(["state"])
            self.assertEqual(spawn.call_count, 1)
            os.environ["DAY_FAKE_NOW"] = "2026-11-15T10:00:00"
            self.call_main(["state"])
            self.assertEqual(spawn.call_count, 1)

    def test_failed_command_and_unknown_command_do_not_spawn(self):
        self.clean_env()
        with mock.patch.object(day_sync, "_spawn") as spawn:
            self.call_main(["nope"])
            self.call_main([])
            self.call_main(["sync-not-a-command"])
            self.call_main(["tick", "no-such-item"])
        self.assertEqual(spawn.call_count, 0)

    def test_explicit_sync_never_spawns(self):
        self.clean_env()
        with mock.patch.object(day_sync, "_spawn") as spawn, \
                mock.patch.object(day_sync, "sync_all", return_value={"ok": True}):
            code, _ = self.call_main(["sync"])
        self.assertEqual(code, 0)
        self.assertEqual(spawn.call_count, 0)

    def test_failing_spawn_never_changes_output_or_exit_code(self):
        self.clean_env()
        with mock.patch.object(day_sync, "_spawn", return_value=None):
            code_ok, out_ok = self.call_main(["gate-restart", "x"])
        for exc in (RuntimeError("boom"), OSError("no fork"), FileNotFoundError("python"), ValueError("x")):
            with mock.patch.object(day_sync, "_spawn", side_effect=exc):
                code, out = self.call_main(["gate-restart", "x"])
            self.assertEqual((code, json.loads(out)), (code_ok, json.loads(out_ok)))
        self.assertEqual(len(out.splitlines()), 1)

    def test_auto_sync_import_failure_is_swallowed(self):
        self.clean_env()
        with mock.patch.object(day_sync, "auto_sync", side_effect=RuntimeError("bug in sync")):
            code, out = self.call_main(["gate-restart", "x"])
        self.assertEqual(code, 0)
        self.assertTrue(json.loads(out)["ok"])

    def test_explicit_sync_refuses_under_fake_now(self):
        os.environ["DAY_FAKE_NOW"] = "2026-11-15T10:00:00"
        with mock.patch.object(day_sync, "sync_all") as sync_all:
            code, out = self.call_main(["sync"])
        self.assertEqual(code, 1)
        res = json.loads(out)
        self.assertFalse(res["ok"])
        self.assertIn("DAY_FAKE_NOW", res["error"])
        self.assertEqual(sync_all.call_count, 0)

    def test_explicit_sync_runs_with_temp_dir_and_no_sync_flag(self):
        # VERTICALSHELL_DAY_DIR / VERTICALSHELL_DAY_NO_SYNC disable only the AUTO sync
        os.environ["VERTICALSHELL_DAY_NO_SYNC"] = "1"
        result = {"ok": True, "habits": {"sent": 0, "kept": 0}, "events": {"sent": 0}, "state": {"copied": []}}
        with mock.patch.object(day_sync, "sync_all", return_value=result) as sync_all:
            code, out = self.call_main(["sync"])
        self.assertEqual(code, 0)
        self.assertEqual(json.loads(out), result)
        self.assertEqual(sync_all.call_count, 1)

    def test_explicit_sync_exit_code_follows_ok(self):
        with mock.patch.object(day_sync, "sync_all", return_value={"ok": False, "habits": {"error": "x"}}):
            code, out = self.call_main(["sync"])
        self.assertEqual(code, 1)
        self.assertFalse(json.loads(out)["ok"])

    def test_explicit_sync_takes_no_arguments(self):
        with mock.patch.object(day_sync, "sync_all") as sync_all:
            code, out = self.call_main(["sync", "extra"])
        self.assertEqual(code, 1)
        self.assertEqual(sync_all.call_count, 0)

    def test_tests_package_sets_no_sync(self):
        self.assertEqual(os.environ.get("VERTICALSHELL_DAY_NO_SYNC") or self._env["VERTICALSHELL_DAY_NO_SYNC"], "1")


class DetachedSyncTests(SyncTestCase):
    """auto_sync only spawns a detached `day.py sync`; `spawn` is injected, nothing real is started."""

    def setUp(self):
        super().setUp()
        self.calls = []
        self.held = []  # stands in for the child: a dup of the lock fd keeps the flock alive
        self.addCleanup(self.release_all)

    def release_all(self):
        while self.held:
            os.close(self.held.pop())

    def spawn(self, cmd, lock_fd):
        self.calls.append(cmd)
        self.held.append(os.dup(lock_fd))
        return 4242

    def auto(self, argv=("gate-restart", "x"), out=None, env=None, spawn=None):
        day_sync.auto_sync(list(argv), {"ok": True} if out is None else out, env={} if env is None else env,
                           spawn=spawn or self.spawn)

    def lock_path(self):
        return os.path.join(self.ob, "auto_sync.lock")

    def test_spawns_one_detached_sync_after_an_ok_result(self):
        self.auto()
        (cmd,) = self.calls
        self.assertEqual(cmd[0], sys.executable)
        self.assertEqual(os.path.basename(cmd[1]), "day.py")
        self.assertTrue(os.path.isfile(cmd[1]))
        self.assertEqual(cmd[2:], ["sync"])
        with open(self.lock_path()) as f:
            self.assertEqual(f.read(), "4242")

    def test_state_and_every_action_spawn(self):
        for argv in [("state",)] + [(name,) for name in day_core.ACTIONS]:
            self.release_all()
            self.auto(argv=argv)
        self.assertEqual(len(self.calls), 1 + len(day_core.ACTIONS))

    def test_no_spawn_on_failure_unknown_command_or_empty_argv(self):
        self.auto(out={"ok": False, "error": "x"})
        self.auto(argv=("state",), out={"ok": False})
        self.auto(argv=("sync",))
        self.auto(argv=("nope",))
        self.auto(argv=())
        self.auto(out="not a dict")
        self.assertEqual(self.calls, [])

    def test_no_spawn_under_any_guard_variable(self):
        for key in ("DAY_FAKE_NOW", "VERTICALSHELL_DAY_NO_SYNC", "VERTICALSHELL_DAY_DIR"):
            self.auto(env={key: "1"})
        self.assertEqual(self.calls, [])
        self.assertFalse(os.path.exists(self.lock_path()))  # the guards run before anything is touched

    def test_at_most_one_detached_sync_at_a_time(self):
        self.auto()
        self.auto()
        self.auto(argv=("state",))
        self.assertEqual(len(self.calls), 1)
        self.release_all()  # the child exited: its flock is gone with it
        self.auto()
        self.assertEqual(len(self.calls), 2)

    def test_recent_failure_marker_blocks_spawn_and_old_one_does_not(self):
        with open(os.path.join(self.ob, "sync_fail"), "w") as f:
            f.write(str(time.time()))
        self.auto()
        self.assertEqual(self.calls, [])
        with open(os.path.join(self.ob, "sync_fail"), "w") as f:
            f.write(str(time.time() - day_sync.BACKOFF_S - 1))
        self.auto()
        self.assertEqual(len(self.calls), 1)

    def test_garbage_failure_marker_is_ignored(self):
        with open(os.path.join(self.ob, "sync_fail"), "w") as f:
            f.write("not a number")
        self.auto()
        self.assertEqual(len(self.calls), 1)

    def test_failing_spawn_is_swallowed_and_releases_the_lock(self):
        def boom(cmd, fd):
            raise OSError("fork failed")

        self.assertIsNone(day_sync.auto_sync(["state"], {"ok": True}, env={}, spawn=boom))
        self.auto()  # the lock was not left held
        self.assertEqual(len(self.calls), 1)

    def test_default_spawn_is_fully_detached_with_same_env(self):
        with mock.patch.object(day_sync.subprocess, "Popen") as popen:
            popen.return_value.pid = 99
            pid = day_sync._spawn(["py", "day.py", "sync"], 7)
        self.assertEqual(pid, 99)
        (cmd,), kw = popen.call_args
        self.assertEqual(cmd, ["py", "day.py", "sync"])
        self.assertIs(kw["start_new_session"], True)
        self.assertIs(kw["close_fds"], True)
        for stream in ("stdin", "stdout", "stderr"):
            self.assertEqual(kw[stream], day_sync.subprocess.DEVNULL, stream)
        self.assertEqual(kw["pass_fds"], (7,))
        self.assertNotIn("env", kw)  # inherits the caller's environment
        self.assertNotIn("cwd", kw)

    def test_auto_sync_returns_without_waiting_for_the_child(self):
        # nothing in the parent path may call sync_all/flush: the work belongs to the child
        with mock.patch.object(day_sync, "sync_all") as sync_all, mock.patch.object(day_sync, "flush_habits") as fh:
            self.auto()
        self.assertEqual((sync_all.call_count, fh.call_count), (0, 0))

    def hold_lock_like_a_child(self, pid, age_s):
        fd = os.open(self.lock_path(), os.O_CREAT | os.O_RDWR, 0o600)
        day_sync.fcntl.flock(fd, day_sync.fcntl.LOCK_EX)
        os.write(fd, str(pid).encode())
        old = time.time() - age_s
        os.utime(self.lock_path(), (old, old))
        self.held.append(fd)

    def fake_proc(self, pid, argv):
        """A fake /proc root holding <pid>/cmdline (NUL separated, like the real one). argv None: no such pid."""
        root = os.path.join(self.dir, "proc")
        if argv is not None:
            os.makedirs(os.path.join(root, str(pid)), exist_ok=True)
            with open(os.path.join(root, str(pid), "cmdline"), "wb") as f:
                f.write(b"\0".join(a.encode() for a in argv) + b"\0")
        os.makedirs(root, exist_ok=True)
        return root

    def stale_kill(self, pid, argv, pgid=None, getpgid_raises=None):
        """Run auto() against a wedged holder with an injected /proc and getpgid. Returns the killpg mock."""
        self.hold_lock_like_a_child(pid, day_sync.STALE_LOCK_S + 5)
        getpgid = mock.Mock(return_value=pid if pgid is None else pgid, side_effect=getpgid_raises)
        with mock.patch.object(day_sync, "PROC_ROOT", self.fake_proc(pid, argv)), \
                mock.patch.object(day_sync.os, "getpgid", getpgid), \
                mock.patch.object(day_sync.os, "killpg") as killpg:
            self.auto()
        self.assertEqual(self.calls, [])  # never spawned over a held lock
        return killpg

    SYNC_ARGV = ["/usr/bin/python3", "/home/v/.config/quickshell/verticalshell/scripts/day/day.py", "sync"]

    def test_stale_holder_is_killed_not_respawned_over(self):
        killpg = self.stale_kill(4321, self.SYNC_ARGV)
        killpg.assert_called_once_with(4321, day_sync.signal.SIGKILL)

    def test_stale_holder_not_a_group_leader_is_not_killed(self):
        # a recycled pid that is a plain member of some other process group
        self.assertEqual(self.stale_kill(4321, self.SYNC_ARGV, pgid=999).call_count, 0)

    def test_stale_holder_pid_that_no_longer_exists_is_not_killed(self):
        killpg = self.stale_kill(4321, None, getpgid_raises=ProcessLookupError())
        self.assertEqual(killpg.call_count, 0)

    def test_stale_holder_with_unrelated_cmdline_is_not_killed(self):
        for argv in (["/usr/bin/firefox"], ["python3", "/x/day.py", "state"], ["python3", "/x/other.py", "sync"],
                     ["python3", "sync"], []):
            self.release_all()
            self.assertEqual(self.stale_kill(4321, argv).call_count, 0, argv)

    def test_stale_holder_cmdline_unreadable_is_not_killed(self):
        # pid exists and leads a group but /proc/<pid>/cmdline is missing
        killpg = self.stale_kill(4321, None)  # no cmdline file; getpgid still answers
        self.assertEqual(killpg.call_count, 0)

    def test_pid_one_and_junk_are_never_killed(self):
        for pid in (1, 0, -5):
            self.release_all()
            self.assertEqual(self.stale_kill(pid, self.SYNC_ARGV).call_count, 0, pid)

    def test_fresh_holder_is_left_alone(self):
        self.hold_lock_like_a_child(4321, 1)
        with mock.patch.object(day_sync.os, "killpg") as killpg:
            self.auto()
        self.assertEqual(killpg.call_count, 0)
        self.assertEqual(self.calls, [])

    def test_stale_lock_with_unreadable_pid_kills_nothing(self):
        self.hold_lock_like_a_child("junk", day_sync.STALE_LOCK_S + 5)
        with mock.patch.object(day_sync.os, "killpg") as killpg:
            self.auto()
        self.assertEqual(killpg.call_count, 0)


NOW = datetime(2026, 11, 15, 10, 0, tzinfo=day_core.TZ)


class SyncNeededTests(SyncTestCase):
    """S5: the detached auto-sync is spawned only when it has something to do."""

    def settle(self, now=NOW):
        """Everything delivered: copy state and config once, as a good sync would."""
        os.makedirs(os.path.dirname(day_core.CONFIG_PATH), exist_ok=True)
        with open(day_core.CONFIG_PATH, "w") as f:
            f.write('{"phases": []}')
        day_sync.copy_state(run=FakeRun(), clock=lambda: now)

    def needed(self, now=NOW + timedelta(seconds=5)):
        return day_sync.sync_needed(clock=lambda: now)

    def test_fresh_install_needs_a_sync(self):
        self.assertTrue(self.needed())  # nothing was ever uploaded: the heartbeat is due

    def test_settled_and_empty_needs_nothing(self):
        self.settle()
        self.assertFalse(self.needed())
        self.assertFalse(self.needed(NOW + timedelta(seconds=day_sync.HEARTBEAT_S - 1)))

    def test_heartbeat_due_needs_a_sync(self):
        self.settle()
        self.assertTrue(self.needed(NOW + timedelta(seconds=day_sync.HEARTBEAT_S)))

    def test_queued_habit_write_needs_a_sync(self):
        self.settle()
        self.write_outbox([entry(1)])
        self.assertTrue(self.needed())

    def test_blank_or_empty_outbox_file_needs_nothing(self):
        self.settle()
        self.write_outbox(["", "  "])
        self.assertFalse(self.needed())

    def test_unsent_events_need_a_sync_and_sent_ones_do_not(self):
        self.settle()
        path = os.path.join(self.ob, "events.jsonl")
        line = json.dumps({"t": NOW.isoformat(), "kind": "tick"}) + "\n"
        with open(path, "w") as f:
            f.write(line)
        self.assertTrue(self.needed())
        with open(os.path.join(self.ob, "events.offset"), "w") as f:
            f.write(str(len(line)))
        self.assertFalse(self.needed())
        with open(path, "a") as f:
            f.write(line)
        self.assertTrue(self.needed())

    def test_corrupt_offset_counts_as_pending(self):
        self.settle()
        with open(os.path.join(self.ob, "events.jsonl"), "w") as f:
            f.write("{}\n")
        with open(os.path.join(self.ob, "events.offset"), "w") as f:
            f.write("junk")
        self.assertTrue(self.needed())

    def test_changed_state_needs_a_sync(self):
        self.settle()
        day_core.save_state(day_core.DayState(day="2026-11-15", ticks={"brush": NOW.isoformat()}))
        self.assertTrue(self.needed())
        day_sync.copy_state(run=FakeRun(), clock=lambda: NOW)
        self.assertFalse(self.needed())

    def test_changed_config_needs_a_sync(self):
        self.settle()
        with open(day_core.CONFIG_PATH, "w") as f:
            f.write('{"phases": [1]}')
        self.assertTrue(self.needed())

    def test_disabled_flag_change_needs_a_sync(self):
        self.settle()
        with open(os.path.join(self.dir, "DISABLE"), "w") as f:
            f.write("")
        self.assertTrue(self.needed())

    def test_corrupt_bookkeeping_needs_a_sync(self):
        self.settle()
        with open(os.path.join(self.ob, "lab_copy.json"), "w") as f:
            f.write("not json")
        self.assertTrue(self.needed())

    def test_bad_lab_dir_fails_open_so_the_error_is_reported(self):
        os.environ["VERTICALSHELL_DAY_LAB_DIR"] = "../x"
        self.assertTrue(self.needed())

    def test_sync_needed_writes_nothing(self):
        self.settle()
        before = sorted(os.listdir(self.ob))
        self.needed()
        self.assertEqual(sorted(os.listdir(self.ob)), before)


class AutoSyncSkipsWhenIdleTests(SyncTestCase):
    spawn = DetachedSyncTests.spawn
    release_all = DetachedSyncTests.release_all
    auto = DetachedSyncTests.auto
    lock_path = DetachedSyncTests.lock_path

    def setUp(self):
        super().setUp()
        self.calls = []
        self.held = []
        self.addCleanup(self.release_all)

    def test_nothing_pending_means_no_spawn_and_no_lock_file(self):
        with mock.patch.object(day_sync, "sync_needed", return_value=False):
            self.auto()
        self.assertEqual(self.calls, [])
        self.assertFalse(os.path.exists(self.lock_path()))

    def test_something_pending_spawns(self):
        with mock.patch.object(day_sync, "sync_needed", return_value=True):
            self.auto()
        self.assertEqual(len(self.calls), 1)

    def test_a_crashing_check_does_not_block_the_sync(self):
        with mock.patch.object(day_sync, "sync_needed", side_effect=RuntimeError("x")):
            self.auto()
        self.assertEqual(len(self.calls), 1)

    def test_settled_dir_skips_end_to_end(self):
        os.makedirs(os.path.dirname(day_core.CONFIG_PATH), exist_ok=True)
        with open(day_core.CONFIG_PATH, "w") as f:
            f.write("{}")
        day_sync.copy_state(run=FakeRun())  # real clock: heartbeat just sent
        self.auto()
        self.assertEqual(self.calls, [])
        self.write_outbox([entry(1)])
        self.auto()
        self.assertEqual(len(self.calls), 1)


class SyncMarkerTests(SyncTestCase):
    def marker(self):
        return os.path.join(self.ob, "sync_fail")

    def test_failed_sync_writes_the_backoff_marker_and_good_one_clears_it(self):
        with mock.patch.object(day_sync, "sync_all", return_value={"ok": False, "habits": {"error": "x"}}):
            day_sync.cmd_sync(env={})
        self.assertTrue(os.path.exists(self.marker()))
        self.assertLess(time.time() - float(slurp(self.marker())), 5)
        with mock.patch.object(day_sync, "sync_all", return_value={"ok": True}):
            day_sync.cmd_sync(env={})
        self.assertFalse(os.path.exists(self.marker()))

    def test_explicit_sync_ignores_backoff(self):
        with open(self.marker(), "w") as f:
            f.write(str(time.time()))
        with mock.patch.object(day_sync, "sync_all", return_value={"ok": True}) as sync_all:
            day_sync.cmd_sync(env={})
        self.assertEqual(sync_all.call_count, 1)

    def test_refused_fake_sync_leaves_the_marker_alone(self):
        day_sync.cmd_sync(env={"DAY_FAKE_NOW": "2026-11-15T10:00:00"})
        self.assertFalse(os.path.exists(self.marker()))

    def test_child_sync_does_not_spawn_again(self):
        # the detached child is plain `sync`; running it must never reach the auto-spawn path
        with mock.patch.object(day_sync, "_spawn") as spawn, \
                mock.patch.object(day_sync, "sync_all", return_value={"ok": True}):
            day_sync.cmd_sync(env={})
        self.assertEqual(spawn.call_count, 0)


class OutboxLockTests(SyncTestCase):

    def test_enqueue_habit_takes_the_append_lock(self):
        # enqueue must not interleave with a rewrite: hold the lock in a thread-free way by patching
        calls = []
        real = day_sync.append_lock

        @contextlib.contextmanager
        def spy():
            calls.append("lock")
            with real():
                yield

        with mock.patch.object(day_sync, "append_lock", spy):
            day_core.enqueue_habit(day_core.day_key(day_core._now()), "h_7", "done")
        self.assertEqual(calls, ["lock"])
        with open(os.path.join(self.ob, "habits.jsonl")) as f:
            self.assertEqual(len(f.read().splitlines()), 1)


if __name__ == "__main__":
    unittest.main()
