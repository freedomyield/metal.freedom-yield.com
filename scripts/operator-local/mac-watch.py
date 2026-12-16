#!/usr/bin/env python3
# scripts/operator-local/mac-watch.py — the Mac's last-net watch on the public validator feed.
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. Reads two public pages, sends one notice through the shared
#   notify CLI. No key, no broadcast, no AI call, no write outside its own state dir.
#
# MUST NOT BE RUN ON VALIDATOR HOST OR WEB HOST. Operator's local Mac only (launchd, every 15 min).
#
# Usage: mac-watch.py run         --notify-cli <path>   look once (alert / recovery notice if due)
#        mac-watch.py test-notice --notify-cli <path>   send one test notice
# Effect: GET the public /api/validator.json; judge freshness of "observedAt"; keep a small state file;
#   send a notice only when two checks in a row are bad (and once more on recovery).
#   Without FY_LIVE=1 nothing is sent, saved or logged: "DRY: would ..." goes to stderr.
# Exit: 0 looked (even if it saw a problem) / 1 unexpected error / 2 usage / 6 notice not delivered
#       / 7 state dir or temp state file not writable (nothing sent).
# Where to connect: install-mac-watch.sh puts a copy of this file under launchd.
# How to remove: install-mac-watch.sh --uninstall.

import argparse
import calendar
import datetime
import json
import logging
import logging.handlers
import os
import re
import subprocess
import sys
import time

# --- definition table (design 2026-12-16-uptime-move-design.md, chapter 7)
VALIDATOR_URL = "https://metal.freedom-yield.com/api/validator.json"
REFERENCE_URL = "http://captive.apple.com/hotspot-detect.html"
REFERENCE_TOKEN = "Success"
CURL_BIN = "/usr/bin/curl"
FETCH_TIMEOUT_SECONDS = 20
FETCH_MAX_BYTES = 1048576
NOTIFY_TIMEOUT_SECONDS = 180
STALE_AFTER_SECONDS = 3600
FUTURE_TOLERANCE_SECONDS = 300
RENEWAL_BEFORE_SECONDS = 1800
RENEWAL_AFTER_SECONDS = 21600
ALERT_AFTER_FAILURES = 2
CONSECUTIVE_MAX_GAP_SECONDS = 2400
LOG_MAX_BYTES = 262144
LOG_BACKUP_COUNT = 1
STATE_DIR_REL = ".local/state/metal.freedom-yield.com/mac-watch"
STATE_FILE_NAME = "state.json"
STATE_TMP_NAME = "state.json.tmp"
LOG_FILE_NAME = "watch.log"
NOTIFY_PROJECT = "Metal"
LIVE_ENV = "FY_LIVE"
OBSERVED_AT_FORM = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$")
JST = datetime.timezone(datetime.timedelta(hours=9))
JSON_ERRORS = (ValueError, RecursionError)  # json.loads/load on any bytes (UnicodeDecodeError is a ValueError)
MAX_CONSECUTIVE_FAILURES = 1000000  # 15-minute runs: about 28 years; a bigger count is a broken state
UNREADABLE_TIME_TEXT = "日時として表せない値"
LOOK_ORDER_LINE = "見る順: 1) 公開サイトを開く 2) web host 3) validator host（docs/MONITORING_OPS.md 15 章）"

EXIT_OK, EXIT_UNEXPECTED, EXIT_USAGE, EXIT_NOTICE_FAILED, EXIT_STATE_UNWRITABLE = 0, 1, 2, 6, 7

TITLES = {
    "alert": "【高】公開サイトの更新が止まっています（Mac の見張り）",
    "recover": "【通常】公開サイトの更新が戻りました（Mac の見張り）",
    "test": "【通常】試しの知らせ（Mac の見張り）",
}
REASON_TEXT = {
    "http_status": "公開の validator.json が HTTP 200 で返りません",
    "not_json": "公開の validator.json が JSON として読めません",
    "not_object": "公開の validator.json の形が想定外です",
    "observed_missing": "validator.json に observedAt がありません",
    "observed_unreadable": "validator.json の observedAt が読めません",
    "observed_future": "validator.json の observedAt が先の時刻です",
    "stale": "validator.json の observedAt が 60 分より古いままです",
    "network_error": "公開サイトに繋がりません（この Mac の回線は生きています）",
}
FALLBACK_BODY = {  # sent when the detailed text cannot be built; carries no value
    "alert": "公開サイトの更新が止まった状態が続いています。細部の文は組めませんでした。"
             "この Mac の watch.log を見てください。\n" + LOOK_ORDER_LINE,
    "recover": "公開サイトの更新が見えるようになりました。細部の文は組めませんでした。",
}
OK_STATE = {"status": "ok", "consecutive_failures": 0, "first_failed_at": None,
            "last_failed_at": None, "reason": None}


# ---------------------------------------------------------------- pure judgement

def parse_observed_at(text):
    """Epoch seconds from 'YYYY-MM-DDTHH:MM:SSZ', else None (anything else is unreadable)."""
    if not isinstance(text, str) or not OBSERVED_AT_FORM.match(text):
        return None
    try:
        return calendar.timegm(time.strptime(text, "%Y-%m-%dT%H:%M:%SZ"))
    except ValueError:
        return None


def in_renewal_window(end_time, now):
    """True only for a real (non-bool) integer endTime and now inside the renewal window."""
    if isinstance(end_time, bool) or not isinstance(end_time, int):
        return False
    return end_time - RENEWAL_BEFORE_SECONDS <= now <= end_time + RENEWAL_AFTER_SECONDS


def judge(fetch_result, now, reference_alive):
    """-> {"status": ok|bad|unknown, "reason": str|None, "observed_epoch": int|None}.

    fetch_result: {"ok": bool, "http": int, "body": bytes}. reference_alive: callable, called only
    when the fetch itself failed (the page for "is this Mac online" is not fetched on success).
    """
    def verdict(status, reason=None, observed=None):
        return {"status": status, "reason": reason, "observed_epoch": observed}

    if not fetch_result["ok"]:
        return verdict("bad", "network_error") if reference_alive() else verdict("unknown", "offline")
    if fetch_result["http"] != 200:
        return verdict("bad", "http_status")
    try:
        doc = json.loads(fetch_result["body"].decode("utf-8"))
    except JSON_ERRORS:
        return verdict("bad", "not_json")
    if not isinstance(doc, dict):
        return verdict("bad", "not_object")
    if "observedAt" not in doc:
        return verdict("bad", "observed_missing")
    observed = parse_observed_at(doc["observedAt"])
    if observed is None:
        return verdict("bad", "observed_unreadable")
    age = now - observed
    if -age > FUTURE_TOLERANCE_SECONDS:
        return verdict("bad", "observed_future", observed)
    if age <= STALE_AFTER_SECONDS:
        return verdict("ok", None, observed)
    if in_renewal_window(doc.get("endTime"), now):
        return verdict("unknown", "renewal_window", observed)
    return verdict("bad", "stale", observed)


def advance(state, verdict, now):
    """-> (state_if_notice_delivered, state_if_notice_failed, notice_kind|None). Pure."""
    status = verdict["status"]
    if status == "unknown":
        return state, state, None
    if status == "ok":
        if state["status"] == "alerting":
            return dict(OK_STATE), state, "recover"
        return dict(OK_STATE), dict(OK_STATE), None
    last = state["last_failed_at"]
    continues = (state["consecutive_failures"] >= 1 and last is not None
                 and now - last <= CONSECUTIVE_MAX_GAP_SECONDS)
    count = state["consecutive_failures"] + 1 if continues else 1
    first = state["first_failed_at"] if (continues or state["status"] == "alerting") else now
    if first is None:
        first = now
    base = {"status": state["status"], "consecutive_failures": count, "first_failed_at": first,
            "last_failed_at": now, "reason": verdict["reason"]}
    if state["status"] == "ok" and count >= ALERT_AFTER_FAILURES:
        return dict(base, status="alerting"), base, "alert"
    return base, base, None


def jst_datetime(epoch):
    """The JST datetime of an epoch, or None when the platform cannot represent it."""
    try:
        return datetime.datetime.fromtimestamp(epoch, JST)
    except (OverflowError, OSError, ValueError):
        return None


def format_jst(epoch):
    moment = jst_datetime(epoch)
    return UNREADABLE_TIME_TEXT if moment is None else moment.strftime("%Y-%m-%d %H:%M JST")


def build_notice(kind, state_before, state_after, verdict, now):
    """-> (title, body) for kind alert|recover|test. Japanese text (it goes to the operator's phone)."""
    if kind == "test":
        return TITLES["test"], "Mac の見張りから、通り道の確認の試しです。対応は要りません。"
    if kind == "recover":
        first = state_before["first_failed_at"]
        minutes = max(0, (now - first) // 60) if first is not None else 0
        return TITLES["recover"], "公開サイトの更新が見えるようになりました。最初に異常を見てから約 %d 分です。" % minutes
    lines = ["見えたこと: " + REASON_TEXT.get(verdict["reason"], str(verdict["reason"]))]
    if verdict["observed_epoch"] is not None:
        lines.append("最後の更新: " + format_jst(verdict["observed_epoch"]))
    lines.append("いつから: " + format_jst(state_after["first_failed_at"]) + "（続けて %d 回）" % state_after["consecutive_failures"])
    lines.append(LOOK_ORDER_LINE)
    return TITLES["alert"], "\n".join(lines)


def state_is_valid(obj):
    def time_or_none(value):
        return value is None or (isinstance(value, int) and not isinstance(value, bool)
                                 and jst_datetime(value) is not None)
    return (isinstance(obj, dict)
            and set(obj) == set(OK_STATE)
            and obj["status"] in ("ok", "alerting")
            and isinstance(obj["consecutive_failures"], int) and not isinstance(obj["consecutive_failures"], bool)
            and 0 <= obj["consecutive_failures"] <= MAX_CONSECUTIVE_FAILURES
            and time_or_none(obj["first_failed_at"]) and time_or_none(obj["last_failed_at"])
            and (obj["reason"] is None or isinstance(obj["reason"], str)))


# ---------------------------------------------------------------- outside world

def fetch(url, runner=subprocess.run):
    """GET url with the system curl. No redirect following, no shell. -> {"ok","http","body"}."""
    cmd = [CURL_BIN, "-q", "-sS", "--max-time", str(FETCH_TIMEOUT_SECONDS),
           "--max-filesize", str(FETCH_MAX_BYTES), "-w", "\n%{http_code}", url]
    try:
        done = runner(cmd, capture_output=True, timeout=FETCH_TIMEOUT_SECONDS + 10)
    except (OSError, subprocess.SubprocessError):
        return {"ok": False, "http": 0, "body": b""}
    body, _, code = done.stdout.rpartition(b"\n")
    try:
        http = int(code.strip())
    except ValueError:
        http = 0
    if done.returncode != 0 or http == 0:
        return {"ok": False, "http": 0, "body": b""}
    return {"ok": True, "http": http, "body": body}


def reference_is_alive(fetcher=None):
    result = (fetcher or fetch)(REFERENCE_URL)
    return result["ok"] and result["http"] == 200 and REFERENCE_TOKEN.encode() in result["body"]


def send_notice(notify_cli, title, body, runner=subprocess.run):
    """True only when the notify CLI exits 0 and prints JSON with ok and sent both true."""
    payload = json.dumps({"project": NOTIFY_PROJECT, "title": title, "body": body}, ensure_ascii=False)
    try:
        done = runner([sys.executable, "-I", notify_cli, "send"], input=payload.encode("utf-8"),
                      capture_output=True, timeout=NOTIFY_TIMEOUT_SECONDS)
        out = json.loads(done.stdout.decode("utf-8"))
    except (OSError, subprocess.SubprocessError) + JSON_ERRORS:
        return False
    return done.returncode == 0 and isinstance(out, dict) and out.get("ok") is True and out.get("sent") is True


# ---------------------------------------------------------------- state files

def ensure_state_dir(state_dir):
    os.makedirs(state_dir, mode=0o700, exist_ok=True)
    os.chmod(state_dir, 0o700)


def load_state(state_dir):
    """-> (state, note). A missing file is a first run; a broken one restarts from 'ok, 0' with a note."""
    path = os.path.join(state_dir, STATE_FILE_NAME)
    if not os.path.exists(path):
        return dict(OK_STATE), None
    try:
        with open(path, encoding="utf-8") as handle:
            obj = json.load(handle)
    except (OSError,) + JSON_ERRORS:
        return dict(OK_STATE), "state_reset"
    if not state_is_valid(obj):
        return dict(OK_STATE), "state_reset"
    return obj, None


def write_temp_state(state_dir, state):
    """Write state to the temp file and fsync. Raises OSError when it cannot."""
    path = os.path.join(state_dir, STATE_TMP_NAME)
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as handle:
        json.dump(state, handle)
        handle.flush()
        os.fsync(handle.fileno())


def commit_temp_state(state_dir):
    os.replace(os.path.join(state_dir, STATE_TMP_NAME), os.path.join(state_dir, STATE_FILE_NAME))


def write_log_line(state_dir, line):
    handler = logging.handlers.RotatingFileHandler(
        os.path.join(state_dir, LOG_FILE_NAME), maxBytes=LOG_MAX_BYTES, backupCount=LOG_BACKUP_COUNT,
        encoding="utf-8")
    try:
        record = logging.LogRecord("mac-watch", logging.INFO, "", 0, line, None, None)
        handler.handle(record)
    finally:
        handler.close()


def utc_stamp(now):
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(now))


# ---------------------------------------------------------------- the two commands

def compose_notice(kind, state_before, state_after, verdict, now):
    """-> (title, body, error_name|None). A failure while building the text sends the value-free text."""
    try:
        title, body = build_notice(kind, state_before, state_after, verdict, now)
        return title, body, None
    except Exception as exc:  # the one place a broad catch is right: a notice must go out whatever the text did
        return TITLES[kind], FALLBACK_BODY[kind], type(exc).__name__


def run_once(*, now, live, state_dir, notify_cli, fetcher=None, sender=None, reference=None):
    """One look. Returns the exit code. fetcher/sender/reference are injected by tests only."""
    fetcher = fetcher or fetch
    sender = sender or send_notice
    if reference is None:
        reference = lambda: reference_is_alive(fetcher)  # noqa: E731
    if live:
        try:
            ensure_state_dir(state_dir)
        except OSError:
            return EXIT_STATE_UNWRITABLE
    state, note = load_state(state_dir) if live else (dict(OK_STATE), None)
    verdict = judge(fetcher(VALIDATOR_URL), now, reference)
    ok_state, failed_state, kind = advance(state, verdict, now)
    title = body = text_error = None
    if kind:
        title, body, text_error = compose_notice(kind, state, ok_state, verdict, now)
    notes = [word for word in (note, "notice_text_error=" + text_error if text_error else None) if word]
    if not live:
        sys.stderr.write("DRY: verdict=%s reason=%s\n" % (verdict["status"], verdict["reason"]))
        if kind:
            sys.stderr.write("DRY: would send notice: %s%s\n" % (
                title, " notice_text_error=" + text_error if text_error else ""))
        sys.stderr.write("DRY: would save state: %s\n" % json.dumps(ok_state))
        return EXIT_OK
    exit_code, notice_word = EXIT_OK, "none"
    try:
        write_temp_state(state_dir, ok_state)
    except OSError:
        try:
            write_log_line(state_dir, "%s unwritable_temp_state" % utc_stamp(now))
        except OSError:
            pass  # the same disk problem may stop the log too; the exit code still says 7
        return EXIT_STATE_UNWRITABLE
    final_state = ok_state
    if kind:
        if sender(notify_cli, title, body):
            notice_word = kind + "_sent"
        else:
            notice_word, exit_code, final_state = kind + "_failed", EXIT_NOTICE_FAILED, failed_state
            try:
                write_temp_state(state_dir, failed_state)
            except OSError:
                final_state = None
    if final_state is not None:
        commit_temp_state(state_dir)
    write_log_line(state_dir, "%s result=%s reason=%s failures=%d notice=%s%s" % (
        utc_stamp(now), verdict["status"], verdict["reason"] or "-", final_state["consecutive_failures"]
        if final_state else -1, notice_word, " note=" + ",".join(notes) if notes else ""))
    return exit_code


def send_test_notice(*, now, live, state_dir, notify_cli, sender=None):
    sender = sender or send_notice
    title, body = build_notice("test", None, None, None, now)
    if not live:
        sys.stderr.write("DRY: would send notice: %s\n" % title)
        return EXIT_OK
    try:
        ensure_state_dir(state_dir)
    except OSError:
        return EXIT_STATE_UNWRITABLE
    delivered = sender(notify_cli, title, body)
    write_log_line(state_dir, "%s test_notice=%s" % (utc_stamp(now), "sent" if delivered else "failed"))
    return EXIT_OK if delivered else EXIT_NOTICE_FAILED


def parse_args(argv):
    parser = argparse.ArgumentParser(prog="mac-watch.py")
    parser.add_argument("command", choices=["run", "test-notice"])
    parser.add_argument("--notify-cli", required=True)
    return parser.parse_args(argv)


def main(argv=None, env=None):
    env = os.environ if env is None else env
    try:
        args = parse_args(sys.argv[1:] if argv is None else argv)
    except SystemExit as exc:
        return EXIT_USAGE if exc.code else EXIT_OK
    os.umask(0o077)
    state_dir = os.path.join(env.get("HOME") or os.path.expanduser("~"), STATE_DIR_REL)
    common = {"now": int(time.time()), "live": env.get(LIVE_ENV) == "1",
              "state_dir": state_dir, "notify_cli": args.notify_cli}
    try:
        return run_once(**common) if args.command == "run" else send_test_notice(**common)
    except Exception as exc:  # unexpected: leave a trace, never a traceback loop under launchd
        try:
            if common["live"]:
                write_log_line(state_dir, "%s unexpected_error=%s" % (utc_stamp(common["now"]), type(exc).__name__))
        except Exception:
            pass
        return EXIT_UNEXPECTED


if __name__ == "__main__":
    sys.exit(main())
