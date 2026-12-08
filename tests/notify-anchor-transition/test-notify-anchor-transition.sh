#!/usr/bin/env bash
# Regression tests for notify-anchor-transition.sh — the DETECTION/ALERT-ONLY
# driver for watch-anchor-events.sh under Mac-only signing. Verifies it fires
# notify on transitions, NEVER invokes a signer/broadcast/proton, writes no
# pending marker, and returns watcher-friendly exit codes. The notify route is
# the real lib over tests/lib/notify-fakes.sh (a fake curl records every put),
# so no real put happens. Exit 0 all PASS; exit 1 on first FAIL.
#
# FY_LIVE=1 is set on EVERY case, including the ones that assert notify was
# NOT called. Since the C3 rollout (2026-08-06) a dry FY_LIVE suppresses the
# send by itself, so a "no notify happened" assertion made without the opt-in
# would pass for the wrong reason — it would be measuring the library's gate
# instead of this driver's own event-type / --dry-run logic, which is what
# these cases exist to check. The dry side is covered separately by
# tests/side-effects-callers/test-anchor-cycle-side-effects.sh.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/lib/tmpdir-guard.sh
. "${ROOT}/tests/lib/tmpdir-guard.sh"   # before any HOME change: it protects the real HOME
DRIVER="${ROOT}/scripts/notify-anchor-transition.sh"
TMP="$(tg_make_tmpdir notify-anchor-transition)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
. "${ROOT}/tests/lib/notify-fakes.sh"
notify_fake_setup "$TMP" || exit 1
trap 'notify_fake_cleanup; tg_remove_tmpdir "${TMP}"' EXIT

# shellcheck source=../lib/assert.sh
. "${ROOT}/tests/lib/assert.sh"
fail() { t_fail "$1"; exit 1; }
pass() { t_pass "$1"; }

# run_driver [args...] — one driver run, live, over the fake curl. The record
# and the spool start empty; the driver's exit number is left in rc.
run_driver() {
	notify_fake_reset_rec
	rm -f "${FYD_NOTIFY_SPOOL_DIR:?}"/*
	rc=0
	FY_LIVE=1 PATH="$NOTIFY_FAKE_PATH" bash "$DRIVER" "$@" || rc=$?
}

# Case 1: cyclestart → one put (high, Mac guidance), exit 0
run_driver --event-type=cyclestart
[ "$rc" -eq 0 ] || fail "cyclestart exit=$rc (want 0)"
[ "$(notify_fake_put_count)" -eq 1 ] || fail "cyclestart should put exactly once"
notify_fake_put_field 1 title | grep -q '^【高】' || fail "cyclestart priority not high"
notify_fake_put_field 1 body | grep -qi 'mac' || fail "cyclestart msg missing Mac guidance"
pass "cyclestart notifies (high, Mac guidance), exit 0"

# Case 2: cycleend → one put, exit 0
run_driver --event-type=cycleend
[ "$rc" -eq 0 ] || fail "cycleend exit=$rc (want 0)"
[ "$(notify_fake_put_count)" -eq 1 ] || fail "cycleend should put exactly once"
pass "cycleend notifies, exit 0"

# Case 3: no event-type → exit 2, no put
run_driver
[ "$rc" -eq 2 ] || fail "empty event-type exit=$rc (want 2)"
[ "$(notify_fake_put_count)" -eq 0 ] || fail "empty event-type should not notify"
pass "no event-type → exit 2, no notify"

# Case 4: unknown event-type → exit 2, no put
run_driver --event-type=bogus
[ "$rc" -eq 2 ] || fail "unknown event-type exit=$rc (want 2)"
[ "$(notify_fake_put_count)" -eq 0 ] || fail "unknown event-type should not notify"
pass "unknown event-type → exit 2, no notify"

# Case 5: --dry-run → exit 0, no put (prints intent)
notify_fake_reset_rec; rc=0
out=$(FY_LIVE=1 PATH="$NOTIFY_FAKE_PATH" bash "$DRIVER" --event-type=cyclestart --dry-run) || rc=$?
[ "$rc" -eq 0 ] || fail "dry-run exit=$rc (want 0)"
[ "$(notify_fake_put_count)" -eq 0 ] || fail "dry-run should not actually notify"
echo "$out" | grep -qi 'DRY-RUN' || fail "dry-run should print intent"
pass "--dry-run → prints intent, no real notify, exit 0"

# Case 6: STATIC — alert-only invariant. Check the CODE (comment lines stripped, so
# the header's explanatory mentions of the legacy signer don't false-positive) for
# any actual signer/broadcast/proton/pending invocation.
CODE="$(grep -vE '^[[:space:]]*#' "$DRIVER")"
for forbidden in 'sign-anchor-event' 'safe-broadcast' 'transaction:push' 'anchor-pending'; do
	if printf '%s\n' "$CODE" | grep -qE "$forbidden"; then fail "driver code invokes forbidden '$forbidden' (must be alert-only)"; fi
done
if printf '%s\n' "$CODE" | grep -qE '(^|[^a-zA-Z.-])proton[[:space:]]+(action|transaction|chain:set|key:)'; then
	fail "driver code invokes a proton subcommand (must be alert-only)"
fi
pass "driver code invokes no signer/broadcast/proton/pending (alert-only)"

# Case 7: tolerate --cycle-n (watcher/legacy-arg compat), still notifies
run_driver --event-type=cyclestart --cycle-n=4
[ "$rc" -eq 0 ] || fail "--cycle-n tolerated exit=$rc (want 0)"
[ "$(notify_fake_put_count)" -eq 1 ] || fail "--cycle-n case did not notify"
pass "tolerates --cycle-n, still notifies"

# Case 8: the notice cannot even be kept (the put answers 503 and there is no
# spool dir → fyd_notify rc 2) → exactly 1 put, driver exits 5 so the watcher can
# withhold its state advance instead of treating this as a confirmed dispatch.
notify_fake_reset_rec; rc=0
notify_fake_queue_codes 503
FY_LIVE=1 PATH="$NOTIFY_FAKE_PATH" FYD_NOTIFY_SPOOL_DIR="${TMP}/no-such-spool-dir" bash "$DRIVER" --event-type=cyclestart || rc=$?
[ "$rc" -eq 5 ] || fail "notice not kept: exit=$rc (want 5)"
[ "$(notify_fake_put_count)" -eq 1 ] || fail "notice not kept: should put exactly once (no in-run retry)"
pass "notice cannot be kept → driver exit 5, no retry"

# Case 9: the put answers 503 but the notice is kept in the spool (sent again
# later by the flush) → exit 0: the once-per-cycle signal is not lost, and the
# watcher may advance its state.
notify_fake_reset_rec; rm -f "${FYD_NOTIFY_SPOOL_DIR:?}"/*; rc=0
notify_fake_queue_codes 503
FY_LIVE=1 PATH="$NOTIFY_FAKE_PATH" bash "$DRIVER" --event-type=cycleend || rc=$?
[ "$rc" -eq 0 ] || fail "notice kept in the spool: exit=$rc (want 0)"
[ "$(notify_fake_put_count)" -eq 1 ] || fail "notice kept in the spool: should put exactly once"
[ "$(notify_fake_spool_count)" -eq 1 ] || fail "notice kept in the spool: spool should hold 1 notice"
pass "put 503 but kept in the spool → driver exit 0 (no in-run retry)"

# Case 10: FY_LIVE unset (dry) → exit 0, no put (the library's gate, the same
# rc 0 the watcher gates its own state write on)
notify_fake_reset_rec; rc=0
env -u FY_LIVE PATH="$NOTIFY_FAKE_PATH" bash "$DRIVER" --event-type=cyclestart 2>/dev/null || rc=$?
[ "$rc" -eq 0 ] || fail "dry FY_LIVE exit=$rc (want 0)"
[ "$(notify_fake_put_count)" -eq 0 ] || fail "dry FY_LIVE should not put"
pass "FY_LIVE unset → dry no-op, exit 0, no put"

t_summary notify-anchor-transition || true
echo "ALL PASS (notify-anchor-transition)"
exit 0
