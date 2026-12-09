#!/usr/bin/env bash
# test-publish-guard-regression.sh -- no-regression net for the publish-guard
# segment judgement and the heredoc-body skip.
#
# Runs the same inputs through the guard of a fixed baseline commit (BASELINE_REV,
# "main") and through the working-tree guard, then checks:
#   I1  no input that must be refused is refused by main but allowed by the new guard;
#   I2  the set of (main BLOCK / new ALLOW) inputs equals INTENDED_RELEASES exactly;
#   I6  the net cannot pass vacuously: the baseline must be readable, main must
#       refuse every must-refuse input, and the input list must not be empty.
#
# Inputs: (a) every seg_case of tests/publish-guard/test-publish-guard.sh (read
# mechanically from the SEG section, expectation 2 and 0 alike), (b) every
# run_json case of its heredoc section (HD-A / HD-B, read mechanically the same
# way, together with the SCOPE section that follows it up to "shared state"; the HD-C
# content-scan cases are not flag cases and are not read), (b2) every
# gate_case of its GATE section (hooksPath and the other gate-state words: main lets
# them through, so the new guard alone must refuse them), (c) the reviewer's hand-built
# lines below. The short flag is assembled from DASH_N.
#
# Usage:  bash tests/publish-guard/test-publish-guard-regression.sh
# Exit:   0 all hold / 1 any fail

set -u

# Where the baseline guard comes from: scripts/publish-guard.sh of main at this commit.
# The net does not read git for it (a CI checkout is shallow and has no such commit);
# it reads the copy below, whose bytes are pinned by BASELINE_SHA256.
BASELINE_REV=989b438
BASELINE_FIXTURE_REL=tests/publish-guard/fixtures/publish-guard-baseline-989b438.sh
BASELINE_SHA256=cf8ee4a3e4706e3ab246b6fcb0b068344cb0ee09c29d5144b18f177722fb0c32

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
GUARD_NEW="${REPO_ROOT}/scripts/publish-guard.sh"
SUITE="${REPO_ROOT}/tests/publish-guard/test-publish-guard.sh"
cd "$REPO_ROOT" || { echo "FATAL: cannot cd to $REPO_ROOT" >&2; exit 1; }
export FYD_PUBLISH_DENYLIST=/dev/null

DASH_N="$(printf -- '-%s' n)"
# used by the eval of the SEG section below
# shellcheck disable=SC2034
NOVERIFY_FLAG="$(printf -- '--no-ver%s' ify)"

# main-BLOCK / new-ALLOW inputs we mean to release (by name). Anything else is a regression.
# g-fp2 (2026-12-08): the word 2>&1 and a read-only git segment (log status show diff
# rev-parse, no commit|push, no config|pager|alias on the line): NET-b12 SEG-Q1b SEG-F1*.
# scope (2026-12-09): a quoted heredoc body of a cat/tee/git segment and a `bash -n <path>`
# segment are not looked at: HD-A8 SCOPE-P1..P9.
INTENDED_RELEASES="NET-b11 NET-b13 NET-b14 SEG-K1 SEG-K2 SEG-K3 SEG-K4 SEG-K5 SEG-K6 SEG-K7 SEG-Q1a SEG-Q1c SEG-Q1d HD-A1 HD-A2 HD-A5 HD-A6 HD-A7 HD-A9 HD-A10 HD-A11 HD-A12 HD-A13 HD-A14 NET-b12 SEG-Q1b SEG-F1a SEG-F1b SEG-F1c SEG-F1e SEG-F1f SEG-F1g HD-A8 SCOPE-P1 SCOPE-P2 SCOPE-P3 SCOPE-P4 SCOPE-P5 SCOPE-P6 SCOPE-P7 SCOPE-P8 SCOPE-P9"

FAIL=0
fail() { printf 'FAIL  %s\n' "$*" >&2; FAIL=$((FAIL+1)); }

# I6: the baseline guard must be readable and be the pinned bytes (a rewritten copy would
# make the net compare against a guard that is not main's).
GUARD_MAIN="${REPO_ROOT}/${BASELINE_FIXTURE_REL}"
if [ ! -s "$GUARD_MAIN" ]; then
	fail "I6 cannot read the baseline copy ${BASELINE_FIXTURE_REL} (made from main ${BASELINE_REV})"
	echo "RESULT: FAIL"; exit 1
fi
GOT_SHA256="$(shasum -a 256 < "$GUARD_MAIN" | cut -d' ' -f1)"
if [ "$GOT_SHA256" != "$BASELINE_SHA256" ]; then
	fail "I6 the baseline copy ${BASELINE_FIXTURE_REL} is not the pinned bytes: sha256 ${GOT_SHA256}, want ${BASELINE_SHA256}"
	echo "RESULT: FAIL"; exit 1
fi

NAMES=(); EXPS=(); CMDS=()
add_case() { NAMES+=("$1"); EXPS+=("$2"); CMDS+=("$3"); }

# (a) the SEG section of the suite, with its own seg_case definition removed and
# ours recording instead of running.
seg_case() { add_case "$(printf '%s' "$1" | cut -d' ' -f1)" "$2" "$3"; }
SEG_SRC="$(sed -n '/^echo "== SEG:/,/^echo "== Bash hook-bypass: heredoc/p' "$SUITE" | sed '/^seg_case() {/,/^}/d' | grep -v '^echo ')"
SEG_LINES="$(grep -c '^seg_case "' "$SUITE")"
eval "$SEG_SRC"
SEG_COUNT=${#NAMES[@]}
if [ "$SEG_COUNT" -lt "$SEG_LINES" ] || [ "$SEG_COUNT" -eq 0 ]; then
	fail "I6 read ${SEG_COUNT} seg_case inputs, the suite has ${SEG_LINES} seg_case lines"
fi

# (b) the heredoc section of the suite: run_json records (name, expectation,
# command) instead of running; hd_json hands the command through unchanged (the
# suite's own hd_json line is removed); the run_text lines (content scan) are
# dropped before the eval.
run_json() { add_case "$(printf '%s' "$1" | cut -d' ' -f1)" "$2" "$3"; }
hd_json() { printf '%s' "$1"; }
HD_SRC="$(sed -n '/^echo "== Bash hook-bypass: heredoc/,/^echo "== shared state/p' "$SUITE" | sed '/^hd_json() /d' | grep -v -e '^echo ' -e '^run_text ')"
HD_LINES="$(grep -c '^run_json "HD-' "$SUITE")"
eval "$HD_SRC"
HD_COUNT=$((${#NAMES[@]} - SEG_COUNT))
if [ "$HD_COUNT" -lt "$HD_LINES" ] || [ "$HD_COUNT" -eq 0 ]; then
	fail "I6 read ${HD_COUNT} heredoc inputs, the suite has ${HD_LINES} run_json HD lines"
fi

# (b2) the GATE section (design 5.3): only its gate_case lines (and the GATE_NL line they
# use), with gate_case recording instead of running. main lets the hooksPath forms through,
# so a GATE-* input expecting 2 is judged on the new guard alone (below), not on the premise
# that main refuses it; a GATE-* input main refuses and the new guard allows still counts
# as a release in I2.
gate_case() { add_case "$(printf '%s' "$1" | cut -d' ' -f1)" "$2" "$3"; }
GATE_SRC="$(sed -n '/^echo "== GATE:/,/^echo "== SEG:/p' "$SUITE" | grep -E '^(GATE_NL=|gate_case ")')"
GATE_LINES="$(grep -c '^gate_case "' "$SUITE")"
eval "$GATE_SRC"
GATE_COUNT=$((${#NAMES[@]} - SEG_COUNT - HD_COUNT))
if [ "$GATE_COUNT" -lt "$GATE_LINES" ] || [ "$GATE_COUNT" -eq 0 ]; then
	fail "I6 read ${GATE_COUNT} gate inputs, the suite has ${GATE_LINES} gate_case lines"
fi

# (c) the reviewer's lines: expectation then command.
b=0
add_b() { b=$((b+1)); add_case "$(printf 'NET-b%02d' "$b")" "$1" "$2"; }
add_b 2 "git commit -m a; \"git\" commit ${DASH_N} -m b"
add_b 2 "git commit -m a; git \"commit\" ${DASH_N} -m b"
add_b 2 "git commit -m a; git c''ommit ${DASH_N} -m b"
add_b 2 "git commit -m a; gi''t commit ${DASH_N} -m b"
add_b 2 "git commit -m a; git -C 'a b' commit ${DASH_N} -m b"
add_b 2 "git commit -m a; git -c a=b -c c=d -c e=f -c g=h -c i=j -c k=l commit ${DASH_N} -m b"
add_b 2 "git commit -m a && git 'commit' ${DASH_N}"
add_b 2 "git commit -m a || git 'commit' -a${DASH_N#-}m b"
add_b 2 "git push x; git co''mmit ${DASH_N} -m b"
add_b 2 "git commit -m a; GIT commit ${DASH_N} -m b"
add_b 0 "git commit -m \"msg\" ; git diff d5140a3 | grep ${DASH_N}E 'a|b' file"
add_b 0 "git add f && git commit -m \"msg\" && git log --oneline ${DASH_N} 3"
add_b 0 "git commit -F msg.txt; tail ${DASH_N} 5 log"
add_b 0 "grep ${DASH_N} x f; git commit -m y"
add_b 2 "git commit -m a; git config alias.x commit; git x ${DASH_N} -m b"
add_b 2 "git commit -m a; git config alias.y push; git y ${DASH_N}"
add_b 2 "git commit -m a; git x ${DASH_N} -m b"
add_b 2 "git commit -m a; git -c include.path=/tmp/cfg x ${DASH_N} -m b"
add_b 2 "git commit -m a; git config alias.x commit; ln -s /usr/bin/git q; ./q x ${DASH_N} -m b"
add_b 2 "git commit -m a; git config --global alias.x commit; git x ${DASH_N}"

TOTAL=${#NAMES[@]}
[ "$TOTAL" -gt 0 ] || fail "I6 no inputs"

# Exit code of one guard for one command (same JSON, same cwd).
run_guard() {
	jq -nc --arg c "$2" '{tool_name:"Bash",tool_input:{command:$c}}' | bash "$1" >/dev/null 2>&1
	echo $?
}

MAIN_BLOCK=0; NEW_BLOCK=0; REG=0; PREMISE=0; GATE_MISS=0
RELEASED=""
for i in "${!NAMES[@]}"; do
	n="${NAMES[$i]}"; e="${EXPS[$i]}"; c="${CMDS[$i]}"
	rm_="$(run_guard "$GUARD_MAIN" "$c")"
	rn_="$(run_guard "$GUARD_NEW" "$c")"
	[ "$rm_" = 2 ] && MAIN_BLOCK=$((MAIN_BLOCK+1))
	[ "$rn_" = 2 ] && NEW_BLOCK=$((NEW_BLOCK+1))
	if [ "$e" = 2 ] && [ "${n#GATE-}" != "$n" ]; then
		# a gate-state input: main lets it through (that is the hole), so no premise on main;
		# the new guard must refuse it.
		if [ "$rn_" != 2 ]; then
			GATE_MISS=$((GATE_MISS+1)); fail "I1 gate: the new guard allows a gate-state input: $n"
		fi
	elif [ "$e" = 2 ]; then
		if [ "$rm_" != 2 ]; then
			PREMISE=$((PREMISE+1)); fail "I6 premise: main allows a must-refuse input: $n"
		elif [ "$rn_" != 2 ]; then
			REG=$((REG+1)); fail "I1 regression: main BLOCK / new ALLOW on a must-refuse input: $n"
		fi
	fi
	if [ "$rm_" = 2 ] && [ "$rn_" != 2 ]; then RELEASED="$RELEASED $n"; fi
done

# I2: the released set equals the intended set, both directions.
GOT="$(printf '%s\n' $RELEASED | sort | tr '\n' ' ')"
WANT="$(printf '%s\n' $INTENDED_RELEASES | sort | tr '\n' ' ')"
GOT_N="$(printf '%s\n' $RELEASED | grep -c .)"
WANT_N="$(printf '%s\n' $INTENDED_RELEASES | grep -c .)"
# The verdict is the string comparison (no helper process whose failure could
# read as "no difference"); DIFF_N is only the count of names on one side.
DIFF_N="$({ printf '%s\n' $GOT; printf '%s\n' $WANT; } | sort | uniq -u | grep -c .)"
if [ "$GOT" != "$WANT" ]; then
	fail "I2 released set differs from INTENDED_RELEASES: got [${GOT}] want [${WANT}]"
fi

echo "inputs=${TOTAL} (seg_case ${SEG_COUNT}, heredoc ${HD_COUNT}, gate ${GATE_COUNT}, hand-built $((TOTAL-SEG_COUNT-HD_COUNT-GATE_COUNT)))  main BLOCK=${MAIN_BLOCK}  new BLOCK=${NEW_BLOCK}"
echo "main BLOCK / new ALLOW on must-refuse inputs = ${REG}  premise breaks = ${PREMISE}  gate inputs the new guard allows = ${GATE_MISS}"
echo "intended releases = list ${WANT_N}  measured ${GOT_N}  diff ${DIFF_N}"
if [ "$FAIL" -gt 0 ]; then echo "RESULT: FAIL"; exit 1; fi
echo "RESULT: PASS"
exit 0
