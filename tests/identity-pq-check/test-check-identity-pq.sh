#!/usr/bin/env bash
# test-check-identity-pq.sh — properties of scripts/check-identity-pq.sh.
# CHAIN: none. PRIME_DIRECTIVE: TESTNET-FIRST — safe, no broadcast pathway.
set -u
REPO_SRC="$(cd "$(dirname "$0")/../.." && pwd)"
CHECK="${REPO_SRC}/scripts/check-identity-pq.sh"
. "${REPO_SRC}/tests/lib/pq-test-key.sh"
. "${REPO_SRC}/tests/lib/assert.sh"
. "${REPO_SRC}/tests/lib/tmpdir-guard.sh"
pass() { t_pass "$1"; }
bad()  { t_fail "$1"; }
skip_pass() { echo "SKIP: $1"; echo "RESULT: PASS"; exit 0; }
fy_pq_prereq_or_skip skip_pass
command -v jq >/dev/null 2>&1 || { echo "FATAL: jq missing" >&2; exit 1; }
OSSL="$(fyipq__resolve_openssl)"
WORK="$(tg_make_tmpdir check-identity-pq)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }; trap 'tg_remove_tmpdir "$WORK"' EXIT
mkdir -p "$WORK/keys"; chmod 700 "$WORK/keys"
fy_pq_make_master "$WORK/keys"

# build_repo <dir> <schema_version> — fresh fixture repo; v2 gets verification_pq, pub, sig.
build_repo() {
	local r="$1" v="$2" fp
	rm -rf "$r"; mkdir -p "$r/public/api" "$r/public/.well-known"
	fy_pq_install "$WORK/keys" "$r"
	rm -f "$WORK/keys/${FYIPQ_UNLOCKED_BASENAME}"
	if [ "$v" = "1" ]; then
		rm -f "$r/${FYIPQ_PUB_REL}"
		jq -n '{schema_version:1, verification:{}}' > "$r/public/api/identity.json"
		return 0
	fi
	fp="$(fyipq__pub_fingerprint "$r/${FYIPQ_PUB_REL}")"
	jq -n --arg a "$FYIPQ_SIGNING_ALGORITHM" --arg s "$FYIPQ_STANDARD" --arg c "$FYIPQ_CONTEXT" \
		--arg pu "$FYIPQ_PUB_URL" --arg su "$FYIPQ_SIG_URL" --arg fp "$fp" --arg m "$FYIPQ_MIN_OPENSSL" \
		'{schema_version:2, verification:{}, verification_pq:{algorithm:$a, standard:$s, context_string:$c,
		  pubkey_url:$pu, pubkey_fingerprint:$fp, signature_url:$su, method:"openssl pkeyutl -verify ...",
		  minimum_openssl_version:$m}}' > "$r/public/api/identity.json"
	cp "$WORK/keys/master.pem" "$WORK/keys/${FYIPQ_UNLOCKED_BASENAME}"
	fyipq__sign "$OSSL" "$WORK/keys/${FYIPQ_UNLOCKED_BASENAME}" "$r/public/api/identity.json" "$r/${FYIPQ_SIG_REL}"
	rm -f "$WORK/keys/${FYIPQ_UNLOCKED_BASENAME}"
}
# run <repo> [args...] — sets RC and OUT
run() { local r="$1"; shift; OUT="$(FYD_REPO_ROOT="$r" bash "$CHECK" "$@" 2>&1)"; RC=$?; }
expect() { # name want_rc
	if [ "$RC" = "$2" ]; then pass "$1 (rc=$RC)"; else bad "$1 want rc=$2 got rc=$RC: $OUT"; fi
}
R="$WORK/repo"

build_repo "$R" 1; run "$R"; expect "C1 v1 manifest" 0
case "$OUT" in *"schema_version 1: no ML-DSA signature expected"*) pass "C1 line printed" ;; *) bad "C1 line missing: $OUT" ;; esac

build_repo "$R" 2; run "$R" --require-sig-verify; expect "C2 valid v2" 0

build_repo "$R" 2; rm -f "$R/${FYIPQ_SIG_REL}"; run "$R"; expect "C3 sig deleted" 3

build_repo "$R" 2; printf '\x00' | dd of="$R/${FYIPQ_SIG_REL}" bs=1 seek=100 conv=notrunc 2>/dev/null
# a second, different byte so the flip cannot be a no-op if byte 100 was already 00
printf '\xff' | dd of="$R/${FYIPQ_SIG_REL}" bs=1 seek=101 conv=notrunc 2>/dev/null
run "$R"; expect "C4 sig byte flipped" 3

build_repo "$R" 2
fp="$(jq -r .verification_pq.pubkey_fingerprint "$R/public/api/identity.json")"
last="${fp: -1}"; new=a; [ "$last" = "a" ] && new=b
jq --arg f "${fp%?}${new}" '.verification_pq.pubkey_fingerprint=$f' "$R/public/api/identity.json" > "$WORK/m.json" && cp "$WORK/m.json" "$R/public/api/identity.json"
run "$R" --require-sig-verify; expect "C5 fingerprint changed" 3
# C5 must be the fingerprint check itself, not the signature check: re-sign the edited manifest
cp "$WORK/keys/master.pem" "$WORK/keys/${FYIPQ_UNLOCKED_BASENAME}"
fyipq__sign "$OSSL" "$WORK/keys/${FYIPQ_UNLOCKED_BASENAME}" "$R/public/api/identity.json" "$R/${FYIPQ_SIG_REL}"
rm -f "$WORK/keys/${FYIPQ_UNLOCKED_BASENAME}"
run "$R"; expect "C5b fingerprint changed, signature valid" 3
case "$OUT" in *fingerprint*) pass "C5b names fingerprint" ;; *) bad "C5b output lacks fingerprint: $OUT" ;; esac

build_repo "$R" 2
jq '.verification_pq.context_string="other/context"' "$R/public/api/identity.json" > "$WORK/m.json" && cp "$WORK/m.json" "$R/public/api/identity.json"
cp "$WORK/keys/master.pem" "$WORK/keys/${FYIPQ_UNLOCKED_BASENAME}"
fyipq__sign "$OSSL" "$WORK/keys/${FYIPQ_UNLOCKED_BASENAME}" "$R/public/api/identity.json" "$R/${FYIPQ_SIG_REL}"
rm -f "$WORK/keys/${FYIPQ_UNLOCKED_BASENAME}"
run "$R"; expect "C6 context_string changed" 3

build_repo "$R" 2
OUT="$(FY_OPENSSL=/usr/bin/false FYD_REPO_ROOT="$R" bash "$CHECK" --require-sig-verify 2>&1)"; RC=$?
expect "C7a no openssl + --require-sig-verify" 4
OUT="$(FY_OPENSSL=/usr/bin/false FYD_REPO_ROOT="$R" bash "$CHECK" 2>&1)"; RC=$?
expect "C7b no openssl, no flag" 0
case "$OUT" in *"signature not verified (no OpenSSL >= 3.5)"*) pass "C7b line printed" ;; *) bad "C7b line missing: $OUT" ;; esac

# C10 the manifest declares ML-DSA-87 but the committed key is an ML-DSA-65
# key, everything else self-consistent (fingerprint of that key, signature by
# that key, URLs and file names of the declared level) -> 3. Why it is safe to
# accept three levels: what makes a key the identity key is the ed25519
# signature over verification_pq (algorithm + pubkey_fingerprint); the declared
# level, the key's actual level, the file names / URLs and the fingerprint must
# all agree, so a valid signature by a key of another level still fails here.
# (Spec 2026-12-08 §6.2.)
build_repo "$R" 2
"$OSSL" genpkey -algorithm ML-DSA-65 -out "$WORK/k65.pem" </dev/null 2>/dev/null
"$OSSL" pkey -in "$WORK/k65.pem" -pubout -out "$R/${FYIPQ_PUB_REL}" </dev/null
jq --arg f "$(fyipq__pub_fingerprint "$R/${FYIPQ_PUB_REL}")" '.verification_pq.pubkey_fingerprint=$f' \
	"$R/public/api/identity.json" > "$WORK/m.json" && cp "$WORK/m.json" "$R/public/api/identity.json"
fyipq__sign "$OSSL" "$WORK/k65.pem" "$R/public/api/identity.json" "$R/${FYIPQ_SIG_REL}"
fyipq__verify "$OSSL" "$R/${FYIPQ_PUB_REL}" "$R/public/api/identity.json" "$R/${FYIPQ_SIG_REL}" \
	&& pass "C10 fixture: the ML-DSA-65 signature itself verifies" || bad "C10 fixture broken: 65 signature does not verify"
run "$R" --require-sig-verify; expect "C10 committed key is ML-DSA-65" 3
case "$OUT" in *"is a 'ML-DSA-65' key, expected 'ML-DSA-87'"*) pass "C10 names the key's algorithm" ;; *) bad "C10 output lacks the key algorithm: $OUT" ;; esac

# resign_repo <repo> — re-sign the (edited) manifest with the fixture master key,
# so only the edited field can be the reason for a failure.
resign_repo() {
	cp "$WORK/keys/master.pem" "$WORK/keys/${FYIPQ_UNLOCKED_BASENAME}"
	fyipq__sign "$OSSL" "$WORK/keys/${FYIPQ_UNLOCKED_BASENAME}" "$1/public/api/identity.json" "$1/${FYIPQ_SIG_REL}"
	rm -f "$WORK/keys/${FYIPQ_UNLOCKED_BASENAME}"
}
# edit_manifest <repo> <jq filter> [jq args...] — apply a jq edit in place.
edit_manifest() {
	local r="$1" f="$2"; shift 2
	jq "$@" "$f" "$r/public/api/identity.json" > "$WORK/m.json" && cp "$WORK/m.json" "$r/public/api/identity.json"
}

# C11 verification_pq.algorithm outside the accepted set — every unexpected
# shape (spec §6.3) -> 3, re-signed so ONLY the algorithm can be the reason,
# and the output names the accepted set.
n=0
for f in \
	'.verification_pq.algorithm=""' \
	'.verification_pq.algorithm=null' \
	'del(.verification_pq.algorithm)' \
	'.verification_pq.algorithm="ml-dsa-87"' \
	'.verification_pq.algorithm="ML-DSA-87 "' \
	'.verification_pq.algorithm=" ML-DSA-87"' \
	'.verification_pq.algorithm="ML-DSA-87\n"' \
	'.verification_pq.algorithm="ML-DSA-87\u0000"' \
	'.verification_pq.algorithm="ML-DSA-128"' \
	'.verification_pq.algorithm="ML-DSA-44 ML-DSA-65"' \
	'.verification_pq.algorithm=87' \
	'.verification_pq.algorithm=["ML-DSA-87"]' \
	'.verification_pq.algorithm={"a":"ML-DSA-87"}'; do
	n=$((n + 1))
	build_repo "$R" 2; edit_manifest "$R" "$f"; resign_repo "$R"
	run "$R" --require-sig-verify; expect "C11.$n algorithm edit $f" 3
	case "$OUT" in *"expected one of ML-DSA-44 ML-DSA-65 ML-DSA-87"*) pass "C11.$n names the accepted set" ;; *) bad "C11.$n output lacks the accepted set: $OUT" ;; esac
done
build_repo "$R" 2; edit_manifest "$R" '.verification_pq.algorithm="ml-dsa-87"'; resign_repo "$R"
run "$R" --require-sig-verify
case "$OUT" in *"verification_pq.algorithm is 'ml-dsa-87', expected one of ML-DSA-44 ML-DSA-65 ML-DSA-87"*) pass "C11 the FAIL line shows the declared value" ;; *) bad "C11 FAIL line shape: $OUT" ;; esac
# C11 positive controls: the exact names of all three levels are accepted by the
# same path (a check that only ever says "no" proves nothing).
for a in ML-DSA-44 ML-DSA-65 ML-DSA-87; do
	d="$WORK/k-$a"; mkdir -p "$d"; chmod 700 "$d"
	fy_pq_make_master "$d" "$a"
	r="$WORK/repo-$a"; rm -rf "$r"; mkdir -p "$r/public/api" "$r/public/.well-known"
	pub_rel="$(fyipq__pub_rel_for "$a")"; sig_rel="$(fyipq__sig_rel_for "$a")"
	"$OSSL" pkey -in "$d/master.pem" -pubout -out "$r/$pub_rel" </dev/null
	jq -n --arg a "$a" --arg s "$FYIPQ_STANDARD" --arg c "$FYIPQ_CONTEXT" \
		--arg pu "$(fyipq__pub_url_for "$a")" --arg su "$(fyipq__sig_url_for "$a")" \
		--arg fp "$(fyipq__pub_fingerprint "$r/$pub_rel")" --arg m "$FYIPQ_MIN_OPENSSL" \
		'{schema_version:2, verification:{}, verification_pq:{algorithm:$a, standard:$s, context_string:$c,
		  pubkey_url:$pu, pubkey_fingerprint:$fp, signature_url:$su, method:"x", minimum_openssl_version:$m}}' > "$r/public/api/identity.json"
	fyipq__sign "$OSSL" "$d/master.pem" "$r/public/api/identity.json" "$r/$sig_rel"
	run "$r" --require-sig-verify; expect "C11+ $a declared, $a key and files" 0
	case "$OUT" in *"OK: schema_version 2, $a identity checks passed"*) pass "C11+ $a OK line" ;; *) bad "C11+ $a OK line: $OUT" ;; esac
done

# C12 verification_pq itself is not an object -> 3 (no jq crash, no exit 2).
for v in 'null' '"x"' '[]' '5' 'true'; do
	build_repo "$R" 2; edit_manifest "$R" ".verification_pq=$v"; resign_repo "$R"
	run "$R" --require-sig-verify; expect "C12 verification_pq=$v" 3
	case "$OUT" in *"expected one of ML-DSA-44 ML-DSA-65 ML-DSA-87"*) pass "C12 verification_pq=$v names the accepted set" ;; *) bad "C12 verification_pq=$v output: $OUT" ;; esac
done
build_repo "$R" 2; edit_manifest "$R" 'del(.verification_pq)'; resign_repo "$R"
run "$R" --require-sig-verify; expect "C12 verification_pq absent" 3

# C13 invalid algorithm + no usable OpenSSL + --require-sig-verify -> 4 (the
# OpenSSL requirement is checked before the algorithm, as before).
build_repo "$R" 2; edit_manifest "$R" '.verification_pq.algorithm="ML-DSA-128"'; resign_repo "$R"
OUT="$(FY_OPENSSL="$WORK/no-such-openssl" FYD_REPO_ROOT="$R" bash "$CHECK" --require-sig-verify 2>&1)"; RC=$?
expect "C13 bad algorithm + no openssl + --require-sig-verify" 4
# C13b same without the flag: the algorithm check does not need OpenSSL -> 3.
OUT="$(FY_OPENSSL="$WORK/no-such-openssl" FYD_REPO_ROOT="$R" bash "$CHECK" 2>&1)"; RC=$?
expect "C13b bad algorithm + no openssl, no flag" 3

# C15 the context string is part of what a signature means (P9). The signing
# context is written here as a literal on purpose: a lib constant compared with
# itself could not notice that it had been changed. A signature made with the
# real context verifies (positive control); one made with another context, with
# every manifest field still correct, fails.
build_repo "$R" 2
cp "$WORK/keys/master.pem" "$WORK/keys/${FYIPQ_UNLOCKED_BASENAME}"
"$OSSL" pkeyutl -sign -inkey "$WORK/keys/${FYIPQ_UNLOCKED_BASENAME}" -rawin -in "$R/public/api/identity.json" \
	-pkeyopt "context-string:freedom-yield/validator-identity" -out "$R/${FYIPQ_SIG_REL}" </dev/null
run "$R" --require-sig-verify; expect "C15a signature made with the literal real context" 0
"$OSSL" pkeyutl -sign -inkey "$WORK/keys/${FYIPQ_UNLOCKED_BASENAME}" -rawin -in "$R/public/api/identity.json" \
	-pkeyopt "context-string:other/context" -out "$R/${FYIPQ_SIG_REL}" </dev/null
rm -f "$WORK/keys/${FYIPQ_UNLOCKED_BASENAME}"
run "$R" --require-sig-verify; expect "C15b signature made with another context" 3
case "$OUT" in *"signature does not verify"*) pass "C15b fails on the signature itself" ;; *) bad "C15b output: $OUT" ;; esac

# C14 declared level and file names / URLs of another level -> 3 (P4; the
# URLs and files come from the declared level, not from the signing level).
build_repo "$R" 2   # 87 declared; rename the files to the 65 names
mv "$R/${FYIPQ_PUB_REL}" "$R/$(fyipq__pub_rel_for ML-DSA-65)"; mv "$R/${FYIPQ_SIG_REL}" "$R/$(fyipq__sig_rel_for ML-DSA-65)"
run "$R" --require-sig-verify; expect "C14 declared 87, files named mldsa65" 3

# C16-C22 input table of spec 6.3 for the file / URL / schema_version rows.
# Each item breaks exactly ONE condition of an otherwise valid 87 fixture and
# expects 3 plus the sentence of the broken property in the output.
SV_PQ_URL_65_PUB="$(fyipq__pub_url_for ML-DSA-65)"
SV_PQ_URL_65_SIG="$(fyipq__sig_url_for ML-DSA-65)"

# C16 public key file absent, signature file present -> 3, "missing".
build_repo "$R" 2; rm -f "$R/${FYIPQ_PUB_REL}"
run "$R" --require-sig-verify; expect "C16 public key file absent" 3
case "$OUT" in *"missing ${FYIPQ_PUB_REL}"*) pass "C16 names the missing public key" ;; *) bad "C16 output lacks 'missing ${FYIPQ_PUB_REL}': $OUT" ;; esac

# C17 only signature_url points at the 65 name (pubkey_url stays correct) -> 3.
build_repo "$R" 2; edit_manifest "$R" '.verification_pq.signature_url=$u' --arg u "$SV_PQ_URL_65_SIG"; resign_repo "$R"
run "$R" --require-sig-verify; expect "C17 declared 87, signature_url names mldsa65" 3
case "$OUT" in *"verification_pq.signature_url"*) pass "C17 names signature_url" ;; *) bad "C17 output lacks signature_url: $OUT" ;; esac
case "$OUT" in *"verification_pq.pubkey_url"*) bad "C17 pubkey_url was also flagged (more than one condition broken): $OUT" ;; *) pass "C17 only signature_url is flagged" ;; esac

# C18 only pubkey_url points at another level (signature_url stays correct) -> 3.
build_repo "$R" 2; edit_manifest "$R" '.verification_pq.pubkey_url=$u' --arg u "$SV_PQ_URL_65_PUB"; resign_repo "$R"
run "$R" --require-sig-verify; expect "C18 declared 87, pubkey_url names mldsa65" 3
case "$OUT" in *"verification_pq.pubkey_url"*) pass "C18 names pubkey_url" ;; *) bad "C18 output lacks pubkey_url: $OUT" ;; esac
case "$OUT" in *"verification_pq.signature_url"*) bad "C18 signature_url was also flagged (more than one condition broken): $OUT" ;; *) pass "C18 only pubkey_url is flagged" ;; esac

# C19 pubkey_url absent / null; C20 signature_url absent / null -> 3, field named.
for k in pubkey_url signature_url; do
	for f in "del(.verification_pq.${k})" ".verification_pq.${k}=null"; do
		build_repo "$R" 2; edit_manifest "$R" "$f"; resign_repo "$R"
		run "$R" --require-sig-verify; expect "C19/C20 ${k} edit ${f}" 3
		case "$OUT" in *"verification_pq.${k}"*) pass "C19/C20 ${k} edit ${f} names the field" ;; *) bad "C19/C20 ${k} edit ${f} output lacks the field: $OUT" ;; esac
	done
done

# C21 two PEM blocks in the public key file -> 3 (the manifest signature is
# untouched; only the key file shape is wrong).
build_repo "$R" 2; cat "$R/${FYIPQ_PUB_REL}" "$R/${FYIPQ_PUB_REL}" > "$WORK/pub2.pem" && cp "$WORK/pub2.pem" "$R/${FYIPQ_PUB_REL}"
run "$R" --require-sig-verify; expect "C21 two PEM blocks in the public key file" 3
case "$OUT" in *"cannot compute fingerprint of ${FYIPQ_PUB_REL}"*) pass "C21 names the fingerprint failure" ;; *) bad "C21 output lacks the fingerprint failure: $OUT" ;; esac

# C22 schema_version 3 -> 3 (unsupported); schema_version absent -> never 0
# (measured on the tool as it is: 3, "unsupported schema_version 'null'").
build_repo "$R" 2; edit_manifest "$R" '.schema_version=3'; resign_repo "$R"
run "$R" --require-sig-verify; expect "C22a schema_version 3" 3
case "$OUT" in *"unsupported schema_version '3'"*) pass "C22a names the unsupported version" ;; *) bad "C22a output: $OUT" ;; esac
build_repo "$R" 2; edit_manifest "$R" 'del(.schema_version)'; resign_repo "$R"
run "$R" --require-sig-verify; expect "C22b schema_version absent" 3
case "$OUT" in *"unsupported schema_version"*) pass "C22b names the unsupported version" ;; *) bad "C22b output: $OUT" ;; esac

# C8 unreadable / invalid manifest -> 2
build_repo "$R" 2; printf 'not json' > "$R/public/api/identity.json"; run "$R"; expect "C8 invalid JSON" 2

t_summary identity-pq-check && { echo "RESULT: PASS"; exit 0; } || { echo "RESULT: FAIL"; exit 1; }
