#!/usr/bin/env bash
# tests/notify-route-gates/test-web-host-watch-end-to-end.sh — the web host's whole line, assembled (spec 9.4, 11 章 性質 2・3・13).
# The pieces were built apart (the installer, the watch, the route's libs, the flush); this runs them as one chain:
#   1. install-web-host-external-watch.sh (SKIP_SSH=1, a fake account home, a fake crontab) puts the real watch and the route in bin/
#      and arms the two cron lines;
#   2. the watch line of that crontab (its own env: FY_LIVE=1 and the two place env) is run as cron would run it, from the PLACED
#      bin/, with a fake curl: a notice reaches ONE put (the second failing run: a push fires after two failures in a row);
#   3. no spool dir on the web host and the put refused (503): the run ends 6 and the state does not advance;
#   4. a spool dir and the put refused: the notice is kept (the run ends 0); the flush line of the crontab sends it later (spool empty).
# Nothing real is contacted: the fake curl is first in PATH and the URL is on the reserved .invalid name.
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. Every place is a temp dir; no ssh, no network, no real crontab.
# Usage: bash tests/notify-route-gates/test-web-host-watch-end-to-end.sh
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO="${GATE_REPO_ROOT:-$(cd "$HERE/../.." && pwd -P)}"
INSTALLER="$REPO/scripts/install-web-host-external-watch.sh"
# shellcheck source=tests/lib/assert.sh
. "$REPO/tests/lib/assert.sh"
. "$REPO/tests/lib/tmpdir-guard.sh"
# shellcheck source=tests/lib/notify-fakes.sh
. "$REPO/tests/lib/notify-fakes.sh"

# a gate that cannot run fails, in CI or not (safe side: no SKIP that ends 0)
cannot_run() { echo "FAIL: $1 (the gate cannot run)"; exit 1; }
for tool in jq base64 awk od; do command -v "$tool" >/dev/null 2>&1 || cannot_run "$tool not available"; done
if [ "$(id -u)" = 0 ]; then cannot_run "must not run as root (the installer refuses a root watch account)"; fi

TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
T="$(tg_make_tmpdir web-watch-e2e "$TMP_BASE")" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'notify_fake_cleanup; tg_remove_tmpdir "$T"' EXIT

ME="$(id -un)"
JQ_DIR="$(dirname "$(command -v jq)")"
VALIDATOR_HOST_FIXTURE="203.0.113.57"
meta() { stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1"; }

# ---- stubs ---------------------------------------------------------------------------------------------------
notify_fake_setup "$T" || { echo "FAIL  fake host"; exit 1; }
CRONBIN="$T/cronbin"; ST_STUB="$T/selftest-stub"; LIVE_STUB="$T/live-stub"
mkdir -p "$CRONBIN" "$ST_STUB" "$LIVE_STUB"
cat > "$CRONBIN/crontab" <<'EOF'
#!/usr/bin/env bash
# Fake crontab: -u U -l | -u U -r | -u U <file>
[ "$1" = -u ] || { echo "fake crontab: -u required" >&2; exit 64; }
shift 2
case "$1" in
  -l) if [ -e "$FAKE_CRON_STORE" ]; then cat "$FAKE_CRON_STORE"; else echo "no crontab" >&2; exit 1; fi ;;
  -r) rm -f "$FAKE_CRON_STORE" ;;
  *)  cat "$1" > "$FAKE_CRON_STORE" ;;
esac
EOF
# the installer's own self-test (dry): an RPC answer, a reachable p2p port, no waiting
cat > "$ST_STUB/curl" <<'EOF'
#!/bin/sh
printf '%s' '{"jsonrpc":"2.0","id":1,"result":{"validators":[]}}'
EOF
printf '#!/bin/sh\nexit 0\n' > "$ST_STUB/timeout"
printf '#!/bin/sh\nexit 0\n' > "$ST_STUB/flock"
printf '#!/bin/sh\nexit 0\n' > "$ST_STUB/sleep"
# the live runs: a put (curl -K) goes to the fake curl of the notify fakes; any other curl is the RPC answer;
# timeout fails (the p2p probe cannot connect: the watch has something to say); no waiting; no real lock
cat > "$LIVE_STUB/curl" <<'EOF'
#!/usr/bin/env bash
case " $* " in *" -K "*) exec "$NOTIFY_FAKE_BIN/curl" "$@" ;; esac
printf '%s' '{"result":{"validators":[]}}'
EOF
printf '#!/bin/sh\nexit 1\n' > "$LIVE_STUB/timeout"
printf '#!/bin/sh\nexit 0\n' > "$LIVE_STUB/flock"
printf '#!/bin/sh\nexit 0\n' > "$LIVE_STUB/sleep"
chmod +x "$CRONBIN/crontab" "$ST_STUB"/* "$LIVE_STUB"/*
export NOTIFY_FAKE_BIN NOTIFY_FAKE_STATBIN

# ---- 1. the installer puts the watch and the route ---------------------------------------------------------------
H="$T/home"; STORE="$T/crontab.store"; WRITES="$T/crontab.writes"; : > "$WRITES"
mkdir -p "$H/bin" "$T/webroot/api"
chmod 755 "$H"
printf '#!/bin/bash\n__fy_root='"'"'%s'"'"'\n' "$T/webroot/api" > "$H/bin/receive-metal-push"
write_validator_json() { printf '{"observedAt":"%s"}\n' "$(jq -nr --argjson t "$1" '$t | todate')" > "$T/webroot/api/validator.json"; }
BASE_NOW="$(date +%s)"
write_validator_json "$BASE_NOW"
printf '# co-tenant\n*/10 * * * * /srv/cotenant-a/run.sh\n' > "$STORE"

INSTALL_OUT="$(env SKIP_SSH=1 SKIP_SSH_HOME="$H" SKIP_SSH_SELFTEST_PATH="$ST_STUB:/usr/bin:/bin:$JQ_DIR" \
  WATCH_ACCOUNT="$ME" VALIDATOR_HOST="$VALIDATOR_HOST_FIXTURE" FAKE_CRON_STORE="$STORE" FAKE_CRON_WRITES="$WRITES" \
  PATH="$CRONBIN:$PATH" bash "$INSTALLER" 2>&1 </dev/null)"
INSTALL_RC=$?
t_assert_eq "the installer (the REAL watch, no substitute) exits 0" "0" "$INSTALL_RC"
[ "$INSTALL_RC" -eq 0 ] || printf '%s\n' "$INSTALL_OUT" | tail -n 8 >&2   # the installer prints no host value (it masks them)
W="$H/metal-fy-watch"
ROUTE_FILES="external-watch.sh notify-flush.sh lib/side-effects.sh lib/notify-config.sh lib/notify-text.sh lib/notify-put.sh lib/notify-spool.sh lib/notify-send.sh"
missing=""
for rel in $ROUTE_FILES; do
  src="$REPO/scripts/$rel"
  cmp -s "$src" "$W/bin/$rel" || missing="$missing $rel"
done
t_assert_eq "bin/ holds the 8 files of the route, identical to the repo's" "" "${missing# }"
t_assert_eq "the spool dir is placed (700)" "700" "$(meta "$W/state/notify-spool" 2>/dev/null)"
WATCH_CMD="$(grep -F 'bin/external-watch.sh' "$STORE" | grep -v '^#' | sed -E 's/^([^ ]+ +){5}//')"
FLUSH_CMD="$(grep -F 'bin/notify-flush.sh' "$STORE" | grep -v '^#' | sed -E 's/^([^ ]+ +){5}//')"
t_assert_eq "the crontab has exactly one watch line and one flush line, both FY_LIVE=1" "1|1|2" \
  "$(printf '%s' "$WATCH_CMD" | grep -c 'FY_LIVE=1')|$(printf '%s' "$FLUSH_CMD" | grep -c 'FY_LIVE=1')|$(grep -c 'FY_LIVE=1' "$STORE")"
if [ -z "$WATCH_CMD" ] || [ -z "$FLUSH_CMD" ]; then
  t_fail "the two cron commands could be read from the crontab" "watch=[${WATCH_CMD:+set}] flush=[${FLUSH_CMD:+set}]"
  t_summary web-host-watch-end-to-end
  exit 1
fi

# the route's secret place is the installer's etc/notify-relay (placed by --relay-secrets on the host; here the test writes it).
CONF="$W/etc/notify-relay"
mkdir -p "$CONF"
FYD_NOTIFY_CONF_DIR="$CONF"; export FYD_NOTIFY_CONF_DIR
NOTIFY_FAKE_TOKEN_PATH="$CONF/$FYD_NOTIFY_TOKEN_FILE_NAME"; export NOTIFY_FAKE_TOKEN_PATH
notify_fake_write_conf
SPOOL="$W/state/notify-spool"
FYD_NOTIFY_SPOOL_DIR="$SPOOL"; export FYD_NOTIFY_SPOOL_DIR   # the fakes count the spool of the placed route, not their own

# run_cron <command of the crontab> <now epoch> [NAME=VALUE...] — as cron runs it: sh, HOME of the account, the line's own env
run_cron() {
  local cmd="$1" now="$2"; shift 2
  env HOME="$H" PATH="$LIVE_STUB:$NOTIFY_FAKE_BIN:$NOTIFY_FAKE_STATBIN:/usr/bin:/bin:$JQ_DIR" \
    NOTIFY_FAKE_REC="$NOTIFY_FAKE_REC" NOTIFY_FAKE_REAL_STAT="$NOTIFY_FAKE_REAL_STAT" NOTIFY_FAKE_TOKEN_PATH="$NOTIFY_FAKE_TOKEN_PATH" \
    NOTIFY_FAKE_BIN="$NOTIFY_FAKE_BIN" WATCH_NOW_EPOCH="$now" "$@" sh -c "$cmd"
}
p2p_status() { jq -r '.p2p.status' "$W/state/state.json" 2>/dev/null; }

# ---- 2. the watch line, from the placed bin/: a notice reaches ONE put -----------------------------------------------
notify_fake_reset_rec; rm -f "$W/state/state.json"
N1="$((BASE_NOW + 3600))"; write_validator_json "$((N1 - 10))"
run_cron "$WATCH_CMD" "$N1" NOTIFY_FAKE_CODE=204; RC1=$?
t_assert_eq "run 1 (p2p fails once): exit 0, no notice yet (a push needs two failures in a row)" "0|0" "$RC1|$(notify_fake_put_count)"
N2="$((N1 + 300))"; write_validator_json "$((N2 - 10))"
run_cron "$WATCH_CMD" "$N2" NOTIFY_FAKE_CODE=204; RC2=$?
t_assert_eq "run 2 (p2p fails twice): exit 0, ONE put reached the fake curl" "0|1" "$RC2|$(notify_fake_put_count)"
t_assert_eq "  the put is the route's one shape: project, then a title and a body" "$FYD_NOTIFY_PROJECT|1|1" \
  "$(notify_fake_put_field 1 project)|$([ -n "$(notify_fake_put_field 1 title)" ] && echo 1 || echo 0)|$([ -n "$(notify_fake_put_field 1 body)" ] && echo 1 || echo 0)"
t_assert_eq "  the put carries the priority word in its title" "1" "$(notify_fake_put_field 1 title | grep -c '^【')"
t_assert_eq "  a 204 leaves nothing in the spool; the state advanced to alerting" "0|alerting" "$(notify_fake_spool_count)|$(p2p_status)"
t_assert_eq "  the token is not in any recorded argv and the URL is not on the command line" "0" \
  "$(cat "$NOTIFY_FAKE_REC/argv.log" 2>/dev/null | grep -c -F -e "$NOTIFY_FAKE_TOKEN" -e "$NOTIFY_FAKE_URL")"

# ---- 3. no spool dir and the put refused: the run ends 6 and the state does not advance -------------------------------
notify_fake_reset_rec; rm -f "$W/state/state.json"
rmdir "$SPOOL"
N3="$((N2 + 3600))"; write_validator_json "$((N3 - 10))"
run_cron "$WATCH_CMD" "$N3" NOTIFY_FAKE_CODE=503; RC3=$?
N4="$((N3 + 300))"; write_validator_json "$((N4 - 10))"
run_cron "$WATCH_CMD" "$N4" NOTIFY_FAKE_CODE=503; RC4=$?
t_assert_eq "no spool dir, put refused: run 1 exit 0 (nothing to say yet)" "0" "$RC3"
t_assert_eq "no spool dir, put refused: run 2 ends 6 (the notice could not even be kept)" "6" "$RC4"
t_assert_eq "  the put was tried once (503) and no spool dir was made" "1|no" "$(notify_fake_put_count)|$([ -e "$SPOOL" ] && echo yes || echo no)"
t_assert_eq "  the state did not advance to alerting (a lost notice is not marked as told)" "ok" "$(p2p_status)"

# ---- 4. a spool dir and the put refused: kept (exit 0); the flush line sends it later -----------------------------------
mkdir "$SPOOL"; chmod 700 "$SPOOL"
notify_fake_reset_rec; rm -f "$W/state/state.json"
N5="$((N4 + 3600))"; write_validator_json "$((N5 - 10))"
run_cron "$WATCH_CMD" "$N5" NOTIFY_FAKE_CODE=503
N6="$((N5 + 300))"; write_validator_json "$((N6 - 10))"
run_cron "$WATCH_CMD" "$N6" NOTIFY_FAKE_CODE=503; RC6=$?
t_assert_eq "spool dir, put refused: exit 0 and ONE notice kept in the spool" "0|1" "$RC6|$(notify_fake_spool_count)"
notify_fake_reset_rec
run_cron "$FLUSH_CMD" "$N6" NOTIFY_FAKE_CODE=204; RCF=$?
t_assert_eq "the flush line (the placed notify-flush.sh) sends the kept notice: exit 0, one put, spool empty" "0|1|0" "$RCF|$(notify_fake_put_count)|$(notify_fake_spool_count)"
t_assert_eq "  the flushed put has the route's project" "$FYD_NOTIFY_PROJECT" "$(notify_fake_put_field 1 project)"

# ---- 5. nothing outside the temp dir was written by the chain (the real crontab and the real spool are untouched) --------
t_assert_eq "the fake crontab store was the only crontab written (a co-tenant line is still there)" "1" "$(grep -c 'cotenant-a' "$STORE")"

t_summary web-host-watch-end-to-end
