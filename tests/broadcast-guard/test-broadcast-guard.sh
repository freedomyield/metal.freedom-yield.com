#!/usr/bin/env bash
# test-broadcast-guard.sh — regression suite for scripts/broadcast-guard.sh
# (tier-1 PreToolUse hook enforcing docs/CONSTITUTION.md PRIME DIRECTIVE).
#
# CHAIN: none — this test does not broadcast; it drives the guard with
#        synthetic Claude Code PreToolUse hook JSON inputs and asserts
#        exit codes.
#
# Usage:
#   bash tests/broadcast-guard/test-broadcast-guard.sh
#
# Exit codes:
#   0  all cases PASS
#   1  any case FAILED (with per-case detail on stderr)

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
GUARD="${REPO_ROOT}/scripts/broadcast-guard.sh"

if [ ! -x "$GUARD" ]; then
	echo "FATAL: guard not executable at $GUARD" >&2
	exit 1
fi

# Isolate the test from any real operator token so tests are deterministic.
TEST_TOKEN="$(mktemp "${TMPDIR:-/tmp}/fyd-guard-test.XXXXXX")"
export FYD_BROADCAST_TOKEN_FILE="$TEST_TOKEN"
# Point audit log at a scratch file so tests don't touch the real one.
TEST_AUDIT_LOG="$(mktemp "${TMPDIR:-/tmp}/fyd-guard-audit.XXXXXX")"
export FYD_BROADCAST_AUDIT_LOG="$TEST_AUDIT_LOG"

cleanup() { rm -f "$TEST_TOKEN" "$TEST_AUDIT_LOG"; }
trap cleanup EXIT

PASS=0
FAIL=0

run_case() {
	local name="$1"
	local expected_rc="$2"
	local input="$3"
	local rc
	echo "$input" | bash "$GUARD" >/dev/null 2>&1
	rc=$?
	if [ "$rc" -eq "$expected_rc" ]; then
		printf 'PASS  %-60s (rc=%d)\n' "$name" "$rc"
		PASS=$((PASS + 1))
	else
		printf 'FAIL  %-60s (rc=%d, expected %d)\n' "$name" "$rc" "$expected_rc" >&2
		FAIL=$((FAIL + 1))
	fi
}

# Ensure clean state: no token file present.
rm -f "$TEST_TOKEN"

# ---- allow cases (no broadcast shape) ----
run_case "allow: benign ls" 0 \
	'{"tool_name":"Bash","tool_input":{"command":"ls -la"}}'
run_case "allow: git status" 0 \
	'{"tool_name":"Bash","tool_input":{"command":"git status --short"}}'
run_case "allow: benign curl (no push_transaction/issueTx path)" 0 \
	'{"tool_name":"Bash","tool_input":{"command":"curl -sS https://example.com/api/version"}}'
run_case "allow: non-Bash tool (Read)" 0 \
	'{"tool_name":"Read","tool_input":{"file_path":"/tmp/x"}}'
run_case "allow: non-Bash tool (Write)" 0 \
	'{"tool_name":"Write","tool_input":{"file_path":"/tmp/x","content":"y"}}'
run_case "allow: empty Bash command" 0 \
	'{"tool_name":"Bash","tool_input":{"command":""}}'
run_case "allow: word 'proton' in unrelated context (grep, echo)" 0 \
	'{"tool_name":"Bash","tool_input":{"command":"grep proton scripts/*.sh"}}'
run_case "allow: word 'cleos' in unrelated context (which)" 0 \
	'{"tool_name":"Bash","tool_input":{"command":"which cleos"}}'

# ---- block cases (broadcast shape, no token) ----
run_case "block: proton action" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"proton action eosio.token transfer arg"}}'
run_case "block: proton transaction" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"proton transaction {}"}}'
run_case "block: proton transaction:push" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"proton transaction:push arg"}}'
run_case "block: cleos push transaction" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"cleos push transaction tx.json"}}'
run_case "block: cleos push_transaction (underscore form)" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"cleos --url=http://x push_transaction tx.json"}}'
run_case "block: cleos push action" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"cleos push action eosio.token transfer arg"}}'
run_case "block: curl push_transaction endpoint" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"curl -sS -X POST http://api/v1/chain/push_transaction -d @tx.json"}}'
run_case "block: curl issueTx endpoint" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"curl -X POST http://node/ext/bc/P/issueTx -d @tx.json"}}'
run_case "block: curl eth_sendRawTransaction" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"curl http://node -d {\"method\":\"eth_sendRawTransaction\"}"}}'
run_case "block: curl /ext/bc/X issueTx" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"curl http://node/ext/bc/X/issueTx"}}'
run_case "block: curl /ext/bc/C issueTx" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"curl http://node/ext/bc/C/issueTx"}}'
run_case "block: wget push_transaction" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"wget --post-data=@tx.json http://api/v1/chain/push_transaction"}}'
run_case "block: metalgo IssueTx" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"metalgo IssueTx arg"}}'

# ---- R12: Antelope send_transaction + AvalancheGo bare /ext/P /ext/X aliases ----
run_case "block: curl Antelope send_transaction endpoint" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"curl -sS -X POST http://api/v1/chain/send_transaction -d @tx.json"}}'
run_case "block: curl Antelope send_transaction2 endpoint" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"curl -X POST http://api/v1/chain/send_transaction2 -d @tx.json"}}'
run_case "block: wget Antelope send_transaction endpoint" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"wget --post-data=@tx.json http://api/v1/chain/send_transaction"}}'
run_case "block: curl AvalancheGo bare alias /ext/P (no bc/ segment)" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"curl -X POST http://node/ext/P -d @tx.json"}}'
run_case "block: curl AvalancheGo bare alias /ext/X (no bc/ segment)" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"curl -X POST http://node/ext/X -d @tx.json"}}'
run_case "block: curl AvalancheGo bare alias /ext/P/ with trailing path" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"curl -X POST http://node/ext/P/ -d @tx.json"}}'
run_case "allow: curl to unrelated /ext/Platform path (not the bare /ext/P alias)" 0 \
	'{"tool_name":"Bash","tool_input":{"command":"curl -sS http://node/ext/Platform/status"}}'
run_case "allow: word 'send_transaction' in unrelated grep context" 0 \
	'{"tool_name":"Bash","tool_input":{"command":"grep send_transaction scripts/*.sh"}}'

# ---- C2-1: raw direct broadcast is BLOCKED even with a fresh token ----
# A broadcast shape reaching tier-1 is always a RAW direct call: the sanctioned
# wrapper bin/safe-broadcast is invoked as `bin/safe-broadcast ...` (matches no
# pattern) and its internal proton call is a subprocess the hook never sees.
# Raw calls bypass gates 1/3/4, so a fresh operator token must NOT override.
touch "$TEST_TOKEN"
run_case "block: proton transaction:push WITH fresh token, no safe-broadcast marker" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"proton transaction:push arg"}}'
run_case "block: curl issueTx WITH fresh token, no safe-broadcast marker" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"curl http://node/ext/bc/P/issueTx"}}'

# ---- sanctioned wrapper path: safe-broadcast marker + fresh BOUND token → allow ----
# bin/safe-broadcast exports FYD_SAFE_BROADCAST=1 before it calls proton; that
# marker is the only way a broadcast shape is allowed through tier-1. Per
# R16 the token must also be chain-bound (JSON with a non-empty "chain"),
# not merely a fresh empty file — see the block case right after this one.
export FYD_SAFE_BROADCAST=1
printf '{"chain":"mainnet-a"}' > "$TEST_TOKEN"
run_case "allow: proton transaction:push WITH safe-broadcast marker + fresh BOUND token (R16)" 0 \
	'{"tool_name":"Bash","tool_input":{"command":"proton transaction:push arg"}}'

# R16: a fresh token that is NOT chain-bound (legacy bare `touch`, no JSON
# content) must now be refused at this defense-in-depth layer too — fresh
# alone is no longer sufficient once FYD_SAFE_BROADCAST=1 is set. Note:
# `touch` on an ALREADY-EXISTING file only updates mtime, it does not empty
# the content — truncate explicitly so this is genuinely a bare/legacy token
# and not leftover bound JSON from the case above.
: > "$TEST_TOKEN"
touch "$TEST_TOKEN"
run_case "block: safe-broadcast marker + fresh but UNBOUND legacy token → block (R16)" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"proton transaction:push arg"}}'
unset FYD_SAFE_BROADCAST

# marker present but token missing/stale must STILL block: token freshness is
# tier-2 gate 2 and is re-checked as defense in depth on the sanctioned path.
export FYD_SAFE_BROADCAST=1
rm -f "$TEST_TOKEN"
run_case "block: safe-broadcast marker but NO token → block" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"proton transaction:push arg"}}'
touch "$TEST_TOKEN"
unset FYD_SAFE_BROADCAST

# Audit log side-effect: only the single sanctioned allow above logged a line.
AUDIT_LINES="$(wc -l < "$TEST_AUDIT_LOG" | tr -d ' ')"
if [ "$AUDIT_LINES" -eq 1 ]; then
	printf 'PASS  %-60s (lines=%d)\n' "audit log: 1 line appended on sanctioned allow" "$AUDIT_LINES"
	PASS=$((PASS + 1))
else
	printf 'FAIL  %-60s (lines=%d, expected 1)\n' "audit log: 1 line appended on sanctioned allow" "$AUDIT_LINES" >&2
	FAIL=$((FAIL + 1))
fi

# ---- expired token: block even with token file present ----
# Backdate the token by 400 seconds (> 300 TTL).
# Portable touch -d / -t handling: use -t YYYYMMDDhhmm on both GNU + BSD.
if OLD_TS_UTC="$(date -u -d '@0' +%Y%m%d%H%M 2>/dev/null)"; then
	# GNU date
	OLD_TS="$(date -u -d '-400 seconds' +%Y%m%d%H%M)"
else
	# BSD date (macOS)
	OLD_TS="$(date -u -v-400S +%Y%m%d%H%M)"
fi
touch -t "$OLD_TS" "$TEST_TOKEN"
# Set the marker so this exercises the expiry check on the sanctioned path
# (without the marker the raw-broadcast block would fire first).
export FYD_SAFE_BROADCAST=1
run_case "block: safe-broadcast marker + expired token → block" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"proton transaction:push arg"}}'
unset FYD_SAFE_BROADCAST

# ---- the definition file is missing: refusals are exactly as before ----
# A copy of the guard with no scripts/lib/operator-paths.sh next to it. The
# guard reads that file only for the audit log's fallback name; a missing file
# must not end the hook early (any exit but 2 lets the tool call through).
# GUARD_UNDER_TEST_NODEF=<path> runs these cases against another copy (mutants).
. "$REPO_ROOT/tests/lib/tmpdir-guard.sh"
NODEF_TREE="$(tg_make_tmpdir fyd-guard-nodef)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
mkdir -p "$NODEF_TREE/scripts" "$NODEF_TREE/home"
cp "$GUARD" "$NODEF_TREE/scripts/broadcast-guard.sh"
GUARD_REAL="$GUARD"
GUARD="${GUARD_UNDER_TEST_NODEF:-$NODEF_TREE/scripts/broadcast-guard.sh}"
rm -f "$TEST_TOKEN"
run_case "no definition file: block: proton action" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"proton action eosio.token transfer arg"}}'
touch "$TEST_TOKEN"
run_case "no definition file: block: transaction:push WITH fresh token, no marker" 2 \
	'{"tool_name":"Bash","tool_input":{"command":"proton transaction:push arg"}}'
# Sanctioned path with an unwritable primary log: allowed as today (the log
# write only warns), and the unread fallback name leaves HOME itself as the
# target, so no new file appears in HOME.
export FYD_SAFE_BROADCAST=1
printf '{"chain":"mainnet-a"}' > "$TEST_TOKEN"
SAVED_AUDIT_LOG="$FYD_BROADCAST_AUDIT_LOG"; SAVED_HOME="$HOME"
export FYD_BROADCAST_AUDIT_LOG="$NODEF_TREE/no-such-dir/audit.log" HOME="$NODEF_TREE/home"
run_case "no definition file: allow: marker + BOUND token, log unwritable" 0 \
	'{"tool_name":"Bash","tool_input":{"command":"proton transaction:push arg"}}'
export FYD_BROADCAST_AUDIT_LOG="$SAVED_AUDIT_LOG" HOME="$SAVED_HOME"
unset FYD_SAFE_BROADCAST
if [ -z "$(ls -A "$NODEF_TREE/home")" ]; then
	printf 'PASS  %-60s\n' "no definition file: no new file in HOME"
	PASS=$((PASS + 1))
else
	printf 'FAIL  %-60s (found: %s)\n' "no definition file: no new file in HOME" "$(ls -A "$NODEF_TREE/home" | tr '\n' ' ')" >&2
	FAIL=$((FAIL + 1))
fi
GUARD="$GUARD_REAL"
tg_remove_tmpdir "$NODEF_TREE"

# ---- W6r: with no FYD_BROADCAST_TOKEN_FILE the token is read from the 700 transition work dir ----
# The hook does not receive the env of the command it guards, so its default place must be one
# fixed name. Here the login home is made up: an `id` PATH stub answers "+" for `id -un`, so the
# guard's `~+` (bash) is its current dir (the fake login home). HOME is a different dir (a
# keystore-dir-like HOME must not move the token). FYD_SAFE_BROADCAST=1 puts the run on the
# sanctioned path, where the token is checked.
# shellcheck source=scripts/lib/operator-paths.sh
. "${REPO_ROOT}/scripts/lib/operator-paths.sh"
W6R_ROOT="$(tg_make_tmpdir fyd-guard-w6r)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
W6R_LOGIN="${W6R_ROOT}/login"
W6R_KEYHOME="${W6R_ROOT}/keyhome"
W6R_TOKEN="${W6R_LOGIN}/${FYD_BROADCAST_TOKEN_REL}"
W6R_AUDIT="${W6R_ROOT}/audit.log"
W6R_ERR="${W6R_ROOT}/stderr"
W6R_IDABS="${W6R_ROOT}/id-abs"
W6R_IDEMPTY="${W6R_ROOT}/id-empty"
mkdir -p "$W6R_IDABS" "$W6R_IDEMPTY" "$W6R_KEYHOME"
printf '#!/bin/sh\ncase "${1:-}" in -un) echo "+" ;; *) exec %s "$@" ;; esac\n' "$(command -v id)" > "${W6R_IDABS}/id"
printf '#!/bin/sh\ncase "${1:-}" in -un) exit 0 ;; *) exec %s "$@" ;; esac\n' "$(command -v id)" > "${W6R_IDEMPTY}/id"
chmod 755 "${W6R_IDABS}/id" "${W6R_IDEMPTY}/id"
W6R_INPUT='{"tool_name":"Bash","tool_input":{"command":"proton transaction:push arg"}}'
w6r_reset() { rm -rf "$W6R_LOGIN"; mkdir -p "${W6R_LOGIN}/${FYD_PROJECT_CONFIG_REL}"; : > "$W6R_AUDIT"; }
w6r_make_token() { # <path> <content> — a token file of the given content, fresh
	mkdir -p "$(dirname "$1")" && printf '%s' "$2" > "$1"
}
# w6r_guard <id stub dir> — runs the guard on the sanctioned path from the fake login home; sets W6R_RC
w6r_guard() {
	( cd "$W6R_LOGIN" && printf '%s' "$W6R_INPUT" | env -u FYD_BROADCAST_TOKEN_FILE FYD_SAFE_BROADCAST=1 \
		PATH="$1:$PATH" HOME="$W6R_KEYHOME" FYD_BROADCAST_AUDIT_LOG="$W6R_AUDIT" \
		bash "$GUARD" >/dev/null 2>"$W6R_ERR" )
	W6R_RC=$?
}
w6r_check() { # <name> <want rc> <stderr word or ""> — compares W6R_RC and stderr
	local name="$1" want="$2" word="$3" why=""
	[ "$W6R_RC" = "$want" ] || why="rc=$W6R_RC want $want ($(tr '\n' '|' < "$W6R_ERR" | cut -c1-160))"
	if [ -z "$why" ] && [ -n "$word" ] && ! grep -qF -- "$word" "$W6R_ERR"; then why="stderr lacks: $word"; fi
	if [ -z "$why" ]; then
		printf 'PASS  %-60s (rc=%d)\n' "$name" "$W6R_RC"
		PASS=$((PASS + 1))
	else
		printf 'FAIL  %-60s (%s)\n' "$name" "$why" >&2
		FAIL=$((FAIL + 1))
	fi
}

# t_guard_reads_work_dir_token: the token of the work dir decides, by today's rules.
w6r_reset
w6r_make_token "$W6R_TOKEN" '{"chain":"mainnet-a"}'
w6r_guard "$W6R_IDABS"
w6r_check "t_guard_reads_work_dir_token: fresh BOUND token in the work dir -> allow" 0 ""
if [ "$(wc -l < "$W6R_AUDIT" | tr -d ' ')" = "1" ]; then
	printf 'PASS  %-60s\n' "t_guard_reads_work_dir_token: the allow wrote its audit line"
	PASS=$((PASS + 1))
else
	printf 'FAIL  %-60s\n' "t_guard_reads_work_dir_token: the allow wrote its audit line" >&2
	FAIL=$((FAIL + 1))
fi
w6r_make_token "$W6R_TOKEN" 'not-json'
w6r_guard "$W6R_IDABS"
w6r_check "t_guard_reads_work_dir_token: UNBOUND token in the work dir -> block (R16 unchanged)" 2 "not chain-bound"
w6r_make_token "$W6R_TOKEN" '{"chain":"mainnet-a"}'
if W6R_OLD="$(date -u -d '-400 seconds' +%Y%m%d%H%M 2>/dev/null)"; then :; else W6R_OLD="$(date -u -v-400S +%Y%m%d%H%M)"; fi
touch -t "$W6R_OLD" "$W6R_TOKEN"
w6r_guard "$W6R_IDABS"
w6r_check "t_guard_reads_work_dir_token: EXPIRED token in the work dir -> block (TTL unchanged)" 2 "expired"
rm -f "$W6R_TOKEN"
w6r_guard "$W6R_IDABS"
w6r_check "t_guard_reads_work_dir_token: no token in the work dir -> block" 2 "token missing"

# t_guard_unresolvable_blocks: the login home cannot be resolved -> the token place is unknown -> block,
# even when a fresh bound token lies where a bare `~` (= HOME, a keystore dir) would have pointed.
w6r_reset
w6r_make_token "${W6R_KEYHOME}/${FYD_BROADCAST_TOKEN_REL}" '{"chain":"mainnet-a"}'
w6r_guard "$W6R_IDEMPTY"
w6r_check "t_guard_unresolvable_blocks: login home unresolvable (empty id -un) -> block, no fallback to HOME" 2 "could not be resolved"
# the same run with a resolvable home and the token in the resolved work dir is an allow (so the case above is not just "missing")
w6r_make_token "$W6R_TOKEN" '{"chain":"mainnet-a"}'
w6r_guard "$W6R_IDABS"
w6r_check "t_guard_unresolvable_blocks (control): the same token in the resolved work dir -> allow" 0 ""
# the libraries are not next to the guard: no override, nothing can be resolved -> block
W6R_NOLIB="${W6R_ROOT}/nolib"
mkdir -p "${W6R_NOLIB}/scripts"
cp "$GUARD" "${W6R_NOLIB}/scripts/broadcast-guard.sh"
GUARD_SAVED="$GUARD"
GUARD="${W6R_NOLIB}/scripts/broadcast-guard.sh"
w6r_guard "$W6R_IDABS"
w6r_check "t_guard_unresolvable_blocks: the libraries are not next to the guard -> block" 2 "could not be resolved"
GUARD="$GUARD_SAVED"

# t_guard_ignores_tmp_token: a fresh bound token anywhere but the resolved work dir is not read.
w6r_reset
mkdir -p "${W6R_LOGIN}/${FYD_TRANSITION_WORK_DIR_REL}"
w6r_make_token "${W6R_ROOT}/tmp/fyd-broadcast-token" '{"chain":"mainnet-a"}'
w6r_make_token "${W6R_LOGIN}/fyd-broadcast-token" '{"chain":"mainnet-a"}'
w6r_make_token "${W6R_LOGIN}/${FYD_PROJECT_CONFIG_REL}/fyd-broadcast-token" '{"chain":"mainnet-a"}'
w6r_guard "$W6R_IDABS"
w6r_check "t_guard_ignores_tmp_token: tokens beside the work dir (not in it) -> block" 2 "token missing"
# and no non-comment line of the guard or the rehearsal spells the old /tmp token path
OLD_TMP_TOKEN='/tmp/fyd-broadcast-token'
OLD_TMP_HITS="$(grep -nF -- "$OLD_TMP_TOKEN" "$GUARD" "${REPO_ROOT}/scripts/run-testnet-rehearsal.sh" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' || true)"
if [ -z "$OLD_TMP_HITS" ]; then
	printf 'PASS  %-60s\n' "t_guard_ignores_tmp_token: no non-comment line spells the old /tmp token path"
	PASS=$((PASS + 1))
else
	printf 'FAIL  %-60s (%s)\n' "t_guard_ignores_tmp_token: no non-comment line spells the old /tmp token path" "$OLD_TMP_HITS" >&2
	FAIL=$((FAIL + 1))
fi
tg_remove_tmpdir "$W6R_ROOT"

# ---- Summary ----
echo
echo "----------------------------------------"
echo "test-broadcast-guard.sh summary: PASS=$PASS  FAIL=$FAIL"
if [ "$FAIL" -gt 0 ]; then
	echo "RESULT: FAIL"
	exit 1
fi
echo "RESULT: PASS"
exit 0
