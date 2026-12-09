#!/usr/bin/env bash
# mutants-publish-guard-nul.sh -- break the NUL / binary handling of
# scripts/publish-guard.sh several ways and check that the named tests of the NUL
# section of tests/publish-guard/test-publish-guard.sh fail for each.
#
# Run it wrapped by safe-run (constitution chapter 6 item 23), cwd = the worktree:
#   safe-run --write <worktree> -- bash tests/publish-guard/mutants-publish-guard-nul.sh
#
# Each mutation is perl substitutions that must hit exactly the stated number of
# times (a miss is a FAIL of that mutation). The guard is restored from a copy
# after each mutation (and by trap), and the restore is checked with cmp.
#
# NOT here, on purpose: removing only the -a of the --diff greps. After the split the
# input has no NUL, and the C locale makes every other byte a character, so -a
# changes no result (it is a second guard); no test can tell, and a test that
# claimed to would be empty. Removing -a TOGETHER WITH the C locale is M8.
#
# Exit: 0 every mutation made its named tests fail / 1 otherwise

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
GUARD="${REPO_ROOT}/scripts/publish-guard.sh"
SUITE="${REPO_ROOT}/tests/publish-guard/test-publish-guard.sh"
cd "$REPO_ROOT" || { echo "FATAL: cannot cd to $REPO_ROOT" >&2; exit 1; }

# shellcheck source=tests/lib/tmpdir-guard.sh
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"
WORK="$(tg_make_tmpdir mutants-pgnul)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
ORIG="${WORK}/publish-guard.orig"
cp "$GUARD" "$ORIG" || { echo "FATAL: cannot copy the guard" >&2; exit 1; }
restore() { cp "$ORIG" "$GUARD"; }
trap 'restore; tg_remove_tmpdir "$WORK"' EXIT

FAILED_MUTATIONS=0
MUTATIONS=0

# The mutations are judged on the NUL section only: a trimmed copy of the suite
# (its header + the NUL section), so the rest of the suite, which makes temp
# repos, is not run inside the sandbox. REPO_ROOT is pinned to this checkout.
NUL_SUITE="${WORK}/nul-suite.sh"
{
	sed -n '1,/^echo "== IP =="/p' "$SUITE" | sed '$d' | sed "s|^REPO_ROOT=.*|REPO_ROOT=\"${REPO_ROOT}\"|"
	sed -n '/^echo "== NUL:/,/^echo "== SEG:/p' "$SUITE" | sed '$d'
	echo 'echo "nul-suite summary: PASS=$PASS FAIL=$FAIL"'
} > "$NUL_SUITE"
base="$(bash "$NUL_SUITE" 2>&1 | tail -1)"
case "$base" in
	*"FAIL=0") echo "base  unmutated NUL section: ${base}" ;;
	*) echo "FAIL  the unmutated NUL section does not pass: ${base}"; exit 1 ;;
esac

# subst <expected hits> <perl substitution with the g flag>: apply to the guard.
subst() {
	perl -0777 -pi -e "\$c += (${2}); END { exit(\$c == ${1} ? 0 : 3) }" "$GUARD"
}

# run_mutation <label> <names that must fail, space separated> <hits:substitution>...
run_mutation() {
	local label="$1" want="$2" out name missing="" s
	shift 2
	MUTATIONS=$((MUTATIONS+1))
	restore
	for s in "$@"; do
		if ! subst "${s%%:*}" "${s#*:}"; then
			echo "FAIL  ${label}: the substitution did not hit ${s%%:*} time(s): ${s#*:}"
			FAILED_MUTATIONS=$((FAILED_MUTATIONS+1)); restore; return
		fi
	done
	out="$(bash "$NUL_SUITE" 2>&1)"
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

# M5. a NUL becomes nothing, not a space (the text is glued): the "forbidden word,
#     NUL, letters" cases fail in --diff (through NUL_REPLACEMENT, which the split
#     reads), --text (its tr) and the hook.
run_mutation "M5 NUL becomes nothing" "NUL-D3 NUL-T1 NUL-T3 NUL-W2 NUL-W4 NUL-W5" \
	'1:s/NUL_REPLACEMENT=" "/NUL_REPLACEMENT=""/g' \
	'1:s/tr \x27\\000\x27 "\$NUL_REPLACEMENT"/tr -d \x27\\000\x27/g'
# M6. the Bash NUL refusal is gone.
run_mutation "M6 no refusal of a NUL in a command" "NUL-B1 NUL-B2 NUL-B5 NUL-B6" \
	'1:s/\[ "\$CMD_HAS_NUL" != "false" \]/false/g'
# M6b. only the exact answer true refuses (no answer is let through).
run_mutation "M6b no answer is let through" "NUL-B5 NUL-B6" \
	'1:s/\[ "\$CMD_HAS_NUL" != "false" \]/[ "\$CMD_HAS_NUL" = "true" ]/g'
# M7. --diff does not replace the NUL (the split reads it as nothing, glued).
run_mutation "M7 --diff without the NUL replacement" "NUL-D3" \
	'1:s|=~ s/\\0/\$rep/g;|=~ s/\\0//g;|g'
# M7b. --text does not replace the NUL first.
run_mutation "M7b --text without the tr" "NUL-T1 NUL-T3" \
	'1:s/SCAN_TEXT="\$\(LC_ALL=C tr \x27\\000\x27 "\$NUL_REPLACEMENT"\)"/SCAN_TEXT="\$(cat)"/g'
# M7c. the hook does not replace the NUL (jq's text is dropped by bash, glued).
run_mutation "M7c hook without the jq gsub" "NUL-W2 NUL-W4 NUL-W5" \
	'1:s/tostring \| gsub\("\\u0000"; \$r\)/tostring/g'
# M7d. --diff stops reading at the first line with a NUL (the lines after it are lost,
#      as they were when grep called the NUL input binary).
run_mutation "M7d --diff stops at the first NUL line" "NUL-D1 NUL-D4 NUL-D6" \
	'1:s|\(my \$text = \$line\) =~ s/\\0/\$rep/g;|last if index(\$line, "\\0") >= 0; (my \$text = \$line) =~ s/\\0/\$rep/g;|g'
# M8. --diff reads the split lines with the locale of the caller and without -a
#     (bytes that are not UTF-8 make a binary file).
run_mutation "M8 --diff reads as the caller's locale, no -a" "NUL-U1" \
	'2:s/LC_ALL=C grep -a \x27\^([TB])\x27 \| LC_ALL=C sed/grep \x27^\$1\x27 | sed/g'
# M9. the local denylist is read with the locale of the caller and without -a.
run_mutation "M9 denylist read as the caller's locale, no -a" "NUL-U3" \
	'1:s/\| LC_ALL=C grep -a \$gflags/| grep \$gflags/g'

if [ "$FAILED_MUTATIONS" -gt 0 ]; then echo "RESULT: FAIL (${FAILED_MUTATIONS} of ${MUTATIONS} mutation(s) not caught)"; exit 1; fi
echo "RESULT: PASS (${MUTATIONS} of ${MUTATIONS} mutations caught)"
exit 0
