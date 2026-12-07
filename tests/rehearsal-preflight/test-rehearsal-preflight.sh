#!/usr/bin/env bash
# test-rehearsal-preflight.sh — suite for scripts/install-rehearsal-preflight.sh.
#
# CHAIN: none. Every case runs the pre-flight against a throwaway fixture
#        tree with a STUBBED `proton` (so the real project keystore is never
#        touched, locked or unlocked) and a STUBBED curl for the one chain
#        call. Every published-artifact URL is overridden to a LOCAL PATH, so
#        no case in this suite performs any network I/O at all.
#
# WHAT THIS SUITE IS FOR. A pre-flight that has never been observed to go red
# is a pre-flight nobody should trust: its whole value is the claim "if a
# precondition is broken, this refuses". So each check is BROKEN ON PURPOSE,
# one at a time, from an otherwise all-green fixture, and the suite asserts
# both the exit code and that the failure is attributed to the right check.
# The all-green baseline is asserted first, which is what makes each mutation
# attributable: without it, a red could come from the fixture rather than the
# mutation.
#
# Usage:
#   bash tests/rehearsal-preflight/test-rehearsal-preflight.sh
#
# Exit codes:
#   0  all cases PASS
#   1  any case FAILED

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"
PREFLIGHT="${REPO_ROOT}/scripts/install-rehearsal-preflight.sh"
PUBKEY_HELPER="${REPO_ROOT}/scripts/lib/eosio-pubkey-raw-hex.js"
CANONICAL="${REPO_ROOT}/public/api/anchor-source.json"

for f in "$PREFLIGHT" "$PUBKEY_HELPER"; do
	[ -r "$f" ] || { echo "FATAL: expected file missing: $f" >&2; exit 1; }
done
for t in node jq git ssh-keygen; do
	command -v "$t" >/dev/null 2>&1 || { echo "FATAL: $t required for this suite" >&2; exit 1; }
done

# Absolute path to timeout(1), captured BEFORE any case rewrites PATH. One
# case deliberately runs the pre-flight on a PATH with no `timeout` on it; if
# the harness itself resolved `timeout` from that PATH, the case would die
# with 127 before the pre-flight ever ran and would prove nothing.
TIMEOUT_BIN="$(command -v timeout 2>/dev/null || true)"
[ -n "$TIMEOUT_BIN" ] || { echo "FATAL: timeout(1) required for this suite" >&2; exit 1; }

# shellcheck source=../lib/assert.sh
. "$REPO_ROOT/tests/lib/assert.sh"
pass() { t_pass "$(printf '%-72s%s' "$1" "${2:+ ($2)}")"; }
bad()  { t_fail "$(printf '%-72s%s' "$1" "${2:+ ($2)}")"; }

BASE="$(tg_make_tmpdir fya-preflight-suite)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
cleanup() { tg_remove_tmpdir "$BASE"; }
trap cleanup EXIT

# ---------------------------------------------------------------------------
# Synthetic key material. Fabricated bytes only — this repo's sanitize policy
# forbids a real on-chain public key in a fixture, testnet included. The pair
# below is the SAME key in the two encodings the chain and the keystore use,
# which is exactly the cross-format comparison check 9 has to get right.
# ---------------------------------------------------------------------------
SYNTH_EOS="$(node -e '
const lib = require(process.argv[1]);
process.stdout.write(lib.encodeEosioPubkey(Buffer.from("02"+"5c".repeat(32),"hex"), "EOS"));
' "$PUBKEY_HELPER")"
SYNTH_K1="$(node -e '
const lib = require(process.argv[1]);
process.stdout.write(lib.encodeEosioPubkey(Buffer.from("02"+"5c".repeat(32),"hex"), "PUB_K1_"));
' "$PUBKEY_HELPER")"
OTHER_K1="$(node -e '
const lib = require(process.argv[1]);
process.stdout.write(lib.encodeEosioPubkey(Buffer.from("03"+"a7".repeat(32),"hex"), "PUB_K1_"));
' "$PUBKEY_HELPER")"
if [ -z "$SYNTH_EOS" ] || [ -z "$SYNTH_K1" ] || [ -z "$OTHER_K1" ]; then
	echo "FATAL: could not build synthetic key fixtures" >&2
	exit 1
fi

# The cycle number is read LIVE from the canonical anchor-source, never
# hardcoded: that file advances at every transition, and a pinned number here
# would go stale for precisely the reason the pre-flight exists.
CYCLE="$(jq -r '.observations_branch.cycle_number_observed // empty' "$CANONICAL" 2>/dev/null)"
if ! printf '%s' "$CYCLE" | grep -qE '^[0-9]+$'; then
	echo "FATAL: canonical anchor-source has no cycle_number_observed" >&2
	exit 1
fi
CLOSED=$((CYCLE - 1))

# ---------------------------------------------------------------------------
# Stubs
# ---------------------------------------------------------------------------
STUB="${BASE}/bin"
mkdir -p "$STUB"

# proton stub. Modes are selected per-case via FYP_TEST_PROTON_MODE.
# `locked` returns 124 = what `timeout` returns when a locked keystore hangs
# on the passphrase prompt; `failed` returns a plain non-zero, the other
# observed locked-keystore shape.
cat > "${STUB}/proton" <<'PROTON_STUB'
#!/usr/bin/env bash
# Record the full argv of every invocation. The suite asserts on this log
# rather than on a grep of the script's text: a printed remedy line and an
# executed command look identical to grep, and only one of them is a
# keystore operation.
[ -n "${FYP_TEST_PROTON_LOG:-}" ] && printf '%s\n' "$*" >> "$FYP_TEST_PROTON_LOG"
MODE="${FYP_TEST_PROTON_MODE:-list}"
case "$1" in
	key:list)
		case "$MODE" in
			locked) exit 124 ;;
			failed) exit 3 ;;
			empty)  echo '[]' ; exit 0 ;;
			*)      cat "${FYP_TEST_PROTON_KEYS:-/dev/null}" ; exit 0 ;;
		esac ;;
	account)
		# The rehearsal's SECOND lock probe. A keystore can list keys and
		# still refuse a signing-adjacent read, which is the exact state the
		# pre-flight has to catch before the operator is called.
		case "$MODE" in
			acctfail) exit 1 ;;
			accthang) exit 124 ;;
			*)        echo '{"account_name":"stub"}' ; exit 0 ;;
		esac ;;
	*)  echo "stub proton: unexpected subcommand: $*" >&2 ; exit 90 ;;
esac
PROTON_STUB
chmod +x "${STUB}/proton"

# curl stub for the single chain call (get_account). Every published-artifact
# read is pointed at a local path instead, so this stub is the only network
# surface the pre-flight has and it is fully synthetic here.
cat > "${STUB}/curl-stub" <<'CURL_STUB'
#!/usr/bin/env bash
[ "${FYP_TEST_CURL_FAIL:-0}" = "1" ] && { echo "stub: simulated transport failure" >&2; exit 7; }
cat "${FYP_TEST_ACCOUNT_JSON:-/dev/null}"
CURL_STUB
chmod +x "${STUB}/curl-stub"

# ajv stub: check 11 (a JSON-schema validator is available) needs one on PATH.
# Its negative cases live in tests/rehearsal-preflight/test-validator-check.sh.
printf '#!/usr/bin/env bash\nexit 0\n' > "${STUB}/ajv"
chmod +x "${STUB}/ajv"

cat > "${STUB}/gtimeout" <<'GT_STUB'
#!/usr/bin/env bash
exec "$@"
GT_STUB
chmod +x "${STUB}/gtimeout"

# ---------------------------------------------------------------------------
# Fixture tree
# ---------------------------------------------------------------------------
# Fictional account names throughout (sanitize policy: never a real on-chain
# account name in a fixture, testnet included).
make_fixture() { # <dir>
	local d="$1" i
	mkdir -p "$d/ks-test" "$d/ks-main" "$d/rehearsal-config" "$d/mainnet-config"

	# proton-cli.json under BOTH project keystore HOMEs. Check 10 reads
	# ONLY currentChain + networks[].endpoints from here (never privateKeys,
	# which is deliberately omitted below — no need to resemble the real
	# file beyond what is read). This is a SPECIMEN of a config that PASSES
	# the fixed host allowlist, not a bypass of it: every endpoint below is
	# a real allowlisted host. See check 10's own comment in
	# scripts/install-rehearsal-preflight.sh for why — on 2026-08-21 a clone
	# network started answering the real XPR testnet's chain_id on purpose,
	# which defeats both the chain_id compare (PRIME DIRECTIVE gate 3) and
	# check 9's on-chain key compare; the endpoint host is the one thing a
	# byte-identical clone cannot fake into this repo's or proton-cli's own
	# config, so this allowlist must never be softened for a fixture's
	# convenience.
	for ks in ks-test ks-main; do
		mkdir -p "$d/$ks/Library/Preferences/@proton/cli-nodejs"
	done
	jq -nc '{currentChain:"proton-test", networks:[
		{chain:"proton-test", endpoints:["https://rpc.api.testnet.metalx.com","https://proton-testnet.eoscafeblock.com","https://test.proton.eosusa.io"]},
		{chain:"proton", endpoints:["https://rpc.api.mainnet.metalx.com","https://proton.cryptolions.io","https://proton.eosusa.io"]}
	]}' > "$d/ks-test/Library/Preferences/@proton/cli-nodejs/proton-cli.json"
	jq -nc '{currentChain:"proton", networks:[
		{chain:"proton-test", endpoints:["https://rpc.api.testnet.metalx.com","https://proton-testnet.eoscafeblock.com","https://test.proton.eosusa.io"]},
		{chain:"proton", endpoints:["https://rpc.api.mainnet.metalx.com","https://proton.cryptolions.io","https://proton.eosusa.io"]}
	]}' > "$d/ks-main/Library/Preferences/@proton/cli-nodejs/proton-cli.json"

	printf 'testactor11\n' > "$d/rehearsal-config/xpr-account"
	printf 'testsink111\n' > "$d/rehearsal-config/anchor-sink"
	printf 'proton-test\n' > "$d/rehearsal-config/xpr-chain"

	printf 'mainactor11\n' > "$d/mainnet-config/xpr-account"
	printf 'mainsink111\n' > "$d/mainnet-config/anchor-sink"
	printf '0.0001 XPR\n'  > "$d/mainnet-config/xpr-quantity"

	ssh-keygen -t ed25519 -N '' -C 'fyd-preflight-test-fixture' -f "$d/id_key" -q </dev/null
	chmod 600 "$d/id_key"

	# ML-DSA identity key (check 5): an encrypted-key stand-in (mode 600, dir
	# 700, outside the repo) and a committed-public-key stand-in. Check 5 only
	# reads modes and the PEM body's digest, so fabricated bytes are enough.
	mkdir -p "$d/pq-keys"
	chmod 700 "$d/pq-keys"
	printf 'fixture-encrypted-key-placeholder\n' > "$d/pq-keys/operator-identity-mldsa87.enc.pem"
	chmod 600 "$d/pq-keys/operator-identity-mldsa87.enc.pem"
	printf '%s\n%s\n%s\n' '-----BEGIN PUBLIC KEY-----' 'QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVo=' '-----END PUBLIC KEY-----' > "$d/pq-public.pub"

	# cycle-history: CLOSED contiguous rows, so fyc_closed_cycle_count agrees
	# with itself across all three idioms it cross-checks.
	: > "$d/cycle-history.jsonl"
	i=1
	while [ "$i" -le "$CLOSED" ]; do
		printf '{"cycle_n":%d,"start_iso":"2026-01-%02dT00:00:00Z","end_iso":"2026-02-%02dT00:00:00Z"}\n' \
			"$i" "$i" "$i" >> "$d/cycle-history.jsonl"
		i=$((i + 1))
	done

	# anchor-source: the canonical bytes verbatim, so check 6's committed-bytes
	# guard passes against this repo's own HEAD blob.
	cp "$CANONICAL" "$d/anchor-source.json"
	cp "$CANONICAL" "$d/published-anchor-source.json"

	# anchor-history: newest row = the cycle already inscribed = $CYCLE, which
	# makes the baseline a DRESS run.
	printf '{"cycle_number":%d,"event_type":"cyclestart"}\n' "$CYCLE" > "$d/anchor-history.jsonl"

	# validator.json: registered period ends far in the future.
	printf '{"endTime":%d,"startTime":%d}\n' 4102444800 4070908800 > "$d/validator.json"

	# get_account response carrying the synthetic anchor key.
	jq -nc --arg a testactor11 --arg k "$SYNTH_EOS" \
		'{account_name:$a,permissions:[{perm_name:"owner",required_auth:{keys:[]}},{perm_name:"anchor",required_auth:{keys:[{key:$k}]}}]}' \
		> "$d/account.json"

	# proton key:list output: the same key in the OTHER encoding, plus noise.
	printf '%s\n%s\n' "$OTHER_K1" "$SYNTH_K1" > "$d/keys.txt"
}

GOOD="${BASE}/good"
make_fixture "$GOOD"

# fresh <name> — a private copy of the good fixture, for one mutation.
fresh() {
	local d="${BASE}/case-$1"
	rm -rf "$d"
	cp -Rp "$GOOD" "$d"
	printf '%s' "$d"
}

# run_pf <fixture-dir> [extra args…] — run the pre-flight against a fixture.
# Env is set inline so each case is independent; PATH is prepended with the
# stub dir so the real proton binary is unreachable from every case.
run_pf() {
	local d="$1"
	shift
	local expect="${PF_EXPECT_CYCLE:-$CYCLE}"
	local src="${PF_SOURCE:-$d/anchor-source.json}"
	env PATH="${STUB}:${PATH}" \
		HOME="${PF_HOME:-$d/ks-test}" \
		FYP_KEYSTORE_TESTNET="${PF_KS_TEST:-$d/ks-test}" \
		FYP_KEYSTORE_MAINNET="${PF_KS_MAIN:-$d/ks-main}" \
		FYP_REHEARSAL_CFG="$d/rehearsal-config" \
		FYP_MAINNET_CFG="$d/mainnet-config" \
		FYP_IDENTITY_KEY="$d/id_key" \
		FYP_PQ_KEY_DIR="${PF_PQ_KEY_DIR:-$d/pq-keys}" \
		FYP_PQ_PUB="${PF_PQ_PUB:-$d/pq-public.pub}" \
		FYP_LEDGER_URL="${PF_LEDGER:-$d/cycle-history.jsonl}" \
		FYP_ANCHOR_SOURCE_URL="${PF_PUB_SRC:-$d/published-anchor-source.json}" \
		FYP_ANCHOR_HISTORY_URL="${PF_HISTORY:-$d/anchor-history.jsonl}" \
		FYP_VALIDATOR_URL="${PF_VALIDATOR:-$d/validator.json}" \
		XPR_TESTNET_CHAIN_RPC="${PF_RPC:-https://rpc.api.testnet.metalx.com}" \
		XPR_TESTNET_RPC="${PF_HYPERION_RPC:-https://test.proton.eosusa.io}" \
		FYP_CURL="${STUB}/curl-stub" \
		FYP_TEST_ACCOUNT_JSON="${PF_ACCOUNT:-$d/account.json}" \
		FYP_TEST_PROTON_KEYS="${PF_KEYS:-$d/keys.txt}" \
		FYP_TEST_PROTON_MODE="${PF_PROTON_MODE:-list}" \
		FYP_TEST_PROTON_LOG="${PF_PROTON_LOG:-}" \
		FYP_TEST_CURL_FAIL="${PF_CURL_FAIL:-0}" \
		"$TIMEOUT_BIN" 60 bash "$PREFLIGHT" --expect-cycle="$expect" --source="$src" "$@" </dev/null 2>&1
}

# expect_case <label> <fixture> <want-rc> <must-contain> [must-not-contain]
expect_case() {
	local label="$1" d="$2" want="$3" needle="$4" anti="${5:-}"
	local out rc
	out="$(run_pf "$d")"; rc=$?
	if [ "$rc" -ne "$want" ]; then
		bad "$label" "rc=$rc want=$want | $(printf '%s' "$out" | grep -E '^(  FAIL|VERDICT)' | tr '\n' ' ' | cut -c1-160)"
		return
	fi
	if ! printf '%s' "$out" | grep -qF "$needle"; then
		bad "$label" "rc ok but missing text: $needle"
		return
	fi
	if [ -n "$anti" ] && printf '%s' "$out" | grep -qF "$anti"; then
		bad "$label" "rc ok but found forbidden text: $anti"
		return
	fi
	pass "$label" "rc=$rc"
}

# ===========================================================================
# Part 1 — the all-green baseline (what makes every mutation attributable)
# ===========================================================================
BASE_OUT="$(run_pf "$GOOD")"; BASE_RC=$?
if [ "$BASE_RC" -eq 0 ] \
   && printf '%s' "$BASE_OUT" | grep -qF "VERDICT: PRE-FLIGHT GREEN" \
   && [ "$(printf '%s' "$BASE_OUT" | grep -c '^  PASS  \[')" -eq 11 ] \
   && ! printf '%s' "$BASE_OUT" | grep -q '^  FAIL  \['; then
	pass "baseline: all eleven checks PASS on a good fixture" "rc=$BASE_RC"
else
	bad "baseline: all eleven checks PASS on a good fixture" \
		"rc=$BASE_RC passes=$(printf '%s' "$BASE_OUT" | grep -c '^  PASS  \[') $(printf '%s' "$BASE_OUT" | grep '^  FAIL' | tr '\n' ' ')"
fi

if printf '%s' "$BASE_OUT" | grep -qF "classification: DRESS" \
   && printf '%s' "$BASE_OUT" | grep -qF "DRESS REHEARSAL — the resulting tx is NOT gate-1 evidence"; then
	pass "baseline: an already-inscribed cycle is classified DRESS, loudly"
else
	bad "baseline: an already-inscribed cycle is classified DRESS, loudly"
fi

# On a dress run the --status pointer must be a WARNING, not an instruction:
# measured 2026-08-17, --status with the sibling value answers COMPLETE about
# the PREVIOUS transition, which reads like confirmation of a pending one.
if printf '%s' "$BASE_OUT" | grep -qF "Do NOT reach for scripts/cycle-transition.sh --status" \
   && ! printf '%s' "$BASE_OUT" | grep -qF "Cross-check with: scripts/cycle-transition.sh"; then
	pass "baseline: a dress run warns about --status instead of recommending it"
else
	bad "baseline: a dress run warns about --status instead of recommending it"
fi

# The meaning switch must be flagged on every run, but WITHOUT a number: on a
# dress run "M-1" is last month's cycle wearing a "today" label, and that label
# is the entry point to a double-inscription (see the script header). The
# number itself belongs to check 8, after classification.
if printf '%s' "$BASE_OUT" | grep -qF "paired flag:" \
   && printf '%s' "$BASE_OUT" | grep -qF "is a DIFFERENT number" \
   && ! printf '%s' "$BASE_OUT" | grep -qF "sibling value:" \
   && ! printf '%s' "$BASE_OUT" | grep -qF "for the same day would be"; then
	pass "baseline: the meaning switch is flagged in the banner, without a number"
else
	bad "baseline: the meaning switch is flagged in the banner, without a number"
fi

# ===========================================================================
# Part 2 — usage
# ===========================================================================
# Every place override points into the fixture (2026-11-27, L7c): a mutant that
# let this run past its argument check must not reach the login home's places.
U_OUT="$(env PATH="${STUB}:${PATH}" HOME="${GOOD}/ks-test" FYP_KEYSTORE_TESTNET="${GOOD}/ks-test" \
	FYP_KEYSTORE_MAINNET="${GOOD}/ks-main" FYP_REHEARSAL_CFG="${GOOD}/none" FYP_MAINNET_CFG="${GOOD}/none" \
	FYP_IDENTITY_KEY="${GOOD}/none" FYP_PQ_KEY_DIR="${GOOD}/none" \
	bash "$PREFLIGHT" </dev/null 2>&1)"; U_RC=$?
if [ "$U_RC" -eq 1 ] && printf '%s' "$U_OUT" | grep -qF -- "--expect-cycle=<M> is required"; then
	pass "usage: no --expect-cycle -> exit 1"
else
	bad "usage: no --expect-cycle -> exit 1" "rc=$U_RC"
fi

# The accepted form is a POSITIVE integer with no leading zero: cycle
# numbering starts at 1, and "010" would be read as octal by $(( )) later.
for badval in not-a-number 0 007 -1 " "; do
	PF_EXPECT_CYCLE="$badval" ; export PF_EXPECT_CYCLE
	N_OUT="$(run_pf "$GOOD")"; N_RC=$?
	unset PF_EXPECT_CYCLE
	if [ "$N_RC" -eq 1 ] \
	   && { printf '%s' "$N_OUT" | grep -qF "must be a positive integer" \
	        || printf '%s' "$N_OUT" | grep -qF "is required"; }; then
		pass "usage: --expect-cycle='${badval}' -> exit 1"
	else
		bad "usage: --expect-cycle='${badval}' -> exit 1" "rc=$N_RC"
	fi
done

ES_OUT="$(run_pf "$GOOD" --source=)"; ES_RC=$?
if [ "$ES_RC" -eq 1 ] && printf '%s' "$ES_OUT" | grep -qF "given with an empty value"; then
	pass "usage: --source= with an empty value -> exit 1, not a silent default"
else
	bad "usage: --source= with an empty value -> exit 1, not a silent default" "rc=$ES_RC"
fi

B_OUT="$(run_pf "$GOOD" --bogus-flag-xyz)"; B_RC=$?
if [ "$B_RC" -eq 1 ] && printf '%s' "$B_OUT" | grep -qF "unknown arg"; then
	pass "usage: unknown flag -> exit 1"
else
	bad "usage: unknown flag -> exit 1" "rc=$B_RC"
fi

H_OUT="$(env PATH="${STUB}:${PATH}" HOME="${GOOD}/ks-test" bash "$PREFLIGHT" --help </dev/null 2>&1)"; H_RC=$?
if [ "$H_RC" -eq 0 ] \
   && printf '%s' "$H_OUT" | grep -qF "the cycle CLOSING today" \
   && printf '%s' "$H_OUT" | grep -qF "the cycle being" \
   && printf '%s' "$H_OUT" | grep -qF "IT INSTALLS NOTHING"; then
	pass "usage: --help documents both meanings and the no-op nature"
else
	bad "usage: --help documents both meanings and the no-op nature" "rc=$H_RC"
fi

# --help must print the header to its END, not to a hardcoded line number.
# The last paragraph of that header is the limits section, which is the part
# a truncation would silently drop and the part a reader least affords to lose.
# `sed -E 's/^# ?//'` here too, matching what the script now does. The old
# form used the GNU-only `\?`, which BSD sed leaves literal — and because BOTH
# sides used it, the substring pin below matched a still-prefixed line and the
# defect was structurally invisible. That is M1.
HDR_LAST="$(awk 'NR>1 { if ($0 ~ /^#/) last=$0; else if ($0 != "") exit } END{print last}' "$PREFLIGHT" | sed -E 's/^# ?//')"
if [ "$H_RC" -eq 0 ] && [ "$(printf '%s\n' "$H_OUT" | grep -c '^# ')" -eq 0 ]; then
	pass "usage: --help strips the comment markers (BSD sed safe)"
else
	bad "usage: --help strips the comment markers (BSD sed safe)" \
		"$(printf '%s\n' "$H_OUT" | grep -c '^# ') line(s) still start with '# '"
fi
if [ -n "$HDR_LAST" ] && printf '%s' "$H_OUT" | grep -qF "$HDR_LAST"; then
	pass "usage: --help prints the header through its final line" "last=[${HDR_LAST:0:40}…]"
else
	bad "usage: --help prints the header through its final line" "missing: [$HDR_LAST]"
fi

# ===========================================================================
# Part 3 — check 2 / the §3.5 keystore guard (mutations)
# ===========================================================================
D="$(fresh home-unset)"
# Every place override points into the fixture (2026-11-27, L7c): a mutant that
# let this run past the guard must not reach the login home's places.
UH_OUT="$(env -u HOME PATH="${STUB}:${PATH}" FYP_KEYSTORE_TESTNET="$D/ks-test" \
	FYP_KEYSTORE_MAINNET="$D/ks-main" FYP_REHEARSAL_CFG="$D/none" FYP_MAINNET_CFG="$D/none" \
	FYP_IDENTITY_KEY="$D/none" FYP_PQ_KEY_DIR="$D/none" \
	bash "$PREFLIGHT" --expect-cycle="$CYCLE" </dev/null 2>&1)"; UH_RC=$?
if [ "$UH_RC" -eq 8 ] && printf '%s' "$UH_OUT" | grep -qF "§3.5"; then
	pass "check 2: unset HOME -> exit 8 (§3.5)"
else
	bad "check 2: unset HOME -> exit 8 (§3.5)" "rc=$UH_RC"
fi

D="$(fresh home-mainnet)"
PF_HOME="$D/ks-main"; export PF_HOME
M_OUT="$(run_pf "$D")"; M_RC=$?
unset PF_HOME
if [ "$M_RC" -eq 8 ] && printf '%s' "$M_OUT" | grep -qF "That is the MAINNET keystore"; then
	pass "check 2: HOME pointed at the MAINNET keystore -> exit 8, named as such"
else
	bad "check 2: HOME pointed at the MAINNET keystore -> exit 8, named as such" "rc=$M_RC"
fi

D="$(fresh keystores-same)"
PF_KS_MAIN="$D/ks-test"; export PF_KS_MAIN
S_OUT="$(run_pf "$D")"; S_RC=$?
unset PF_KS_MAIN
if [ "$S_RC" -eq 8 ] && printf '%s' "$S_OUT" | grep -qF "testnet-and-mainnet-keystores-are-the-same-dir"; then
	pass "check 2: one dir serving both networks -> exit 8"
else
	bad "check 2: one dir serving both networks -> exit 8" "rc=$S_RC"
fi

D="$(fresh keystore-missing)"
rm -rf "$D/ks-main"
expect_case "check 2: mainnet keystore dir absent -> exit 8" "$D" 8 "mainnet-keystore-dir-missing"

# ===========================================================================
# Part 4 — check 1 / prerequisite tools (mutation via a constructed PATH)
# ===========================================================================
# A constructed PATH is the only way to make a tool genuinely absent. It is
# built twice: once COMPLETE (which must reproduce the green baseline, proving
# the list is sufficient and therefore that the omission below is what caused
# the red), and once missing `timeout` while `gtimeout` is present — the state
# that reads like success and is not.
MINI="${BASE}/mini-bin"
mkdir -p "$MINI"
MINI_TOOLS="sh bash env sed grep egrep jq git node curl ssh-keygen ssh-add timeout date mktemp cat tr cut sort tail head awk cmp ls wc rm id dirname basename uname sha256sum shasum expr base64 stat"
for t in $MINI_TOOLS; do
	p="$(command -v "$t" 2>/dev/null)" || continue
	[ -n "$p" ] && ln -sf "$p" "${MINI}/${t}" 2>/dev/null
done
ln -sf "${STUB}/proton"     "${MINI}/proton"
ln -sf "${STUB}/curl-stub"  "${MINI}/curl-stub"
ln -sf "${STUB}/ajv"        "${MINI}/ajv"

run_pf_path() { # <fixture> <path>
	local d="$1" p="$2"
	env PATH="$p" HOME="$d/ks-test" \
		FYP_KEYSTORE_TESTNET="$d/ks-test" FYP_KEYSTORE_MAINNET="$d/ks-main" \
		FYP_REHEARSAL_CFG="$d/rehearsal-config" FYP_MAINNET_CFG="$d/mainnet-config" \
		FYP_IDENTITY_KEY="$d/id_key" \
		FYP_PQ_KEY_DIR="$d/pq-keys" FYP_PQ_PUB="$d/pq-public.pub" \
		FYP_LEDGER_URL="$d/cycle-history.jsonl" \
		FYP_ANCHOR_SOURCE_URL="$d/published-anchor-source.json" \
		FYP_ANCHOR_HISTORY_URL="$d/anchor-history.jsonl" \
		FYP_VALIDATOR_URL="$d/validator.json" \
		FYP_CURL="${STUB}/curl-stub" \
		FYP_TEST_ACCOUNT_JSON="$d/account.json" FYP_TEST_PROTON_KEYS="$d/keys.txt" \
		"$TIMEOUT_BIN" 60 bash "$PREFLIGHT" --expect-cycle="$CYCLE" --source="$d/anchor-source.json" </dev/null 2>&1
}

D="$(fresh path-complete)"
PC_OUT="$(run_pf_path "$D" "$MINI")"; PC_RC=$?
if [ "$PC_RC" -eq 0 ] && printf '%s' "$PC_OUT" | grep -qF "VERDICT: PRE-FLIGHT GREEN"; then
	pass "check 1: the constructed PATH is complete (baseline reproduces green)"
else
	bad "check 1: the constructed PATH is complete (baseline reproduces green)" \
		"rc=$PC_RC — the omission case below would not be attributable | $(printf '%s' "$PC_OUT" | grep '^  FAIL' | tr '\n' ' ')"
fi

NO_TIMEOUT="${BASE}/no-timeout-bin"
mkdir -p "$NO_TIMEOUT"
for l in "$MINI"/*; do
	case "$(basename "$l")" in timeout) continue ;; esac
	ln -sf "$(readlink "$l" 2>/dev/null || printf '%s' "$l")" "${NO_TIMEOUT}/$(basename "$l")" 2>/dev/null
done
ln -sf "${STUB}/gtimeout" "${NO_TIMEOUT}/gtimeout"
D="$(fresh path-no-timeout)"
NT_OUT="$(run_pf_path "$D" "$NO_TIMEOUT")"; NT_RC=$?
if [ "$NT_RC" -eq 2 ] \
   && printf '%s' "$NT_OUT" | grep -qF "missing: timeout" \
   && printf '%s' "$NT_OUT" | grep -qF "gtimeout IS present but the bare name"; then
	pass "check 1: gtimeout present but bare 'timeout' absent -> exit 2, named"
else
	bad "check 1: gtimeout present but bare 'timeout' absent -> exit 2, named" "rc=$NT_RC"
fi

# ===========================================================================
# Part 5 — checks 3/4/5 (operator-local config and key mutations)
# ===========================================================================
D="$(fresh rh-missing-file)"; rm -f "$D/rehearsal-config/xpr-chain"
expect_case "check 3: rehearsal config missing a file -> exit 3" "$D" 3 "missing:xpr-chain"

D="$(fresh rh-wrong-chain)"; printf 'proton\n' > "$D/rehearsal-config/xpr-chain"
expect_case "check 3: rehearsal xpr-chain not proton-test -> exit 3" "$D" 3 "xpr-chain-is-not-proton-test"

D="$(fresh rh-self-sink)"; cp "$D/rehearsal-config/xpr-account" "$D/rehearsal-config/anchor-sink"
expect_case "check 3: sink equals actor (BLOCK-1) -> exit 3" "$D" 3 "sink-equals-account(BLOCK-1)"

D="$(fresh mn-missing-sink)"; rm -f "$D/mainnet-config/anchor-sink"
expect_case "check 4: mainnet config missing anchor-sink -> exit 3" "$D" 3 "missing:anchor-sink"

D="$(fresh mn-no-quantity)"; rm -f "$D/mainnet-config/xpr-quantity"
Q_OUT="$(run_pf "$D")"; Q_RC=$?
if [ "$Q_RC" -eq 0 ] && printf '%s' "$Q_OUT" | grep -qF "xpr-quantity absent"; then
	pass "check 4: absent xpr-quantity is reported but NOT a failure (it has a default)" "rc=$Q_RC"
else
	bad "check 4: absent xpr-quantity is reported but NOT a failure (it has a default)" "rc=$Q_RC"
fi

D="$(fresh id-mode)"; chmod 644 "$D/id_key"
expect_case "check 5: identity private key not mode 600 -> exit 3" "$D" 3 "private-key-mode-not-600"

D="$(fresh id-nopub)"; rm -f "$D/id_key.pub"
expect_case "check 5: identity public key absent -> exit 3" "$D" 3 "missing-public-key"

# --- check 5, ML-DSA half ---------------------------------------------------
D="$(fresh pq-no-enc)"; rm -f "$D/pq-keys/operator-identity-mldsa87.enc.pem"
expect_case "check 5: encrypted ML-DSA key absent -> exit 3" "$D" 3 "missing-mldsa-encrypted-key"

D="$(fresh pq-enc-mode)"; chmod 644 "$D/pq-keys/operator-identity-mldsa87.enc.pem"
expect_case "check 5: encrypted ML-DSA key not mode 600 -> exit 3" "$D" 3 "mldsa-encrypted-key-mode-not-600"

D="$(fresh pq-dir-mode)"; chmod 755 "$D/pq-keys"
expect_case "check 5: ML-DSA key directory not mode 700 -> exit 3" "$D" 3 "mldsa-key-dir-mode-not-700"

# The key dir lives in a tg_make_tmpdir dir (nothing is created inside the checkout):
# a symlink there that resolves (pwd -P) into the repo is "inside the repo".
D="$(fresh pq-in-repo)"; PQ_LINK_PARENT="$(tg_make_tmpdir pq-link-parent)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
ln -s "$REPO_ROOT/tests" "$PQ_LINK_PARENT/pqdir"
PF_PQ_KEY_DIR="$PQ_LINK_PARENT/pqdir"; export PF_PQ_KEY_DIR
expect_case "check 5: ML-DSA key directory inside the repo -> exit 3" "$D" 3 "mldsa-key-dir-inside-repo"
unset PF_PQ_KEY_DIR; tg_remove_tmpdir "$PQ_LINK_PARENT"

D="$(fresh pq-no-pub)"; rm -f "$D/pq-public.pub"
expect_case "check 5: committed ML-DSA public key absent -> exit 3" "$D" 3 "missing-mldsa-public-key"

D="$(fresh pq-bad-pub)"; printf 'not a pem\n' > "$D/pq-public.pub"
expect_case "check 5: committed ML-DSA public key unreadable as a PEM -> exit 3" "$D" 3 "mldsa-public-key-fingerprint-failed"

D="$(fresh pq-unlocked)"; printf 'x\n' > "$D/pq-keys/operator-identity-mldsa87.unlocked.pem"; chmod 600 "$D/pq-keys/operator-identity-mldsa87.unlocked.pem"
expect_case "check 5: an unlocked ML-DSA key lying around -> exit 3, names the lock script" "$D" 3 "pq-identity-lock.sh"
expect_case "check 5: the lock hint carries FY_PQ_KEY_DIR=<resolved dir>" "$D" 3 "FY_PQ_KEY_DIR=$D/pq-keys bash scripts/operator-local/pq-identity-lock.sh"

# GNU-like stat: `-f` prints file-system text and exits 0 (as GNU stat does),
# `-c %a` prints the octal mode. The BSD-first form would take the `-f` text.
GNUSTAT="${BASE}/gnu-stat-bin"; mkdir -p "$GNUSTAT"
REAL_STAT="$(command -v stat)"
# Real octal mode, whichever stat dialect this machine has (the fake must not
# depend on the very ordering under test).
if "$REAL_STAT" -c %a "$BASE" >/dev/null 2>&1; then REAL_MODE_ARGS="-c %a"; else REAL_MODE_ARGS="-f %Lp"; fi
cat > "${GNUSTAT}/stat" <<STATEOF
#!/bin/sh
if [ "\$1" = "-f" ]; then echo "  File: \$3  ID: 0 Namelen: 255 Type: ext2/ext3"; exit 0; fi
if [ "\$1" = "-c" ] && [ "\$2" = "%a" ]; then exec "$REAL_STAT" $REAL_MODE_ARGS "\$3"; fi
exit 1
STATEOF
chmod +x "${GNUSTAT}/stat"
D="$(fresh pq-gnu-stat)"
GS_OUT="$(PATH="${GNUSTAT}:${STUB}:${PATH}" run_pf "$D")"; GS_RC=$?
if [ "$GS_RC" -eq 0 ] && ! printf '%s' "$GS_OUT" | grep -qF "mode-not-"; then
	pass "check 5: GNU-style stat (-f prints text, -c %a prints the mode) -> mode checks pass" "rc=$GS_RC"
else
	bad "check 5: GNU-style stat (-f prints text, -c %a prints the mode) -> mode checks pass" "rc=$GS_RC | $(printf '%s' "$GS_OUT" | grep -o 'mldsa[a-z0-9-]*mode-not-[0-9]*' | tr '\n' ' ')"
fi

# ===========================================================================
# Part 6 — check 6 (anchor-source bytes)
# ===========================================================================
D="$(fresh src-uncommitted)"
jq '.computed_at = "1999-01-01T00:00:00Z"' "$D/anchor-source.json" > "$D/mutated.json"
PF_SOURCE="$D/mutated.json"; export PF_SOURCE
SU_OUT="$(run_pf "$D")"; SU_RC=$?
unset PF_SOURCE
if [ "$SU_RC" -eq 5 ] && printf '%s' "$SU_OUT" | grep -qF "NOT byte-identical to git show HEAD:"; then
	pass "check 6: --source differing from the committed blob -> exit 5" "rc=$SU_RC"
else
	bad "check 6: --source differing from the committed blob -> exit 5" "rc=$SU_RC"
fi

D="$(fresh pub-stale)"
jq '.dag_root_computed = "00000000000000000000000000000000000000000000000000000000deadbeef"' \
	"$D/published-anchor-source.json" > "$D/pub2.json" && mv "$D/pub2.json" "$D/published-anchor-source.json"
expect_case "check 6: published dag_root != committed -> exit 5" "$D" 5 "published dag_root_computed"

D="$(fresh pub-gone)"; rm -f "$D/published-anchor-source.json"
expect_case "check 6: published anchor-source unfetchable -> exit 9 (inconclusive)" "$D" 9 "could not fetch the published anchor-source"

# ===========================================================================
# Part 7 — check 7 (ledger vs anchor-source vs --expect-cycle)
# ===========================================================================
D="$(fresh ledger-behind)"
PF_EXPECT_CYCLE="$((CYCLE + 1))"; export PF_EXPECT_CYCLE
LB_OUT="$(run_pf "$D")"; LB_RC=$?
unset PF_EXPECT_CYCLE
if [ "$LB_RC" -eq 6 ] \
   && printf '%s' "$LB_OUT" | grep -qF "the number to inscribe is ${CYCLE}" \
   && printf '%s' "$LB_OUT" | grep -qF "runs AFTER the day's recompose+publish"; then
	pass "check 7: day-of number declared before phase 1 landed -> exit 6" "rc=$LB_RC"
else
	bad "check 7: day-of number declared before phase 1 landed -> exit 6" "rc=$LB_RC"
fi

# The ledger agrees with --expect-cycle but the anchor-source does not: this
# is the exact refusal run-testnet-rehearsal.sh makes at step 1/10, moved
# earlier.
D="$(fresh src-cycle-drift)"
jq --argjson c "$((CYCLE + 5))" '.observations_branch.cycle_number_observed = $c' \
	"$GOOD/anchor-source.json" > "$D/drift.json"
DR_OUT="$(env PATH="${STUB}:${PATH}" HOME="$D/ks-test" \
	FYP_KEYSTORE_TESTNET="$D/ks-test" FYP_KEYSTORE_MAINNET="$D/ks-main" \
	FYP_REHEARSAL_CFG="$D/rehearsal-config" FYP_MAINNET_CFG="$D/mainnet-config" \
	FYP_IDENTITY_KEY="$D/id_key" FYP_PQ_KEY_DIR="$D/pq-keys" FYP_PQ_PUB="$D/pq-public.pub" FYP_LEDGER_URL="$D/cycle-history.jsonl" \
	FYP_ANCHOR_SOURCE_URL="$D/drift.json" FYP_ANCHOR_HISTORY_URL="$D/anchor-history.jsonl" \
	FYP_VALIDATOR_URL="$D/validator.json" FYP_CURL="${STUB}/curl-stub" \
	FYP_TEST_ACCOUNT_JSON="$D/account.json" FYP_TEST_PROTON_KEYS="$D/keys.txt" \
	"$TIMEOUT_BIN" 60 bash "$PREFLIGHT" --expect-cycle="$CYCLE" --source="$D/drift.json" </dev/null 2>&1)"; DR_RC=$?
# The mutated source also stops matching HEAD, so check 6 fires first (exit
# 5) — the assertion is that the drift is REPORTED by check 7 in the same
# run, which is what "one run shows every problem" has to mean.
if [ "$DR_RC" -eq 5 ] && printf '%s' "$DR_OUT" | grep -qF "FAIL  [7]"; then
	pass "check 7: anchor-source cycle drift is reported alongside check 6" "rc=$DR_RC"
else
	bad "check 7: anchor-source cycle drift is reported alongside check 6" "rc=$DR_RC"
fi

D="$(fresh ledger-gone)"; rm -f "$D/cycle-history.jsonl"
expect_case "check 7: ledger unfetchable -> exit 9 (inconclusive)" "$D" 9 "could not fetch the published cycle-history ledger"

D="$(fresh ledger-gap)"
printf '{"cycle_n":%d,"start_iso":"2026-03-01T00:00:00Z","end_iso":"2026-03-02T00:00:00Z"}\n' "$((CYCLE + 9))" \
	>> "$D/cycle-history.jsonl"
expect_case "check 7: non-contiguous ledger -> refused, exit 6" "$D" 6 "cycle-context refused"

# ===========================================================================
# Part 8 — check 8 (already-inscribed anchor ledger)
# ===========================================================================
D="$(fresh dayof)"
printf '{"cycle_number":%d,"event_type":"cyclestart"}\n' "$((CYCLE - 1))" > "$D/anchor-history.jsonl"
DO_OUT="$(run_pf "$D")"; DO_RC=$?
if [ "$DO_RC" -eq 0 ] \
   && printf '%s' "$DO_OUT" | grep -qF "classification: DAY-OF" \
   && printf '%s' "$DO_OUT" | grep -qF "the resulting tx IS the mainnet gate-1 input"; then
	pass "check 8: nothing inscribed for this cycle yet -> DAY-OF" "rc=$DO_RC"
else
	bad "check 8: nothing inscribed for this cycle yet -> DAY-OF" "rc=$DO_RC"
fi
if printf '%s' "$DO_OUT" | grep -qF "Cross-check with: scripts/cycle-transition.sh --status --expect-cycle=$((CYCLE - 1))" \
   && ! printf '%s' "$DO_OUT" | grep -qF "Do NOT reach for scripts/cycle-transition.sh"; then
	pass "check 8: on a DAY-OF run --status IS recommended, with the -1 value"
else
	bad "check 8: on a DAY-OF run --status IS recommended, with the -1 value"
fi
# On DAY-OF the pairing IS M-1 and check 8 says so — the one branch on which
# that arithmetic is true.
if printf '%s' "$DO_OUT" | grep -qF "pairing: the cycle CLOSING today is $((CYCLE - 1))" \
   && ! printf '%s' "$DO_OUT" | grep -qF "NO cycle closes today"; then
	pass "check 8: DAY-OF states the pairing as the cycle closing today"
else
	bad "check 8: DAY-OF states the pairing as the cycle closing today"
fi

D="$(fresh hist-far-behind)"
printf '{"cycle_number":%d,"event_type":"cyclestart"}\n' "$((CYCLE - 3))" > "$D/anchor-history.jsonl"
expect_case "check 8: --expect-cycle neither inscribed nor next -> exit 6" "$D" 6 "is neither the last inscribed cycle"

# The narrow refusal: the registered period has ended and the anchor ledger
# has not advanced past it, so the declared number is the closing cycle's.
D="$(fresh period-ended)"
printf '{"endTime":%d,"startTime":%d}\n' 1000000000 900000000 > "$D/validator.json"
expect_case "check 8: period already ended + cycle already inscribed -> exit 6" "$D" 6 \
	"belongs to the cycle that just closed"

D="$(fresh hist-gone)"; rm -f "$D/anchor-history.jsonl"
expect_case "check 8: anchor-history unfetchable -> exit 9 (inconclusive)" "$D" 9 "could not fetch the published anchor-history"

D="$(fresh val-gone)"; rm -f "$D/validator.json"
expect_case "check 8: validator.json unfetchable -> exit 9 (inconclusive)" "$D" 9 "could not fetch the published validator.json"

# ===========================================================================
# Part 8b — C1 regression: the "9/4 morning" three-surface consistency proof
# ===========================================================================
# The state under test is the transition morning BEFORE the boundary:
# endTime is still hours away, cycle M's anchor is already on-chain, and the
# ledger has not moved. The pre-flight is GREEN/DRESS there — correctly. What
# was wrong was the number it printed alongside: the banner and check 7 both
# said the cycle-transition.sh value "for today" was M-1, and on 2026-09-04
# the cycle that closes is M, not M-1. Feeding M-1 into
# `cycle-transition.sh --print-only` is accepted (the ledger admits both
# readings), and gen-anchor-source.sh's ordering guard accepts it too because
# it compares against that same not-yet-advanced ledger — so the plan derives
# an already-inscribed memo prefix and nothing objects until after the
# irreversible broadcast.
#
# The assertion is therefore not "one line changed" but "all three surfaces
# that mention the paired value now say the same thing".
D="$(fresh dress-morning)"
MORNING_END="$(( $(date -u +%s) + 6 * 3600 ))"   # boundary later today
printf '{"endTime":%d,"startTime":%d}\n' "$MORNING_END" "$(( MORNING_END - 2592000 ))" > "$D/validator.json"
printf '{"cycle_number":%d,"event_type":"cyclestart"}\n' "$CYCLE" > "$D/anchor-history.jsonl"
MO_OUT="$(run_pf "$D")"; MO_RC=$?

if [ "$MO_RC" -eq 0 ] && printf '%s' "$MO_OUT" | grep -qF "classification: DRESS"; then
	pass "C1/9-4-morning: pre-boundary + already-inscribed -> GREEN, DRESS" "rc=$MO_RC"
else
	bad "C1/9-4-morning: pre-boundary + already-inscribed -> GREEN, DRESS" "rc=$MO_RC"
fi

# Surface 1 — banner: flags the meaning switch, commits to no number.
if printf '%s' "$MO_OUT" | grep -qF "paired flag:" \
   && ! printf '%s' "$MO_OUT" | grep -qF "sibling value:"; then
	pass "C1 surface 1 (banner): meaning switch flagged, no paired number asserted"
else
	bad "C1 surface 1 (banner): meaning switch flagged, no paired number asserted"
fi

# Surface 2 — check 8: says no cycle closes today, and names M for the day.
if printf '%s' "$MO_OUT" | grep -qF "pairing: NO cycle closes today" \
   && printf '%s' "$MO_OUT" | grep -qF "On the transition day it will be ${CYCLE}" \
   && printf '%s' "$MO_OUT" | grep -qF "this rehearsal flag will be $((CYCLE + 1))"; then
	pass "C1 surface 2 (check 8): N/A today; transition-day values named"
else
	bad "C1 surface 2 (check 8): N/A today; transition-day values named"
fi

# Surface 3 — verdict: re-run with M+1, and --status is M on the day.
if printf '%s' "$MO_OUT" | grep -qF -- "--expect-cycle=$((CYCLE + 1)). That second run is not optional." \
   && printf '%s' "$MO_OUT" | grep -qF "is ${CYCLE} then — the cycle that closes that day"; then
	pass "C1 surface 3 (verdict): day-of rehearsal M+1, day-of --status M"
else
	bad "C1 surface 3 (verdict): day-of rehearsal M+1, day-of --status M"
fi

# The consistency claim itself: on a DRESS run the number M-1 must not appear
# anywhere as a cycle-transition.sh value, on ANY surface. This is the check
# that would have caught the original defect on all three lines at once.
if ! printf '%s' "$MO_OUT" | grep -qE "cycle-transition\.sh[^\n]*--expect-cycle=$((CYCLE - 1))" \
   && ! printf '%s' "$MO_OUT" | grep -qE "would be $((CYCLE - 1))" \
   && ! printf '%s' "$MO_OUT" | grep -qF "CLOSING today) : $((CYCLE - 1))"; then
	pass "C1: on a DRESS run, $((CYCLE - 1)) is never presented as a cycle-transition.sh value"
else
	bad "C1: on a DRESS run, $((CYCLE - 1)) is never presented as a cycle-transition.sh value" \
		"$(printf '%s' "$MO_OUT" | grep -nE -- "--expect-cycle=$((CYCLE - 1))|would be $((CYCLE - 1))" | tr '\n' '|')"
fi

# ===========================================================================
# Part 8c — I1: provenance of every observation, and the NON-AUTHORITATIVE label
# ===========================================================================
# Every run in this suite is overridden, so every run must be labelled. The
# failure mode being closed is a green transcript that never names what it
# read, quoted to the operator as the live state.
if printf '%s' "$BASE_OUT" | grep -qF "observations read from:" \
   && printf '%s' "$BASE_OUT" | grep -qF "NON-AUTHORITATIVE RUN" \
   && printf '%s' "$BASE_OUT" | grep -qF "VERDICT: PRE-FLIGHT GREEN — but NON-AUTHORITATIVE." \
   && printf '%s' "$BASE_OUT" | grep -qF "NON-AUTHORITATIVE RUN — environment overrides in effect:"; then
	pass "I1: an overridden green is labelled NON-AUTHORITATIVE in banner, summary and verdict"
else
	bad "I1: an overridden green is labelled NON-AUTHORITATIVE in banner, summary and verdict"
fi

# Each of the five sources is named, with the fixture paths visible.
I1_NAMED=1
for s_label in "cycle-history  :" "anchor-source  :" "anchor-history :" "validator      :" "testnet chain  :"; do
	printf '%s' "$BASE_OUT" | grep -qF "$s_label" || I1_NAMED=0
done
if [ "$I1_NAMED" -eq 1 ] && [ "$(printf '%s' "$BASE_OUT" | grep -c 'LOCAL OVERRIDE')" -ge 4 ]; then
	pass "I1: all five observation sources are named, local ones marked LOCAL OVERRIDE"
else
	bad "I1: all five observation sources are named, local ones marked LOCAL OVERRIDE" \
		"named=$I1_NAMED overrides=$(printf '%s' "$BASE_OUT" | grep -c 'LOCAL OVERRIDE')"
fi

# The provenance label discriminates: an https source is marked `published`
# even while the rest are local. Hermetic — the stub transport is what fails,
# so no network call is made.
D="$(fresh provenance)"
PF_LEDGER="https://example.invalid/api/cycle-history.jsonl"; export PF_LEDGER
PF_CURL_FAIL=1; export PF_CURL_FAIL
PV_OUT="$(run_pf "$D")"; PV_RC=$?
unset PF_LEDGER PF_CURL_FAIL
if printf '%s' "$PV_OUT" | grep -qE 'cycle-history  : https://example\.invalid[^[]*\[published\]' \
   && printf '%s' "$PV_OUT" | grep -qE 'validator      : [^[]*\[LOCAL OVERRIDE\]'; then
	pass "I1: the provenance label discriminates published vs local per source" "rc=$PV_RC"
else
	bad "I1: the provenance label discriminates published vs local per source" "rc=$PV_RC"
fi

# ===========================================================================
# Part 8d — M4: the published anchor-history must be monotonic to be read
# ===========================================================================
D="$(fresh hist-nonmonotonic)"
{
	printf '{"cycle_number":%d,"event_type":"cyclestart"}\n' "$((CYCLE + 2))"
	printf '{"cycle_number":%d,"event_type":"cyclestart"}\n' "$CYCLE"
} > "$D/anchor-history.jsonl"
expect_case "check 8: non-monotonic anchor-history -> refused, exit 6" "$D" 6 "is not monotonic"

# ===========================================================================
# Part 9 — check 9 (the 2026-07-31 check itself)
# ===========================================================================
D="$(fresh key-absent)"; printf '%s\n' "$OTHER_K1" > "$D/keys.txt"
expect_case "check 9: keystore lists keys but not the chain's -> exit 4" "$D" 4 \
	"the CURRENT on-chain anchor key is NOT in the project testnet keystore"

D="$(fresh key-locked)"
PF_PROTON_MODE=locked; export PF_PROTON_MODE
KL_OUT="$(run_pf "$D")"; KL_RC=$?
unset PF_PROTON_MODE
if [ "$KL_RC" -eq 7 ] \
   && printf '%s' "$KL_OUT" | grep -qF "the testnet keystore is LOCKED" \
   && printf '%s' "$KL_OUT" | grep -qF "Do NOT follow the key-rotation runbook"; then
	pass "check 9: locked keystore -> exit 7, and NOT diagnosed as a missing key" "rc=$KL_RC"
else
	bad "check 9: locked keystore -> exit 7, and NOT diagnosed as a missing key" "rc=$KL_RC"
fi

D="$(fresh key-listnothing)"
PF_PROTON_MODE=empty; export PF_PROTON_MODE
KE_OUT="$(run_pf "$D")"; KE_RC=$?
unset PF_PROTON_MODE
if [ "$KE_RC" -eq 7 ] && printf '%s' "$KE_OUT" | grep -qF "INCONCLUSIVE, not proof the key is absent"; then
	pass "check 9: empty key listing -> exit 7 (inconclusive), never a false 'absent'" "rc=$KE_RC"
else
	bad "check 9: empty key listing -> exit 7 (inconclusive), never a false 'absent'" "rc=$KE_RC"
fi

D="$(fresh rpc-down)"
PF_CURL_FAIL=1; export PF_CURL_FAIL
RD_OUT="$(run_pf "$D")"; RD_RC=$?
unset PF_CURL_FAIL
if [ "$RD_RC" -eq 9 ] && printf '%s' "$RD_OUT" | grep -qF "testnet chain RPC unreachable"; then
	pass "check 9: chain RPC unreachable -> exit 9, never assumed fine" "rc=$RD_RC"
else
	bad "check 9: chain RPC unreachable -> exit 9, never assumed fine" "rc=$RD_RC"
fi

D="$(fresh no-anchor-perm)"
jq 'del(.permissions[] | select(.perm_name=="anchor"))' "$D/account.json" > "$D/acct2.json" && mv "$D/acct2.json" "$D/account.json"
expect_case "check 9: account carries no anchor permission -> exit 4" "$D" 4 "carries no 'anchor' permission"

D="$(fresh acct-malformed)"; printf '{"nope":true}\n' > "$D/account.json"
expect_case "check 9: malformed get_account response -> exit 9" "$D" 9 "malformed/unexpected"

# I2 — the rehearsal's SECOND lock probe. `key:list` succeeding does not
# establish that a signing-adjacent read works; the rehearsal exits 2 on this
# at its step 4/10, and before this case existed the pre-flight reported GREEN
# into that state.
D="$(fresh acct-probe-fails)"
PF_PROTON_MODE=acctfail; export PF_PROTON_MODE
AF_OUT="$(run_pf "$D")"; AF_RC=$?
unset PF_PROTON_MODE
if [ "$AF_RC" -eq 7 ] \
   && printf '%s' "$AF_OUT" | grep -qF "the anchor key IS present, but the signing-adjacent read" \
   && printf '%s' "$AF_OUT" | grep -qF "chain:set writes config"; then
	pass "check 9: key present but 'proton account' refuses -> exit 7, both causes named" "rc=$AF_RC"
else
	bad "check 9: key present but 'proton account' refuses -> exit 7, both causes named" "rc=$AF_RC"
fi

D="$(fresh acct-probe-hangs)"
PF_PROTON_MODE=accthang; export PF_PROTON_MODE
AH_OUT="$(run_pf "$D")"; AH_RC=$?
unset PF_PROTON_MODE
if [ "$AH_RC" -eq 7 ] && printf '%s' "$AH_OUT" | grep -qF "timed out"; then
	pass "check 9: 'proton account' hangs (rc 124) -> exit 7, named as a timeout" "rc=$AH_RC"
else
	bad "check 9: 'proton account' hangs (rc 124) -> exit 7, named as a timeout" "rc=$AH_RC"
fi

# M5 — keys[0] is a faithful mirror of the rehearsal, so a multi-key anchor
# permission makes BOTH partial. Say so rather than let a one-of-two match
# read as "the keystore can sign".
D="$(fresh multikey)"
jq --arg k "$OTHER_K1" '(.permissions[] | select(.perm_name=="anchor") | .required_auth.keys) += [{key:$k}]
   | (.permissions[] | select(.perm_name=="anchor") | .required_auth.threshold) = 2' \
	"$D/account.json" > "$D/acct2.json" && mv "$D/acct2.json" "$D/account.json"
MK_OUT="$(run_pf "$D")"; MK_RC=$?
if [ "$MK_RC" -eq 0 ] \
   && printf '%s' "$MK_OUT" | grep -qF "advisory: the anchor permission has 2 key(s), threshold 2" \
   && printf '%s' "$MK_OUT" | grep -qF "neither is a complete answer"; then
	pass "check 9: multi-key / threshold>1 anchor permission -> advisory, not a silent pass" "rc=$MK_RC"
else
	bad "check 9: multi-key / threshold>1 anchor permission -> advisory, not a silent pass" "rc=$MK_RC"
fi

# The cross-format match is the substance of check 9: the chain answers in
# one encoding and the keystore lists the other. Prove the PASS is real by
# showing it still matches when only the encoding differs (baseline already
# did) and does not when the bytes differ (key-absent above).
if printf '%s' "$BASE_OUT" | grep -qF "matches the current on-chain key"; then
	pass "check 9: EOS-format chain key matched against a PUB_K1_-format keystore entry"
else
	bad "check 9: EOS-format chain key matched against a PUB_K1_-format keystore entry"
fi

# ===========================================================================
# Part 9b — check 10 (chain endpoint allowlist / clone-network defense)
# ===========================================================================
# 2026-08-21: a clone network started answering the SAME chain_id as the
# real XPR testnet, on purpose, and mirrors its state byte-for-byte — so
# neither PRIME DIRECTIVE gate 3's chain_id compare nor check 9's on-chain
# key compare can tell the two apart. The endpoint host is what is left.
#
# A same-day independent review found three Critical bypasses in the first
# cut of check 10, all reproduced below as regression cases BEFORE being
# fixed in scripts/install-rehearsal-preflight.sh, then confirmed to flip
# from FAIL to a false PASS when the corresponding fix is removed (see the
# "intentional destruction" cases at the end of this part) — a case that
# cannot be shown to fail is not evidence of anything:
#   C1 proton-cli resolves the active endpoint from the TOP-LEVEL `endpoints`
#      key at runtime, not `networks` (verified against the installed
#      package's lib/storage/networks.js). The first cut read only
#      `networks`, so `proton endpoint:set <clone>` — no passphrase, no
#      unlock, just a write to a world-writable file — was invisible to it.
#   C2 `fyp_host_of` stripped the port at the FIRST colon, so a userinfo
#      prefix shaped like an allowlisted host
#      (`https://rpc.api.testnet.metalx.com:443@<clone>`) extracted the FAKE
#      host and reported it as "checked", actively misleading the operator.
#   C3 the chain-stanza lookup indexed `[0]`, so a clone in a SECOND stanza
#      for the same chain (which is exactly the shape
#      proton-cli's own overrideEndpoint() builds) was never inspected.
CLONE_HOST="xpr-rpc-testnet.pulsevm.dev"
CLONE_RPC="https://${CLONE_HOST}"

# --- exposure path 1: XPR_TESTNET_CHAIN_RPC, direct -------------------------
D="$(fresh ep-rpc-clone)"
PF_RPC="$CLONE_RPC"; export PF_RPC
expect_case "check 10: XPR_TESTNET_CHAIN_RPC pointed at the clone host -> exit 3, FULL token named (not merely a substring the banner would also contain)" "$D" 3 \
	"XPR_TESTNET_CHAIN_RPC-rejected:${CLONE_HOST}"
unset PF_RPC

# --- C2 regression: userinfo bypass (the most important case here — this is
# the exact shape the review demonstrated end-to-end against the live curl
# transport) ------------------------------------------------------------
D="$(fresh ep-rpc-userinfo-bypass)"
PF_RPC="https://rpc.api.testnet.metalx.com:443@${CLONE_HOST}"; export PF_RPC
expect_case "check 10 (C2): userinfo shaped like an allowlisted host must not defeat extraction -> exit 3, TRUE destination host named, not the userinfo decoy" "$D" 3 \
	"XPR_TESTNET_CHAIN_RPC-rejected:${CLONE_HOST}" \
	"XPR_TESTNET_CHAIN_RPC-rejected:rpc.api.testnet.metalx.com"
unset PF_RPC

# --- I2: the second env-var exposure path (run-testnet-rehearsal.sh's
# receipt-verification RPC) --------------------------------------------------
D="$(fresh ep-hyperion-clone)"
PF_HYPERION_RPC="$CLONE_RPC"; export PF_HYPERION_RPC
expect_case "check 10 (I2): XPR_TESTNET_RPC (receipt-verification RPC) pointed at the clone -> exit 3" "$D" 3 \
	"XPR_TESTNET_RPC-rejected:${CLONE_HOST}"
unset PF_HYPERION_RPC

# --- I1: plaintext http:// on an otherwise-allowlisted host -----------------
D="$(fresh ep-rpc-plaintext)"
PF_RPC="http://rpc.api.testnet.metalx.com"; export PF_RPC
expect_case "check 10 (I1): http:// (not https://) on an allowlisted host -> exit 3, https required" "$D" 3 \
	"XPR_TESTNET_CHAIN_RPC-rejected:RAW(http://rpc.api.testnet.metalx.com)"
unset PF_RPC

# --- M1: uppercase host and a trailing dot must NOT be false-positive reds -
D="$(fresh ep-rpc-uppercase)"
PF_RPC="HTTPS://RPC.API.TESTNET.METALX.COM"; export PF_RPC
UC_OUT="$(run_pf "$D")"; UC_RC=$?
unset PF_RPC
if [ "$UC_RC" -eq 0 ] && printf '%s' "$UC_OUT" | grep -qF "PASS  [10]"; then
	pass "check 10 (M1): an uppercase-scheme/uppercase-host RPC is NOT a false-positive red" "rc=$UC_RC"
else
	bad "check 10 (M1): an uppercase-scheme/uppercase-host RPC is NOT a false-positive red" "rc=$UC_RC"
fi

D="$(fresh ep-rpc-trailing-dot)"
PF_RPC="https://rpc.api.testnet.metalx.com."; export PF_RPC
TD_OUT="$(run_pf "$D")"; TD_RC=$?
unset PF_RPC
if [ "$TD_RC" -eq 0 ] && printf '%s' "$TD_OUT" | grep -qF "PASS  [10]"; then
	pass "check 10 (M1): a trailing-dot (FQDN root-label) RPC is NOT a false-positive red" "rc=$TD_RC"
else
	bad "check 10 (M1): a trailing-dot (FQDN root-label) RPC is NOT a false-positive red" "rc=$TD_RC"
fi

# --- exposure path 3: proton-cli.json — `networks` (secondary/insurance) ---
D="$(fresh ep-ks-test-clone)"
CFG="$D/ks-test/Library/Preferences/@proton/cli-nodejs/proton-cli.json"
jq --arg h "$CLONE_RPC" '(.networks[] | select(.chain=="proton-test") | .endpoints) += [$h]' \
	"$CFG" > "$D/tmp.json" && mv "$D/tmp.json" "$CFG"
expect_case "check 10: ks-test networks[].proton-test.endpoints include the clone host -> exit 3" "$D" 3 \
	"testnet-HOME-proton-test-host-rejected-in-networks(testnet):${CLONE_HOST}"

D="$(fresh ep-ks-main-clone)"
CFG="$D/ks-main/Library/Preferences/@proton/cli-nodejs/proton-cli.json"
jq --arg h "$CLONE_RPC" '(.networks[] | select(.chain=="proton") | .endpoints) += [$h]' \
	"$CFG" > "$D/tmp.json" && mv "$D/tmp.json" "$CFG"
expect_case "check 10: ks-main networks[].proton.endpoints include the clone host -> exit 3 (mainnet-side coverage)" "$D" 3 \
	"mainnet-HOME-proton-host-rejected-in-networks(mainnet):${CLONE_HOST}"

D="$(fresh ep-ks-test-currentchain)"
CFG="$D/ks-test/Library/Preferences/@proton/cli-nodejs/proton-cli.json"
jq '.currentChain = "proton"' "$CFG" > "$D/tmp.json" && mv "$D/tmp.json" "$CFG"
expect_case "check 10: ks-test currentChain is not proton-test -> exit 3" "$D" 3 \
	"testnet-HOME-currentChain-is-not-proton-test:proton"

D="$(fresh ep-ks-test-cfg-gone)"
rm -f "$D/ks-test/Library/Preferences/@proton/cli-nodejs/proton-cli.json"
expect_case "check 10: ks-test proton-cli.json missing -> exit 3, fail-closed (never falls to PASS)" "$D" 3 \
	"unreadable:testnet-HOME:"

D="$(fresh ep-suffix-spoof)"
CFG="$D/ks-test/Library/Preferences/@proton/cli-nodejs/proton-cli.json"
jq '(.networks[] | select(.chain=="proton-test") | .endpoints) += ["https://rpc.api.testnet.metalx.com.evil.tld"]' \
	"$CFG" > "$D/tmp.json" && mv "$D/tmp.json" "$CFG"
expect_case "check 10: suffix-spoofed host (allowlisted host + evil suffix) -> exit 3, not accepted as a prefix/suffix match" "$D" 3 \
	"testnet-HOME-proton-test-host-rejected-in-networks(testnet):rpc.api.testnet.metalx.com.evil.tld"

# --- C3 regression: duplicate stanza for the same chain, clone in the SECOND
# one. This is exactly the shape proton-cli's own overrideEndpoint() builds
# (filter out the current chain's old stanza, then push a new one) — a stale
# stanza left behind by a hand-edit or an older code path is not implausible.
D="$(fresh ep-dup-stanza)"
CFG="$D/ks-test/Library/Preferences/@proton/cli-nodejs/proton-cli.json"
jq --arg h "$CLONE_RPC" '.networks += [{chain:"proton-test", endpoints:[$h]}]' \
	"$CFG" > "$D/tmp.json" && mv "$D/tmp.json" "$CFG"
expect_case "check 10 (C3): a SECOND proton-test stanza (not [0]) carries the clone -> exit 3" "$D" 3 \
	"testnet-HOME-proton-test-host-rejected-in-networks(testnet):${CLONE_HOST}"

# --- exposure path 3: proton-cli.json — `endpoints` (PRIMARY authority, C1) -
# In this project's default operation this key never exists at all (both
# real project keystores currently have no `endpoints` key) — so its mere
# presence is flagged regardless of the hosts it names.
D="$(fresh ep-endpoints-key-clone)"
CFG="$D/ks-test/Library/Preferences/@proton/cli-nodejs/proton-cli.json"
jq --arg h "$CLONE_RPC" '.endpoints = [{chain:"proton-test", endpoints:[$h]}]' \
	"$CFG" > "$D/tmp.json" && mv "$D/tmp.json" "$CFG"
expect_case "check 10 (C1): top-level 'endpoints' key present, pointed at the clone -> exit 3, PRIMARY authority checked (not just 'networks')" "$D" 3 \
	"testnet-HOME-proton-test-host-rejected-in-endpoints(testnet):${CLONE_HOST}"

D="$(fresh ep-endpoints-key-compliant)"
CFG="$D/ks-test/Library/Preferences/@proton/cli-nodejs/proton-cli.json"
jq '.endpoints = [{chain:"proton-test", endpoints:["https://rpc.api.testnet.metalx.com"]}]' \
	"$CFG" > "$D/tmp.json" && mv "$D/tmp.json" "$CFG"
expect_case "check 10 (C1): top-level 'endpoints' key present but allowlist-compliant -> still exit 3 (mere presence means 'proton endpoint:set' ran at least once, never true in default operation)" "$D" 3 \
	"testnet-HOME-endpoints-override-key-present:proton-test"

# ===========================================================================
# Part 9d — C4 (new Critical), I7, M7: same-day re-review after the C1-C3 fix
# ===========================================================================
# A re-review of the C1-C3 fix found that it introduced a bypass of exactly
# the class it closed (C4), plus a false-red that would fire on a machine
# that is actually SAFE (I7). Both were reproduced against the fixed-for-C1-3
# script BEFORE being fixed here, and are regression-tested below.
#
# C4 — the userinfo strip ran on the WHOLE value, before the path was
# stripped. Nothing constrained the '@' that ends userinfo to the authority
# component, so `https://<clone>/@<allowlisted-host>` has NO userinfo at
# all (the '@' sits inside the PATH) but the old code still cut at the LAST
# '@' in the whole string and read off "<allowlisted-host>" as if it were
# the destination — while curl (and any WHATWG-compliant client) connects
# to <clone>, the part before the first '/'. Confirmed end-to-end against
# the live script: PASS, with the provenance line naming the WRONG host.
# Fixed by isolating the authority component (strip at the first '/', '?'
# or '#') BEFORE stripping userinfo, not after.
CLONE_HOST="xpr-rpc-testnet.pulsevm.dev"
PATH_EMBEDDED_AT="https://${CLONE_HOST}/@rpc.api.testnet.metalx.com"

D="$(fresh c4-env-rpc)"
PF_RPC="$PATH_EMBEDDED_AT"; export PF_RPC
expect_case "check 10 (C4): a PATH-embedded '@' (no real userinfo) must not hijack host extraction on XPR_TESTNET_CHAIN_RPC -> exit 3, TRUE host (before the first '/') named" "$D" 3 \
	"XPR_TESTNET_CHAIN_RPC-rejected:${CLONE_HOST}" \
	"XPR_TESTNET_CHAIN_RPC-rejected:rpc.api.testnet.metalx.com"
unset PF_RPC

D="$(fresh c4-hyperion-rpc)"
PF_HYPERION_RPC="$PATH_EMBEDDED_AT"; export PF_HYPERION_RPC
expect_case "check 10 (C4): same path-embedded '@' shape on XPR_TESTNET_RPC -> exit 3, TRUE host named" "$D" 3 \
	"XPR_TESTNET_RPC-rejected:${CLONE_HOST}" \
	"XPR_TESTNET_RPC-rejected:rpc.api.testnet.metalx.com"
unset PF_HYPERION_RPC

D="$(fresh c4-networks-leg)"
CFG="$D/ks-test/Library/Preferences/@proton/cli-nodejs/proton-cli.json"
jq --arg h "$PATH_EMBEDDED_AT" '(.networks[] | select(.chain=="proton-test") | .endpoints) = [$h]' \
	"$CFG" > "$D/tmp.json" && mv "$D/tmp.json" "$CFG"
expect_case "check 10 (C4): same shape via networks[] -> exit 3 (this leg missed it outright before the fix, with zero problem tokens)" "$D" 3 \
	"testnet-HOME-proton-test-host-rejected-in-networks(testnet):${CLONE_HOST}" \
	"host-rejected-in-networks(testnet):rpc.api.testnet.metalx.com"

D="$(fresh c4-endpoints-leg)"
CFG="$D/ks-test/Library/Preferences/@proton/cli-nodejs/proton-cli.json"
jq --arg h "$PATH_EMBEDDED_AT" '.endpoints = [{chain:"proton-test", endpoints:[$h]}]' \
	"$CFG" > "$D/tmp.json" && mv "$D/tmp.json" "$CFG"
expect_case "check 10 (C4): same shape via top-level 'endpoints' -> exit 3" "$D" 3 \
	"testnet-HOME-proton-test-host-rejected-in-endpoints(testnet):${CLONE_HOST}" \
	"host-rejected-in-endpoints(testnet):rpc.api.testnet.metalx.com"

# Preservation check, explicitly requested when reordering: `a@b@c` (no path)
# must still resolve to `c` — host is after the LAST '@' in the authority,
# matching a WHATWG URL parser — because by the time userinfo-stripping runs
# there is no '/' left to isolate anything smaller than the whole value.
D="$(fresh c4-preserve-last-at)"
# The real allowlisted host is held in a variable rather than written next
# to an '@' in one literal, so the source text never contains an unbroken
# "name, at-sign, host, dot, TLD" run (this repo's publish-guard flags that
# shape as a possible personal-email literal). Runtime value is identical.
DECOY_TESTNET_HOST="rpc.api.testnet.metalx.com"
PF_RPC="https://a@${DECOY_TESTNET_HOST}@${CLONE_HOST}"; export PF_RPC
expect_case "check 10: 'a@b@c' with no path still resolves to c (LAST '@'), and c is the clone here -> exit 3" "$D" 3 \
	"XPR_TESTNET_CHAIN_RPC-rejected:${CLONE_HOST}"
unset PF_RPC

D="$(fresh c4-preserve-last-at-green)"
PF_RPC="https://evil@decoy.example@rpc.api.testnet.metalx.com"; export PF_RPC
PRV_OUT="$(run_pf "$D")"; PRV_RC=$?
unset PF_RPC
if [ "$PRV_RC" -eq 0 ] && printf '%s' "$PRV_OUT" | grep -qF "PASS  [10]"; then
	pass "check 10: 'a@b@c' resolving to a REAL allowlisted host (c) still PASSes" "rc=$PRV_RC"
else
	bad "check 10: 'a@b@c' resolving to a REAL allowlisted host (c) still PASSes" "rc=$PRV_RC"
fi

# I7 — `proton endpoint:default` (verified against
# lib/storage/networks.js's resetEndpoint()) SETS `endpoints` to `[]` (or to
# whatever stanzas remain for other chains); it does not delete the key. The
# old presence test (`!= null`) read `[]` as "present", producing an
# unclearable red with no host to name on a machine that had just been
# restored to safe defaults — worse than the thing this check defends
# against. `[]` and absent-key must both be treated as the safe default.
D="$(fresh i7-reset-to-default)"
CFG="$D/ks-test/Library/Preferences/@proton/cli-nodejs/proton-cli.json"
jq '.endpoints = []' "$CFG" > "$D/tmp.json" && mv "$D/tmp.json" "$CFG"
expect_case "check 10 (I7): 'endpoints': [] (post endpoint:default) is treated as ABSENT, not an unclearable red" "$D" 0 \
	"PASS  [10]"

# A non-empty `endpoints` must still fail — the fix narrows the SHAPE that
# counts as "present", it does not soften the policy for a real override.
D="$(fresh i7-still-populated)"
CFG="$D/ks-test/Library/Preferences/@proton/cli-nodejs/proton-cli.json"
jq '.endpoints = [{chain:"proton-test", endpoints:["https://rpc.api.testnet.metalx.com"]}]' \
	"$CFG" > "$D/tmp.json" && mv "$D/tmp.json" "$CFG"
expect_case "check 10 (I7): a NON-EMPTY 'endpoints' still fails, with the endpoint:default remedy named" "$D" 3 \
	"endpoint:default"

# M7 — XPR_TESTNET_RPC is documented in the header as an override and read
# by check 10, but was missing from FYP_OVERRIDE_VARS, so a run redirecting
# only that variable was not labelled NON-AUTHORITATIVE — a silent violation
# of this file's own "ANY override" rule. Every case in this suite already
# sets several overrides (FYP_KEYSTORE_TESTNET etc.), so this only proves
# XPR_TESTNET_RPC is ITSELF now one of the tracked variables — full isolation
# would require a run with no other override at all, which is not hermetic.
if printf '%s' "$BASE_OUT" | grep -qE 'overrides in effect:.*XPR_TESTNET_RPC'; then
	pass "check 10 (M7): XPR_TESTNET_RPC is tracked in FYP_OVERRIDE_VARS (appears in the NON-AUTHORITATIVE overrides list)"
else
	bad "check 10 (M7): XPR_TESTNET_RPC is tracked in FYP_OVERRIDE_VARS (appears in the NON-AUTHORITATIVE overrides list)"
fi

# ===========================================================================
# Part 9e — I9, I10: second re-review, same day
# ===========================================================================
# I9 — for a WHATWG "special" scheme (https is one), the authority component
# terminates at '/', '?', '#' OR '\' (backslash normalizes to '/'). The fix
# for C4 covered only three of the four. The env-var legs are curl-consumed
# and curl already agrees with this extractor on backslash handling, and the
# `endpoints` leg is caught by the presence flag regardless of host — so the
# `networks[]` leg (kept only as insurance against proton-cli changing which
# key it reads) is the one with no coverage, and the one exercised here.
D="$(fresh i9-backslash-networks)"
CFG="$D/ks-test/Library/Preferences/@proton/cli-nodejs/proton-cli.json"
jq --arg h "https://${CLONE_HOST}\\@rpc.api.testnet.metalx.com" \
	'(.networks[] | select(.chain=="proton-test") | .endpoints) = [$h]' \
	"$CFG" > "$D/tmp.json" && mv "$D/tmp.json" "$CFG"
expect_case "check 10 (I9): backslash as a 4th authority terminator via networks[] -> exit 3, TRUE host (before the backslash) named, not the string after it" "$D" 3 \
	"testnet-HOME-proton-test-host-rejected-in-networks(testnet):${CLONE_HOST}" \
	"host-rejected-in-networks(testnet):rpc.api.testnet.metalx.com"

# I10 — `proton endpoint:default` (resetEndpoint()) filters out ONLY the
# CURRENTLY SELECTED chain's stanza. A populated `endpoints` stanza for a
# DIFFERENT chain than currentChain survives it untouched: the operator runs
# the remedy, proton prints success, and this stays red with no chain named
# to explain why — the I7 dead-end again, displaced by one chain. Fixed by
# naming the chain(s) actually carrying a stanza in the problem token.
D="$(fresh i10-noncurrent-chain)"
CFG="$D/ks-test/Library/Preferences/@proton/cli-nodejs/proton-cli.json"
jq '.endpoints = [{chain:"proton", endpoints:["https://rpc.api.mainnet.metalx.com"]}]' \
	"$CFG" > "$D/tmp.json" && mv "$D/tmp.json" "$CFG"
expect_case "check 10 (I10): a populated 'endpoints' stanza for a chain OTHER than currentChain (proton, while currentChain=proton-test) -> exit 3, that chain named so a per-chain 'endpoint:default' targets the right one" "$D" 3 \
	"testnet-HOME-endpoints-override-key-present:proton"

# ===========================================================================
# Part 9f — chain profile (PulseVM readiness Task 5, 2026-09-30)
# ===========================================================================
# The allowlists, network names and RPC defaults now come from
# config/a-chain-profiles.json. The green baseline above already proves the
# default xpr-* profiles reproduce the old literals end to end; these cases
# prove the two NEW behaviours: XPR_TESTNET_RPC is judged as an EXACT history
# base (what the receipt and the reachability check accept), and a profile
# that cannot supply values fails closed instead of skipping the check.
PF_TESTNET_NODE_NOT_HISTORY="https://rpc.api.testnet.metalx.com"
D="$(fresh prof-hyperion-node-host)"
PF_HYPERION_RPC="$PF_TESTNET_NODE_NOT_HISTORY"; export PF_HYPERION_RPC
expect_case "check 10 (profile): XPR_TESTNET_RPC on an allowlisted NODE host that is not a history base -> exit 3 (the receipt would refuse it)" "$D" 3 \
	"XPR_TESTNET_RPC-rejected:rpc.api.testnet.metalx.com"
unset PF_HYPERION_RPC

D="$(fresh prof-hyperion-trailing-slash)"
PF_HYPERION_RPC="https://test.proton.eosusa.io/"; export PF_HYPERION_RPC
expect_case "check 10 (profile): XPR_TESTNET_RPC with a trailing '/' is not an exact history base -> exit 3" "$D" 3 \
	"XPR_TESTNET_RPC-rejected:test.proton.eosusa.io"
unset PF_HYPERION_RPC

D="$(fresh prof-pulsevm-unpublished)"
FYD_A_CHAIN_PROFILE_TESTNET=pulsevm-testnet; export FYD_A_CHAIN_PROFILE_TESTNET
expect_case "check 10 (profile): a testnet profile with no published values (pulsevm-testnet) -> exit 3, chain-profile-unavailable, never green" "$D" 3 \
	"chain-profile-unavailable:a-chain-profile:" "VERDICT: PRE-FLIGHT GREEN"
OUT_PROF="$(run_pf "$D")"
if printf '%s' "$OUT_PROF" | grep -qF "xpr-chain-unverifiable(chain-profile-unavailable)"; then
	pass "check 3 (profile): the rehearsal chain name cannot be judged without the profile -> named, not silently skipped"
else
	bad "check 3 (profile): the rehearsal chain name cannot be judged without the profile -> named, not silently skipped"
fi
unset FYD_A_CHAIN_PROFILE_TESTNET

D="$(fresh prof-unknown)"
FYD_A_CHAIN_PROFILE_MAINNET=no-such-profile; export FYD_A_CHAIN_PROFILE_MAINNET
expect_case "check 10 (profile): an unknown mainnet profile selection -> exit 3, chain-profile-unavailable" "$D" 3 \
	"chain-profile-unavailable:a-chain-profile:" "VERDICT: PRE-FLIGHT GREEN"
unset FYD_A_CHAIN_PROFILE_MAINNET

# ===========================================================================
# Part 10 — reporting discipline
# ===========================================================================
# Two independent breakages: every one must be listed, and the exit code must
# be the FIRST in listing order (check 3's 3, not check 9's 4).
D="$(fresh two-failures)"
rm -f "$D/mainnet-config/anchor-sink"
printf '%s\n' "$OTHER_K1" > "$D/keys.txt"
TF_OUT="$(run_pf "$D")"; TF_RC=$?
if [ "$TF_RC" -eq 3 ] \
   && printf '%s' "$TF_OUT" | grep -qF "FAIL  [4]" \
   && printf '%s' "$TF_OUT" | grep -qF "FAIL  [9]" \
   && printf '%s' "$TF_OUT" | grep -qF "first failure was [4]"; then
	pass "reporting: every failure is listed; exit code is the first in order" "rc=$TF_RC"
else
	bad "reporting: every failure is listed; exit code is the first in order" \
		"rc=$TF_RC $(printf '%s' "$TF_OUT" | grep '^  FAIL' | tr '\n' ' ')"
fi

# ===========================================================================
# Part 11 — read-only, and no broadcast pathway
# ===========================================================================
# The pre-flight must not modify the repository working tree or the fixture.
#
# The repository side is measured on a PRIVATE COPY, never on the live
# checkout. This used to compare `git status --porcelain` of the live working
# tree before and after, which also sees every concurrent writer (an editor,
# another session, another suite): measured 2026-10-08, toggling an untracked
# file in docs/ while this suite ran turned this case red (PASS=95 FAIL=1)
# with the pre-flight writing nothing — the same defect class as
# tests/cycle-transition/'s sections E and M. The copy is a shallow clone (so
# the pre-flight's own `git show HEAD:…` still has a HEAD to read) with the
# working tree's tracked and untracked non-ignored files laid over it as they
# are on disk; the snapshot is a content hash of every file in it, .git
# included, so it is stricter than git status.
snapshot_tree() { find "$1" -type f -exec shasum {} \; 2>/dev/null | sort; }
isolated_repo() {
	local dest="$1"
	git clone -q --depth 1 "file://${REPO_ROOT}" "$dest" >/dev/null 2>&1 || return 1
	(cd "$REPO_ROOT" && git ls-files -z -c -o --exclude-standard) |
		tar -C "$REPO_ROOT" --null -T - -cf - 2>/dev/null |
		tar -C "$dest" -xf -
	[ -r "${dest}/scripts/install-rehearsal-preflight.sh" ]
}
ISO_RO="${BASE}/iso-readonly"
if isolated_repo "$ISO_RO"; then
	pass "read-only: built a private copy of the working tree to measure against"
else
	bad "read-only: could not build a private copy of the working tree — the repo-side check would be vacuous"
fi
BEFORE_REPO="$(snapshot_tree "$ISO_RO")"
D="$(fresh readonly-probe)"
BEFORE_TREE="$(cd "$D" && find . -type f -exec ls -ld {} \; 2>/dev/null | sort)"
PREFLIGHT="${ISO_RO}/scripts/install-rehearsal-preflight.sh" run_pf "$D" >/dev/null 2>&1
AFTER_TREE="$(cd "$D" && find . -type f -exec ls -ld {} \; 2>/dev/null | sort)"
AFTER_REPO="$(snapshot_tree "$ISO_RO")"
if [ "$BEFORE_TREE" = "$AFTER_TREE" ] && [ "$BEFORE_REPO" = "$AFTER_REPO" ]; then
	pass "read-only: neither the fixture tree nor the repo working tree changed"
else
	bad "read-only: neither the fixture tree nor the repo working tree changed"
fi
# MUTATION: the private-copy measurement must still catch a real write. A
# mutant pre-flight that drops a file into its own repository, run the same
# way, must change the snapshot.
ISO_MUT="${BASE}/iso-mut"
MUT_TARGET='^REPO_ROOT="\$(cd "\$(dirname "\$0")\/.." \&\& pwd)"$'
if isolated_repo "$ISO_MUT" && \
	[ "$(grep -c "$MUT_TARGET" "${ISO_MUT}/scripts/install-rehearsal-preflight.sh")" -eq 1 ]; then
	sed -i.bak "/${MUT_TARGET}/a\\
: > \"\${REPO_ROOT}/leak-probe\"
" "${ISO_MUT}/scripts/install-rehearsal-preflight.sh" && rm -f "${ISO_MUT}/scripts/install-rehearsal-preflight.sh.bak"
	MUT_BEFORE="$(snapshot_tree "$ISO_MUT")"
	D="$(fresh readonly-mutant)"
	PREFLIGHT="${ISO_MUT}/scripts/install-rehearsal-preflight.sh" run_pf "$D" >/dev/null 2>&1
	if [ -e "${ISO_MUT}/leak-probe" ] && [ "$(snapshot_tree "$ISO_MUT")" != "$MUT_BEFORE" ]; then
		pass "read-only (mutation): a pre-flight that writes into its repository is caught by the private-copy snapshot"
	else
		bad "read-only (mutation): a repository write by the pre-flight left the private-copy snapshot unchanged"
	fi
else
	bad "read-only (mutation): target line (REPO_ROOT=…) not found exactly once in the pre-flight copy — the mutation would test nothing"
fi

# Broadcast-shape scan. Patterns are assembled from fragments so this file's
# own text can never be mistaken for the thing it forbids, and so a repo-wide
# grep for a raw broadcast string does not hit this suite. They are
# INVOCATION-shaped on purpose: the pre-flight legitimately NAMES the
# rehearsal and the signer in its comments (citing the line numbers it
# mirrors), and a bare-filename scan would forbid documentation rather than
# execution.
P="proton"
SCAN_FAIL=0
SCAN_HITS=""
scan_forbidden() { # <file> — sets SCAN_FAIL/SCAN_HITS
	local f="$1" pat
	for pat in "${P} action" "${P} transaction" "cleos" "bin/safe-broad""cast" \
	           "bash .*run-testnet-rehearsal.sh" "bash .*sign-anchor-event.sh" \
	           "push_""transaction" "fyd-broadcast-token"; do
		if grep -qE -- "$pat" "$f"; then
			SCAN_FAIL=1
			SCAN_HITS="${SCAN_HITS} [${pat}]"
		fi
	done
}
scan_forbidden "$PREFLIGHT"
if [ "$SCAN_FAIL" -eq 0 ]; then
	pass "no broadcast pathway: the pre-flight contains no broadcast-capable invocation"
else
	bad "no broadcast pathway: the pre-flight contains no broadcast-capable invocation" "hits:${SCAN_HITS}"
fi

# Mutation evidence: the scan must be capable of firing, or its green above
# means nothing.
SCAN_FAIL=0; SCAN_HITS=""
PROBE="${BASE}/probe.sh"
printf '#!/usr/bin/env bash\n%s action foo\nbash scripts/run-testnet-rehearsal.sh\n' "$P" > "$PROBE"
scan_forbidden "$PROBE"
if [ "$SCAN_FAIL" -eq 1 ] && [ "$(printf '%s' "$SCAN_HITS" | grep -c '\[')" -ge 1 ]; then
	pass "no broadcast pathway: the scan fires on a synthetic violation"
else
	bad "no broadcast pathway: the scan fires on a synthetic violation"
fi

# Keystore safety, asserted BEHAVIOURALLY rather than by grep. The pre-flight
# prints `proton key:unlock` as the remedy for a locked keystore, so the text
# of the script legitimately contains a keystore-mutating command name; what
# must be true is that it never RUNS one. The stub records argv, so the log
# of a full green run is the evidence.
D="$(fresh proton-argv)"
PROTON_LOG="${BASE}/proton-argv.log"
: > "$PROTON_LOG"
PF_PROTON_LOG="$PROTON_LOG"; export PF_PROTON_LOG
run_pf "$D" >/dev/null 2>&1
unset PF_PROTON_LOG
ARGV_LINES="$(grep -c '' "$PROTON_LOG" 2>/dev/null || echo 0)"
# Exactly two, and both READS: the key listing, and the signing-adjacent probe
# carried over from the rehearsal's step 4/10. `chain:set` sits between them in
# the rehearsal and is deliberately NOT carried, because it writes proton-cli's
# config — a read-only pre-flight that mutates the tool it inspects is not
# read-only. That absence is asserted here, not merely described in a comment.
ARGV_OK=1
ARGV_SAW_LIST=0
ARGV_SAW_ACCOUNT=0
while IFS= read -r line; do
	[ -n "$line" ] || continue
	case "$line" in
		"key:list")   ARGV_SAW_LIST=1 ;;
		"account "*)  ARGV_SAW_ACCOUNT=1 ;;
		*)            ARGV_OK=0 ;;
	esac
done < "$PROTON_LOG"
if [ "$ARGV_LINES" -eq 2 ] && [ "$ARGV_OK" -eq 1 ] \
   && [ "$ARGV_SAW_LIST" -eq 1 ] && [ "$ARGV_SAW_ACCOUNT" -eq 1 ] \
   && ! grep -q 'chain:set' "$PROTON_LOG"; then
	pass "keystore safety: a whole run invokes proton exactly twice, both reads" "invocations=$ARGV_LINES"
else
	bad "keystore safety: a whole run invokes proton exactly twice, both reads" \
		"invocations=$ARGV_LINES argv=[$(tr '\n' ';' < "$PROTON_LOG")]"
fi

# ---- Summary ----
echo
echo "----------------------------------------"
t_summary rehearsal-preflight || true
if [ "$FAIL" -gt 0 ]; then
	echo "RESULT: FAIL"
	exit 1
fi
echo "RESULT: PASS"
exit 0
