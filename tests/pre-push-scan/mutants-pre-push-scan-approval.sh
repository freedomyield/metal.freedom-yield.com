#!/usr/bin/env bash
# mutants-pre-push-scan-approval.sh -- break the approval check of
# scripts/pre-push-scan.sh six ways, one at a time, and check that the named
# cases of tests/pre-push-scan/test-pre-push-scan.sh (the approval cases 40-41)
# fail for each.
#
# Run it wrapped by safe-run (constitution chapter 6 item 23), cwd = the worktree:
#   /Users/admin/htdocs/00_INFRA_TOOLS/safe-run/bin/safe-run --write <worktree> -- \
#     bash tests/pre-push-scan/mutants-pre-push-scan-approval.sh
# (safe-run gives the run its own throw-away TMPDIR; a scratch dir outside ~/htdocs is refused.)
#
# The scanner is broken in a COPY under a temp dir (the suite's PREPUSH_SRC_ROOT
# switch); the repository's own files are never written. Each mutation is a
# fixed-text replacement that must hit the copy exactly once (a miss is a FAIL
# of that mutation). The copy is restored from the original after each one and
# the restore is checked with cmp.
#
# Exit: 0 every mutation made its named cases fail / 1 otherwise

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SUITE="${REPO_ROOT}/tests/pre-push-scan/test-pre-push-scan.sh"
cd "$REPO_ROOT" || { echo "FATAL: cannot cd to $REPO_ROOT" >&2; exit 1; }

# shellcheck source=tests/lib/tmpdir-guard.sh
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"
WORK="$(tg_make_tmpdir mutants-prepush-approval)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$WORK"' EXIT
COPY="${WORK}/src"
mkdir -p "$COPY/.githooks" "$COPY/scripts/lib"
for f in .githooks/pre-push scripts/pre-push-scan.sh scripts/lib/push-range.sh scripts/publish-guard.sh .gitleaks.toml; do
	cp "$REPO_ROOT/$f" "$COPY/$f" || { echo "FATAL: cannot copy $f" >&2; exit 1; }
done
SCANNER="${COPY}/scripts/pre-push-scan.sh"
ORIG="${WORK}/scanner.orig"
cp "$SCANNER" "$ORIG"
restore() { cp "$ORIG" "$SCANNER"; }

# The mutations are judged on the approval cases only: a trimmed copy of the
# suite (its header, the approval block, its summary). REPO_ROOT is pinned.
TRIMMED="${WORK}/approval-suite.sh"
{
	sed -n '1,/^# ---- case 1: /p' "$SUITE" | sed '$d' | sed "s|^REPO_ROOT=.*|REPO_ROOT=\"${REPO_ROOT}\"|"
	sed -n '/^# =* operator approval of gate-file changes/,/^# ---- summary/p' "$SUITE" | sed '$d'
	sed -n '/^# ---- summary/,$p' "$SUITE"
} > "$TRIMMED"
run_suite() { PREPUSH_SRC_ROOT="$COPY" TMPDIR="$WORK" TZ=UTC LANG=C bash "$TRIMMED" 2>&1; }

FAILED_MUTATIONS=0
base="$(run_suite | tail -2 | head -1)"
case "$base" in
	*"FAIL=0") echo "base  unmutated approval cases: ${base}" ;;
	*) echo "FAIL  the unmutated approval cases do not pass: ${base}"; exit 1 ;;
esac

# replace_once <old text> <new text>: fixed text, must hit the copy exactly once.
replace_once() {
	MUT_OLD="$1" MUT_NEW="$2" perl -0777 -i -pe 'BEGIN { $o = $ENV{MUT_OLD}; $n = $ENV{MUT_NEW}; } $c += s/\Q$o\E/$n/g; END { exit($c == 1 ? 0 : 3) }' "$SCANNER"
}

# run_mutation <label> <name prefixes that must FAIL, separated by "|"> <old> <new> [<old> <new>]
run_mutation() {
	local label="$1" want="$2" out name missing="" oldt newt
	shift 2
	restore
	while [ "$#" -ge 2 ]; do
		oldt="$1"; newt="$2"; shift 2
		if ! replace_once "$oldt" "$newt"; then
			echo "FAIL  ${label}: the replacement did not hit exactly once: ${oldt}"
			FAILED_MUTATIONS=$((FAILED_MUTATIONS + 1)); restore; return
		fi
	done
	out="$(run_suite)"
	restore
	if ! cmp -s "$ORIG" "$SCANNER"; then
		echo "FAIL  ${label}: the scanner copy was not restored"
		FAILED_MUTATIONS=$((FAILED_MUTATIONS + 1)); return
	fi
	local IFS='|'
	for name in $want; do
		printf '%s\n' "$out" | grep -qF "FAIL  ${name}" || missing="${missing} [${name}]"
	done
	if [ -n "$missing" ]; then
		echo "FAIL  ${label}: these cases did NOT fail:${missing}"
		FAILED_MUTATIONS=$((FAILED_MUTATIONS + 1))
	else
		echo "OK    ${label}: failed as named (${want})"
	fi
}

KEY_LINE='grep -Fxq -- "$key" <<<"$GATE_APPROVALS"'

# 1. the approval does not look at the new blob.
run_mutation "M1 after-blob not compared" "case 40f: approval whose after is 1 byte off" \
	"$KEY_LINE" 'grep -Fq -- "${1}"$'"'"'\t'"'"'"${2}"$'"'"'\t'"'"' <<<"$GATE_APPROVALS"'

# 2. the approval does not look at the base blob.
run_mutation "M2 before-blob not compared" "case 40f: stale approval" \
	"$KEY_LINE" 'grep -Eq -- "^${1}"$'"'"'\t'"'"'"[0-9a-f]{40}"$'"'"'\t'"'"'"${3}\$" <<<"$GATE_APPROVALS"'

# 3. after an approved change the commit's own scans are skipped.
run_mutation "M3 approved commit skips gitleaks and publish-guard" \
	"case 40b: approved gate change + secret|case 40c: approved gate change + guard value" \
	'echo "pre-push-scan: approved gate change ${short} ${f}" >&2' 'echo "pre-push-scan: approved gate change ${short} ${f}" >&2; return 1'

# 4. a malformed record is skipped instead of refusing the push.
run_mutation "M4 malformed record skipped" \
	"case 40d: record shape [two-fields]|case 40d: record shape [upper-hex]|case 40d: record shape [outside-list]|case 40d: record shape [same-blob]|case 40d: bad record also stops|case 40i: empty remote (pin path), bad record" \
	'gate_approval_valid "$rec" || return 1' 'gate_approval_valid "$rec" || continue'

# 5. none (a deleted or absent gate file) can be approved: the none checks go and
#    none is read as 40 zeros, which a well-formed record can name.
run_mutation "M5 none can be approved" \
	"case 40h: deleting a gate file|case 40h: adding a gate file" \
	'[[ "$base_blob" != none && "$c_blob" != none && "$c_blob" == "$tip_blob" ]]' '[[ "$c_blob" == "$tip_blob" ]]' \
	'|| echo none' "|| printf '%040d\\n' 0"

# 6. the approved blob need not be the one the push ends with (a file changed twice).
run_mutation "M6 tip blob not required" "case 40g: [both]" \
	' && "$c_blob" == "$tip_blob" ]]' ' ]]'

if [ "$FAILED_MUTATIONS" -gt 0 ]; then echo "RESULT: FAIL (${FAILED_MUTATIONS} mutation(s) not caught)"; exit 1; fi
echo "RESULT: PASS (6 of 6 mutations caught)"
exit 0
