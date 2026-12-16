#!/usr/bin/env bash
# shellcheck disable=SC2016  # the mutant texts are literal on purpose
# mutants-approve-gate-change.sh — mutation net for scripts/approve-gate-change.sh (tier 3).
# What: copies the tool to a temp tree, breaks ONE literal piece of the copy per mutant, runs
#   tests/approve-gate-change/test-approve-gate-change.sh against that copy (APPROVE_TOOL=<copy>).
#   A mutant is killed only when the NAMED case fails (not just any case); each replacement must hit
#   the copy exactly once; the unmutated copy must pass first.
#   safe-run refuses ptys, so when a pty cannot be made the suite runs only its pty-free cases
#   (APPROVE_TEST_NOPTY=1: the pure-function cases and everything through --show/--list/--clear);
#   all four mutants below are killed by such a case. With a pty the full suite runs.
# Gate: run by hand before merging, ALWAYS inside safe-run (constitution 6 #23). safe-run gives the run
#   its own throw-away TMPDIR; only the worktree is passed (a scratch dir outside ~/htdocs is refused):
#   /Users/admin/htdocs/00_INFRA_TOOLS/safe-run/bin/safe-run --write <this worktree> -- \
#     bash tests/approve-gate-change/mutants-approve-gate-change.sh
# Not in the pre-push suite: the name is not test-*.sh, so tests/run-all-tests.sh skips it.
# CHAIN: none.
# PRIME_DIRECTIVE: safe. Edits only temp copies; the real scripts are never written.
# Exit: 0 baseline passes, every replacement hit once, every mutant killed by its named case / 1 otherwise.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TOOL_SRC="$REPO_ROOT/scripts/approve-gate-change.sh"
TEST="$REPO_ROOT/tests/approve-gate-change/test-approve-gate-change.sh"
# shellcheck source=tests/lib/tmpdir-guard.sh
. "$REPO_ROOT/tests/lib/tmpdir-guard.sh"
WORK="$(tg_make_tmpdir approve-mutants)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$WORK"' EXIT

MUTANT_JOBS=5
if python3 -I -c 'import os; os.openpty()' >/dev/null 2>&1; then
  echo "mode: full suite (a pty can be made)"
else
  export APPROVE_TEST_NOPTY=1
  echo "mode: pty-free cases only (no pty here)"
fi
N=0
NAMES=(); WANT=()
FAILED=0

# start_run <index> <tool path> — the whole suite against <tool path>, in the background, its own TMPDIR.
start_run() {
	local i="$1" tool="$2"
	mkdir -p "$WORK/tmp$i"
	( APPROVE_TOOL="$tool" TMPDIR="$WORK/tmp$i" bash "$TEST" > "$WORK/log$i" 2>&1; echo "$?" > "$WORK/rc$i" ) &
}

# mutant <name> <old text> <new text> <the case that must fail (prefix of its name)>
mutant() {
	local name="$1" old="$2" new="$3" want="$4" hits
	N=$((N + 1))
	NAMES[$N]="$name"; WANT[$N]="$want"
	mkdir -p "$WORK/m$N"
	cp "$TOOL_SRC" "$WORK/m$N/approve-gate-change.sh"
	hits="$(MUT_OLD="$old" perl -0777 -ne 'BEGIN { $o = $ENV{MUT_OLD}; } $c = () = /\Q$o\E/g; print $c' "$TOOL_SRC")"
	if [ "$hits" != 1 ]; then
		echo "FAIL - mutant [$name]: the old text occurs $hits times in the tool (want exactly 1)"
		FAILED=$((FAILED + 1)); echo skip > "$WORK/rc$N"; return
	fi
	MUT_OLD="$old" MUT_NEW="$new" perl -0777 -i -pe 'BEGIN { $o = $ENV{MUT_OLD}; $n = $ENV{MUT_NEW}; } s/\Q$o\E/$n/' "$WORK/m$N/approve-gate-change.sh"
	if cmp -s "$TOOL_SRC" "$WORK/m$N/approve-gate-change.sh"; then
		echo "FAIL - mutant [$name]: the replacement did not change the copy"
		FAILED=$((FAILED + 1)); echo skip > "$WORK/rc$N"; return
	fi
	start_run "$N" "$WORK/m$N/approve-gate-change.sh"
	if [ $((N % MUTANT_JOBS)) -eq 0 ]; then wait; fi
}

# baseline (index 0): the unmutated copy must pass, otherwise "killed" means nothing
mkdir -p "$WORK/m0"; cp "$TOOL_SRC" "$WORK/m0/approve-gate-change.sh"
start_run 0 "$WORK/m0/approve-gate-change.sh"

# 6. the terminal check: with no terminal the tool falls back to stdin (what an AI or a cron job would feed)
mutant "terminal check: fall back to stdin" \
	'if ! { exec 3<>"$APPROVE_TTY"; } 2>/dev/null; then' \
	'if ! { exec 3<>"$APPROVE_TTY" || exec 3<&0; } 2>/dev/null; then' \
	'no terminal (answer on stdin): rc'

# 7. the typed text: a prefix match instead of an exact one
mutant "typed text: prefix match" \
	'if [ -n "$want" ] && [ "$1" = "$want" ]; then return 0; fi' \
	'if [ -n "$want" ] && [ "${1#"$want"}" != "$1" ]; then return 0; fi' \
	'confirm match: 9 chars'

# 8. the second look at every commit on the way
mutant "range check: drop the 'changed twice' refusal" \
	'if [ "$mid" != "$before" ] && [ "$mid" != "$after" ]; then return 1; fi' \
	'if false; then return 1; fi' \
	'a gate file changed twice on the way'

# 9. dropping the records whose "before" no longer matches the base
mutant "stale records: never selected" \
	'if [ -z "$rec_before" ] || [ "$rec_before" != "$2" ]; then return 0; fi' \
	'if false; then return 0; fi' \
	'stale record: before differs from the base blob'

# 10. (added with the fix) a file changed and changed back on the way is refused, not skipped
mutant "range check: a file changed back is skipped" \
	'{ approve_refuse "$path を途中で変えて戻している。1 回にまとめてから"; return 1; }' \
	'{ :; }' \
	'a gate file changed and changed back on the way'

# 11-13. the read side: what the tool accepts from the base scanner and from the records
mutant "definitions: the key prefix check is dropped" \
	'case "$value" in "$APPROVE_KEY_PREFIX"?*) ;; *) return 1 ;; esac' \
	'case "$value" in *) ;; esac' \
	'definitions: a key outside the prefix'

mutant "records: a path outside the list is accepted" \
	'gate_path_is_known "${BASH_REMATCH[1]}"' \
	'true' \
	'record check: [outside-list] is refused'

mutant "definitions: the count check (>= 1 file, exactly 1 key) is dropped" \
	'[ "${#GATE_PATHS[@]}" -ge 1 ] && [ "$keys" -eq 1 ]' \
	'true' \
	'definitions: two keys'

# 14. what the operator reads: control and direction characters are shown as "?"
mutant "show: the replacement of control and direction characters is dropped" \
	'$s =~ s/[\x{0}-\x{8}\x{b}-\x{1f}\x{7f}-\x{9f}\x{200e}\x{200f}\x{202a}-\x{202e}\x{2066}-\x{2069}]/?/g;' \
	'1;' \
	'neutralise: C1, direction marks'

# 15. what the operator reads: the full text even for a NUL / -diff file
mutant "show: --text dropped from the diff" \
	'git --no-pager diff --text --no-color' \
	'git --no-pager diff --no-color' \
	'--show: a gate file with a NUL byte shows its lines'

# 16. a record the scanner would refuse is refused here too. (The explicit newline guard in
#     approve_record_is_valid mirrors the scanner's but is also covered by the anchored regex, so
#     removing it alone changes no outcome: no mutant for it.)
mutant "records: two equal blobs are accepted" \
	'[ "${BASH_REMATCH[2]}" != "${BASH_REMATCH[3]}" ] || return 1' \
	':' \
	'record check: [same-blob] is refused'

wait

i=0
if [ "$(cat "$WORK/rc0" 2>/dev/null)" = 0 ]; then
	echo "ok   - baseline passes ($(grep -c '^PASS' "$WORK/log0") cases)"
else
	echo "FAIL - baseline: the unmutated copy fails the test"
	grep '^FAIL' "$WORK/log0" | head -n 5
	exit 1
fi
KILLED=0
i=1
while [ "$i" -le "$N" ]; do
	rc="$(cat "$WORK/rc$i" 2>/dev/null)"
	if [ "$rc" = skip ]; then
		:
	elif [ "$rc" = 0 ]; then
		echo "FAIL - mutant [${NAMES[$i]}] SURVIVED (the suite passed)"
		FAILED=$((FAILED + 1))
	elif grep -qF "FAIL  ${WANT[$i]}" "$WORK/log$i"; then
		echo "ok   - mutant [${NAMES[$i]}] killed by: $(grep -F "FAIL  ${WANT[$i]}" "$WORK/log$i" | head -n 1 | cut -c1-110)"
		KILLED=$((KILLED + 1))
	else
		echo "FAIL - mutant [${NAMES[$i]}] failed the suite, but NOT at the named case [${WANT[$i]}]:"
		grep '^FAIL' "$WORK/log$i" | head -n 3
		FAILED=$((FAILED + 1))
	fi
	i=$((i + 1))
done
echo "mutants: $N, killed by the named case: $KILLED, problems: $FAILED"
[ "$FAILED" -eq 0 ]
