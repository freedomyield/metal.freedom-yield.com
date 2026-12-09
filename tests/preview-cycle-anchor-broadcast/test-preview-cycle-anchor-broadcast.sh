#!/usr/bin/env bash
# test-preview-cycle-anchor-broadcast.sh — suite for the NEW published-copy
# guard added to scripts/preview-cycle-anchor-broadcast.sh (2026-07-31
# walkthrough re-verification, R1).
#
# CHAIN: none — no network. A recording curl stub (FYD_CURL) serves fixture
#        bodies + HTTP codes from tempfiles; no real HTTP, no broadcast, no
#        proton invocation is ever reached (see scope note below).
#
# Scope (why this suite stops where it stops): the script's own header has
# always documented itself as "no automated test by design" for the FULL
# STAGE-1 pipeline — reaching real completion (exit 0) requires a live
# FY_CONFIG_DIR (xpr-account / anchor-sink) and a real sign-anchor-event.sh
# --dry-run run, neither of which this fix touches. What this fix DID add is
# the published-copy guard that runs immediately after the pre-existing
# committed-bytes guard ([1/5]) passes — so this suite drives the real
# script (real $0, so the real §3.5 keystore-guard lib and the real
# committed-bytes guard both run unstubbed) against a throwaway git fixture
# repo (REPO=<fixture>, so [1/5] deterministically resolves to "match"), with
# ONLY the new guard's `curl` call stubbed (FYD_CURL). FY_CONFIG_DIR is
# pointed at a guaranteed-nonexistent path, so once the new guard passes (or
# is skipped) the script always proceeds to its PRE-EXISTING [3/5] config-dir
# check and exits 3 there — a known, unrelated, already-documented stopping
# point. Exit 3 in the "pass"/"skip" cases below therefore PROVES the new
# guard did not block (a guard failure would exit 10, not 3); it is not
# asserting the whole pipeline completed.
#
# Cases:
#   1. published copy matches --source (same dag_root_computed)      -> guard
#      passes (no exit 10), reaches [2/5], eventually exits 3 (config dir).
#      Also asserts the cache-buster query param is present and UNIQUE
#      across repeated invocations (the mechanism that defeats the /api/*.json
#      120s edge cache).
#   2. published copy differs (different dag_root_computed)          -> exit 10,
#      distinct from the pre-existing exit 9 (local-HEAD guard).
#   3. published copy unreachable (curl fails, HTTP=000)             -> exit 10,
#      fail-closed, no guessing.
#   4. published copy is not valid JSON                               -> exit 10.
#   5. --skip-published-check                                        -> loud
#      stderr warning, guard NOT evaluated (curl stub never called), still
#      reaches [2/5] / exits 3 same as case 1.
#   6. the pre-existing local-HEAD guard (exit 9) and its --allow-uncommitted
#      escape hatch are UNCHANGED by this fix (regression guard).
#   pr_*. (L5, 2026-12-09) the recipients / auth expectation is read from the
#      public anchor record (history last line + its receipt, served by the
#      same FYD_CURL stub) and checked against the config and EVERY action of
#      the dry-run: cannot read -> exit 13, MISMATCH -> exit 14, both even
#      with --skip-published-check. The fake sign-anchor-event.sh reads the
#      config as the real one does, so a config that differs from the record
#      gives a dry-run that agrees with the config (the case that only a
#      record-based expectation can catch).
#
# Usage:
#   bash tests/preview-cycle-anchor-broadcast/test-preview-cycle-anchor-broadcast.sh
#
# Exit codes:
#   0  all cases PASS
#   1  any case FAILED

set -u

# Hermeticity: force a resolvable git commit identity for every git command
# this suite runs, regardless of the ambient environment. GIT_AUTHOR_NAME /
# GIT_COMMITTER_NAME environment variables — if merely *set*, even to an
# empty string — take precedence over ALL config sources (system, global,
# local repo config, and the per-invocation `-c user.name=...` this suite
# already uses via GITQ alike). A CI runner with no global git identity and
# an empty GECOS name derives an empty name and `git commit` dies with
# "empty ident name ... not allowed"; GITQ's `-c user.name=` does NOT help
# in that case, because an explicitly-empty env var already won. Exporting
# non-empty values here is the one thing that actually wins in every
# environment (see scripts/operator-local/test-commit-anchor-source.sh for
# the case where this was first found to matter). Values are obviously fake
# test fixtures (.invalid is the RFC 2606 reserved-for-testing TLD) — never
# a real operator name/email.
export GIT_AUTHOR_NAME="FYD Hermetic Test Suite"
export GIT_AUTHOR_EMAIL="fyd-hermetic-test@example.invalid"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME"
export GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="${REPO_ROOT}/scripts/preview-cycle-anchor-broadcast.sh"

if [ ! -f "$SCRIPT" ]; then
	echo "FATAL: script not found at $SCRIPT" >&2
	exit 1
fi

# shellcheck source=../lib/assert.sh
. "$REPO_ROOT/tests/lib/assert.sh"
ok()  { t_pass "$1"; }
bad() { t_fail "$1"; }

GITQ=(-c user.email=t@t -c user.name=t -c commit.gpgsign=false)
DUMMY_TX_ID="$(printf '%064d' 1)"
DAG_COMMITTED="c0ffee00c0ffee00c0ffee00c0ffee00c0ffee00c0ffee00c0ffee00c0ffee0"
DAG_OTHER="deadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeef"

BASE=""; FIXTURE_REPO=""; TEST_HOME=""; NO_CFG_DIR=""
CURL_STUB=""; CURL_LOG=""
. "$REPO_ROOT/tests/lib/tmpdir-guard.sh"
setup() {
	BASE="$(tg_make_tmpdir preview-cycle-anchor-broadcast-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
	TEST_HOME="$BASE/fake-home"                # satisfies the §3.5 keystore guard
	mkdir -p "$TEST_HOME"
	NO_CFG_DIR="$BASE/no-such-fy-config-dir"    # guaranteed absent -> [3/5] exit 3
	FIXTURE_REPO="$BASE/fixture-repo"
	mkdir -p "$FIXTURE_REPO/public/api"
	printf '{"schema_version":1,"observations_branch":{"cycle_number_observed":4},"dag_root_computed":"%s"}\n' \
		"$DAG_COMMITTED" > "$FIXTURE_REPO/public/api/anchor-source.json"
	git -C "$FIXTURE_REPO" "${GITQ[@]}" init -q -b main
	git -C "$FIXTURE_REPO" "${GITQ[@]}" add -A
	git -C "$FIXTURE_REPO" "${GITQ[@]}" commit -qm seed

	CURL_STUB="$BASE/curl-stub.sh"
	CURL_LOG="$BASE/curl-urls.log"
	# Recording curl stub. Emulates:
	#   curl -sS -o <outfile> -w "%{http_code}" --max-time N \
	#     -H '...' -H '...' <url>?cb=<unique>
	# Controlled by env, per kind of URL: <K>_FAIL=1 (simulate curl connection
	# failure, no output, exit 1 -> caller's `|| echo 000` fires), <K>_CODE
	# (HTTP status to report, default 200), <K>_BODY_FILE (fixture body to
	# serve), where <K> is PUB (the published anchor-source.json), HIST (the
	# public anchor history) or RCPT (an archived receipt). A receipt is served
	# only at RCPT_URL (the exact URL without the query); any other receipt
	# URL answers 404.
	cat > "$CURL_STUB" <<'STUBEOF'
#!/usr/bin/env bash
outfile=""
url=""
while [ $# -gt 0 ]; do
	case "$1" in
		-o) outfile="$2"; shift 2 ;;
		-w|--max-time) shift 2 ;;
		-H) shift 2 ;;
		-sS|-s|-S) shift ;;
		http*) url="$1"; shift ;;
		*) shift ;;
	esac
done
printf '%s\n' "$url" >> "${CURL_URL_LOG:?}"
case "$url" in
	*/api/anchor-history.jsonl\?cb=*) kind=HIST ;;
	*/anchor-receipt-*) kind=RCPT ;;
	*) kind=PUB ;;
esac
fail_var="${kind}_FAIL"; code_var="${kind}_CODE"; body_var="${kind}_BODY_FILE"
if [ "${!fail_var:-0}" = "1" ]; then
	exit 1
fi
code="${!code_var:-200}"
body="${!body_var:-}"
if [ "$kind" = RCPT ] && [ "${url%%\?*}" != "${RCPT_URL:-}" ]; then
	code=404; body=""
fi
if [ -n "$outfile" ] && [ -n "$body" ] && [ -f "$body" ]; then
	cat "$body" > "$outfile"
fi
printf '%s' "$code"
STUBEOF
	chmod +x "$CURL_STUB"
}
teardown() { tg_remove_tmpdir "$BASE"; BASE=""; }

write_pub_source() {
	# write_pub_source <outfile> <dag_root_computed_hex>
	printf '{"schema_version":1,"dag_root_computed":"%s"}\n' "$2" > "$1"
}

# run_preview <extra-arg...> — invokes the REAL script by its real path (so
# $0-derived SCRIPT_DIR resolves the real scripts/lib/require-keystore-home.sh
# unstubbed), with REPO redirected to the throwaway fixture repo and
# FY_CONFIG_DIR redirected to a guaranteed-absent path.
run_preview() {
	CURL_URL_LOG="$CURL_LOG" \
	HOME="$TEST_HOME" \
	REPO="$FIXTURE_REPO" \
	FY_CONFIG_DIR="$NO_CFG_DIR" \
	ANCHOR_SOURCE_URL="https://example.test/api/anchor-source.json" \
	FYD_CURL="$CURL_STUB" \
	PUB_FAIL="${PUB_FAIL:-0}" PUB_CODE="${PUB_CODE:-200}" PUB_BODY_FILE="${PUB_BODY_FILE:-}" \
	DRYLOG="$BASE/dryrun.json" \
		bash "$SCRIPT" --source=public/api/anchor-source.json \
			--testnet-tx-id="$DUMMY_TX_ID" "$@"
}

# ---- case 1: published copy matches --source -> guard passes, reaches [2/5],
#      exits 3 at the pre-existing (unrelated) config-dir check -------------
setup
PUB_BODY_FILE="$BASE/pub-match.json"
write_pub_source "$PUB_BODY_FILE" "$DAG_COMMITTED"
OUT="$(PUB_CODE=200 PUB_BODY_FILE="$PUB_BODY_FILE" run_preview 2>&1)"
RC=$?
[ "$RC" -eq 3 ] \
	&& ok "match: guard passes, script proceeds to the pre-existing config-dir exit (3)" \
	|| bad "match: expected exit 3 (guard did not block), got $RC (out: $OUT)"
echo "$OUT" | grep -q 'published copy matches committed bytes' \
	&& ok "match: success line printed" \
	|| bad "match: success line missing (out: $OUT)"
echo "$OUT" | grep -q '\[2/5\]' \
	&& ok "match: script advanced past the new guard into [2/5]" \
	|| bad "match: [2/5] marker missing — guard may have blocked (out: $OUT)"
[ -s "$CURL_LOG" ] && grep -q '?cb=' "$CURL_LOG" \
	&& ok "match: fetch used a cache-busting query param" \
	|| bad "match: no ?cb= query param seen (log: $(cat "$CURL_LOG" 2>/dev/null))"
teardown

# ---- case 1b: cache-buster is unique across two separate invocations ------
setup
PUB_BODY_FILE="$BASE/pub-match.json"
write_pub_source "$PUB_BODY_FILE" "$DAG_COMMITTED"
PUB_CODE=200 PUB_BODY_FILE="$PUB_BODY_FILE" run_preview >/dev/null 2>&1
PUB_CODE=200 PUB_BODY_FILE="$PUB_BODY_FILE" run_preview >/dev/null 2>&1
CB1="$(sed -n '1p' "$CURL_LOG" | grep -oE 'cb=[^&[:space:]]+')"
CB2="$(sed -n '2p' "$CURL_LOG" | grep -oE 'cb=[^&[:space:]]+')"
[ -n "$CB1" ] && [ -n "$CB2" ] && [ "$CB1" != "$CB2" ] \
	&& ok "cache-buster: two invocations use two different cb= values" \
	|| bad "cache-buster: expected distinct cb= values, got '$CB1' and '$CB2'"
teardown

# ---- case 2: published copy DIFFERS -> exit 10 (new code, distinct from 9) -
setup
PUB_BODY_FILE="$BASE/pub-stale.json"
write_pub_source "$PUB_BODY_FILE" "$DAG_OTHER"
OUT="$(PUB_CODE=200 PUB_BODY_FILE="$PUB_BODY_FILE" run_preview 2>&1)"
RC=$?
[ "$RC" -eq 10 ] \
	&& ok "differ: mismatch -> exit 10" \
	|| bad "differ: expected exit 10, got $RC (out: $OUT)"
echo "$OUT" | grep -q 'does NOT match committed bytes' \
	&& ok "differ: message names the mismatch" \
	|| bad "differ: message missing (out: $OUT)"
echo "$OUT" | grep -q "$DAG_COMMITTED" && echo "$OUT" | grep -q "$DAG_OTHER" \
	&& ok "differ: message shows both dag_root_computed values" \
	|| bad "differ: expected both hashes in output (out: $OUT)"
teardown

# ---- case 3: published copy UNREACHABLE -> exit 10, fail-closed -----------
setup
OUT="$(PUB_FAIL=1 run_preview 2>&1)"
RC=$?
[ "$RC" -eq 10 ] \
	&& ok "unreachable: curl failure -> exit 10 (fail-closed)" \
	|| bad "unreachable: expected exit 10, got $RC (out: $OUT)"
echo "$OUT" | grep -q 'could not fetch published copy' \
	&& ok "unreachable: message states fetch failure, no guessing" \
	|| bad "unreachable: message missing (out: $OUT)"
teardown

# ---- case 4: published copy is not valid JSON -> exit 10 ------------------
setup
PUB_BODY_FILE="$BASE/pub-garbage.txt"
printf 'not json at all' > "$PUB_BODY_FILE"
OUT="$(PUB_CODE=200 PUB_BODY_FILE="$PUB_BODY_FILE" run_preview 2>&1)"
RC=$?
[ "$RC" -eq 10 ] \
	&& ok "invalid-json: unparseable published body -> exit 10" \
	|| bad "invalid-json: expected exit 10, got $RC (out: $OUT)"
echo "$OUT" | grep -q 'not valid JSON' \
	&& ok "invalid-json: message names the parse failure" \
	|| bad "invalid-json: message missing (out: $OUT)"
teardown

# ---- case 5: --skip-published-check -> warned pass, guard not evaluated ---
setup
OUT="$(run_preview --skip-published-check 2>&1)"
RC=$?
[ "$RC" -eq 3 ] \
	&& ok "skip: warned pass, still reaches the pre-existing config-dir exit (3)" \
	|| bad "skip: expected exit 3 (not blocked), got $RC (out: $OUT)"
echo "$OUT" | grep -q -- '--skip-published-check given' \
	&& ok "skip: loud warning printed" \
	|| bad "skip: warning missing (out: $OUT)"
[ ! -s "$CURL_LOG" ] \
	&& ok "skip: the published-copy curl fetch was never invoked" \
	|| bad "skip: expected no curl call, but log has: $(cat "$CURL_LOG" 2>/dev/null)"
teardown

# ---- case 6 (regression): pre-existing local-HEAD guard (exit 9) and its
#      --allow-uncommitted escape hatch are unchanged by this fix -----------
setup
# --source points at a file that differs from the fixture repo's committed
# HEAD copy -> the PRE-EXISTING committed-bytes guard ([1/5]) must still fail
# with exit 9, and the NEW published-copy guard must never even run (no
# curl call), since it only runs once [1/5] resolves to "match".
BAD_SRC="$BASE/uncommitted-source.json"
write_pub_source "$BAD_SRC" "$DAG_OTHER"
OUT="$(CURL_URL_LOG="$CURL_LOG" HOME="$TEST_HOME" REPO="$FIXTURE_REPO" \
	FY_CONFIG_DIR="$NO_CFG_DIR" FYD_CURL="$CURL_STUB" DRYLOG="$BASE/dryrun.json" \
	bash "$SCRIPT" --source="$BAD_SRC" --testnet-tx-id="$DUMMY_TX_ID" 2>&1)"
RC=$?
[ "$RC" -eq 9 ] \
	&& ok "regression: local-HEAD guard still exits 9 on mismatch (unchanged)" \
	|| bad "regression: expected exit 9, got $RC (out: $OUT)"
[ ! -s "$CURL_LOG" ] \
	&& ok "regression: published-copy guard never runs when [1/5] itself fails" \
	|| bad "regression: unexpected curl call when [1/5] should have blocked first"
# --allow-uncommitted still overrides [1/5] and continues (unchanged); the
# published-copy guard then runs (GUARD_STATUS=match is not required by this
# fix's design — see script comment — so we only assert [1/5]'s own behavior
# here, not exit code, since --allow-uncommitted intentionally proceeds past
# a config-dir failure the same as before this fix).
OUT2="$(CURL_URL_LOG="$CURL_LOG" HOME="$TEST_HOME" REPO="$FIXTURE_REPO" \
	FY_CONFIG_DIR="$NO_CFG_DIR" FYD_CURL="$CURL_STUB" DRYLOG="$BASE/dryrun.json" \
	bash "$SCRIPT" --source="$BAD_SRC" --testnet-tx-id="$DUMMY_TX_ID" --allow-uncommitted 2>&1)"
RC2=$?
echo "$OUT2" | grep -q -- '--allow-uncommitted given' \
	&& ok "regression: --allow-uncommitted escape hatch still works (unchanged)" \
	|| bad "regression: --allow-uncommitted behavior changed (out: $OUT2)"
[ "$RC2" -eq 3 ] \
	&& ok "regression: --allow-uncommitted proceeds past [1/5] to the pre-existing config-dir exit (3)" \
	|| bad "regression: expected exit 3 after --allow-uncommitted, got $RC2 (out: $OUT2)"
[ ! -s "$CURL_LOG" ] \
	&& ok "regression: published-copy guard also skipped on the --allow-uncommitted (mismatch) path — no curl call" \
	|| bad "regression: unexpected curl call on the --allow-uncommitted path"
teardown

# ---- gate 1 pre-check ([4/5]) must ask the SAME question bin/safe-broadcast's
#      gate 1 asks (2026-11-06: the preview sent no content-type, the live
#      history endpoint answered 400, and every preview showed MISS) ----------
# CHAIN: none — no network. A recording `curl` and `proton` stub sit first on
# PATH; the fixture repo carries a stub scripts/sign-anchor-event.sh so the
# script runs all the way through [4/5] and exits 0.
HIST_TX="$(printf '%064d' 7)"
# The public anchor record (L5): fake names only. The history carries an OLDER
# line with another actor first, then the previous anchor's line, then a blank
# line — so reading anything but the last non-blank line is caught.
FAKE_ACTOR="fakeanchor12"; FAKE_SINK="fakesink1"
FAKE_TX="$(printf 'ab%.0s' $(seq 32))"
OLDER_TX="$(printf 'cd%.0s' $(seq 32))"
SITE_BASE="https://example.test"
receipt_rel() { printf 'api/archive/anchor-receipt-%s.json' "$1"; }
# write_history [jq filter applied to the last line]
write_history() {
	{
		jq -nc --arg tx "$OLDER_TX" --arg p "$(receipt_rel "$OLDER_TX")" \
			'{signing_actor:"olderacct1",signing_permission:"active",tx_id:$tx,archived_receipt_path:$p}'
		jq -nc --arg a "$FAKE_ACTOR" --arg tx "$FAKE_TX" --arg p "$(receipt_rel "$FAKE_TX")" \
			'{schema_version:2,event_type:"cycle",signing_actor:$a,signing_permission:"anchor",tx_id:$tx,archived_receipt_path:$p}' \
			| jq -c "${1:-.}"
		printf '\n'
	} > "$BASE/hist.jsonl"
}
# write_receipt [jq filter]
write_receipt() {
	jq -nc --arg a "$FAKE_ACTOR" --arg tx "$FAKE_TX" --arg s "$FAKE_SINK" \
		'{signing_actor:$a,anchor:{tx_id:$tx,sink:$s,quantity:"0.0001 XPR"}}' | jq -c "${1:-.}" > "$BASE/rcpt.json"
}
G1_STUBDIR=""; G1_LOG=""; G1_TREE=""; G1_TREE_V2=""
g1_setup() {
	setup
	G1_STUBDIR="$BASE/stubbin"; G1_LOG="$BASE/hist-requests.log"; : > "$G1_LOG"
	mkdir -p "$G1_STUBDIR" "$BASE/cfg" "$FIXTURE_REPO/scripts"
	# surrounding whitespace: the preview must trim it, as sign-anchor-event.sh does
	printf ' %s \n' "$FAKE_ACTOR" > "$BASE/cfg/xpr-account"
	printf '%s\n\n' "$FAKE_SINK" > "$BASE/cfg/anchor-sink"
	write_history; write_receipt
	# Fake of the real child: like it, the dry-run's actor and sink come from
	# FY_CONFIG_DIR. Knobs: STUB_MEMO_PREFIX (default fya1c4; "none" = no
	# memo_prefix), STUB_ODD_TO (the 4th action's to), STUB_ODD_PERMISSION
	# (the 3rd action's permission), STUB_NO_ACTIONS=1 (an empty action list),
	# STUB_NO_TO=1 (the 2nd action has no data.to), STUB_NO_AUTH=1 (the 2nd
	# action has no authorization).
	cat > "$FIXTURE_REPO/scripts/sign-anchor-event.sh" <<'SIGNEOF'
#!/usr/bin/env bash
from="$(tr -d '\r\n\t ' < "$FY_CONFIG_DIR/xpr-account")"
to="$(tr -d '\r\n\t ' < "$FY_CONFIG_DIR/anchor-sink")"
jq -nc --arg from "$from" --arg to "$to" --arg prefix "${STUB_MEMO_PREFIX:-fya1c4}" \
	--arg odd_to "${STUB_ODD_TO:-}" --arg odd_perm "${STUB_ODD_PERMISSION:-}" --arg none "${STUB_NO_ACTIONS:-0}" \
	--arg no_to "${STUB_NO_TO:-0}" --arg no_auth "${STUB_NO_AUTH:-0}" '
	def act($i): {authorization:[{actor:$from, permission:(if $i == 2 and $odd_perm != "" then $odd_perm else "anchor" end)}],
	              data:{from:$from, to:(if $i == 3 and $odd_to != "" then $odd_to else $to end), memo:$prefix, quantity:"0.0001 XPR"}};
	(if $prefix == "none" then {} else {memo_prefix:$prefix} end)
	+ {tx:{actions:(if $none == "1" then [] else [act(0), act(1), act(2), act(3)]
	    | (if $no_to == "1" then .[1] |= del(.data.to) else . end)
	    | (if $no_auth == "1" then .[1] |= del(.authorization) else . end) end)}}'
SIGNEOF
	# The absence check is a CHILD of the preview, resolved from REPO like
	# sign-anchor-event.sh: this fake lives in the fixture repo and records
	# its arguments. ABS_RC (default 0) is the exit it returns.
	cat > "$FIXTURE_REPO/scripts/check-cycle-anchor-absent.sh" <<'ABSEOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${ABS_ARGS_LOG:?}"
[ "${ABS_RC:-0}" = 0 ] && echo 'ABSENT prefix=fya1c4 profile=xpr-mainnet floor=1 bases=1'
exit "${ABS_RC:-0}"
ABSEOF
	cat > "$G1_STUBDIR/proton" <<'PEOF'
#!/usr/bin/env bash
echo '{}'
PEOF
	# History endpoint emulation (the 2026-11-06 behaviour): a v1 POST without
	# `content-type:application/json` is a 400 (curl -f -> rc 22, no body;
	# without -f the error body is printed). V1_BODY / V2_BODY serve the answers.
	cat > "$G1_STUBDIR/curl" <<'CEOF'
#!/usr/bin/env bash
method=GET; ctype=0; url=""; fflag=0
while [ $# -gt 0 ]; do
	case "$1" in
		-X) method="$2"; shift 2 ;;
		-H) case "$(printf '%s' "$2" | tr 'A-Z' 'a-z' | tr -d ' ')" in content-type:application/json*) ctype=1 ;; esac; shift 2 ;;
		-d) method=POST; shift 2 ;;
		--max-time) shift 2 ;;
		-[a-zA-Z]*) case "$1" in *f*) fflag=1 ;; esac; shift ;;
		http*) url="$1"; shift ;;
		*) shift ;;
	esac
done
printf '%s ct=%s %s\n' "$method" "$ctype" "$url" >> "${HIST_LOG:?}"
case "$url" in
	*/v1/history/get_transaction)
		if [ "$method" != POST ] || [ "$ctype" != 1 ]; then
			[ "$fflag" = 1 ] && exit 22
			printf '%s' "{\"code\":400,\"message\":\"body must have required property 'id'\"}"; exit 0
		fi
		[ -n "${V1_BODY:-}" ] || exit 22
		printf '%s' "$V1_BODY" ;;
	*/v2/history/get_transaction\?id=*)
		[ -n "${V2_BODY:-}" ] || exit 22
		printf '%s' "$V2_BODY" ;;
	*) exit 22 ;;
esac
CEOF
	chmod +x "$G1_STUBDIR/curl" "$G1_STUBDIR/proton"
	# Throwaway copies of scripts/ + config/ so this suite can run a MUTANT of
	# the script and an id-only profile without touching the real tree.
	G1_TREE="$BASE/tree"; mkdir -p "$G1_TREE"
	cp -R "$REPO_ROOT/scripts" "$G1_TREE/scripts"; cp -R "$REPO_ROOT/config" "$G1_TREE/config"
	G1_TREE_V2="$BASE/tree-v2"; mkdir -p "$G1_TREE_V2"
	cp -R "$REPO_ROOT/scripts" "$G1_TREE_V2/scripts"; cp -R "$REPO_ROOT/config" "$G1_TREE_V2/config"
	jq '.profiles["xpr-mainnet"].push_response="id-only" | .profiles["xpr-testnet"].push_response="id-only"' \
		"$REPO_ROOT/config/a-chain-profiles.json" > "$G1_TREE_V2/config/a-chain-profiles.json"
}
# g1_run <script> [VAR=val ...] — runs [1/5]..[5/5] with the stubs.
g1_run() {
	local script="$1"; shift
	env PATH="$G1_STUBDIR:$PATH" HIST_LOG="$G1_LOG" CURL_URL_LOG="$CURL_LOG" \
		HOME="$TEST_HOME" REPO="$FIXTURE_REPO" FY_CONFIG_DIR="$BASE/cfg" \
		ABS_ARGS_LOG="$BASE/abs-args.log" \
		ANCHOR_SITE_BASE="$SITE_BASE" HIST_BODY_FILE="$BASE/hist.jsonl" RCPT_BODY_FILE="$BASE/rcpt.json" \
		RCPT_URL="${SITE_BASE}/$(receipt_rel "$FAKE_TX")" \
		DRYLOG="$BASE/dryrun.json" FYD_CURL="$CURL_STUB" "$@" \
		bash "$script" --source=public/api/anchor-source.json \
			--testnet-tx-id="$HIST_TX" --skip-published-check 2>&1
}
g1_line() { printf '%s\n' "$1" | grep 'gate1 testnet-tx' | head -1; }
V1_OK="{\"id\":\"$HIST_TX\",\"block_num\":123,\"traces\":[]}"

# G1: the v1 POST carries content-type -> block_num shown, check mark
g1_setup
OUT="$(g1_run "$SCRIPT" V1_BODY="$V1_OK")"; RC=$?
LINE="$(g1_line "$OUT")"
[ "$RC" -eq 0 ] && ok "gate1: preview runs through [4/5] to exit 0" || bad "gate1: expected exit 0, got $RC (out: $OUT)"
case "$LINE" in *"block_num: 123"*"✓"*) ok "gate1: v1 POST with content-type resolves -> block_num + check" ;; *) bad "gate1: expected 'block_num: 123 ✓', got: $LINE" ;; esac
grep -q '^POST ct=1 .*/v1/history/get_transaction$' "$G1_LOG" \
	&& ok "gate1: request is a POST with content-type:application/json" \
	|| bad "gate1: no POST+content-type request seen (log: $(cat "$G1_LOG"))"
teardown

# G2 (mutant): drop the content-type header -> the stubbed endpoint answers 400
#      -> MISS. G1 above fails against this mutant.
g1_setup
sed -i.bak "s/-H 'content-type:application\/json'//" "$G1_TREE/scripts/preview-cycle-anchor-broadcast.sh"
if cmp -s "$G1_TREE/scripts/preview-cycle-anchor-broadcast.sh" "$REPO_ROOT/scripts/preview-cycle-anchor-broadcast.sh"; then
	bad "mutant(no content-type): the sed did not change the script (mutation not applied)"
else
	OUT="$(g1_run "$G1_TREE/scripts/preview-cycle-anchor-broadcast.sh" V1_BODY="$V1_OK")"
	LINE="$(g1_line "$OUT")"
	case "$LINE" in *"block_num: 123"*) bad "mutant(no content-type) NOT caught: still resolved ($LINE)" ;; *) ok "mutant(no content-type) caught: gate1 does not resolve ($LINE)" ;; esac
fi
teardown

# G3: v1 answers for a DIFFERENT tx id -> safe-broadcast's gate 1 would refuse,
#     so the preview must not show a check mark (never looser than the real gate).
g1_setup
OUT="$(g1_run "$SCRIPT" V1_BODY="{\"id\":\"$(printf '%064d' 9)\",\"block_num\":123}")"
LINE="$(g1_line "$OUT")"
case "$LINE" in *"✓"*|*"block_num: 123"*) bad "gate1: foreign tx id must not resolve, got: $LINE" ;; *) ok "gate1: answer naming another tx -> MISS, no check" ;; esac
teardown

# G4: v1 answers executed:false -> real gate refuses -> no check mark.
g1_setup
OUT="$(g1_run "$SCRIPT" V1_BODY="{\"id\":\"$HIST_TX\",\"block_num\":123,\"executed\":false}")"
LINE="$(g1_line "$OUT")"
case "$LINE" in *"✓"*) bad "gate1: executed:false must not show a check, got: $LINE" ;; *) ok "gate1: executed:false -> no check" ;; esac
teardown

# G5: processed profile (default): v1 fails + v2 would answer -> safe-broadcast
#     does NOT try v2 there, so the preview must not either.
g1_setup
OUT="$(g1_run "$SCRIPT" V2_BODY="{\"trx_id\":\"$HIST_TX\",\"block_num\":456}")"
LINE="$(g1_line "$OUT")"
case "$LINE" in *"✓"*) bad "gate1: processed profile must not fall back to v2, got: $LINE" ;; *) ok "gate1: processed profile -> v1 only, no check from v2" ;; esac
! grep -q '/v2/history/' "$G1_LOG" \
	&& ok "gate1: processed profile made no v2 request" \
	|| bad "gate1: unexpected v2 request on a processed profile"
teardown

# G6: id-only profile: v1 fails, v2 answers -> resolved via v2 (same as gate 1).
g1_setup
OUT="$(g1_run "$G1_TREE_V2/scripts/preview-cycle-anchor-broadcast.sh" V2_BODY="{\"trx_id\":\"$HIST_TX\",\"block_num\":456}")"
LINE="$(g1_line "$OUT")"
case "$LINE" in *"block_num: 456"*"✓"*) ok "gate1: id-only profile resolves through the v2 GET" ;; *) bad "gate1: id-only v2 fallback expected 'block_num: 456 ✓', got: $LINE (out: $OUT)" ;; esac
teardown

# G7 (mutant): remove the v2 attempt in the id-only run -> must stop resolving.
g1_setup
sed -i.bak 's/if \[ "\$try_v2" = "1" \]; then/if [ "$try_v2" = "never" ]; then/' "$G1_TREE_V2/scripts/preview-cycle-anchor-broadcast.sh"
if cmp -s "$G1_TREE_V2/scripts/preview-cycle-anchor-broadcast.sh" "$REPO_ROOT/scripts/preview-cycle-anchor-broadcast.sh"; then
	bad "mutant(no v2): mutation not applied"
else
	OUT="$(g1_run "$G1_TREE_V2/scripts/preview-cycle-anchor-broadcast.sh" V2_BODY="{\"trx_id\":\"$HIST_TX\",\"block_num\":456}")"
	LINE="$(g1_line "$OUT")"
	case "$LINE" in *"block_num: 456"*) bad "mutant(no v2) NOT caught: still resolved ($LINE)" ;; *) ok "mutant(no v2) caught: id-only run no longer resolves ($LINE)" ;; esac
fi
teardown

# G9: XPR_TESTNET_RPC that is NOT one of the profile's bases -> gate 1 REFUSES,
#     so the preview must not look anything up (no request at all) and must not
#     show a check mark even though the stub would answer.
EVIL_BASE="https://not-a-profile-base.example.invalid"
g1_setup
OUT="$(g1_run "$SCRIPT" V1_BODY="$V1_OK" XPR_TESTNET_RPC="$EVIL_BASE")"
LINE="$(g1_line "$OUT")"
case "$LINE" in *"✓"*|*"block_num: 123"*) bad "refuse: foreign XPR_TESTNET_RPC must not resolve, got: $LINE" ;; *) ok "refuse: XPR_TESTNET_RPC outside the profile -> MISS, no check" ;; esac
[ ! -s "$G1_LOG" ] && ok "refuse: no history request was made" || bad "refuse: unexpected request(s): $(cat "$G1_LOG")"
printf '%s\n' "$OUT" | grep -q 'gate1 WILL REFUSE' && ok "refuse: the WILL REFUSE note is printed" || bad "refuse: WILL REFUSE note missing"
teardown

# G9b: mutant A (the refuse branch looks up the profile's bases anyway) must fail G9.
g1_setup
awk '$0=="\tG1_LOOKUP_OK=0" && !d {print "\tTESTNET_HISTORY_BASES=\"$(acp_history_bases testnet)\""; d=1; next} {print}' \
	"$REPO_ROOT/scripts/preview-cycle-anchor-broadcast.sh" > "$G1_TREE/scripts/preview-cycle-anchor-broadcast.sh"
if cmp -s "$G1_TREE/scripts/preview-cycle-anchor-broadcast.sh" "$REPO_ROOT/scripts/preview-cycle-anchor-broadcast.sh"; then
	bad "mutant A (refuse branch looks up anyway): mutation not applied"
else
	OUT="$(g1_run "$G1_TREE/scripts/preview-cycle-anchor-broadcast.sh" V1_BODY="$V1_OK" XPR_TESTNET_RPC="$EVIL_BASE")"
	LINE="$(g1_line "$OUT")"
	case "$LINE" in *"✓"*) ok "mutant A caught: a refused XPR_TESTNET_RPC would have shown a check ($LINE)" ;; *) bad "mutant A NOT caught: $LINE" ;; esac
fi
teardown

# G9c: XPR_TESTNET_RPC equal to the profile's base is allowed -> resolves, and
#      only that base is asked.
g1_setup
ALLOWED_BASE="$(jq -r '.profiles["xpr-testnet"].history_bases[0]' "$REPO_ROOT/config/a-chain-profiles.json")"
OUT="$(g1_run "$SCRIPT" V1_BODY="$V1_OK" XPR_TESTNET_RPC="$ALLOWED_BASE")"
LINE="$(g1_line "$OUT")"
case "$LINE" in *"block_num: 123"*"✓"*) ok "narrow: XPR_TESTNET_RPC = an allowed base still resolves" ;; *) bad "narrow: expected resolve, got: $LINE" ;; esac
teardown

# G10: processed profile (id strictness v1-id): a v2-shaped answer (trx_id only,
#      no .id) is NOT accepted by gate 1 -> the preview must not show a check.
g1_setup
OUT="$(g1_run "$SCRIPT" V1_BODY="{\"trx_id\":\"$HIST_TX\",\"block_num\":9}")"
LINE="$(g1_line "$OUT")"
case "$LINE" in *"✓"*|*"block_num: 9"*) bad "strict: trx_id-only answer must not resolve on a processed profile, got: $LINE" ;; *) ok "strict: processed profile rejects an answer without .id" ;; esac
teardown

# G10b: mutant B (strictness loosened to any-id) must fail G10.
g1_setup
sed -i.bak 's/^TESTNET_ID_MODE="v1-id"$/TESTNET_ID_MODE="any-id"/' "$G1_TREE/scripts/preview-cycle-anchor-broadcast.sh"
if cmp -s "$G1_TREE/scripts/preview-cycle-anchor-broadcast.sh" "$REPO_ROOT/scripts/preview-cycle-anchor-broadcast.sh"; then
	bad "mutant B (any-id on processed): mutation not applied"
else
	OUT="$(g1_run "$G1_TREE/scripts/preview-cycle-anchor-broadcast.sh" V1_BODY="{\"trx_id\":\"$HIST_TX\",\"block_num\":9}")"
	LINE="$(g1_line "$OUT")"
	case "$LINE" in *"✓"*) ok "mutant B caught: loosened strictness would show a check ($LINE)" ;; *) bad "mutant B NOT caught: $LINE" ;; esac
fi
teardown

# ---- [4/5] absence line (7b must not reach unlock/authorization when the
#      cycle's absence cannot be proven) — the child is the REAL contract:
#      scripts/check-cycle-anchor-absent.sh, replaced here by a fake in the
#      fixture repo (the preview resolves it from REPO) --------------------
ABS_LOG_FILE() { printf '%s' "$BASE/abs-args.log"; }

# t_absence_ok: child exit 0 + ABSENT line -> check mark in [4/5], exit 0,
# and the child got --chain=mainnet-a with a --memo-prefix.
g1_setup
OUT="$(g1_run "$SCRIPT")"; RC=$?
[ "$RC" -eq 0 ] && ok "t_absence_ok: exit 0" || bad "t_absence_ok: expected exit 0, got $RC (out: $OUT)"
printf '%s\n' "$OUT" | grep -E 'absence.*✓' >/dev/null \
	&& ok "t_absence_ok: [4/5] shows the absence line with a check mark" \
	|| bad "t_absence_ok: no 'absence … ✓' line (out: $OUT)"
printf '%s\n' "$OUT" | grep 'ABSENT prefix=fya1c4' >/dev/null \
	&& ok "t_absence_ok: the child's ABSENT line is shown" \
	|| bad "t_absence_ok: child's ABSENT line not shown"
grep -q -- '--chain=mainnet-a' "$(ABS_LOG_FILE)" \
	&& ok "t_absence_ok: child called with --chain=mainnet-a" \
	|| bad "t_absence_ok: child args: $(cat "$(ABS_LOG_FILE)" 2>/dev/null)"
teardown

# t_absence_<rc>: any non-zero child exit -> preview exit 12, nothing about
# unlock/authorization is offered ([5/5] never printed).
for ARC in 1 2 3 4 10; do
	g1_setup
	OUT="$(g1_run "$SCRIPT" ABS_RC="$ARC")"; RC=$?
	[ "$RC" -eq 12 ] && ok "t_absence_$ARC: child exit $ARC -> preview exit 12" || bad "t_absence_$ARC: expected exit 12, got $RC (out: $OUT)"
	printf '%s\n' "$OUT" | grep -i 'do not unlock' >/dev/null \
		&& ok "t_absence_$ARC: says do not unlock" || bad "t_absence_$ARC: 'do not unlock' missing"
	printf '%s\n' "$OUT" | grep -F "exit $ARC" >/dev/null \
		&& ok "t_absence_$ARC: the child's exit is printed" || bad "t_absence_$ARC: child exit not printed"
	printf '%s\n' "$OUT" | grep -F '[5/5]' >/dev/null \
		&& bad "t_absence_$ARC: [5/5] (the broadcast line) was printed" || ok "t_absence_$ARC: [5/5] not printed"
	printf '%s\n' "$OUT" | grep -E 'absence.*✓' >/dev/null \
		&& bad "t_absence_$ARC: a check mark was shown for a failed absence" || ok "t_absence_$ARC: no check mark"
	teardown
done

# t_absence_child_missing / _unrunnable: the child cannot run (127 / 126) ->
# also exit 12 (every non-zero stops; Review Focus 4).
g1_setup
rm -f "$FIXTURE_REPO/scripts/check-cycle-anchor-absent.sh"
OUT="$(g1_run "$SCRIPT")"; RC=$?
[ "$RC" -eq 12 ] && ok "t_absence_child_missing: no child -> exit 12" || bad "t_absence_child_missing: expected exit 12, got $RC (out: $OUT)"
printf '%s\n' "$OUT" | grep -F '[5/5]' >/dev/null && bad "t_absence_child_missing: [5/5] printed" || ok "t_absence_child_missing: [5/5] not printed"
teardown
g1_setup
# a directory where the child should be: bash cannot run it (126), also for root
rm -f "$FIXTURE_REPO/scripts/check-cycle-anchor-absent.sh"
mkdir "$FIXTURE_REPO/scripts/check-cycle-anchor-absent.sh"
OUT="$(g1_run "$SCRIPT")"; RC=$?
[ "$RC" -eq 12 ] && ok "t_absence_child_unrunnable: child that cannot run -> exit 12" || bad "t_absence_child_unrunnable: expected exit 12, got $RC (out: $OUT)"
teardown

# t_absence_prefix_from_drylog: the child receives the prefix the DRY-RUN LOG
# carries (not one rebuilt from --source, which says fya1c4 here).
g1_setup
OUT="$(g1_run "$SCRIPT" STUB_MEMO_PREFIX=fya9c77)"; RC=$?
grep -q -- '--memo-prefix=fya9c77' "$(ABS_LOG_FILE)" \
	&& ok "t_absence_prefix_from_drylog: child got --memo-prefix=fya9c77 (the log's value)" \
	|| bad "t_absence_prefix_from_drylog: child args: $(cat "$(ABS_LOG_FILE)" 2>/dev/null)"
teardown

# t_absence_prefix_unreadable: the log has no .memo_prefix -> the child is not
# called and the preview stops with exit 12 (safe side).
g1_setup
OUT="$(g1_run "$SCRIPT" STUB_MEMO_PREFIX=none)"; RC=$?
[ "$RC" -eq 12 ] && ok "t_absence_prefix_unreadable: no .memo_prefix -> exit 12" || bad "t_absence_prefix_unreadable: expected exit 12, got $RC (out: $OUT)"
[ ! -s "$(ABS_LOG_FILE)" ] && ok "t_absence_prefix_unreadable: child not called" || bad "t_absence_prefix_unreadable: child was called: $(cat "$(ABS_LOG_FILE)")"
teardown

# t_stage2_noninteractive_line: [5/5] prints the token write and the 7c start
# as ONE logical line (backslash continuations joined) joined by ' && ', with
# --non-interactive and the 60 s validity; the typing-the-word instructions
# are gone. token path and $DRYLOG value are unchanged (C's territory).
g1_setup
OUT="$(g1_run "$SCRIPT")"; RC=$?
STAGE2="$(printf '%s\n' "$OUT" | sed -n '/\[5\/5\]/,$p')"
JOINED="$(printf '%s\n' "$STAGE2" | sed -e ':a' -e '/\\$/{N;s/\\\n//;ba' -e '}')"
printf '%s\n' "$JOINED" | grep -E 'fyd-broadcast-token.* && .*sign-anchor-event\.sh.*--non-interactive' >/dev/null \
	&& ok "t_stage2_noninteractive_line: token write && 7c with --non-interactive on one logical line" \
	|| bad "t_stage2_noninteractive_line: no single line with token && sign-anchor-event --non-interactive (stage2: $STAGE2)"
printf '%s\n' "$STAGE2" | grep -E 'valid 60 s' >/dev/null \
	&& ok "t_stage2_noninteractive_line: the note says valid 60 s" \
	|| bad "t_stage2_noninteractive_line: 'valid 60 s' missing"
printf '%s\n' "$STAGE2" | grep -F 'typing verbatim' >/dev/null \
	&& bad "t_stage2_noninteractive_line: 'typing verbatim' still printed" \
	|| ok "t_stage2_noninteractive_line: 'typing verbatim' gone"
printf '%s\n' "$STAGE2" | grep -F 'BROADCAST mainnet-a' >/dev/null \
	&& bad "t_stage2_noninteractive_line: the confirmation word is still printed" \
	|| ok "t_stage2_noninteractive_line: no confirmation-word line"
printf '%s\n' "$JOINED" | grep -F -- "--dry-run-log=$BASE/dryrun.json" >/dev/null \
	&& ok "t_stage2_noninteractive_line: \$DRYLOG value printed verbatim" \
	|| bad "t_stage2_noninteractive_line: --dry-run-log value changed"
# the token is written where the reader (bin/safe-broadcast gate 2, the tier-1 guard) looks: <login home>/<work dir>/<name>
# shellcheck source=scripts/lib/require-keystore-home.sh
. "$REPO_ROOT/scripts/lib/require-keystore-home.sh"
TOKEN_EXPECT_BASE="$(fyd_login_home)"
TOKEN_EXPECT="${TOKEN_EXPECT_BASE}/${FYD_TRANSITION_WORK_DIR_REL}/${FYD_BROADCAST_TOKEN_REL##*/}"
printf '%s\n' "$JOINED" | grep -F -- "> ${TOKEN_EXPECT} && " >/dev/null \
	&& ok "t_stage2_noninteractive_line: the token is written to the work dir's absolute path" \
	|| bad "t_stage2_noninteractive_line: token path is not ${TOKEN_EXPECT} (stage2: $STAGE2)"
teardown

# t_preview_drylog_default: with no DRYLOG the dry-run log goes into the 700 transition work dir under the
# LOGIN home (here made up: an `id` PATH stub answers "+", so `~+` = the current dir = the fixture repo,
# where the script has already done `cd`), HOME is a different dir; the [5/5] token line names an absolute path;
# a work dir that is not 700 stops 7b (exit 4) before anything is written or printed.
D6_IDABS_DIR=""; D6_IDEMPTY_DIR=""
d6_setup() {
	g1_setup
	D6_IDABS_DIR="$BASE/id-abs"; D6_IDEMPTY_DIR="$BASE/id-empty"
	mkdir -p "$D6_IDABS_DIR" "$D6_IDEMPTY_DIR"
	printf '#!/bin/sh\ncase "${1:-}" in -un) echo "+" ;; *) exec %s "$@" ;; esac\n' "$(command -v id)" > "$D6_IDABS_DIR/id"
	# a user that does not exist: the tilde lookup yields a relative, unresolvable "~name" (an empty answer would
	# fall back to $HOME, which the §3.5 guard refuses first, with exit 8)
	printf '#!/bin/sh\ncase "${1:-}" in -un) echo zzw6bnouser9 ;; *) exec %s "$@" ;; esac\n' "$(command -v id)" > "$D6_IDEMPTY_DIR/id"
	chmod 755 "$D6_IDABS_DIR/id" "$D6_IDEMPTY_DIR/id"
	D6_WORK="$FIXTURE_REPO/${FYD_TRANSITION_WORK_DIR_REL}"
	D6_LOG="$D6_WORK/${FYD_MAINNET_DRYRUN_LOG_REL##*/}"
	mkdir -p "$FIXTURE_REPO/${FYD_PROJECT_CONFIG_REL}"
}
d6_mode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1" 2>/dev/null; }
# d6_run <id stub dir> — no DRYLOG in the environment; HOME is a keystore-like dir
d6_run() {
	env -u DRYLOG PATH="$1:$G1_STUBDIR:$PATH" HIST_LOG="$G1_LOG" CURL_URL_LOG="$CURL_LOG" \
		HOME="$TEST_HOME" REPO="$FIXTURE_REPO" FY_CONFIG_DIR="$BASE/cfg" ABS_ARGS_LOG="$BASE/abs-args.log" \
		ANCHOR_SITE_BASE="$SITE_BASE" HIST_BODY_FILE="$BASE/hist.jsonl" RCPT_BODY_FILE="$BASE/rcpt.json" \
		RCPT_URL="${SITE_BASE}/$(receipt_rel "$FAKE_TX")" \
		FYD_CURL="$CURL_STUB" bash "$SCRIPT" --source=public/api/anchor-source.json \
		--testnet-tx-id="$HIST_TX" --skip-published-check 2>&1
}
d6_setup
OUT="$(d6_run "$D6_IDABS_DIR")"; RC=$?
[ "$RC" -eq 0 ] && ok "t_preview_drylog_default: runs through to exit 0 with no DRYLOG set" || bad "t_preview_drylog_default: expected exit 0, got $RC (out: $OUT)"
[ "$(d6_mode "$D6_WORK")" = 700 ] && ok "t_preview_drylog_default: the work dir was made, mode 700" || bad "t_preview_drylog_default: work dir mode is $(d6_mode "$D6_WORK")"
[ "$(d6_mode "$D6_LOG")" = 600 ] && jq -e '.tx' "$D6_LOG" >/dev/null 2>&1 \
	&& ok "t_preview_drylog_default: the dry-run log is in the work dir, mode 600, with .tx" \
	|| bad "t_preview_drylog_default: dry-run log missing or wrong mode ($(d6_mode "$D6_LOG"))"
STAGE2="$(printf '%s\n' "$OUT" | sed -n '/\[5\/5\]/,$p')"
JOINED="$(printf '%s\n' "$STAGE2" | sed -e ':a' -e '/\\$/{N;s/\\\n//;ba' -e '}')"
printf '%s\n' "$JOINED" | grep -F -- "> ${D6_WORK}/${FYD_BROADCAST_TOKEN_REL##*/} && " >/dev/null \
	&& ok "t_preview_drylog_default: [5/5] token line writes the absolute work-dir path" \
	|| bad "t_preview_drylog_default: token line is not the absolute work-dir path (stage2: $STAGE2)"
printf '%s\n' "$JOINED" | grep -F -- "--dry-run-log=${D6_LOG} " >/dev/null \
	&& ok "t_preview_drylog_default: [5/5] --dry-run-log= is the absolute work-dir path" \
	|| bad "t_preview_drylog_default: --dry-run-log= is not ${D6_LOG}"
printf '%s\n' "$OUT" | grep -E '/tmp/(fyd|fya)-' >/dev/null \
	&& bad "t_preview_drylog_default: the output still names a /tmp/fyd-… or /tmp/fya-… path" \
	|| ok "t_preview_drylog_default: no /tmp/fyd-… or /tmp/fya-… path in the output"
teardown

d6_setup
mkdir -p "$D6_WORK"; chmod 755 "$D6_WORK"
OUT="$(d6_run "$D6_IDABS_DIR")"; RC=$?
[ "$RC" -eq 4 ] && ok "t_preview_drylog_default: work dir 755 -> 7b stops with exit 4" || bad "t_preview_drylog_default: work dir 755: expected exit 4, got $RC (out: $OUT)"
{ [ ! -e "$D6_LOG" ] && ! printf '%s\n' "$OUT" | grep -qF '[5/5]'; } \
	&& ok "t_preview_drylog_default: work dir 755 -> no dry-run log, no [5/5]" \
	|| bad "t_preview_drylog_default: work dir 755 -> a log was written or [5/5] printed"
teardown

d6_setup
OUT="$(d6_run "$D6_IDEMPTY_DIR")"; RC=$?
{ [ "$RC" -eq 4 ] && ! printf '%s\n' "$OUT" | grep -qF '[5/5]' && [ ! -e "$D6_WORK" ]; } \
	&& ok "t_preview_drylog_default: login home unresolvable -> exit 4, no [5/5], nothing made" \
	|| bad "t_preview_drylog_default: unresolvable home: rc=$RC (out: $OUT)"
teardown

# ---- L5 (2026-12-09): the recipients / auth expectation comes from the PUBLIC
#      anchor record (history last line + its receipt), never from the config,
#      and is checked against the config and every dry-run action. All runs
#      below carry --skip-published-check (g1_run): it must not skip this. ----
PR_EXPECT_LINE="(expect, from the public anchor record of tx ${FAKE_TX:0:12}…: ${FAKE_ACTOR}@anchor → ${FAKE_SINK}, 0.0001 XPR ×4)"
PR_OK_LINE="the dry-run's authorization and sink match the public anchor record and the config"

# pr_ok: everything agrees -> exit 0, the expectation shows the values READ
# from the record, the check mark is printed, both fetches were cache-busted
# and the receipt fetched is the one the last line names.
g1_setup
OUT="$(g1_run "$SCRIPT")"; RC=$?
[ "$RC" -eq 0 ] && ok "pr_ok: everything agrees -> exit 0" || bad "pr_ok: expected exit 0, got $RC (out: $OUT)"
printf '%s\n' "$OUT" | grep -qF -- "$PR_EXPECT_LINE" \
	&& ok "pr_ok: the expectation line shows the actor, permission, sink and tx read from the record" \
	|| bad "pr_ok: expectation line missing or wrong (out: $OUT)"
printf '%s\n' "$OUT" | grep -qF -- "✓ $PR_OK_LINE" && ok "pr_ok: the check mark line is printed" || bad "pr_ok: check mark line missing"
printf '%s\n' "$OUT" | grep -qF -- "${FAKE_ACTOR}@anchor → ${FAKE_SINK}  0.0001 XPR" \
	&& ok "pr_ok: the dry-run's actual line is still shown" || bad "pr_ok: the dry-run's actual line is missing"
grep -qE '^https://example\.test/api/anchor-history\.jsonl\?cb=.+' "$CURL_LOG" \
	&& ok "pr_ok: the history fetch is cache-busted" || bad "pr_ok: no cache-busted history fetch (log: $(cat "$CURL_LOG"))"
grep -qF -- "${SITE_BASE}/$(receipt_rel "$FAKE_TX")?cb=" "$CURL_LOG" \
	&& ok "pr_ok: the receipt named by the LAST line is fetched, cache-busted" || bad "pr_ok: receipt fetch wrong (log: $(cat "$CURL_LOG"))"
teardown

# pr_expect <rc> <name> [VAR=val ...] — fixtures already written; asserts the
# exit, that 7b stops before the absence child and [5/5], says "do not unlock",
# and prints no check mark.
pr_expect() {
	local want="$1" name="$2"; shift 2
	OUT="$(g1_run "$SCRIPT" "$@")"; RC=$?
	[ "$RC" -eq "$want" ] && ok "$name: exit $want" || bad "$name: expected exit $want, got $RC (out: $OUT)"
	printf '%s\n' "$OUT" | grep -qF '[5/5]' && bad "$name: [5/5] was printed" || ok "$name: [5/5] not printed"
	[ ! -s "$BASE/abs-args.log" ] && ok "$name: stopped before the absence check" || bad "$name: the absence child was called"
	printf '%s\n' "$OUT" | grep -qi 'do not unlock' && ok "$name: says do not unlock" || bad "$name: 'do not unlock' missing"
	printf '%s\n' "$OUT" | grep -qF -- "$PR_OK_LINE" && bad "$name: the check mark line was printed" || ok "$name: no check mark line"
}

# -- cannot read the public record -> 13 --
g1_setup; pr_expect 13 pr_hist_404 HIST_CODE=404; teardown
g1_setup; pr_expect 13 pr_hist_000 HIST_FAIL=1; teardown
g1_setup; pr_expect 13 pr_no_curl FYD_CURL="$BASE/no-such-curl"; teardown
g1_setup; : > "$BASE/hist.jsonl"; pr_expect 13 pr_hist_empty; teardown
g1_setup; printf '  \n\t\n\n' > "$BASE/hist.jsonl"; pr_expect 13 pr_hist_blank_only; teardown
g1_setup; { head -1 "$BASE/hist.jsonl"; printf 'not json\n'; } > "$BASE/hist.jsonl.new"; mv "$BASE/hist.jsonl.new" "$BASE/hist.jsonl"
pr_expect 13 pr_last_line_not_json; teardown
g1_setup; L="$(sed -n 2p "$BASE/hist.jsonl")"; printf '%s %s\n' "$L" "$L" > "$BASE/hist.jsonl"; pr_expect 13 pr_last_line_two_objects; teardown
g1_setup; write_history 'del(.signing_actor)'; pr_expect 13 pr_actor_absent; teardown
g1_setup; write_history '.signing_actor = null'; pr_expect 13 pr_actor_null; teardown
g1_setup; write_history '.signing_actor = "Fakeanchor12"'; pr_expect 13 pr_actor_uppercase; teardown
# a trailing newline passes jq's ^..$ but not \A..\z. The receipt carries the
# form the line takes after @tsv (a literal backslash-n), so without the \z
# rule the record reads fine and the run ends 14, not 13.
g1_setup; write_history '.signing_actor = "fakeanchor12\n"'; write_receipt '.signing_actor = "fakeanchor12\\n"'
pr_expect 13 pr_actor_trailing_newline; teardown
g1_setup; write_history '.signing_permission = null'; pr_expect 13 pr_permission_null; teardown
g1_setup; write_history '.tx_id = "not-a-tx"'; pr_expect 13 pr_tx_id_malformed; teardown
g1_setup; write_history 'del(.archived_receipt_path)'; pr_expect 13 pr_receipt_path_absent; teardown
# a path that escapes, served by the stub: only the path rule stops it
DOTDOT_REL="api/archive/../anchor-receipt-${FAKE_TX}.json"
g1_setup; write_history ".archived_receipt_path = \"$DOTDOT_REL\""
pr_expect 13 pr_receipt_path_dotdot RCPT_URL="${SITE_BASE}/${DOTDOT_REL}"; teardown
# the path names ANOTHER tx and the stub serves a receipt that would agree:
# only the "path hex == tx_id" rule stops it
g1_setup; write_history ".archived_receipt_path = \"$(receipt_rel "$OLDER_TX")\""
pr_expect 13 pr_receipt_path_other_tx RCPT_URL="${SITE_BASE}/$(receipt_rel "$OLDER_TX")"; teardown
g1_setup; pr_expect 13 pr_receipt_404 RCPT_CODE=404; teardown
g1_setup; printf 'not json' > "$BASE/rcpt.json"; pr_expect 13 pr_receipt_not_json; teardown
g1_setup; write_receipt 'del(.anchor.sink)'; pr_expect 13 pr_receipt_sink_absent; teardown
g1_setup; write_receipt '.anchor.sink = "Fake Sink"'; pr_expect 13 pr_receipt_sink_malformed; teardown
g1_setup; write_receipt ".anchor.tx_id = \"$OLDER_TX\""; pr_expect 13 pr_receipt_tx_id_differs; teardown
g1_setup; write_receipt '.signing_actor = "olderacct1"'; pr_expect 13 pr_receipt_actor_differs; teardown

# -- MISMATCH -> 14 (the fake child composes the dry-run from the config, as
#    the real one does, so the dry-run agrees with the config here) --
g1_setup; printf 'otheracct1\n' > "$BASE/cfg/xpr-account"; pr_expect 14 pr_config_actor_differs
printf '%s\n' "$OUT" | grep -qF 'MISMATCH config xpr-account' && ok "pr_config_actor_differs: names the config xpr-account" || bad "pr_config_actor_differs: no MISMATCH line for xpr-account"
teardown
g1_setup; printf 'othersink1\n' > "$BASE/cfg/anchor-sink"; pr_expect 14 pr_config_sink_differs
printf '%s\n' "$OUT" | grep -qF 'MISMATCH config anchor-sink' && ok "pr_config_sink_differs: names the config anchor-sink" || bad "pr_config_sink_differs: no MISMATCH line for anchor-sink"
teardown
g1_setup; pr_expect 14 pr_dryrun_one_action_other_sink STUB_ODD_TO=othersink1
printf '%s\n' "$OUT" | grep -qF 'MISMATCH action 3 sink' && ok "pr_dryrun_one_action_other_sink: names action 3" || bad "pr_dryrun_one_action_other_sink: no MISMATCH line for action 3"
teardown
g1_setup; pr_expect 14 pr_dryrun_one_action_other_permission STUB_ODD_PERMISSION=active; teardown
g1_setup; pr_expect 14 pr_dryrun_no_action STUB_NO_ACTIONS=1; teardown
g1_setup; pr_expect 14 pr_dryrun_action_without_to STUB_NO_TO=1
printf '%s\n' "$OUT" | grep -qF 'MISMATCH action 1 sink' && ok "pr_dryrun_action_without_to: names action 1" || bad "pr_dryrun_action_without_to: no MISMATCH line for action 1"
teardown
g1_setup; pr_expect 14 pr_dryrun_action_without_authorization STUB_NO_AUTH=1
printf '%s\n' "$OUT" | grep -qF 'MISMATCH action 1 actor' && ok "pr_dryrun_action_without_authorization: names action 1" || bad "pr_dryrun_action_without_authorization: no MISMATCH line for action 1"
teardown

# G8: the lookup helpers in the preview are identical to bin/safe-broadcast's
#     (one question, two askers: compare the definitions mechanically).
extract_fn() { awk -v n="$2" '$0 ~ "^"n"\\(\\) \\{" {p=1} p {print} p && /^}/ {exit}' "$1"; }
for FN in sb_is_one_json_object sb_history_names_tx sb_history_lookup; do
	A="$(extract_fn "$REPO_ROOT/bin/safe-broadcast" "$FN")"
	B="$(extract_fn "$SCRIPT" "$FN")"
	if [ -n "$A" ] && [ "$A" = "$B" ]; then ok "drift guard: $FN identical in preview and bin/safe-broadcast"
	else bad "drift guard: $FN missing or differs between preview and bin/safe-broadcast"; fi
done

# ---- summary ----------------------------------------------------------------
t_summary preview-cycle-anchor-broadcast || true
if [ "$FAIL" -eq 0 ]; then
	echo "RESULT: PASS"
	exit 0
fi
echo "RESULT: FAIL"
exit 1
