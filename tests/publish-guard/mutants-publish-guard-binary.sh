#!/usr/bin/env bash
# mutants-publish-guard-binary.sh -- break the binary-file handling of --diff in
# scripts/publish-guard.sh eighteen ways and check that the named tests of the BIN
# section of tests/publish-guard/test-publish-guard.sh fail for each.
#
# Run it wrapped by safe-run (constitution chapter 6 item 23), cwd = the worktree:
#   safe-run --write <worktree> -- bash tests/publish-guard/mutants-publish-guard-binary.sh
#
# Each mutation is perl substitutions that must hit exactly the stated number of
# times (a miss is a FAIL of that mutation). The guard is restored from a copy
# after each mutation (and by trap), and the restore is checked with cmp.
#
# Exit: 0 every mutation made its named tests fail / 1 otherwise

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
GUARD="${REPO_ROOT}/scripts/publish-guard.sh"
SUITE="${REPO_ROOT}/tests/publish-guard/test-publish-guard.sh"
cd "$REPO_ROOT" || { echo "FATAL: cannot cd to $REPO_ROOT" >&2; exit 1; }

# shellcheck source=tests/lib/tmpdir-guard.sh
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"
WORK="$(tg_make_tmpdir mutants-pgbin)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
ORIG="${WORK}/publish-guard.orig"
cp "$GUARD" "$ORIG" || { echo "FATAL: cannot copy the guard" >&2; exit 1; }
restore() { cp "$ORIG" "$GUARD"; }
trap 'restore; tg_remove_tmpdir "$WORK"' EXIT

FAILED_MUTATIONS=0
MUTATIONS=0

# The mutations are judged on the BIN section only (named tests): a trimmed copy of
# the suite (its header + the NUL section, which defines the feed helpers, + the BIN
# section), so the rest of the suite, which makes temp repos, is not run inside the
# sandbox. REPO_ROOT is pinned to this checkout.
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

# B1. the added lines of a binary section are not scanned at all (neither the word hash).
run_mutation "B1 binary sections are not scanned" "BIN-a1 BIN-a2 BIN-a3 BIN-h3-ttf" \
	'1:s/pg_collect_findings "\$BIN_TEXT" 0 " \(in a binary file\)"/:/g'
# B2. the shapes are not switched off for binary lines (the old, whole-text scan).
run_mutation "B2 binary lines get every check" "BIN-b-IPv6 BIN-b-IPv4 BIN-b-phone BIN-b-email BIN-b-topic BIN-bpre-IPv6 BIN-d4 BIN-h1-ttf BIN-h2-ttf" \
	'1:s/pg_collect_findings "\$BIN_TEXT" 0 /pg_collect_findings "\$BIN_TEXT" 1 /g'
# B3. the section is binary when its bytes hold a NUL (the old rule), not by its extension.
run_mutation "B3 a NUL in the bytes decides" "BIN-e1 BIN-i1 BIN-h2-ttf BIN-h2-png BIN-i4" \
	'1:s/my \$head = \$ENV\{DIFF_HEAD\};/my \$head = \$ENV{DIFF_HEAD}; our \$nul_seen = 0;/g' \
	'1:s/\(my \$text = \$line\) =~ s\/\\0\/\$rep\/g;/\$nul_seen = 1 if index(\$line, "\\0") >= 0; (my \$text = \$line) =~ s\/\\0\/\$rep\/g;/g' \
	'1:s/my \$binary = defined .*?;\n/my \$binary = \$nul_seen; \$nul_seen = 0;\n/g'
# B4. one binary section makes every later section binary (the decision per commit, not per file).
run_mutation "B4 one binary section makes the later ones binary" "BIN-c1 BIN-c3 BIN-c4" \
	'1:s/my \$binary = (defined .*?);\n/our \$sticky; my \$binary = (\$sticky ||= (\1));\n/g'
# B5. a head that cannot be read is binary (the unsafe side).
run_mutation "B5 an unreadable head is binary" "BIN-d1 BIN-d2 BIN-j7 BIN-j8 BIN-j9 BIN-j10 BIN-j11 BIN-j12" \
	'1:s/my \$binary = defined \$path && /my \$binary = !defined \$path || /g'
# B6. the path of the head is never read (nothing is binary).
run_mutation "B6 the path of the head is never read" "BIN-b-IPv6 BIN-b-IPv4 BIN-d4 BIN-h1-ttf BIN-h1-png BIN-i2 BIN-i3" \
	'1:s/\$path = \$2 if substr/\$path = \$2 if 0 \&\& substr/g'
# B7. the local denylist does not read the binary lines.
run_mutation "B7 the denylist skips binary lines" "BIN-f1" \
	'1:s/^DENY_TEXT=.*$/DENY_TEXT="\$SCAN_TEXT"/mg'
# B8. a split with no proof of completion is let through.
run_mutation "B8 an unfinished split is let through" "BIN-g1 BIN-g2" \
	'1:s/\*\$\x27\\n\x27PG_SPLIT_OK\) ;;/*) ;;/g'
# B9. the shapes are switched off for the text lines too (every added line is read as binary).
run_mutation "B9 text lines lose the shape checks" "BIN-e-IPv6 BIN-e-IPv4 BIN-e-phone BIN-e-email BIN-e-topic BIN-c1 BIN-c2 BIN-e1" \
	'1:s/pg_collect_findings "\$SCAN_TEXT" 1 ""/pg_collect_findings "\$SCAN_TEXT" 0 ""/g'
# B10. the extension is cut at the first dot (foo.png.sh reads as png).
run_mutation "B10 the extension is cut at the first dot" "BIN-i1 BIN-i2" \
	'1:s|=~ /\^\.\*\[\^\.\]\\\.\(\[\^\.\]\+\)\\z/ \? lc \$1|=~ /^[^.]+\\.([^.]+)/ ? lc \$1|g'
# B11. the extension is not lower-cased (FOO.PNG is not png).
run_mutation "B11 the extension keeps its case" "BIN-i3 BIN-i4" \
	'1:s/\? lc \$1 : ""/? \$1 : ""/g'
# B12. the extension is looked for anywhere in the path (not the exact last word).
run_mutation "B12 the extension is matched as a part of the path" "BIN-i1 BIN-i7 BIN-i8 BIN-i9" \
	'1:s/\$binary_ext\{ \$extension_of->\(\$path\) \}/(grep { index(\$path, ".\$_") >= 0 } keys %binary_ext)/g'
# B13. a "+++" header that disagrees with the head is not looked at.
run_mutation "B13 the +++ header is not compared" "BIN-j2 BIN-j4" \
	'1:s/\$headers_agree = 0 unless/\$headers_agree = 1 unless/g'
# B14. the a side of the head is read as the path (not the b side).
run_mutation "B14 the a side is read as the path" "BIN-j5" \
	'1:s/\$path = \$2 if/\$path = \$1 if/g'
# B15. a "+++" line after the first @@ is read as a header (a false block of a real binary file).
run_mutation "B15 a +++ content line is read as a header" "BIN-k1" \
	'1:s/if \(!\$in_hunk && /if (/g'
# B16. a head of another kind (diff --cc) does not close the section.
run_mutation "B16 another kind of head does not close the section" "BIN-j12" \
	'1:s/if \(\$line =~ \/\^diff \/\) \{ \$flush->\(\); next; \}//g'
# B17. the allowlist is empty (nothing is binary).
run_mutation "B17 the allowlist is empty" "BIN-h1-ttf BIN-h1-woff2 BIN-b-IPv6 BIN-d4" \
	'1:s/^BINARY_PATH_EXTENSIONS=".*"$/BINARY_PATH_EXTENSIONS=""/mg'
# B18. a text extension is in the allowlist.
run_mutation "B18 a text extension is in the allowlist" "BIN-e1" \
	'1:s/^BINARY_PATH_EXTENSIONS="ico /BINARY_PATH_EXTENSIONS="sh md json txt ico /mg'

if [ "$FAILED_MUTATIONS" -gt 0 ]; then echo "RESULT: FAIL (${FAILED_MUTATIONS} of ${MUTATIONS} mutation(s) not caught)"; exit 1; fi
echo "RESULT: PASS (${MUTATIONS} of ${MUTATIONS} mutations caught)"
exit 0
