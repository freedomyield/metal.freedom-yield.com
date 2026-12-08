#!/usr/bin/env bash
# tests/notify-cron-rc/test-notify-cron-rc.sh — scripts/notify-cron-rc.sh: one notice when a cron job starts failing, one when it recovers, none in between.
# Every row of the input table of the lane brief is one case below (P1-P6 are the properties the mutants of the lane report break).
# The notice goes through the fake curl of tests/lib/notify-fakes.sh (counted by puts); state lives in a temp dir (FY_STATE_DIR); nothing real is touched.
# CHAIN: none. PRIME_DIRECTIVE: TESTNET-FIRST — safe (no network, no broadcast, no host).
# Usage: bash tests/notify-cron-rc/test-notify-cron-rc.sh
set -u

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="${REPO_ROOT}/scripts/notify-cron-rc.sh"
# shellcheck source=tests/lib/assert.sh
. "${REPO_ROOT}/tests/lib/assert.sh"
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"
# shellcheck source=tests/lib/notify-fakes.sh
. "${REPO_ROOT}/tests/lib/notify-fakes.sh"

TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
WORK="$(tg_make_tmpdir notify-cron-rc-test "${TMP_BASE}")" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
notify_fake_setup "$WORK" || { echo "FATAL: notify_fake_setup failed" >&2; exit 1; }
STATE_DIR="${WORK}/state"
mkdir -p "$STATE_DIR"
trap 'tg_remove_tmpdir "$WORK"' EXIT

STATE_RE='^fail [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'
OUT="${WORK}/out"; ERR="${WORK}/err"

# run_live <args...> — runs the script live; RC, OUT, ERR are set
run_live() {
	PATH="$NOTIFY_FAKE_PATH" FY_LIVE=1 FY_STATE_DIR="$STATE_DIR" bash "$SCRIPT" "$@" >"$OUT" 2>"$ERR" </dev/null
	RC=$?
}
# run_dry <FY_LIVE value> <args...>
run_dry() {
	local live_value="$1"; shift
	PATH="$NOTIFY_FAKE_PATH" FY_LIVE="$live_value" FY_STATE_DIR="$STATE_DIR" bash "$SCRIPT" "$@" >"$OUT" 2>"$ERR" </dev/null
	RC=$?
}
puts() { notify_fake_put_count; }
state_of() { cat "${STATE_DIR}/cron-rc/$1.state" 2>/dev/null; }
state_exists() { [ -e "${STATE_DIR}/cron-rc/$1.state" ]; }
fresh() { rm -rf "${STATE_DIR:?}/cron-rc"; notify_fake_reset_rec; }

# --- usage rows: exit 64, no notice, no state
fresh
run_live; t_assert_eq "no argument: exit 64" 64 "$RC"
run_live only-job; t_assert_eq "one argument: exit 64" 64 "$RC"
run_live job 1 1,2 extra; t_assert_eq "four arguments: exit 64" 64 "$RC"
run_live job 1 1,2 extra more; t_assert_eq "five arguments: exit 64" 64 "$RC"
t_assert_eq "wrong argument count: no notice" 0 "$(puts)"
[ ! -e "${STATE_DIR}/cron-rc" ] && t_pass "wrong argument count: no state dir made" || t_fail "wrong argument count: no state dir made"
for bad_job in "" "A" "-x" "../x" "a/b" "a b" "a.b" "$(printf 'a%.0s' $(seq 1 65))"; do
	run_live "$bad_job" 1
	t_assert_eq "job [${bad_job:0:12}] refused: exit 64" 64 "$RC"
done
t_assert_eq "bad job names: no notice" 0 "$(puts)"
[ ! -e "${STATE_DIR}/cron-rc" ] && t_pass "bad arguments: no state dir made" || t_fail "bad arguments: no state dir made"
run_live "$(printf 'a%.0s' $(seq 1 64))" 0; t_assert_eq "a 64-character job is accepted" 0 "$RC"

# --- the cycle: ok -> fail (1 notice) -> fail (none) -> ok (1 notice) -> ok (none)   [P1 P2 P5]
fresh
run_live nightly 0
t_assert_eq "rc 0 with no state: exit 0" 0 "$RC"
t_assert_eq "rc 0 with no state: no notice" 0 "$(puts)"
t_assert_eq "rc 0 with no state: ok is written" ok "$(state_of nightly)"
run_live nightly 0
t_assert_eq "rc 0 after ok: still no notice" 0 "$(puts)"
run_live nightly 1
t_assert_eq "first failure: exit 0" 0 "$RC"
t_assert_eq "first failure: one notice" 1 "$(puts)"
case "$(notify_fake_put_field 1 title)" in *"cron failed: nightly") t_pass "first failure: title" ;; *) t_fail "first failure: title" "$(notify_fake_put_field 1 title)" ;; esac
case "$(notify_fake_put_field 1 body)" in *"nightly exited rc=1 at "*"It stays quiet until it succeeds again."*) t_pass "first failure: body names job and rc" ;; *) t_fail "first failure: body names job and rc" "$(notify_fake_put_field 1 body)" ;; esac
state_of nightly | grep -qE "$STATE_RE" && t_pass "first failure: state is fail <UTC time>" || t_fail "first failure: state is fail <UTC time>" "$(state_of nightly)"
FAILED_STATE="$(state_of nightly)"
run_live nightly 1
t_assert_eq "second failure in a row: exit 0" 0 "$RC"
run_live nightly 2
t_assert_eq "a run of failures: still one notice (P1)" 1 "$(puts)"
t_assert_eq "a run of failures: state not changed" "$FAILED_STATE" "$(state_of nightly)"
run_live nightly 0
t_assert_eq "recovery: exit 0" 0 "$RC"
t_assert_eq "recovery: one more notice (P2)" 2 "$(puts)"
case "$(notify_fake_put_field 2 title)" in *"cron recovered: nightly") t_pass "recovery: title" ;; *) t_fail "recovery: title" "$(notify_fake_put_field 2 title)" ;; esac
case "$(notify_fake_put_field 2 body)" in *"nightly succeeded at "*" after failing since ${FAILED_STATE#fail }."*) t_pass "recovery: body names the first failure time" ;; *) t_fail "recovery: body names the first failure time" "$(notify_fake_put_field 2 body)" ;; esac
t_assert_eq "recovery: state is ok" ok "$(state_of nightly)"
run_live nightly 0
t_assert_eq "success after recovery: no more notice" 2 "$(puts)"
run_live nightly 3
t_assert_eq "a new failure after recovery notifies again" 3 "$(puts)"

# --- rc rows: a number other than 0 and anything that is not a number are failures (safe side)   [P6]
for odd_rc in 1 2 127 255 abc -1 1x "" "00" " 0" "0 "; do
	fresh
	run_live oddjob "$odd_rc"
	t_assert_eq "rc [${odd_rc}]: exit 0" 0 "$RC"
	t_assert_eq "rc [${odd_rc}]: counted as a failure (one notice)" 1 "$(puts)"
	state_of oddjob | grep -qE "$STATE_RE" && t_pass "rc [${odd_rc}]: state is fail" || t_fail "rc [${odd_rc}]: state is fail" "$(state_of oddjob)"
done
fresh
run_live oddjob abc
case "$(notify_fake_put_field 1 body)" in *"oddjob exited rc=abc at "*) t_pass "rc abc: the body carries the text as received" ;; *) t_fail "rc abc: the body carries the text as received" "$(notify_fake_put_field 1 body)" ;; esac

# --- state rows: no file / empty / broken all read as ok   [P6]
for broken in "" "garbage" "fail" "fail notatime" "fail 2026-11-30T01:02:03Z trailing" "FAIL 2026-11-30T01:02:03Z"; do
	fresh
	mkdir -p "${STATE_DIR}/cron-rc"
	printf '%s' "$broken" > "${STATE_DIR}/cron-rc/brokenjob.state"
	run_live brokenjob 1
	t_assert_eq "broken state [${broken:0:20}] + rc 1: notifies like ok" 1 "$(puts)"
	fresh
	mkdir -p "${STATE_DIR}/cron-rc"
	printf '%s' "$broken" > "${STATE_DIR}/cron-rc/brokenjob.state"
	run_live brokenjob 0
	t_assert_eq "broken state [${broken:0:20}] + rc 0: no notice" 0 "$(puts)"
	t_assert_eq "broken state [${broken:0:20}] + rc 0: ok is written again" ok "$(state_of brokenjob)"
done
fresh
mkdir -p "${STATE_DIR}/cron-rc"
printf 'fail 2026-11-30T01:02:03Z\n' > "${STATE_DIR}/cron-rc/lockedjob.state"
chmod 000 "${STATE_DIR}/cron-rc/lockedjob.state"
run_live lockedjob 1
chmod 600 "${STATE_DIR}/cron-rc/lockedjob.state"
if [ "$(puts)" = 1 ]; then t_pass "unreadable state file reads as ok: a failure notifies"; else
	# a root user can read a mode-000 file; then the row is the fail-state row and sends nothing
	if [ "$(id -u)" = 0 ]; then t_pass "unreadable state file: skipped (root can read it)"; else t_fail "unreadable state file reads as ok: a failure notifies" "puts=$(puts)"; fi
fi

# --- a notice that does not return 0 leaves the state alone and is sent again next run   [P3]
fresh
rm -rf "$FYD_NOTIFY_SPOOL_DIR"
notify_fake_queue_codes 500
run_live lostjob 1
t_assert_eq "notice lost (no spool): exit 0" 0 "$RC"
state_exists lostjob && t_fail "notice lost: no state is written" "$(state_of lostjob)" || t_pass "notice lost: no state is written"
mkdir -p "$FYD_NOTIFY_SPOOL_DIR"; chmod 700 "$FYD_NOTIFY_SPOOL_DIR"
notify_fake_reset_rec
run_live lostjob 1
t_assert_eq "next run sends the failure notice again" 1 "$(puts)"
state_of lostjob | grep -qE "$STATE_RE" && t_pass "next run: state is fail after the notice went" || t_fail "next run: state is fail after the notice went" "$(state_of lostjob)"
# the recovery notice lost: state stays fail, the next success sends it again
rm -rf "$FYD_NOTIFY_SPOOL_DIR"
notify_fake_reset_rec; notify_fake_queue_codes 500
run_live lostjob 0
t_assert_eq "recovery lost: exit 0" 0 "$RC"
state_of lostjob | grep -qE "$STATE_RE" && t_pass "recovery lost: state stays fail" || t_fail "recovery lost: state stays fail" "$(state_of lostjob)"
mkdir -p "$FYD_NOTIFY_SPOOL_DIR"; chmod 700 "$FYD_NOTIFY_SPOOL_DIR"
notify_fake_reset_rec
run_live lostjob 0
t_assert_eq "recovery sent again next run" 1 "$(puts)"
t_assert_eq "recovery sent: state is ok" ok "$(state_of lostjob)"

# --- not live: no notice, no state file, only DRY lines   [P4]
for live_value in "" 0 true " 1" yes; do
	fresh
	run_dry "$live_value" dryjob 1
	t_assert_eq "FY_LIVE=[${live_value}] rc 1: exit 0" 0 "$RC"
	t_assert_eq "FY_LIVE=[${live_value}] rc 1: no put" 0 "$(puts)"
	state_exists dryjob && t_fail "FY_LIVE=[${live_value}] rc 1: no state file" || t_pass "FY_LIVE=[${live_value}] rc 1: no state file"
	[ ! -e "${STATE_DIR}/cron-rc" ] && t_pass "FY_LIVE=[${live_value}] rc 1: no state dir" || t_fail "FY_LIVE=[${live_value}] rc 1: no state dir"
	grep -q 'DRY: would notify' "$ERR" && t_pass "FY_LIVE=[${live_value}] rc 1: a DRY notify line" || t_fail "FY_LIVE=[${live_value}] rc 1: a DRY notify line" "$(cat "$ERR")"
	run_dry "$live_value" dryjob 0
	state_exists dryjob && t_fail "FY_LIVE=[${live_value}] rc 0: no state file" || t_pass "FY_LIVE=[${live_value}] rc 0: no state file"
done
# the state dir already exists (a real host): a dry run still creates no file in it
for odd_dry_rc in 0 1; do
	fresh
	mkdir -p "${STATE_DIR}/cron-rc"
	run_dry "" dirjob "$odd_dry_rc"
	state_exists dirjob && t_fail "dry rc ${odd_dry_rc} with an existing state dir: no file is created" || t_pass "dry rc ${odd_dry_rc} with an existing state dir: no file is created"
done
# an existing fail state is not touched by a dry success
fresh
mkdir -p "${STATE_DIR}/cron-rc"
printf 'fail 2026-11-30T01:02:03Z\n' > "${STATE_DIR}/cron-rc/dryjob.state"
run_dry "" dryjob 0
t_assert_eq "dry success leaves an existing fail state" "fail 2026-11-30T01:02:03Z" "$(state_of dryjob)"
t_assert_eq "dry success sends no notice" 0 "$(puts)"

# --- the third argument: the rcs the job's own script already announces   [S1 S2 S3 S4]
# an rc in the list: nothing sent, state not changed, in every state
fresh
run_live handled 1 1,2; t_assert_eq "handled rc 1, no state: exit 0" 0 "$RC"
t_assert_eq "handled rc 1, no state: no notice" 0 "$(puts)"
state_exists handled && t_fail "handled rc 1, no state: no state file" "$(state_of handled)" || t_pass "handled rc 1, no state: no state file"
t_assert_eq "handled rc: nothing on stderr" "" "$(cat "$ERR")"
run_live handled 2 1,2; t_assert_eq "handled rc 2 (second element): no notice" 0 "$(puts)"
run_live handled 255 7,255; t_assert_eq "handled rc 255 (last element, upper bound): no notice" 0 "$(puts)"
run_live handled 1 1; t_assert_eq "a list of one: no notice" 0 "$(puts)"
# a handled rc while the state is ok: stays ok, not a failure start
run_live handled 0; t_assert_eq "state ok before" ok "$(state_of handled)"
run_live handled 1 1,2
t_assert_eq "handled rc with state ok: no notice" 0 "$(puts)"
t_assert_eq "handled rc with state ok: state stays ok (not a failure start)" ok "$(state_of handled)"
# a handled rc while the state is fail: no recovery, state stays the same fail line
run_live handled 3 1,2
t_assert_eq "an rc outside the list is a failure: one notice" 1 "$(puts)"
FAILED_STATE="$(state_of handled)"
state_of handled | grep -qE "$STATE_RE" && t_pass "rc outside the list: state is fail" || t_fail "rc outside the list: state is fail" "$(state_of handled)"
run_live handled 1 1,2
t_assert_eq "handled rc while failing: no notice" 1 "$(puts)"
t_assert_eq "handled rc while failing: not a recovery, state is the same fail line" "$FAILED_STATE" "$(state_of handled)"
run_live handled 0 1,2
t_assert_eq "rc 0 with a list, before fail: the recovery notice" 2 "$(puts)"
t_assert_eq "rc 0 with a list, before fail: state is ok" ok "$(state_of handled)"
run_live handled 0 1,2
t_assert_eq "rc 0 with a list after recovery: no more notice" 2 "$(puts)"
# rc 3 with the list 1,2 and an empty list in the same shape as no list
fresh
run_live handled 3 1,2
t_assert_eq "list 1,2 and rc 3: counted as a failure" 1 "$(puts)"
# a handled rc under a lost-notice state does nothing too (no state is written, no notice)
fresh
run_live handled 1 1,2
t_assert_eq "fresh, handled rc 1: nothing" 0 "$(puts)"
# a list that is not well formed reads as no list: every non-zero rc is counted; one line on stderr; exit 0
for bad_list in "" "1," ",1" "a" "0" "256" "1 2" "-1" "1,,2" "1,0" "1,256" "01" " 1" "1 " "1;2" "1.5" "1,a" "999" "1000"; do
	fresh
	run_live badlist 1 "$bad_list"
	t_assert_eq "list [${bad_list}]: exit 0" 0 "$RC"
	t_assert_eq "list [${bad_list}]: rc 1 is counted as a failure (one notice)" 1 "$(puts)"
	state_of badlist | grep -qE "$STATE_RE" && t_pass "list [${bad_list}]: state is fail" || t_fail "list [${bad_list}]: state is fail" "$(state_of badlist)"
	t_assert_eq "list [${bad_list}]: one notify-cron-rc line on stderr" 1 "$(grep -c "^notify-cron-rc: the handled codes" "$ERR")"
done
# a bad list is all-or-nothing: no part of it is read (1,256 does not still hand 1 over)
fresh
run_live badlist 1 1,256
t_assert_eq "list 1,256: the valid part is not read (rc 1 notifies)" 1 "$(puts)"
# a bad list and rc 0: the usual success path
fresh
run_live badlist 0 "a"; t_assert_eq "bad list and rc 0: exit 0" 0 "$RC"
t_assert_eq "bad list and rc 0: ok is written" ok "$(state_of badlist)"
# the list matches whole numbers only: rc 12 is not handled by 1,2 ; rc 1 is not handled by 11
fresh
run_live part 12 1,2; t_assert_eq "rc 12 is not in 1,2" 1 "$(puts)"
fresh
run_live part 1 11,21; t_assert_eq "rc 1 is not in 11,21" 1 "$(puts)"
# a text rc that is not a number never matches
fresh
run_live part abc 1,2; t_assert_eq "rc abc with a list: counted as a failure" 1 "$(puts)"
# not live: a handled rc leaves no DRY line and no state either
fresh
run_dry "" dryhandled 1 1,2
t_assert_eq "dry handled rc: no put" 0 "$(puts)"
[ ! -e "${STATE_DIR}/cron-rc" ] && t_pass "dry handled rc: no state dir" || t_fail "dry handled rc: no state dir"

# --- the call shape: only fyd_notify, no direct sender, no redirection write (gates 15 and the REDIRECTIONS rule)
grep -qE '(^|[^A-Za-z_])(curl|mail|ntfy)[[:space:]]' "$SCRIPT" && t_fail "no direct sender in the script" || t_pass "no direct sender in the script"
grep -nE '^[^#]*[^<>&0-9]>[^&]' "$SCRIPT" | grep -vE '>&2' | grep -q . && t_fail "no redirection write in the script" || t_pass "no redirection write in the script"

t_summary notify-cron-rc
