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
