#!/usr/bin/env bash
# tests/anomalies/test-candidate-state.sh
#
# Unit tests for K-3 candidate-state model + GLOBAL_RC priority helper +
# "state moves only when fyd_notify returns 0" + commit-skip behaviour.
#
# Strategy: extract the K-3 helpers from check-anomalies.sh into a sourcable
# file, then exercise each one in this test's own subshell (= no nested
# `bash -c` so $TMP and the fake-curl env propagate correctly).
#
# Hard constraints:
#   - No production state, lock, counter, marker, or quarantine file is read
#     or written. Everything lives under a per-test mktemp dir.
#   - No real put. The notify route is the real lib over
#     tests/lib/notify-fakes.sh: a fake curl answers a chosen HTTP code.

set -uo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
. "$REPO/tests/lib/assert.sh"

. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/../.." && pwd)/tests/lib/tmpdir-guard.sh"
TMP="$(tg_make_tmpdir candidate-state)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
. "$REPO/tests/lib/notify-fakes.sh"
notify_fake_setup "$TMP" || exit 1
trap 'notify_fake_cleanup; tg_remove_tmpdir "$TMP"' EXIT

export TMP
# The fake curl/logger/stat go first on PATH for every subshell below.
export PATH="$NOTIFY_FAKE_PATH"

FAILURES=()

assert_eq() {
  local label="$1" expected="$2" actual="$3" shown
  shown="$(printf '%-60s expected=%s actual=%s' "$label" "$expected" "$actual")"
  if [ "$expected" = "$actual" ]; then
    t_pass "$shown"
  else
    FAILURES+=("$label (expected='$expected', actual='$actual')")
    t_fail "$shown"
  fi
}

mkdir -p "$TMP/state" "$TMP/bin"
export STATE_DIR="$TMP/state"
export STATE_FILE="$STATE_DIR/anomaly-state.json"

# Baseline state.
cat > "$STATE_FILE" <<'EOF'
{
  "metalgo": "running",
  "caddy": "running",
  "disk": "ok",
  "memory": "ok",
  "peers": "ok",
  "web": "ok",
  "api_freshness": "ok",
  "validator_present": "yes",
  "last_known_end_time": null,
  "delegator_count": null,
  "delegator_total_nmetal": null,
  "period_alert_sent": { "7": false, "1": false, "0": false, "10min": false }
}
EOF

# === K-3 helpers (copy from scripts/check-anomalies.sh) ===
# The helpers source the real side-effects library and run with FY_LIVE=1,
# because "state moves only when fyd_notify returns 0" is a property of the LIVE
# path: a dry fyd_notify always returns 0. The fake curl below is the only
# transport, so nothing leaves the machine.
cat > "$TMP/k3-helpers.sh" <<BASH
. "$REPO/scripts/lib/side-effects.sh"
export FY_LIVE=1
BASH
cat >> "$TMP/k3-helpers.sh" <<'BASH'
GLOBAL_RC=0
rc_priority_set() {
  local new="$1"
  case "$new" in
    8) GLOBAL_RC=8 ;;
    7) [ "$GLOBAL_RC" -lt 7 ] && GLOBAL_RC=7 ;;
    6) [ "$GLOBAL_RC" -lt 6 ] && GLOBAL_RC=6 ;;
    5) [ "$GLOBAL_RC" -lt 5 ] && GLOBAL_RC=5 ;;
    4) [ "$GLOBAL_RC" -lt 4 ] && GLOBAL_RC=4 ;;
    3) [ "$GLOBAL_RC" -lt 3 ] && GLOBAL_RC=3 ;;
    2) [ "$GLOBAL_RC" -lt 2 ] && GLOBAL_RC=2 ;;
    0) : ;;
    *) [ "$GLOBAL_RC" -lt "$new" ] && GLOBAL_RC="$new" ;;
  esac
}

orig_get() { jq -r "$1" "$ORIGINAL_STATE" 2>/dev/null; }
candidate_set() {
  local path="$1" val="$2"
  local tmp="${CANDIDATE_STATE}.swp"
  if ! jq "$path = $val" "$CANDIDATE_STATE" > "$tmp" 2>/dev/null; then
    rm -f "$tmp"
    rc_priority_set 8
    return 1
  fi
  if ! mv "$tmp" "$CANDIDATE_STATE" 2>/dev/null; then
    rm -f "$tmp"
    rc_priority_set 8
    return 1
  fi
  return 0
}

# The end-of-run read of check-anomalies.sh (copy): a notice that could not even
# be kept (fyd_notify rc 2 or 64) raises the run's rc to 6, once.
apply_notify_lost() {
  if [ "${FYD_NOTIFY_LOST_COUNT:-0}" -gt 0 ]; then
    rc_priority_set 6
  fi
}

bootstrap_candidate() {
  ORIGINAL_STATE=$(mktemp -p "$STATE_DIR" .original.XXXXXX)
  CANDIDATE_STATE=$(mktemp -p "$STATE_DIR" .candidate.XXXXXX)
  cp "$STATE_FILE" "$ORIGINAL_STATE"
  cp "$ORIGINAL_STATE" "$CANDIDATE_STATE"
}

cleanup_k3_tmp() {
  rm -f "$ORIGINAL_STATE" "$CANDIDATE_STATE" "${CANDIDATE_STATE}.swp" 2>/dev/null || true
}
BASH

# Per-test helper that runs a block in a subshell. Each test gets a clean
# bootstrap_candidate so GLOBAL_RC / candidate / original are fresh.
run_isolated() {
  # $1 = the test body. All env (TMP, STATE_DIR, STATE_FILE, the fake-curl
  # answers) propagates because we're using a subshell (= no `bash -c`).
  # The fake host's record and spool start empty for every test.
  notify_fake_reset_rec
  rm -f "${FYD_NOTIFY_SPOOL_DIR:?}"/*
  ( source "$TMP/k3-helpers.sh"; bootstrap_candidate; "$@"; cleanup_k3_tmp )
}

echo "=== C4 GLOBAL_RC priority helper ==="

t1() { rc_priority_set 0; rc_priority_set 2; rc_priority_set 3; echo "RC=$GLOBAL_RC"; }
out=$(run_isolated t1)
assert_eq "rc_priority_set 0→2→3 yields GLOBAL_RC=3"           "RC=3" "$out"

t2() { rc_priority_set 6; rc_priority_set 3; echo "RC=$GLOBAL_RC"; }
out=$(run_isolated t2)
assert_eq "rc_priority_set 6→3 stays GLOBAL_RC=6 (no downgrade)" "RC=6" "$out"

t3() { rc_priority_set 6; rc_priority_set 7; rc_priority_set 8; rc_priority_set 2; echo "RC=$GLOBAL_RC"; }
out=$(run_isolated t3)
assert_eq "rc_priority_set 6→7→8→2 ends GLOBAL_RC=8"          "RC=8" "$out"

t4() { rc_priority_set 4; rc_priority_set 0; echo "RC=$GLOBAL_RC"; }
out=$(run_isolated t4)
assert_eq "rc_priority_set 4→0 keeps GLOBAL_RC=4"               "RC=4" "$out"

echo ""
echo "=== C4 candidate-state transition gating (fyd_notify rc 0 = kept or sent) ==="

# === 204 → candidate advances ===
test_notify_success() {
  if fyd_notify urgent "test" "body"; then
    candidate_set '.metalgo' '"stopped"'
  fi
  apply_notify_lost
  echo "metalgo=$(jq -r '.metalgo' "$CANDIDATE_STATE")"
  echo "RC=$GLOBAL_RC"
  echo "PUTS=$(notify_fake_put_count)"
}
out=$(run_isolated test_notify_success)
assert_eq "204 → candidate.metalgo = stopped"  "metalgo=stopped" "$(echo "$out" | sed -n '1p')"
assert_eq "204 → GLOBAL_RC = 0"                "RC=0"            "$(echo "$out" | sed -n '2p')"
assert_eq "204 → 1 put"                        "PUTS=1"          "$(echo "$out" | sed -n '3p')"

# === a put that does not answer 204 → kept in the spool → rc 0 → candidate advances ===
# (503 = server error, 429 = rate limit, 403 = other 4xx; there is no in-run retry any more:
# the spool is the retry, and it sends the notice again from cron.)
test_put_not_204() {
  local code="$1" field="$2" value="$3"
  notify_fake_queue_codes "$code"
  if fyd_notify high "test" "body"; then
    candidate_set "$field" "$value"
  fi
  apply_notify_lost
  echo "$field=$(jq -r "$field" "$CANDIDATE_STATE")"
  echo "RC=$GLOBAL_RC"
  echo "PUTS=$(notify_fake_put_count)"
  echo "SPOOL=$(notify_fake_spool_count)"
}
test_503() { test_put_not_204 503 .caddy '"stopped"'; }
test_429() { test_put_not_204 429 .peers '"warn"'; }
test_403() { test_put_not_204 403 .disk '"warn"'; }
out=$(run_isolated test_503)
assert_eq "503 → kept in the spool → candidate.caddy = stopped" ".caddy=stopped" "$(echo "$out" | sed -n '1p')"
assert_eq "503 → GLOBAL_RC = 0"                                 "RC=0"           "$(echo "$out" | sed -n '2p')"
assert_eq "503 → 1 put (no in-run retry)"                       "PUTS=1"         "$(echo "$out" | sed -n '3p')"
assert_eq "503 → 1 notice waiting in the spool"                 "SPOOL=1"        "$(echo "$out" | sed -n '4p')"
out=$(run_isolated test_429)
assert_eq "429 → kept in the spool → candidate.peers = warn"    ".peers=warn"    "$(echo "$out" | sed -n '1p')"
assert_eq "429 → GLOBAL_RC = 0"                                 "RC=0"           "$(echo "$out" | sed -n '2p')"
assert_eq "429 → 1 notice waiting in the spool"                 "SPOOL=1"        "$(echo "$out" | sed -n '4p')"
out=$(run_isolated test_403)
assert_eq "4xx (non-429) → kept in the spool → candidate.disk = warn" ".disk=warn" "$(echo "$out" | sed -n '1p')"
assert_eq "4xx (non-429) → GLOBAL_RC = 0"                       "RC=0"           "$(echo "$out" | sed -n '2p')"
assert_eq "4xx (non-429) → 1 notice waiting in the spool"       "SPOOL=1"        "$(echo "$out" | sed -n '4p')"

# === transport failure (curl rc 28) → kept → candidate advances ===
test_transport() {
  NOTIFY_FAKE_CURL_RC=28 NOTIFY_FAKE_CODE=000 fyd_notify high "test" "body" && candidate_set '.memory' '"warn"'
  apply_notify_lost
  echo "memory=$(jq -r '.memory' "$CANDIDATE_STATE")"
  echo "RC=$GLOBAL_RC"
  echo "SPOOL=$(notify_fake_spool_count)"
}
out=$(run_isolated test_transport)
assert_eq "transport (curl rc 28) → kept → candidate.memory = warn" "memory=warn" "$(echo "$out" | sed -n '1p')"
assert_eq "transport (curl rc 28) → GLOBAL_RC = 0"                  "RC=0"        "$(echo "$out" | sed -n '2p')"
assert_eq "transport (curl rc 28) → 1 notice waiting in the spool"  "SPOOL=1"     "$(echo "$out" | sed -n '3p')"

# === the notice cannot even be kept (no spool dir) → rc 2 → candidate unchanged, GLOBAL_RC=6 ===
test_cannot_keep() {
  notify_fake_queue_codes 503
  if FYD_NOTIFY_SPOOL_DIR="$TMP/no-such-spool-dir" fyd_notify high "test" "body"; then
    candidate_set '.disk' '"warn"'
  fi
  apply_notify_lost
  echo "disk=$(jq -r '.disk' "$CANDIDATE_STATE")"
  echo "RC=$GLOBAL_RC"
  echo "PUTS=$(notify_fake_put_count)"
  echo "LOST=$FYD_NOTIFY_LOST_COUNT"
}
out=$(run_isolated test_cannot_keep)
assert_eq "no spool dir → candidate.disk unchanged (= ok)"  "disk=ok" "$(echo "$out" | sed -n '1p')"
assert_eq "no spool dir → GLOBAL_RC = 6"                    "RC=6"    "$(echo "$out" | sed -n '2p')"
assert_eq "no spool dir → 1 put (no in-run retry)"          "PUTS=1"  "$(echo "$out" | sed -n '3p')"
assert_eq "no spool dir → FYD_NOTIFY_LOST_COUNT = 1"        "LOST=1"  "$(echo "$out" | sed -n '4p')"

# === token file missing → the put cannot be made → kept in the spool → candidate advances ===
test_token_missing() {
  rm -f "$FYD_NOTIFY_CONF_DIR/$FYD_NOTIFY_TOKEN_FILE_NAME"
  if fyd_notify high "test" "body"; then
    candidate_set '.peers' '"warn"'
  fi
  apply_notify_lost
  echo "peers=$(jq -r '.peers' "$CANDIDATE_STATE")"
  echo "RC=$GLOBAL_RC"
  echo "PUTS=$(notify_fake_put_count)"
  echo "SPOOL=$(notify_fake_spool_count)"
  notify_fake_write_conf
}
out=$(run_isolated test_token_missing)
assert_eq "token missing → kept → candidate.peers = warn"   "peers=warn" "$(echo "$out" | sed -n '1p')"
assert_eq "token missing → GLOBAL_RC = 0"                   "RC=0"        "$(echo "$out" | sed -n '2p')"
assert_eq "token missing → 0 puts (nothing to send with)"   "PUTS=0"      "$(echo "$out" | sed -n '3p')"
assert_eq "token missing → 1 notice waiting in the spool"   "SPOOL=1"     "$(echo "$out" | sed -n '4p')"

echo ""
echo "=== C4 commit-skip behaviour (candidate == original canonical) ==="

# === no transitions → canonical equal ===
test_no_change() {
  ORIG=$(jq -S . "$ORIGINAL_STATE")
  CAND=$(jq -S . "$CANDIDATE_STATE")
  [ "$ORIG" = "$CAND" ] && echo EQUAL || echo DIFFER
}
out=$(run_isolated test_no_change)
assert_eq "no transitions → canonical equal → commit skipped"  "EQUAL" "$out"

# === candidate_set same value → canonical still equal ===
test_same_value() {
  candidate_set '.metalgo' '"running"'
  ORIG=$(jq -S . "$ORIGINAL_STATE")
  CAND=$(jq -S . "$CANDIDATE_STATE")
  [ "$ORIG" = "$CAND" ] && echo EQUAL || echo DIFFER
}
out=$(run_isolated test_same_value)
assert_eq "candidate_set same value → canonical still equal (mtime preserved)" "EQUAL" "$out"

# === candidate_set new value → canonical differs ===
test_real_change() {
  candidate_set '.metalgo' '"stopped"'
  ORIG=$(jq -S . "$ORIGINAL_STATE")
  CAND=$(jq -S . "$CANDIDATE_STATE")
  [ "$ORIG" = "$CAND" ] && echo EQUAL || echo DIFFER
}
out=$(run_isolated test_real_change)
assert_eq "candidate_set new value → canonical differs (commit fires)" "DIFFER" "$out"

# === key-reordered same content → canonical equal (= jq -S sorts) ===
test_reorder_no_diff() {
  # Manually rewrite candidate with reordered keys but same content.
  cat > "$CANDIDATE_STATE" <<'EOF'
{
  "validator_present": "yes",
  "metalgo": "running",
  "caddy": "running",
  "disk": "ok",
  "memory": "ok",
  "peers": "ok",
  "web": "ok",
  "api_freshness": "ok",
  "last_known_end_time": null,
  "delegator_count": null,
  "delegator_total_nmetal": null,
  "period_alert_sent": { "0": false, "1": false, "10min": false, "7": false }
}
EOF
  ORIG=$(jq -S . "$ORIGINAL_STATE")
  CAND=$(jq -S . "$CANDIDATE_STATE")
  [ "$ORIG" = "$CAND" ] && echo EQUAL || echo DIFFER
}
out=$(run_isolated test_reorder_no_diff)
assert_eq "key-reordered same content → canonical equal"  "EQUAL" "$out"

echo ""
echo "=== C4 multi-transition independence ==="

test_multi() {
  # call 2's put must fail (503) so that it needs the spool that is not there.
  notify_fake_queue_codes 204 503 204
  # call 1: 204 → metalgo advances
  if fyd_notify urgent "metalgo" "b"; then candidate_set '.metalgo' '"stopped"'; fi
  # call 2: cannot be kept → caddy stays
  if FYD_NOTIFY_SPOOL_DIR="$TMP/no-such-spool-dir" fyd_notify high "caddy" "b"; then candidate_set '.caddy' '"stopped"'; fi
  # call 3: 204 → disk advances
  if fyd_notify high "disk" "b"; then candidate_set '.disk' '"warn"'; fi
  apply_notify_lost
  echo "metalgo=$(jq -r '.metalgo' "$CANDIDATE_STATE")"
  echo "caddy=$(jq -r '.caddy' "$CANDIDATE_STATE")"
  echo "disk=$(jq -r '.disk' "$CANDIDATE_STATE")"
  echo "RC=$GLOBAL_RC"
  echo "PUTS=$(notify_fake_put_count)"
}
out=$(run_isolated test_multi)
assert_eq "multi: 1st (metalgo) success → candidate=stopped"     "metalgo=stopped" "$(echo "$out" | sed -n '1p')"
assert_eq "multi: 2nd (caddy, cannot be kept) → candidate unchanged" "caddy=running" "$(echo "$out" | sed -n '2p')"
assert_eq "multi: 3rd (disk) success → candidate=warn"           "disk=warn"       "$(echo "$out" | sed -n '3p')"
assert_eq "multi: GLOBAL_RC = 6 (from the lost notice, once)"    "RC=6"            "$(echo "$out" | sed -n '4p')"
assert_eq "multi: total 3 puts (no in-run retry)"                "PUTS=3"          "$(echo "$out" | sed -n '5p')"

echo ""
echo "=== C4 ORIGINAL_STATE immutability + STATE_FILE not touched ==="

test_orig_immutable() {
  ORIG_BEFORE=$(sha256sum "$ORIGINAL_STATE" | awk '{print $1}')
  candidate_set '.metalgo' '"stopped"'
  candidate_set '.disk' '"warn"'
  candidate_set '.delegator_count' '5'
  ORIG_AFTER=$(sha256sum "$ORIGINAL_STATE" | awk '{print $1}')
  [ "$ORIG_BEFORE" = "$ORIG_AFTER" ] && echo IMMUTABLE || echo MUTATED
}
out=$(run_isolated test_orig_immutable)
assert_eq "ORIGINAL_STATE bytes unchanged after 3 candidate_set" "IMMUTABLE" "$out"

test_state_untouched() {
  STATE_BEFORE=$(sha256sum "$STATE_FILE" | awk '{print $1}')
  candidate_set '.metalgo' '"stopped"'
  candidate_set '.disk' '"warn"'
  STATE_AFTER=$(sha256sum "$STATE_FILE" | awk '{print $1}')
  [ "$STATE_BEFORE" = "$STATE_AFTER" ] && echo UNTOUCHED || echo TOUCHED
}
out=$(run_isolated test_state_untouched)
assert_eq "STATE_FILE bytes unchanged during transition processing" "UNTOUCHED" "$out"

echo ""
if ! t_summary candidate-state; then
  printf '\nFailures:\n'
  for f in "${FAILURES[@]}"; do printf '  - %s\n' "$f"; done
  exit 1
fi
exit 0
