#!/usr/bin/env bash
# test-test-file-mode.sh — gate: every tracked tests/**/test-*.sh has git mode 100755.
# run-all-tests.sh finds suites with `find -perm -u+x`; a 100644 suite is skipped silently.
#
# CHAIN: none. No network, no proton, no key. Reads the git index only; writes nothing.
#        PRIME_DIRECTIVE: TESTNET-FIRST — safe (no broadcast).
#
# Usage: bash tests/test-file-mode/test-test-file-mode.sh   (rc 0 = gate holds)

set -u

# --- definitions -------------------------------------------------------------
REQUIRED_MODE="100755"
SUITE_NAME_GLOB="test-*.sh"
TESTS_DIR_NAME="tests"

fail() { echo "FAIL: $1"; exit 1; }

repoRoot="$(git rev-parse --show-toplevel 2>/dev/null)" || fail "not a git tree (git rev-parse failed); cannot count suites"
cd "$repoRoot" || fail "cannot cd to the git root"
indexLines="$(git ls-files -s -- "$TESTS_DIR_NAME/*")" || fail "git ls-files failed; cannot count suites"

suiteCount=0
badCount=0
while IFS= read -r line; do
	[ -n "$line" ] || continue
	mode="${line%% *}"
	path="${line#*$'\t'}"
	# shellcheck disable=SC2254
	case "${path##*/}" in
		$SUITE_NAME_GLOB) ;;
		*) continue ;;
	esac
	suiteCount=$((suiteCount + 1))
	if [ "$mode" != "$REQUIRED_MODE" ]; then
		echo "FAIL: $path has mode $mode (need $REQUIRED_MODE; run-all-tests.sh would skip it)"
		badCount=$((badCount + 1))
	fi
done <<< "$indexLines"

[ "$suiteCount" -gt 0 ] || fail "no $SUITE_NAME_GLOB suite found under $TESTS_DIR_NAME/ (a gate that sees nothing is not green)"
[ "$badCount" -eq 0 ] || fail "$badCount of $suiteCount suites lack mode $REQUIRED_MODE"
echo "PASS: all $suiteCount $SUITE_NAME_GLOB suites have mode $REQUIRED_MODE"
exit 0
