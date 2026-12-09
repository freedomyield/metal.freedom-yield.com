#!/usr/bin/env bash
# sign-anchor-event.sh — HC-single 4-action pack anchor broadcaster.
#
# CHAIN: default testnet-a (via --chain=testnet-a explicit). Mainnet is
#        opt-in only per docs/CONSTITUTION.md PRIME DIRECTIVE.
# PRIME_DIRECTIVE: TESTNET-FIRST — this script MUST NOT invoke proton
#                  directly. It composes the 4-action tx JSON from
#                  /api/anchor-source.json and delegates broadcast to
#                  bin/safe-broadcast (tier-2 wrapper).
#
# 2026-07-01 rewrite: single-action "fyid1:<hash>" memo scheme replaced
# with the 4-action pack scheme (memo prefix `fya<schema>c<cycle>-*`) per
# memory/project_merkle_dag_identity_anchor_design_20260701.md. The
# `fyid1v1c*` namespace is retired due to the mainnet accident tx
# 997881e844befaf9c159c741988fe99e8ca566a52e539639ab83517b1f36100a
# (memo `fyid1v1c2-test-single`) that permanently occupies it.
#
# Authority chain:
#   ed25519 operator identity key (Mac) → /api/identity.json
#     → anchor-source.json (dag_root_computed + 3 branch roots)
#       → <anchor-account>@anchor (validator host, K1 via proton-cli)
#         → bin/safe-broadcast (tier-2 gate)
#           → proton transaction:push (4 eosio.token::transfer actions)
#             → on-chain: 4 rows with memos fya<S>c<N>-{id,ob,ar}:<hex>
#                         + fya<S>c<N>:<dag_root_hex>
#               → /api/anchor-receipt.json (produced by gen-anchor-receipt.sh)
#
# Constitution alignment:
#   - §2 #1 validator health: no blocking I/O against metalgo.
#   - §3.3 operational: anchor key never printed / logged / echoed;
#     proton-cli keystore holds the working copy (config §B4).
#   - §3.4 PRIME DIRECTIVE: broadcast goes through bin/safe-broadcast
#     which enforces all 4 gates. Direct `proton transaction:push`
#     invocation is banned; if attempted, tier-1 broadcast-guard.sh
#     blocks it and this script exits non-zero.
#   - §5: ships in scripts/ for validator-host execution; deployment
#     to the validator host is operator-approved.
#
# Exit codes:
#   0  success — JSON receipt fragment on stdout
#   1  usage error
#   2  anchor-source.json missing / invalid / dag_root mismatch
#   3  config file missing (xpr-account / anchor-sink)
#   4  bin/safe-broadcast missing or non-executable
#   5  nothing was sent, or the chain rejected the transaction so nothing
#      landed (the broadcast helper exited 2 to 8). A retry needs a new
#      per-invocation authorization and a new token
#   6  receipt shape assembly failed
#   7  signing host lacks the proton CLI (broadcast runs only on the operator's Mac)
#   8  keystore guard failed — $HOME resolves to the default (shared)
#      proton-cli keystore; refused per docs/CONSTITUTION.md §3.5
#   9  OUTCOME UNKNOWN: the broadcast MAY have landed (the helper exited 9
#      or 10, or with an unlisted code such as an interrupt, or it exited 0
#      without exactly one 64-hex tx id on its stdout). Do NOT re-authorize
#      or re-run until the last irreversible block time is past the
#      expiration the helper printed, and the read-only absence checker passes.
#      stdout stays empty. When the helper exited 9 with exactly one 64-hex tx
#      id on its stdout (a tx id exists but the chain history did not confirm
#      it), the receipt fragment is written to the --output file ONLY, never to
#      stdout, and stderr says "UNCONFIRMED fragment written: <path> tx_id=<id>
#      — unit 8 decides". That file is not a success: the chain may not hold
#      the tx, and unit 8 (the step 8 check against the chain) decides
#   10  ALREADY INSCRIBED: this cycle's anchor, or a later one, is already on
#      chain and nothing was signed (the helper exited 11). Stop the day's
#      inscription and reconcile at step 8
#   11  NOT SENT: the absence of this cycle cannot be proven, or an earlier
#      attempt for this memo prefix may still land (the helper exited 12 or
#      13). Wait, then re-run with a new authorization and a new token
#
# Usage:
#   sign-anchor-event.sh --chain=<testnet-a|mainnet-a>
#                        [--anchor-source=<path>]
#                        [--testnet-tx-id=<64hex>]
#                        [--dry-run-log=<file>]
#                        [--non-interactive]
#                        [--output=<file>]
#
# Required:
#   --chain=<testnet-a|mainnet-a>   Target chain, mandatory.
#
# Optional:
#   --anchor-source=<path>          Default: public/api/anchor-source.json
#   --testnet-tx-id=<64hex>         Passed through to safe-broadcast (mainnet only).
#   --dry-run-log=<file>            Passed through to safe-broadcast (mainnet only).
#   --non-interactive               Passed through to safe-broadcast.
#   --dry-run                       Compose + emit tx JSON to stdout only.
#                                   DOES NOT invoke safe-broadcast, so requires
#                                   no operator token. Use for schema tests and
#                                   for producing the --dry-run-log input to
#                                   mainnet safe-broadcast.
#   --output=<file>                 Also write the JSON fragment emitted on
#                                   stdout (the --dry-run compose OR the live
#                                   receipt fragment) to this file. Applied by
#                                   DEFAULT even without this flag — default
#                                   path: <dir>/fya-<testnet|mainnet>-sign-output.json
#                                   where <dir> is $FY_SIGN_OUTPUT_DIR when set, else the
#                                   transition work dir under the LOGIN home
#                                   (scripts/lib/transition-work-dir.sh; made 700 here
#                                   before the first write, and not used when it is not
#                                   ours / not 700 / a symlink). Deliberately NOT under
#                                   $HOME: at real invocation time $HOME is the
#                                   proton-cli keystore home, not a scratch dir — see
#                                   docs/CONSTITUTION.md §3.5. The file is written 600.
#                                   A write failure here (or an unusable work dir) is a
#                                   WARNING on stderr only; it never turns a
#                                   successful compose or successful
#                                   broadcast into a failure exit code —
#                                   stdout remains authoritative.
#
# Env vars:
#   FY_SIGN_OUTPUT_DIR   Directory the --output default path is composed
#                        under (default: the transition work dir under the
#                        login home). Tests MUST override this to a temp dir
#                        — the real default path is a live operator artifact
#                        (the last-signed fragment), not a throwaway file; a
#                        hermetic test suite must never read, write, or rm
#                        the real default path. An override dir is used as
#                        given (never made or checked here). Ignored entirely
#                        when --output=<file> is given explicitly.
#
# Config files (validator-host convention, /etc/freedom-yield/):
#   xpr-account   XPR account name that holds the anchor permission.
#                 Mainnet: the anchor account (the value lives only in this config file;
#                 the public /verify/ page shows it).
#                 Testnet: rehearsal test account (see PHASE_ALPHA_TESTNET_DRY_RUN.md).
#   anchor-sink   sink account for eosio.token::transfer (BLOCK-1: != xpr-account).
#   xpr-quantity  transfer quantity in EOSIO asset form (default "0.0001 XPR").
#
# JSON receipt fragment on stdout (consumed by gen-anchor-receipt.sh in T-D):
#   {
#     "tx_id": "<64-hex>",
#     "chain": "metal-a-chain",
#     "network": "testnet-a" | "mainnet-a",
#     "method": "hc_single_4_action_pack",
#     "schema_version": <int>,
#     "cycle_number": <int>,
#     "memo_prefix": "fya<S>c<N>",
#     "actions": [
#       {"branch": "identity",         "memo": "fya<S>c<N>-id:<hex>", "root_hex": "<hex>"},
#       {"branch": "observations",     "memo": "fya<S>c<N>-ob:<hex>", "root_hex": "<hex>"},
#       {"branch": "artifacts",        "memo": "fya<S>c<N>-ar:<hex>", "root_hex": "<hex>"},
#       {"branch": "dag_root_summary", "memo": "fya<S>c<N>:<hex>",    "root_hex": "<hex>"}
#     ],
#     "authorization": {"actor": "<xpr-account>", "permission": "anchor"},
#     "sink":     "<anchor-sink>",
#     "quantity": "<xpr-quantity>"
#   }

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib/require-keystore-home.sh
. "${REPO_ROOT}/scripts/lib/require-keystore-home.sh"
# shellcheck source=scripts/lib/transition-work-dir.sh
. "${REPO_ROOT}/scripts/lib/transition-work-dir.sh"
SAFE_BROADCAST="${REPO_ROOT}/bin/safe-broadcast"

# -------- arg parsing --------
CHAIN=""
ANCHOR_SOURCE="${REPO_ROOT}/public/api/anchor-source.json"
TESTNET_TX_ID=""
DRY_RUN_LOG=""
NON_INTERACTIVE=0
DRY_RUN=0
OUTPUT_FILE=""

for arg in "$@"; do
	case "$arg" in
		--chain=*)           CHAIN="${arg#*=}" ;;
		--anchor-source=*)   ANCHOR_SOURCE="${arg#*=}" ;;
		--testnet-tx-id=*)   TESTNET_TX_ID="${arg#*=}" ;;
		--dry-run-log=*)     DRY_RUN_LOG="${arg#*=}" ;;
		--non-interactive)   NON_INTERACTIVE=1 ;;
		--dry-run)           DRY_RUN=1 ;;
		--output=*)          OUTPUT_FILE="${arg#*=}" ;;
		-h|--help)           sed -n '2,${/^#/!q;p;}' "$0" | sed -E 's/^# ?//'; exit 0 ;;  # the header: line 2 up to its first non-comment line
		*)                   echo "ERROR: unknown arg: $arg" >&2; exit 1 ;;
	esac
done

if [ -z "$CHAIN" ]; then
	echo "ERROR: --chain=<testnet-a|mainnet-a> required" >&2
	exit 1
fi
case "$CHAIN" in
	testnet-a|mainnet-a) ;;
	*) echo "ERROR: --chain must be testnet-a or mainnet-a, got: $CHAIN" >&2; exit 1 ;;
esac

# -------- output fragment file (default independent of $HOME) --------
# CHAIN is validated above to be exactly testnet-a or mainnet-a, so trimming
# the "-a" suffix deterministically yields "testnet" or "mainnet".
CHAIN_SHORT="${CHAIN%-a}"
# FY_SIGN_OUTPUT_DIR overrides the DIRECTORY the default filename is composed
# under. This exists so tests can redirect the default path to a temp dir
# instead of colliding with the operator's live artifact (the last-signed
# fragment), not disposable test scratch. Only used when --output=<file> is NOT
# given. With neither, the directory is the transition work dir under the LOGIN
# home (never $HOME: at real invocation time that is a keystore dir); it is
# resolved here (no side effect) and made/checked right before the first write
# (write_output_fragment). An unresolvable home leaves OUTPUT_FILE empty: nothing
# is written, with a WARN, like any other write failure.
OUTPUT_IN_WORK_DIR=0
if [ -z "$OUTPUT_FILE" ]; then
	if [ -n "${FY_SIGN_OUTPUT_DIR:-}" ]; then
		OUTPUT_FILE="${FY_SIGN_OUTPUT_DIR}/fya-${CHAIN_SHORT}-sign-output.json"
	else
		OUTPUT_IN_WORK_DIR=1
		if SIGN_OUTPUT_DIR="$(fyd_resolve_transition_work_dir 2>/dev/null)"; then
			OUTPUT_FILE="${SIGN_OUTPUT_DIR}/fya-${CHAIN_SHORT}-sign-output.json"
		fi
	fi
fi

# Write $2 (the JSON text already emitted to stdout by the caller) to file
# $1 as well. Never fatal: a write failure here must not turn a successful
# compose (--dry-run) or successful broadcast into a failure exit code —
# stdout is authoritative regardless. See the --output usage note above for
# why the default dir is the work dir under the login home rather than $HOME.
# In the default (work dir) mode the dir is made 700 / checked first
# (fyd_ensure_transition_work_dir): when it is not usable nothing is written. The
# file is written under umask 077 (600), and an older file is removed first so it
# cannot keep an older, wider mode (or look like today's fragment).
#
# Redirection ORDER matters here: 2>/dev/null MUST come before > "$file".
# Bash applies redirections left-to-right; if > "$file" is set up first and
# fails (e.g. the target directory doesn't exist), bash prints its own
# "No such file or directory" message to the CURRENT stderr immediately, and
# only THEN would a later 2>/dev/null take effect for the (never-reached)
# command itself — too late to catch the setup error. Redirecting stderr to
# /dev/null first means that error is already going nowhere when the stdout
# redirection is attempted, so only our own WARN reaches the real stderr.
write_output_fragment() {
	local file="$1" content="$2"
	if [ "$OUTPUT_IN_WORK_DIR" = "1" ]; then
		if [ -z "$file" ] || ! fyd_ensure_transition_work_dir >/dev/null; then
			echo "WARN: the transition work dir is not usable; output fragment not written (stdout above is authoritative; continuing)" >&2
			return 0
		fi
		rm -f -- "$file" 2>/dev/null || true
	fi
	if ! ( umask 077; printf '%s\n' "$content" 2>/dev/null > "$file" ); then
		echo "WARN: failed to write output fragment to $file (stdout above is authoritative; continuing)" >&2
	fi
}

# -------- the wrapper's result: class and messages (double-inscription guard) --------
# The broadcast helper's exit code is a contract (bin/safe-broadcast header):
# 2-8 nothing was sent or the chain rejected it, 9/10 outcome unknown, 11 this
# cycle is already inscribed, 12 absence cannot be proven, 13 an earlier attempt
# may still land. Only exit 0 with exactly one 64-hex line on stdout is a success.
# Everything not in the table is UNKNOWN (fail closed: "may have landed").
#
# sae_is_tx_id <text> — rc 0 iff the text is exactly 64 lowercase hex digits (any other
# line, newline, space or character makes it false; the caller decides what is trimmed
# before: the exit 0 class gets the trimmed TX_ID, the exit 9 fragment one newline off the
# raw stdout). Pure: no I/O.
# The hex digits are listed, not written as a range: a range matches full-width
# digits under this machine's UTF-8 locale.
sae_is_tx_id() {
	[ "${#1}" -eq 64 ] || return 1
	case "$1" in
		*[!0123456789abcdef]*) return 1 ;;
		*) return 0 ;;
	esac
}

# sae_wrapper_outcome_class <rc> <stdout> — prints the class word. Pure: no I/O.
sae_wrapper_outcome_class() {
	local rc="$1" out="$2"
	case "$rc" in
		0)
			if sae_is_tx_id "$out"; then
				printf 'submitted'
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

# sae_wrapper_class_words <rc> — what a not-sent wrapper exit means, in plain words.
sae_wrapper_class_words() {
	case "$1" in
		2) printf 'bad argument or transaction shape' ;;
		3) printf 'PRIME DIRECTIVE gate' ;;
		4) printf 'chain, profile or library check' ;;
		5) printf 'aborted at the confirmation prompt' ;;
		6) printf 'REJECTED by the chain' ;;
		7) printf 'audit log could not be written' ;;
		8) printf 'keystore guard' ;;
		*) printf 'unlisted exit' ;;
	esac
}

# The messages go to stderr only. The wrapper's own stderr (the expiration line
# among it) is not captured, so it is already on the screen above these lines.
sae_report_not_sent() {
	local rc="$1"
	if [ "$rc" = "6" ]; then
		echo "ERROR (5): REJECTED by the chain — nothing will land (wrapper exit ${rc}: $(sae_wrapper_class_words "$rc"))" >&2
	else
		echo "ERROR (5): nothing was sent (wrapper exit ${rc}: $(sae_wrapper_class_words "$rc"))" >&2
	fi
	echo "           a retry needs a NEW per-invocation authorization and a new token" >&2
}

sae_report_unknown() {
	local rc="$1"
	echo "ERROR (9): OUTCOME UNKNOWN — the broadcast MAY have landed (wrapper exit ${rc})" >&2
	[ "$rc" != "0" ] || echo "           stdout is not one 64-hex tx id (an exit status of 0 alone is not a success)" >&2
	echo "           do NOT re-authorize or re-run: wait until the last irreversible block time is past the expiration" >&2
	echo "           printed above, then run the read-only absence checker scripts/check-cycle-anchor-absent.sh;" >&2
	echo "           only its exit status 0 permits a new authorization (docs/CYCLE_GATE.md 7c)" >&2
}

sae_report_inscribed() {
	echo "ERROR (10): ALREADY INSCRIBED — this cycle's anchor, or a later one, is on chain; nothing was signed (wrapper exit ${1})" >&2
	echo "           stop the day's inscription and go to step 8 reconciliation (docs/CYCLE_GATE.md); never run this step again for this cycle" >&2
}

sae_report_absence_unproven() {
	echo "ERROR (11): NOT SENT — cannot prove the cycle is absent (wrapper exit ${1}): history is unreadable, stale, its page budget is used up, or it ran out without showing the previous cycle's anchor (the floor)" >&2
	echo "           wait and re-run with a new per-invocation authorization and a new token" >&2
}

sae_report_attempt_live() {
	echo "ERROR (11): NOT SENT — an earlier attempt for this memo prefix may still land (wrapper exit ${1})" >&2
	echo "           wait until its expiration is irreversibly past, then re-run with a new per-invocation authorization and a new token" >&2
}

# -------- prerequisites --------
if [ ! -r "$ANCHOR_SOURCE" ]; then
	echo "ERROR: anchor-source.json not readable: $ANCHOR_SOURCE" >&2
	exit 2
fi
if ! command -v jq >/dev/null 2>&1; then
	echo "ERROR: jq required" >&2
	exit 2
fi
if ! command -v sha256sum >/dev/null 2>&1; then
	if command -v shasum >/dev/null 2>&1; then
		sha256_pipe() { shasum -a 256 | awk '{print $1}'; }
	else
		echo "ERROR: sha256sum or shasum required" >&2
		exit 2
	fi
else
	sha256_pipe() { sha256sum | awk '{print $1}'; }
fi
if [ ! -x "$SAFE_BROADCAST" ]; then
	echo "ERROR (4): bin/safe-broadcast missing or non-executable: $SAFE_BROADCAST" >&2
	exit 4
fi

# -------- read anchor-source.json --------
SCHEMA_VER="$(jq -r '.schema_version // 0' "$ANCHOR_SOURCE")"
if [ "$SCHEMA_VER" -ne 1 ]; then
	echo "ERROR (2): anchor-source.json schema_version must be 1, got: $SCHEMA_VER" >&2
	exit 2
fi

CYCLE_NUM="$(jq -r '.observations_branch.cycle_number_observed // 0' "$ANCHOR_SOURCE")"
if [ "$CYCLE_NUM" -lt 1 ]; then
	echo "ERROR (2): observations_branch.cycle_number_observed must be >= 1, got: $CYCLE_NUM" >&2
	exit 2
fi

DAG_ROOT="$(jq -r '.dag_root_computed // empty' "$ANCHOR_SOURCE")"
if ! echo "$DAG_ROOT" | grep -qE '^[0-9a-f]{64}$'; then
	echo "ERROR (2): dag_root_computed missing or malformed in anchor-source.json" >&2
	exit 2
fi

# Compute per-branch canonical hashes (RFC-8785-ish: jq -cS = compact + sorted keys).
IDENTITY_ROOT="$(jq -cS '.identity_branch' "$ANCHOR_SOURCE" | sha256_pipe)"
OBSERVATIONS_ROOT="$(jq -cS '.observations_branch' "$ANCHOR_SOURCE" | sha256_pipe)"
ARTIFACTS_ROOT="$(jq -cS '.artifacts_branch' "$ANCHOR_SOURCE" | sha256_pipe)"

# Verify dag_root_computed matches the recomputation (belt + suspenders).
COMPUTED_DAG="$(printf '%s%s%s' "$IDENTITY_ROOT" "$OBSERVATIONS_ROOT" "$ARTIFACTS_ROOT" | sha256_pipe)"
if [ "$COMPUTED_DAG" != "$DAG_ROOT" ]; then
	echo "ERROR (2): dag_root_computed mismatch — anchor-source.json is inconsistent" >&2
	echo "         recomputed: $COMPUTED_DAG" >&2
	echo "         file says:  $DAG_ROOT" >&2
	exit 2
fi

# -------- config --------
CONFIG_DIR="${FY_CONFIG_DIR:-/etc/freedom-yield}"

read_config_strict() {
	local key="$1"
	local path="${CONFIG_DIR}/${key}"
	if [ ! -r "$path" ]; then
		echo "ERROR (3): required config missing: $path" >&2
		exit 3
	fi
	tr -d '\r\n\t ' < "$path"
}

read_config_default() {
	local key="$1" default="$2"
	local path="${CONFIG_DIR}/${key}"
	if [ -r "$path" ]; then
		head -n 1 "$path" | sed -e 's/[[:space:]]*$//'
	else
		printf '%s' "$default"
	fi
}

XPR_ACCOUNT="$(read_config_strict xpr-account)"
if [ -z "$XPR_ACCOUNT" ]; then
	echo "ERROR (3): xpr-account is empty" >&2
	exit 3
fi
SINK="$(read_config_strict anchor-sink)"
if [ -z "$SINK" ]; then
	echo "ERROR (3): anchor-sink is empty" >&2
	exit 3
fi
if [ "$SINK" = "$XPR_ACCOUNT" ]; then
	echo "ERROR (3): sink must not equal xpr-account (BLOCK-1: eosio.token rejects self-transfer)" >&2
	exit 3
fi
QUANTITY="$(read_config_default xpr-quantity '0.0001 XPR')"

# -------- memo prefix --------
# Format: fya<schema>c<cycle>-<branch>:<hex>  or  fya<schema>c<cycle>:<hex>
# fya = "freedom yield anchor". Schema major and cycle are numeric.
# Pivoted from fyid1v1c<N> on 2026-07-01 to isolate from mainnet
# accident tx memo fyid1v1c2-test-single.
PREFIX="fya${SCHEMA_VER}c${CYCLE_NUM}"

MEMO_ID="${PREFIX}-id:${IDENTITY_ROOT}"
MEMO_OB="${PREFIX}-ob:${OBSERVATIONS_ROOT}"
MEMO_AR="${PREFIX}-ar:${ARTIFACTS_ROOT}"
MEMO_DG="${PREFIX}:${DAG_ROOT}"

# Sanity: each memo must fit under EOSIO 256-byte memo limit with margin.
for m in "$MEMO_ID" "$MEMO_OB" "$MEMO_AR" "$MEMO_DG"; do
	if [ "${#m}" -gt 200 ]; then
		echo "ERROR (2): memo too long (${#m} > 200): $m" >&2
		exit 2
	fi
done

# -------- compose 4-action tx JSON --------
TX_FILE="$(mktemp "${TMPDIR:-/tmp}/sign-anchor-tx.XXXXXX")"
trap 'rm -f "$TX_FILE"' EXIT

jq -n \
	--arg from "$XPR_ACCOUNT" \
	--arg to "$SINK" \
	--arg qty "$QUANTITY" \
	--arg memo_id "$MEMO_ID" \
	--arg memo_ob "$MEMO_OB" \
	--arg memo_ar "$MEMO_AR" \
	--arg memo_dg "$MEMO_DG" \
	'{
		actions: [
			{account: "eosio.token", name: "transfer",
			 authorization: [{actor: $from, permission: "anchor"}],
			 data: {from: $from, to: $to, quantity: $qty, memo: $memo_id}},
			{account: "eosio.token", name: "transfer",
			 authorization: [{actor: $from, permission: "anchor"}],
			 data: {from: $from, to: $to, quantity: $qty, memo: $memo_ob}},
			{account: "eosio.token", name: "transfer",
			 authorization: [{actor: $from, permission: "anchor"}],
			 data: {from: $from, to: $to, quantity: $qty, memo: $memo_ar}},
			{account: "eosio.token", name: "transfer",
			 authorization: [{actor: $from, permission: "anchor"}],
			 data: {from: $from, to: $to, quantity: $qty, memo: $memo_dg}}
		]
	}' > "$TX_FILE"

# -------- --dry-run: emit tx JSON + composed memos, do NOT broadcast --------
if [ "$DRY_RUN" = "1" ]; then
	DRY_RUN_JSON="$(jq -n \
		--arg chain "$CHAIN" \
		--argjson schema_version "$SCHEMA_VER" \
		--argjson cycle_number "$CYCLE_NUM" \
		--arg prefix "$PREFIX" \
		--arg id_root "$IDENTITY_ROOT" \
		--arg ob_root "$OBSERVATIONS_ROOT" \
		--arg ar_root "$ARTIFACTS_ROOT" \
		--arg dag_root "$DAG_ROOT" \
		--arg from "$XPR_ACCOUNT" \
		--arg to "$SINK" \
		--arg qty "$QUANTITY" \
		--slurpfile tx "$TX_FILE" \
		'{
			dry_run: true,
			target_chain: $chain,
			schema_version: $schema_version,
			cycle_number: $cycle_number,
			memo_prefix: $prefix,
			composed_memos: {
				identity:         "\($prefix)-id:\($id_root)",
				observations:     "\($prefix)-ob:\($ob_root)",
				artifacts:        "\($prefix)-ar:\($ar_root)",
				dag_root_summary: "\($prefix):\($dag_root)"
			},
			authorization: {actor: $from, permission: "anchor"},
			sink: $to,
			quantity: $qty,
			tx: $tx[0]
		}')"
	printf '%s\n' "$DRY_RUN_JSON"
	write_output_fragment "$OUTPUT_FILE" "$DRY_RUN_JSON"
	exit 0
fi

# -------- signing-host assertion (design-stocktake #6) --------
# Broadcast needs the ${XPR_ACCOUNT}@anchor proton key, which lives ONLY in the
# operator's Mac keystore (post-2026-07-01 control). The stranded host-side
# auto-broadcast paths (retired under #3/#4) would otherwise reach here on a
# keyless host and fail cryptically deep inside proton. Fail early + legibly: a
# host without the proton CLI cannot possibly sign. This is a pre-flight only —
# it does NOT read the keystore; the definitive key gate is bin/safe-broadcast +
# proton itself. --dry-run above needs no key and never reaches this point.
if ! command -v proton >/dev/null 2>&1; then
	echo "ERROR (7): proton CLI not found on PATH. sign-anchor-event.sh broadcasts only" >&2
	echo "           where the ${XPR_ACCOUNT}@anchor signing key lives (the operator's Mac)." >&2
	echo "           Run with --dry-run to compose the tx without a signing key." >&2
	exit 7
fi

# ---- §3.5 keystore separation guard (fail-closed) ----
# This script never invokes `proton` with real args itself (it only checked
# PATH presence above and delegates the actual broadcast to
# bin/safe-broadcast, which has its own copy of this same guard). This
# pre-flight duplicate exists so a misscoped HOME fails fast and legibly
# here, before composing a delegate call, rather than only inside the
# downstream wrapper. --dry-run above never reaches this point.
require_project_keystore_home "$0" || exit 8

# sae_build_receipt_fragment <tx_id> — stdout: the receipt fragment JSON (the shape in
# the header). Called by the exit 0 path and by sae_leave_unconfirmed_fragment.
sae_build_receipt_fragment() {
	jq -n \
		--arg tx_id "$1" \
		--arg chain "$CHAIN" \
		--argjson schema_version "$SCHEMA_VER" \
		--argjson cycle_number "$CYCLE_NUM" \
		--arg prefix "$PREFIX" \
		--arg id_root "$IDENTITY_ROOT" \
		--arg ob_root "$OBSERVATIONS_ROOT" \
		--arg ar_root "$ARTIFACTS_ROOT" \
		--arg dag_root "$DAG_ROOT" \
		--arg from "$XPR_ACCOUNT" \
		--arg to "$SINK" \
		--arg qty "$QUANTITY" \
		'{
			tx_id: $tx_id,
			chain: "metal-a-chain",
			network: $chain,
			method: "hc_single_4_action_pack",
			schema_version: $schema_version,
			cycle_number: $cycle_number,
			memo_prefix: $prefix,
			actions: [
				{branch: "identity",         memo: "\($prefix)-id:\($id_root)",  root_hex: $id_root},
				{branch: "observations",     memo: "\($prefix)-ob:\($ob_root)",  root_hex: $ob_root},
				{branch: "artifacts",        memo: "\($prefix)-ar:\($ar_root)",  root_hex: $ar_root},
				{branch: "dag_root_summary", memo: "\($prefix):\($dag_root)",    root_hex: $dag_root}
			],
			authorization: {actor: $from, permission: "anchor"},
			sink: $to,
			quantity: $qty
		}'
}

# sae_leave_unconfirmed_fragment <wrapper rc> <wrapper raw stdout> — for unit 8. Only when the
# wrapper exited 9 and its raw stdout (trailing newlines NOT trimmed) is exactly one tx id,
# with at most one newline after it: the fragment goes to $OUTPUT_FILE (never stdout) and
# stderr says so. Any other rc or stdout (a second line, a blank line, nothing) writes
# nothing. Never fatal: the caller exits 9 whatever happens here (a failed jq must not
# become another exit code).
sae_leave_unconfirmed_fragment() {
	local rc="$1" raw="$2" out fragment
	[ "$rc" = "9" ] || return 0
	out="${raw%$'\n'}"
	sae_is_tx_id "$out" || return 0
	if ! fragment="$(sae_build_receipt_fragment "$out")"; then
		echo "WARN: could not build the unconfirmed fragment for tx_id=${out}; no fragment written" >&2
		return 0
	fi
	write_output_fragment "$OUTPUT_FILE" "$fragment"
	# write_output_fragment only warns on failure, so say "written" only when the file holds it
	if [ "$(cat "$OUTPUT_FILE" 2>/dev/null)" = "$fragment" ]; then
		echo "UNCONFIRMED fragment written: ${OUTPUT_FILE} tx_id=${out} — unit 8 decides" >&2
	fi
	return 0
}

# -------- delegate to bin/safe-broadcast --------
SAFE_ARGS=(--tx="$TX_FILE" --chain="$CHAIN")
[ -n "$TESTNET_TX_ID" ]    && SAFE_ARGS+=(--testnet-tx-id="$TESTNET_TX_ID")
[ -n "$DRY_RUN_LOG" ]      && SAFE_ARGS+=(--dry-run-log="$DRY_RUN_LOG")
[ "$NON_INTERACTIVE" = "1" ] && SAFE_ARGS+=(--non-interactive)

# The wrapper's stdout is captured raw (a sentinel "x<rc>" is appended inside the capture, so
# no trailing newline is trimmed and the exit status is kept). TX_ID is the same text the plain
# capture gave before (trailing newlines trimmed): the exit 0 path and the class use only it.
# Only the exit 9 fragment reads the raw text (sae_leave_unconfirmed_fragment).
TX_RAW="$(rc=0; bash "$SAFE_BROADCAST" "${SAFE_ARGS[@]}" || rc=$?; printf 'x%s' "$rc")"
BROADCAST_RC="${TX_RAW##*x}"
TX_RAW="${TX_RAW%x*}"
TX_ID="$(printf '%s' "$TX_RAW")"
OUTCOME_CLASS="$(sae_wrapper_outcome_class "$BROADCAST_RC" "$TX_ID")"
case "$OUTCOME_CLASS" in
	submitted)        ;;
	not_sent)         sae_report_not_sent "$BROADCAST_RC"; exit 5 ;;
	unknown)          sae_report_unknown "$BROADCAST_RC"; sae_leave_unconfirmed_fragment "$BROADCAST_RC" "$TX_RAW"; exit 9 ;;
	inscribed)        sae_report_inscribed "$BROADCAST_RC"; exit 10 ;;
	absence_unproven) sae_report_absence_unproven "$BROADCAST_RC"; exit 11 ;;
	attempt_live)     sae_report_attempt_live "$BROADCAST_RC"; exit 11 ;;
	*)                sae_report_unknown "$BROADCAST_RC"; exit 9 ;;
esac

# -------- emit JSON receipt fragment on stdout --------
RECEIPT_JSON="$(sae_build_receipt_fragment "$TX_ID")"
printf '%s\n' "$RECEIPT_JSON"
write_output_fragment "$OUTPUT_FILE" "$RECEIPT_JSON"
