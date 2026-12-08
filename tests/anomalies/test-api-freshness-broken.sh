#!/usr/bin/env bash
# tests/anomalies/test-api-freshness-broken.sh
#
# R11: the api_freshness watchdog in scripts/check-anomalies.sh used to only
# alert on STALE /api/validator.json (observedAt too old) and stayed
# completely silent when the endpoint itself was broken — missing,
# unreachable, HTTP error, or unparseable JSON — even though the site root
# (/health) was healthy. This test extracts the real transition block
# verbatim (via `sed`, anchored on its marker comments, so this test cannot
# silently drift from the shipped code) and exercises it against a stub
# `curl` covering: HTTP 200 fresh / HTTP 200 stale / HTTP 500 / curl
# transport failure / HTTP 200 with invalid JSON body / HTTP 200 with valid
# JSON missing observedAt — verifying every broken case fires exactly one
# alert (ok -> warn) and none of them alert twice (warn -> warn, dedup).
#
# Strategy mirrors tests/anomalies/test-candidate-state.sh: no real
# put (fyd_notify is a recording function here), no production state/lock file, no flock dependency (this
# extracted block doesn't touch the K-4 lock), so it runs on macOS too.
#
# GNU-date dependency: the extracted block uses `date -d` (GNU). On Linux
# the system `date` already provides this. On macOS, `gdate` (coreutils via
# Homebrew) is required; if neither is available the suite SKIPs with a
# clear reason instead of silently testing wrong semantics.

set -uo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
. "$REPO/tests/lib/assert.sh"
SCRIPT="$REPO/scripts/check-anomalies.sh"

. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/../.." && pwd)/tests/lib/tmpdir-guard.sh"
TMP="$(tg_make_tmpdir api-freshness-broken)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$TMP"' EXIT

FAILURES=()

assert_eq() {
  local label="$1" expected="$2" actual="$3" shown
  shown="$(printf '%-55s expected=%s actual=%s' "$label" "$expected" "$actual")"
  if [ "$expected" = "$actual" ]; then
    t_pass "$shown"
  else
    FAILURES+=("$label (expected='$expected', actual='$actual')")
    t_fail "$shown"
  fi
}

# === GNU date resolution (Linux native / macOS via gdate) ================
if [ "$(uname)" = "Linux" ]; then
  DATE_REAL="$(command -v date)"
elif command -v gdate >/dev/null 2>&1; then
  DATE_REAL="$(command -v gdate)"
else
  echo "SKIP: test-api-freshness-broken.sh requires GNU date (Linux 'date' or macOS 'gdate' via Homebrew coreutils)"
  exit 0
fi

# === extract the real api_freshness transition block from the live script
BLOCK_FILE="$TMP/api_freshness_block.sh"
sed -n '/^# === transition: api_freshness/,/^fi$/p' "$SCRIPT" > "$BLOCK_FILE"
if [ ! -s "$BLOCK_FILE" ]; then
  echo "FAIL: could not extract api_freshness transition block from $SCRIPT (markers moved/renamed?)" >&2
  exit 2
fi
# Sanity: the extracted block must contain the R11 "broken" branch, or this
# test is exercising stale pre-R11 code without knowing it.
if ! grep -q "endpoint 破損" "$BLOCK_FILE"; then
  echo "FAIL: extracted block missing the R11 'endpoint 破損' broken-alert branch" >&2
  exit 2
fi

mkdir -p "$TMP/bin"

# === stub curl: honours -o <file> and -w '%{http_code}', matching the
# exact invocation shape used by the extracted block. Two modes:
#
#   Single-shot (back-compat): every invocation returns the same response.
#     STUB_CURL_BODY  content written to the -o target (default: empty)
#     STUB_CURL_HTTP  string printed to stdout as the http_code (default: 200)
#     STUB_CURL_RC    curl's own exit code (default: 0)
#
#   Sequence: successive invocations return successive entries, so a single
#   script run that fetches twice (blip re-probe) can see two DIFFERENT
#   responses. Set STUB_CURL_SEQ to newline-separated "http|rc|body" entries
#   (body last, may contain ':' but not '|' — fine for our JSON). A per-run
#   counter file (STUB_CURL_COUNTER) advances each call; past the last entry
#   the last entry is reused (clamp). When STUB_CURL_SEQ is empty the
#   single-shot path above is used unchanged.
cat > "$TMP/bin/curl" <<'EOF'
#!/usr/bin/env bash
outfile=""
prev=""
for a in "$@"; do
  if [ "$prev" = "-o" ]; then outfile="$a"; fi
  prev="$a"
done

http="${STUB_CURL_HTTP:-200}"
rc="${STUB_CURL_RC:-0}"
body="${STUB_CURL_BODY:-}"

if [ -n "${STUB_CURL_SEQ:-}" ]; then
  n=0
  if [ -n "${STUB_CURL_COUNTER:-}" ] && [ -s "$STUB_CURL_COUNTER" ]; then
    n=$(cat "$STUB_CURL_COUNTER")
  fi
  selected=""; last=""; i=0
  old_ifs="$IFS"; IFS=$'\n'
  for e in $STUB_CURL_SEQ; do
    last="$e"
    [ "$i" = "$n" ] && selected="$e"
    i=$((i + 1))
  done
  IFS="$old_ifs"
  [ -z "$selected" ] && selected="$last"   # clamp past-end to last entry
  http="${selected%%|*}"
  rest="${selected#*|}"
  rc="${rest%%|*}"
  body="${rest#*|}"
  [ -n "${STUB_CURL_COUNTER:-}" ] && printf '%s' "$((n + 1))" > "$STUB_CURL_COUNTER"
fi

if [ -n "$outfile" ]; then
  printf '%s' "$body" > "$outfile"
fi
printf '%s' "$http"
exit "$rc"
EOF
chmod +x "$TMP/bin/curl"

# === stub date: forwards to the resolved GNU date binary regardless of
# which literal name ("date" vs "gdate") the test host provides it under.
cat > "$TMP/bin/date" <<EOF
#!/usr/bin/env bash
exec "$DATE_REAL" "\$@"
EOF
chmod +x "$TMP/bin/date"

# set_stub_curl <http_code> <body> [<curl_rc>] — the stub curl is invoked
# from a `bash -c` child process spawned inside run_case (a real exec, not
# a plain subshell), so these must be genuinely exported to cross that
# process boundary — plain prefix-assignment on an assignment-only command
# line ("VAR=x OUT=$(...)") does NOT export, it only sets a shell-local var.
export STUB_CURL_HTTP STUB_CURL_BODY STUB_CURL_RC STUB_CURL_SEQ STUB_CURL_COUNTER FRESH_REPROBE_SLEEP
STUB_CURL_COUNTER="$TMP/curl_counter"
# Collapse the script's failure-path re-probe sleep to zero so the suite stays
# fast; the script defaults this to 10s in production.
FRESH_REPROBE_SLEEP=0
set_stub_curl() {
  STUB_CURL_HTTP="$1"
  STUB_CURL_BODY="$2"
  STUB_CURL_RC="${3:-0}"
  STUB_CURL_SEQ=""          # single-shot mode
  : > "$STUB_CURL_COUNTER"  # reset per-run sequence cursor
}

# set_stub_curl_seq "<http>|<rc>|<body>" ... — successive curl invocations in
# one script run return successive entries (used to exercise the blip re-probe
# where attempt #1 and attempt #2 differ).
set_stub_curl_seq() {
  local IFS=$'\n'
  STUB_CURL_SEQ="$*"
  STUB_CURL_HTTP=""; STUB_CURL_BODY=""; STUB_CURL_RC=""
  : > "$STUB_CURL_COUNTER"
}

# run_case <orig_fresh> <web_status> -> prints "candidate_field=<val|none> notify_calls=<n> notify_titles=<t1;t2;...>"
run_case() {
  local orig_fresh="$1" web_status="$2"
  PATH="$TMP/bin:$PATH" bash -c '
    set -uo pipefail
    ORIG_FRESH_FIXTURE="'"$orig_fresh"'"
    OBS_WEB_STATUS="'"$web_status"'"
    WEB_URL="https://example.invalid"

    orig_get() { printf "%s" "$ORIG_FRESH_FIXTURE"; }
    NOTIFY_CALLS=0
    NOTIFY_TITLES=""
    fyd_notify() {
      local prio="$1" title="$2" body="$3"
      NOTIFY_CALLS=$((NOTIFY_CALLS + 1))
      NOTIFY_TITLES="${NOTIFY_TITLES}${NOTIFY_TITLES:+;}${title}"
      return 0
    }
    CANDIDATE_FIELD_VAL="none"
    candidate_set() {
      local path="$1" val="$2"
      if [ "$path" = ".api_freshness" ]; then CANDIDATE_FIELD_VAL="$val"; fi
      return 0
    }

    '"$(cat "$BLOCK_FILE")"'

    printf "candidate_field=%s notify_calls=%s notify_titles=%s\n" \
      "$CANDIDATE_FIELD_VAL" "$NOTIFY_CALLS" "$NOTIFY_TITLES"
  '
}

field_of() { echo "$1" | sed -n 's/.*candidate_field=\([^ ]*\).*/\1/p'; }
calls_of() { echo "$1" | sed -n 's/.*notify_calls=\([^ ]*\).*/\1/p'; }

echo "=== R11 api_freshness broken-endpoint classification ==="

NOW_ISO_REAL=$("$DATE_REAL" -u +%Y-%m-%dT%H:%M:%SZ)

# --- baseline: healthy, fresh observedAt -> no transition, no alert ------
set_stub_curl 200 "{\"observedAt\":\"${NOW_ISO_REAL}\"}"
OUT=$(run_case ok 200)
assert_eq "fresh+ok: candidate untouched" "none" "$(field_of "$OUT")"
assert_eq "fresh+ok: no notify"           "0"    "$(calls_of "$OUT")"

# --- pre-existing STALE behaviour still works (regression guard) ---------
OLD_ISO_REAL=$("$DATE_REAL" -u -d '@'"$(( $("$DATE_REAL" +%s) - 1200 ))" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null \
  || "$DATE_REAL" -u -r "$(( $("$DATE_REAL" +%s) - 1200 ))" +%Y-%m-%dT%H:%M:%SZ)
set_stub_curl 200 "{\"observedAt\":\"${OLD_ISO_REAL}\"}"
OUT=$(run_case ok 200)
assert_eq "stale (20min)+ok: candidate -> warn" '"warn"' "$(field_of "$OUT")"
assert_eq "stale (20min)+ok: 1 notify"           "1"      "$(calls_of "$OUT")"

# --- R11: HTTP 500 from the endpoint (site root healthy) -> broken alert -
set_stub_curl 500 "<html>error</html>"
OUT=$(run_case ok 200)
assert_eq "HTTP 500+ok: candidate -> warn" '"warn"' "$(field_of "$OUT")"
assert_eq "HTTP 500+ok: 1 notify"          "1"      "$(calls_of "$OUT")"

# --- R11: curl transport failure -> broken alert --------------------------
set_stub_curl 000 "" 7
OUT=$(run_case ok 200)
assert_eq "curl fail+ok: candidate -> warn" '"warn"' "$(field_of "$OUT")"
assert_eq "curl fail+ok: 1 notify"          "1"      "$(calls_of "$OUT")"

# --- R11: HTTP 200 but invalid JSON body -> broken alert ------------------
set_stub_curl 200 "not json at all"
OUT=$(run_case ok 200)
assert_eq "invalid JSON+ok: candidate -> warn" '"warn"' "$(field_of "$OUT")"
assert_eq "invalid JSON+ok: 1 notify"          "1"      "$(calls_of "$OUT")"

# --- R11: HTTP 200, valid JSON, but observedAt missing -> broken alert ---
set_stub_curl 200 '{"someOtherField":true}'
OUT=$(run_case ok 200)
assert_eq "missing observedAt+ok: candidate -> warn" '"warn"' "$(field_of "$OUT")"
assert_eq "missing observedAt+ok: 1 notify"          "1"      "$(calls_of "$OUT")"

# --- dedup: already warn (broken again) -> no re-notify, no re-set -------
set_stub_curl 500 "<html>error</html>"
OUT=$(run_case warn 200)
assert_eq "HTTP 500+already-warn: no re-notify" "0"    "$(calls_of "$OUT")"
assert_eq "HTTP 500+already-warn: candidate untouched" "none" "$(field_of "$OUT")"

# --- recovery: was warn, now fresh+valid -> candidate -> ok --------------
set_stub_curl 200 "{\"observedAt\":\"${NOW_ISO_REAL}\"}"
OUT=$(run_case warn 200)
assert_eq "recovery: candidate -> ok" '"ok"' "$(field_of "$OUT")"
assert_eq "recovery: 1 notify"        "1"    "$(calls_of "$OUT")"

# --- web-gated: site root itself down -> api_freshness check skipped -----
set_stub_curl 500 "<html>error</html>"
OUT=$(run_case ok 000)
assert_eq "site down: api_freshness untouched" "none" "$(field_of "$OUT")"
assert_eq "site down: no notify"               "0"    "$(calls_of "$OUT")"

echo ""
echo "=== blip re-probe: transient single-request failure vs sustained outage ==="

# --- transient blip absorbed: attempt #1 times out (curl rc=28 / HTTP 000),
#     attempt #2 succeeds with a FRESH observedAt; prior state ok. The
#     re-probe must swallow the blip: no "endpoint 破損" alert, state stays ok
#     (candidate untouched — a fresh+ok read is not a transition).
set_stub_curl_seq \
  "000|28|" \
  "200|0|{\"observedAt\":\"${NOW_ISO_REAL}\"}"
OUT=$(run_case ok 200)
assert_eq "blip absorbed: no notify"            "0"    "$(calls_of "$OUT")"
assert_eq "blip absorbed: candidate untouched"  "none" "$(field_of "$OUT")"

# --- sustained breakage: BOTH attempts fail (curl rc=28 / HTTP 000); prior
#     state ok. Re-probe confirms the outage -> exactly one ok->broken alert,
#     candidate -> warn (identical to today's behaviour for real outages).
set_stub_curl_seq \
  "000|28|" \
  "000|28|"
OUT=$(run_case ok 200)
assert_eq "sustained outage: 1 notify"          "1"      "$(calls_of "$OUT")"
assert_eq "sustained outage: candidate -> warn" '"warn"' "$(field_of "$OUT")"

echo ""
if ! t_summary api-freshness-broken; then
  printf '\nFailures:\n'
  for f in "${FAILURES[@]}"; do printf '  - %s\n' "$f"; done
  exit 1
fi
exit 0
