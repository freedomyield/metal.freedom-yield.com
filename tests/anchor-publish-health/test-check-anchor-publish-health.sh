#!/usr/bin/env bash
# test-check-anchor-publish-health.sh — suite for
# scripts/check-anchor-publish-health.sh.
#
# CHAIN: none — no network. A recording curl stub (FYD_CURL) serves fixture
#        bodies + HTTP codes from tempfiles; no real HTTP, no broadcast, no push.
#
# Verifies the content-verify contract the liveness-only monitor lacked:
#   - 200 + dag_root_computed matching the on-chain anchored root  -> OK   (exit 0)
#   - 200 + dag_root_computed MISMATCH (the stale-publish case)     -> alert(exit 3)
#   - source not served (non-200)                                  -> alert(exit 2)
#   - source 200 but receipt unavailable (cannot content-verify)   -> warn (exit 4)
#   - source 200 but source body unparseable                       -> alert(exit 5)
# Also asserts the dead auto-recover is gone (no push-to-web-host.sh call).
#
# Also verifies the fyd_notify wiring added after the checker sat RED for days
# with no phone signal (2026-07-08): every failure exit (2/3/4/5) must fire a
# high-priority alert via the fake curl that records the put, the alert message must
# name the exit code, and the healthy path must fire no alert at all.
#
# Also verifies the retry-hardened fetch() added 2026-07-16 (D1: a single
# transient blip must not escalate to a phone alarm) and the repo-local LOG
# default (D2: /var/log is not <deploy_user>-writable on the host):
#   - a transient failure followed by a 200 within FYD_FETCH_ATTEMPTS  -> OK,
#     no alert, no exit-2 escalation
#   - a 200 on the first attempt fires exactly one curl call (no needless
#     retry)
#   - all FYD_FETCH_ATTEMPTS attempts failing to return 200               -> the
#     existing exit-2 failure branch, exactly one alert
#   - the retry applies to the receipt fetch too (the exit-4 path)
#   - exit 3 (content mismatch) is never masked by the retry: a served
#     (200-on-first-try) but stale source still alerts immediately
#   - the default log path (when ANCHOR_PUBLISH_HEALTH_LOG is unset) resolves
#     under the repo-local logs/ dir, not the deploy-unwritable /var/log
#
# Usage:
#   bash tests/anchor-publish-health/test-check-anchor-publish-health.sh
#
# Exit codes:
#   0  all cases PASS
#   1  any case FAILED

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"
CHECKER="${REPO_ROOT}/scripts/check-anchor-publish-health.sh"

if [ ! -f "$CHECKER" ]; then
	echo "FATAL: checker not found at $CHECKER" >&2
	exit 1
fi

# shellcheck source=tests/lib/notify-fakes.sh
. "$REPO_ROOT/tests/lib/notify-fakes.sh"
# shellcheck source=tests/lib/notify-alert-view.sh
. "$REPO_ROOT/tests/lib/notify-alert-view.sh"
# One fake notify host for the whole run: the fake curl records every put; nothing leaves this machine.
notify_fake_setup "${TMPDIR:-/tmp}" || { echo "FATAL: notify_fake_setup failed" >&2; exit 1; }
trap notify_fake_cleanup EXIT

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); echo "PASS  $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL  $1"; }

ROOT_MATCH="ad7405814683fca7dc001f11ed9c031871f7e944235694ae1a11bd17fc653369"
ROOT_STALE="deadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeef"

BASE=""; STUB=""; LOG=""; MISMATCH_STATE=""
setup() {
	BASE="$(tg_make_tmpdir anchor-publish-health-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
	STUB="$BASE/curl-stub.sh"
	LOG="$BASE/health.log"
	notify_fake_reset_rec
	# Isolated per-setup path for the exit-3 dedup state file (D3). Without
	# this override the checker falls back to its repo-local default
	# (${REPO_ROOT}/logs/anchor-publish-health-mismatch-state.json), which
	# would leak real dedup state across test cases within a single suite
	# run (a mismatch case earlier in the file would suppress — or a later
	# healthy case would silently clear — state for an unrelated case). Each
	# setup() gets its own fresh, nonexistent path.
	MISMATCH_STATE="$BASE/mismatch-state.json"
	# Recording curl stub. Emulates:
	#   curl -sS -o <outfile> -w "%{http_code}" --max-time N <url>
	# Serves per-URL fixture body + code from env set by each case:
	#   SRC_BODY_FILE / SRC_CODE  and  RCPT_BODY_FILE / RCPT_CODE
	# For simulating a retry sequence (transient-then-success, or all-fail),
	# a case may instead set SRC_CODE_SEQ / RCPT_CODE_SEQ — a space-separated
	# list of codes, one per successive attempt against that URL (the last
	# entry repeats if the checker makes more attempts than the list has
	# entries). Each URL's attempt count is recorded to
	# $STUB_STATE_DIR/{src,rcpt}.count so tests can assert exactly how many
	# curl calls fetch()'s retry loop made (e.g. "no needless retry" on a
	# first-attempt 200, or "exactly FYD_FETCH_ATTEMPTS calls" on all-fail).
	cat > "$STUB" <<'STUBEOF'
#!/usr/bin/env bash
outfile=""; url=""
while [ $# -gt 0 ]; do
	case "$1" in
		-o) outfile="$2"; shift 2 ;;
		-w|--max-time) shift 2 ;;
		-sS|-s|-S) shift ;;
		http*|file*) url="$1"; shift ;;
		*) shift ;;
	esac
done
statedir="${STUB_STATE_DIR:-.}"
if printf '%s' "$url" | grep -q 'anchor-source'; then
	body="${SRC_BODY_FILE:-/dev/null}"; code="${SRC_CODE:-200}"; seq="${SRC_CODE_SEQ:-}"
	countfile="$statedir/src.count"
else
	body="${RCPT_BODY_FILE:-/dev/null}"; code="${RCPT_CODE:-200}"; seq="${RCPT_CODE_SEQ:-}"
	countfile="$statedir/rcpt.count"
fi
n=0
[ -f "$countfile" ] && n="$(cat "$countfile")"
n=$((n + 1))
printf '%s' "$n" > "$countfile"
if [ -n "$seq" ]; then
	picked="$(printf '%s\n' $seq | sed -n "${n}p")"
	[ -n "$picked" ] && code="$picked" || code="$(printf '%s\n' $seq | tail -n1)"
fi
if [ -n "$outfile" ] && [ -f "$body" ]; then cat "$body" > "$outfile"; fi
printf '%s' "$code"
STUBEOF
	chmod +x "$STUB"
}
teardown() { tg_remove_tmpdir "$BASE"; BASE=""; }

# write_source <outfile> <dag_root_computed_hex>
write_source() {
	cat > "$1" <<JSON
{
  "schema_version": 1,
  "dag_root_computed": "$2"
}
JSON
}

# write_receipt <outfile> <anchored_hex>  (combined memo fya1c3:<hex> + dag_root_hash)
write_receipt() {
	cat > "$1" <<JSON
{
  "schema_version": 2,
  "cycle_number": 3,
  "dag_root_hash": "$2",
  "memo_prefix": "fya1c3",
  "anchor": {
    "actions": [
      {"branch": "identity",         "memo": "fya1c3-id:1111", "root_hex": "1111"},
      {"branch": "dag_root_summary", "memo": "fya1c3:$2", "root_hex": "$2"}
    ]
  }
}
JSON
}

run_checker() {
	# All fixture wiring comes through env; the checker never touches the network.
	# FYD_RETRY_SLEEP=0 always: the suite must never actually sleep between
	# retry attempts. STUB_STATE_DIR=$BASE gives the stub a place to record
	# per-URL attempt counts (see the stub above).
	#
	# FY_LIVE=1 on every case. This suite's subject is the alert/dedup DECISION
	# (which exit code alerts, when the 6h window suppresses, when recovery
	# re-arms); since the C3 rollout (2026-08-06) a dry FY_LIVE suppresses both
	# the send and the dedup write, so every "expected N alerts" assertion
	# below would pass trivially at N=0 and stop measuring the logic it exists
	# to protect. The suppressed direction is covered by
	# tests/side-effects-callers/test-anchor-cycle-side-effects.sh.
	PATH="$NOTIFY_FAKE_PATH" \
	FY_LIVE=1 \
	FYD_CURL="$STUB" \
	ANCHOR_PUBLISH_HEALTH_LOG="$LOG" \
	ANCHOR_PUBLISH_HEALTH_MISMATCH_STATE="$MISMATCH_STATE" \
	ANCHOR_PUBLISH_HEALTH_MISMATCH_SUPPRESS_SEC="${ANCHOR_PUBLISH_HEALTH_MISMATCH_SUPPRESS_SEC:-21600}" \
	ANCHOR_SOURCE_URL="https://example.test/api/anchor-source.json" \
	ANCHOR_RECEIPT_URL="https://example.test/api/anchor-receipt.json" \
	SRC_BODY_FILE="${SRC_BODY_FILE:-}" SRC_CODE="${SRC_CODE:-200}" SRC_CODE_SEQ="${SRC_CODE_SEQ:-}" \
	RCPT_BODY_FILE="${RCPT_BODY_FILE:-}" RCPT_CODE="${RCPT_CODE:-200}" RCPT_CODE_SEQ="${RCPT_CODE_SEQ:-}" \
	STUB_STATE_DIR="$BASE" \
	FYD_RETRY_SLEEP=0 \
	FYD_FETCH_ATTEMPTS="${FYD_FETCH_ATTEMPTS:-3}" \
		bash "$CHECKER" "$@"
}
alerts() { notify_alert_lines; }
src_calls()  { cat "$BASE/src.count"  2>/dev/null || echo 0; }
rcpt_calls() { cat "$BASE/rcpt.count" 2>/dev/null || echo 0; }

# ---- case 1: 200 + dag matches on-chain anchored root -> OK (exit 0) ----------
setup
SRC_BODY_FILE="$BASE/src.json"; RCPT_BODY_FILE="$BASE/rcpt.json"
write_source  "$SRC_BODY_FILE"  "$ROOT_MATCH"
write_receipt "$RCPT_BODY_FILE" "$ROOT_MATCH"
SRC_CODE=200 RCPT_CODE=200 run_checker >/dev/null 2>&1
RC=$?
[ "$RC" -eq 0 ] \
	&& ok "match: 200 + dag matches -> exit 0" \
	|| bad "match: expected exit 0, got $RC"
[ -n "$(alerts)" ] \
	&& bad "match: no alert fired on the healthy path (alerts: $(alerts))" \
	|| ok "match: no alert fired on the healthy path"
[ "$(src_calls)" -eq 1 ] \
	&& ok "match: first-attempt 200 makes exactly 1 curl call (no needless retry)" \
	|| bad "match: expected 1 source curl call, got $(src_calls)"
teardown

# ---- case 2: 200 but dag MISMATCH (the stale-publish case) -> alert exit 3 ----
setup
SRC_BODY_FILE="$BASE/src.json"; RCPT_BODY_FILE="$BASE/rcpt.json"
write_source  "$SRC_BODY_FILE"  "$ROOT_STALE"   # served file is stale
write_receipt "$RCPT_BODY_FILE" "$ROOT_MATCH"   # on-chain anchored the real root
OUT="$(SRC_CODE=200 RCPT_CODE=200 run_checker 2>&1)"
RC=$?
[ "$RC" -eq 3 ] \
	&& ok "stale: 200 + dag mismatch -> exit 3" \
	|| bad "stale: expected exit 3, got $RC"
echo "$OUT" | grep -q 'content mismatch' \
	&& ok "stale: alert says content mismatch" \
	|| bad "stale: alert missing 'content mismatch' (out: $OUT)"
[ -s "$LOG" ] && grep -q 'ERROR content mismatch' "$LOG" \
	&& ok "stale: mismatch persisted to log" \
	|| bad "stale: mismatch not in log"
alerts | grep -q '^high|' \
	&& ok "stale: high-priority alert fired" \
	|| bad "stale: high-priority alert fired (alerts: $(alerts))"
alerts | grep -q 'exit 3' \
	&& ok "stale: alert surfaces exit code 3" \
	|| bad "stale: alert surfaces exit code 3 (alerts: $(alerts))"
[ "$(src_calls)" -eq 1 ] \
	&& ok "stale: content mismatch is not masked/delayed by the retry loop (1 curl call, immediate exit 3)" \
	|| bad "stale: expected 1 source curl call (200 on first try), got $(src_calls)"
teardown

# ---- case 3: source not served (non-200) -> alert exit 2, no recover ----------
setup
SRC_BODY_FILE="$BASE/src.json"; RCPT_BODY_FILE="$BASE/rcpt.json"
write_source  "$SRC_BODY_FILE"  "$ROOT_MATCH"
write_receipt "$RCPT_BODY_FILE" "$ROOT_MATCH"
OUT="$(SRC_CODE=404 RCPT_CODE=200 run_checker 2>&1)"
RC=$?
[ "$RC" -eq 2 ] \
	&& ok "not-served: non-200 -> exit 2" \
	|| bad "not-served: expected exit 2, got $RC"
echo "$OUT" | grep -q 'no host recover' \
	&& ok "not-served: alert states alert-only (no recover)" \
	|| bad "not-served: alert missing no-recover note (out: $OUT)"
alerts | grep -q '^high|' \
	&& ok "not-served: high-priority alert fired" \
	|| bad "not-served: high-priority alert fired (alerts: $(alerts))"
alerts | grep -q 'exit 2' \
	&& ok "not-served: alert surfaces exit code 2" \
	|| bad "not-served: alert surfaces exit code 2 (alerts: $(alerts))"
[ "$(src_calls)" -eq 3 ] \
	&& ok "not-served: constant non-200 exhausts all FYD_FETCH_ATTEMPTS (3) before failing" \
	|| bad "not-served: expected 3 source curl calls, got $(src_calls)"
[ "$(alerts | wc -l | tr -d ' ')" -eq 1 ] \
	&& ok "not-served: exactly one alert fired (retries do not alert per-attempt)" \
	|| bad "not-served: expected exactly 1 alert, got $(alerts | wc -l | tr -d ' ') (alerts: $(alerts))"
teardown

# ---- case 4: source 200 but receipt unavailable -> warn exit 4 ----------------
setup
SRC_BODY_FILE="$BASE/src.json"; RCPT_BODY_FILE="$BASE/rcpt.json"
write_source  "$SRC_BODY_FILE"  "$ROOT_MATCH"
write_receipt "$RCPT_BODY_FILE" "$ROOT_MATCH"
OUT="$(SRC_CODE=200 RCPT_CODE=503 run_checker 2>&1)"
RC=$?
[ "$RC" -eq 4 ] \
	&& ok "no-receipt: cannot content-verify -> exit 4" \
	|| bad "no-receipt: expected exit 4, got $RC"
echo "$OUT" | grep -q 'cannot content-verify' \
	&& ok "no-receipt: alert says cannot content-verify" \
	|| bad "no-receipt: alert missing (out: $OUT)"
alerts | grep -q '^high|' \
	&& ok "no-receipt: high-priority alert fired" \
	|| bad "no-receipt: high-priority alert fired (alerts: $(alerts))"
alerts | grep -q 'exit 4' \
	&& ok "no-receipt: alert surfaces exit code 4" \
	|| bad "no-receipt: alert surfaces exit code 4 (alerts: $(alerts))"
teardown

# ---- case 5: source 200 but body unparseable -> alert exit 5 ------------------
setup
SRC_BODY_FILE="$BASE/src.json"; RCPT_BODY_FILE="$BASE/rcpt.json"
printf 'not json at all' > "$SRC_BODY_FILE"
write_receipt "$RCPT_BODY_FILE" "$ROOT_MATCH"
RC=0; SRC_CODE=200 RCPT_CODE=200 run_checker >/dev/null 2>&1 || RC=$?
[ "$RC" -eq 5 ] \
	&& ok "corrupt-source: unparseable -> exit 5" \
	|| bad "corrupt-source: expected exit 5, got $RC"
alerts | grep -q '^high|' \
	&& ok "corrupt-source: high-priority alert fired" \
	|| bad "corrupt-source: high-priority alert fired (alerts: $(alerts))"
alerts | grep -q 'exit 5' \
	&& ok "corrupt-source: alert surfaces exit code 5" \
	|| bad "corrupt-source: alert surfaces exit code 5 (alerts: $(alerts))"
teardown

# ---- case 6: receipt fallback to dag_root_hash (no dag_root_summary action) ---
setup
SRC_BODY_FILE="$BASE/src.json"; RCPT_BODY_FILE="$BASE/rcpt.json"
write_source "$SRC_BODY_FILE" "$ROOT_MATCH"
cat > "$RCPT_BODY_FILE" <<JSON
{ "schema_version": 2, "dag_root_hash": "$ROOT_MATCH", "anchor": { "actions": [] } }
JSON
SRC_CODE=200 RCPT_CODE=200 run_checker >/dev/null 2>&1
RC=$?
[ "$RC" -eq 0 ] \
	&& ok "fallback: dag_root_hash used when no summary action -> exit 0" \
	|| bad "fallback: expected exit 0, got $RC"
[ -n "$(alerts)" ] \
	&& bad "fallback: no alert fired on the healthy path (alerts: $(alerts))" \
	|| ok "fallback: no alert fired on the healthy path"
teardown

# ---- case 8 (D1): transient-then-success on the SOURCE fetch -> exit 0, no alert
# First attempt curl-fails (000), second attempt is 200 with a matching body.
# One success within FYD_FETCH_ATTEMPTS must heal silently — this is the exact
# 2026-07-15 16:00 UTC false-alarm scenario (single cross-region blip).
setup
SRC_BODY_FILE="$BASE/src.json"; RCPT_BODY_FILE="$BASE/rcpt.json"
write_source  "$SRC_BODY_FILE"  "$ROOT_MATCH"
write_receipt "$RCPT_BODY_FILE" "$ROOT_MATCH"
SRC_CODE_SEQ="000 200" RCPT_CODE=200 run_checker >/dev/null 2>&1
RC=$?
[ "$RC" -eq 0 ] \
	&& ok "transient-source: 000 then 200 heals silently -> exit 0" \
	|| bad "transient-source: expected exit 0, got $RC"
[ -n "$(alerts)" ] \
	&& bad "transient-source: no alert fired after the retry heals (alerts: $(alerts))" \
	|| ok "transient-source: no alert fired after the retry heals"
[ "$(src_calls)" -eq 2 ] \
	&& ok "transient-source: exactly 2 curl calls (stopped retrying once 200 arrived)" \
	|| bad "transient-source: expected 2 source curl calls, got $(src_calls)"
teardown

# ---- case 9 (D1): all FYD_FETCH_ATTEMPTS fail on the SOURCE fetch -> exit 2 ---
# Every attempt curl-fails (000) — the persistent-outage case, distinct from
# case 8's single blip. Must still alert exactly once after exhausting retries.
setup
SRC_BODY_FILE="$BASE/src.json"; RCPT_BODY_FILE="$BASE/rcpt.json"
write_source  "$SRC_BODY_FILE"  "$ROOT_MATCH"
write_receipt "$RCPT_BODY_FILE" "$ROOT_MATCH"
OUT="$(SRC_CODE_SEQ="000 000 000" RCPT_CODE=200 run_checker 2>&1)"
RC=$?
[ "$RC" -eq 2 ] \
	&& ok "persistent-outage: 000 on every attempt -> exit 2" \
	|| bad "persistent-outage: expected exit 2, got $RC"
echo "$OUT" | grep -q 'HTTP=000' \
	&& ok "persistent-outage: alert/log names the final attempt's HTTP=000" \
	|| bad "persistent-outage: alert/log missing HTTP=000 (out: $OUT)"
[ "$(src_calls)" -eq 3 ] \
	&& ok "persistent-outage: exhausted exactly FYD_FETCH_ATTEMPTS (3) source curl calls" \
	|| bad "persistent-outage: expected 3 source curl calls, got $(src_calls)"
[ "$(alerts | wc -l | tr -d ' ')" -eq 1 ] \
	&& ok "persistent-outage: exactly one alert fired" \
	|| bad "persistent-outage: expected exactly 1 alert, got $(alerts | wc -l | tr -d ' ') (alerts: $(alerts))"
teardown

# ---- case 10 (D1): retry also applies to the RECEIPT fetch (exit-4 path) ------
setup
SRC_BODY_FILE="$BASE/src.json"; RCPT_BODY_FILE="$BASE/rcpt.json"
write_source  "$SRC_BODY_FILE"  "$ROOT_MATCH"
write_receipt "$RCPT_BODY_FILE" "$ROOT_MATCH"
SRC_CODE=200 RCPT_CODE_SEQ="000 200" run_checker >/dev/null 2>&1
RC=$?
[ "$RC" -eq 0 ] \
	&& ok "transient-receipt: 000 then 200 on the receipt heals silently -> exit 0" \
	|| bad "transient-receipt: expected exit 0, got $RC"
[ -n "$(alerts)" ] \
	&& bad "transient-receipt: no alert fired after the retry heals (alerts: $(alerts))" \
	|| ok "transient-receipt: no alert fired after the retry heals"
[ "$(rcpt_calls)" -eq 2 ] \
	&& ok "transient-receipt: exactly 2 curl calls on the receipt fetch" \
	|| bad "transient-receipt: expected 2 receipt curl calls, got $(rcpt_calls)"
teardown

# ---- case 11 (D2): default LOG path is repo-local, not /var/log ---------------
# Unset ANCHOR_PUBLISH_HEALTH_LOG entirely so the checker's own default
# applies. /var/log is not <deploy_user>-writable on the host (the historical bug);
# the repo-local logs/ dir (provisioned <deploy_user>:<deploy_user> by
# install-host-log-dir.sh) must be used instead, and must actually receive
# the write.
setup
DEFAULT_LOG="${REPO_ROOT}/logs/anchor-publish-health.log"
rm -f "$DEFAULT_LOG"
SRC_BODY_FILE="$BASE/src.json"; RCPT_BODY_FILE="$BASE/rcpt.json"
write_source  "$SRC_BODY_FILE"  "$ROOT_MATCH"
write_receipt "$RCPT_BODY_FILE" "$ROOT_MATCH"
PATH="$NOTIFY_FAKE_PATH" FY_LIVE=1 FYD_CURL="$STUB" \
ANCHOR_SOURCE_URL="https://example.test/api/anchor-source.json" \
ANCHOR_RECEIPT_URL="https://example.test/api/anchor-receipt.json" \
SRC_BODY_FILE="$SRC_BODY_FILE" SRC_CODE=404 SRC_CODE_SEQ="" \
RCPT_BODY_FILE="$RCPT_BODY_FILE" RCPT_CODE=200 RCPT_CODE_SEQ="" \
STUB_STATE_DIR="$BASE" FYD_RETRY_SLEEP=0 FYD_FETCH_ATTEMPTS=1 \
	bash "$CHECKER" >/dev/null 2>&1
RC=$?
[ "$RC" -eq 2 ] \
	&& ok "default-log: unrelated sanity check, still exit 2 on not-served" \
	|| bad "default-log: expected exit 2, got $RC"
if [ -w "$(dirname "$DEFAULT_LOG")" ]; then
	[ -f "$DEFAULT_LOG" ] && grep -q 'not served' "$DEFAULT_LOG" \
		&& ok "default-log: default LOG path (repo-local logs/) actually received the write" \
		|| bad "default-log: expected $DEFAULT_LOG to contain the failure line"
else
	echo "SKIP  default-log: ${REPO_ROOT}/logs not writable in this environment (unexpected in a dev checkout)"
fi
rm -f "$DEFAULT_LOG"
teardown

# ---- case 12 (D3): same mismatch signature twice in a row -> exactly 1 alert --
# 8/4 cycle-4 transition scenario: the new anchor-source.json publishes before
# the matching receipt does, so every 15-min tick mismatches with the SAME
# (served, anchored) pair until the receipt catches up. The second (and any
# further) tick with the identical signature must NOT re-fire fyd_notify, but
# the exit code and log line stay unconditional on every tick.
setup
SRC_BODY_FILE="$BASE/src.json"; RCPT_BODY_FILE="$BASE/rcpt.json"
write_source  "$SRC_BODY_FILE"  "$ROOT_STALE"
write_receipt "$RCPT_BODY_FILE" "$ROOT_MATCH"
SRC_CODE=200 RCPT_CODE=200 run_checker >/dev/null 2>&1
RC1=$?
SRC_CODE=200 RCPT_CODE=200 run_checker >/dev/null 2>&1
RC2=$?
[ "$RC1" -eq 3 ] && [ "$RC2" -eq 3 ] \
	&& ok "dedup: both ticks still exit 3 (exit code unaffected by dedup)" \
	|| bad "dedup: expected exit 3 on both ticks, got RC1=$RC1 RC2=$RC2"
[ "$(alerts | wc -l | tr -d ' ')" -eq 1 ] \
	&& ok "dedup: identical signature back-to-back fires exactly 1 alert" \
	|| bad "dedup: expected exactly 1 alert across 2 identical-signature ticks, got $(alerts | wc -l | tr -d ' ') (alerts: $(alerts))"
[ -s "$LOG" ] && [ "$(grep -c 'ERROR content mismatch' "$LOG")" -ge 2 ] \
	&& ok "dedup: content-mismatch log line still written on the suppressed tick" \
	|| bad "dedup: expected 2+ 'ERROR content mismatch' log lines, log: $(cat "$LOG" 2>/dev/null)"
[ -r "$MISMATCH_STATE" ] \
	&& ok "dedup: state file persisted after the alerting tick" \
	|| bad "dedup: expected $MISMATCH_STATE to exist"
teardown

# ---- case 13 (D3): a DIFFERENT mismatch signature re-alerts immediately ------
# Same setup as case 12, but the second tick's on-chain anchored root changes
# (a different stale/incorrect pair) — this must NOT be suppressed by the
# first tick's dedup state; a changed signature is effectively a new anomaly.
setup
SRC_BODY_FILE="$BASE/src.json"; RCPT_BODY_FILE="$BASE/rcpt.json"
write_source  "$SRC_BODY_FILE"  "$ROOT_STALE"
write_receipt "$RCPT_BODY_FILE" "$ROOT_MATCH"
SRC_CODE=200 RCPT_CODE=200 run_checker >/dev/null 2>&1
ROOT_OTHER="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
write_receipt "$RCPT_BODY_FILE" "$ROOT_OTHER"   # anchored root changed -> new signature
SRC_CODE=200 RCPT_CODE=200 run_checker >/dev/null 2>&1
RC=$?
[ "$RC" -eq 3 ] \
	&& ok "signature-change: second (different-signature) tick still exit 3" \
	|| bad "signature-change: expected exit 3, got $RC"
[ "$(alerts | wc -l | tr -d ' ')" -eq 2 ] \
	&& ok "signature-change: a changed mismatch signature re-alerts immediately (2 total alerts)" \
	|| bad "signature-change: expected 2 alerts (one per distinct signature), got $(alerts | wc -l | tr -d ' ') (alerts: $(alerts))"
teardown

# ---- case 14 (D3): recovery clears dedup state; the SAME signature recurring
# after a recovery alerts immediately again (not suppressed by the stale
# pre-recovery window) ----------------------------------------------------
setup
SRC_BODY_FILE="$BASE/src.json"; RCPT_BODY_FILE="$BASE/rcpt.json"
write_source  "$SRC_BODY_FILE"  "$ROOT_STALE"
write_receipt "$RCPT_BODY_FILE" "$ROOT_MATCH"
SRC_CODE=200 RCPT_CODE=200 run_checker >/dev/null 2>&1   # tick 1: mismatch, alert #1
[ -r "$MISMATCH_STATE" ] \
	&& ok "recovery: dedup state exists after the initial mismatch alert" \
	|| bad "recovery: expected $MISMATCH_STATE to exist after tick 1"
write_source "$SRC_BODY_FILE" "$ROOT_MATCH"              # tick 2: recovers (matches receipt)
SRC_CODE=200 RCPT_CODE=200 run_checker >/dev/null 2>&1
RC_RECOVER=$?
[ "$RC_RECOVER" -eq 0 ] \
	&& ok "recovery: recovery tick exits 0" \
	|| bad "recovery: expected exit 0 on the recovery tick, got $RC_RECOVER"
[ -r "$MISMATCH_STATE" ] \
	&& bad "recovery: dedup state should be CLEARED on recovery (still present: $(cat "$MISMATCH_STATE" 2>/dev/null))" \
	|| ok "recovery: dedup state cleared on recovery (exit 0)"
write_source "$SRC_BODY_FILE" "$ROOT_STALE"              # tick 3: same signature as tick 1, recurs
SRC_CODE=200 RCPT_CODE=200 run_checker >/dev/null 2>&1
RC_RECUR=$?
[ "$RC_RECUR" -eq 3 ] \
	&& ok "recovery: the recurrence tick exits 3" \
	|| bad "recovery: expected exit 3 on the recurrence tick, got $RC_RECUR"
[ "$(alerts | wc -l | tr -d ' ')" -eq 2 ] \
	&& ok "recovery: the SAME signature recurring after a recovery alerts immediately again (2 total alerts: initial + post-recovery)" \
	|| bad "recovery: expected 2 alerts (initial + post-recovery recurrence), got $(alerts | wc -l | tr -d ' ') (alerts: $(alerts))"
teardown

# ---- case 15 (D3): once the suppress window elapses, the SAME signature ------
# re-alerts (a persisting mismatch is not silenced forever — it re-pages on
# each window boundary). Simulated deterministically by writing a dedup
# state file whose window_started_epoch is already far in the past, rather
# than sleeping for the (default 6h) window in a test.
setup
SRC_BODY_FILE="$BASE/src.json"; RCPT_BODY_FILE="$BASE/rcpt.json"
write_source  "$SRC_BODY_FILE"  "$ROOT_STALE"
write_receipt "$RCPT_BODY_FILE" "$ROOT_MATCH"
mkdir -p "$(dirname "$MISMATCH_STATE")"
PAST_EPOCH=$(( $(date -u +%s) - 999999 ))
cat > "$MISMATCH_STATE" <<JSON
{"signature":"${ROOT_STALE}:${ROOT_MATCH}","window_started_epoch":${PAST_EPOCH},"window_started_at":"1970-01-01T00:00:00Z","suppress_window_sec":21600}
JSON
SRC_CODE=200 RCPT_CODE=200 run_checker >/dev/null 2>&1
RC=$?
[ "$RC" -eq 3 ] \
	&& ok "window-elapsed: still exit 3" \
	|| bad "window-elapsed: expected exit 3, got $RC"
[ "$(alerts | wc -l | tr -d ' ')" -eq 1 ] \
	&& ok "window-elapsed: same signature re-alerts once the suppress window has elapsed" \
	|| bad "window-elapsed: expected 1 alert (window elapsed = re-arm), got $(alerts | wc -l | tr -d ' ') (alerts: $(alerts))"
teardown

# ---- case 16 (D3 hardening): a FUTURE window_started_epoch must not suppress
# forever. A corrupted/tampered state file with a future timestamp would make
# `now_epoch - prev_epoch` negative, which can never reach the (positive)
# suppress threshold — without the fix's clamp, this signature would be
# suppressed permanently (fail toward silence). Must instead fail open and
# alert immediately, exactly as if the epoch were absent/invalid.
setup
SRC_BODY_FILE="$BASE/src.json"; RCPT_BODY_FILE="$BASE/rcpt.json"
write_source  "$SRC_BODY_FILE"  "$ROOT_STALE"
write_receipt "$RCPT_BODY_FILE" "$ROOT_MATCH"
mkdir -p "$(dirname "$MISMATCH_STATE")"
FUTURE_EPOCH=$(( $(date -u +%s) + 999999 ))
cat > "$MISMATCH_STATE" <<JSON
{"signature":"${ROOT_STALE}:${ROOT_MATCH}","window_started_epoch":${FUTURE_EPOCH},"window_started_at":"2099-01-01T00:00:00Z","suppress_window_sec":21600}
JSON
SRC_CODE=200 RCPT_CODE=200 run_checker >/dev/null 2>&1
RC=$?
[ "$RC" -eq 3 ] \
	&& ok "future-epoch: still exit 3" \
	|| bad "future-epoch: expected exit 3, got $RC"
[ "$(alerts | wc -l | tr -d ' ')" -eq 1 ] \
	&& ok "future-epoch: a corrupted future window_started_epoch fails OPEN (alerts immediately) instead of suppressing forever" \
	|| bad "future-epoch: expected 1 alert (fail-open), got $(alerts | wc -l | tr -d ' ') (alerts: $(alerts))"
teardown

# ---- case 17 (D3 hardening): a non-numeric ANCHOR_PUBLISH_HEALTH_MISMATCH_SUPPRESS_SEC
# must fail toward alerting, not toward suppression. Without validation, the
# arithmetic comparison `[ N -ge "garbage" ]` errors (non-zero exit, "false"
# in the enclosing `if`), which falls through to the suppress branch — i.e.
# a misconfigured env var would silently swallow every future alert for this
# signature. Must instead bypass the window entirely and alert immediately.
setup
SRC_BODY_FILE="$BASE/src.json"; RCPT_BODY_FILE="$BASE/rcpt.json"
write_source  "$SRC_BODY_FILE"  "$ROOT_STALE"
write_receipt "$RCPT_BODY_FILE" "$ROOT_MATCH"
mkdir -p "$(dirname "$MISMATCH_STATE")"
NOW_EPOCH_C17=$(date -u +%s)
cat > "$MISMATCH_STATE" <<JSON
{"signature":"${ROOT_STALE}:${ROOT_MATCH}","window_started_epoch":${NOW_EPOCH_C17},"window_started_at":"now","suppress_window_sec":"garbage"}
JSON
ANCHOR_PUBLISH_HEALTH_MISMATCH_SUPPRESS_SEC="not-a-number" \
	SRC_CODE=200 RCPT_CODE=200 run_checker >/dev/null 2>&1
RC=$?
[ "$RC" -eq 3 ] \
	&& ok "bad-suppress-sec: still exit 3" \
	|| bad "bad-suppress-sec: expected exit 3, got $RC"
[ "$(alerts | wc -l | tr -d ' ')" -eq 1 ] \
	&& ok "bad-suppress-sec: non-numeric suppress-window env fails OPEN (alerts immediately) instead of silently suppressing" \
	|| bad "bad-suppress-sec: expected 1 alert (fail-open), got $(alerts | wc -l | tr -d ' ') (alerts: $(alerts))"
teardown

# ---- case 7: dead auto-recover removed (no live push-to-web-host invocation) --
# The header comment may still NAME push-to-web-host.sh to explain why recovery
# was removed; what must be gone is any executable (non-comment) call to it.
if grep -vE '^\s*#' "$CHECKER" | grep -q 'push-to-web-host'; then
	bad "dead-recover: live push-to-web-host.sh invocation still present in checker"
else
	ok "dead-recover: no executable push-to-web-host.sh call (auto-recover removed)"
fi

# ---- case B-P5 (fetch-retry): --max-time value and 4xx-is-retried ------------
# Pins the fetch() contract that the shared library must keep: curl is called
# with --max-time 15, and (unlike pulsevm-upstream) a 4xx IS retried.
setup
SRC_BODY_FILE="$BASE/src.json"; RCPT_BODY_FILE="$BASE/rcpt.json"
write_source  "$SRC_BODY_FILE"  "$ROOT_MATCH"
write_receipt "$RCPT_BODY_FILE" "$ROOT_MATCH"
REAL_STUB="$STUB"
STUB="$BASE/args-stub.sh"
cat > "$STUB" <<WRAPEOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$BASE/args.log"
exec "$REAL_STUB" "\$@"
WRAPEOF
chmod +x "$STUB"
SRC_CODE_SEQ="404 200" RCPT_CODE=200 run_checker >/dev/null 2>&1
RC=$?
[ "$RC" -eq 0 ] \
	&& ok "bp5: 404 then 200 on the source is retried and heals -> exit 0" \
	|| bad "bp5: expected exit 0, got $RC"
[ "$(src_calls)" -eq 2 ] \
	&& ok "bp5: 404 is retried (exactly 2 source curl calls; no --no-retry-4xx here)" \
	|| bad "bp5: expected 2 source curl calls, got $(src_calls)"
[ "$(grep -c -- '--max-time 15 ' "$BASE/args.log" 2>/dev/null)" -ge 1 ] && ! grep -v -- '--max-time 15 ' "$BASE/args.log" | grep -q . \
	&& ok "bp5: every curl call carries --max-time 15" \
	|| bad "bp5: curl calls did not all carry --max-time 15 ($(sort -u "$BASE/args.log" | head -3 | tr '\n' ';'))"
teardown

# ---- case bp6: the fetch-retry library is unreadable -> exit 6 --------
# Exercised on a COPY of the checker in a scripts/ tree of its own that has the
# real side-effects library (symlinked) but NO scripts/lib/fetch-retry.sh, so the
# real library is never touched or moved and the side-effects check is passed.
setup
NOFR_DIR="$BASE/nofr"
mkdir -p "$NOFR_DIR/scripts/lib"
cp "$CHECKER" "$NOFR_DIR/scripts/check-anchor-publish-health.sh"
ln -sf "${REPO_ROOT}/scripts/lib/side-effects.sh" "$NOFR_DIR/scripts/lib/side-effects.sh"
NOFR_RC=0
NOFR_OUT="$(bash "$NOFR_DIR/scripts/check-anchor-publish-health.sh" 2>&1)" || NOFR_RC=$?
[ "$NOFR_RC" -eq 6 ] \
	&& ok "bp6: an unreadable fetch-retry library refuses to run (exit 6) rather than running without retries" \
	|| bad "bp6: expected exit 6, got $NOFR_RC (out: $NOFR_OUT)"
echo "$NOFR_OUT" | grep -q 'fetch-retry library not readable' \
	&& ok "bp6: the refusal names the missing fetch-retry library" \
	|| bad "bp6: refusal message missing (out: $NOFR_OUT)"
teardown

# ---- case bp6b: the fetch-retry library is readable but fails to load -> exit 6 ----
# Same scripts/ tree as bp6, but scripts/lib/fetch-retry.sh EXISTS and has a
# syntax error, so the `-r` test passes and only the `.` itself fails. The run
# is live (FY_LIVE=1) with the curl stub and the notify stub wired in, so an
# unguarded checker would carry on without the library and visibly write its
# log, its state and an alert; the guarded one must stop with the same refusal
# bp6 sees, before any curl call and before writing anything.
setup
NOFR_DIR="$BASE/nofr"
mkdir -p "$NOFR_DIR/scripts/lib"
cp "$CHECKER" "$NOFR_DIR/scripts/check-anchor-publish-health.sh"
ln -sf "${REPO_ROOT}/scripts/lib/side-effects.sh" "$NOFR_DIR/scripts/lib/side-effects.sh"
printf 'fy_fetch_retry() {\n\tif then fi\n' > "$NOFR_DIR/scripts/lib/fetch-retry.sh"
NOFR_RC=0
NOFR_OUT="$(PATH="$NOTIFY_FAKE_PATH" FY_LIVE=1 FYD_CURL="$STUB" \
	ANCHOR_PUBLISH_HEALTH_LOG="$LOG" ANCHOR_PUBLISH_HEALTH_MISMATCH_STATE="$MISMATCH_STATE" \
	ANCHOR_SOURCE_URL="https://example.test/api/anchor-source.json" \
	ANCHOR_RECEIPT_URL="https://example.test/api/anchor-receipt.json" \
	STUB_STATE_DIR="$BASE" FYD_RETRY_SLEEP=0 FYD_FETCH_ATTEMPTS=3 \
	bash "$NOFR_DIR/scripts/check-anchor-publish-health.sh" 2>&1)" || NOFR_RC=$?
[ "$NOFR_RC" -eq 6 ] \
	&& ok "bp6b: a fetch-retry library that fails to load refuses to run (exit 6), the same code as an unreadable one" \
	|| bad "bp6b: expected exit 6, got $NOFR_RC (out: $NOFR_OUT)"
printf '%s\n' "$NOFR_OUT" | grep -Fxq "check-anchor-publish-health: FATAL: fetch-retry library not readable at $NOFR_DIR/scripts/../scripts/lib/fetch-retry.sh" \
	&& ok "bp6b: the refusal is the same FATAL line bp6 sees" \
	|| bad "bp6b: FATAL line missing (out: $NOFR_OUT)"
[ ! -e "$LOG" ] && [ ! -e "$MISMATCH_STATE" ] && [ "$(notify_fake_put_count)" -eq 0 ] \
	&& ok "bp6b: no log, no state file and no alert was written" \
	|| bad "bp6b: the checker wrote a log, a state file or an alert"
teardown

# ---- case bp6c: a library that defines fy_fetch_retry and then fails to load -> no curl ----
# bp6b's library defines nothing, so even an unguarded checker never reaches curl
# and "no curl call" could not fail there. Here the library is the real one with a
# syntax error appended: fy_fetch_retry IS defined when the source fails, so a
# checker that carries on would fetch through the curl stub. The guarded one stops
# first (same exit code, same FATAL line) and the stub is never called.
setup
NOFR_DIR="$BASE/nofr"
mkdir -p "$NOFR_DIR/scripts/lib"
cp "$CHECKER" "$NOFR_DIR/scripts/check-anchor-publish-health.sh"
ln -sf "${REPO_ROOT}/scripts/lib/side-effects.sh" "$NOFR_DIR/scripts/lib/side-effects.sh"
{ cat "${REPO_ROOT}/scripts/lib/fetch-retry.sh"; printf '\nif then fi\n'; } > "$NOFR_DIR/scripts/lib/fetch-retry.sh"
NOFR_RC=0
NOFR_OUT="$(PATH="$NOTIFY_FAKE_PATH" FY_LIVE=1 FYD_CURL="$STUB" \
	ANCHOR_PUBLISH_HEALTH_LOG="$LOG" ANCHOR_PUBLISH_HEALTH_MISMATCH_STATE="$MISMATCH_STATE" \
	ANCHOR_SOURCE_URL="https://example.test/api/anchor-source.json" \
	ANCHOR_RECEIPT_URL="https://example.test/api/anchor-receipt.json" \
	STUB_STATE_DIR="$BASE" FYD_RETRY_SLEEP=0 FYD_FETCH_ATTEMPTS=3 \
	bash "$NOFR_DIR/scripts/check-anchor-publish-health.sh" 2>&1)" || NOFR_RC=$?
[ "$NOFR_RC" -eq 6 ] \
	&& ok "bp6c: a library that defines fy_fetch_retry and then fails to load still refuses to run (exit 6)" \
	|| bad "bp6c: expected exit 6, got $NOFR_RC (out: $NOFR_OUT)"
printf '%s\n' "$NOFR_OUT" | grep -Fxq "check-anchor-publish-health: FATAL: fetch-retry library not readable at $NOFR_DIR/scripts/../scripts/lib/fetch-retry.sh" \
	&& ok "bp6c: the refusal is the same FATAL line bp6 sees" \
	|| bad "bp6c: FATAL line missing (out: $NOFR_OUT)"
[ "$(src_calls)" -eq 0 ] && [ ! -e "$BASE/rcpt.count" ] \
	&& ok "bp6c: no curl call was made" \
	|| bad "bp6c: curl was called (source: $(src_calls))"
teardown

# ---- case bp7: a malformed FYD_FETCH_ATTEMPTS is not a 200 -> exit 2, alerts ---
# Every served fixture below is a healthy 200. The checker still fails (and
# alerts) because fy_fetch_retry rejects the value with 64 and an empty stdout,
# which the unchanged "HTTP != 200" branch treats as not served. No curl call.
setup
SRC_BODY_FILE="$BASE/src.json"; RCPT_BODY_FILE="$BASE/rcpt.json"
write_source  "$SRC_BODY_FILE"  "$ROOT_MATCH"
write_receipt "$RCPT_BODY_FILE" "$ROOT_MATCH"
OUT="$(FYD_FETCH_ATTEMPTS=abc SRC_CODE=200 RCPT_CODE=200 run_checker 2>&1)"
RC=$?
[ "$RC" -eq 2 ] \
	&& ok "bp7: malformed FYD_FETCH_ATTEMPTS with healthy 200s -> exit 2 (not served branch)" \
	|| bad "bp7: expected exit 2, got $RC (out: $OUT)"
alerts | grep -q 'exit 2' \
	&& ok "bp7: the failure enters the alert path (alert surfaces exit code 2)" \
	|| bad "bp7: alert missing (alerts: $(alerts))"
[ "$(src_calls)" -eq 0 ] \
	&& ok "bp7: no curl call was made" \
	|| bad "bp7: expected 0 source curl calls, got $(src_calls)"
teardown

# ---- summary -----------------------------------------------------------------
echo "test-check-anchor-publish-health.sh summary: PASS=$PASS  FAIL=$FAIL"
if [ "$FAIL" -eq 0 ]; then
	echo "RESULT: PASS"
	exit 0
fi
echo "RESULT: FAIL"
exit 1
