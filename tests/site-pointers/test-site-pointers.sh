#!/usr/bin/env bash
# test-site-pointers.sh — suite for scripts/site/check-source-pointers.py.
#
# CHAIN: none — reads HTML fixtures and the repo's public/api/ examples and
#        schemas; builds a throwaway repo under tests/site-pointers/.tmp-site-pointers/
#        (removed at the end); no network, no host, no broadcast.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe.
#
# What it protects: every number on the site names (data-source-file,
# data-source-pointer) the JSON item it comes from. If the item is renamed in
# the writer, the number would go blank while every other gate stays green.
# This gate fails the build instead.
#
# Usage: bash tests/site-pointers/test-site-pointers.sh

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "$REPO_ROOT/tests/lib/assert.sh"
CHECKER="${REPO_ROOT}/scripts/site/check-source-pointers.py"
FIX="${REPO_ROOT}/tests/site-pointers/fixtures"
WORK="${REPO_ROOT}/tests/site-pointers/.tmp-site-pointers"

if [ ! -f "$CHECKER" ]; then
	echo "FATAL: checker not found at $CHECKER" >&2
	exit 1
fi

cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT
cleanup
mkdir -p "$WORK"

# run_checker NAME DIR [extra args] — sets RC and OUT (stdout+stderr).
run_checker() {
	OUT="$(python3 -I "$CHECKER" "$2" "${@:3}" 2>&1)"
	RC=$?
}
# expect_case NAME WANT_RC DIR — exit code only.
expect_case() {
	run_checker "$1" "$3"
	t_assert_eq "$1 (exit)" "$2" "$RC"
}

# --- the vocabulary really holds the names the fixtures use ------------------
VOCAB_OK=1
for key in stake self bootstrap pChain; do
	if ! grep -q "\"$key\"" "$REPO_ROOT/public/api/validator.example.json"; then
		VOCAB_OK=0
		t_fail "vocabulary has $key" "not in validator.example.json"
	fi
done
[ "$VOCAB_OK" -eq 1 ] && t_pass "vocabulary has stake/self/bootstrap/pChain"

# --- PASS cases ---------------------------------------------------------------
run_checker pass "$FIX/pass"
t_assert_eq "pass: right pairs (exit)" "0" "$RC"
t_assert_eq "pass: pair count" "3 pairs" "$(printf '%s\n' "$OUT" | tail -1)"

# A feed whose only source is the writer script (uptime-recent.json has no example,
# schema or live file): the names the writer emits are in the vocabulary.
run_checker writer-pass "$FIX/writer-pass"
t_assert_eq "writer-script-only feeds: right pairs (exit)" "0" "$RC"
t_assert_eq "writer-script-only feeds: pair count" "3 pairs" "$(printf '%s\n' "$OUT" | tail -1)"

run_checker no-pairs "$FIX/no-pairs"
t_assert_eq "no pairs (exit)" "0" "$RC"
t_assert_eq "no pairs: prints 0 pairs" "0 pairs" "$(printf '%s\n' "$OUT" | tail -1)"

run_checker skipped-dirs "$FIX/skipped-dirs"
t_assert_eq "api/ and status/ are not scanned (exit)" "0" "$RC"
t_assert_eq "api/ and status/ are not scanned: 0 pairs" "0 pairs" "$(printf '%s\n' "$OUT" | tail -1)"

# The site as it is right now: must pass. (Number of pairs is printed, not fixed:
# the redesign adds pairs to public/ and this gate must keep passing then.)
run_checker "current public/" "$REPO_ROOT/public"
t_assert_eq "current public/ (exit)" "0" "$RC"
case "$(printf '%s\n' "$OUT" | tail -1)" in
[0-9]*" pairs"*) t_pass "current public/ prints a pair count" ;;
*) t_fail "current public/ prints a pair count" "got: $(printf '%s\n' "$OUT" | tail -1)" ;;
esac

# --- FAIL cases ---------------------------------------------------------------
run_checker typo "$FIX/typo"
t_assert_eq "typo /stake/selff (exit)" "1" "$RC"
case "$OUT" in
*"index.html:3 validator.json /stake/selff"*) t_pass "typo: names file:line, file, pointer" ;;
*) t_fail "typo: names file:line, file, pointer" "got: $OUT" ;;
esac

run_checker nested "$FIX/nested"
t_assert_eq "nested dir typo (exit)" "1" "$RC"
case "$OUT" in
*"index.html:4 validator.json /stake/selff"*) t_pass "nested: line number is the element's line" ;;
*) t_fail "nested: line number is the element's line" "got: $OUT" ;;
esac

run_checker writer-typo "$FIX/writer-typo"
t_assert_eq "writer-script-only feed, one letter off (exit)" "1" "$RC"
case "$OUT" in
*"index.html:3 uptime-recent.json /window_dayz"*) t_pass "writer-typo: names file:line, file, pointer" ;;
*) t_fail "writer-typo: names file:line, file, pointer" "got: $OUT" ;;
esac

expect_case "file without pointer" 1 "$FIX/missing-pointer"
expect_case "pointer without file" 1 "$FIX/missing-file"
expect_case "unknown file" 1 "$FIX/unknown-file"
expect_case "empty attribute value" 1 "$FIX/empty-value"
expect_case "bad RFC 6901 escape (~2)" 1 "$FIX/bad-escape"

# --- the checker can not run: never a silent PASS ------------------------------
run_checker "missing dir" "$WORK/does-not-exist"
if [ "$RC" -ne 0 ]; then t_pass "missing dir is not a PASS"; else t_fail "missing dir is not a PASS" "exit 0"; fi

# --- schema unreadable / vocabulary missing -> FAIL (safe side) ---------------
make_repo() { # make_repo NAME SCHEMA_TEXT
	mkdir -p "$WORK/$1/repo/public/api" "$WORK/$1/site"
	printf '{"a": {"b": 1}}\n' >"$WORK/$1/repo/public/api/foo.example.json"
	printf '%s\n' "$2" >"$WORK/$1/repo/public/api/foo.schema.v1.json"
	printf '<!doctype html>\n<html lang="en"><body>\n<b data-source-file="foo.json" data-source-pointer="/a/b"></b>\n</body></html>\n' \
		>"$WORK/$1/site/index.html"
}
make_repo control '{"type": "object", "properties": {"a": {"type": "object"}}}'
run_checker control "$WORK/control/site" "--repo=$WORK/control/repo"
t_assert_eq "control repo with a readable schema (exit)" "0" "$RC"
make_repo broken '{ this is not json'
run_checker broken "$WORK/broken/site" "--repo=$WORK/broken/repo"
t_assert_eq "unreadable schema (exit)" "1" "$RC"
mkdir -p "$WORK/novocab/site"
cp "$WORK/control/site/index.html" "$WORK/novocab/site/index.html"
run_checker novocab "$WORK/novocab/site" "--repo=$WORK/novocab/empty-repo"
t_assert_eq "no vocabulary at all (exit)" "1" "$RC"

# A feed whose example is `{}` knows no names: even an array index must fail.
make_repo emptyvocab '{"type": "object"}'
printf '{}\n' >"$WORK/emptyvocab/repo/public/api/foo.example.json"
sed -i.bak 's#/a/b#/0#' "$WORK/emptyvocab/site/index.html" && rm -f "$WORK/emptyvocab/site/index.html.bak"
run_checker emptyvocab "$WORK/emptyvocab/site" "--repo=$WORK/emptyvocab/repo"
t_assert_eq "feed with an empty vocabulary (exit)" "1" "$RC"

# RFC 6901 escapes are decoded before the vocabulary is consulted: ~0 is "~",
# ~1 is "/", and any other "~x" is invalid even when the raw text is a field name.
make_escape_repo() { # make_escape_repo NAME POINTER
	make_repo "$1" '{"type": "object"}'
	printf '{"a~2": 1, "a~b": 2, "a/b": 3}\n' >"$WORK/$1/repo/public/api/foo.example.json"
	sed -i.bak "s#/a/b#$2#" "$WORK/$1/site/index.html" && rm -f "$WORK/$1/site/index.html.bak"
	run_checker "$1" "$WORK/$1/site" "--repo=$WORK/$1/repo"
}
make_escape_repo esc-tilde '/a~0b'
t_assert_eq "~0 decodes to ~ (exit)" "0" "$RC"
make_escape_repo esc-slash '/a~1b'
t_assert_eq "~1 decodes to / (exit)" "0" "$RC"
make_escape_repo esc-invalid '/a~2'
t_assert_eq "~2 is invalid even if a field is named a~2 (exit)" "1" "$RC"

t_summary site-pointers
