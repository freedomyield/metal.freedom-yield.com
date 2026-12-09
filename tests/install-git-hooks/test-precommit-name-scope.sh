#!/usr/bin/env bash
# test-precommit-name-scope.sh — suite for block (g) of .githooks/pre-commit
# (the account-name scope gate, called with --index; 2026-11-19 anchor-name-out design, section 7).
#
# Every case builds a throwaway git repo (tests/lib/tmpdir-guard.sh) that holds a copy of the
# real gate script, a scope definition made from the sha256 of a FAKE name, and some staged
# files; then runs the hook there and checks its exit code and output.
#   P2  a name staged outside its place blocks the commit; removing it lets the commit pass
#   P3  a gate that could not judge (exit 2: the definition has no `enabled` row) blocks too
#   the gate script absent -> the block is skipped (the design lets the gate be dropped by
#   deleting its files)
# Never real values: the fake name is below.
#
# CHAIN: none — local temporary git repos only; no host, no network, no broadcast.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe.
#
# Usage:
#   bash tests/install-git-hooks/test-precommit-name-scope.sh
# Test-only knob: FYD_PRECOMMIT_HOOK replaces the hook under test (used to run the suite
# against deliberately broken copies of the hook).

set -u
export LC_ALL=C

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
HOOK="${FYD_PRECOMMIT_HOOK:-${REPO_ROOT}/.githooks/pre-commit}"
GATE_SRC="${REPO_ROOT}/scripts/check-account-name-scope.sh"
BASH_BIN="$(command -v bash)"

. "$REPO_ROOT/tests/lib/assert.sh"
. "$REPO_ROOT/tests/lib/tmpdir-guard.sh"

FAKE_ACCOUNT="fakeanchor12"
H_ACC="$(perl -MDigest::SHA=sha256_hex -e 'print sha256_hex(lc $ARGV[0])' "$FAKE_ACCOUNT")"
TAB=$'\t'
ROW="${H_ACC}${TAB}anchor-account${TAB}allowed/x.txt${TAB}-${TAB}fixture place"
ERR_LINE="ERROR: アカウント名が例外の場所の外に在る・期限切れ・照らせない"

WORK=""
R=""
OUT=""
RC=0
cleanup() { [ -n "$WORK" ] && tg_remove_tmpdir "$WORK"; WORK=""; }
trap cleanup EXIT

# mkrepo: a seed commit with the name only in its allowed place (allowed/x.txt), plus one staged change.
mkrepo() {
	cleanup
	WORK="$(tg_make_tmpdir precommit-scope)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
	R="$WORK/r"
	mkdir -p "$R/scripts" "$R/config" "$R/allowed" "$R/other"
	( cd "$R" && git init -q . >/dev/null 2>&1 )
	cp "$GATE_SRC" "$R/scripts/check-account-name-scope.sh"
	chmod +x "$R/scripts/check-account-name-scope.sh"
	printf 'enabled\t1\n%s\n' "$ROW" > "$R/config/account-name-scope.tsv"
	printf '%s\n' "$FAKE_ACCOUNT" > "$R/allowed/x.txt"
	printf 'hello\n' > "$R/other/y.txt"
	stage_all
	# The gate refuses to judge a repository without a commit (HEAD is not a commit), so seed one.
	( cd "$R" && git -c user.email=t@t -c user.name=t -c commit.gpgsign=false commit -q -m seed >/dev/null 2>&1 )
	printf 'hello again\n' > "$R/other/y.txt"
	stage_all
}
stage_all() { ( cd "$R" && git add -- ':/' >/dev/null 2>&1 ); }

run_hook() {
	OUT="$(cd "$R" && "$BASH_BIN" "$HOOK" 2>&1)"
	RC=$?
}
no_leak() { ! printf '%s\n' "$OUT" | grep -qiF -- "$FAKE_ACCOUNT"; }

# ---- case 1: the name only in its allowed place -> pass ----------------------------
mkrepo
run_hook
if [ "$RC" -eq 0 ]; then t_pass "name only in its place: hook exit 0"; else t_fail "name only in its place: hook exit 0" "rc=$RC out=$(printf '%s' "$OUT" | tail -n 3 | tr '\n' '|')"; fi

# ---- case 2 (P2): the name staged outside its place -> blocked ---------------------
mkrepo
printf '%s\n' "$FAKE_ACCOUNT" > "$R/other/y.txt"
stage_all
run_hook
if [ "$RC" -ne 0 ]; then t_pass "name outside its place: hook exit non-zero"; else t_fail "name outside its place: hook exit non-zero" "rc=$RC"; fi
if printf '%s\n' "$OUT" | grep -qxF "VIOLATION other/y.txt:1 anchor-account"; then t_pass "name outside its place: the gate's VIOLATION line is shown"; else t_fail "name outside its place: the gate's VIOLATION line is shown" "out=$(printf '%s' "$OUT" | tail -n 4 | tr '\n' '|')"; fi
if printf '%s\n' "$OUT" | grep -qxF "$ERR_LINE"; then t_pass "name outside its place: the hook's error line is shown"; else t_fail "name outside its place: the hook's error line is shown"; fi
if no_leak; then t_pass "name outside its place: the fake name is not printed"; else t_fail "name outside its place: the fake name is not printed"; fi

# ---- case 3 (P2): the name removed again -> pass ----------------------------------
printf 'hello\n' > "$R/other/y.txt"
stage_all
run_hook
if [ "$RC" -eq 0 ]; then t_pass "name removed from the staged file: hook exit 0"; else t_fail "name removed from the staged file: hook exit 0" "rc=$RC out=$(printf '%s' "$OUT" | tail -n 3 | tr '\n' '|')"; fi

# ---- case 4 (P3): the gate cannot judge (no `enabled` row) -> blocked --------------
mkrepo
printf '%s\n' "$ROW" > "$R/config/account-name-scope.tsv"
stage_all
GATE_RC=0
( cd "$R" && "$BASH_BIN" scripts/check-account-name-scope.sh --index >/dev/null 2>&1 ) || GATE_RC=$?
if [ "$GATE_RC" -eq 2 ]; then t_pass "broken definition: the gate itself exits 2 (fixture is a real exit-2 case)"; else t_fail "broken definition: the gate itself exits 2 (fixture is a real exit-2 case)" "gate rc=$GATE_RC"; fi
run_hook
if [ "$RC" -ne 0 ]; then t_pass "gate exit 2: hook exit non-zero"; else t_fail "gate exit 2: hook exit non-zero" "rc=$RC"; fi
if printf '%s\n' "$OUT" | grep -qxF "$ERR_LINE"; then t_pass "gate exit 2: the hook's error line is shown"; else t_fail "gate exit 2: the hook's error line is shown"; fi

# ---- case 5: the gate script absent -> the block is skipped -----------------------
mkrepo
printf '%s\n' "$FAKE_ACCOUNT" > "$R/other/y.txt"
rm -f "$R/scripts/check-account-name-scope.sh"
stage_all
run_hook
if [ "$RC" -eq 0 ]; then t_pass "gate script absent: block skipped, hook exit 0"; else t_fail "gate script absent: block skipped, hook exit 0" "rc=$RC out=$(printf '%s' "$OUT" | tail -n 3 | tr '\n' '|')"; fi

t_summary precommit-name-scope || true
if [ "$FAIL" -eq 0 ]; then
	echo "RESULT: PASS"
	exit 0
fi
echo "RESULT: FAIL"
exit 1
