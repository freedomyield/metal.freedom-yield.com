#!/usr/bin/env bash
# mutants-publish-guard-hunkplus.sh -- break the "+++ after @@ is an added line" rule of
# pg_split_diff_lines in scripts/publish-guard.sh three ways and check that the named
# BIN-l tests of tests/publish-guard/test-publish-guard.sh fail for each.
#
# Run it wrapped by safe-run (constitution chapter 6 item 23), cwd = the worktree:
#   safe-run --write <worktree> -- bash tests/publish-guard/mutants-publish-guard-hunkplus.sh
#
# Each mutation is one perl substitution that must hit exactly once (a miss is a FAIL of
# that mutation). The guard is restored from a copy after each mutation (and by trap),
# and the restore is checked with cmp.
#
# Exit: 0 every mutation made its named tests fail / 1 otherwise

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
GUARD="${REPO_ROOT}/scripts/publish-guard.sh"
SUITE="${REPO_ROOT}/tests/publish-guard/test-publish-guard.sh"
cd "$REPO_ROOT" || { echo "FATAL: cannot cd to $REPO_ROOT" >&2; exit 1; }

# shellcheck source=tests/lib/tmpdir-guard.sh
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"
WORK="$(tg_make_tmpdir mutants-pghp)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
ORIG="${WORK}/publish-guard.orig"
cp "$GUARD" "$ORIG" || { echo "FATAL: cannot copy the guard" >&2; exit 1; }
restore() { cp "$ORIG" "$GUARD"; }
trap 'restore; tg_remove_tmpdir "$WORK"' EXIT

FAILED_MUTATIONS=0

# Judged on the BIN section only (a trimmed copy of the suite: its header + the NUL
# section, which defines the feed helpers, + the BIN section), so the rest of the suite,
# which makes temp repos, is not run inside the sandbox. REPO_ROOT is pinned here.
BIN_SUITE="${WORK}/bin-suite.sh"
{
	sed -n '1,/^echo "== IP =="/p' "$SUITE" | sed '$d' | sed "s|^REPO_ROOT=.*|REPO_ROOT=\"${REPO_ROOT}\"|"
	sed -n '/^echo "== NUL:/,/^echo "== GATE:/p' "$SUITE" | sed '$d'
	echo 'echo "bin-suite summary: PASS=$PASS FAIL=$FAIL"'
} > "$BIN_SUITE"
base="$(bash "$BIN_SUITE" 2>&1 | tail -1)"
case "$base" in
	*"FAIL=0") echo "base  unmutated BIN section: ${base}" ;;
	*) echo "FAIL  the unmutated BIN section does not pass: ${base}"; exit 1 ;;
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
	out="$(bash "$BIN_SUITE" 2>&1)"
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

# 1. the condition before the fix: a +++ line is never an added line.
run_mutation "M1 +++ lines dropped again (the old condition)" "BIN-l1 BIN-l2 BIN-l3 BIN-l4 BIN-l6" \
	's/next unless \$line =~ \/\^\\\+\/;/next unless \$line =~ \/^\\+\/ \&\& \$line !~ \/^\\+\\+\\+\/;/'
# 2. the header branch ignores $in_hunk: every +++ line is a header, none is collected.
run_mutation "M2 +++ read as a header after @@ too" "BIN-l1 BIN-l2 BIN-l3 BIN-l4 BIN-l6" \
	's/if \(!\$in_hunk && \$line =~ \/\^\\\+\\\+\\\+\/\) \{/if (\$line =~ \/^\\+\\+\\+\/) {/'
# 3. the header branch is gone: +++ lines before the first @@ are collected too.
run_mutation "M3 +++ before @@ collected as added lines (headers not read)" "BIN-l10 BIN-l11" \
	's/if \(!\$in_hunk && \$line =~ \/\^\\\+\\\+\\\+\/\) \{/if (0 \&\& \$line =~ \/^\\+\\+\\+\/) {/'
# 4. a section head does not put $in_hunk back to 0: the next section's +++ header lines
#    are collected instead of read.
run_mutation "M4 in_hunk not reset at a section head" "BIN-l11" \
	's/\(\$path, \$in_hunk, \$headers_agree, \@lines\) = \(undef, 0, 1\);/(\$path, \$headers_agree, \@lines) = (undef, 1); \$in_hunk \/\/= 0;/'

if [ "$FAILED_MUTATIONS" -gt 0 ]; then echo "RESULT: FAIL (${FAILED_MUTATIONS} mutation(s) not caught)"; exit 1; fi
echo "RESULT: PASS (4 of 4 mutations caught)"
exit 0
