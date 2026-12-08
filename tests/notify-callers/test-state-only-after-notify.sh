#!/usr/bin/env bash
# tests/notify-callers/test-state-only-after-notify.sh
#
# Spec docs/superpowers/specs/2026-11-30-notify-single-route-design.md, 11 (property 16):
# a caller that advances state on a notice advances it ONLY when fyd_notify returned 0
# (a 204, or the notice kept in the spool to be sent again), and ends with its own number
# when a notice could not even be kept (rc 2).
#
# The REAL callers run end to end in a sandbox (real scripts/lib/ with the notify route,
# the fake curl/logger/stat of tests/lib/notify-fakes.sh); three outcomes per caller:
#   (a) the put answers 204                    -> state advances
#   (b) the put answers 503, the spool is there -> notice kept, rc 0, state advances
#   (c) the put answers 503, there is no spool dir -> fyd_notify rc 2: state does NOT advance
#       and the caller ends with its own number (check-anomalies 6, external-watch 6,
#       notify-anchor-transition 5; check-watch-validators has no non-zero end of its own,
#       so it ends 0 as before and only its baseline is pinned).
# check-anomalies and check-watch-validators pin "state file byte-identical" in (c).
# external-watch rewrites its state file every run by design (fail counters), so there the
# pinned state is the one that matters: the check's status stays "ok", never "alerting".
#
# NOTIFY_CALLERS_SRC (default: <repo>/scripts) names the scripts dir the sandboxes copy from;
# mutants-state-only-after-notify.sh points it at a broken copy and requires this suite to go red.
#
# CHAIN: none. PRIME_DIRECTIVE: TESTNET-FIRST — safe (the fake curl is the only transport).

set -uo pipefail
exec </dev/null

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
. "$REPO/tests/lib/tmpdir-guard.sh"
SRC="${NOTIFY_CALLERS_SRC:-$REPO/scripts}"

PASS=0
FAIL=0
FAILURES=()
ok()  { PASS=$((PASS + 1)); printf 'PASS  %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); FAILURES+=("$1${2:+ — $2}"); printf 'FAIL  %s%s\n' "$1" "${2:+ — $2}"; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected=[$2] actual=[$3]"; fi; }

for t in jq python3 timeout; do
  command -v "$t" >/dev/null 2>&1 || { echo "SKIP: $t not available"; exit 0; }
done

TMP="$(tg_make_tmpdir fy-notify-callers "${TMPDIR:-/tmp}")" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
LISTENER_PID=""
cleanup() {
  [ -n "$LISTENER_PID" ] && { kill "$LISTENER_PID"; wait "$LISTENER_PID"; } 2>/dev/null
  notify_fake_cleanup
  chmod -R u+rwX "$TMP" 2>/dev/null
  tg_remove_tmpdir "$TMP"
}
trap cleanup EXIT

. "$REPO/tests/lib/notify-fakes.sh"
notify_fake_setup "$TMP" || exit 1
export NOTIFY_FAKE_BIN NOTIFY_FAKE_STATBIN

# --- PATH stand-ins ----------------------------------------------------------
BIN="$TMP/bin"; mkdir -p "$BIN"
REAL_CURL="$(command -v curl)"; export REAL_CURL
cat > "$BIN/curl" <<'STUB'
#!/usr/bin/env bash
# the notify route's put (-K) -> the fake curl; file:// -> the real curl; a public RPC call -> the
# canned body when STUB_RPC_BODY is set; everything else fails like an unreachable host.
case " $* " in *" -K "*) exec "$NOTIFY_FAKE_BIN/curl" "$@" ;; esac
for a in "$@"; do case "$a" in file://*) exec "$REAL_CURL" "$@" ;; esac; done
if [ -n "${STUB_RPC_BODY:-}" ]; then printf '%s' "$STUB_RPC_BODY"; exit 0; fi
exit 7
STUB
printf '#!/usr/bin/env bash\nexit 0\n' > "$BIN/sleep"
if ! command -v flock >/dev/null 2>&1; then printf '#!/bin/sh\nexit 0\n' > "$BIN/flock"; fi
GNU_DATE=1
if ! date -u -d '@0' +%s >/dev/null 2>&1; then
  if command -v gdate >/dev/null 2>&1; then printf '#!/usr/bin/env bash\nexec %s "$@"\n' "$(command -v gdate)" > "$BIN/date"; else GNU_DATE=0; fi
fi
chmod +x "$BIN"/*
CALLER_PATH="$BIN:$NOTIFY_FAKE_BIN:$NOTIFY_FAKE_STATBIN:$PATH"

hashof() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}'; else shasum -a 256 "$1" | awk '{print $1}'; fi; }

# mode_env <a|b|c> — the env of one outcome (words, one per line): see the header.
mode_env() {
  case "$1" in
    a) printf '%s\n' NOTIFY_FAKE_CODE=204 ;;
    b) printf '%s\n' NOTIFY_FAKE_CODE=503 ;;
    c) printf '%s\n' NOTIFY_FAKE_CODE=503 "FYD_NOTIFY_SPOOL_DIR=$TMP/no-such-spool-dir" ;;
  esac
}
# run_caller <mode> <env assignments...> -- <command...> — one run, live, in outcome <mode>; sets RC.
run_caller() {
  local mode="$1" extra=() w; shift
  while IFS= read -r w; do extra+=("$w"); done < <(mode_env "$mode")
  while [ "$1" != -- ]; do extra+=("$1"); shift; done
  shift
  RC=0
  env -u FY_LIVE "${extra[@]}" FY_LIVE=1 PATH="$CALLER_PATH" "$@" >"$TMP/last.out" 2>"$TMP/last.err" || RC=$?
}
fresh_fake() { notify_fake_reset_rec; rm -f "${FYD_NOTIFY_SPOOL_DIR:?}"/*; }
# mk_sandbox <name> <script>... — scripts/ with the REAL lib dir and the named scripts; sets S.
mk_sandbox() {
  S="$TMP/$1"; shift
  mkdir -p "$S/scripts/lib" "$S/public/api"
  cp -R "$SRC/lib/." "$S/scripts/lib/"
  local f; for f in "$@"; do cp "$SRC/$f" "$S/scripts/$f"; done
}

# ================= check-anomalies ============================================
if [ "$GNU_DATE" -eq 0 ]; then
  echo "SKIP  check-anomalies cases (needs GNU date)"
else
  echo "== check-anomalies: metalgo stopped -> state moves only when the notice is kept or sent =="
  anomalies_case() { # <mode>
    local mode="$1"
    fresh_fake
    mk_sandbox "ca-$mode" check-anomalies.sh
    mkdir -p "$S/state/locks"
    cat > "$S/state/anomaly-state.json" <<JSON
{ "metalgo": "running", "caddy": "running", "disk": "ok", "memory": "ok", "peers": "ok",
  "web": "warn", "api_freshness": "warn", "validator_present": "yes", "last_known_end_time": null,
  "delegator_count": null, "delegator_total_nmetal": null,
  "period_alert_sent": { "7": false, "1": false, "0": false, "10min": false } }
JSON
    cat > "$S/public/api/server-status.json" <<JSON
{ "observedAt": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "metalgo": { "containerStatus": "stopped", "peerCount": 120 },
  "host": { "cpu": { "usedPercent": 15 }, "memory": { "usedPercent": 30, "totalKB": 16000000, "usedKB": 4800000 },
            "disk": { "usedPercent": 40, "totalKB": 500000000, "usedKB": 200000000 } } }
JSON
    printf '{ "nodeId": "NodeID-sandbox", "stake": { "self": 12600 } }\n' > "$S/public/api/validator.json"
    A_BEFORE="$(hashof "$S/state/anomaly-state.json")"
    run_caller "$mode" ANOMALY_STATE_DIR="$S/state" METALGO_API=http://127.0.0.1:1 WEB_URL=http://127.0.0.1:1 FRESH_REPROBE_SLEEP=0 -- \
      bash "$S/scripts/check-anomalies.sh"
    A_AFTER="$(hashof "$S/state/anomaly-state.json")"
    A_FIELD="$(jq -r '.metalgo' "$S/state/anomaly-state.json")"
  }
  anomalies_case a
  eq "check-anomalies (a) 204: rc 0, metalgo state advanced to stopped, one put" "0|stopped|1" "$RC|$A_FIELD|$(notify_fake_put_count)"
  anomalies_case b
  eq "check-anomalies (b) 503 kept in the spool: rc 0, state advanced, one notice waiting" "0|stopped|1" "$RC|$A_FIELD|$(notify_fake_spool_count)"
  anomalies_case c
  eq "check-anomalies (c) notice cannot be kept: rc 6 (the number of a lost notice)" "6" "$RC"
  eq "check-anomalies (c) state file byte-identical, metalgo still running" "same|running" "$([ "$A_BEFORE" = "$A_AFTER" ] && echo same || echo changed)|$A_FIELD"
  eq "check-anomalies (c) exactly one put (no in-run retry)" "1" "$(notify_fake_put_count)"
fi

# ================= check-watch-validators =====================================
echo "== check-watch-validators: baseline moves only when the notice is kept or sent =="
NID="NodeID-testwatch1111111111111111111111111"
watch_case() { # <mode>
  local mode="$1"
  fresh_fake
  mk_sandbox "cw-$mode" check-watch-validators.sh
  mkdir -p "$S/wstate"
  printf '[\n  "%s"\n]\n' "$NID" > "$S/watch-list.json"
  printf '[{"nodeId": "%s", "name": "Acme Validator", "delegators": []}]' "$NID" > "$S/explorer.json"
  printf '{"%s": {"active": true, "name": null, "delegators_count": 0}}' "$NID" > "$S/wstate/watch-prev-state.json"
  W_BEFORE="$(hashof "$S/wstate/watch-prev-state.json")"
  run_caller "$mode" WATCH_LIST_FILE="$S/watch-list.json" WATCH_STATE_DIR="$S/wstate" EXPLORER_API="file://$S/explorer.json" EXPLORER_MIN_VALIDATORS=0 -- \
    bash "$S/scripts/check-watch-validators.sh"
  W_AFTER="$(hashof "$S/wstate/watch-prev-state.json")"
}
watch_case a
eq "check-watch-validators (a) 204: baseline advanced, one put" "changed|1" "$([ "$W_BEFORE" = "$W_AFTER" ] && echo same || echo changed)|$(notify_fake_put_count)"
watch_case b
eq "check-watch-validators (b) 503 kept in the spool: baseline advanced, one notice waiting" "changed|1" "$([ "$W_BEFORE" = "$W_AFTER" ] && echo same || echo changed)|$(notify_fake_spool_count)"
watch_case c
eq "check-watch-validators (c) notice cannot be kept: baseline byte-identical" "same" "$([ "$W_BEFORE" = "$W_AFTER" ] && echo same || echo changed)"
eq "check-watch-validators (c) the run still ends 0 (no non-zero end of its own) and put once" "0|1" "$RC|$(notify_fake_put_count)"

# ================= external-watch =============================================
echo "== external-watch: an alert moves the check to alerting only when the notice is kept or sent =="
python3 - "$TMP/port" > /dev/null <<'PY' &
import socket, sys, time
s = socket.socket(); s.bind(("127.0.0.1", 0)); s.listen(16)
open(sys.argv[1], "w").write(str(s.getsockname()[1]))
s.settimeout(1)
end = time.time() + 300
while time.time() < end:
    try: c, _ = s.accept(); c.close()
    except Exception: pass
PY
LISTENER_PID=$!
for _ in $(seq 1 50); do [ -s "$TMP/port" ] && break; /bin/sleep 0.1; done
OPEN_PORT="$(cat "$TMP/port")"
FAKE_NODE="NodeID-TestFakeNode111"
BODY_DISCONNECTED='{"result":{"validators":[{"nodeID":"'$FAKE_NODE'","connected":false}]}}'
NOW=1790000000
ew_case() { # <mode> — the chain check is disconnected on 2 distinct observations: run 2 alerts
  local mode="$1" t
  fresh_fake
  mk_sandbox "ew-$mode" external-watch.sh
  mkdir -p "$S/etc"
  cat > "$S/etc/watch.env" <<CFG
VALIDATOR_HOST=127.0.0.1
VALIDATOR_P2P_PORT=$OPEN_PORT
VALIDATOR_JSON=$S/validator.json
NODE_ID=$FAKE_NODE
RPC_URL=https://rpc.invalid/ext/bc/P
CFG
  for t in "$NOW" "$((NOW + 900))"; do
    printf '{"observedAt":"%s"}\n' "$(jq -nr --argjson t "$((t - 10))" '$t|todate')" > "$S/validator.json"
    run_caller "$mode" WATCH_HOME="$S/home" WATCH_CONFIG="$S/etc/watch.env" WATCH_NOW_EPOCH="$t" P2P_REPROBE_SLEEP=0 STUB_RPC_BODY="$BODY_DISCONNECTED" -- \
      bash "$S/scripts/external-watch.sh"
    if [ "$t" = "$NOW" ]; then
      eq "external-watch ($mode) run 1 (first failure): rc 0, no put, still ok" "0|0|ok" "$RC|$(notify_fake_put_count)|$(jq -r '.chain.status' "$S/home/state/state.json")"
    fi
  done
  E_STATUS="$(jq -r '.chain.status' "$S/home/state/state.json")"
}
ew_case a
eq "external-watch (a) 204: rc 0, chain alerting, one put" "0|alerting|1" "$RC|$E_STATUS|$(notify_fake_put_count)"
ew_case b
eq "external-watch (b) 503 kept in the spool: rc 0, chain alerting, one notice waiting" "0|alerting|1" "$RC|$E_STATUS|$(notify_fake_spool_count)"
ew_case c
eq "external-watch (c) notice cannot be kept: rc 6 (the number of a lost notice)" "6" "$RC"
eq "external-watch (c) the chain check is NOT moved to alerting; exactly one put" "ok|1" "$E_STATUS|$(notify_fake_put_count)"

# ================= notify-anchor-transition ===================================
echo "== notify-anchor-transition: exit 0 only when the notice is kept or sent =="
anchor_case() { # <mode>
  fresh_fake
  mk_sandbox "na-$1" notify-anchor-transition.sh
  run_caller "$1" -- bash "$S/scripts/notify-anchor-transition.sh" --event-type=cyclestart
}
anchor_case a
eq "notify-anchor-transition (a) 204: exit 0, one put" "0|1" "$RC|$(notify_fake_put_count)"
anchor_case b
eq "notify-anchor-transition (b) 503 kept in the spool: exit 0, one notice waiting" "0|1" "$RC|$(notify_fake_spool_count)"
anchor_case c
eq "notify-anchor-transition (c) notice cannot be kept: exit 5 (the watcher withholds its state)" "5" "$RC"

echo
echo "test-state-only-after-notify summary: PASS=$PASS  FAIL=$FAIL"
if [ "$FAIL" -eq 0 ]; then
  echo "RESULT: PASS"
  exit 0
fi
printf '\nFailures:\n'
for f in "${FAILURES[@]}"; do printf '  - %s\n' "$f"; done
echo "RESULT: FAIL"
exit 1
