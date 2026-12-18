# tests/mac-watch/test_mac_watch.py — unit tests for scripts/operator-local/mac-watch.py.
# Everything outside the process (curl, notify, clock, the state dir) is a fake or a temp dir.
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "..", "scripts", "operator-local", "mac-watch.py")
spec = importlib.util.spec_from_file_location("mac_watch", SCRIPT)
mw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mw)

NOW = 1_800_000_000


def iso(epoch):
    import time
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(epoch))


def fetched(doc=None, http=200, raw=None):
    body = raw if raw is not None else json.dumps(doc).encode()
    return {"ok": True, "http": http, "body": body}


NET_FAIL = {"ok": False, "http": 0, "body": b""}


def no_reference():
    raise AssertionError("the reference page must not be fetched")


def state(status="ok", failures=0, first=None, last=None, reason=None):
    return {"status": status, "consecutive_failures": failures, "first_failed_at": first,
            "last_failed_at": last, "reason": reason}


class Judge(unittest.TestCase):
    def judged(self, doc, now=NOW):
        return mw.judge(fetched(doc), now, no_reference)

    # 1 boundaries
    def test_age_boundary(self):
        self.assertEqual(self.judged({"observedAt": iso(NOW - 3600)})["status"], "ok")
        self.assertEqual(self.judged({"observedAt": iso(NOW - 3601)})["status"], "bad")

    def test_future_boundary(self):
        self.assertEqual(self.judged({"observedAt": iso(NOW + 300)})["status"], "ok")
        v = self.judged({"observedAt": iso(NOW + 301)})
        self.assertEqual((v["status"], v["reason"]), ("bad", "observed_future"))

    def test_renewal_window_boundaries(self):
        end = NOW + 10000
        doc = {"observedAt": iso(NOW - 7200), "endTime": end}
        for now_offset, want in ((-1801, "bad"), (-1800, "unknown"), (21600, "unknown"), (21601, "bad")):
            now = end + now_offset
            doc["observedAt"] = iso(now - 7200)
            self.assertEqual(self.judged(doc, now)["status"], want, now_offset)

    # 2 endTime that is not a real integer never makes an exception
    def test_bad_endtime_is_not_an_exception(self):
        for end in ("1800000000", None, True, False, 1.5e9, [NOW], {}):
            doc = {"observedAt": iso(NOW - 7200), "endTime": end}
            self.assertEqual(self.judged(doc)["status"], "bad", repr(end))
        self.assertEqual(self.judged({"observedAt": iso(NOW - 7200)})["status"], "bad")

    def test_bool_endtime_never_opens_the_window(self):
        # True is an int in Python; with a tiny `now` it would fall inside "end-1800 .. end+21600".
        self.assertFalse(mw.in_renewal_window(True, 1))
        self.assertFalse(mw.in_renewal_window(False, 1))
        self.assertTrue(mw.in_renewal_window(1000, 1000))

    def test_observed_at_must_be_the_exact_zulu_form(self):
        for text in ("2026-1-5T1:2:3Z", "2026-12-16 10:00:00Z", "2026-12-16T10:00:00z", " 2026-12-16T10:00:00Z", 1800000000, True):
            self.assertIsNone(mw.parse_observed_at(text), repr(text))
        self.assertEqual(mw.parse_observed_at("2026-12-16T10:00:00Z"), 1797415200)

    # 3 network failure
    def test_network_failure_with_live_line_is_bad(self):
        v = mw.judge(NET_FAIL, NOW, lambda: True)
        self.assertEqual((v["status"], v["reason"]), ("bad", "network_error"))

    def test_network_failure_offline_is_unknown(self):
        self.assertEqual(mw.judge(NET_FAIL, NOW, lambda: False)["status"], "unknown")

    def test_reference_not_fetched_on_success(self):
        mw.judge(fetched({"observedAt": iso(NOW)}), NOW, no_reference)
        mw.judge(fetched(None, http=500), NOW, no_reference)

    def test_reference_alive_needs_200_and_token(self):
        def ref(result):
            return mw.reference_is_alive(lambda url: result)
        self.assertTrue(ref({"ok": True, "http": 200, "body": b"<BODY>Success</BODY>"}))
        self.assertFalse(ref(NET_FAIL))
        self.assertFalse(ref({"ok": True, "http": 200, "body": b"login portal"}))
        self.assertFalse(ref({"ok": True, "http": 302, "body": b"Success"}))

    # 4 reachable but wrong
    def test_http_and_shape_failures_are_bad(self):
        for result, reason in (
            (fetched(None, http=500, raw=b"{}"), "http_status"),
            (fetched(None, http=404, raw=b"{}"), "http_status"),
            (fetched(None, raw=b"<html>"), "not_json"),
            (fetched(None, raw=b"\xff\xfe"), "not_json"),
            (fetched([1, 2]), "not_object"),
            (fetched({"phase": 1}), "observed_missing"),
            (fetched({"observedAt": "yesterday"}), "observed_unreadable"),
            (fetched({"observedAt": "2026-12-16T10:00:00"}), "observed_unreadable"),
            (fetched({"observedAt": "2026-12-16T10:00:00+09:00"}), "observed_unreadable"),
            (fetched({"observedAt": "2026-13-45T10:00:00Z"}), "observed_unreadable"),
            (fetched({"observedAt": None}), "observed_unreadable"),
        ):
            v = mw.judge(result, NOW, no_reference)
            self.assertEqual((v["status"], v["reason"]), ("bad", reason), reason)


class Advance(unittest.TestCase):
    BAD = {"status": "bad", "reason": "stale", "observed_epoch": None}
    OK = {"status": "ok", "reason": None, "observed_epoch": NOW}
    UNKNOWN = {"status": "unknown", "reason": "offline", "observed_epoch": None}

    def step(self, st, verdict, now, delivered=True):
        ok_state, failed_state, kind = mw.advance(st, verdict, now)
        return (ok_state if delivered or not kind else failed_state), kind

    # 5 how often it speaks
    def test_one_two_three_then_recovery(self):
        st, kind = self.step(state(), self.BAD, NOW)
        self.assertIsNone(kind)
        st, kind = self.step(st, self.BAD, NOW + 900)
        self.assertEqual(kind, "alert")
        self.assertEqual(st["status"], "alerting")
        st, kind = self.step(st, self.BAD, NOW + 1800)
        self.assertIsNone(kind)
        st, kind = self.step(st, self.BAD, NOW + 2700)
        self.assertIsNone(kind)
        st, kind = self.step(st, self.OK, NOW + 3600)
        self.assertEqual(kind, "recover")
        self.assertEqual(st, state())

    def test_single_failure_then_ok_is_silent(self):
        st, _ = self.step(state(), self.BAD, NOW)
        st, kind = self.step(st, self.OK, NOW + 900)
        self.assertIsNone(kind)
        self.assertEqual(st, state())

    # 6 the gap that still counts as "in a row"
    def test_gap_boundary(self):
        first, _ = self.step(state(), self.BAD, NOW)
        _, kind = self.step(first, self.BAD, NOW + 2400)
        self.assertEqual(kind, "alert")
        st, kind = self.step(first, self.BAD, NOW + 2401)
        self.assertIsNone(kind)
        self.assertEqual((st["consecutive_failures"], st["first_failed_at"]), (1, NOW + 2401))

    # 7 unknown changes nothing
    def test_unknown_changes_nothing(self):
        for st in (state(), state("ok", 1, NOW, NOW, "stale"), state("alerting", 3, NOW, NOW + 100, "stale")):
            new, kind = self.step(st, self.UNKNOWN, NOW + 500)
            self.assertEqual(new, st)
            self.assertIsNone(kind)

    # 8 a failed delivery keeps the next run trying
    def test_failed_alert_is_retried_next_run(self):
        st, kind = self.step(state("ok", 1, NOW, NOW, "stale"), self.BAD, NOW + 900, delivered=False)
        self.assertEqual(kind, "alert")
        self.assertEqual((st["status"], st["consecutive_failures"]), ("ok", 2))
        st, kind = self.step(st, self.BAD, NOW + 1800)
        self.assertEqual(kind, "alert")

    def test_failed_recovery_is_retried_next_run(self):
        alerting = state("alerting", 4, NOW, NOW + 2700, "stale")
        st, kind = self.step(alerting, self.OK, NOW + 3600, delivered=False)
        self.assertEqual((kind, st["status"]), ("recover", "alerting"))
        st, kind = self.step(st, self.OK, NOW + 4500)
        self.assertEqual(kind, "recover")

    def test_notice_texts(self):
        before = state("alerting", 3, NOW, NOW, "stale")
        title, body = mw.build_notice("recover", before, state(), self.OK, NOW + 1800)
        self.assertIn("戻りました", title)
        self.assertIn("約 30 分", body)
        after = state("alerting", 2, NOW, NOW, "stale")
        title, body = mw.build_notice("alert", state(), after, {"reason": "stale", "observed_epoch": NOW - 7200}, NOW)
        self.assertIn("【高】", title)
        self.assertIn("見る順", body)
        self.assertIn("JST", body)


class Fetch(unittest.TestCase):
    def runner(self, stdout, rc=0):
        calls = []

        def run(cmd, **kwargs):
            calls.append(cmd)
            return subprocess.CompletedProcess(cmd, rc, stdout=stdout, stderr=b"")
        return run, calls

    def test_parse_and_command_shape(self):
        run, calls = self.runner(b'{"a":1}\n200')
        out = mw.fetch("https://example.invalid/x", run)
        self.assertEqual(out, {"ok": True, "http": 200, "body": b'{"a":1}'})
        cmd = calls[0]
        self.assertEqual(cmd[0], "/usr/bin/curl")
        for needed in ("-sS", "--max-time", "20", "--max-filesize", "1048576"):
            self.assertIn(needed, cmd)
        self.assertNotIn("-L", cmd)
        self.assertNotIn("--location", cmd)

    def test_failures(self):
        self.assertFalse(mw.fetch("u", self.runner(b"", rc=28)[0])["ok"])
        self.assertFalse(mw.fetch("u", self.runner(b"\n000")[0])["ok"])
        self.assertFalse(mw.fetch("u", self.runner(b"garbage")[0])["ok"])

        def boom(cmd, **kwargs):
            raise OSError("no curl")
        self.assertFalse(mw.fetch("u", boom)["ok"])
        self.assertEqual(mw.fetch("u", self.runner(b"x\n302")[0])["http"], 302)


class Sender(unittest.TestCase):
    def send(self, stdout=b'{"ok":true,"sent":true}', rc=0, exc=None):
        seen = {}

        def run(cmd, **kwargs):
            seen["cmd"], seen["kwargs"] = cmd, kwargs
            if exc:
                raise exc
            return subprocess.CompletedProcess(cmd, rc, stdout=stdout, stderr=b"")
        return mw.send_notice("/x/notify", "T", "B", run), seen

    def test_success_and_call_shape(self):
        ok, seen = self.send()
        self.assertTrue(ok)
        self.assertEqual(seen["cmd"], [sys.executable, "-I", "/x/notify", "send"])
        self.assertEqual(json.loads(seen["kwargs"]["input"]), {"project": "Metal", "title": "T", "body": "B"})
        self.assertEqual(seen["kwargs"]["timeout"], 180)

    def test_every_other_outcome_is_failure(self):
        for kwargs in ({"rc": 1}, {"stdout": b'{"ok":false,"sent":false}'}, {"stdout": b'{"ok":true,"sent":false}'},
                       {"stdout": b'{"ok":false,"sent":true}'}, {"stdout": b"not json"}, {"stdout": b"[]"},
                       {"stdout": b'{"ok":"yes","sent":"yes"}'},
                       {"rc": 1, "stdout": b'{"ok":true,"sent":true}'},
                       {"exc": subprocess.TimeoutExpired("x", 180)}, {"exc": FileNotFoundError()}):
            self.assertFalse(self.send(**kwargs)[0], kwargs)


class RunOnce(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp(prefix="mac-watch-test.")
        self.state_dir = os.path.join(self.root, "state")
        self.sent = []
        self.deliver = True

    def tearDown(self):
        shutil.rmtree(self.root, ignore_errors=True)

    def sender(self, cli, title, body):
        self.sent.append(title)
        return self.deliver

    def run_at(self, now, result, live=True, reference=lambda: True):
        return mw.run_once(now=now, live=live, state_dir=self.state_dir, notify_cli="/x/notify",
                           fetcher=lambda url: result, sender=self.sender, reference=reference)

    def saved(self):
        with open(os.path.join(self.state_dir, "state.json")) as handle:
            return json.load(handle)

    STALE = fetched({"observedAt": "2020-01-01T00:00:00Z"})
    FRESH = None  # built per call

    def fresh(self, now):
        return fetched({"observedAt": iso(now)})

    def test_flow_end_to_end(self):
        self.assertEqual(self.run_at(NOW, self.STALE), 0)
        self.assertEqual(self.sent, [])
        self.assertEqual(self.run_at(NOW + 900, self.STALE), 0)
        self.assertEqual(len(self.sent), 1)
        self.assertIn("止まっています", self.sent[0])
        self.assertEqual(self.saved()["status"], "alerting")
        self.run_at(NOW + 1800, self.STALE)
        self.assertEqual(len(self.sent), 1)
        self.run_at(NOW + 2700, self.fresh(NOW + 2700))
        self.assertEqual(len(self.sent), 2)
        self.assertIn("戻りました", self.sent[1])
        self.assertEqual(self.saved()["status"], "ok")
        self.assertEqual(oct(os.stat(self.state_dir).st_mode & 0o777), "0o700")
        self.assertEqual(oct(os.stat(os.path.join(self.state_dir, "state.json")).st_mode & 0o777), "0o600")

    # 8
    def test_failed_delivery_exits_6_and_retries(self):
        self.run_at(NOW, self.STALE)
        self.deliver = False
        self.assertEqual(self.run_at(NOW + 900, self.STALE), 6)
        self.assertEqual(self.saved()["status"], "ok")
        self.assertEqual(self.saved()["consecutive_failures"], 2)
        self.assertEqual(self.run_at(NOW + 1800, self.STALE), 6)
        self.assertEqual(len(self.sent), 2)
        self.deliver = True
        self.assertEqual(self.run_at(NOW + 2700, self.STALE), 0)
        self.assertEqual(self.saved()["status"], "alerting")
        self.deliver = False
        self.assertEqual(self.run_at(NOW + 3600, self.fresh(NOW + 3600)), 6)
        self.assertEqual(self.saved()["status"], "alerting")
        self.deliver = True
        self.assertEqual(self.run_at(NOW + 4500, self.fresh(NOW + 4500)), 0)
        self.assertEqual(self.saved()["status"], "ok")
        self.assertEqual(len(self.sent), 5)

    # 9
    def test_unwritable_temp_state_sends_nothing_and_exits_7(self):
        self.run_at(NOW, self.STALE)
        os.makedirs(os.path.join(self.state_dir, "state.json.tmp"))
        self.assertEqual(self.run_at(NOW + 900, self.STALE), 7)
        self.assertEqual(self.sent, [])
        self.assertEqual(self.saved()["consecutive_failures"], 1)

    def test_unwritable_temp_state_and_unwritable_log_still_exit_7(self):
        # Disk full / dir not writable: neither the temp state nor the log line can be written.
        os.makedirs(os.path.join(self.state_dir, "state.json.tmp"))
        os.makedirs(os.path.join(self.state_dir, "watch.log"))
        self.assertEqual(self.run_at(NOW, self.STALE), 7)
        self.assertEqual(self.sent, [])

    def test_unusable_state_dir_exits_7(self):
        with open(self.state_dir, "w") as handle:
            handle.write("a file where the dir should be")
        self.assertEqual(self.run_at(NOW, self.STALE), 7)
        self.assertEqual(self.sent, [])

    # 10
    def test_broken_state_files_restart_clean(self):
        os.makedirs(self.state_dir)
        for content in ("", "{not json", "[]", '{"status":"alerting"}',
                        json.dumps(dict(state(), extra=1)), json.dumps(state("weird")),
                        json.dumps(state("ok", -1)), json.dumps(state("ok", True))):
            with open(os.path.join(self.state_dir, "state.json"), "w") as handle:
                handle.write(content)
            self.sent.clear()
            self.assertEqual(self.run_at(NOW, self.STALE), 0, content)
            self.assertEqual(self.sent, [], content)
            self.assertEqual(self.saved()["consecutive_failures"], 1, content)
        with open(os.path.join(self.state_dir, "watch.log")) as handle:
            self.assertIn("note=state_reset", handle.read())

    # 11 (function level; the env wiring is in Main below)
    def test_not_live_does_nothing(self):
        self.assertEqual(self.run_at(NOW, self.STALE, live=False), 0)
        self.assertEqual(self.run_at(NOW + 900, self.STALE, live=False), 0)
        self.assertEqual(self.sent, [])
        self.assertFalse(os.path.exists(self.state_dir))

    # 12
    def test_log_does_not_grow_past_cap(self):
        for index in range(8000):
            self.run_at(NOW + index, self.fresh(NOW + index))
        log = os.path.join(self.state_dir, "watch.log")
        self.assertLessEqual(os.path.getsize(log), mw.LOG_MAX_BYTES + 512)
        self.assertTrue(os.path.exists(log + ".1"))
        self.assertFalse(os.path.exists(log + ".2"))
        self.assertLessEqual(os.path.getsize(log + ".1"), mw.LOG_MAX_BYTES + 512)

    def test_log_keeps_exactly_one_old_generation(self):
        with mock.patch.object(mw, "LOG_MAX_BYTES", 4096):
            for index in range(2000):
                self.run_at(NOW + index, self.fresh(NOW + index))
        log = os.path.join(self.state_dir, "watch.log")
        self.assertTrue(os.path.exists(log + ".1"))
        self.assertFalse(os.path.exists(log + ".2"))

    def test_one_line_per_run(self):
        self.run_at(NOW, self.STALE)
        with open(os.path.join(self.state_dir, "watch.log")) as handle:
            lines = handle.read().splitlines()
        self.assertEqual(len(lines), 1)
        self.assertIn("result=bad", lines[0])
        self.assertIn("reason=stale", lines[0])

    def test_unknown_run_leaves_state_alone(self):
        self.run_at(NOW, self.STALE)
        before = self.saved()
        self.assertEqual(self.run_at(NOW + 900, NET_FAIL, reference=lambda: False), 0)
        self.assertEqual(self.saved(), before)
        self.assertEqual(self.sent, [])


class Hardened(unittest.TestCase):
    """Any fetched body and any state.json content ends in ok / bad / unknown or a state reset:
    no exception, exit 0, and the second bad run in a row sends exactly one notice (design chapter 5)."""

    OLD = b'"observedAt":"2020-01-01T00:00:00Z"'
    BAD_BODIES = {
        "empty": b"",
        "truncated json": b'{"observedAt":"2020-01-01T00:00:00Z"',
        "deep array": b"[" * 200000,
        "deep object": b'{"a":' * 100000,
        "far future observedAt": b'{"observedAt":"9999-12-31T23:59:59Z"}',
        "year 1 observedAt": b'{"observedAt":"0001-01-01T00:00:00Z"}',
        "year 0 observedAt": b'{"observedAt":"0000-01-01T00:00:00Z"}',
        "array observedAt": b'{"observedAt":["2020-01-01T00:00:00Z"]}',
        "lone surrogate observedAt": b'{"observedAt":"\\ud800"}',
        "trailing newline observedAt": b'{"observedAt":"2020-01-01T00:00:00Z\\n"}',
        "5000 digit integer": b'{' + OLD + b',"x":' + b"9" * 5000 + b"}",
        "NaN": b'{' + OLD + b',"x":NaN}',
        "1e400": b'{' + OLD + b',"x":1e400}',
        "huge endTime": b'{' + OLD + b',"endTime":' + b"9" * 400 + b"}",
    }

    def setUp(self):
        self.root = tempfile.mkdtemp(prefix="mac-watch-test.")
        self.state_dir = os.path.join(self.root, "state")
        self.addCleanup(shutil.rmtree, self.root, True)

    def series(self, body, state_bytes=None, runs=8):
        """Run `runs` looks 900 s apart. -> (exit codes, notices sent so far after each run, log lines)."""
        if state_bytes is not None:
            os.makedirs(self.state_dir)
            with open(os.path.join(self.state_dir, "state.json"), "wb") as handle:
                handle.write(state_bytes)
        sent, codes, sent_after = [], [], []
        for index in range(runs):
            codes.append(mw.run_once(
                now=NOW + 900 * index, live=True, state_dir=self.state_dir, notify_cli="/x/notify",
                fetcher=lambda url: {"ok": True, "http": 200, "body": body},
                sender=lambda cli, title, text: sent.append((title, text)) or True))
            sent_after.append(len(sent))
        with open(os.path.join(self.state_dir, "watch.log"), encoding="utf-8") as handle:
            return codes, sent_after, handle.read().splitlines(), sent

    def assert_one_notice_on_second_run(self, codes, sent_after, label):
        self.assertEqual(codes, [0] * 8, label)
        self.assertEqual(sent_after, [0, 1, 1, 1, 1, 1, 1, 1], label)

    def test_every_bad_body_ends_in_one_notice_on_the_second_run(self):
        for label, body in self.BAD_BODIES.items():
            shutil.rmtree(self.state_dir, ignore_errors=True)
            codes, sent_after, _, _ = self.series(body)
            self.assert_one_notice_on_second_run(codes, sent_after, label)

    @staticmethod
    def state_text(count="1", first="1799999100", last="1799999100"):
        return ('{"status":"ok","consecutive_failures":%s,"first_failed_at":%s,"last_failed_at":%s,'
                '"reason":"stale"}' % (count, first, last)).encode()

    def test_every_unusable_state_is_reset_and_the_next_run_sends_one_notice(self):
        stale = b"{" + self.OLD + b"}"
        big = "9" * 4300
        cases = {
            "deep nesting": b"[" * 200000,
            "first 10**18": self.state_text(first=str(10**18)),
            "first -10**18": self.state_text(first=str(-10**18)),
            "first 10**30": self.state_text(first=str(10**30)),
            "last 10**18": self.state_text(last=str(10**18)),
            "last -10**18": self.state_text(last=str(-10**18)),
            "last 10**30": self.state_text(last=str(10**30)),
            "count 10**7": self.state_text(count=str(10**7)),
            "count 4300 digits": self.state_text(count=big),
            "count NaN": self.state_text(count="NaN"),
            "first NaN": self.state_text(first="NaN"),
        }
        for label, content in cases.items():
            shutil.rmtree(self.state_dir, ignore_errors=True)
            codes, sent_after, log, _ = self.series(stale, content)
            self.assert_one_notice_on_second_run(codes, sent_after, label)
            self.assertIn("state_reset", log[0], label)
            self.assertNotIn("state_reset", log[1], label)

    def test_count_limit_boundary(self):
        for count, valid in ((mw.MAX_CONSECUTIVE_FAILURES, True), (mw.MAX_CONSECUTIVE_FAILURES + 1, False)):
            shutil.rmtree(self.state_dir, ignore_errors=True)
            os.makedirs(self.state_dir)
            with open(os.path.join(self.state_dir, "state.json"), "wb") as handle:
                handle.write(self.state_text(count=str(count)))
            loaded, note = mw.load_state(self.state_dir)
            self.assertEqual(note, None if valid else "state_reset", count)
            self.assertEqual(loaded["consecutive_failures"], count if valid else 0, count)
        self.assertEqual(mw.MAX_CONSECUTIVE_FAILURES, 1000000)

    def test_jst_datetime(self):
        self.assertEqual(mw.jst_datetime(NOW).year, 2027)
        for epoch in (10**18, -10**18, 10**30, 253402300800, -62135596800 - 86400 * 400, 10**5000):
            self.assertIsNone(mw.jst_datetime(epoch), epoch)
        self.assertEqual(mw.format_jst(10**18), mw.UNREADABLE_TIME_TEXT)
        self.assertIn("JST", mw.format_jst(NOW))

    def test_send_notice_with_deeply_nested_reply_is_false(self):
        def run(cmd, **kwargs):
            return subprocess.CompletedProcess(cmd, 0, stdout=b"[" * 200000, stderr=b"")
        self.assertFalse(mw.send_notice("/x/notify", "T", "B", run))

    def test_text_failure_still_sends_the_fallback_text(self):
        stale = b"{" + self.OLD + b"}"
        with mock.patch.object(mw, "build_notice", side_effect=ZeroDivisionError("boom")):
            codes, sent_after, log, sent = self.series(stale, runs=2)
        self.assertEqual((codes, sent_after), ([0, 0], [0, 1]))
        self.assertEqual(sent[0], (mw.TITLES["alert"], mw.FALLBACK_BODY["alert"]))
        self.assertIn("notice_text_error=ZeroDivisionError", log[1])
        self.assertNotIn("notice_text_error", log[0])

    def test_text_failure_on_recovery_sends_the_fallback_text(self):
        results = [{"ok": True, "http": 200, "body": b"{" + self.OLD + b"}"}] * 2
        results.append({"ok": True, "http": 200, "body": json.dumps({"observedAt": iso(NOW + 1800)}).encode()})
        sent, codes = [], []
        os.makedirs(self.state_dir)
        with mock.patch.object(mw, "build_notice", side_effect=ZeroDivisionError("boom")):
            for index, result in enumerate(results):
                codes.append(mw.run_once(
                    now=NOW + 900 * index, live=True, state_dir=self.state_dir, notify_cli="/x/notify",
                    fetcher=lambda url, result=result: result,
                    sender=lambda cli, title, text: sent.append((title, text)) or True))
        self.assertEqual(codes, [0, 0, 0])
        self.assertEqual(sent[1], (mw.TITLES["recover"], mw.FALLBACK_BODY["recover"]))
        with open(os.path.join(self.state_dir, "watch.log"), encoding="utf-8") as handle:
            lines = handle.read().splitlines()
        self.assertIn("notice_text_error=ZeroDivisionError", lines[2])
        self.assertIn("notice=recover_sent", lines[2])

    def test_text_failure_keeps_an_existing_note(self):
        os.makedirs(self.state_dir)
        with open(os.path.join(self.state_dir, "state.json"), "w") as handle:
            handle.write("{broken")
        results = []
        with mock.patch.object(mw, "build_notice", side_effect=KeyError("x")):
            for index in range(2):
                mw.run_once(now=NOW + 900 * index, live=True, state_dir=self.state_dir, notify_cli="/x/notify",
                            fetcher=lambda url: {"ok": True, "http": 200, "body": b"{" + self.OLD + b"}"},
                            sender=lambda cli, title, text: results.append(text) or True)
        with open(os.path.join(self.state_dir, "watch.log"), encoding="utf-8") as handle:
            lines = handle.read().splitlines()
        self.assertIn("state_reset", lines[0])
        self.assertNotIn("notice_text_error", lines[0])
        self.assertIn("notice_text_error=KeyError", lines[1])

    def test_normal_runs_never_write_the_text_error_word(self):
        _, _, log, _ = self.series(b"{" + self.OLD + b"}")
        self.assertEqual(len(log), 8)
        self.assertFalse([line for line in log if "notice_text_error" in line])

    def test_dry_run_shows_the_text_error_word_on_stderr(self):
        import io
        captured = io.StringIO()
        with mock.patch.object(mw, "build_notice", side_effect=ZeroDivisionError("boom")), \
                mock.patch.object(sys, "stderr", captured):
            mw.run_once(now=NOW, live=False, state_dir=self.state_dir, notify_cli="/x/notify",
                        fetcher=lambda url: {"ok": True, "http": 200, "body": b"x"},
                        sender=lambda *args: self.fail("dry run must not send"))
            # a dry run keeps no state, so every dry run is the first bad one: force a notice kind
            with mock.patch.object(mw, "advance", return_value=(mw.OK_STATE, mw.OK_STATE, "alert")):
                mw.run_once(now=NOW, live=False, state_dir=self.state_dir, notify_cli="/x/notify",
                            fetcher=lambda url: {"ok": True, "http": 200, "body": b"x"},
                            sender=lambda *args: self.fail("dry run must not send"))
        self.assertIn("notice_text_error=ZeroDivisionError", captured.getvalue())

    def test_fallback_texts_carry_no_values(self):
        self.assertEqual(set(mw.FALLBACK_BODY), {"alert", "recover"})
        for kind, text in mw.FALLBACK_BODY.items():
            self.assertNotIn("%", text, kind)
        self.assertIn("watch.log", mw.FALLBACK_BODY["alert"])
        self.assertIn(mw.LOOK_ORDER_LINE, mw.FALLBACK_BODY["alert"])
        self.assertIn(mw.LOOK_ORDER_LINE, mw.build_notice(
            "alert", state(), state("alerting", 2, NOW, NOW, "stale"), {"reason": "stale", "observed_epoch": None}, NOW)[1])


class Main(unittest.TestCase):
    """The env wiring of main(): only FY_LIVE=1 is live. HOME is a temp dir; nothing real is reached."""

    def setUp(self):
        self.home = tempfile.mkdtemp(prefix="mac-watch-home.")
        self.addCleanup(shutil.rmtree, self.home, True)

    def call(self, command, live_value):
        env = {"HOME": self.home}
        if live_value is not None:
            env["FY_LIVE"] = live_value
        sender = mock.Mock(return_value=True)
        stale = fetched({"observedAt": "2020-01-01T00:00:00Z"})
        with mock.patch.object(mw, "fetch", lambda url, runner=None: stale), \
                mock.patch.object(mw, "send_notice", sender):
            code = mw.main([command, "--notify-cli", "/x/notify"], env)
        return code, sender

    def state_dir(self):
        return os.path.join(self.home, mw.STATE_DIR_REL)

    def test_only_fy_live_1_is_live(self):
        for value in (None, "0", "", "yes", "true", "11"):
            for command in ("run", "test-notice"):
                code, sender = self.call(command, value)
                self.assertEqual(code, 0, (command, value))
                sender.assert_not_called()
                self.assertFalse(os.path.exists(self.state_dir()), (command, value))

    def test_live_test_notice_sends_and_logs(self):
        code, sender = self.call("test-notice", "1")
        self.assertEqual(code, 0)
        sender.assert_called_once()
        self.assertIn("試しの知らせ", sender.call_args[0][1])
        self.assertTrue(os.path.exists(os.path.join(self.state_dir(), "watch.log")))

    def test_live_run_writes_state_under_home(self):
        code, _ = self.call("run", "1")
        self.assertEqual(code, 0)
        self.assertTrue(os.path.exists(os.path.join(self.state_dir(), "state.json")))

    def test_usage_errors_exit_2(self):
        self.assertEqual(mw.main(["run"], {}), 2)
        self.assertEqual(mw.main(["bogus", "--notify-cli", "x"], {}), 2)

    def test_destinations_are_constants_not_arguments(self):
        with self.assertRaises(SystemExit) as caught:
            mw.parse_args(["run", "--notify-cli", "x", "--url", "http://elsewhere.invalid/"])
        self.assertNotEqual(caught.exception.code, 0)


if __name__ == "__main__":
    unittest.main()
