#!/usr/bin/env bash
# tests/run-all-tests-exclude/test-exclude.sh — proves `--exclude=<path>` in
# tests/run-all-tests.sh. Never runs the real aggregate: it builds a tiny
# toy repo (3 glob suites + the registered extras as stubs) under
# .tmp-exclude/ in this dir and runs a COPY of the runner there.
#
# CHAIN: none. PRIME_DIRECTIVE: safe — hermetic, no network, no broadcast.
#
# Coverage:
#   A. an excluded suite does not run; EXCLUDED line + count are printed and
#      the roster still balances (exit 0)
#   B. a path that is not in the roster exits 2 and runs nothing
#      (also: an empty path, and a mix of one good + one bad path)
#   C. with no argument the output is byte-identical to the pre-change
#      runner (HEAD version of the file given by BASELINE_RUNNER, if set)
#      and the suite count is the full roster
#
# BASELINE_RUNNER: optional path to a copy of the previous run-all-tests.sh;
# when unset, case C only checks the count and the absence of EXCLUDED.

set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
REAL_RUNNER="$(cd "$HERE/.." && pwd)/run-all-tests.sh"
WORK="$HERE/.tmp-exclude"
TOY="$WORK/repo"
STUB_BIN="$WORK/bin"
PASS=0
FAIL=0

cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT
cleanup

ok()  { PASS=$((PASS + 1)); echo "  PASS: $1"; }
bad() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }

make_suite() {
	# $1 = path under the toy repo; the suite just reports a summary line
	mkdir -p "$(dirname "$TOY/$1")"
	printf '#!/usr/bin/env bash\necho "test-stub summary: 1 PASS / 0 FAIL"\nexit 0\n' > "$TOY/$1"
	chmod +x "$TOY/$1"
}

mkdir -p "$TOY/tests" "$STUB_BIN" "$WORK/tmp"
# stub ajv so the preflight's validator check passes on any host
printf '#!/bin/sh\nexit 0\n' > "$STUB_BIN/ajv"
chmod +x "$STUB_BIN/ajv"
# macOS `mktemp -t` ignores TMPDIR (writes to the user temp dir); route it into
# $WORK/tmp so the toy run stays inside this test's own dir (and inside a sandbox)
printf '#!/bin/sh\nexec /usr/bin/mktemp "${TMPDIR:?}/$(basename "${2:-tmp}")"\n' > "$STUB_BIN/mktemp"
chmod +x "$STUB_BIN/mktemp"

make_suite tests/alpha/test-alpha.sh
make_suite tests/beta/test-beta.sh
make_suite tests/gamma/test-gamma.sh
make_suite tests/cycle-gate/run-tests.sh
make_suite tests/anomalies/integration-linux.sh
make_suite scripts/operator-local/test-commit-anchor-source.sh
mkdir -p "$TOY/tests/ops"
printf 'print("Ran 1 test in 0.001s")\n' > "$TOY/tests/ops/test_b6_enable_cron.py"
cp "$REAL_RUNNER" "$TOY/tests/run-all-tests.sh"

run_toy() {
	# args passed to the runner; stdout+stderr merged; rc in TOY_RC
	TOY_OUT="$(TMPDIR="$WORK/tmp" PATH="$STUB_BIN:$PATH" bash "$TOY/tests/run-all-tests.sh" "$@" 2>&1 </dev/null)"
	TOY_RC=$?
}

echo "== A: an excluded suite is named, counted and not run =="
run_toy --exclude=tests/beta/test-beta.sh
[ "$TOY_RC" -eq 0 ] && ok "A1 exit 0" || bad "A1 exit $TOY_RC"
printf '%s\n' "$TOY_OUT" | grep -qxF "EXCLUDED tests/beta/test-beta.sh" && ok "A2 EXCLUDED line" || bad "A2 EXCLUDED line missing"
printf '%s\n' "$TOY_OUT" | grep -qE '^EXCLUDED: 1$' && ok "A3 EXCLUDED count line" || bad "A3 EXCLUDED count line missing"
printf '%s\n' "$TOY_OUT" | grep -qE '^=== tests/beta/test-beta.sh ' && bad "A4 excluded suite ran" || ok "A4 excluded suite did not run"
printf '%s\n' "$TOY_OUT" | grep -qE '^=== tests/alpha/test-alpha.sh .*PASS' && ok "A5 other suites ran" || bad "A5 other suites did not run"
printf '%s\n' "$TOY_OUT" | grep -qF "excluded=1" && ok "A6 roster line carries excluded=1" || bad "A6 roster line lacks excluded=1"
printf '%s\n' "$TOY_OUT" | grep -qxF "RESULT: ALL PASS" && ok "A7 roster balances" || bad "A7 no ALL PASS"

echo "== A': a registered extra can be excluded; --exclude can repeat =="
run_toy --exclude=tests/cycle-gate/run-tests.sh --exclude=tests/gamma/test-gamma.sh
[ "$TOY_RC" -eq 0 ] && ok "A8 exit 0" || bad "A8 exit $TOY_RC"
printf '%s\n' "$TOY_OUT" | grep -qE '^EXCLUDED: 2$' && ok "A9 count 2" || bad "A9 count 2 missing"
printf '%s\n' "$TOY_OUT" | grep -qxF "EXCLUDED tests/cycle-gate/run-tests.sh" && ok "A10 extra named" || bad "A10 extra not named"

echo "== B: a path that is not in the roster exits 2 and runs nothing =="
run_toy --exclude=tests/beta/test-typo.sh
[ "$TOY_RC" -eq 2 ] && ok "B1 exit 2" || bad "B1 exit $TOY_RC (want 2)"
printf '%s\n' "$TOY_OUT" | grep -qE '^=== tests/' && bad "B2 a suite ran" || ok "B2 nothing ran"
printf '%s\n' "$TOY_OUT" | grep -qF "tests/beta/test-typo.sh" && ok "B3 names the bad path" || bad "B3 bad path not named"
run_toy --exclude=tests/beta/test-beta.sh --exclude=tests/beta/test-typo.sh
[ "$TOY_RC" -eq 2 ] && ok "B4 one good + one bad exits 2" || bad "B4 exit $TOY_RC (want 2)"
run_toy --exclude=
[ "$TOY_RC" -eq 2 ] && ok "B5 empty path exits 2" || bad "B5 exit $TOY_RC (want 2)"
run_toy --exclude=tests/beta
[ "$TOY_RC" -eq 2 ] && ok "B6 a prefix is not an exact match (exit 2)" || bad "B6 exit $TOY_RC (want 2)"

echo "== C: no argument behaves as before =="
run_toy
EXPECT_TOTAL=6
[ "$(uname)" = "Linux" ] && EXPECT_TOTAL=7
printf '%s\n' "$TOY_OUT" | grep -qE "^OVERALL: total=${EXPECT_TOTAL}  pass=${EXPECT_TOTAL}  fail=0$" && ok "C1 full roster ran (total=$EXPECT_TOTAL)" || bad "C1 OVERALL line differs"
printf '%s\n' "$TOY_OUT" | grep -q 'EXCLUDED' && bad "C2 EXCLUDED appears without --exclude" || ok "C2 no EXCLUDED without --exclude"
if [ -n "${BASELINE_RUNNER:-}" ]; then
	NEW_OUT="$TOY_OUT"; NEW_RC=$TOY_RC
	cp "$BASELINE_RUNNER" "$TOY/tests/run-all-tests.sh"
	run_toy
	[ "$NEW_RC" -eq "$TOY_RC" ] && [ "$NEW_OUT" = "$TOY_OUT" ] && ok "C3 byte-identical to the baseline runner" || bad "C3 differs from the baseline runner"
fi

echo "test-exclude.sh summary: $PASS PASS / $FAIL FAIL"
[ "$FAIL" -eq 0 ]
