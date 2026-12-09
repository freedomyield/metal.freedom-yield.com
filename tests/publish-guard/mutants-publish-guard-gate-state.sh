#!/usr/bin/env bash
# mutants-publish-guard-gate-state.sh -- break the gate-state judgement of
# scripts/publish-guard.sh (design 5.3: a Bash command that touches git's hook or the
# gate's state is refused) and the regression net's baseline pin, and check that the
# named tests fail for each.
#
# Run it wrapped by safe-run (constitution chapter 6 item 23), cwd = the worktree:
#   safe-run --write <worktree> -- bash tests/publish-guard/mutants-publish-guard-gate-state.sh
#
# Each mutation is one perl substitution that must hit exactly once (a miss is a
# FAIL of that mutation). The file it changed is restored from a copy after each
# mutation (and by trap), and the restore is checked with cmp.
#
#   guard mutations   judged on the GATE section of tests/publish-guard/test-publish-guard.sh
#   baseline mutation judged on tests/publish-guard/test-publish-guard-regression.sh
#
# Known equal mutation (not run): dropping copy 3 of pg_gate_state_hit (the shell words
# joined by a space). Every input copy 3 catches, copy 2 (\ ' " removed) catches too,
# so no test can tell the two apart; copy 3 stays because design 5.3 lists it.
#
# Exit: 0 every mutation made its named tests fail / 1 otherwise

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
GUARD="${REPO_ROOT}/scripts/publish-guard.sh"
SUITE="${REPO_ROOT}/tests/publish-guard/test-publish-guard.sh"
NET="${REPO_ROOT}/tests/publish-guard/test-publish-guard-regression.sh"
BASELINE="${REPO_ROOT}/tests/publish-guard/fixtures/publish-guard-baseline-989b438.sh"
cd "$REPO_ROOT" || { echo "FATAL: cannot cd to $REPO_ROOT" >&2; exit 1; }

# shellcheck source=tests/lib/tmpdir-guard.sh
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"
WORK="$(tg_make_tmpdir mutants-pggate)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
GUARD_ORIG="${WORK}/publish-guard.orig"
BASELINE_ORIG="${WORK}/baseline.orig"
cp "$GUARD" "$GUARD_ORIG" || { echo "FATAL: cannot copy the guard" >&2; exit 1; }
cp "$BASELINE" "$BASELINE_ORIG" || { echo "FATAL: cannot copy the baseline" >&2; exit 1; }
restore() { cp "$GUARD_ORIG" "$GUARD"; cp "$BASELINE_ORIG" "$BASELINE"; }
trap 'restore; tg_remove_tmpdir "$WORK"' EXIT

FAILED_MUTATIONS=0
MUTATIONS=0

# The guard mutations are judged on the GATE section only: a trimmed copy of the suite
# (its header + the GATE section), so the rest of the suite, which makes temp repos, is
# not run inside the sandbox. REPO_ROOT is pinned to this checkout.
GATE_SUITE="${WORK}/gate-suite.sh"
{
	sed -n '1,/^echo "== IP =="/p' "$SUITE" | sed '$d' | sed "s|^REPO_ROOT=.*|REPO_ROOT=\"${REPO_ROOT}\"|"
	sed -n '/^echo "== GATE:/,/^echo "== SEG:/p' "$SUITE" | sed '$d'
	echo 'echo "gate-suite summary: PASS=$PASS FAIL=$FAIL"'
} > "$GATE_SUITE"
base="$(bash "$GATE_SUITE" 2>&1 | tail -1)"
case "$base" in
	*"FAIL=0") echo "base  unmutated GATE section: ${base}" ;;
	*) echo "FAIL  the unmutated GATE section does not pass: ${base}"; exit 1 ;;
esac
base_net="$(bash "$NET" 2>&1 | tail -1)"
case "$base_net" in
	"RESULT: PASS") echo "base  unmutated regression net: ${base_net}" ;;
	*) echo "FAIL  the unmutated regression net does not pass: ${base_net}"; exit 1 ;;
esac

# subst <target file> <perl substitution>: apply to the file, must hit exactly once.
subst() {
	perl -0777 -pi -e "\$c += (${2}); END { exit(\$c == 1 ? 0 : 3) }" "$1"
}

# run_mutation <label> <target file> <judge: suite|net> <names that must fail, space separated> <substitution>
run_mutation() {
	local label="$1" target="$2" judge="$3" want="$4" sub="$5" out name missing=""
	MUTATIONS=$((MUTATIONS+1))
	restore
	if ! subst "$target" "$sub"; then
		echo "FAIL  ${label}: the substitution did not hit exactly once: ${sub}"
		FAILED_MUTATIONS=$((FAILED_MUTATIONS+1)); restore; return
	fi
	if [ "$judge" = suite ]; then out="$(bash "$GATE_SUITE" 2>&1)"; else out="$(bash "$NET" 2>&1)"; fi
	for name in $want; do
		printf '%s\n' "$out" | grep -q "^FAIL  ${name}" || missing="${missing} ${name}"
	done
	restore
	if ! cmp -s "$GUARD_ORIG" "$GUARD" || ! cmp -s "$BASELINE_ORIG" "$BASELINE"; then
		echo "FAIL  ${label}: a mutated file was not restored"
		FAILED_MUTATIONS=$((FAILED_MUTATIONS+1)); return
	fi
	if [ -n "$missing" ]; then
		echo "FAIL  ${label}: these tests did NOT fail:${missing}"
		FAILED_MUTATIONS=$((FAILED_MUTATIONS+1))
	else
		echo "OK    ${label}: failed as named (${want})"
	fi
}

# 1. the word git_config leaves GATE_STATE_WORDS (the env form is no longer refused).
run_mutation "M1 drop git_config from the word list" "$GUARD" suite "GATE-A8 GATE-D5 GATE-E2" \
	's/(GATE_STATE_WORDS="hookspath )git_config /$1/'
# 1b-1f. every other word on its own.
run_mutation "M1b drop hookspath" "$GUARD" suite "GATE-A1 GATE-A2 GATE-A3 GATE-A6 GATE-A7 GATE-D1 GATE-E1 GATE-F1 GATE-G1" \
	's/(GATE_STATE_WORDS=")hookspath /$1/'
run_mutation "M1c drop --config-env" "$GUARD" suite "GATE-B3" \
	's/ --config-env include/ include/'
run_mutation "M1d drop include.path" "$GUARD" suite "GATE-B1" \
	's/ include\.path includeif/ includeif/'
run_mutation "M1e drop includeif" "$GUARD" suite "GATE-B2 GATE-G2" \
	's/ includeif metal/ metal/'
run_mutation "M1f drop metal.prepush" "$GUARD" suite "GATE-C1 GATE-C2 GATE-F2" \
	's/ metal\.prepush"/"/'
# 2. copy 2 (\ ' " removed) is not made. Copy 3 (shell words) still reads every closed
#    quote, so only a quote that never closes (the word list is empty) tells them apart.
run_mutation "M2 drop copy 2 (quotes and backslash removed)" "$GUARD" suite "GATE-D4" \
	's/\(lc \$raw, lc \$unquoted\)/(lc \$raw)/'
# 3. the bash backstop never says yes: only perl reads the command, so a perl that is
#    broken lets the command through.
run_mutation "M3 bash backstop never hits" "$GUARD" suite "GATE-P1 GATE-P2 GATE-P3" \
	's/(\*"\$word"\*\) )return 0/${1}return 1/'
# 4. the refusal needs a git commit|push in the command too (an AND, not an OR).
run_mutation "M4 AND with git commit|push" "$GUARD" suite "GATE-A7 GATE-B1 GATE-B2 GATE-C1 GATE-D5 GATE-E2 GATE-F2 GATE-G1 GATE-M1" \
	's/if \[ -n "\$CMD" \] && pg_touches_gate_state "\$CMD"; then/if [ -n "\$CMD" ] \&\& pg_touches_gate_state "\$CMD" \&\& printf \x27%s\x27 "\$CMD" | grep -qE \x27git[[:space:]]+(commit|push)\x27; then/'
# 4b. the allow side: a word that is too broad (config) refuses an ordinary git config read.
run_mutation "M4b over-broad word (config)" "$GUARD" suite "GATE-H4" \
	's/ includeif metal/ includeif config metal/'
# 4b2. the allow side: every non-empty Bash command is refused.
run_mutation "M4b2 refuse every non-empty Bash command" "$GUARD" suite "GATE-H1 GATE-H2 GATE-H3 GATE-H4 GATE-H5" \
	's/if \[ -n "\$CMD" \] && pg_touches_gate_state "\$CMD"; then/if [ -n "\$CMD" ]; then/'
# 4c-4d. P4: the words are judged in a Bash command only; a Write or Edit that documents
#        the word must pass. These two let the Write / Edit content in.
run_mutation "M4c Write content is judged for the words too" "$GUARD" suite "GATE-H6" \
	's/CTX="Write \$FP" ;;/CTX="Write \$FP"; if pg_touches_gate_state "\$SCAN_TEXT"; then exit "\$BLOCK_EXIT"; fi ;;/'
run_mutation "M4d Edit content is judged for the words too" "$GUARD" suite "GATE-H7" \
	's/CTX="Edit \$FP" ;;/CTX="Edit \$FP"; if pg_touches_gate_state "\$SCAN_TEXT"; then exit "\$BLOCK_EXIT"; fi ;;/'
# 4e. the regression net reads the GATE inputs: with git_config gone from the list the net
#     itself (not only the suite) must say the new guard allows a gate-state input.
run_mutation "M4e net: drop git_config, judged by the regression net" "$GUARD" net "I1" \
	's/(GATE_STATE_WORDS="hookspath )git_config /$1/'
# 5. the baseline copy changes by one byte: the regression net must stop at I6.
run_mutation "M5 baseline copy changed by one byte" "$BASELINE" net "I6" \
	's/^set -u$/set +u/m'

if [ "$FAILED_MUTATIONS" -gt 0 ]; then echo "RESULT: FAIL (${FAILED_MUTATIONS} of ${MUTATIONS} mutation(s) not caught)"; exit 1; fi
echo "RESULT: PASS (${MUTATIONS} of ${MUTATIONS} mutations caught)"
exit 0
