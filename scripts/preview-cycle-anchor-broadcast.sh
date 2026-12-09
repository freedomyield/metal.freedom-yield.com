#!/usr/bin/env bash
# preview-cycle-anchor-broadcast.sh — STAGE 1 of a mainnet A-chain anchor
# broadcast, for any cycle. (Renamed from preview-cycle3-anchor-broadcast.sh,
# which hardcoded cycle 3; this version derives the cycle number from
# --source instead of assuming one.)
#
# One-shot operator preview (no automated test by design — it broadcasts
# nothing and only displays the composed transaction shape for review).
#
# COMPOSES NOTHING. It reads the anchor-source.json bytes that are ALREADY
# COMMITTED (verified against `git show HEAD:public/api/anchor-source.json`),
# generates the mainnet `--dry-run-log` (safe-broadcast gate-4 material) from
# exactly those bytes, and DISPLAYS the transaction shape a subsequent
# sign-anchor-event.sh broadcast would inscribe.
#
# WHY the no-recompose rule (2026-07-31 day-of walkthrough audit, C1/C2/C3):
# this script used to run `gen-anchor-source.sh` unconditionally before
# producing the dry-run log. `anchor-source.json`'s artifacts branch hashes
# live feeds (validator.json / evidence.json) that the 5-minute crons rewrite,
# so a recompose even MINUTES after the committed one yields a DIFFERENT
# `dag_root_computed`. The dry-run log (and therefore the tx that gets signed)
# would then diverge from the committed + published + deployed bytes that the
# receipt's `url` + `sha256` point at — silently. The whole point of step 6's
# commit/push/deploy is that the signed value equals the published value, so
# this script now REFUSES to work from anything but the committed bytes
# (override: --allow-uncommitted, for deliberate off-cycle experiments only).
#
# WHY the published-copy guard (2026-07-31 final walkthrough re-verification):
# the committed-bytes guard above ([1/5]) only proves --source matches LOCAL
# HEAD — it says nothing about whether that commit has actually been pushed
# and deployed. Running this script in the gap between "git commit" and
# "push finishes propagating" passed [1/5] while the public site still served
# the OLD anchor-source.json, so the receipt's url+sha256 would only be
# caught as wrong AFTER an irreversible broadcast (resume-after-cycle-start.sh
# exit 3, much too late). So immediately after [1/5] passes, this script ALSO
# fetches the live published copy (cache-busted — see below) and compares its
# dag_root_computed to --source; a mismatch or an unreachable site refuses
# (exit 10) rather than let the operator proceed on an unverified assumption.
# --skip-published-check bypasses this for deliberate offline/degraded use.
#
# BROADCASTS NOTHING. Invokes no `proton transaction` / real safe-broadcast
# call. Touches no operator token. Writes only a temp dry-run-log.
#
# WHERE IT RUNS: the operator's MAC, after step 6 of docs/CYCLE_GATE.md's
# runbook has committed + pushed the day's anchor-source.json. It is NOT run
# on the validator host: the §3.5 keystore guard below requires
# HOME=~/.config/metal.freedom-yield.com/key/mainnet, which a `sudo -u <deploy_user> …` host invocation cannot
# satisfy (it refuses with exit 8 against the <deploy_user> login home).
#
# STAGE 2 (the actual broadcast) is a SEPARATE, operator-authorized step
# printed at the end of this script's output, and also runs on the operator's
# Mac (sign-anchor-event.sh's real broadcast path requires the Mac-only
# signing host; see the signing-host assertion in sign-anchor-event.sh).
#
# Usage (on the operator's Mac, from the repo root):
#   FY_CONFIG_DIR=$HOME/.config/metal.freedom-yield.com/key/broadcast/config HOME=~/.config/metal.freedom-yield.com/key/mainnet \
#     bash scripts/preview-cycle-anchor-broadcast.sh \
#       --source=public/api/anchor-source.json \
#       --testnet-tx-id=<64-hex>
#
# Args:
#   --testnet-tx-id=<64hex>  Required. The latest testnet rehearsal tx id for
#                            THIS cycle's exact memo shape (gate 1 material).
#                            No default: a stale tx id from a prior cycle
#                            would silently satisfy gate 1's Hyperion lookup
#                            without proving today's shape.
#   --source=<path>          Default: public/api/anchor-source.json (relative
#                            to $REPO). Used VERBATIM — never regenerated.
#                            The cycle number displayed below is derived from
#                            this file's
#                            observations_branch.cycle_number_observed — this
#                            script makes no assumption about which cycle is
#                            current.
#   --allow-uncommitted      Skip the committed-bytes guard ([1/5]). Only for
#                            deliberate off-cycle experiments; a real cycle
#                            broadcast must sign the committed bytes.
#   --skip-published-check   Skip the published-copy guard that runs right
#                            after [1/5] passes (fetches the LIVE public
#                            anchor-source.json and compares dag_root_computed
#                            against --source). Loud stderr warning when
#                            given. Only for deliberate offline/degraded use —
#                            a real cycle broadcast should verify the public
#                            site already serves the committed bytes. It does
#                            NOT skip the check of the dry-run against the
#                            public anchor record (exit 13 / 14): that one
#                            always runs.
#   --skip-compose          Accepted no-op, kept so the flag reads as an
#                            explicit statement of intent. This script never
#                            composes; there is nothing to skip.
#
# Env overrides: REPO (default: this script's own repo root), DRYLOG (default
# the dry-run log in the transition work dir under the LOGIN home — made 700 and
# checked before the first write, the file written 600; see
# scripts/lib/transition-work-dir.sh), FY_CONFIG_DIR (default /etc/freedom-yield —
# on the Mac it MUST be set, see [3/5]); TESTNET_TX_ID and SOURCE_PATH are
# equivalent to the two flags above (flags take precedence). ANCHOR_SOURCE_URL
# (default https://metal.freedom-yield.com/api/anchor-source.json, same
# convention as scripts/check-anchor-publish-health.sh) is the published-copy
# guard's fetch target; FYD_CURL (default curl) lets tests stub that fetch —
# also the same convention as check-anchor-publish-health.sh.
# ANCHOR_SITE_BASE (default https://metal.freedom-yield.com, same convention as
# ANCHOR_SOURCE_URL) is where the public anchor record is read from: its
# anchor history (the last line = the previous anchor) and that line's
# archived receipt, fetched through FYD_CURL in the same way.
# FYD_A_CHAIN_PROFILE_MAINNET / FYD_A_CHAIN_PROFILE_TESTNET / FYD_MAINNET_CHAIN_ID
# / XPR_TESTNET_RPC are read exactly as bin/safe-broadcast reads them (chain
# profile), so the [4/5] pre-checks show what the real gates will compare.
#
# Exit codes:
#   0  preview complete (nothing broadcast)
#   1  usage error / unreadable --source
#   3  broadcast config dir incomplete (xpr-account / anchor-sink missing) —
#      same meaning as scripts/sign-anchor-event.sh's exit 3
#   4  the mainnet dry-run log came out empty / unparseable, or its place (the
#      transition work dir: the token's and the dry-run log's dir) is not usable —
#      not ours / not mode 700 / a symlink / the login home cannot be resolved.
#      Nothing is written then.
#   8  keystore guard failed (§3.5)
#   9  committed-bytes guard failed — --source does not match
#      `git show HEAD:public/api/anchor-source.json`
#   10 published-copy guard failed — the live public anchor-source.json could
#      not be fetched/parsed (network unreachable / invalid JSON), or was
#      fetched fine but its dag_root_computed does not match --source (a
#      push/deploy has not finished propagating yet). --skip-published-check
#      bypasses this guard for offline/degraded use only.
#   11 chain profile unusable (config/a-chain-profiles.json /
#      scripts/lib/a-chain-profile.sh refused: file invalid, profile unknown,
#      chain_id null, FYD_MAINNET_CHAIN_ID override differing, jq < 1.6) —
#      bin/safe-broadcast would refuse the broadcast for the same reason
#   12 this cycle's absence cannot be proven — scripts/check-cycle-anchor-
#      absent.sh (run as a child in [4/5] with the dry-run log's memo_prefix)
#      did not exit 0, or could not run, or the log has no memo_prefix. Do not
#      unlock, do not authorize.
#   13 the expectation cannot be read from the public anchor record — the
#      anchor history or its receipt could not be fetched (not HTTP 200, no
#      curl, timeout), the history is empty or its last line is not one JSON
#      object, a field (signing_actor, signing_permission, tx_id,
#      archived_receipt_path, the receipt's anchor.sink) is missing, null or
#      malformed, the receipt path's 64 hex differs from tx_id, or the
#      receipt's tx_id / signing_actor differs from the history line. Nothing
#      can be compared. Do not unlock, do not authorize.
#   14 MISMATCH — the expectation read from the public anchor record differs
#      from the config (xpr-account / anchor-sink), or from the authorization
#      or the sink of an action in the dry-run log, or the dry-run log has no
#      action. Do not unlock, do not authorize.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/lib/require-keystore-home.sh
. "${SCRIPT_DIR}/lib/require-keystore-home.sh"
# shellcheck source=scripts/lib/transition-work-dir.sh
. "${SCRIPT_DIR}/lib/transition-work-dir.sh"

# ---- §3.5 keystore separation guard (fail-closed) ----
# Must precede this script's only proton invocation ([4/5] gate3 probe
# below, `proton chain:info`) — placed here, before anything else runs, so a
# misscoped HOME refuses before any side effect.
# Exit 8 = keystore guard failed (§3.5), by convention with bin/safe-broadcast
# and scripts/sign-anchor-event.sh, which share this same check.
require_project_keystore_home "$0" || exit 8

# ---- args ----
SOURCE_PATH="${SOURCE_PATH:-public/api/anchor-source.json}"
TESTNET_TX_ID="${TESTNET_TX_ID:-}"
ALLOW_UNCOMMITTED=0
SKIP_PUBLISHED_CHECK=0
for arg in "$@"; do
	case "$arg" in
		--source=*)        SOURCE_PATH="${arg#*=}" ;;
		--testnet-tx-id=*) TESTNET_TX_ID="${arg#*=}" ;;
		--allow-uncommitted) ALLOW_UNCOMMITTED=1 ;;
		--skip-published-check) SKIP_PUBLISHED_CHECK=1 ;;
		--skip-compose)    : ;;   # documented no-op: this script never composes
		--help|-h)
			sed -n '1,/^set -euo pipefail$/p' "$0" >&2
			exit 0 ;;
		*) echo "ERROR: unknown arg '$arg'" >&2; exit 1 ;;
	esac
done

if [ -z "$TESTNET_TX_ID" ]; then
	echo "ERROR: --testnet-tx-id=<64-hex> is required (see --help)." >&2
	exit 1
fi

REPO="${REPO:-$(cd "${SCRIPT_DIR}/.." && pwd)}"
# DRYLOG (a test override) wins. Otherwise the log goes into the transition work dir under the
# LOGIN home; it is resolved, made and checked in [3/5], right before the first write.
DRYLOG_IN_WORK_DIR=0
if [ -z "${DRYLOG:-}" ]; then
	DRYLOG_IN_WORK_DIR=1
	DRYLOG=""
fi
# The absence check ([4/5]) is run as a child, never re-implemented here.
ABSENT_CHECK_SCRIPT="${REPO}/scripts/check-cycle-anchor-absent.sh"
# Chain values come from the SAME source bin/safe-broadcast's gates read
# (config/a-chain-profiles.json via scripts/lib/a-chain-profile.sh, selected
# by FYD_A_CHAIN_PROFILE_MAINNET / _TESTNET, defaults xpr-*), so this advisory
# preview cannot drift from the real gate. If the profile cannot be read the
# real broadcast would refuse too — stop here (exit 11) rather than preview
# against guessed values.
# shellcheck source=scripts/lib/a-chain-profile.sh
. "${SCRIPT_DIR}/lib/a-chain-profile.sh" || { echo "ERROR: chain profile library unusable — the broadcast would refuse too" >&2; exit 11; }
if ! EXPECTED_CHAIN_ID="$(acp_expected_chain_id mainnet)"; then
	echo "ERROR: mainnet chain profile gives no expected chain_id (reason above) — bin/safe-broadcast would refuse too" >&2
	exit 11
fi
if ! TESTNET_HIST_BASE="$(acp_history_bases testnet | head -1)" || [ -z "$TESTNET_HIST_BASE" ]; then
	echo "ERROR: testnet chain profile gives no history base (reason above) — bin/safe-broadcast gate 1 would refuse too" >&2
	exit 11
fi
# gate 1 honours XPR_TESTNET_RPC only when it is one of the profile's bases
# (otherwise it REFUSES — shown in [4/5] below).
XPR_TESTNET_RPC_REFUSED=0
if [ -n "${XPR_TESTNET_RPC:-}" ]; then
	if acp_history_base_allowed testnet "$XPR_TESTNET_RPC"; then
		TESTNET_HIST_BASE="$XPR_TESTNET_RPC"
	else
		XPR_TESTNET_RPC_REFUSED=1
	fi
fi

# ---- gate 1 evidence lookup — the SAME question bin/safe-broadcast asks ----
# The two helpers below are a verbatim copy of bin/safe-broadcast's (that file
# is executable-only and cannot be sourced). tests/preview-cycle-anchor-
# broadcast/ compares the two definitions mechanically, so a drift fails the
# suite. Why: until 2026-11-06 this preview POSTed without a content-type
# header, the history endpoint answered 400, and every preview showed MISS
# while the real gate resolved the same tx.
sb_is_one_json_object() {
	printf '%s' "$1" | jq -s -e 'length == 1 and (.[0] | type) == "object"' >/dev/null 2>&1
}

sb_history_names_tx() {
	case "${3:-}" in
		v1-id|any-id) ;;
		*) return 2 ;;
	esac
	sb_is_one_json_object "$1" || return 1
	printf '%s' "$1" | jq -e --arg id "$2" --arg mode "$3" '
		if type != "object" then false
		else ([.id, .trx_id] | map(select(. != null))) as $ids
		     | (if $mode == "v1-id" then (.id == $id) else (($ids | length) > 0) end)
		       and ($ids | all(. == $id)) and (.executed != false)
		end' >/dev/null 2>&1
}

sb_history_lookup() {
	local base="$1" id="$2" try_v2="$3" mode="$4" j
	j="$(curl -sSf --max-time 15 \
		-X POST -H 'content-type:application/json' \
		-d "{\"id\":\"${id}\"}" \
		"${base}/v1/history/get_transaction" 2>/dev/null || echo '{}')"
	if sb_history_names_tx "$j" "$id" "$mode"; then printf '%s' "$j"; return 0; fi
	if [ "$try_v2" = "1" ]; then
		j="$(curl -sSf --max-time 15 \
			"${base}/v2/history/get_transaction?id=${id}" 2>/dev/null || echo '{}')"
		if sb_history_names_tx "$j" "$id" "$mode"; then printf '%s' "$j"; return 0; fi
	fi
	return 1
}

# ---- the expectation of the recipients / auth line comes from the PUBLIC anchor record ----
# (L5 of the 2026-11-19 anchor-name-out design.) The operator compares, at gate 2, the expected
# actor@permission -> sink with what the dry-run will actually sign. That expectation used to be a
# literal in this file; it is now read at run time from what the site already publishes — the last
# line of the anchor history (the previous anchor) and the receipt that line names — and checked
# against the config and every action of the dry-run log. Fail-closed: only when every value is
# present, well-formed and equal does the preview go on; otherwise exit 13 (cannot read) or 14
# (MISMATCH). Regexes use \A..\z: jq's ^..$ also accepts a trailing newline.
ANCHOR_SITE_BASE="${ANCHOR_SITE_BASE:-https://metal.freedom-yield.com}"
PV_ANCHOR_HISTORY_REL="api/anchor-history.jsonl"
PV_ACCOUNT_NAME_RE='\A[a-z1-5.]{1,12}\z'
PV_TX_ID_RE='\A[0-9a-f]{64}\z'
PV_RECEIPT_PATH_RE='\Aapi/archive/anchor-receipt-[0-9a-f]{64}\.json\z'

# pv_fetch_public_record <url> <out_file> — the published-copy guard's fetch shape: cache-bust
# query, no-cache headers, 15 s, and HTTP 200 only. Anything else returns 1 (reason on stderr).
pv_fetch_public_record() {
	local url="$1" out_file="$2" curl_bin="${FYD_CURL:-curl}" cache_bust http_code
	if ! command -v "$curl_bin" >/dev/null 2>&1; then
		echo "  ✗ cannot fetch ${url}: '${curl_bin}' is not available" >&2
		return 1
	fi
	cache_bust="$(date +%s)-$$-${RANDOM}"
	http_code="$("$curl_bin" -sS -o "$out_file" -w '%{http_code}' --max-time 15 \
		-H 'Cache-Control: no-cache' -H 'Pragma: no-cache' \
		"${url}?cb=${cache_bust}" 2>/dev/null || echo "000")"
	if [ "$http_code" != "200" ]; then
		echo "  ✗ could not fetch the public anchor record ${url} (HTTP=${http_code})" >&2
		return 1
	fi
}

# pv_read_expected_signer <history_file> — the last non-blank line, read as ONE JSON object, printed
# as "signing_actor<TAB>signing_permission<TAB>tx_id<TAB>archived_receipt_path". Returns 1 when the
# file is empty, the line is not one object, a field is missing / null / malformed, or the receipt
# path's 64 hex is not the line's tx_id.
pv_read_expected_signer() {
	local history_file="$1" last_line
	last_line="$(grep -v '^[[:space:]]*$' "$history_file" | tail -n 1)" || last_line=""
	if [ -z "$last_line" ]; then
		echo "  ✗ the public anchor history is empty — there is no previous anchor to read the expectation from" >&2
		return 1
	fi
	printf '%s\n' "$last_line" | jq -e -r -s \
		--arg name_re "$PV_ACCOUNT_NAME_RE" --arg tx_re "$PV_TX_ID_RE" --arg path_re "$PV_RECEIPT_PATH_RE" '
		def well_formed($re): type == "string" and test($re);
		if length == 1 and (.[0] | type) == "object" then .[0] else error("not one JSON object") end
		| if (.signing_actor | well_formed($name_re)) and (.signing_permission | well_formed($name_re))
		     and (.tx_id | well_formed($tx_re)) and (.archived_receipt_path | well_formed($path_re))
		     and ((.archived_receipt_path | match("[0-9a-f]{64}").string) == .tx_id)
		  then [.signing_actor, .signing_permission, .tx_id, .archived_receipt_path] | @tsv
		  else error("a field is missing, null or malformed") end' 2>/dev/null || {
		echo "  ✗ the last line of the public anchor history is not one JSON object with a well-formed" >&2
		echo "    signing_actor, signing_permission, tx_id and an archived_receipt_path naming that tx_id" >&2
		return 1
	}
}

# pv_read_expected_sink <receipt_file> <tx_id> <signing_actor> — prints the receipt's anchor.sink
# (the history line has no sink field) once the receipt is one JSON object whose anchor.tx_id and
# signing_actor are the history line's. Returns 1 otherwise.
pv_read_expected_sink() {
	local receipt_file="$1" tx_id="$2" signing_actor="$3"
	jq -e -r -s --arg tx "$tx_id" --arg actor "$signing_actor" --arg name_re "$PV_ACCOUNT_NAME_RE" '
		if length == 1 and (.[0] | type) == "object" then .[0] else error("not one JSON object") end
		| if (.anchor | type) == "object" and .anchor.tx_id == $tx and .signing_actor == $actor
		     and (.anchor.sink | type) == "string" and (.anchor.sink | test($name_re))
		  then .anchor.sink
		  else error("the receipt does not belong to the history line, or has no sink") end' \
		"$receipt_file" 2>/dev/null || {
		echo "  ✗ the archived receipt is not one JSON object whose anchor.tx_id and signing_actor are the" >&2
		echo "    history line's, with a well-formed anchor.sink" >&2
		return 1
	}
}

# pv_read_config_value <file> — the file's content without leading / trailing whitespace.
pv_read_config_value() {
	local value
	value="$(cat -- "$1")" || return 1
	value="${value#"${value%%[![:space:]]*}"}"
	value="${value%"${value##*[![:space:]]}"}"
	printf '%s' "$value"
}

# pv_check_dryrun_against_expected <drylog> <actor> <permission> <sink> — EVERY action of the
# dry-run log must carry authorization[0] = actor@permission and data.to = sink, and there must be
# at least one action. Prints one "MISMATCH …" line per difference; returns 1 when there is one.
pv_check_dryrun_against_expected() {
	local drylog="$1" actor="$2" permission="$3" sink="$4" findings
	findings="$(jq -r --arg a "$actor" --arg p "$permission" --arg s "$sink" '
		.tx.actions as $acts
		| if ($acts | type) != "array" or ($acts | length) == 0 then "MISMATCH the dry-run log has no action"
		  else $acts | to_entries[] | .key as $i | .value
		    | (.authorization[0].actor // null) as $da | (.authorization[0].permission // null) as $dp
		    | (.data.to // null) as $dt
		    | (if $da != $a then "MISMATCH action \($i) actor: dry-run=\($da) record=\($a)" else empty end),
		      (if $dp != $p then "MISMATCH action \($i) permission: dry-run=\($dp) record=\($p)" else empty end),
		      (if $dt != $s then "MISMATCH action \($i) sink: dry-run=\($dt) record=\($s)" else empty end)
		  end' "$drylog" 2>/dev/null)" || findings="MISMATCH the dry-run log's actions cannot be read"
	[ -n "$findings" ] || return 0
	printf '%s\n' "$findings" | sed 's/^/  ✗ /' >&2
	return 1
}

# pv_verify_against_public_record <drylog> <config_dir> — reads the expectation (sets
# PV_EXPECT_ACTOR / _PERMISSION / _TX_ID / _SINK) and checks it against the config and the dry-run.
# Returns 0 only when everything agrees; 13 when the public record cannot be read; 14 on MISMATCH.
pv_verify_against_public_record() {
	local drylog="$1" config_dir="$2" signer receipt_path cfg_actor cfg_sink mismatch=0
	pv_fetch_public_record "${ANCHOR_SITE_BASE}/${PV_ANCHOR_HISTORY_REL}" "$PV_HISTORY_TMP" || return 13
	signer="$(pv_read_expected_signer "$PV_HISTORY_TMP")" || return 13
	IFS=$'\t' read -r PV_EXPECT_ACTOR PV_EXPECT_PERMISSION PV_EXPECT_TX_ID receipt_path <<< "$signer"
	pv_fetch_public_record "${ANCHOR_SITE_BASE}/${receipt_path}" "$PV_RECEIPT_TMP" || return 13
	PV_EXPECT_SINK="$(pv_read_expected_sink "$PV_RECEIPT_TMP" "$PV_EXPECT_TX_ID" "$PV_EXPECT_ACTOR")" || return 13
	cfg_actor="$(pv_read_config_value "${config_dir}/xpr-account")" || cfg_actor=""
	cfg_sink="$(pv_read_config_value "${config_dir}/anchor-sink")" || cfg_sink=""
	if [ "$cfg_actor" != "$PV_EXPECT_ACTOR" ]; then
		echo "  ✗ MISMATCH config xpr-account vs the public anchor record: config=${cfg_actor} record=${PV_EXPECT_ACTOR}" >&2
		mismatch=1
	fi
	if [ "$cfg_sink" != "$PV_EXPECT_SINK" ]; then
		echo "  ✗ MISMATCH config anchor-sink vs the public anchor record: config=${cfg_sink} record=${PV_EXPECT_SINK}" >&2
		mismatch=1
	fi
	pv_check_dryrun_against_expected "$drylog" "$PV_EXPECT_ACTOR" "$PV_EXPECT_PERMISSION" "$PV_EXPECT_SINK" || mismatch=1
	[ "$mismatch" -eq 0 ] || return 14
	return 0
}

# Evidence bases and strictness, derived as bin/safe-broadcast gate 1 derives
# them: XPR_TESTNET_RPC may only narrow to one allowed base (otherwise the real
# gate REFUSES — nothing is looked up and the [4/5] line shows MISS); the
# Hyperion v2 GET is tried only on id-only profiles, whose answers need only
# name the tx (any-id); processed profiles keep the `.id == <tx_id>` rule.
TESTNET_HISTORY_BASES=""
G1_LOOKUP_OK=1
if [ "$XPR_TESTNET_RPC_REFUSED" = "1" ]; then
	G1_LOOKUP_OK=0
elif [ -n "${XPR_TESTNET_RPC:-}" ]; then
	TESTNET_HISTORY_BASES="$XPR_TESTNET_RPC"
else
	TESTNET_HISTORY_BASES="$(acp_history_bases testnet)" || G1_LOOKUP_OK=0
fi
TESTNET_TRY_V2=0
TESTNET_ID_MODE="v1-id"
if ! TESTNET_PUSH_RESPONSE="$(acp_push_response testnet)"; then
	G1_LOOKUP_OK=0
elif [ "$TESTNET_PUSH_RESPONSE" = "id-only" ]; then
	TESTNET_TRY_V2=1
	TESTNET_ID_MODE="any-id"
fi
MAINNET_PROFILE_NAME="$(acp_profile_name mainnet)" || MAINNET_PROFILE_NAME="?"
# The single tracked path whose committed bytes are the signing contract.
CANONICAL_TRACKED_PATH="public/api/anchor-source.json"

if command -v sha256sum >/dev/null 2>&1; then
	sha256_pipe() { sha256sum | awk '{print $1}'; }
else
	sha256_pipe() { shasum -a 256 | awk '{print $1}'; }
fi

cd "$REPO"

echo "════════════════════════════════════════════════════════════════"
echo "  STAGE 1 — mainnet anchor PREVIEW  (NO broadcast, NO recompose)"
echo "════════════════════════════════════════════════════════════════"
echo "  repo:   $REPO"
echo "  source: $SOURCE_PATH  (used verbatim)"

echo
echo "── [1/5] committed-bytes guard — sign only what is already committed ──"
if [ ! -r "$SOURCE_PATH" ]; then
	echo "ERROR: --source not readable: $SOURCE_PATH (relative to $REPO)" >&2
	exit 1
fi
SRC_SHA256="$(sha256_pipe < "$SOURCE_PATH")"
echo "  source sha256:  $SRC_SHA256"

HEAD_TMP="$(mktemp "${TMPDIR:-/tmp}/fya-head-anchor-source.XXXXXX")"
trap 'rm -f "$HEAD_TMP"' EXIT
PUB_TMP=""   # set only by the published-copy guard; never taken from the environment (the last trap removes it)
GUARD_STATUS=""
if ! command -v git >/dev/null 2>&1; then
	GUARD_STATUS="no-git-binary"
elif ! git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1; then
	GUARD_STATUS="not-a-git-repo"
elif ! git -C "$REPO" show "HEAD:${CANONICAL_TRACKED_PATH}" > "$HEAD_TMP" 2>/dev/null; then
	GUARD_STATUS="no-head-blob"
elif cmp -s "$SOURCE_PATH" "$HEAD_TMP"; then
	GUARD_STATUS="match"
else
	GUARD_STATUS="mismatch"
fi

if [ "$GUARD_STATUS" = "match" ]; then
	echo "  ✓ byte-for-byte identical to git show HEAD:${CANONICAL_TRACKED_PATH}"
	echo "    (= the bytes step 6 committed locally. This does NOT yet prove push/deploy —"
	echo "    see the published-copy guard immediately below.)"
else
	echo "  ✗ committed-bytes guard did NOT pass: ${GUARD_STATUS}" >&2
	if [ "$GUARD_STATUS" = "mismatch" ]; then
		SRC_DAG="$(jq -r '.dag_root_computed // "?"' "$SOURCE_PATH" 2>/dev/null || echo '?')"
		HEAD_DAG="$(jq -r '.dag_root_computed // "?"' "$HEAD_TMP" 2>/dev/null || echo '?')"
		echo "      --source dag_root_computed: $SRC_DAG" >&2
		echo "      HEAD     dag_root_computed: $HEAD_DAG" >&2
		if [ "$SRC_DAG" != "$HEAD_DAG" ]; then
			echo "      The two DIFFER — signing this file would inscribe a value that the" >&2
			echo "      published anchor-source.json does not contain (silent receipt" >&2
			echo "      url/sha256 divergence). anchor-source.json's artifacts branch hashes" >&2
			echo "      live feeds that the 5-minute crons rewrite, so any recompose after" >&2
			echo "      the commit produces a different dag_root." >&2
		else
			echo "      dag_root matches but the BYTES differ (formatting/timestamp field)." >&2
			echo "      The receipt binds url+sha256 of the published bytes, so this still" >&2
			echo "      diverges from what the site serves." >&2
		fi
	fi
	echo "      Fix: commit + push + deploy the intended anchor-source.json first" >&2
	echo "      (scripts/operator-local/commit-anchor-source.sh --expect-cycle=<N+1>," >&2
	echo "      = step 6 of docs/CYCLE_GATE.md's runbook), then re-run this script." >&2
	if [ "$ALLOW_UNCOMMITTED" -eq 1 ]; then
		echo "      --allow-uncommitted given → continuing anyway. This preview is NOT" >&2
		echo "      valid material for a real cycle broadcast." >&2
	else
		echo "      (--allow-uncommitted overrides this guard for off-cycle experiments only.)" >&2
		exit 9
	fi
fi

# ---- published-copy guard (2026-07-31 walkthrough re-verification) ----
# Only meaningful once the block above proved --source == local HEAD; if that
# guard didn't pass we either already exited 9, or --allow-uncommitted was
# given (an explicitly off-cycle experiment where "does the live site serve
# this" isn't the question being asked). See the header's "WHY the
# published-copy guard" section for the full incident rationale.
if [ "$GUARD_STATUS" = "match" ]; then
	echo
	echo "── published-copy guard — the live site must already serve these committed bytes ──"
	if [ "$SKIP_PUBLISHED_CHECK" -eq 1 ]; then
		echo "  ⚠ --skip-published-check given — NOT verifying the live public copy." >&2
		echo "    Only safe for deliberate offline/degraded use; a real cycle broadcast" >&2
		echo "    should confirm the public site already serves these bytes." >&2
	else
		PUBLISHED_SOURCE_URL="${ANCHOR_SOURCE_URL:-https://metal.freedom-yield.com/api/anchor-source.json}"
		CURL_BIN="${FYD_CURL:-curl}"
		# Cache-bust: caddy/Caddyfile serves /api/*.json with
		# `Cache-Control: public, max-age=120, must-revalidate`, and the CF edge
		# in front of it now caches that response too (2026-07-17 edge-cache
		# fix), so a plain GET run right after push+deploy can still return an
		# edge-cached copy up to 2 minutes stale — exactly the silent
		# divergence this guard exists to catch. A unique query string is a
		# normal cache-key component, so it defeats the edge cache regardless
		# of either side's Cache-Control headers; the no-cache request headers
		# below are sent too, but as belt-and-suspenders only — a bare
		# `Cache-Control: no-cache` REQUEST header is not guaranteed to bypass
		# a shared/edge cache by itself.
		CACHE_BUST="$(date +%s)-$$-${RANDOM}"
		PUB_TMP="$(mktemp "${TMPDIR:-/tmp}/fya-published-anchor-source.XXXXXX")"
		trap 'rm -f "$HEAD_TMP" "$PUB_TMP"' EXIT
		PUB_HTTP="$("$CURL_BIN" -sS -o "$PUB_TMP" -w '%{http_code}' --max-time 15 \
			-H 'Cache-Control: no-cache' -H 'Pragma: no-cache' \
			"${PUBLISHED_SOURCE_URL}?cb=${CACHE_BUST}" 2>/dev/null || echo "000")"
		if [ "$PUB_HTTP" != "200" ]; then
			echo "  ✗ could not fetch published copy: ${PUBLISHED_SOURCE_URL} (HTTP=${PUB_HTTP})" >&2
			echo "      Network unreachable or endpoint down — refusing to guess whether the" >&2
			echo "      live site already serves the committed bytes." >&2
			echo "      Fix: check connectivity / site health and re-run, or pass" >&2
			echo "      --skip-published-check for deliberate offline/degraded use only." >&2
			exit 10
		fi
		if ! jq empty "$PUB_TMP" >/dev/null 2>&1; then
			echo "  ✗ published copy at ${PUBLISHED_SOURCE_URL} is not valid JSON" >&2
			echo "      Fix: investigate the public endpoint, then re-run." >&2
			exit 10
		fi
		PUB_DAG="$(jq -r '.dag_root_computed // empty' "$PUB_TMP" 2>/dev/null || true)"
		COMMITTED_DAG="$(jq -r '.dag_root_computed // empty' "$SOURCE_PATH" 2>/dev/null || true)"
		if [ -z "$PUB_DAG" ] || [ "$PUB_DAG" != "$COMMITTED_DAG" ]; then
			echo "  ✗ published copy does NOT match committed bytes (stale publish / propagation lag)" >&2
			echo "      committed  dag_root_computed: ${COMMITTED_DAG:-?}" >&2
			echo "      published  dag_root_computed: ${PUB_DAG:-?}" >&2
			echo "      Fix: push + deploy (docs/CYCLE_GATE.md step 6), wait for propagation" >&2
			echo "      (the /api/*.json edge cache is up to 120s), then re-run this script." >&2
			echo "      (--skip-published-check overrides this guard for offline/degraded use only.)" >&2
			exit 10
		fi
		echo "  ✓ published copy matches committed bytes — the receipt's url+sha256 will agree"
	fi
fi

echo
echo "── [2/5] values to be inscribed (read from the file above, not recomposed) ──"
SCHEMA_VER="$(jq -r '.schema_version' "$SOURCE_PATH")"
CYC="$(jq -r '.observations_branch.cycle_number_observed' "$SOURCE_PATH")"
PREFIX="fya${SCHEMA_VER}c${CYC}"
jq -r --arg prefix "$PREFIX" '
  "  dag_root_computed (memo \($prefix):…):  \(.dag_root_computed)",
  "  cycle_number_observed:  \(.observations_branch.cycle_number_observed)"
' "$SOURCE_PATH"
echo "  ✓ cycle number (derived from $SOURCE_PATH) = $CYC  (schema major = $SCHEMA_VER, memo prefix = $PREFIX)"

echo
echo "── [3/5] sign-anchor-event --chain=mainnet-a --dry-run  (NO broadcast, no token) ──"
# sign-anchor-event.sh reads xpr-account / anchor-sink / xpr-quantity from
# ${FY_CONFIG_DIR:-/etc/freedom-yield}. On the Mac that default does not
# exist, and without FY_CONFIG_DIR the child exits 3 — which, under the old
# `> "$DRYLOG"` redirect, left a 0-byte dry-run log that only failed much
# later at gate 4 (2026-07-31 audit, C1). Check up front instead.
CONFIG_DIR="${FY_CONFIG_DIR:-/etc/freedom-yield}"
echo "  config dir: $CONFIG_DIR"
MISSING_CFG=""
for f in xpr-account anchor-sink; do
	[ -r "${CONFIG_DIR}/${f}" ] || MISSING_CFG="${MISSING_CFG} ${f}"
done
if [ -n "$MISSING_CFG" ]; then
	echo "ERROR: broadcast config incomplete in ${CONFIG_DIR} — missing:${MISSING_CFG}" >&2
	echo "       Re-invoke with the mainnet config dir, e.g.:" >&2
	echo "         FY_CONFIG_DIR=\$HOME/${FYD_BROADCAST_CONFIG_REL} HOME=~/${FYD_KEYSTORE_MAINNET_REL} \\" >&2
	echo "           bash scripts/preview-cycle-anchor-broadcast.sh --source=${SOURCE_PATH} --testnet-tx-id=${TESTNET_TX_ID}" >&2
	echo "       (FY_CONFIG_DIR must come BEFORE HOME= on that line — see docs/CYCLE_GATE.md step 7.)" >&2
	exit 3
fi
if [ "$DRYLOG_IN_WORK_DIR" = "1" ]; then
	if ! DRYLOG_WORK_DIR="$(fyd_ensure_transition_work_dir)"; then
		echo "ERROR: the transition work dir is not usable (its reason is above) — no dry-run log was written" >&2
		exit 4
	fi
	DRYLOG="${DRYLOG_WORK_DIR}/${FYD_MAINNET_DRYRUN_LOG_REL##*/}"
	# a file left by an earlier run keeps its own mode when rewritten: start from none
	rm -f -- "$DRYLOG"
fi
( umask 077 && bash scripts/sign-anchor-event.sh --chain=mainnet-a --anchor-source="$SOURCE_PATH" --dry-run > "$DRYLOG" )
if [ ! -s "$DRYLOG" ] || ! jq -e '.tx' "$DRYLOG" >/dev/null 2>&1; then
	echo "ERROR: dry-run log is empty or has no .tx: $DRYLOG ($(wc -c < "$DRYLOG" | tr -d ' ') bytes)" >&2
	echo "       Refusing to hand an unusable file to safe-broadcast's gate 4." >&2
	exit 4
fi
echo "  ✓ dry-run-log written: $DRYLOG ($(wc -c < "$DRYLOG" | tr -d ' ') bytes)"
echo "  ── EXACT memos to be inscribed (expect 4: ${PREFIX}-{id,ob,ar} + ${PREFIX}) ──"
jq -r '.tx.actions[] | "    memo=\(.data.memo // "?")"' "$DRYLOG" 2>/dev/null || cat "$DRYLOG"
MEMOS=$(jq -r '.tx.actions[] | .data.memo // empty' "$DRYLOG" 2>/dev/null | grep -c '^fya' || true)
echo "  memo count (expect 4): ${MEMOS:-?}"
# Read authorization off the ACTION objects (`.tx.actions[]`), not off a
# recursive `select(has("memo"))` — `memo` lives inside `.data`, so the old
# recursive form only ever matched the data objects and printed "?@?" for
# actor@permission. Gate 2 requires the operator to NAME actor+permission, so
# this line has to show the real values.
# The expectation is read from the public anchor record and checked BEFORE it is shown (functions
# pv_* above). --skip-published-check does not skip this. 13 = cannot read, 14 = MISMATCH.
PV_HISTORY_TMP="$(mktemp "${TMPDIR:-/tmp}/fya-public-anchor-history.XXXXXX")"
PV_RECEIPT_TMP="$(mktemp "${TMPDIR:-/tmp}/fya-public-anchor-receipt.XXXXXX")"
trap 'rm -f -- "$HEAD_TMP" ${PUB_TMP:+"$PUB_TMP"} "$PV_HISTORY_TMP" "$PV_RECEIPT_TMP"' EXIT
PV_VERIFY_RC=0
pv_verify_against_public_record "$DRYLOG" "$CONFIG_DIR" || PV_VERIFY_RC=$?
if [ "$PV_VERIFY_RC" -eq 14 ]; then
	echo "  ✗ MISMATCH — the public anchor record, the config and the dry-run do not agree (lines above)." >&2
	echo "    do not unlock, do not authorize; the operator decides which one is right (exit 14)" >&2
	exit 14
elif [ "$PV_VERIFY_RC" -ne 0 ]; then
	echo "  ✗ the expectation cannot be read from the public anchor record (reason above) — nothing compared." >&2
	echo "    do not unlock, do not authorize; check the site's health and re-run 7b (exit 13)" >&2
	exit 13
fi
echo "  ── recipients / auth (expect, from the public anchor record of tx ${PV_EXPECT_TX_ID:0:12}…: ${PV_EXPECT_ACTOR}@${PV_EXPECT_PERMISSION} → ${PV_EXPECT_SINK}, 0.0001 XPR ×4) ──"
jq -r '.tx.actions[] |
  "    \(.authorization[0].actor // "?")@\(.authorization[0].permission // "?") → \(.data.to // "?")  \(.data.quantity // "?")"' \
  "$DRYLOG" 2>/dev/null | sort -u || true
echo "  ✓ the dry-run's authorization and sink match the public anchor record and the config"

echo
echo "── [4/5] read-only gate pre-checks (safe-broadcast enforces these for real) ──"
# Same lookup as bin/safe-broadcast gate 1 (helpers above): a check mark only
# when that gate would resolve this tx; refused/unresolvable -> MISS.
G1=MISS
if ! command -v curl >/dev/null 2>&1; then
	G1=ERR
elif [ "$G1_LOOKUP_OK" = "1" ]; then
	G1_JSON=""
	while IFS= read -r _base; do
		[ -n "$_base" ] || continue
		if G1_JSON="$(sb_history_lookup "$_base" "$TESTNET_TX_ID" "$TESTNET_TRY_V2" "$TESTNET_ID_MODE")"; then
			G1="$(printf '%s' "$G1_JSON" | jq -r '.block_num // .actions[0].block_num // "MISS"' 2>/dev/null || echo ERR)"
			break
		fi
	done <<-BASES
	$TESTNET_HISTORY_BASES
	BASES
fi
echo "  gate1 testnet-tx ${TESTNET_TX_ID:0:8}…  block_num: $G1  $([ "$G1" != MISS ] && [ "$G1" != ERR ] && echo '✓' || echo '(verify)')"
if [ "$XPR_TESTNET_RPC_REFUSED" = "1" ]; then
  echo "  ✗ gate1 WILL REFUSE: XPR_TESTNET_RPC='${XPR_TESTNET_RPC}' is not one of the testnet profile's history bases — unset it"
fi
if command -v proton >/dev/null 2>&1; then
  CID=$(proton chain:info 2>/dev/null | jq -r '.chain_id // empty' 2>/dev/null || true)
  echo "  gate3 proton chain_id:  ${CID:-?}  $([ "${CID:-}" = "$EXPECTED_CHAIN_ID" ] && echo "✓ mainnet ${EXPECTED_CHAIN_ID:0:8}…" || echo '(verify at broadcast)')"
  [ -z "${FYD_A_CHAIN_PROFILE_MAINNET:-}" ] || echo "  chain profile (mainnet): $MAINNET_PROFILE_NAME — gate 3 also checks proton-cli's endpoint host against its node_hosts"
else
  echo "  gate3 proton: not on PATH in this shell (safe-broadcast checks chain_id at broadcast time)"
fi
# Absence of THIS cycle's anchor — the same question, asked of the same code,
# that 7c's check A asks. Anything but exit 0 (a child that is missing or
# cannot run is 127/126) stops the preview BEFORE the operator is asked to
# unlock or authorize. The prefix is read from the dry-run log, the exact
# memo shape that would be signed; unreadable or empty -> stop (safe side).
ABSENT_RC=0
ABSENT_OUT=""
ABSENT_PREFIX="$(jq -er '.memo_prefix' "$DRYLOG" 2>/dev/null)" || ABSENT_PREFIX=""
if [ -z "$ABSENT_PREFIX" ]; then
	ABSENT_RC=1
	echo "  ✗ absence: the dry-run log has no memo_prefix — cannot ask the question" >&2
else
	ABSENT_OUT="$(bash "$ABSENT_CHECK_SCRIPT" --chain=mainnet-a --memo-prefix="$ABSENT_PREFIX")" || ABSENT_RC=$?
fi
if [ "$ABSENT_RC" -eq 0 ]; then
	echo "  absence ${ABSENT_PREFIX}  ✓ ${ABSENT_OUT}"
else
	echo "  ✗ absence check exit ${ABSENT_RC} — this cycle's absence is NOT proven (reason above)" >&2
	echo "    do not unlock, do not authorize; report to the operator (exit 12)" >&2
	exit 12
fi

echo
echo "── [5/5] STAGE 2 — broadcast command (review + authorize FIRST; do NOT auto-run here) ──"
# R16 (bin/safe-broadcast gate-2/2b): the operator token must be CHAIN- and
# CONTENT-bound JSON, not a bare `touch` — an unbound/legacy token is REFUSED
# unconditionally for mainnet (fail-closed). Bind it to the EXACT tx already
# composed and displayed above ($DRYLOG's .tx), so authorization cannot drift
# to a different shape between review and broadcast.
#
# Both blocks below run on the OPERATOR'S MAC — the same machine this script
# ran on: sign-anchor-event.sh's real (non-dry-run) broadcast path enforces a
# signing-host assertion (exit 7 anywhere but the Mac) because the anchor key
# never leaves the Mac. Since [1/5] proved $SOURCE_PATH equals the committed
# bytes, STAGE 2 signs exactly what this preview displayed.
TOKEN_TX_SHA256="$(jq -c .tx "$DRYLOG" | sha256_pipe)"
# The token goes where the readers look (bin/safe-broadcast gate 2, the tier-1 guard): the work dir under
# the LOGIN home, printed as an absolute path (a `~` after `=` or in a command with a HOME= prefix would not
# expand to it).
if ! TOKEN_WORK_DIR="$(fyd_resolve_transition_work_dir)"; then
	echo "ERROR: the transition work dir cannot be resolved (reason above) — the token's place is unknown" >&2
	exit 4
fi
TOKEN_FILE_PRINTED="${TOKEN_WORK_DIR}/${FYD_BROADCAST_TOKEN_REL##*/}"
echo "  token tx_sha256 (binds to THIS exact tx): $TOKEN_TX_SHA256"
cat <<CMD
    HOME=~/${FYD_KEYSTORE_MAINNET_REL} proton key:unlock
    # Token (gate-2/2b, R16: chain+tx-bound, a bare touch is REFUSED for mainnet) and
    # the broadcast are ONE line: the non-interactive token is valid 60 s from the
    # moment it is written. --non-interactive = no word is typed; the CONFIRMATION
    # block is still printed to stderr.
    printf '{"chain":"mainnet-a","tx_sha256":"%s"}' "$TOKEN_TX_SHA256" > $TOKEN_FILE_PRINTED && \\
    FY_CONFIG_DIR=\$HOME/${FYD_BROADCAST_CONFIG_REL} HOME=~/${FYD_KEYSTORE_MAINNET_REL} \\
      bash scripts/sign-anchor-event.sh \\
        --chain=mainnet-a \\
        --anchor-source=$SOURCE_PATH \\
        --testnet-tx-id=$TESTNET_TX_ID \\
        --dry-run-log=$DRYLOG \\
        --non-interactive
CMD

echo
echo "════ STAGE 1 complete. NOTHING was broadcast, NOTHING was recomposed. ════"
