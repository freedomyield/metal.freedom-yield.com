#!/usr/bin/env bash
# check-identity-pq.sh — repo-mode check of the operator identity ML-DSA
# (FIPS 204) signature over public/api/identity.json. Accepts every level in
# FYIPQ_ACCEPTED_ALGORITHMS (scripts/lib/identity-pq.sh) and passes only when
# the declared level, the public key's actual level, the file names / URLs and
# the fingerprint all agree. Spec:
# docs/superpowers/specs/2026-12-08-identity-mldsa-all-levels-design.md. Read-only; no alerting (check-identity-pins.sh
# is the alerting checker and is deliberately separate).
#
# CHAIN: none. PRIME_DIRECTIVE: TESTNET-FIRST — no broadcast pathway.
#
# Usage: bash scripts/check-identity-pq.sh [--require-sig-verify]
#   env FYD_REPO_ROOT  repo root (default: this script's repo)
#   env FY_OPENSSL     explicit OpenSSL >= 3.5 binary (see scripts/lib/identity-pq.sh)
#
# Exit codes:
#   0  manifest is schema v1 (no PQ signature expected) or v2 and fully valid
#   2  cannot run (jq missing, manifest unreadable / invalid JSON, bad usage)
#   3  v2 manifest but a check failed: the declared algorithm, the public
#      key's actual level, the file names / URLs and the fingerprint do not all
#      agree (or the algorithm is not an accepted level), or the signature is
#      invalid
#   4  --require-sig-verify given but no OpenSSL >= 3.5 is available
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO="${FYD_REPO_ROOT:-$(cd "$SCRIPT_DIR/.." && pwd)}"
# shellcheck source=lib/identity-pq.sh
. "$SCRIPT_DIR/lib/identity-pq.sh"

REQUIRE=0
for a in "$@"; do
	case "$a" in
		--require-sig-verify) REQUIRE=1 ;;
		*) echo "usage: $0 [--require-sig-verify]" >&2; exit 2 ;;
	esac
done

command -v jq >/dev/null 2>&1 || { echo "ERROR: jq not found" >&2; exit 2; }
MANIFEST="$REPO/public/api/identity.json"
[ -r "$MANIFEST" ] || { echo "ERROR: cannot read $MANIFEST" >&2; exit 2; }
SV="$(jq -r '.schema_version' "$MANIFEST" 2>/dev/null)" || { echo "ERROR: $MANIFEST is not valid JSON" >&2; exit 2; }

if [ "$SV" = "1" ]; then
	echo "schema_version 1: no ML-DSA signature expected"
	exit 0
fi
if [ "$SV" != "2" ]; then
	echo "FAIL: unsupported schema_version '$SV'" >&2
	exit 3
fi

OSSL=""
OSSL="$(fyipq__resolve_openssl)" || OSSL=""
if [ -z "$OSSL" ] && [ "$REQUIRE" = "1" ]; then
	echo "ERROR: --require-sig-verify but no OpenSSL >= ${FYIPQ_MIN_OPENSSL} available" >&2
	exit 4
fi

FAILS=0
fail() { echo "FAIL: $1" >&2; FAILS=$((FAILS + 1)); }

# pq_string <key> — verification_pq.<key> exactly as written when it is a
# string of printable ASCII (space to tilde); EMPTY for anything else (absent,
# null, number, array, object, any control character, or verification_pq itself
# not an object). Printable-only is what keeps command substitution from
# silently trimming a trailing newline off the value ("ML-DSA-87\n" must not
# read as "ML-DSA-87").
pq_string() {
	jq -r --arg k "$1" '(.verification_pq | objects | .[$k] | strings | select(test("\\A[ -~]*\\z"))) // ""' "$MANIFEST" 2>/dev/null || true
}
# pq_shown <key> — a safe one-line rendering for FAIL messages only.
pq_shown() {
	jq -r --arg k "$1" '(.verification_pq | objects | .[$k]) | if type == "string" then . else tojson end' "$MANIFEST" 2>/dev/null \
		| LC_ALL=C tr -d '\000-\037\177' | cut -c1-64
}

# The declared level must be exactly one of the accepted levels; every file
# name and URL below is derived from it. Anything else stops here (exit 3).
claimed_algorithm="$(pq_string algorithm)"
if ! fyipq__is_accepted_algorithm "$claimed_algorithm"; then
	fail "verification_pq.algorithm is '$(pq_shown algorithm)', expected one of ${FYIPQ_ACCEPTED_ALGORITHMS}"
	exit 3
fi
PUB_REL="$(fyipq__pub_rel_for "$claimed_algorithm")" || { fail "no public key path for ${claimed_algorithm}"; exit 3; }
SIG_REL="$(fyipq__sig_rel_for "$claimed_algorithm")" || { fail "no signature path for ${claimed_algorithm}"; exit 3; }
PUB_URL="$(fyipq__pub_url_for "$claimed_algorithm")" || { fail "no public key URL for ${claimed_algorithm}"; exit 3; }
SIG_URL="$(fyipq__sig_url_for "$claimed_algorithm")" || { fail "no signature URL for ${claimed_algorithm}"; exit 3; }

PUB="$REPO/$PUB_REL"
SIG="$REPO/$SIG_REL"
[ -f "$PUB" ] || fail "missing $PUB_REL"
[ -f "$SIG" ] || fail "missing $SIG_REL"

# the other verification_pq fields must equal the library constants / derived values.
chk_field() { # field expected
	local got
	got="$(pq_string "$1")"
	[ "$got" = "$2" ] || fail "verification_pq.$1 is '$(pq_shown "$1")', expected '$2'"
}
chk_field standard "$FYIPQ_STANDARD"
chk_field context_string "$FYIPQ_CONTEXT"
chk_field pubkey_url "$PUB_URL"
chk_field signature_url "$SIG_URL"
chk_field minimum_openssl_version "$FYIPQ_MIN_OPENSSL"

if [ -f "$PUB" ]; then
	WANT_FP="$(pq_string pubkey_fingerprint)"
	GOT_FP="$(fyipq__pub_fingerprint "$PUB")" || GOT_FP=""
	if [ -z "$GOT_FP" ]; then
		fail "cannot compute fingerprint of $PUB_REL"
	elif [ "$GOT_FP" != "$WANT_FP" ]; then
		fail "pubkey_fingerprint mismatch: manifest '${WANT_FP}' vs $PUB_REL '${GOT_FP}'"
	fi
fi

if [ -n "$OSSL" ]; then
	# The committed key's actual level must be the declared one: a valid
	# signature by a key of another level is not the declared identity key.
	if [ -f "$PUB" ]; then
		key_algorithm="$(fyipq__pub_algorithm "$OSSL" "$PUB")"
		[ "$key_algorithm" = "$claimed_algorithm" ] \
			|| fail "$PUB_REL is a '${key_algorithm}' key, expected '${claimed_algorithm}'"
	fi
	if [ -f "$PUB" ] && [ -f "$SIG" ]; then
		fyipq__verify "$OSSL" "$PUB" "$MANIFEST" "$SIG" || fail "${claimed_algorithm} signature does not verify"
	fi
else
	echo "signature not verified (no OpenSSL >= ${FYIPQ_MIN_OPENSSL})"
fi

if [ "$FAILS" -ne 0 ]; then exit 3; fi
echo "OK: schema_version 2, ${claimed_algorithm} identity checks passed"
exit 0
