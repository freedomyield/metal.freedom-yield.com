#!/usr/bin/env bash
# mutants-publish-guard-segment.sh -- break the segment judgement of
# scripts/publish-guard.sh five ways and check that the named tests of
# tests/publish-guard/test-publish-guard.sh fail for each.
#
# Run it wrapped by safe-run (constitution chapter 6 item 23), cwd = the worktree:
#   safe-run --write <worktree> -- bash tests/publish-guard/mutants-publish-guard-segment.sh
#
# Each mutation is one perl substitution that must hit exactly once (a miss is a
# FAIL of that mutation). The guard is restored from a copy after each mutation
# (and by trap), and the restore is checked with cmp.
#
# Exit: 0 every mutation made its named tests fail / 1 otherwise

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
GUARD="${REPO_ROOT}/scripts/publish-guard.sh"
SUITE="${REPO_ROOT}/tests/publish-guard/test-publish-guard.sh"
cd "$REPO_ROOT" || { echo "FATAL: cannot cd to $REPO_ROOT" >&2; exit 1; }

# shellcheck source=tests/lib/tmpdir-guard.sh
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"
WORK="$(tg_make_tmpdir mutants-pgseg)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
ORIG="${WORK}/publish-guard.orig"
cp "$GUARD" "$ORIG" || { echo "FATAL: cannot copy the guard" >&2; exit 1; }
restore() { cp "$ORIG" "$GUARD"; }
trap 'restore; tg_remove_tmpdir "$WORK"' EXIT

FAILED_MUTATIONS=0

# The mutations are judged on the SEG section only: a trimmed copy of the suite
# (its header + the SEG section), so the rest of the suite, which makes temp
# repos, is not run inside the sandbox. REPO_ROOT is pinned to this checkout.
SEG_SUITE="${WORK}/seg-suite.sh"
{
	sed -n '1,/^echo "== IP =="/p' "$SUITE" | sed '$d' | sed "s|^REPO_ROOT=.*|REPO_ROOT=\"${REPO_ROOT}\"|"
	sed -n '/^echo "== SEG:/,/^echo "== shared state/p' "$SUITE" | sed '$d'
	echo 'echo "seg-suite summary: PASS=$PASS FAIL=$FAIL"'
} > "$SEG_SUITE"
base="$(bash "$SEG_SUITE" 2>&1 | tail -1)"
case "$base" in
	*"FAIL=0") echo "base  unmutated SEG section: ${base}" ;;
	*) echo "FAIL  the unmutated SEG section does not pass: ${base}"; exit 1 ;;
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
	out="$(bash "$SEG_SUITE" 2>&1)"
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

# 1. condition 5 is not part of $segment_scope_ok.
run_mutation "M1 drop condition 5" "SEG-D1 SEG-D2" \
	's/\$listed_heads == \@\$segs/1/'
# 2. printf joins the reader list.
run_mutation "M2 printf in the reader list" "SEG-D2" \
	's/(my \@SEGMENT_READER_WORDS = qw\(grep egrep fgrep head tail cat wc nl echo)/$1 printf/'
# 3. git joins the reader list and the reader skip no longer looks for the word git
#    (git segments are then skipped when they carry no commit or push).
run_mutation "M3 git segments skipped" "SEG-B1 SEG-D3" \
	's/(my \@SEGMENT_READER_WORDS = qw\()grep/$1git grep/' \
	's/\/git\|commit\|push\//\/commit|push\//'
# 4. the head word is compared after lower-casing (listing and skipping).
run_mutation "M4 lower-case head compare" "SEG-C5f" \
	's/\$segment_reader_word\{\$1\}\) \{/\$segment_reader_word{lc \$1}) {/' \
	's/\(\$segment_git_word\{\$1\} \|\| \$segment_reader_word\{\$1\}\)/(\$segment_git_word{lc \$1} || \$segment_reader_word{lc \$1})/'
# 5. an empty segment counts as listed.
run_mutation "M5 empty segment listed" "SEG-E1 SEG-E2 SEG-E3 SEG-E4" \
	's/return 0 unless \$seg =~ \$HEAD_WORD;/return 1 unless \$seg =~ \$HEAD_WORD;/'

if [ "$FAILED_MUTATIONS" -gt 0 ]; then echo "RESULT: FAIL (${FAILED_MUTATIONS} mutation(s) not caught)"; exit 1; fi
echo "RESULT: PASS (5 of 5 mutations caught)"
exit 0
