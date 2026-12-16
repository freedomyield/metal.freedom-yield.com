#!/usr/bin/env bash
# tests/anomalies/test-web-tls-body.sh
#
# Public-site certificate-expiry and front-page-body checks added to
# check-anomalies.sh (docs/superpowers/specs/2026-12-16-uptime-move-design.md
# section 4): the optional web_tls / web_body state fields, their shared
# transition (2 consecutive runs -> one notice per reason -> one recovery),
# and the web-probe.sh helpers behind them.
#
# Strategy: same shape as tests/anomalies/test-web-incident.sh — the REAL
# scripts/check-anomalies.sh runs end to end, several times against one
# sandbox state file, the way cron does, because the properties under test
# ("no notice on run 1, one on run 2, none on run 3") only exist across real
# candidate-state commits. The helper unit cases source web-probe.sh directly.
#
# PATH stand-ins (test-local; nothing on this machine is modified):
#   curl     /health answers the code in $HEALTH_CODE_FILE; "<url>/" answers
#            per $BODY_MODE_FILE (ok | missing | big | http500 | fail);
#            /api/validator.json answers a fresh observedAt; the P-chain RPC
#            fails (validator/period transitions skipped, as in the other
#            anomalies suites). -K (the notify put) goes to the notify fake.
#   openssl  s_client / x509 answer per $TLS_MODE_FILE (ok | fail | garbage)
#            with notAfter=<$TLS_END_FILE>, in the real "Jan 26 13:35:33 2027 GMT"
#            shape; every s_client call is logged.
#   sleep / timeout / mtr / flock / date  as in test-web-incident.sh.
#
# CHAIN: none. PRIME_DIRECTIVE: TESTNET-FIRST — safe (no broadcast, no
# network: every curl and openssl is the stub).

set -uo pipefail
exec </dev/null

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
. "$REPO/tests/lib/assert.sh"
SCRIPT="${REPO}/scripts/check-anomalies.sh"
LIB="${REPO}/scripts/lib/web-probe.sh"

assert_eq() {
	local label="$1" expected="$2" actual="$3"
	if [ "$expected" = "$actual" ]; then
		t_pass "$label"
	else
		t_fail "$label" "expected=[$expected] actual=[$actual]"
	fi
}
assert_has() {   # <label> <fixed string> <text>
	if grep -qF -- "$2" <<<"$3"; then t_pass "$1"; else t_fail "$1" "missing [$2]"; fi
}
assert_not_has() {   # <label> <fixed string> <text>
	if grep -qF -- "$2" <<<"$3"; then t_fail "$1" "unexpectedly contains [$2]"; else t_pass "$1"; fi
}
assert_re() {    # <label> <ERE> <text>
	if grep -qE -- "$2" <<<"$3"; then t_pass "$1"; else t_fail "$1" "no line matches /$2/"; fi
}

if date -u -d '@0' +%s >/dev/null 2>&1; then
	DATE_REAL="$(command -v date)"
elif command -v gdate >/dev/null 2>&1; then
	DATE_REAL="$(command -v gdate)"
else
	echo "SKIP: test-web-tls-body.sh requires GNU date (Linux 'date' or macOS 'gdate' via Homebrew coreutils)"
	exit 0
fi

. "${REPO}/tests/lib/tmpdir-guard.sh"
TMP="$(tg_make_tmpdir fy-web-tls-body)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'notify_fake_cleanup; tg_remove_tmpdir "$TMP"' EXIT
BIN="${TMP}/bin"
mkdir -p "$BIN"
. "${REPO}/tests/lib/notify-fakes.sh"
notify_fake_setup "$TMP" || exit 1
export NOTIFY_FAKE_BIN NOTIFY_FAKE_STATBIN

printf '#!/usr/bin/env bash\nexec "%s" "$@"\n' "$DATE_REAL" >"${BIN}/date"
if ! command -v flock >/dev/null 2>&1; then
	printf '#!/usr/bin/env bash\nexit 0\n' >"${BIN}/flock"
fi
cat >"${BIN}/sleep" <<'EOF'
#!/usr/bin/env bash
printf 'sleep %s\n' "$*" >>"$STUB_LOG"
exit 0
EOF
cat >"${BIN}/timeout" <<'EOF'
#!/usr/bin/env bash
printf 'timeout %s\n' "$*" >>"$STUB_LOG"
shift
exec "$@"
EOF
cat >"${BIN}/mtr" <<'EOF'
#!/usr/bin/env bash
echo 'HOST: stub'
EOF
cat >"${BIN}/openssl" <<'EOF'
#!/usr/bin/env bash
mode=$(cat "$TLS_MODE_FILE")
case "$1" in
	s_client)
		printf 'openssl %s\n' "$*" >>"$STUB_LOG"
		[ "$mode" = fail ] && exit 1
		echo FAKE-PEM
		exit 0
		;;
	x509)
		in=$(cat)
		[ -n "$in" ] || exit 1
		if [ "$mode" = garbage ]; then echo 'notAfter=not a date'; else echo "notAfter=$(cat "$TLS_END_FILE")"; fi
		exit 0
		;;
esac
exit 1
EOF
cat >"${BIN}/curl" <<'EOF'
#!/usr/bin/env bash
case " $* " in *" -K "*) exec "$NOTIFY_FAKE_BIN/curl" "$@" ;; esac
url=""; out=""; hdr=""
while [ "$#" -gt 0 ]; do
	case "$1" in
		-o) out="$2"; shift 2 ;;
		-D) hdr="$2"; shift 2 ;;
		-w | --max-time | --resolve | -X | -H | --data) shift 2 ;;
		-*) shift ;;
		*) url="$1"; shift ;;
	esac
done
printf 'curl url=%s\n' "$url" >>"$STUB_LOG"
case "$url" in
	*/ext/bc/P) exit 7 ;;
	*/api/validator.json)
		printf '{"observedAt":"%s"}' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >"$out"
		printf '200'
		exit 0
		;;
	*/health)
		code=$(cat "$HEALTH_CODE_FILE")
		[ -z "$hdr" ] || printf 'HTTP/2 %s\r\n\r\n' "$code" >"$hdr"
		printf 'http_code=%s t_dns=0.004 t_connect=0.012 t_tls=0.030 t_ttfb=0.050 t_total=0.051 remote_ip=192.0.2.10' "$code"
		exit 0
		;;
	https://example.invalid/ | http://example.invalid/)
		case "$(cat "$BODY_MODE_FILE")" in
			ok) echo '<html><title>Metal Freedom Yield</title></html>' >"$out"; printf '200'; exit 0 ;;
			missing) echo '<html><title>Parked domain</title></html>' >"$out"; printf '200'; exit 0 ;;
			big) { printf 'Freedom Yield\n'; head -c 1048576 /dev/zero | tr '\0' 'x'; } >"$out"; printf '200'; exit 0 ;;
			http500) echo oops >"$out"; printf '500'; exit 0 ;;
			*) echo 'curl: (28) Operation timed out' >&2; printf '000'; exit 28 ;;
		esac
		;;
esac
exit 7
EOF
chmod +x "${BIN}"/*

OLD_STATE_JSON='{
  "metalgo": "running", "caddy": "running", "disk": "ok", "memory": "ok",
  "peers": "ok", "web": "ok", "api_freshness": "ok",
  "validator_present": "yes", "last_known_end_time": null,
  "delegator_count": null, "delegator_total_nmetal": null,
  "period_alert_sent": { "7": false, "1": false, "0": false, "10min": false }
}'

# new_sandbox <name> — fresh repo copy + the baseline state of today's
# production (NO web_tls / web_body keys). Healthy by default.
new_sandbox() {
	S="${TMP}/$1"
	rm -rf "$S"
	mkdir -p "${S}/scripts/lib" "${S}/public/api" "${S}/state/locks"
	cp "$SCRIPT" "${S}/scripts/check-anomalies.sh"
	cp -R "${REPO}/scripts/lib/." "${S}/scripts/lib/"
	cat >"${S}/public/api/server-status.json" <<JSON
{
  "observedAt": "$("$DATE_REAL" -u +%Y-%m-%dT%H:%M:%SZ)",
  "metalgo": { "containerStatus": "running", "peerCount": 120 },
  "host": {
    "cpu":    { "usedPercent": 15 },
    "memory": { "usedPercent": 30, "totalKB": 16000000, "usedKB":  4800000 },
    "disk":   { "usedPercent": 40, "totalKB": 500000000, "usedKB": 200000000 }
  }
}
JSON
	printf '{ "nodeId": "NodeID-sandbox", "uptime": { "network": "99.0000" }, "stake": { "self": 12600 } }\n' \
		>"${S}/public/api/validator.json"
	printf '%s\n' "$OLD_STATE_JSON" >"${S}/state/anomaly-state.json"
	STATE="${S}/state/anomaly-state.json"
	STUB_LOG="${S}/stub.log"
	HEALTH_CODE_FILE="${S}/health.code"
	BODY_MODE_FILE="${S}/body.mode"
	TLS_MODE_FILE="${S}/tls.mode"
	TLS_END_FILE="${S}/tls.end"
	NOTIFY_LOST=0
	notify_fake_reset_rec
	rm -f "${FYD_NOTIFY_SPOOL_DIR:?}"/*
	echo 200 >"$HEALTH_CODE_FILE"
	echo ok >"$BODY_MODE_FILE"
	echo ok >"$TLS_MODE_FILE"
	set_tls_days 30
	: >"$STUB_LOG"
}

run_check() {
	: >"$STUB_LOG"
	notify_fake_reset_rec
	local lost_env=()
	if [ "$NOTIFY_LOST" = 1 ]; then lost_env=(NOTIFY_FAKE_CODE=503 "FYD_NOTIFY_SPOOL_DIR=${S}/no-such-spool"); else lost_env=(NOTIFY_FAKE_CODE=204); fi
	env PATH="${BIN}:${NOTIFY_FAKE_BIN}:${NOTIFY_FAKE_STATBIN}:${PATH}" FY_LIVE=1 \
		FY_STATE_DIR= "${lost_env[@]}" \
		ANOMALY_STATE_DIR="${S}/state" METALGO_API="http://127.0.0.1:1" \
		WEB_URL="https://example.invalid" WEB_ORIGIN_IP="192.0.2.10" \
		WEB_DIAG_LOG= WEB_BLIP_LOG= FRESH_REPROBE_SLEEP=0 \
		STUB_LOG="$STUB_LOG" HEALTH_CODE_FILE="$HEALTH_CODE_FILE" BODY_MODE_FILE="$BODY_MODE_FILE" \
		TLS_MODE_FILE="$TLS_MODE_FILE" TLS_END_FILE="$TLS_END_FILE" \
		"$@" bash "${S}/scripts/check-anomalies.sh" >"${S}/run.out" 2>"${S}/run.err"
}

# set_tls_days <n> — the served certificate ends n days (n*86400 s) from now,
# in openssl's own notAfter shape.
set_tls_days() {
	LC_ALL=C "$DATE_REAL" -u -d "@$(($("$DATE_REAL" +%s) + $1 * 86400 + 600))" '+%b %e %H:%M:%S %Y GMT' >"$TLS_END_FILE"
}
set_tls_mode()  { echo "$1" >"$TLS_MODE_FILE"; }
set_body()      { echo "$1" >"$BODY_MODE_FILE"; }
set_health()    { echo "$1" >"$HEALTH_CODE_FILE"; }
set_notify_lost() { NOTIFY_LOST="$1"; }
st()            { jq -c "$1" "$STATE"; }
seed()          { jq "$1" "$STATE" >"${STATE}.tmp" && mv "${STATE}.tmp" "$STATE"; }
count_in()      { [ -f "$2" ] || { echo 0; return; }; grep -c -- "$1" "$2" || true; }
pushes()        { notify_fake_put_count; }
push_prio()     { local t pair; t="$(notify_fake_put_field "$1" title)"; for pair in $FYD_NOTIFY_PRIORITY_WORDS; do case "$t" in "【${pair#*=}】"*) echo "${pair%%=*}"; return ;; esac; done; }
push_title()    { local t; t="$(notify_fake_put_field "$1" title)"; echo "${t#*】}"; }
push_body()     { notify_fake_put_field "$1" body; }
home_gets()     { count_in 'url=https\?://example.invalid/$' "$STUB_LOG"; }
tls_conns()     { count_in '^openssl s_client' "$STUB_LOG"; }
mtime_of()      { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1"; }
quarantined()   { [ -d "${S}/state/quarantine" ] && [ -n "$(ls -A "${S}/state/quarantine" 2>/dev/null)" ] && echo yes || echo no; }

TLS_EXPIRING_RE='^公開サイトの証明書が残り [0-9]+ 日$'
TLS_UNREADABLE_TITLE='公開サイトの証明書の期限を読めない'
BODY_MISSING_TITLE='公開サイトの本文に「Freedom Yield」が無い'
BODY_UNREACHABLE_TITLE='公開サイトのトップページを取れない'
TLS_OK_TITLE='公開サイトの証明書 正常化'
BODY_OK_TITLE='公開サイトの本文 正常化'

# ---------------------------------------------------------------------------
echo "=== unit: web-probe.sh helpers ==="
# shellcheck source=scripts/lib/web-probe.sh
. "$LIB"
NOW=1800000000
assert_eq "tls_reason: 604799 s left is expiring" expiring "$(web_tls_reason $((NOW + 604799)) "$NOW")"
assert_eq "tls_reason: 604800 s left is fine" "" "$(web_tls_reason $((NOW + 604800)) "$NOW")"
assert_eq "tls_reason: already expired is expiring" expiring "$(web_tls_reason $((NOW - 5)) "$NOW")"
assert_eq "tls_reason: empty is unreadable" unreadable "$(web_tls_reason '' "$NOW")"
assert_eq "tls_reason: non-numeric is unreadable" unreadable "$(web_tls_reason 'Jan 1' "$NOW")"
assert_eq "WEB_TLS_MIN_SECONDS is 7 days" 604800 "$WEB_TLS_MIN_SECONDS"
assert_eq "WEB_BODY_TOKEN" 'Freedom Yield' "$WEB_BODY_TOKEN"

echo "=== steady state + case 1: old state (no fields) is valid and untouched ==="
new_sandbox steady
touch -t 202001010000 "$STATE"
SUM_BEFORE="$(cksum <"$STATE")"; MT_BEFORE="$(mtime_of "$STATE")"
run_check; rc=$?
assert_eq "steady: rc=0" 0 "$rc"
assert_eq "steady: not quarantined" no "$(quarantined)"
assert_eq "steady: one GET of the front page" 1 "$(home_gets)"
assert_eq "steady: one TLS connection" 1 "$(tls_conns)"
assert_has "steady: TLS connection names host:port" '-servername example.invalid -connect example.invalid:443' "$(grep '^openssl' "$STUB_LOG")"
assert_eq "steady: no notice" 0 "$(pushes)"
assert_eq "c1: state content unchanged" "$SUM_BEFORE" "$(cksum <"$STATE")"
assert_eq "c1: state mtime unchanged" "$MT_BEFORE" "$(mtime_of "$STATE")"
run_check; rc=$?
assert_eq "c1 run2: rc=0" 0 "$rc"
assert_eq "c1 run2: state content unchanged" "$SUM_BEFORE" "$(cksum <"$STATE")"
assert_eq "c1 run2: state mtime unchanged" "$MT_BEFORE" "$(mtime_of "$STATE")"

echo "=== case 3a: certificate expiring -> silent, one notice, silent ==="
new_sandbox c3a
set_tls_days 3
run_check; rc=$?
assert_eq "c3a run1: rc=0" 0 "$rc"
assert_eq "c3a run1: no notice" 0 "$(pushes)"
assert_eq "c3a run1: web_tls runs=1 pushed=[]" '{"runs":1,"pushed":[]}' "$(st '.web_tls | {runs, pushed}')"
assert_eq "c3a run1: web_body untouched" null "$(st '.web_body')"
run_check; rc=$?
assert_eq "c3a run2: rc=0" 0 "$rc"
assert_eq "c3a run2: exactly one notice" 1 "$(pushes)"
assert_eq "c3a run2: priority high" high "$(push_prio 1)"
assert_re "c3a run2: title carries the days left" "$TLS_EXPIRING_RE" "$(push_title 1)"
B="$(push_body 1)"
assert_has "c3a run2: body names the site" 'https://example.invalid' "$B"
assert_has "c3a run2: body names the edge CDN certificate screen first" 'edge CDN' "$B"
assert_has "c3a run2: body has the standard sections" '対処:' "$B"
assert_has "c3a run2: body has the effect" '影響:' "$B"
assert_not_has "c3a run2: body carries no origin IP" '192.0.2.10' "$B"
assert_eq "c3a run2: pushed=[expiring] runs=2" '{"runs":2,"pushed":["expiring"]}' "$(st '.web_tls | {runs, pushed}')"
run_check; rc=$?
assert_eq "c3a run3: silent" 0 "$(pushes)"
assert_eq "c3a run3: runs=3" 3 "$(st '.web_tls.runs')"

echo "=== case 3a2: an already expired certificate says so ==="
new_sandbox c3a2
set_tls_days -2
run_check; run_check
assert_eq "c3a2: one notice" 1 "$(pushes)"
assert_eq "c3a2: title says expired" '公開サイトの証明書が期限切れ' "$(push_title 1)"

echo "=== case 3b: body without the token -> silent, one notice, silent ==="
new_sandbox c3b
set_body missing
run_check; rc=$?
assert_eq "c3b run1: no notice" 0 "$(pushes)"
assert_eq "c3b run1: web_body runs=1 pushed=[]" '{"runs":1,"pushed":[]}' "$(st '.web_body | {runs, pushed}')"
assert_eq "c3b run1: web_tls untouched" null "$(st '.web_tls')"
run_check
assert_eq "c3b run2: one notice" 1 "$(pushes)"
assert_eq "c3b run2: priority high" high "$(push_prio 1)"
assert_eq "c3b run2: title" "$BODY_MISSING_TITLE" "$(push_title 1)"
B="$(push_body 1)"
assert_has "c3b run2: body has the standard sections" '影響:' "$B"
assert_not_has "c3b run2: body carries no origin IP" '192.0.2.10' "$B"
assert_eq "c3b run2: pushed=[token_missing]" '["token_missing"]' "$(st '.web_body.pushed')"
run_check
assert_eq "c3b run3: silent" 0 "$(pushes)"

echo "=== case 3c: both abnormal at once -> two independent notices ==="
new_sandbox c3c
set_tls_days 2; set_body missing
run_check; run_check
assert_eq "c3c run2: two notices" 2 "$(pushes)"
run_check
assert_eq "c3c run3: silent" 0 "$(pushes)"

echo "=== case 4: unreadable / unreachable never count as healthy ==="
new_sandbox c4a
set_tls_mode fail
run_check
assert_eq "c4a run1: web_tls opened (unreadable is abnormal)" 1 "$(st '.web_tls.runs')"
run_check
assert_eq "c4a run2: one notice" 1 "$(pushes)"
assert_eq "c4a run2: title" "$TLS_UNREADABLE_TITLE" "$(push_title 1)"
assert_eq "c4a run2: pushed=[unreadable]" '["unreadable"]' "$(st '.web_tls.pushed')"
new_sandbox c4b
set_tls_mode garbage
run_check; run_check
assert_eq "c4b: an unparseable notAfter is unreadable" "$TLS_UNREADABLE_TITLE" "$(push_title 1)"
new_sandbox c4c
set_body fail
run_check
assert_eq "c4c run1: web_body opened (a failed GET is abnormal)" 1 "$(st '.web_body.runs')"
run_check
assert_eq "c4c run2: title" "$BODY_UNREACHABLE_TITLE" "$(push_title 1)"
assert_eq "c4c run2: pushed=[unreachable]" '["unreachable"]' "$(st '.web_body.pushed')"
new_sandbox c4d
set_body http500
run_check; run_check
assert_eq "c4d: a 500 front page is unreachable, not token_missing" "$BODY_UNREACHABLE_TITLE" "$(push_title 1)"

echo "=== case 5: unreadable then expiring notifies again; the same reason does not ==="
new_sandbox c5
set_tls_mode fail
run_check; run_check
assert_eq "c5 setup: unreadable notice sent" 1 "$(pushes)"
set_tls_mode ok; set_tls_days 2
run_check
assert_eq "c5: expiring after unreadable notifies once more" 1 "$(pushes)"
assert_re "c5: title is the expiring one" "$TLS_EXPIRING_RE" "$(push_title 1)"
assert_eq "c5: pushed holds both reasons" '["unreadable","expiring"]' "$(st '.web_tls.pushed')"
run_check
assert_eq "c5: same reason again is silent" 0 "$(pushes)"

echo "=== case 6: /health down -> neither check is fetched, nothing notified, fields unchanged ==="
new_sandbox c6
set_tls_days 2; set_body missing
run_check
seed '.web_tls = {started_at: 1700000000, runs: 1, pushed: []} | .web_body = {started_at: 1700000000, runs: 1, pushed: []}'
BEFORE="$(jq -S -c '{web_tls, web_body}' "$STATE")"
set_health 503
run_check; rc=$?
assert_eq "c6: rc=0" 0 "$rc"
assert_eq "c6: no GET of the front page" 0 "$(home_gets)"
assert_eq "c6: no TLS connection" 0 "$(tls_conns)"
assert_eq "c6: no tls/body notice (only the web incident may exist; it is silent on run 1)" 0 "$(pushes)"
assert_eq "c6: both fields unchanged" "$BEFORE" "$(jq -S -c '{web_tls, web_body}' "$STATE")"

echo "=== case 7: recovery ==="
new_sandbox c7a
set_tls_days 2
run_check; run_check
assert_eq "c7a setup: expiring notice sent" 1 "$(pushes)"
set_tls_days 30
run_check; rc=$?
assert_eq "c7a: rc=0" 0 "$rc"
assert_eq "c7a: one recovery notice" 1 "$(pushes)"
assert_eq "c7a: priority default" default "$(push_prio 1)"
assert_eq "c7a: title" "$TLS_OK_TITLE" "$(push_title 1)"
assert_eq "c7a: web_tls back to null" null "$(st '.web_tls')"
run_check
assert_eq "c7a: stays silent afterwards" 0 "$(pushes)"
new_sandbox c7b
set_body missing
run_check; run_check
set_body ok
run_check
assert_eq "c7b: body recovery notice" 1 "$(pushes)"
assert_eq "c7b: title" "$BODY_OK_TITLE" "$(push_title 1)"
assert_eq "c7b: web_body null" null "$(st '.web_body')"
new_sandbox c7c
set_tls_days 2; set_body missing
run_check
set_tls_days 30; set_body ok
run_check; rc=$?
assert_eq "c7c: a blip that healed before any notice stays silent" 0 "$(pushes)"
assert_eq "c7c: web_tls null" null "$(st '.web_tls')"
assert_eq "c7c: web_body null" null "$(st '.web_body')"

echo "=== case 8: a notice that cannot be kept does not advance pushed ==="
new_sandbox c8
set_tls_days 2
run_check
set_notify_lost 1
run_check; rc=$?
assert_eq "c8 run2: rc=6" 6 "$rc"
assert_eq "c8 run2: one attempt" 1 "$(pushes)"
assert_eq "c8 run2: pushed stays []" '[]' "$(st '.web_tls.pushed')"
assert_eq "c8 run2: runs still advances (observation)" 2 "$(st '.web_tls.runs')"
set_notify_lost 0
run_check; rc=$?
assert_eq "c8 run3: rc=0" 0 "$rc"
assert_eq "c8 run3: the notice goes out once" 1 "$(pushes)"
assert_eq "c8 run3: pushed=[expiring]" '["expiring"]' "$(st '.web_tls.pushed')"
new_sandbox c8b
set_body missing
run_check; run_check
set_body ok; set_notify_lost 1
run_check; rc=$?
assert_eq "c8b recovery lost: rc=6" 6 "$rc"
assert_eq "c8b recovery lost: the field stays" '["token_missing"]' "$(st '.web_body.pushed')"
set_notify_lost 0
run_check; rc=$?
assert_eq "c8b next run: recovery goes out once" 1 "$(pushes)"
assert_eq "c8b next run: field cleared" null "$(st '.web_body')"

echo "=== case 9: malformed fields are quarantined like any schema break ==="
for bad in \
	'.web_tls = {started_at: 1700000000, runs: 2, pushed: true}' \
	'.web_tls = {started_at: 1700000000, runs: 2, pushed: ["frozen"]}' \
	'.web_tls = {started_at: 1700000000, runs: 2, pushed: {"a": "expiring"}}' \
	'.web_body = {started_at: 1700000000, runs: 2, pushed: {}}' \
	'.web_tls = {started_at: 1700000000, runs: 2, pushed: ["token_missing"]}' \
	'.web_tls = {started_at: 1700000000, runs: 0, pushed: []}' \
	'.web_tls = {started_at: 1700000000, runs: 1.5, pushed: []}' \
	'.web_tls = {started_at: "x", runs: 1, pushed: []}' \
	'.web_tls = "expiring"' \
	'.web_body = {started_at: 1700000000, runs: 2, pushed: false}' \
	'.web_body = {started_at: 1700000000, runs: 2, pushed: ["expiring"]}' \
	'.web_body = {started_at: 1700000000, runs: 0, pushed: []}' \
	'.web_body = "token_missing"'; do
	new_sandbox c9
	seed "$bad"
	run_check; rc=$?
	assert_eq "c9 [$bad]: exit 4" 4 "$rc"
	assert_eq "c9 [$bad]: diagnostics written" yes "$(quarantined)"
	assert_eq "c9 [$bad]: nothing fetched" 0 "$(home_gets)"
done
new_sandbox c9ok
seed '.web_tls = null | .web_body = null'
run_check; rc=$?
assert_eq "c9: explicit null fields are valid" 0 "$rc"
assert_eq "c9: explicit null fields not quarantined" no "$(quarantined)"

echo "=== case 10: a non-https URL skips the certificate check, state untouched ==="
new_sandbox c10
set_tls_days 2
run_check WEB_URL=http://example.invalid; rc=$?
assert_eq "c10: rc=0" 0 "$rc"
assert_eq "c10: no TLS connection" 0 "$(tls_conns)"
assert_eq "c10: web_tls untouched" null "$(st '.web_tls')"
assert_has "c10: one stderr line says why" 'not https' "$(cat "${S}/run.err")"
assert_eq "c10: the body is still checked" 1 "$(home_gets)"

echo "=== case 11: a 1 MiB body with the token first is not a false alarm ==="
new_sandbox c11
set_body big
run_check; run_check; rc=$?
assert_eq "c11: rc=0" 0 "$rc"
assert_eq "c11: no notice" 0 "$(pushes)"
assert_eq "c11: web_body stays null" null "$(st '.web_body')"

echo "=== case 12: without FY_LIVE nothing is notified or written ==="
new_sandbox c12
set_tls_days 2; set_body missing
run_check
seed '.web_tls.runs = 1 | .web_body.runs = 1'
SUM_BEFORE="$(cksum <"$STATE")"
run_check FY_LIVE=0; rc=$?
assert_eq "c12: rc=0" 0 "$rc"
assert_eq "c12: no notice" 0 "$(pushes)"
assert_eq "c12: state file untouched" "$SUM_BEFORE" "$(cksum <"$STATE")"
assert_has "c12: the would-be notices are printed" 'DRY' "$(cat "${S}/run.err" "${S}/run.out")"

t_summary web-tls-body
