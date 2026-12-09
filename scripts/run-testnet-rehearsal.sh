#!/usr/bin/env bash
# run-testnet-rehearsal.sh — T-I-20260701 operator installer.
#
# CHAIN: testnet-a (proton-test). This script DOES broadcast a
#        4-action pack to XPR testnet after all pre-checks pass.
# PRIME_DIRECTIVE: TESTNET-FIRST — this script is the mandatory
#                  testnet-first execution per Constitution §3.4
#                  BEFORE any mainnet anchor broadcast. Its
#                  successful tx_id becomes the --testnet-tx-id
#                  input for the mainnet gate 1.
#
# Runs the full anchor pipeline against XPR testnet, using the
# operator-local rehearsal config (~/.config/metal.freedom-yield.com/key/rehearsal)
# with actor read from that config's xpr-account file (rehearsal
# convention: the rehearsal anchor account), sink = the rehearsal sink account
# (anchor-sink in the same config dir), chain=proton-test.
#
# Prerequisites (checked by this script; failed check → exit >0):
#   - proton-cli installed on this host (Mac local, not the validator host)
#   - node (Node.js) on PATH — used for public-key format verification
#     (scripts/lib/eosio-pubkey-raw-hex.js). Already a transitive
#     prerequisite of proton-cli itself (an npm package), so this adds no
#     new install step in practice.
#   - The CURRENT on-chain <account>@anchor public key present in the
#     proton keystore. This is verified dynamically against the live
#     testnet chain (step 3 below) — NOT against a hardcoded pin, so it
#     stays correct across future key rotations without a script edit.
#   - Rehearsal config dir at ~/.config/metal.freedom-yield.com/key/rehearsal
#   - jq + curl + sha256sum/shasum in PATH
#   - timeout(1) (GNU coreutils) in PATH — bounds the locked-keystore probes
#     in steps 3/10 and 4/10.
#
# Prerequisites the OPERATOR provides interactively:
#   - `HOME=~/.config/metal.freedom-yield.com/key/testnet proton key:unlock` — proton-cli keystore
#     must be unlocked BEFORE running this script (and this script itself
#     must be invoked with the same HOME=~/.config/metal.freedom-yield.com/key/testnet prefix, per
#     Constitution §3.5). Non-interactive shells (this script) cannot
#     unlock; a locked keystore causes proton to hang indefinitely (see
#     reference_proton_cli_keystore_lock_quirk). Both step 3/10 and step
#     4/10 detect that state and exit 2 with the unlock instruction — they
#     never report it as "the key was never imported".
#   - Broadcast authorization: this script auto-creates the
#     token file in the 700 transition work dir under the LOGIN home
#     (<login home>/${FYD_BROADCAST_TOKEN_REL}, written 600; 5-minute TTL;
#     FYD_BROADCAST_TOKEN_FILE replaces the path and skips the work dir, for
#     tests only), bound to chain=testnet-a
#     and the exact composed tx (tx_sha256) per R16, so bin/safe-broadcast
#     admits the invocation. The token is mechanics, not authorization:
#     the per-invocation authorization is the operator's explicit chat
#     instruction for this one run, given BEFORE it starts (the AI on the
#     Mac starts it once per instruction; an unlock alone is not one).
#     Operator decision 2026-10-07; canon = docs/CYCLE_GATE.md actor section.
#
# Usage:
#   HOME=~/.config/metal.freedom-yield.com/key/testnet bash scripts/run-testnet-rehearsal.sh \
#       [--source=<path>] [--allow-fixture] [--expect-cycle=<N>] \
#       [--allow-existing-cycle-anchor]
#
# Options:
#   --source=<path>     Anchor-source JSON to inscribe. Default: the
#                       canonical public/api/anchor-source.json (current
#                       cycle's real hashes). Also settable via the
#                       ANCHOR_SOURCE_OVERRIDE env var (same precedence,
#                       --source= wins if both given).
#   --allow-fixture     Required, IN ADDITION to a --source=/
#                       ANCHOR_SOURCE_OVERRIDE pointing at
#                       anchor-source.substantive.json or
#                       anchor-source.example.json. These fixtures hold
#                       stale/placeholder data (never updated after their
#                       original cycle) and are refused otherwise — see
#                       step 1/10 below. Schema-shape testing ONLY; never
#                       valid PRIME DIRECTIVE gate-1 evidence. A warning
#                       (not fatal) is printed if this flag is given but
#                       the selected source is not actually a fixture.
#   --expect-cycle=<N>  MANDATORY for a real (day-of) rehearsal per
#                       docs/PHASE_ALPHA_TESTNET_DRY_RUN.md: fails closed
#                       (step 1/10) if the selected anchor-source's
#                       cycle_number_observed != N. A testnet rehearsal is
#                       only valid gate-1 evidence for a mainnet broadcast
#                       targeting the SAME cycle — the hardened mainnet
#                       gate 1 refuses cross-cycle evidence (e.g. a
#                       fya1c3 rehearsal cannot authorize a fya1c4
#                       broadcast). Omitting this flag does not block the
#                       run (useful for exploratory/schema-shape runs) but
#                       prints a non-fatal reminder, since an unverified
#                       cycle number is not real gate-1 evidence either.
#   --allow-existing-cycle-anchor
#                       Testnet only, no value. Passed once, as the last
#                       argument, to bin/safe-broadcast, which then does not
#                       refuse a cycle whose anchor is already on the testnet
#                       (use it to rehearse a cycle that was rehearsed before),
#                       and passes a scan that ran dry without a floor (the
#                       testnet history holds no entry of the actor) with a
#                       WARNING. Without it neither is allowed.
#
# Exit codes:
#   0  the rehearsal completed and printed the sentinel line
#   1  a pre-check or usage error, the broadcast helper refused or the chain
#      rejected the transaction (nothing landed), or a step after the
#      broadcast (8-9/10) failed - read the FAIL line
#   2  the project testnet keystore is locked (the unlock probe failed)
#   8  keystore guard failed: HOME is not the project testnet keystore
#   9  OUTCOME UNKNOWN: the testnet push MAY have landed (the helper exited 9
#      or 10, or with an unlisted code such as an interrupt, or it exited 0
#      without exactly one 64-hex tx id on its stdout). Do not re-run until
#      the expiration printed above is irreversibly past
#   10  ALREADY INSCRIBED on testnet: this cycle's anchor, or a later one, is
#      already on the testnet (the helper exited 11). Re-run with
#      --allow-existing-cycle-anchor only when this cycle was already
#      rehearsed
#   11  NOT SENT: the absence of this cycle cannot be proven on the testnet,
#      or an earlier attempt for this memo prefix may still land (the helper
#      exited 12 or 13). Wait, then re-run
#
# What it does:
#   1.  Resolve + print the anchor-source file that will be inscribed
#       (path, cycle_number_observed, computed_at, derived memo prefix);
#       refuse a fixture file unless --allow-fixture was given; refuse
#       (fail-closed) if --expect-cycle=<N> was given and does not match.
#   2.  Verify rehearsal config dir + read the actor account name.
#   3.  Fetch the CURRENT on-chain <account>@anchor public key via
#       read-only testnet RPC get_account, and verify it is present in
#       the local proton keystore (format-normalized comparison — see
#       scripts/lib/eosio-pubkey-raw-hex.js). Fail-closed if the RPC is
#       unreachable or the response is malformed. A locked keystore is
#       detected here (key:list non-zero / timed out) and exits 2 with the
#       unlock instruction, NOT the "key must be imported" diagnosis.
#   4.  proton chain:set <testnet profile network> + chain:info respond;
#       then the PRE-BROADCAST HISTORY REACHABILITY CHECK
#       (scripts/check-anchor-history-reachable.sh --chain=testnet-a
#       --rpc=$TESTNET_RPC, liveness mode for the rehearsal actor): step 9's
#       receipt verification runs AFTER the irreversible testnet broadcast,
#       so a history outage — or an XPR_TESTNET_RPC that is not EXACTLY one
#       of the testnet profile's history_bases, which the receipt refuses —
#       must stop the run HERE, before anything is signed (plan P3). Then
#       verify unlock state (proton-cli account read must succeed without
#       hang; timeout applied).
#   5.  Compose 4-action tx JSON via sign-anchor-event.sh --dry-run,
#       save to a tmpfile.
#   6.  Create broadcast token (in the 700 transition work dir, or the path in
#       FYD_BROADCAST_TOKEN_FILE; TTL 5 min, chain+tx-bound per R16). A work dir
#       that is not a 700 dir of ours stops the run here (exit 1, nothing sent).
#   7.  Invoke bin/safe-broadcast --chain=testnet-a with the composed tx.
#   8.  Reassemble the sign-anchor-event JSON shape for receipt input.
#   9.  Extract tx_id, fetch tx from testnet Hyperion, run the
#       gen-anchor-receipt 7-gate verify chain.
#   10. Emit a "TESTNET REHEARSAL COMPLETE testnet_tx_id=<64hex>" line
#       that operator copy-pastes back to the AI session.

set -u

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib/require-keystore-home.sh
. "${REPO_ROOT}/scripts/lib/require-keystore-home.sh"
# shellcheck source=scripts/lib/transition-work-dir.sh
. "${REPO_ROOT}/scripts/lib/transition-work-dir.sh"

# §3.5 follow-up (Task D): this script's rehearsal config dir, dry-run log,
# and receipt file are operator-local paths that have nothing to do with
# the proton-cli keystore. They must keep resolving under the login home
# even when this script is (correctly, per §3.5) invoked with
# HOME=~/.config/metal.freedom-yield.com/key/testnet — otherwise they'd silently relocate into
# the keystore dir and break (e.g. step 2's config-file check). Resolve
# them from LOGIN_HOME (via the shared fyd_login_home helper), not $HOME.
LOGIN_HOME="$(fyd_login_home)"
# Defensive fallback only: per fyd_login_home()'s header comment
# (scripts/lib/require-keystore-home.sh), a failed `id -un` resolves to
# bash's own tilde-expansion of the current $HOME rather than an empty
# string, so this line is not reachable in practice. Kept in case that
# resolution behavior ever changes.
[ -n "$LOGIN_HOME" ] || LOGIN_HOME="$HOME"
REHEARSAL_CFG="${LOGIN_HOME}/${FYD_REHEARSAL_CONFIG_REL}"

# ---- anchor-source selection (arg parse only here; validated + printed in
# step 1/10 below, which is where the fixture gate lives) ----
# Pick order (highest to lowest):
#   1. --source=<path> arg
#   2. ANCHOR_SOURCE_OVERRIDE env
#   3. public/api/anchor-source.json  ← canonical, default (current cycle)
# anchor-source.substantive.json and anchor-source.example.json are NEVER
# auto-selected (they were, until 2026-07-31 — the substantive file is a
# cycle-2 fixture frozen since 2026-07-01 and was silently inscribing stale
# data whenever the canonical file happened to be absent). Either fixture
# may still be chosen explicitly via --source=/ANCHOR_SOURCE_OVERRIDE, but
# ONLY together with --allow-fixture (step 1/10 refuses otherwise).
ANCHOR_SOURCE_ARG=""
ALLOW_FIXTURE=0
EXPECT_CYCLE=""
# The testnet-only override of bin/safe-broadcast's check A. The flag's text lives
# here only (argument parsing, the wrapper call and the messages read this name).
ALLOW_EXISTING_FLAG="--allow-existing-cycle-anchor"
ALLOW_EXISTING=0
for arg in "$@"; do
	case "$arg" in
		--source=*)         ANCHOR_SOURCE_ARG="${arg#--source=}" ;;
		--allow-fixture)    ALLOW_FIXTURE=1 ;;
		--expect-cycle=*)   EXPECT_CYCLE="${arg#--expect-cycle=}" ;;
		"$ALLOW_EXISTING_FLAG") ALLOW_EXISTING=1 ;;
		-h|--help)          sed -n '2,145p' "$0" | sed 's/^# \?//'; exit 0 ;;
		*)                  echo "ERROR: unknown arg: $arg" >&2; exit 1 ;;
	esac
done
if [ -n "$EXPECT_CYCLE" ] && ! printf '%s' "$EXPECT_CYCLE" | grep -qE '^[0-9]+$'; then
	echo "ERROR: --expect-cycle must be a non-negative integer, got: $EXPECT_CYCLE" >&2
	exit 1
fi
if [ -n "$ANCHOR_SOURCE_ARG" ]; then
	ANCHOR_SOURCE="$ANCHOR_SOURCE_ARG"
	ANCHOR_SOURCE_ORIGIN="--source="
elif [ -n "${ANCHOR_SOURCE_OVERRIDE:-}" ]; then
	ANCHOR_SOURCE="$ANCHOR_SOURCE_OVERRIDE"
	ANCHOR_SOURCE_ORIGIN="ANCHOR_SOURCE_OVERRIDE env"
else
	ANCHOR_SOURCE="${REPO_ROOT}/public/api/anchor-source.json"
	ANCHOR_SOURCE_ORIGIN="default (canonical)"
fi

# get_account (chain API — permission/key lookup) goes to TESTNET_CHAIN_RPC,
# a distinct provider/base from TESTNET_RPC (Hyperion/history API) — see
# docs/ANCHOR_ACCOUNT_KEY_ROTATION.md, which already established this
# endpoint for the same get_account use case during the 2026-07-10 key
# rotation. Both defaults, the proton-cli network name and the explorer base
# come from the TESTNET chain profile (config/a-chain-profiles.json via
# scripts/lib/a-chain-profile.sh; FYD_A_CHAIN_PROFILE_TESTNET, default
# xpr-testnet = the values these were literals of until 2026-09-30). They are
# resolved at step 3/10, after the tool checks, so a missing tool is still
# diagnosed as itself.
#   XPR_TESTNET_CHAIN_RPC  default https://<first node_host of the profile>
#   XPR_TESTNET_RPC        default <first history_base of the profile>; a
#                          custom value MUST EXACTLY equal one of the
#                          profile's history_bases — the step 4/10
#                          reachability check and the step 9/10 receipt both
#                          refuse anything else (the check refuses BEFORE
#                          the broadcast, which is the point).
DRY_RUN_LOG="${LOGIN_HOME}/${FYD_TESTNET_DRYRUN_LOG_REL}"
# The token's default place is the transition work dir (made and checked at step 6/10);
# FYD_BROADCAST_TOKEN_FILE replaces the whole path (tests).
TOKEN_FILE="${FYD_BROADCAST_TOKEN_FILE:-}"

step() { printf '\n=== step %s ===\n' "$*"; }
fail() { printf '\nFAIL: %s\n' "$*" >&2; exit 1; }

# ---- the wrapper's result: class and messages (double-inscription guard) ----
# Same table as scripts/sign-anchor-event.sh (tests pin both with the same rc list):
# 2-8 nothing was sent or the chain rejected it, 9/10 outcome unknown, 11 already
# inscribed, 12 absence cannot be proven, 13 an earlier attempt may still land.
# Only exit 0 with exactly one 64-hex line on stdout is a success; anything not in
# the table (an interrupt, a crash) is UNKNOWN: the push may have landed.
#
# rtr_wrapper_outcome_class <rc> <stdout> — prints the class word. Pure: no I/O.
# The hex digits are listed, not written as a range: a range matches full-width
# digits under this machine's UTF-8 locale.
rtr_wrapper_outcome_class() {
	local rc="$1" out="$2"
	case "$rc" in
		0)
			if [ "${#out}" -eq 64 ]; then
				case "$out" in
					*[!0123456789abcdef]*) printf 'unknown' ;;
					*) printf 'submitted' ;;
				esac
			else
				printf 'unknown'
			fi
			;;
		2|3|4|5|6|7|8) printf 'not_sent' ;;
		9|10) printf 'unknown' ;;
		11) printf 'inscribed' ;;
		12) printf 'absence_unproven' ;;
		13) printf 'attempt_live' ;;
		*) printf 'unknown' ;;
	esac
}

# rtr_report_wrapper_failure <class> <rc> — the FAIL text of a class that is not
# "nothing was sent" (that one goes through fail()). stderr only.
rtr_report_wrapper_failure() {
	local class="$1" rc="$2"
	case "$class" in
		inscribed)
			printf '\nFAIL (10): ALREADY INSCRIBED ON TESTNET (wrapper exit %s) — nothing was signed.\n' "$rc" >&2
			printf '  If this cycle was already rehearsed on testnet, re-run with %s.\n' "$ALLOW_EXISTING_FLAG" >&2 ;;
		absence_unproven)
			printf '\nFAIL (11): NOT SENT — cannot prove the cycle is absent on testnet (wrapper exit %s); wait and re-run.\n' "$rc" >&2
			printf '  When the testnet history holds no entry of the actor, %s also passes a scan that ran dry without a floor (J1 (a)).\n' "$ALLOW_EXISTING_FLAG" >&2 ;;
		attempt_live)
			printf '\nFAIL (11): NOT SENT — an earlier attempt for this memo prefix may still land (wrapper exit %s);\n' "$rc" >&2
			printf '  wait until its expiration is irreversibly past, then re-run.\n' >&2 ;;
		*)
			printf '\nFAIL (9): OUTCOME UNKNOWN — the testnet push MAY have landed (wrapper exit %s).\n' "$rc" >&2
			[ "$rc" != "0" ] || printf '  stdout is not one 64-hex tx id (an exit status of 0 alone is not a success).\n' >&2
			printf '  do not re-run 7a until the expiration printed above is irreversibly past.\n' >&2 ;;
	esac
}

# ---- §3.5 keystore separation guard (fail-closed) ----
# Must precede this script's FIRST proton invocation (step 3 below), and
# stays positioned immediately after the (proton-free, side-effect-free)
# variable setup above — i.e. before ANY step that could fail for reasons
# unrelated to keystore scoping (e.g. step 2's config-dir check).
# Exit 8 = keystore guard failed (§3.5), by convention with bin/safe-broadcast
# and scripts/sign-anchor-event.sh, which share this same check.
require_project_keystore_home "$0" || exit 8

# ---- step 1: anchor-source selection audit ----
step "1/10 anchor-source selection"
echo "  path:      $ANCHOR_SOURCE"
echo "  origin:    $ANCHOR_SOURCE_ORIGIN"
if [ ! -r "$ANCHOR_SOURCE" ]; then
	fail "anchor-source file not readable: $ANCHOR_SOURCE"
fi
SRC_BASENAME="$(basename "$ANCHOR_SOURCE")"
IS_FIXTURE=0
case "$SRC_BASENAME" in
	anchor-source.substantive.json|anchor-source.example.json)
		IS_FIXTURE=1
		if [ "$ALLOW_FIXTURE" -ne 1 ]; then
			fail "refusing fixture anchor-source '${SRC_BASENAME}' (origin: ${ANCHOR_SOURCE_ORIGIN}) without --allow-fixture. Fixtures hold stale/placeholder hashes frozen at their original cycle and are never valid PRIME DIRECTIVE gate-1 evidence. Pass --allow-fixture to explicitly opt in for schema-shape testing only."
		fi
		printf '  WARNING: using FIXTURE anchor-source (--allow-fixture given) — NOT valid gate-1 evidence.\n' >&2
		;;
esac
if [ "$ALLOW_FIXTURE" -eq 1 ] && [ "$IS_FIXTURE" -ne 1 ]; then
	printf '  WARNING: --allow-fixture was given but the selected anchor-source ("%s") is not a recognized fixture — the flag had no effect.\n' "$SRC_BASENAME" >&2
fi
echo "  basename:  $SRC_BASENAME"
SRC_SCHEMA_VER="$(jq -r '.schema_version // empty' "$ANCHOR_SOURCE")"
SRC_CYCLE_NUM="$(jq -r '.observations_branch.cycle_number_observed // empty' "$ANCHOR_SOURCE")"
SRC_COMPUTED_AT="$(jq -r '.computed_at // empty' "$ANCHOR_SOURCE")"
SRC_ID_HEX="$(jq -r '.identity_branch.operator_ed25519_pubkey_sha256_hex // empty' "$ANCHOR_SOURCE")"
SRC_MFST="$(jq -r '.artifacts_branch.public_api_manifest_root // empty' "$ANCHOR_SOURCE")"
SRC_DAG="$(jq -r '.dag_root_computed // empty' "$ANCHOR_SOURCE")"
echo "  schema_version:         $SRC_SCHEMA_VER"
echo "  cycle_number_observed:  $SRC_CYCLE_NUM"
echo "  computed_at:            $SRC_COMPUTED_AT"
if [ -n "$SRC_SCHEMA_VER" ] && [ -n "$SRC_CYCLE_NUM" ]; then
	echo "  derived memo_prefix:    fya${SRC_SCHEMA_VER}c${SRC_CYCLE_NUM}"
fi
# ---- --expect-cycle=<N> enforcement (mandatory for a real day-of
# rehearsal; see docs/PHASE_ALPHA_TESTNET_DRY_RUN.md) ----
# A testnet rehearsal is only valid PRIME DIRECTIVE gate-1 evidence for a
# mainnet broadcast targeting the SAME cycle. The hardened mainnet gate 1
# refuses cross-cycle evidence (e.g. fya1c3 evidence cannot authorize a
# fya1c4 broadcast) — so a rehearsal run against the wrong cycle's
# anchor-source would produce a tx_id that mainnet then refuses anyway,
# but only AFTER the testnet broadcast already happened. Catch the
# mismatch here instead, before anything is composed or broadcast.
if [ -n "$EXPECT_CYCLE" ]; then
	if [ "$SRC_CYCLE_NUM" != "$EXPECT_CYCLE" ]; then
		fail "anchor-source cycle_number_observed (${SRC_CYCLE_NUM:-<missing>}) does not match --expect-cycle=${EXPECT_CYCLE}. A testnet rehearsal's evidence is only valid for a mainnet broadcast targeting the SAME cycle (the hardened mainnet gate 1 refuses cross-cycle evidence). Recompose/regenerate the canonical anchor-source for cycle ${EXPECT_CYCLE} first (the rehearsal must run AFTER the day-of recompose), or pass --source=<a file whose cycle_number_observed is ${EXPECT_CYCLE}>."
	fi
	echo "  expect-cycle:           ${EXPECT_CYCLE}  (matches — OK)"
else
	printf '  NOTE: --expect-cycle=<N> not given — this run is NOT verified against any target mainnet cycle.\n' >&2
	printf '        --expect-cycle=<N> is MANDATORY for the day-of mainnet-gating rehearsal per docs/PHASE_ALPHA_TESTNET_DRY_RUN.md.\n' >&2
fi
echo "  identity pubkey:        $SRC_ID_HEX"
echo "  manifest root:          $SRC_MFST"
echo "  dag_root_computed:      $SRC_DAG"
if [ "$SRC_ID_HEX" = "0000000000000000000000000000000000000000000000000000000000000000" ] \
   || [ "$SRC_MFST" = "0000000000000000000000000000000000000000000000000000000000000000" ]; then
	printf '\n  WARNING: anchor-source has placeholder hashes (0000...).\n'
	printf '           This will inscribe placeholders on-chain.\n'
	printf '           If this is not intentional, re-run with --source=<real-source.json>.\n\n'
fi

# ---- step 2: verify rehearsal config ----
step "2/10 verify rehearsal config dir ${REHEARSAL_CFG}"
for f in xpr-account anchor-sink xpr-chain; do
	[ -r "${REHEARSAL_CFG}/${f}" ] || fail "config file missing: ${REHEARSAL_CFG}/${f}"
done
XPR_ACCOUNT="$(tr -d '\r\n\t ' < "${REHEARSAL_CFG}/xpr-account")"
[ -n "$XPR_ACCOUNT" ] || fail "config file empty: ${REHEARSAL_CFG}/xpr-account"
echo "  xpr-account: $XPR_ACCOUNT"
echo "  anchor-sink: $(cat "${REHEARSAL_CFG}/anchor-sink")"
echo "  xpr-chain:   $(cat "${REHEARSAL_CFG}/xpr-chain")"

# ---- step 3: verify the CURRENT on-chain anchor key is in the local
# keystore (chain-derived — no hardcoded pin, so this stays correct across
# future key rotations without editing this script) ----
step "3/10 verify ${XPR_ACCOUNT}@anchor key present in proton keystore (chain-derived)"
if ! command -v node >/dev/null 2>&1; then
	fail "node (Node.js) required for public-key format verification (scripts/lib/eosio-pubkey-raw-hex.js). node is already a transitive prerequisite of proton-cli itself."
fi
if ! command -v proton >/dev/null 2>&1; then
	fail "proton-cli not on PATH. This script runs on the operator's Mac (npm i -g @proton/cli), not the validator host."
fi
# timeout(1) bounds both locked-keystore probes (this step and step 4/10).
# Without it, `timeout 5 proton …` returns 127 and every probe below would
# report a misleading cause. Checked explicitly instead.
if ! command -v timeout >/dev/null 2>&1; then
	fail "timeout(1) not on PATH (GNU coreutils). It bounds the locked-keystore probes in steps 3/10 and 4/10; without it a locked keystore hangs this script indefinitely. Install coreutils, then re-run."
fi
PUBKEY_HELPER="${REPO_ROOT}/scripts/lib/eosio-pubkey-raw-hex.js"
[ -r "$PUBKEY_HELPER" ] || fail "missing helper: $PUBKEY_HELPER"

# ---- testnet chain profile (see the TESTNET_CHAIN_RPC comment above) ----
[ -r "${REPO_ROOT}/scripts/lib/a-chain-profile.sh" ] \
	|| fail "missing library: scripts/lib/a-chain-profile.sh (the checkout is incomplete — advance it)"
# shellcheck source=scripts/lib/a-chain-profile.sh
. "${REPO_ROOT}/scripts/lib/a-chain-profile.sh" || fail "cannot load scripts/lib/a-chain-profile.sh"
TESTNET_PROFILE="$(acp_profile_name testnet)" \
	|| fail "no usable testnet chain profile (see the a-chain-profile message above). Unset a stray FYD_A_CHAIN_PROFILE_TESTNET, or restore config/a-chain-profiles.json from git."
PROTON_NET="$(acp_proton_network testnet)" \
	|| fail "testnet chain profile ${TESTNET_PROFILE} has no proton_network (values not published yet) — refusing to rehearse."
TESTNET_EXPLORER="$(acp_explorer_base testnet)" \
	|| fail "testnet chain profile ${TESTNET_PROFILE} has no explorer_base — refusing to rehearse."
PROFILE_NODE_HOST="$(acp_node_hosts testnet | head -n 1)" \
	|| fail "testnet chain profile ${TESTNET_PROFILE} has no node_hosts — refusing to rehearse."
PROFILE_HISTORY_BASE="$(acp_history_bases testnet | head -n 1)" \
	|| fail "testnet chain profile ${TESTNET_PROFILE} has no history_bases — refusing to rehearse."
TESTNET_CHAIN_RPC="${XPR_TESTNET_CHAIN_RPC:-https://${PROFILE_NODE_HOST}}"
TESTNET_RPC="${XPR_TESTNET_RPC:-${PROFILE_HISTORY_BASE}}"
echo "  chain profile (testnet): ${TESTNET_PROFILE}  network=${PROTON_NET}  history=${TESTNET_RPC}"

CHAIN_RC=0
CHAIN_CURL_ERR="$(mktemp "${TMPDIR:-/tmp}/fya-testnet-curl-err.XXXXXX")"
CHAIN_ACCOUNT_JSON="$(curl -sS --max-time 15 -X POST -H 'content-type: application/json' \
	-d "$(jq -nc --arg a "$XPR_ACCOUNT" '{account_name:$a}')" \
	"${TESTNET_CHAIN_RPC}/v1/chain/get_account" 2>"$CHAIN_CURL_ERR")" || CHAIN_RC=$?
# Capture curl's own stderr (not discarded) so a fail-closed refusal here
# triages DNS/TLS/timeout distinctly instead of a bare "unreachable" —
# e.g. "Could not resolve host" vs "SSL certificate problem" vs "Operation
# timed out" are different operator actions.
CHAIN_CURL_ERR_TEXT="$(tr '\n' ' ' < "$CHAIN_CURL_ERR" 2>/dev/null)"
rm -f "$CHAIN_CURL_ERR"
if [ "$CHAIN_RC" -ne 0 ] || [ -z "$CHAIN_ACCOUNT_JSON" ]; then
	fail "testnet chain RPC unreachable: POST ${TESTNET_CHAIN_RPC}/v1/chain/get_account (account_name=${XPR_ACCOUNT}, curl rc=${CHAIN_RC}). curl stderr: ${CHAIN_CURL_ERR_TEXT:-<empty>}. Fail-closed per PRIME DIRECTIVE gate 1 — refusing to proceed without a verified current pubkey rather than guessing."
fi
if ! printf '%s' "$CHAIN_ACCOUNT_JSON" | jq -e --arg a "$XPR_ACCOUNT" \
	'.account_name == $a and (.permissions | type == "array")' >/dev/null 2>&1; then
	fail "testnet chain RPC get_account response malformed/unexpected for ${XPR_ACCOUNT}. Response (truncated): $(printf '%s' "$CHAIN_ACCOUNT_JSON" | head -c 300)"
fi
CHAIN_ANCHOR_PUBKEY="$(printf '%s' "$CHAIN_ACCOUNT_JSON" | jq -r '[.permissions[] | select(.perm_name=="anchor")][0].required_auth.keys[0].key // empty')"
if [ -z "$CHAIN_ANCHOR_PUBKEY" ]; then
	fail "testnet chain has no 'anchor' permission (with a key) on account ${XPR_ACCOUNT}; expected owner→active→anchor structure per docs/ANCHOR_ACCOUNT_KEY_ROTATION.md"
fi
echo "  chain-current ${XPR_ACCOUNT}@anchor pubkey (via ${TESTNET_CHAIN_RPC}): ${CHAIN_ANCHOR_PUBKEY:0:16}..."

CHAIN_ANCHOR_RAW=""
if ! CHAIN_ANCHOR_RAW="$(node "$PUBKEY_HELPER" "$CHAIN_ANCHOR_PUBKEY" 2>&1)"; then
	fail "could not decode chain-returned anchor pubkey '$CHAIN_ANCHOR_PUBKEY': $CHAIN_ANCHOR_RAW"
fi

# ---- locked-keystore detection (2026-07-31 day-of walkthrough audit, I3) ----
# A LOCKED keystore makes proton prompt for the passphrase; non-interactively
# it hangs until `timeout` kills it (rc 124), or exits non-zero without
# listing anything. The previous form swallowed both into `|| echo '[]'` and
# then diagnosed "the key must be imported" — sending the operator to the key
# ROTATION runbook when the actual remedy is one `key:unlock`. That
# misdiagnosis is what the audit measured on the day-of walkthrough.
#
# So: distinguish the two states. A failed/timed-out `key:list` means "unlock
# first" and exits 2 — the same code and the same remedy as step 4/10's unlock
# probe below. Only a CLEAN listing that genuinely contains no keys keeps the
# import diagnosis (and even then names unlock first, since a keyless listing
# can also be a lock artifact).
# stdin is closed so a passphrase prompt fails fast instead of burning the
# full timeout and swallowing this script's stdin.
KEYS_RC=0
KEYS_JSON="$(timeout 5 proton key:list 2>/dev/null </dev/null)" || KEYS_RC=$?
if [ "$KEYS_RC" -ne 0 ]; then
	if [ "$KEYS_RC" -eq 124 ]; then
		printf '  WARN: proton key:list timed out after 5s — the keystore is LOCKED.\n' >&2
		printf '        (A locked keystore prompts for the passphrase and hangs; see\n' >&2
		printf '         reference_proton_cli_keystore_lock_quirk.)\n' >&2
	else
		printf '  WARN: proton key:list failed (rc=%s) — a LOCKED keystore is the usual cause.\n' "$KEYS_RC" >&2
	fi
	printf '        Run in a separate terminal:  HOME=~/%s proton key:unlock\n' "$FYD_KEYSTORE_TESTNET_REL" >&2
	printf '        then re-run this script.\n' >&2
	printf '        (If it is already unlocked and this persists, the key may never have been\n' >&2
	printf '         imported into this keystore — see docs/ANCHOR_ACCOUNT_KEY_ROTATION.md.)\n' >&2
	exit 2
fi
CANDIDATES="$(printf '%s' "$KEYS_JSON" | grep -oE '(PUB_K1_|EOS)[1-9A-HJ-NP-Za-km-z]+' | sort -u || true)"
if [ -z "$CANDIDATES" ]; then
	fail "'proton key:list' succeeded but listed no public keys. First confirm the keystore is UNLOCKED (in a separate terminal: HOME=~/${FYD_KEYSTORE_TESTNET_REL} proton key:unlock) — a locked keystore can also list nothing. If it IS unlocked, the ${XPR_ACCOUNT}@anchor key was never imported into this keystore — see docs/ANCHOR_ACCOUNT_KEY_ROTATION.md and docs/PHASE_ALPHA_TESTNET_DRY_RUN.md."
fi

MATCH_FOUND=0
while IFS= read -r cand; do
	[ -n "$cand" ] || continue
	CAND_RAW="$(node "$PUBKEY_HELPER" "$cand" 2>/dev/null)" || continue
	if [ "$CAND_RAW" = "$CHAIN_ANCHOR_RAW" ]; then
		MATCH_FOUND=1
		echo "  present: ${cand:0:24}...  (matches current on-chain key)"
		break
	fi
done <<-CANDLIST
$CANDIDATES
CANDLIST

if [ "$MATCH_FOUND" -ne 1 ]; then
	fail "the CURRENT on-chain ${XPR_ACCOUNT}@anchor public key (${CHAIN_ANCHOR_PUBKEY}) was not found in the local proton-cli testnet keystore. Either it was never imported, or it was rotated on-chain since the keystore was last updated. Import the matching private key (see docs/ANCHOR_ACCOUNT_KEY_ROTATION.md) and re-run. This check reads the pubkey from the chain itself (no hardcoded pin), so it stays correct across future rotations."
fi

# ---- step 4: keystore unlock check + chain preflight ----
step "4/10 proton chain preflight + history reachability + keystore unlock"
proton chain:set "$PROTON_NET" >/dev/null 2>&1 || fail "proton chain:set ${PROTON_NET} failed"
# proton chain:info returns a pretty-printed JSON object (~22 lines).
# The prior `head -20` truncated the trailing `}` and produced a "Unfinished
# JSON term at EOF" parse error at step 3 during S9/S11 rehearsals. Capture
# the full output, chain_id-check via grep (cheap presence test) and pull
# head_block_num via jq on the full JSON.
CHAIN_INFO="$(proton chain:info 2>&1)"
if ! printf '%s' "$CHAIN_INFO" | grep -q chain_id; then
	fail "proton chain:info testnet returned unexpected output; check RPC connectivity"
fi
HEAD_BLOCK_NUM="$(printf '%s' "$CHAIN_INFO" | jq -r '.head_block_num // "unparsed"' 2>/dev/null || echo unparsed)"
echo "  chain:info OK — head_block_num=$HEAD_BLOCK_NUM"

# Pre-broadcast history reachability (plan P3). Step 9/10 resolves the
# broadcast tx from history AFTER the broadcast; if history is down, or
# TESTNET_RPC is not exactly one of the profile's history_bases, that step
# fails with the testnet tx already on-chain. The same reader code is run
# here first (scripts/lib/anchor-history-read.sh via the check), in liveness
# mode for the rehearsal actor (--ledger=/dev/null: there is no testnet
# ledger; the published one is mainnet's). Read-only. Any non-zero = stop.
HISTORY_CHECK_RC=0
bash "${REPO_ROOT}/scripts/check-anchor-history-reachable.sh" \
	--chain=testnet-a --rpc="$TESTNET_RPC" --ledger=/dev/null --actor="$XPR_ACCOUNT" \
	|| HISTORY_CHECK_RC=$?
if [ "$HISTORY_CHECK_RC" -ne 0 ]; then
	fail "pre-broadcast history reachability check failed (check-anchor-history-reachable.sh exit ${HISTORY_CHECK_RC}; its message is above). Nothing was composed, signed or broadcast. Step 9/10 would fail AFTER the broadcast for the same reason. If XPR_TESTNET_RPC is set, it must EXACTLY equal one of: $(acp_history_bases testnet | tr '\n' ' ')"
fi

# Unlock probe: try to read the same account we'll sign with.
# Fast timeout because a locked keystore hangs on any signing-adjacent op.
if ! timeout 5 proton account "$XPR_ACCOUNT" >/dev/null 2>&1; then
	printf '  WARN: proton account %s timed out; keystore may be locked.\n' "$XPR_ACCOUNT"
	printf '        Run in a separate terminal:  HOME=~/%s proton key:unlock\n' "$FYD_KEYSTORE_TESTNET_REL"
	printf '        then re-run this script.\n' >&2
	exit 2
fi
echo "  keystore appears unlocked (${XPR_ACCOUNT} account read succeeded)"

# ---- step 5: compose 4-action tx via sign-anchor-event.sh --dry-run ----
step "5/10 compose 4-action testnet tx"
TX_FILE="$(mktemp "${TMPDIR:-/tmp}/fya-testnet-tx.XXXXXX")"
trap 'rm -f "$TX_FILE"' EXIT
FY_CONFIG_DIR="${REHEARSAL_CFG}" bash "${REPO_ROOT}/scripts/sign-anchor-event.sh" \
	--chain=testnet-a \
	--anchor-source="${ANCHOR_SOURCE}" \
	--dry-run > "$DRY_RUN_LOG" 2>&1 || fail "sign-anchor-event.sh --dry-run failed"
jq '.tx' "$DRY_RUN_LOG" > "$TX_FILE" || fail "failed to extract .tx from dry-run log"
echo "  composed 4-action tx to $TX_FILE"
echo "  memo_prefix: $(jq -r .memo_prefix "$DRY_RUN_LOG")"
echo "  actor@perm:  $(jq -r '"\(.authorization.actor)@\(.authorization.permission)"' "$DRY_RUN_LOG")"
echo "  sink:        $(jq -r .sink "$DRY_RUN_LOG")"
# NOT the mainnet gate-4 material: this log records target_chain="testnet-a",
# and the hardened mainnet gate 4 refuses a --dry-run-log whose recorded
# target_chain differs from --chain. It is testnet-side evidence only (and the
# input step 8 reassembles into the receipt shape). The mainnet gate-4 log is
# produced separately on the Mac by
# scripts/preview-cycle-anchor-broadcast.sh, from the COMMITTED
# anchor-source.json — see docs/CYCLE_GATE.md step 7.
echo "  dry-run log saved: $DRY_RUN_LOG  (testnet-side evidence, target_chain=testnet-a)"
echo "    NOT mainnet gate-4 material — mainnet gate 4 refuses a testnet-a dry-run log."
echo "    The mainnet one comes from the Mac preview step (preview-cycle-anchor-broadcast.sh)."

# ---- step 6: create broadcast token ----
# R16: the token is chain- AND content-bound (not a bare `touch`), so it
# cannot be reused, within its TTL, to authorize a differently-shaped or
# differently-targeted (e.g. mainnet) broadcast. Bind it to the exact tx
# composed in step 5, using the same canonicalization bin/safe-broadcast
# uses for its own tx_sha256 (jq -c . | sha256).
step "6/10 create broadcast token (5-min TTL, chain+tx-bound per R16)"
if command -v sha256sum >/dev/null 2>&1; then
	TOKEN_TX_SHA256="$(jq -c . "$TX_FILE" | sha256sum | awk '{print $1}')"
elif command -v shasum >/dev/null 2>&1; then
	TOKEN_TX_SHA256="$(jq -c . "$TX_FILE" | shasum -a 256 | awk '{print $1}')"
else
	fail "sha256sum or shasum required to bind the broadcast token (R16)"
fi
[ -n "$TOKEN_TX_SHA256" ] || fail "failed to compute tx_sha256 for token binding"
if [ -z "$TOKEN_FILE" ]; then
	TOKEN_WORK_DIR="$(fyd_ensure_transition_work_dir)" \
		|| fail "the transition work dir is not usable (its reason is above) — no token was written, nothing was sent"
	TOKEN_FILE="${TOKEN_WORK_DIR}/${FYD_BROADCAST_TOKEN_REL##*/}"
	# a file left by an earlier run keeps its own mode when rewritten: start from none
	rm -f -- "$TOKEN_FILE" || fail "cannot remove the old token $TOKEN_FILE — nothing was sent"
fi
( umask 077 && printf '{"chain":"testnet-a","tx_sha256":"%s"}' "$TOKEN_TX_SHA256" > "$TOKEN_FILE" ) || fail "cannot create $TOKEN_FILE"
echo "  token created at $TOKEN_FILE (chain=testnet-a, tx_sha256=${TOKEN_TX_SHA256})"

# ---- step 7: invoke bin/safe-broadcast ----
step "7/10 invoke bin/safe-broadcast --chain=testnet-a --non-interactive"
# non-interactive tightens TTL to 60s but we just touched; safe.
# The wrapper's arguments are an array: the override flag is added once, last, and
# only when it was given (never by default).
BROADCAST_ARGS=(--tx="$TX_FILE" --chain=testnet-a --non-interactive)
if [ "$ALLOW_EXISTING" -eq 1 ]; then
	BROADCAST_ARGS+=("$ALLOW_EXISTING_FLAG")
	echo "  override: ${ALLOW_EXISTING_FLAG} passed to the wrapper (testnet only; a WARNING is printed when the cycle's absence is not provable)"
fi
BROADCAST_OUT="$(mktemp "${TMPDIR:-/tmp}/fya-testnet-bcast.XXXXXX")"
BROADCAST_ERR="$(mktemp "${TMPDIR:-/tmp}/fya-testnet-bcast-err.XXXXXX")"
trap 'rm -f "$TX_FILE" "$BROADCAST_OUT" "$BROADCAST_ERR"' EXIT

BROADCAST_RC=0
FY_CONFIG_DIR="${REHEARSAL_CFG}" bash "${REPO_ROOT}/bin/safe-broadcast" \
	"${BROADCAST_ARGS[@]}" \
	> "$BROADCAST_OUT" 2> "$BROADCAST_ERR" || BROADCAST_RC=$?

# The wrapper's expiration line is the date a later retry waits for: show it whatever
# the outcome. Its WARNING lines (check A could not prove the cycle) are shown below
# when the push succeeded; on every other outcome the stderr tail shows them.
grep '^expiration=' "$BROADCAST_ERR" >&2 || true

TX_ID="$(cat "$BROADCAST_OUT")"
OUTCOME_CLASS="$(rtr_wrapper_outcome_class "$BROADCAST_RC" "$TX_ID")"
if [ "$OUTCOME_CLASS" != "submitted" ]; then
	echo "safe-broadcast exit rc=$BROADCAST_RC" >&2
	echo "--- stderr (last 30 lines) ---" >&2
	tail -30 "$BROADCAST_ERR" >&2
	echo "--- stdout (last 10 lines) ---" >&2
	tail -10 "$BROADCAST_OUT" >&2
fi
case "$OUTCOME_CLASS" in
	submitted)        grep '^WARNING' "$BROADCAST_ERR" >&2 || true ;;
	not_sent)         fail "safe-broadcast refused or the chain rejected the tx — nothing landed (wrapper exit ${BROADCAST_RC})" ;;
	unknown)          rtr_report_wrapper_failure "$OUTCOME_CLASS" "$BROADCAST_RC"; exit 9 ;;
	inscribed)        rtr_report_wrapper_failure "$OUTCOME_CLASS" "$BROADCAST_RC"; exit 10 ;;
	absence_unproven) rtr_report_wrapper_failure "$OUTCOME_CLASS" "$BROADCAST_RC"; exit 11 ;;
	attempt_live)     rtr_report_wrapper_failure "$OUTCOME_CLASS" "$BROADCAST_RC"; exit 11 ;;
	*)                rtr_report_wrapper_failure unknown "$BROADCAST_RC"; exit 9 ;;
esac
echo "  BROADCAST OK  tx_id=$TX_ID"

# ---- step 8: reconstruct sign-anchor-event JSON for gen-anchor-receipt input ----
step "8/10 assemble sign-anchor-event output shape for receipt input"
SIGN_JSON="$(mktemp "${TMPDIR:-/tmp}/fya-testnet-sign.XXXXXX")"
trap 'rm -f "$TX_FILE" "$BROADCAST_OUT" "$BROADCAST_ERR" "$SIGN_JSON"' EXIT
jq --arg tx_id "$TX_ID" '
	{
		tx_id: $tx_id,
		chain: "metal-a-chain",
		network: "testnet-a",
		method: "hc_single_4_action_pack",
		schema_version: .schema_version,
		cycle_number: .cycle_number,
		memo_prefix: .memo_prefix,
		actions: [
			{branch: "identity",         memo: .composed_memos.identity,         root_hex: (.composed_memos.identity | sub("^[^:]+:"; ""))},
			{branch: "observations",     memo: .composed_memos.observations,     root_hex: (.composed_memos.observations | sub("^[^:]+:"; ""))},
			{branch: "artifacts",        memo: .composed_memos.artifacts,        root_hex: (.composed_memos.artifacts | sub("^[^:]+:"; ""))},
			{branch: "dag_root_summary", memo: .composed_memos.dag_root_summary, root_hex: (.composed_memos.dag_root_summary | sub("^[^:]+:"; ""))}
		],
		authorization: .authorization,
		sink: .sink,
		quantity: .quantity
	}
' "$DRY_RUN_LOG" > "$SIGN_JSON"

# ---- step 9: gen-anchor-receipt 7-gate verify chain ----
step "9/10 gen-anchor-receipt 7-gate verify against $TESTNET_RPC"
RECEIPT_OUT="${LOGIN_HOME}/${FYD_TESTNET_RECEIPT_REL}"
bash "${REPO_ROOT}/scripts/gen-anchor-receipt.sh" \
	--input="$SIGN_JSON" \
	--anchor-source="$ANCHOR_SOURCE" \
	--out="$RECEIPT_OUT" \
	--rpc="$TESTNET_RPC" \
	--trigger=manual \
	--prev-anchor-tx-id=null \
	|| fail "gen-anchor-receipt.sh failed"
echo "  7-gate PASS, receipt saved: $RECEIPT_OUT"

# ---- step 10: emit sentinel line for AI copy-paste ----
step "10/10 rehearsal complete"
cat <<EOF

=========================================================
TESTNET REHEARSAL COMPLETE — copy the line below back to the AI session:

    TESTNET REHEARSAL COMPLETE testnet_tx_id=${TX_ID}

Details for the record:
  chain:               testnet-a (${PROTON_NET}, profile ${TESTNET_PROFILE})
  actor:               $(jq -r .authorization.actor "$DRY_RUN_LOG")
  sink:                $(jq -r .sink "$DRY_RUN_LOG")
  memo prefix:         $(jq -r .memo_prefix "$DRY_RUN_LOG")
  anchor-source:       $ANCHOR_SOURCE
  4 memos inscribed:
    [1/id]  $(jq -r .composed_memos.identity        "$DRY_RUN_LOG")
    [2/ob]  $(jq -r .composed_memos.observations    "$DRY_RUN_LOG")
    [3/ar]  $(jq -r .composed_memos.artifacts       "$DRY_RUN_LOG")
    [4/dag] $(jq -r .composed_memos.dag_root_summary "$DRY_RUN_LOG")
  dry-run log:         $DRY_RUN_LOG  (testnet-side only — not mainnet gate-4 material)
  receipt:             $RECEIPT_OUT
  explorer URL:        ${TESTNET_EXPLORER}/${TX_ID}

Next: paste the sentinel line to the AI session. AI will use it as the
--testnet-tx-id argument for the next mainnet cycle-transition anchor
broadcast in bin/safe-broadcast (and record it in memory as PRIME
DIRECTIVE gate-1 evidence).
=========================================================
EOF
exit 0
