#!/usr/bin/env bash
# test-safe-broadcast.sh — regression suite for bin/safe-broadcast
# (tier-2 mechanical enforcement of PRIME DIRECTIVE).
#
# CHAIN: none — this test drives arg validation and gate refusal paths only.
#        It does NOT invoke any real proton broadcast. Cases that would
#        reach the `proton transaction:push` call are skipped without a
#        running proton-cli + configured keystore; those are covered by
#        the testnet full E2E rehearsal (T-I-20260701) instead.
#
# Usage:
#   bash tests/safe-broadcast/test-safe-broadcast.sh
#
# Exit codes:
#   0  all cases PASS
#   1  any case FAILED

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/lib/tmpdir-guard.sh
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"   # before any HOME change: it protects the real HOME
# Fake anchor account (EOSIO name shape, 12 chars). Used wherever the heredoc
# expands variables; the quoted heredocs further down keep it as literal text.
FAKE_ANCHOR_ACCOUNT=fakeanchor12
# shellcheck source=tests/lib/assert.sh
. "$REPO_ROOT/tests/lib/assert.sh"
# The shared harness gives us sbh_tree (a minimal repo tree around a copy of the
# wrapper). Only sbh_tree / sbh_ahr_stub_lib are used here; sbh_init is NOT
# called — this suite keeps its own proton / curl stubs below.
# shellcheck source=tests/safe-broadcast/sb-harness.sh
. "$REPO_ROOT/tests/safe-broadcast/sb-harness.sh"
SOURCE_WRAPPER="${REPO_ROOT}/bin/safe-broadcast"

if [ ! -x "$SOURCE_WRAPPER" ]; then
	echo "FATAL: safe-broadcast not executable at $SOURCE_WRAPPER" >&2
	exit 1
fi
# The wrapper loads scripts/lib/anchor-history-read.sh (fail-closed, exit 4):
# run a tree whose copy of that library is the harness STUB, so no case here
# depends on the real library or on the network. The stub keeps its state in
# SBH_AHR_DIR (a directory of this suite's own).
SB_TREE="$(tg_make_tmpdir safe-bcast-tree)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
SBH_AHR_DIR="$(tg_make_tmpdir safe-bcast-ahr)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
export SBH_AHR_DIR
sbh_tree "$SB_TREE" "$SOURCE_WRAPPER"
WRAPPER="$SB_TREE/bin/safe-broadcast"

# ---- isolate token + audit log ----
TEST_TOKEN="$(mktemp "${TMPDIR:-/tmp}/safe-bcast-token.XXXXXX")"
TEST_AUDIT="$(mktemp "${TMPDIR:-/tmp}/safe-bcast-audit.XXXXXX")"
TEST_TX_VALID="$(mktemp "${TMPDIR:-/tmp}/safe-bcast-tx.XXXXXX")"
TEST_TX_EMPTY="$(mktemp "${TMPDIR:-/tmp}/safe-bcast-tx.XXXXXX")"
TEST_DRY_LOG="$(mktemp "${TMPDIR:-/tmp}/safe-bcast-dryrun.XXXXXX")"
# ---- gate 1 / gate 4 shape-binding hardening fixtures (2026-08) ----
TEST_TX_CYCLE4="$(mktemp "${TMPDIR:-/tmp}/safe-bcast-tx.XXXXXX")"
TEST_TX_UPDATEAUTH="$(mktemp "${TMPDIR:-/tmp}/safe-bcast-tx.XXXXXX")"
TEST_TX_HEXDATA="$(mktemp "${TMPDIR:-/tmp}/safe-bcast-tx.XXXXXX")"
TEST_DRY_LOG_CYCLE4="$(mktemp "${TMPDIR:-/tmp}/safe-bcast-dryrun.XXXXXX")"
TEST_DRY_LOG_NONJSON="$(mktemp "${TMPDIR:-/tmp}/safe-bcast-dryrun.XXXXXX")"
TEST_DRY_LOG_WRONG_CHAIN="$(mktemp "${TMPDIR:-/tmp}/safe-bcast-dryrun.XXXXXX")"
TEST_DRY_LOG_NO_PREFIX="$(mktemp "${TMPDIR:-/tmp}/safe-bcast-dryrun.XXXXXX")"
export FYD_BROADCAST_TOKEN_FILE="$TEST_TOKEN"
export FYD_BROADCAST_AUDIT_LOG="$TEST_AUDIT"

# ---- hermetic proton stub ----
# The wrapper does `command -v proton || exit 4` (bin/safe-broadcast) as a
# pre-gate check, BEFORE any PRIME DIRECTIVE gate. On a host without the real
# proton CLI (e.g. the CI ubuntu runner) every gate-1/gate-2 scenario — which
# expects exit 3 — would instead exit 4 at that pre-gate check and never reach
# its intended gate. To make this suite hermetic (identical behaviour on macOS
# and Linux, with or without the real CLI installed) we put a stub `proton` on
# PATH for ALL scenarios. It only needs to (a) satisfy `command -v proton`, and
# (b) answer the gate-3 chain:info probe with a well-formed chain_id. No test
# case reaches the actual broadcast, so the stub never issues one — it does NOT
# weaken any assertion, it only removes the environment's real-proton dependency.
# The gate-3 scenarios export STUB_CHAIN_ID (a bogus chain_id) so chain:info
# answers a chain that is not the expected one → exit 4, as intended. (They
# used to override FYD_TESTNET_CHAIN_ID instead; since 2026-09-30 that
# variable is confirm-only and a differing value is refused BEFORE any gate,
# which would no longer exercise gate 3 at all.)
#
# chain:set records the selected network in the fixture proton-cli.json
# (below), the way the real proton-cli does: gate 3's host check (2026-09-30)
# reads that file to learn which endpoint proton-cli will use, and requires
# its currentChain to be the network just selected.
STUB_DIR="$(tg_make_tmpdir safe-bcast-stub)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
cat > "$STUB_DIR/proton" <<'STUB'
#!/usr/bin/env bash
# Test stub for proton-cli (see tests/safe-broadcast/test-safe-broadcast.sh).
cfg() {
	case "$(uname -s)" in
		Darwin) printf '%s' "$HOME/Library/Preferences/@proton/cli-nodejs/proton-cli.json" ;;
		*)      printf '%s' "${XDG_CONFIG_HOME:-$HOME/.config}/@proton/cli-nodejs/proton-cli.json" ;;
	esac
}
case "$1" in
	chain:set)
		c="$(cfg)"
		if [ -f "$c" ]; then t="$(mktemp "${TMPDIR:-/tmp}/proton-cli.XXXXXX")"; jq --arg n "$2" '.currentChain = $n' "$c" > "$t" && mv "$t" "$c"; fi
		exit 0 ;;
	chain:info)
		# the two chain times the wrapper reads (head now; LIB 170 s behind)
		jq -nc --arg c "${STUB_CHAIN_ID:-71ee83bcf52142d61019d95f9cc5427ba6a0d7ff8accd9e2088ae2abeaf3d3dd}" \
			'{chain_id: $c, head_block_num: 1,
			  head_block_time: ((now | floor | todate | rtrimstr("Z")) + ".500"),
			  last_irreversible_block_time: (((now | floor) - 170 | todate | rtrimstr("Z")) + ".000")}'
		exit 0 ;;
	key:list)
		# the wrapper's keystore probe (2026-12-07): an unlocked keystore lists
		# its public keys; a locked one is exercised in test-safe-broadcast-outcome.sh
		cat > /dev/null
		printf 'PUB_K1_6aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n'
		exit 0 ;;
	*)          exit 0 ;;
esac
STUB
chmod +x "$STUB_DIR/proton"

# ---- hermetic curl stub (gate-1 resolution, mainnet path only) ----
# To exercise anything past gate 1 on the MAINNET path we must first satisfy
# gate 1 (--testnet-tx-id must resolve against the testnet Hyperion
# endpoint), which normally requires a real network call. This stub resolves
# ONLY a fixed set of sentinel ids (defined below, each carrying a canned
# testnet-evidence-tx body written to $FIXTURE_DIR) and returns "not found"
# for anything else — in particular the PRE-EXISTING all-zeros id used by the
# "testnet-tx-id shape-valid but unresolvable" case above stays unresolvable,
# unchanged. bin/safe-broadcast has exactly one curl call site (gate 1), so
# this is a safe, narrow, fully-offline stub.
#
# Fixture shapes (fix round 1, C1): the REAL `/v1/history/get_transaction`
# endpoint (verified 2026-08 by curling the live testnet RPC for the actual
# cycle-2 rehearsal tx 070a845f...) returns actions under `.traces[].act`
# — ONE trace PER NOTIFIED ACCOUNT (a single eosio.token::transfer produced
# 12 traces on that real tx: sender + receiver + RAM payer, ×4 real
# actions). It does NOT return a top-level `.actions[]` — that is the
# Hyperion v2 shape, a different endpoint this wrapper never calls — and
# `.trx.trx.actions[]` (the packed representation) was `[]` on that real
# response. To both match reality AND exercise every fallback branch
# bin/safe-broadcast's extraction now tries, these fixtures deliberately
# vary shape:
#   - r16 / cycle2 / cycle4: `.traces[].act.*` (the REAL, primary shape),
#     each with 2-3 DUPLICATE trace entries per action (mirroring the real
#     multi-notification pattern), to prove `unique` collapses them back
#     down to the distinct action set rather than needing an exact trace
#     count.
#   - updateauth-same: `.actions[].act.*` (the defensive fallback branch —
#     proves it still works if a future proxy/endpoint normalizes this way).
#   - updateauth-diff: `.trx.trx.actions[]` (the raw/unpacked fallback
#     branch, no `.act` wrapper).
#   - no-actions: none of the three sources yield anything (empty
#     `.traces`, no `.actions`, empty `.trx.trx.actions`) — must REFUSE
#     rather than silently pass as an empty set (I1/C1).
FIXTURE_DIR="$(tg_make_tmpdir safe-bcast-fixtures)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }

# R16_RESOLVABLE_TXID: single eosio.token::transfer, memo fya1c3-test —
# matches $TEST_TX_VALID exactly (cycle-3 shape). Used by the pre-existing
# R16 gate-2b test cases below, and by several of the new gate-4 cases.
# 2 duplicate traces of the identical action (sender + receiver notify).
R16_RESOLVABLE_TXID="1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef"
cat > "$FIXTURE_DIR/r16.json" <<JSON
{"id":"${R16_RESOLVABLE_TXID}","block_num":123456,"traces":[
	{"act":{"account":"eosio.token","name":"transfer","authorization":[{"actor":"${FAKE_ANCHOR_ACCOUNT}","permission":"anchor"}],"data":{"memo":"fya1c3-test"}}},
	{"act":{"account":"eosio.token","name":"transfer","authorization":[{"actor":"${FAKE_ANCHOR_ACCOUNT}","permission":"anchor"}],"data":{"memo":"fya1c3-test"}}}
]}
JSON

# CYCLE2_EVIDENCE_TXID: single eosio.token::transfer, memo fya1c2-test — the
# WRONG cycle vs. the cycle-4 outgoing tx ($TEST_TX_CYCLE4, memo fya1c4-test)
# it gets paired against. Proves gate 1 (b) refuses cross-cycle evidence.
# 2 duplicate traces.
CYCLE2_EVIDENCE_TXID="$(printf 'aaaa2222%.0s' 1 2 3 4 5 6 7 8)"
cat > "$FIXTURE_DIR/cycle2.json" <<JSON
{"id":"${CYCLE2_EVIDENCE_TXID}","block_num":222222,"traces":[
	{"act":{"account":"eosio.token","name":"transfer","authorization":[{"actor":"${FAKE_ANCHOR_ACCOUNT}","permission":"anchor"}],"data":{"memo":"fya1c2-test"}}},
	{"act":{"account":"eosio.token","name":"transfer","authorization":[{"actor":"${FAKE_ANCHOR_ACCOUNT}","permission":"anchor"}],"data":{"memo":"fya1c2-test"}}}
]}
JSON

# CYCLE4_EVIDENCE_TXID: single eosio.token::transfer, memo fya1c4-test —
# matches $TEST_TX_CYCLE4 exactly (same cycle). Proves gate 1 (b) passes
# same-prefix evidence. 3 duplicate traces (sender + receiver + RAM payer,
# the real 070a845f... shape had 3 per action).
CYCLE4_EVIDENCE_TXID="$(printf 'bbbb4444%.0s' 1 2 3 4 5 6 7 8)"
cat > "$FIXTURE_DIR/cycle4.json" <<JSON
{"id":"${CYCLE4_EVIDENCE_TXID}","block_num":444444,"traces":[
	{"act":{"account":"eosio.token","name":"transfer","authorization":[{"actor":"${FAKE_ANCHOR_ACCOUNT}","permission":"anchor"}],"data":{"memo":"fya1c4-test"}}},
	{"act":{"account":"eosio.token","name":"transfer","authorization":[{"actor":"${FAKE_ANCHOR_ACCOUNT}","permission":"anchor"}],"data":{"memo":"fya1c4-test"}}},
	{"act":{"account":"eosio.token","name":"transfer","authorization":[{"actor":"${FAKE_ANCHOR_ACCOUNT}","permission":"anchor"}],"data":{"memo":"fya1c4-test"}}}
]}
JSON

# UPDATEAUTH_SAME_TXID: single eosio::updateauth, no memo — matches
# $TEST_TX_UPDATEAUTH's action shape exactly (key-rotation carve-out: (a)
# action-set match applies, (b) memo-prefix match is exempt since neither
# side has an anchor-shaped memo). Uses the `.actions[].act` FALLBACK shape
# (not `.traces[]`) so that branch of the extraction is also exercised.
UPDATEAUTH_SAME_TXID="$(printf 'cccc5555%.0s' 1 2 3 4 5 6 7 8)"
cat > "$FIXTURE_DIR/updateauth-same.json" <<JSON
{"id":"${UPDATEAUTH_SAME_TXID}","block_num":555555,"actions":[{"act":{"account":"eosio","name":"updateauth","authorization":[{"actor":"${FAKE_ANCHOR_ACCOUNT}","permission":"active"}],"data":{}}}]}
JSON

# UPDATEAUTH_DIFF_TXID: single eosio.token::transfer (memo fya1c4-test) —
# a DIFFERENT action than $TEST_TX_UPDATEAUTH's eosio::updateauth. Proves
# gate 1 (a) still refuses even though neither memo-prefix set applies.
# Uses the `.trx.trx.actions[]` RAW/unpacked fallback shape (no `.act`
# wrapper) so that branch is also exercised.
UPDATEAUTH_DIFF_TXID="$(printf 'dddd6666%.0s' 1 2 3 4 5 6 7 8)"
cat > "$FIXTURE_DIR/updateauth-diff.json" <<JSON
{"id":"${UPDATEAUTH_DIFF_TXID}","block_num":666666,"trx":{"trx":{"actions":[{"account":"eosio.token","name":"transfer","authorization":[{"actor":"${FAKE_ANCHOR_ACCOUNT}","permission":"anchor"}],"data":{"memo":"fya1c4-test"}}]}}}
JSON

# NO_ACTIONS_TXID: resolves (has a matching .id) but carries NO action data
# under any of the three sources this wrapper tries (.traces[] empty,
# .actions[] absent, .trx.trx.actions[] empty) — the real endpoint's shape
# for, e.g., a tx whose only actions were context-free. Gate 1 must REFUSE
# here (I1/C1) rather than silently treat "no source matched" as an empty,
# vacuously-passing action set.
NO_ACTIONS_TXID="$(printf 'eeee7777%.0s' 1 2 3 4 5 6 7 8)"
cat > "$FIXTURE_DIR/no-actions.json" <<JSON
{"id":"${NO_ACTIONS_TXID}","block_num":777777,"traces":[],"trx":{"trx":{"actions":[]}}}
JSON

cat > "$STUB_DIR/curl" <<STUB
#!/usr/bin/env bash
# Test stub for curl (see tests/safe-broadcast/test-safe-broadcast.sh).
BODY=""
prev=""
for a in "\$@"; do
	if [ "\$prev" = "-d" ]; then
		BODY="\$a"
	fi
	prev="\$a"
done
REQ_ID="\$(printf '%s' "\$BODY" | grep -oE '"id":"[a-f0-9]{64}"' | grep -oE '[a-f0-9]{64}')"
case "\$REQ_ID" in
	"${R16_RESOLVABLE_TXID}")     cat "${FIXTURE_DIR}/r16.json" ;;
	"${CYCLE2_EVIDENCE_TXID}")    cat "${FIXTURE_DIR}/cycle2.json" ;;
	"${CYCLE4_EVIDENCE_TXID}")    cat "${FIXTURE_DIR}/cycle4.json" ;;
	"${UPDATEAUTH_SAME_TXID}")    cat "${FIXTURE_DIR}/updateauth-same.json" ;;
	"${UPDATEAUTH_DIFF_TXID}")    cat "${FIXTURE_DIR}/updateauth-diff.json" ;;
	"${NO_ACTIONS_TXID}")         cat "${FIXTURE_DIR}/no-actions.json" ;;
	*)                            echo '{}' ;;
esac
exit 0
STUB
chmod +x "$STUB_DIR/curl"

export PATH="$STUB_DIR:$PATH"

# ---- §3.5 keystore separation guard: project-keystore HOME fixture ----
# bin/safe-broadcast now refuses (exit 8) if $HOME resolves to the login
# user's default home, before its first real proton invocation (gate 3).
# None of the scenarios below touch a real keystore (proton is stubbed
# above), so scoping HOME to a throwaway fixture dir for the WHOLE suite is
# exactly what a real operator invocation looks like (HOME=~/.config/metal.freedom-yield.com/key/*)
# and lets every pre-existing gate-3/gate-2b "reaches gate 3" scenario keep
# exercising gate 3 itself, rather than being intercepted by the new guard.
LOGIN_HOME="$(eval echo "~$(id -un)" 2>/dev/null || true)"
TEST_HOME="$(tg_make_tmpdir safe-bcast-home)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
export HOME="$TEST_HOME"
unset XDG_CONFIG_HOME FYD_A_CHAIN_PROFILE_MAINNET FYD_A_CHAIN_PROFILE_TESTNET \
	FYD_MAINNET_CHAIN_ID FYD_TESTNET_CHAIN_ID XPR_TESTNET_RPC STUB_CHAIN_ID

# The fixture keystore's proton-cli.json: what proton-cli persists on first
# use — its built-in networks under `networks`, no `endpoints` override, and
# NO private key. This is the state scripts/install-rehearsal-preflight.sh
# check 10 accepts, so gate 3's host check (2026-09-30) passes on it and every
# scenario below still reaches the gate it names.
case "$(uname -s)" in
	Darwin) TEST_PROTON_CFG="$TEST_HOME/Library/Preferences/@proton/cli-nodejs/proton-cli.json" ;;
	*)      TEST_PROTON_CFG="$TEST_HOME/.config/@proton/cli-nodejs/proton-cli.json" ;;
esac
mkdir -p "$(dirname "$TEST_PROTON_CFG")"
cat > "$TEST_PROTON_CFG" <<'JSON'
{"privateKeys":[],"tryKeychain":false,"isLocked":false,
 "networks":[
  {"chain":"proton","endpoints":["https://rpc.api.mainnet.metalx.com","https://proton.cryptolions.io","https://proton.eosusa.io"]},
  {"chain":"proton-test","endpoints":["https://rpc.api.testnet.metalx.com","https://proton-testnet.eoscafeblock.com","https://test.proton.eosusa.io"]}],
 "currentChain":"proton-test"}
JSON

cleanup() {
	rm -f "$TEST_TOKEN" "$TEST_AUDIT" "$TEST_TX_VALID" "$TEST_TX_EMPTY" "$TEST_DRY_LOG" \
		"$TEST_TX_CYCLE4" "$TEST_TX_UPDATEAUTH" "$TEST_TX_HEXDATA" \
		"$TEST_DRY_LOG_CYCLE4" "$TEST_DRY_LOG_NONJSON" "$TEST_DRY_LOG_WRONG_CHAIN" "$TEST_DRY_LOG_NO_PREFIX"
	tg_remove_tmpdir "$STUB_DIR"; tg_remove_tmpdir "$TEST_HOME"; tg_remove_tmpdir "$FIXTURE_DIR"; tg_remove_tmpdir "$SB_TREE"; tg_remove_tmpdir "$SBH_AHR_DIR"
}
trap cleanup EXIT

# Prepare test fixtures.
cat > "$TEST_TX_VALID" <<'JSON'
{
  "actions": [
    {
      "account": "eosio.token",
      "name": "transfer",
      "authorization": [{"actor": "fakeanchor12", "permission": "anchor"}],
      "data": {"from": "fakeanchor12", "to": "fakesink1", "quantity": "0.0001 XPR", "memo": "fya1c3-test"}
    }
  ]
}
JSON
echo '{}' > "$TEST_TX_EMPTY"

# ---- gate 1 / gate 4 shape-binding hardening fixtures (2026-08) ----
# TEST_DRY_LOG: generic mainnet dry-run log paired with $TEST_TX_VALID
# (cycle-3, memo fya1c3-test) across the pre-existing R16 gate-2b/gate-3
# scenarios below. Gate 4 now requires valid JSON + (for anchor-shaped
# outgoing tx) a matching memo_prefix — a bare non-JSON placeholder would
# now be refused at gate 4 before ever reaching those gates, so this must be
# a realistic `sign-anchor-event.sh --dry-run`-shaped JSON document, not
# plain text. Field names (memo_prefix, target_chain) match that script's
# actual --dry-run output (scripts/sign-anchor-event.sh:301, 298).
cat > "$TEST_DRY_LOG" <<'JSON'
{
  "dry_run": true,
  "target_chain": "mainnet-a",
  "memo_prefix": "fya1c3",
  "composed_memos": {"dag_root_summary": "fya1c3:deadbeef"}
}
JSON

# TEST_TX_CYCLE4: cycle-4 shaped mainnet outgoing tx (same structure as
# TEST_TX_VALID, different cycle prefix). Paired with CYCLE2_EVIDENCE_TXID
# (wrong cycle → gate 1 refuse) and CYCLE4_EVIDENCE_TXID (same cycle →
# gate 1 pass).
cat > "$TEST_TX_CYCLE4" <<'JSON'
{
  "actions": [
    {
      "account": "eosio.token",
      "name": "transfer",
      "authorization": [{"actor": "fakeanchor12", "permission": "anchor"}],
      "data": {"from": "fakeanchor12", "to": "fakesink1", "quantity": "0.0001 XPR", "memo": "fya1c4-test"}
    }
  ]
}
JSON

# TEST_DRY_LOG_CYCLE4: dry-run log matching TEST_TX_CYCLE4's prefix
# (fya1c4) and chain (mainnet-a) — used for the gate 1 + gate 4 combined
# happy-path case, and reused (deliberately mismatched against a cycle-3 tx)
# for the gate-4 memo-prefix-mismatch refusal case below.
cat > "$TEST_DRY_LOG_CYCLE4" <<'JSON'
{
  "dry_run": true,
  "target_chain": "mainnet-a",
  "memo_prefix": "fya1c4",
  "composed_memos": {"dag_root_summary": "fya1c4:deadbeef"}
}
JSON

# TEST_DRY_LOG_NONJSON: not valid JSON at all — for the gate 4 (a) check.
printf 'this is not json\n' > "$TEST_DRY_LOG_NONJSON"

# TEST_TX_UPDATEAUTH: key-rotation shaped outgoing tx — no memo at all, so
# neither gate 1 (b) nor gate 4 (b) (memo-prefix matching) apply; only
# gate 1 (a) (action-set match) and gate 4 (a)/(c) (JSON validity / chain)
# do. Mirrors the existing updateauth-based key-rotation rehearsal flow
# (memory: proton keystore rotation testnet-first) that this hardening must
# not break.
cat > "$TEST_TX_UPDATEAUTH" <<'JSON'
{
  "actions": [
    {
      "account": "eosio",
      "name": "updateauth",
      "authorization": [{"actor": "fakeanchor12", "permission": "active"}],
      "data": {"account": "fakeanchor12", "permission": "anchor", "parent": "active", "auth": {"threshold": 1, "keys": [], "accounts": [], "waits": []}}
    }
  ]
}
JSON

# TEST_TX_HEXDATA: outgoing tx whose single action's .data is a STRING (a
# hex-serialized action, as this wrapper would see for an ABI-less/unknown
# action type) rather than a JSON object — for the gate 1 (I2) check that
# refuses when .data is not an object, instead of silently letting the
# anchor-shape check swallow it via `?` and disable itself.
cat > "$TEST_TX_HEXDATA" <<'JSON'
{
  "actions": [
    {
      "account": "eosio.token",
      "name": "transfer",
      "authorization": [{"actor": "fakeanchor12", "permission": "anchor"}],
      "data": "0011deadbeef"
    }
  ]
}
JSON

# TEST_DRY_LOG_WRONG_CHAIN: valid JSON, memo_prefix matches $TEST_TX_VALID
# (fya1c3) but target_chain is testnet-a — WRONG vs. the mainnet-a broadcast
# it gets paired with below. For the gate 4 (c) target_chain-mismatch check
# (I4 coverage gap).
cat > "$TEST_DRY_LOG_WRONG_CHAIN" <<'JSON'
{
  "dry_run": true,
  "target_chain": "testnet-a",
  "memo_prefix": "fya1c3",
  "composed_memos": {"dag_root_summary": "fya1c3:deadbeef"}
}
JSON

# TEST_DRY_LOG_NO_PREFIX: valid JSON object, correct target_chain, but NO
# memo_prefix field at all — for the "anchor-shaped outgoing + log missing
# memo_prefix → refuse" check (I4 coverage gap).
cat > "$TEST_DRY_LOG_NO_PREFIX" <<'JSON'
{
  "dry_run": true,
  "target_chain": "mainnet-a"
}
JSON

run_case() {
	local name="$1"
	local expected_rc="$2"
	shift 2
	local args=("$@")
	local rc
	if [ "${#args[@]}" -eq 0 ]; then
		bash "$WRAPPER" </dev/null >/dev/null 2>&1
	else
		bash "$WRAPPER" "${args[@]}" </dev/null >/dev/null 2>&1
	fi
	rc=$?
	if [ "$rc" -eq "$expected_rc" ]; then
		t_pass "$(printf '%-70s (rc=%d)' "$name" "$rc")"
	else
		t_fail "$(printf '%-70s (rc=%d, expected %d)' "$name" "$rc" "$expected_rc")"
	fi
}

# run_case_grep: like run_case, but ALSO asserts the wrapper's stderr
# contains a specific substring — not just the exit code. Added in fix
# round 1 (reviewer C2): gates 1, 2, and 4 all refuse via the SAME exit
# code (3), so an exit-code-only assertion cannot distinguish "gate 1's new
# shape check refused" from "gate 2 refused an unbound mainnet token" —
# a case that PASSES against both the pre-hardening wrapper AND a
# deliberately broken gate 1 is not testing what its name claims. Every new
# gate 1 / gate 4 shape-binding case below uses this, matching on a
# distinctive substring of the specific ERROR line that check emits.
run_case_grep() {
	local name="$1"
	local expected_rc="$2"
	local expected_msg="$3"
	shift 3
	local args=("$@")
	local rc
	local stderr_file
	stderr_file="$(mktemp "${TMPDIR:-/tmp}/safe-bcast-stderr.XXXXXX")"
	if [ "${#args[@]}" -eq 0 ]; then
		bash "$WRAPPER" </dev/null >/dev/null 2>"$stderr_file"
	else
		bash "$WRAPPER" "${args[@]}" </dev/null >/dev/null 2>"$stderr_file"
	fi
	rc=$?
	if [ "$rc" -ne "$expected_rc" ]; then
		t_fail "$(printf '%-70s (rc=%d, expected %d)' "$name" "$rc" "$expected_rc")"
		sed 's/^/      | /' "$stderr_file" >&2
		rm -f "$stderr_file"
		return
	fi
	if ! grep -qF "$expected_msg" "$stderr_file"; then
		t_fail "$(printf '%-70s (rc=%d OK, but stderr missing expected substring: %s)' "$name" "$rc" "$expected_msg")"
		printf '      captured stderr:\n' >&2
		sed 's/^/      | /' "$stderr_file" >&2
		rm -f "$stderr_file"
		return
	fi
	t_pass "$(printf '%-70s (rc=%d, stderr matched)' "$name" "$rc")"
	rm -f "$stderr_file"
}

# ---- arg validation (exit 2) ----
run_case "arg: no args" 2
run_case "arg: --tx missing" 2 --chain=testnet-a
run_case "arg: --chain missing" 2 --tx="$TEST_TX_VALID"
run_case "arg: --chain invalid" 2 --tx="$TEST_TX_VALID" --chain=mainnet-c
run_case "arg: --tx file not readable" 2 --tx=/nonexistent/path --chain=testnet-a
run_case "arg: --tx missing .actions" 2 --tx="$TEST_TX_EMPTY" --chain=testnet-a
run_case "arg: unknown flag" 2 --tx="$TEST_TX_VALID" --chain=testnet-a --foo

# ---- --endpoint=<url> regression (removed 2026-08-21) ----
# CUSTOM_ENDPOINT used to be accepted with zero validation and appended via
# `-u` at broadcast time, while gate 3 verified chain identity WITHOUT `-u`
# — i.e. against a DIFFERENT endpoint than the one the push actually used.
# See the "--endpoint=<url> REMOVED" section in bin/safe-broadcast's usage
# header for the full incident context (a byte-exact chain clone that
# deliberately advertises a real chain's chain_id, published 2026-08-21).
# The flag must be an EXPLICIT, named refusal — not fall through to the
# generic "unknown arg" branch above and not be silently accepted — so a
# future re-add attempt is caught here before it ever reaches gate 3.
run_case_grep "arg: --endpoint= is an explicit named refusal, not silently accepted" 2 \
	"is refused (removed 2026-08-21" \
	--tx="$TEST_TX_VALID" --chain=testnet-a --endpoint=https://example.invalid
run_case_grep "arg: --endpoint= alone (no other args) still refuses explicitly" 2 \
	"is refused (removed 2026-08-21" \
	--endpoint=https://example.invalid

# Every OTHER spelling someone reaching for the flag by muscle memory could
# plausibly try must land on the SAME named refusal, not the generic
# "unknown arg" branch above (M12, 2026-08-21 review round 2): bare
# --endpoint (no value attached — a distinct case pattern from --endpoint=*
# above), and -u / -u=<url> — proton-cli's OWN underlying flag for this
# exact override, which this wrapper's PROTON_ARGS never carries (see the
# "actual broadcast" section of bin/safe-broadcast). Someone who knows
# proton's CLI and reaches for -u directly deserves the same explanation.
run_case_grep "arg: bare --endpoint (no value) still refuses explicitly" 2 \
	"is refused (removed 2026-08-21" \
	--endpoint
run_case_grep "arg: bare -u (proton's own endpoint flag) refuses explicitly" 2 \
	"is refused (removed 2026-08-21" \
	-u
run_case_grep "arg: -u=<url> refuses explicitly" 2 \
	"is refused (removed 2026-08-21" \
	-u=https://example.invalid

# ---- --help self-terminating header (M11, 2026-08-21 review round 2) ----
# bin/safe-broadcast's usage() used to hardcode a line range ('2,168p', then
# '2,196p' after this branch's own --endpoint removal added header
# paragraphs) and stripped comment markers with `sed 's/^# \?//'` — `\?` is
# a GNU extension that BSD sed (the macOS system sed this repo runs under)
# treats literally, so --help printed every line still prefixed with `# `.
# Fixed by adopting the same self-terminating pattern already proven in
# scripts/install-rehearsal-preflight.sh (measured there 2026-08-17):
# `sed -n '2,$p' | sed -n '/^[^#]/q;p' | sed -E 's/^# ?//'`. Assert BOTH
# halves: no line starts with a literal `# ` marker, AND the newest header
# section (the "--endpoint=<url> REMOVED" note this same commit added) is
# actually present — proving a hardcoded range was not silently
# reintroduced and re-truncating the header.
HELP_OUT="$(bash "$WRAPPER" --help 2>&1)"
if printf '%s\n' "$HELP_OUT" | grep -qE '^# '; then
	t_fail "$(printf '%-70s (found a line still prefixed with "# ")' "help: no line retains a literal comment-marker prefix")"
else
	t_pass "$(printf '%-70s' "help: no line retains a literal comment-marker prefix")"
fi
if printf '%s\n' "$HELP_OUT" | grep -qF -- "--endpoint=<url> REMOVED"; then
	t_pass "$(printf '%-70s' "help: reaches the newest header section (not truncated by a stale hardcoded range)")"
else
	t_fail "$(printf '%-70s (newest header section missing from --help output)' "help: reaches the newest header section")"
fi

# ---- usage path writes nothing but its own message to stderr (2026-10-05) ----
# usage() used to be a 3-stage sed pipeline whose middle stage quit early;
# where SIGPIPE is ignored (GitHub's ubuntu runner) the upstream GNU sed then
# sometimes printed "sed: couldn't write N items to stdout: Broken pipe" —
# ~1% of runs, which made the equivalence golden red on CI (run 37250135519).
# The race cannot be forced from outside, so run the usage-error path many
# times with SIGPIPE ignored (inherited, so bash cannot restore it) and
# require stderr to be EXACTLY the one ERROR line every time. Measured on
# ubuntu:24.04 against the old pipeline: 5/500 runs leaked the line.
SB_PIPE_LEAKS=0
for _i in $(seq 400); do
	_err="$( (trap '' PIPE; bash "$WRAPPER" --chain=testnet-a 2>&1 >/dev/null) )"
	[ "$_err" = "ERROR: --tx=<json-file> required" ] || SB_PIPE_LEAKS=$((SB_PIPE_LEAKS + 1))
done
if [ "$SB_PIPE_LEAKS" -eq 0 ]; then
	t_pass "$(printf '%-70s' "usage: stderr is only the ERROR line (400x, SIGPIPE ignored)")"
else
	t_fail "$(printf '%-70s (%s/400 runs had extra stderr)' "usage: stderr is only the ERROR line (400x, SIGPIPE ignored)" "$SB_PIPE_LEAKS")"
fi

# ---- gate 2 (token) failure paths (exit 3) ----
rm -f "$TEST_TOKEN"
run_case "gate 2: testnet, token missing" 3 --tx="$TEST_TX_VALID" --chain=testnet-a --non-interactive

# Expired token (400s old > 300s TTL and > 60s tight TTL).
touch "$TEST_TOKEN"
if OLD_TS_UTC="$(date -u -d '@0' +%Y%m%d%H%M 2>/dev/null)"; then
	OLD_TS="$(date -u -d '-400 seconds' +%Y%m%d%H%M)"
else
	OLD_TS="$(date -u -v-400S +%Y%m%d%H%M)"
fi
touch -t "$OLD_TS" "$TEST_TOKEN"
run_case "gate 2: testnet, token stale (400s > 60s tight TTL)" 3 --tx="$TEST_TX_VALID" --chain=testnet-a --non-interactive
run_case "gate 2: testnet, token stale (400s > 300s TTL)" 3 --tx="$TEST_TX_VALID" --chain=testnet-a

# ---- gate 1 + 4 (mainnet-only) failure paths (exit 3) ----
# Fresh token for these tests so gate 2 doesn't short-circuit them.
touch "$TEST_TOKEN"
run_case "gate 1: mainnet, no --testnet-tx-id" 3 --tx="$TEST_TX_VALID" --chain=mainnet-a --non-interactive
run_case "gate 1: mainnet, --testnet-tx-id malformed (not hex)" 3 --tx="$TEST_TX_VALID" --chain=mainnet-a --testnet-tx-id=nothex --non-interactive
run_case "gate 1: mainnet, --testnet-tx-id wrong length (32 hex)" 3 --tx="$TEST_TX_VALID" --chain=mainnet-a --testnet-tx-id=00112233445566778899aabbccddeeff --non-interactive

# Valid-shape testnet-tx-id but nonexistent on chain → resolve fails → exit 3.
# The stub curl (above) resolves only the fixed sentinel ids it knows about
# and returns "not found" ('{}') for anything else, so this is fully
# offline/deterministic — no real network involved.
printf '{"chain":"mainnet-a"}' > "$TEST_TOKEN"
run_case "gate 1: mainnet, --testnet-tx-id shape-valid but unresolvable" 3 \
	--tx="$TEST_TX_VALID" \
	--chain=mainnet-a \
	--testnet-tx-id=0000000000000000000000000000000000000000000000000000000000000000 \
	--dry-run-log="$TEST_DRY_LOG" \
	--non-interactive

# ---- gate 1 / gate 4 shape binding (2026-08 hardening) ----
# Audit finding: gate 1 previously only checked the testnet evidence tx was
# 64-hex + resolvable — never that its shape (actions, memo prefix) matched
# the outgoing mainnet tx. A cycle-2 testnet tx (memo prefix fya1c2) could
# therefore authorize a cycle-4 mainnet anchor broadcast. Gate 4 only
# checked the --dry-run-log was non-empty — a log from an unrelated shape
# passed trivially. See the "Gate 1 / Gate 4 shape binding" section in
# bin/safe-broadcast's usage header for the full spec these cases verify.
#
# Fix round 1 (reviewer findings C1/C2/I1-I5): every case below now (1)
# writes an EXPLICIT, freshly mainnet-CHAIN-BOUND token before each run
# (never relies on content left over from a prior case — I3), and (2) for
# every REFUSE case, uses run_case_grep to assert on a distinctive
# substring of the specific gate's error message, not just the shared
# exit code 3 (gates 1, 2, and 4 all refuse with exit 3 — an exit-code-only
# assertion cannot tell which one fired, and a properly mainnet-bound token
# is what makes that distinction possible at all: an unbound/legacy token
# would make gate 2 refuse first regardless of what gate 1/4 would have
# done — C2).

# gate 1 (b): cycle-2 testnet evidence vs. a cycle-4 mainnet outgoing tx —
# same action shape (eosio.token::transfer) but the memo-prefix SET differs
# (fya1c2 vs fya1c4) → refuse. This is the exact 2026-07-04 cycle-3 incident
# shape (there: cycle-2 evidence authorizing a cycle-3 broadcast).
printf '{"chain":"mainnet-a"}' > "$TEST_TOKEN"
run_case_grep "gate 1: mainnet, cycle-2 testnet evidence vs cycle-4 outgoing tx → refuse (memo prefix mismatch)" 3 \
	"testnet evidence memo-prefix set does not match the outgoing mainnet anchor tx" \
	--tx="$TEST_TX_CYCLE4" \
	--chain=mainnet-a \
	--testnet-tx-id="$CYCLE2_EVIDENCE_TXID" \
	--dry-run-log="$TEST_DRY_LOG_CYCLE4" \
	--non-interactive

# gate 1: testnet evidence tx resolves (has a matching .id) but yields NO
# action data under ANY of the three sources this wrapper tries (.traces[],
# .actions[], .trx.trx.actions[]) → refuse, fail-closed (C1/I1). Before the
# fix, a jq/shape miss like this silently became an empty "[]" set, which
# then vacuously PASSED the (a) action-set-equality check whenever the
# outgoing set was also treated as "[]" by the same bug — this proves the
# "no source matched" case is now a hard, explicit refusal instead.
printf '{"chain":"mainnet-a"}' > "$TEST_TOKEN"
run_case_grep "gate 1: mainnet, testnet evidence resolves but has no extractable action data → refuse" 3 \
	"could not extract any action from the resolved testnet evidence tx" \
	--tx="$TEST_TX_VALID" \
	--chain=mainnet-a \
	--testnet-tx-id="$NO_ACTIONS_TXID" \
	--dry-run-log="$TEST_DRY_LOG" \
	--non-interactive

# gate 1 (I2): outgoing tx's action .data is a STRING (hex-serialized),
# not a JSON object → refuse rather than let `.data.memo?`'s `?` silently
# swallow the type error and disable the anchor-shape check. Evidence tx
# choice is irrelevant here (this check fires before any comparison), so
# R16_RESOLVABLE_TXID (already known-resolvable) is reused.
printf '{"chain":"mainnet-a"}' > "$TEST_TOKEN"
run_case_grep "gate 1: mainnet, outgoing tx action .data is not an object → refuse" 3 \
	"outgoing tx has a non-object .data field" \
	--tx="$TEST_TX_HEXDATA" \
	--chain=mainnet-a \
	--testnet-tx-id="$R16_RESOLVABLE_TXID" \
	--dry-run-log="$TEST_DRY_LOG" \
	--non-interactive

# gate 1 (a)+(b) combined pass, THEN gate 4 (a)+(b) pass: cycle-4 testnet
# evidence vs. the matching cycle-4 outgoing tx (same action shape, same
# memo prefix) → gate 1 passes; dry-run log memo_prefix (fya1c4) and
# target_chain (mainnet-a) both match → gate 4 passes; a freshly
# chain-bound token → gate 2/2b pass; execution reaches gate 3, where the
# hermetic proton stub (always answers with the TESTNET chain_id)
# deterministically mismatches the MAINNET expected chain_id → exit 4. This
# is the only externally-observable way to prove gate 1 AND gate 4 both
# passed without a live proton/network broadcast (both gates refuse with
# the same exit code 3, so "reached a later, different exit code" is the
# only black-box signal available — same idiom as the pre-existing R16
# gate-2b "passes" case below). The stderr assertion pins this to gate 3's
# OWN message (not merely "some exit-4 path"), since exit 4 is otherwise
# ambiguous between gate 3 and "proton not found"/"chain:set failed".
printf '{"chain":"mainnet-a"}' > "$TEST_TOKEN"
run_case_grep "gate 1+4: mainnet, matching cycle-4 evidence + matching dry-run-log → pass (reaches gate 3, exit 4)" 4 \
	"gate 3" \
	--tx="$TEST_TX_CYCLE4" \
	--chain=mainnet-a \
	--testnet-tx-id="$CYCLE4_EVIDENCE_TXID" \
	--dry-run-log="$TEST_DRY_LOG_CYCLE4" \
	--non-interactive

# gate 1 (d) key-rotation carve-out, same action: an updateauth outgoing tx
# (no memo — not anchor-shaped) paired with updateauth testnet evidence of
# the IDENTICAL action shape (via the .actions[].act FALLBACK fixture
# shape) → gate 1's memo-prefix sub-check (b) does not apply (neither side
# has an anchor-shaped memo); only (a) action-set match applies, and it
# passes. Gate 4's memo-prefix sub-check is likewise skipped entirely
# (non-anchor outgoing tx keeps ONLY the pre-existing non-empty-file check,
# per I5) — $TEST_DRY_LOG satisfies that trivially. A fresh mainnet-bound
# token clears gate 2/2b, so execution reaches gate 3 → exit 4 (same
# stub-mismatch mechanism as above). This proves the existing
# updateauth-based key-rotation testnet-first flow is NOT broken by this
# hardening.
printf '{"chain":"mainnet-a"}' > "$TEST_TOKEN"
run_case_grep "gate 1: mainnet, updateauth outgoing + same-action testnet evidence → pass (reaches gate 3, exit 4)" 4 \
	"gate 3" \
	--tx="$TEST_TX_UPDATEAUTH" \
	--chain=mainnet-a \
	--testnet-tx-id="$UPDATEAUTH_SAME_TXID" \
	--dry-run-log="$TEST_DRY_LOG" \
	--non-interactive

# gate 1 (a): an updateauth outgoing tx paired with testnet evidence (via
# the .trx.trx.actions[] RAW fallback fixture shape) whose action is
# eosio.token::transfer (a DIFFERENT account+name) → refuse, even though
# neither side is anchor-shaped (the memo-prefix sub-check (b) does not
# even come into play — (a) alone already refuses).
printf '{"chain":"mainnet-a"}' > "$TEST_TOKEN"
run_case_grep "gate 1: mainnet, updateauth outgoing vs different-action testnet evidence → refuse (action set mismatch)" 3 \
	"testnet evidence tx action shape does not match the outgoing mainnet tx" \
	--tx="$TEST_TX_UPDATEAUTH" \
	--chain=mainnet-a \
	--testnet-tx-id="$UPDATEAUTH_DIFF_TXID" \
	--dry-run-log="$TEST_DRY_LOG" \
	--non-interactive

# gate 4 (b): cycle-3 outgoing tx (memo fya1c3-test) whose testnet evidence
# passes gate 1 cleanly (R16_RESOLVABLE_TXID, same cycle-3 shape), but the
# --dry-run-log records memo_prefix "fya1c4" (from $TEST_DRY_LOG_CYCLE4) —
# the WRONG cycle vs. the outgoing tx's actual fya1c3 prefix → gate 4
# refuses. Proves gate 4 checks the log's OWN recorded shape, not just
# gate 1's testnet evidence.
printf '{"chain":"mainnet-a"}' > "$TEST_TOKEN"
run_case_grep "gate 4: mainnet, dry-run log memo_prefix mismatch vs outgoing tx → refuse" 3 \
	"dry-run log memo_prefix does not match the outgoing mainnet tx" \
	--tx="$TEST_TX_VALID" \
	--chain=mainnet-a \
	--testnet-tx-id="$R16_RESOLVABLE_TXID" \
	--dry-run-log="$TEST_DRY_LOG_CYCLE4" \
	--non-interactive

# gate 4 (b): anchor-shaped outgoing tx (cycle-3) whose dry-run log is
# valid JSON but has NO memo_prefix field at all → refuse (I4 coverage
# gap). Distinct from the mismatch case above: here the field is entirely
# absent, not merely wrong.
printf '{"chain":"mainnet-a"}' > "$TEST_TOKEN"
run_case_grep "gate 4: mainnet, anchor-shaped outgoing + dry-run log missing memo_prefix → refuse" 3 \
	"dry-run log has no memo_prefix record" \
	--tx="$TEST_TX_VALID" \
	--chain=mainnet-a \
	--testnet-tx-id="$R16_RESOLVABLE_TXID" \
	--dry-run-log="$TEST_DRY_LOG_NO_PREFIX" \
	--non-interactive

# gate 4 (c): anchor-shaped outgoing tx (cycle-3, --chain=mainnet-a) whose
# dry-run log has a CORRECT memo_prefix (fya1c3) but a target_chain of
# testnet-a — the WRONG chain — → refuse (I4 coverage gap; this sub-check
# had no test at all in the previous round).
printf '{"chain":"mainnet-a"}' > "$TEST_TOKEN"
run_case_grep "gate 4: mainnet, dry-run log target_chain mismatch vs --chain= → refuse" 3 \
	"dry-run log target_chain" \
	--tx="$TEST_TX_VALID" \
	--chain=mainnet-a \
	--testnet-tx-id="$R16_RESOLVABLE_TXID" \
	--dry-run-log="$TEST_DRY_LOG_WRONG_CHAIN" \
	--non-interactive

# gate 4 (a): --dry-run-log exists and is non-empty but is NOT a JSON
# object (M2: plain text here; a bare JSON scalar/array would also fail
# the same `type == "object"` check) → refuse, even though gate 1
# (R16_RESOLVABLE_TXID vs cycle-3 outgoing tx) passes cleanly.
printf '{"chain":"mainnet-a"}' > "$TEST_TOKEN"
run_case_grep "gate 4: mainnet, anchor-shaped outgoing + dry-run log is not a JSON object → refuse" 3 \
	"requires a JSON-object dry-run log" \
	--tx="$TEST_TX_VALID" \
	--chain=mainnet-a \
	--testnet-tx-id="$R16_RESOLVABLE_TXID" \
	--dry-run-log="$TEST_DRY_LOG_NONJSON" \
	--non-interactive

# gate 4 (I5 carve-out): a NON-anchor (updateauth) outgoing tx's dry-run
# log is plain, non-JSON text (as `proton transaction:push --dry-run`
# actually emits for a rotation tx, per docs/ANCHOR_ACCOUNT_KEY_ROTATION.md
# Phase 2 step 1) — gate 4's JSON-validity/memo_prefix/target_chain checks
# must NOT apply here (only file-exists/non-empty does), so this reaches
# gate 3 exactly like the "updateauth ... same-action ... pass" case above,
# despite the dry-run log being deliberately non-JSON.
printf '{"chain":"mainnet-a"}' > "$TEST_TOKEN"
run_case_grep "gate 4: mainnet, non-anchor (updateauth) outgoing + non-JSON dry-run log → pass (I5 carve-out, reaches gate 3, exit 4)" 4 \
	"gate 3" \
	--tx="$TEST_TX_UPDATEAUTH" \
	--chain=mainnet-a \
	--testnet-tx-id="$UPDATEAUTH_SAME_TXID" \
	--dry-run-log="$TEST_DRY_LOG_NONJSON" \
	--non-interactive

# ---- keystore guard (§3.5): the guard runs before the first keystore use ----
# The wrapper uses jq long before its guard, so a run with HOME = the login
# home cannot go through tests/lib/real-home-fence.sh (its jq trap stops the
# run first), and outside the fence a mutant without the guard would go on to
# gate 3 under the real login home. So the wrapper is never run with the login
# home (2026-11-27, L7c): this is a SOURCE check that the top-level guard call
# comes before the first proton command and the first line that reads under
# $HOME (proton-cli.json), functions counted where they are called
# (tests/lib/guard-order.sh). The guard's own refusal of the login home is run
# inside the fence by tests/keystore-guard (1b).
# shellcheck source=tests/lib/guard-order.sh
. "$REPO_ROOT/tests/lib/guard-order.sh"
GUARD_ORDER="$(guard_order_lines "$SOURCE_WRAPPER")"; GUARD_ORDER_RC=$?
GUARD_LINE="${GUARD_ORDER%% *}"; FIRST_USE_LINE="${GUARD_ORDER##* }"
if [ "$GUARD_ORDER_RC" -eq 0 ] && [ "$GUARD_LINE" -lt "$FIRST_USE_LINE" ]; then
	t_pass "$(printf '%-70s (guard line %s < first use line %s)' "keystore guard: called before the first proton / \$HOME use" "$GUARD_LINE" "$FIRST_USE_LINE")"
else
	t_fail "$(printf '%-70s' "keystore guard: called before the first proton / \$HOME use")" "$GUARD_ORDER"
fi

# ---- keystore guard (§3.5): pass through when $HOME is a project fixture ----
# Reset the token to a bare/legacy (unbound, empty-content) state first: the
# gate 1/gate 4 shape-binding block above left it CONTENT-bound to
# "mainnet-a" (R16 gate 2b), which would otherwise make gate 2b itself refuse
# this testnet-chain case before it reaches the guard and gate 3.
: > "$TEST_TOKEN"
# HOME is already scoped to $TEST_HOME (a throwaway temp dir, standing in for
# a real ~/.config/metal.freedom-yield.com/key/testnet) for the whole suite (see the export near
# the top of this file). This case shows that explicitly: the guard does
# NOT fire, and execution proceeds to gate 3, where the hermetic proton stub
# (testnet chain_id) matches the default expected testnet chain_id → the
# broadcast then reaches the interactive confirmation prompt, which aborts
# immediately on EOF stdin (run_case redirects `</dev/null`) → exit 5.
# This proves pass-through without needing a real proton/network broadcast.
touch "$TEST_TOKEN"
run_case "keystore guard: HOME=project fixture dir → passes (reaches gate 3+confirm, exit 5)" 5 \
	--tx="$TEST_TX_VALID" --chain=testnet-a

# ---- gate 3 (chain identity) failure path (exit 4) ----
# Force a chain_id mismatch: the proton stub's chain:info answers a bogus
# chain_id (STUB_CHAIN_ID) while the expected testnet chain_id stays the
# profile's real one. This exercises the identity comparison itself and
# refuses BEFORE any broadcast (exit 4, before the pre-broadcast audit log).
# Reworked 2026-09-30: the previous FYD_TESTNET_CHAIN_ID override is now
# confirm-only and refused before any gate, so it no longer reached gate 3;
# the stderr assertion pins this to gate 3's own mismatch message.
touch "$TEST_TOKEN"
export STUB_CHAIN_ID="ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff"
run_case_grep "gate 3: testnet, chain_id mismatch → refuse (exit 4)" 4 \
	"ERROR (gate 3): chain_id mismatch" \
	--tx="$TEST_TX_VALID" --chain=testnet-a --non-interactive
unset STUB_CHAIN_ID

# ---- R16: gate 2b (operator token CONTENT binding) ----
# Freshness alone used to be sufficient (gate 2 above) — a token
# touched/bound for testnet could otherwise silently authorize an unrelated
# mainnet broadcast within the same TTL window. These cases exercise the
# chain-binding and tx-content-binding checks directly.
#
# The mainnet-path cases need gate 1 (--testnet-tx-id resolution) to PASS
# first, since gate 1 runs before gate 2/2b in the wrapper. R16_RESOLVABLE_TXID
# (set up alongside the hermetic curl stub near the top of this file) is a
# sentinel id our stub curl resolves deterministically offline, distinct
# from the pre-existing "unresolvable" all-zeros fixture above.
if command -v sha256sum >/dev/null 2>&1; then
	TEST_TX_VALID_SHA256="$(jq -c . "$TEST_TX_VALID" | sha256sum | awk '{print $1}')"
else
	TEST_TX_VALID_SHA256="$(jq -c . "$TEST_TX_VALID" | shasum -a 256 | awk '{print $1}')"
fi

# Mismatched chain binding: token bound to testnet-a, broadcast targets
# mainnet-a → refuse at gate 2b (exit 3), BEFORE gate 3 is ever reached.
# This is the exact scenario R16 exists to close: a testnet-bound token
# must not be able to authorize a mainnet broadcast.
printf '{"chain":"testnet-a"}' > "$TEST_TOKEN"
run_case "gate 2b: mainnet, token bound to testnet-a → refuse (exit 3)" 3 \
	--tx="$TEST_TX_VALID" \
	--chain=mainnet-a \
	--testnet-tx-id="$R16_RESOLVABLE_TXID" \
	--dry-run-log="$TEST_DRY_LOG" \
	--non-interactive

# Legacy/unbound token (bare touch — no JSON content): mainnet refuses
# unconditionally, fail-closed. (Testnet keeps accepting this for backward
# compatibility — already proven by the "gate 3: testnet, chain_id
# mismatch" case above, which uses a bare-touched token and still reaches
# gate 3, not gate 2.)
: > "$TEST_TOKEN"
touch "$TEST_TOKEN"
run_case "gate 2b: mainnet, legacy/unbound token → refuse (exit 3, fail-closed)" 3 \
	--tx="$TEST_TX_VALID" \
	--chain=mainnet-a \
	--testnet-tx-id="$R16_RESOLVABLE_TXID" \
	--dry-run-log="$TEST_DRY_LOG" \
	--non-interactive

# Correctly-bound token (chain=mainnet-a, matching --chain=mainnet-a): gate
# 2b passes and processing reaches gate 3, where the hermetic proton stub
# (which always answers with the TESTNET chain_id) deterministically
# mismatches the MAINNET expected chain_id → exit 4. This proves the token
# was accepted through gate 2b — a correctly-bound token still authorizes,
# as far as this hermetic suite can observe without a live proton/network
# (full success is covered by the testnet E2E rehearsal, T-I-20260701).
printf '{"chain":"mainnet-a"}' > "$TEST_TOKEN"
run_case "gate 2b: mainnet, token correctly bound to mainnet-a → passes (reaches gate 3, exit 4)" 4 \
	--tx="$TEST_TX_VALID" \
	--chain=mainnet-a \
	--testnet-tx-id="$R16_RESOLVABLE_TXID" \
	--dry-run-log="$TEST_DRY_LOG" \
	--non-interactive

# tx_sha256 binding (stronger, optional layer): chain matches but the bound
# tx_sha256 does not match the actual --tx content → refuse (exit 3).
printf '{"chain":"testnet-a","tx_sha256":"%s"}' "0000000000000000000000000000000000000000000000000000000000000000" > "$TEST_TOKEN"
run_case "gate 2b: testnet, tx_sha256 bound but mismatched → refuse (exit 3)" 3 \
	--tx="$TEST_TX_VALID" --chain=testnet-a --non-interactive

# tx_sha256 binding: chain AND tx_sha256 both match → gate 2b passes,
# reaches gate 3 (exit 4 via the same bogus STUB_CHAIN_ID answer used in the
# "gate 3: testnet, chain_id mismatch" case above). The stderr assertion
# proves the refusal came from gate 3's chain_id comparison — i.e. the run
# got PAST gate 2b — not from any earlier exit-4 path.
export STUB_CHAIN_ID="ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff"
printf '{"chain":"testnet-a","tx_sha256":"%s"}' "$TEST_TX_VALID_SHA256" > "$TEST_TOKEN"
run_case_grep "gate 2b: testnet, chain+tx_sha256 correctly bound → passes (reaches gate 3, exit 4)" 4 \
	"ERROR (gate 3): chain_id mismatch" \
	--tx="$TEST_TX_VALID" --chain=testnet-a --non-interactive
unset STUB_CHAIN_ID

# ---- audit log: no line written on gate refusal (pre-log happens only after gates pass) ----
if [ ! -s "$TEST_AUDIT" ]; then
	t_pass "$(printf '%-70s (empty)' "audit log: no lines on gate refusal")"
else
	t_fail "$(printf '%-70s (unexpected content: %d bytes)' "audit log: no lines on gate refusal" "$(wc -c < "$TEST_AUDIT")")"
fi

# ---- audit log FALLBACK path (§3.5 follow-up): resolves against the LOGIN
# home, not a keystore-scoped $HOME ----
# bin/safe-broadcast computes AUDIT_LOG_FALLBACK via fyd_login_home()
# (scripts/lib/require-keystore-home.sh) rather than reading $HOME
# directly, so that a §3.5-compliant
# HOME=~/.config/metal.freedom-yield.com/key/{mainnet,testnet} invocation
# does not relocate the fallback audit log into the keystore dir and split it
# from the canonical ~/.config/metal.freedom-yield.com/backup/.fyd-broadcast-audit.log
# history. The block is READ FROM bin/safe-broadcast itself (from the
# _AUDIT_LOG_LOGIN_HOME= line to the closing fi) and run in a fresh subshell
# with HOME scoped to a throwaway keystore fixture dir, so a change to the
# wrapper's own expression is what this measures. Two shapes: the login home
# resolves (→ <login home>/${FYD_BROADCAST_AUDIT_LOG_REL}), and it does not
# (→ /tmp/${FYD_BROADCAST_AUDIT_LOG_BASENAME}, never /tmp/.config/...). This
# never invokes proton, writes no file, and does not touch the real login home
# directory; it only checks the computed PATH STRING.
# shellcheck source=scripts/lib/operator-paths.sh
. "${REPO_ROOT}/scripts/lib/operator-paths.sh"
FALLBACK_BLOCK="$(sed -n '/^_AUDIT_LOG_LOGIN_HOME=/,/^fi$/p' "${REPO_ROOT}/bin/safe-broadcast")"
case "$FALLBACK_BLOCK" in
	*AUDIT_LOG_FALLBACK=*) t_pass "$(printf '%-70s' "audit log fallback: block found in bin/safe-broadcast")" ;;
	*) t_fail "$(printf '%-70s' "audit log fallback: block found in bin/safe-broadcast")" ;;
esac
# sb_probe_fallback <login-home-override|-> — prints the wrapper's fallback.
sb_probe_fallback() {
	local probe resolved
	probe="$(mktemp "${TMPDIR:-/tmp}/safe-bcast-fallback-probe.XXXXXX")"
	{
		printf '. "%s"\n' "${REPO_ROOT}/scripts/lib/require-keystore-home.sh"
		[ "$1" = "-" ] || printf 'fyd_login_home() { printf "%%s" "%s"; }\n' "$1"
		printf '%s\n' "$FALLBACK_BLOCK"
		printf 'printf "%%s" "$AUDIT_LOG_FALLBACK"\n'
	} > "$probe"
	resolved="$(HOME="$TEST_HOME" bash "$probe")"
	rm -f "$probe"
	printf '%s' "$resolved"
}
if [ -n "$LOGIN_HOME" ]; then
	RESOLVED_FALLBACK="$(sb_probe_fallback -)"
	# <login home>/<definition>, compared in two halves (the login home is never
	# joined to a definition name in a test: tests/operator-paths P11) plus the
	# length, so the two halves together are an exact match.
	FALLBACK_HEAD_OK=0; FALLBACK_TAIL_OK=0
	case "$RESOLVED_FALLBACK" in "$LOGIN_HOME"/*) FALLBACK_HEAD_OK=1 ;; esac
	case "$RESOLVED_FALLBACK" in */"$FYD_BROADCAST_AUDIT_LOG_REL") FALLBACK_TAIL_OK=1 ;; esac
	FALLBACK_HEAD_LEN="${#LOGIN_HOME}"
	FALLBACK_TAIL_LEN="${#FYD_BROADCAST_AUDIT_LOG_REL}"
	if [ "$FALLBACK_HEAD_OK" -eq 1 ] && [ "$FALLBACK_TAIL_OK" -eq 1 ] \
	   && [ "${#RESOLVED_FALLBACK}" -eq $((FALLBACK_HEAD_LEN + 1 + FALLBACK_TAIL_LEN)) ]; then
		t_pass "$(printf '%-70s' "audit log fallback: HOME=keystore fixture → resolves under LOGIN home")"
	else
		t_fail "$(printf '%-70s (head=%s tail=%s)' "audit log fallback: HOME=keystore fixture → resolves under LOGIN home" "$FALLBACK_HEAD_OK" "$FALLBACK_TAIL_OK")"
	fi
	case "$RESOLVED_FALLBACK" in
		"$TEST_HOME"/*)
			t_fail "$(printf '%-70s (resolved under keystore fixture: %s)' "audit log fallback: does NOT relocate into the keystore dir" "$RESOLVED_FALLBACK")"
			;;
		*)
			t_pass "$(printf '%-70s' "audit log fallback: does NOT relocate into the keystore dir")"
			;;
	esac
else
	printf 'SKIP  %-70s (login home not resolvable in this environment)\n' "audit log fallback: HOME=keystore fixture → resolves under LOGIN home"
	printf 'SKIP  %-70s (login home not resolvable in this environment)\n' "audit log fallback: does NOT relocate into the keystore dir"
fi
RESOLVED_TMP_FALLBACK="$(sb_probe_fallback "")"
if [ "$RESOLVED_TMP_FALLBACK" = "/tmp/${FYD_BROADCAST_AUDIT_LOG_BASENAME}" ]; then
	t_pass "$(printf '%-70s (%s)' "audit log fallback: no login home → /tmp/<basename>" "$RESOLVED_TMP_FALLBACK")"
else
	t_fail "$(printf '%-70s (got [%s], expected [%s])' "audit log fallback: no login home → /tmp/<basename>" "$RESOLVED_TMP_FALLBACK" "/tmp/${FYD_BROADCAST_AUDIT_LOG_BASENAME}")"
fi

# ---- Summary ----
echo
echo "----------------------------------------"
t_summary safe-broadcast || true
if [ "$FAIL" -gt 0 ]; then
	echo "RESULT: FAIL"
	exit 1
fi
echo "RESULT: PASS"
exit 0
