#!/usr/bin/env bash
# mutants-publish-guard-scope.sh -- break the heredoc-data / bash -n / P1 scope of
# scripts/publish-guard.sh (2026-12-09) six ways and check that the named tests of
# tests/publish-guard/test-publish-guard.sh fail for each.
#
# Run it wrapped by safe-run (constitution chapter 6 item 23), cwd = the worktree:
#   safe-run --write <worktree> -- bash tests/publish-guard/mutants-publish-guard-scope.sh
#
# Each mutation is one or more perl substitutions that must each hit exactly once (a
# miss is a FAIL of that mutation). The guard is restored from a copy after each
# mutation (and by trap), and the restore is checked with cmp.
#
# Exit: 0 every mutation made its named tests fail / 1 otherwise

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
GUARD="${REPO_ROOT}/scripts/publish-guard.sh"
SUITE="${REPO_ROOT}/tests/publish-guard/test-publish-guard.sh"
cd "$REPO_ROOT" || { echo "FATAL: cannot cd to $REPO_ROOT" >&2; exit 1; }

# shellcheck source=tests/lib/tmpdir-guard.sh
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"
WORK="$(tg_make_tmpdir mutants-pgscope)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
ORIG="${WORK}/publish-guard.orig"
cp "$GUARD" "$ORIG" || { echo "FATAL: cannot copy the guard" >&2; exit 1; }
restore() { cp "$ORIG" "$GUARD"; }
trap 'restore; tg_remove_tmpdir "$WORK"' EXIT

FAILED_MUTATIONS=0

# The mutations are judged on the heredoc + SCOPE sections only: a trimmed copy of the
# suite (its header + the sections from the heredoc one up to "shared state"), so the
# rest of the suite, which makes temp repos, is not run inside the sandbox.
SCOPE_SUITE="${WORK}/scope-suite.sh"
{
	sed -n '1,/^echo "== IP =="/p' "$SUITE" | sed '$d' | sed "s|^REPO_ROOT=.*|REPO_ROOT=\"${REPO_ROOT}\"|"
	sed -n '/^echo "== Bash hook-bypass: heredoc/,/^echo "== shared state/p' "$SUITE" | sed '$d'
	echo 'echo "scope-suite summary: PASS=$PASS FAIL=$FAIL"'
} > "$SCOPE_SUITE"
base="$(bash "$SCOPE_SUITE" 2>&1 | tail -1)"
case "$base" in
	*"FAIL=0") echo "base  unmutated heredoc + SCOPE sections: ${base}" ;;
	*) echo "FAIL  the unmutated heredoc + SCOPE sections do not pass: ${base}"; exit 1 ;;
esac

# subst <perl substitution>: apply to the guard, must hit exactly once.
subst() {
	perl -0777 -pi -e "\$c += (${1}); END { exit(\$c == 1 ? 0 : 3) }" "$GUARD"
}

# run_mutation <label> <names that must fail, space separated> <substitution>...
run_mutation() {
	local label="$1" want="$2" out name missing="" s
	shift 2
	restore
	for s in "$@"; do
		if ! subst "$s"; then
			echo "FAIL  ${label}: the substitution did not hit exactly once: ${s}"
			FAILED_MUTATIONS=$((FAILED_MUTATIONS+1)); restore; return
		fi
	done
	out="$(bash "$SCOPE_SUITE" 2>&1)"
	for name in $want; do
		printf '%s\n' "$out" | grep -q "^FAIL  ${name} " || missing="${missing} ${name}"
	done
	restore
	if ! cmp -s "$ORIG" "$GUARD"; then
		echo "FAIL  ${label}: the guard was not restored"
		FAILED_MUTATIONS=$((FAILED_MUTATIONS+1)); return
	fi
	if [ -n "$missing" ]; then
		echo "FAIL  ${label}: these tests did NOT fail:${missing}"
		FAILED_MUTATIONS=$((FAILED_MUTATIONS+1))
	else
		echo "OK    ${label}: failed as named (${want})"
	fi
}

# run_control <label> <name that must still pass> <substitution>: the substitution alone
# must NOT fail the named test (it proves a later mutation's failure comes from its
# other part).
run_control() {
	local label="$1" name="$2" out
	restore
	if ! subst "$3"; then
		echo "FAIL  ${label}: the substitution did not hit exactly once: ${3}"
		FAILED_MUTATIONS=$((FAILED_MUTATIONS+1)); restore; return
	fi
	out="$(bash "$SCOPE_SUITE" 2>&1)"
	restore
	if ! cmp -s "$ORIG" "$GUARD"; then
		echo "FAIL  ${label}: the guard was not restored"
		FAILED_MUTATIONS=$((FAILED_MUTATIONS+1)); return
	fi
	if printf '%s\n' "$out" | grep -q "^PASS  ${name} "; then
		echo "OK    ${label}: ${name} still passes"
	else
		echo "FAIL  ${label}: ${name} did not pass"
		FAILED_MUTATIONS=$((FAILED_MUTATIONS+1))
	fi
}

# 1. the scope is the whole raw line again (the segment path is never taken).
run_mutation "M1 whole line always" "SCOPE-P1 SCOPE-P3 SCOPE-P4 SCOPE-P5" \
	's/if \(\$segment_scope_ok\) \{/if (0) {/'
# 2. an unquoted delimiter (expanded body) is taken out too.
run_mutation "M2 unquoted delimiter taken out" "SCOPE-R13 HD-A3" \
	's/\(\?:\\x27\(\[A-Za-z0-9_\]\+\)\\x27\|/(?:\\x27?([A-Za-z0-9_]+)\\x27?|/' \
	's/<<-\?\(\?:\\x27\[A-Za-z0-9_\]\+\\x27\|/<<-?(?:\\x27?[A-Za-z0-9_]+\\x27?|/'
# 3. bash joins @HEREDOC_DATA_HEADS. The raw whole-line fallback of the perl decision
#    also refuses this shape, so that decision is set to ALLOW here: only the long-flag
#    backstop over the judgement text is left, and it sees the body only while the list
#    keeps bash out (with ALLOW alone, HD-B11 still passes through that backstop).
run_control "M3 control (decision ALLOW alone)" "HD-B11" \
	's/print\(\(\$has_gitcmd && \$flag\) \? "BLOCK" : "ALLOW"\);/print("ALLOW");/'
run_mutation "M3 bash in the data heads" "HD-B11" \
	's/qw\(cat tee git\)/qw(cat tee git bash)/' \
	's/print\(\(\$has_gitcmd && \$flag\) \? "BLOCK" : "ALLOW"\);/print("ALLOW");/'
# 4. a heredoc with no delimiter line is taken out to the end.
run_mutation "M4 no delimiter line taken out" "SCOPE-R14 HD-B6" \
	's/return 0 if \$nl eq "";/return 1 if \$nl eq "";/'
# 5. the bash -n form accepts more flags after -n and words that start with -.
run_mutation "M5 bash -n form loosened" "SCOPE-R15 SCOPE-R16 SCOPE-R20" \
	's/bash\[ \\t\]\+-n\(\?:\[ \\t\]\+\(\?!-\)/bash[ \\t]+-n[A-Za-z]*(?:[ \\t]+/'
# 6. P1 is not looked at in the judged segments.
run_mutation "M6 P1 off in segments" "SCOPE-R19" \
	's/if \(\$has_long_flag->\(\$seg\) \|\| \$scan_short->\(\$seg\)\)/if (\$scan_short->(\$seg))/'

if [ "$FAILED_MUTATIONS" -gt 0 ]; then echo "RESULT: FAIL (${FAILED_MUTATIONS} mutation(s) not caught)"; exit 1; fi
echo "RESULT: PASS (6 of 6 mutations caught)"
exit 0
