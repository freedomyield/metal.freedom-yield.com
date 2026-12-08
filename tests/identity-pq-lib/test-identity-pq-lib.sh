#!/usr/bin/env bash
# test-identity-pq-lib.sh — properties of scripts/lib/identity-pq.sh.
# CHAIN: none. PRIME_DIRECTIVE: TESTNET-FIRST — safe, no broadcast pathway.
set -u
REPO_SRC="$(cd "$(dirname "$0")/../.." && pwd)"
LIB="${REPO_SRC}/scripts/lib/identity-pq.sh"
. "${REPO_SRC}/tests/lib/pq-test-key.sh"
PASS=0; FAIL=0
. "${REPO_SRC}/tests/lib/assert.sh"
pass() { t_pass "$1"; }
bad()  { t_fail "$1"; }
skip_pass() { echo "SKIP: $1"; [ "$FAIL" -eq 0 ] || { echo "RESULT: FAIL"; exit 1; }; echo "RESULT: PASS"; exit 0; }
[ -r "$LIB" ] || { echo "FATAL: $LIB missing" >&2; exit 1; }
. "$LIB"
# L0 the current parameter set and every name derived from it, stated as
# literals here ON PURPOSE: comparing the library with itself could not catch
# a change of algorithm. Runs before the OpenSSL skip so it always runs.
for pair in \
	"FYIPQ_SIGNING_ALGORITHM|ML-DSA-87" \
	"FYIPQ_ACCEPTED_ALGORITHMS|ML-DSA-44 ML-DSA-65 ML-DSA-87" \
	"FYIPQ_STANDARD|FIPS 204" \
	"FYIPQ_CONTEXT|freedom-yield/validator-identity" \
	"FYIPQ_MIN_OPENSSL|3.5" \
	"FYIPQ_SITE_URL|https://metal.freedom-yield.com" \
	"FYIPQ_PUB_REL|public/.well-known/operator-identity-mldsa87.pub" \
	"FYIPQ_SIG_REL|public/api/identity.json.mldsa87.sig" \
	"FYIPQ_PUB_URL|https://metal.freedom-yield.com/.well-known/operator-identity-mldsa87.pub" \
	"FYIPQ_SIG_URL|https://metal.freedom-yield.com/api/identity.json.mldsa87.sig" \
	"FYIPQ_ENC_BASENAME|operator-identity-mldsa87.enc.pem" \
	"FYIPQ_UNLOCKED_BASENAME|operator-identity-mldsa87.unlocked.pem"; do
	k="${pair%%|*}"; w="${pair#*|}"; g="${!k}"
	[ "$g" = "$w" ] && pass "L0 $k = $w" || bad "L0 $k is '$g', expected '$w'"
done
# L0b the accepted-level functions (pure string work, no OpenSSL; runs before
# the skip). Exact match only: case, whitespace, prefix, non-names all -> 1.
for a in "ML-DSA-44" "ML-DSA-65" "ML-DSA-87"; do
	fyipq__is_accepted_algorithm "$a" && pass "L0b is_accepted '$a'" || bad "L0b is_accepted '$a' rejected"
done
for a in "" "null" "ml-dsa-87" "ML-DSA-87 " " ML-DSA-87" "ML-DSA-8" "ML-DSA-128" "87" "ML-DSA-44 ML-DSA-65" "ML-DSA-*" "*" "ML-DSA-87
"; do
	out="$(fyipq__is_accepted_algorithm "$a")"; rc=$?
	{ [ "$rc" -eq 1 ] && [ -z "$out" ]; } && pass "L0b is_accepted rejects '$a'" || bad "L0b is_accepted accepted/printed '$a' (rc=$rc out=$out)"
done
# no argument at all is also a rejection (set -u safe)
fyipq__is_accepted_algorithm >/dev/null 2>&1 && bad "L0b is_accepted with no argument accepted" || pass "L0b is_accepted with no argument -> 1"
for pair in "ML-DSA-44|mldsa44" "ML-DSA-65|mldsa65" "ML-DSA-87|mldsa87"; do
	a="${pair%%|*}"; w="${pair#*|}"; g="$(fyipq__file_tag "$a")"
	[ "$g" = "$w" ] && pass "L0b file_tag $a = $w" || bad "L0b file_tag $a is '$g', expected '$w'"
done
for a in "ML-DSA-128" "" "ml-dsa-65" "ML-DSA-65 "; do
	out="$(fyipq__file_tag "$a")"; rc=$?
	{ [ "$rc" -eq 1 ] && [ -z "$out" ]; } && pass "L0b file_tag rejects '$a' with no output" || bad "L0b file_tag '$a' rc=$rc out=$out"
done
for fn in fyipq__pub_rel_for fyipq__sig_rel_for fyipq__pub_url_for fyipq__sig_url_for; do
	out="$($fn "ML-DSA-128")"; rc=$?
	{ [ "$rc" -eq 1 ] && [ -z "$out" ]; } && pass "L0b $fn rejects ML-DSA-128 with no output" || bad "L0b $fn ML-DSA-128 rc=$rc out=$out"
	out="$($fn " ML-DSA-65")"; rc=$?
	{ [ "$rc" -eq 1 ] && [ -z "$out" ]; } && pass "L0b $fn rejects ' ML-DSA-65' with no output" || bad "L0b $fn ' ML-DSA-65' rc=$rc out=$out"
done
# literal expectations on purpose (a table compared with itself catches nothing)
for pair in \
	"fyipq__pub_rel_for ML-DSA-44|public/.well-known/operator-identity-mldsa44.pub" \
	"fyipq__sig_rel_for ML-DSA-65|public/api/identity.json.mldsa65.sig" \
	"fyipq__pub_rel_for ML-DSA-87|public/.well-known/operator-identity-mldsa87.pub" \
	"fyipq__pub_url_for ML-DSA-44|https://metal.freedom-yield.com/.well-known/operator-identity-mldsa44.pub" \
	"fyipq__sig_url_for ML-DSA-65|https://metal.freedom-yield.com/api/identity.json.mldsa65.sig" \
	"fyipq__sig_url_for ML-DSA-87|https://metal.freedom-yield.com/api/identity.json.mldsa87.sig"; do
	cmd="${pair%%|*}"; w="${pair#*|}"; g="$($cmd)"
	[ "$g" = "$w" ] && pass "L0b $cmd = $w" || bad "L0b $cmd is '$g', expected '$w'"
done
fy_pq_prereq_or_skip skip_pass
OSSL="$(fyipq__resolve_openssl)"
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/../.." && pwd)/tests/lib/tmpdir-guard.sh"
WORK="$(tg_make_tmpdir identity-pq-lib)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }; trap 'tg_remove_tmpdir "$WORK"' EXIT
mkdir -p "$WORK/repo/public/.well-known" "$WORK/keys"; chmod 700 "$WORK/keys"
fy_pq_make_master "$WORK/keys"
fy_pq_install "$WORK/keys" "$WORK/repo"
# L0c fy_pq_make_master takes an optional level; a value outside the accepted
# set stops with 1 and creates no key.
for a in ML-DSA-44 ML-DSA-65 ML-DSA-87; do
	mkdir -p "$WORK/mk-$a"
	fy_pq_make_master "$WORK/mk-$a" "$a" \
		&& [ "$("$OSSL" pkey -in "$WORK/mk-$a/master.pem" -noout -text </dev/null 2>/dev/null | head -n 1 | sed 's/ Private-Key:.*$//')" = "$a" ] \
		&& pass "L0c fy_pq_make_master $a makes a $a key" || bad "L0c fy_pq_make_master $a"
done
mkdir -p "$WORK/mk-bad"
fy_pq_make_master "$WORK/mk-bad" "ml-dsa-65" >/dev/null 2>&1; rc=$?
{ [ "$rc" -eq 1 ] && [ ! -e "$WORK/mk-bad/master.pem" ]; } && pass "L0c fy_pq_make_master lower-case level -> 1, no key" || bad "L0c lower-case level rc=$rc"
fy_pq_make_master "$WORK/mk-bad" "ML-DSA-128" >/dev/null 2>&1; rc=$?
{ [ "$rc" -eq 1 ] && [ ! -e "$WORK/mk-bad/master.pem" ]; } && pass "L0c fy_pq_make_master ML-DSA-128 -> 1, no key" || bad "L0c bad level rc=$rc"
fy_pq_make_master "$WORK/mk-bad" "" >/dev/null 2>&1; rc=$?
{ [ "$rc" -eq 1 ] && [ ! -e "$WORK/mk-bad/master.pem" ]; } && pass "L0c fy_pq_make_master explicit empty level -> 1, no key" || bad "L0c empty level rc=$rc"
PUB="$WORK/repo/${FYIPQ_PUB_REL}"
UNL="$WORK/keys/${FYIPQ_UNLOCKED_BASENAME}"
printf 'payload\n' > "$WORK/msg"

# L1 fingerprint without OpenSSL equals OpenSSL's DER digest
want="sha256:$("$OSSL" pkey -pubin -in "$PUB" -outform DER </dev/null | fyipq__sha256_hex)"
got="$(fyipq__pub_fingerprint "$PUB")"
[ "$got" = "$want" ] && pass "L1 fingerprint matches OpenSSL DER digest" || bad "L1 got=$got want=$want"
# L1-mutation: a PEM with one changed body char must give a different fingerprint
sed '2s/^./A/' "$PUB" > "$WORK/mut.pub"
[ "$(fyipq__pub_fingerprint "$WORK/mut.pub" 2>/dev/null)" != "$want" ] && pass "L1m body change changes fingerprint" || bad "MUTATION NOT CAUGHT: L1m"
# L2 malformed input rejected
printf 'not a key\n' > "$WORK/junk.pub"
fyipq__pub_fingerprint "$WORK/junk.pub" >/dev/null 2>&1 && bad "L2 junk accepted" || pass "L2 junk PEM rejected"
# L2b valid charset but undecodable or empty DER must be rejected, not hashed
printf -- '-----BEGIN PUBLIC KEY-----\n====\n-----END PUBLIC KEY-----\n' > "$WORK/eq.pub"
printf -- '-----BEGIN PUBLIC KEY-----\nAAA\n-----END PUBLIC KEY-----\n' > "$WORK/aaa.pub"
for f in "$WORK/eq.pub" "$WORK/aaa.pub"; do
	out="$(fyipq__pub_fingerprint "$f" 2>/dev/null)"; rc=$?
	if [ "$rc" -ne 0 ] && [ -z "$out" ]; then pass "L2b bad body rejected: $(basename "$f")"
	else bad "L2b bad body accepted: $(basename "$f") rc=$rc out=$out"; fi
done
# L3 LibreSSL / old OpenSSL never accepted; FY_OPENSSL is exclusive
cat > "$WORK/fake-libressl" <<'EOF'
#!/bin/sh
echo "LibreSSL 3.3.6"
EOF
cat > "$WORK/fake-ossl30" <<'EOF'
#!/bin/sh
echo "OpenSSL 3.0.13 30 Jan 2024 (Library: OpenSSL 3.0.13 30 Jan 2024)"
EOF
chmod +x "$WORK/fake-libressl" "$WORK/fake-ossl30"
fyipq__openssl_ok "$WORK/fake-libressl" && bad "L3 LibreSSL accepted" || pass "L3 LibreSSL rejected"
fyipq__openssl_ok "$WORK/fake-ossl30" && bad "L3 OpenSSL 3.0 accepted" || pass "L3 OpenSSL 3.0 rejected"
( FY_OPENSSL="$WORK/fake-libressl" fyipq__resolve_openssl >/dev/null ) && bad "L3 FY_OPENSSL fallthrough" || pass "L3 bad FY_OPENSSL is not silently replaced"
# L4 sign/verify round trip; wrong context rejected
fyipq__sign "$OSSL" "$UNL" "$WORK/msg" "$WORK/sig" && fyipq__verify "$OSSL" "$PUB" "$WORK/msg" "$WORK/sig" \
  && pass "L4 sign/verify round trip" || bad "L4 round trip failed"
"$OSSL" pkeyutl -sign -inkey "$UNL" -rawin -in "$WORK/msg" -pkeyopt context-string:other -out "$WORK/sig-other" </dev/null
fyipq__verify "$OSSL" "$PUB" "$WORK/msg" "$WORK/sig-other" && bad "MUTATION NOT CAUGHT: L4 other context verified" || pass "L4 other context rejected"
# L5 algorithm label
[ "$(fyipq__pub_algorithm "$OSSL" "$PUB")" = "ML-DSA-87" ] && pass "L5 algorithm ML-DSA-87" || bad "L5 algorithm"
# L6 unlocked checks: ok, inside repo, wrong basename, stale
fyipq__check_unlocked "$UNL" "$WORK/repo" 2>/dev/null && pass "L6 fresh unlocked key accepted" || bad "L6 fresh rejected"
cp "$UNL" "$WORK/repo/${FYIPQ_UNLOCKED_BASENAME}"
fyipq__check_unlocked "$WORK/repo/${FYIPQ_UNLOCKED_BASENAME}" "$WORK/repo" 2>/dev/null && bad "L6 in-repo accepted" || pass "L6 in-repo rejected"
cp "$UNL" "$WORK/keys/other.pem"
fyipq__check_unlocked "$WORK/keys/other.pem" "$WORK/repo" 2>/dev/null && bad "L6 wrong basename accepted" || pass "L6 wrong basename rejected"
touch -t 202001010000 "$UNL"
fyipq__check_unlocked "$UNL" "$WORK/repo" 2>/dev/null && bad "L6 stale accepted" || pass "L6 stale rejected"
# L8-L11 mtime portability and fail-closed staleness
mkfake() { # <dir> <script body>
	mkdir -p "$1"; printf '#!/bin/sh\n%s\n' "$2" > "$1/stat"; chmod +x "$1/stat"
}
mkfake "$WORK/gnu" 'case "$1" in -f) echo "  File: \"x\""; exit 1;; -c) echo 1700000000; exit 0;; esac; exit 2'
mkfake "$WORK/gnu2" 'case "$1" in -f) echo 42; exit 0;; -c) echo 1700000002; exit 0;; esac; exit 2'
mkfake "$WORK/bsd" 'case "$1" in -c) echo "stat: invalid option" >&2; exit 1;; -f) echo 1700000001; exit 0;; esac; exit 2'
mkfake "$WORK/junk" 'echo "  File: junk"; exit 0'
r="$(PATH="$WORK/gnu:$PATH" fyipq__mtime "$UNL")"; [ "$r" = "1700000000" ] && pass "L8 GNU-like stat" || bad "MUTATION NOT CAUGHT: L8 GNU-like stat got '$r'"
r="$(PATH="$WORK/gnu2:$PATH" fyipq__mtime "$UNL")"; [ "$r" = "1700000002" ] && pass "L8 GNU stat tried before BSD (-f yields digits)" || bad "MUTATION NOT CAUGHT: L8 BSD-first order got '$r'"
r="$(PATH="$WORK/bsd:$PATH" fyipq__mtime "$UNL")"; [ "$r" = "1700000001" ] && pass "L8 BSD-like stat" || bad "L8 BSD-like stat got '$r'"
touch "$UNL"
PATH="$WORK/junk:$PATH" fyipq__mtime "$UNL" >/dev/null; rc=$?
[ "$rc" -eq 1 ] && pass "L9 non-numeric mtime -> 1" || bad "L9 mtime rc=$rc"
err="$(PATH="$WORK/junk:$PATH" fyipq__check_unlocked "$UNL" "$WORK/repo" 2>&1 >/dev/null)"; rc=$?
{ [ "$rc" -eq 1 ] && printf '%s' "$err" | grep -q '^ERROR:'; } && pass "L9 check_unlocked fail-closed with ERROR" || bad "L9 check_unlocked rc=$rc err=$err"
FY_PQ_UNLOCK_MAX_AGE_SEC=abc fyipq__check_unlocked "$UNL" "$WORK/repo" 2>/dev/null \
  && bad "MUTATION NOT CAUGHT: L10 non-numeric max age accepted" || pass "L10 non-numeric max age rejected"
touch -t "$(( $(date +%Y) + 1 ))06010000" "$UNL"
fyipq__check_unlocked "$UNL" "$WORK/repo" 2>/dev/null && bad "L11 future mtime accepted" || pass "L11 future mtime rejected"
touch "$UNL"
# L7 drop_unlocked never deletes another basename
fyipq__drop_unlocked "$WORK/keys/other.pem"; [ -f "$WORK/keys/other.pem" ] && pass "L7 other file kept" || bad "L7 deleted a non-unlocked file"
fyipq__drop_unlocked "$UNL"; [ ! -e "$UNL" ] && pass "L7 unlocked file deleted" || bad "L7 unlocked not deleted"

t_summary identity-pq-lib && { echo "RESULT: PASS"; exit 0; } || { echo "RESULT: FAIL"; exit 1; }
