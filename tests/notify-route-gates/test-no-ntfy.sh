#!/usr/bin/env bash
# tests/notify-route-gates/test-no-ntfy.sh — gate 1 of the notify single route (spec 11 章 性質 1).
# The repo sends nothing to the old push service and names no topic: every hit of the search below is a pair of
# no-ntfy.allow (a file + a fixed string of that hit line), and every pair of the list hits something.
# Searched: scripts/ bin/ tests/ .github/ (the two .allow files are data of the gates, checked for their own form).
# A hit that no pair covers, a pair with no hit, a bad pair, an unreadable list, or a search that could not run = FAIL.
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. Read-only on the repo; the matcher self-checks write to a temp dir.
# Usage: bash tests/notify-route-gates/test-no-ntfy.sh   (GATE_REPO_ROOT=<copy of the repo> scans a plain copy: the mutation net)
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="${GATE_REPO_ROOT:-$(cd "$HERE/../.." && pwd -P)}"
# shellcheck source=tests/notify-route-gates/lib-allow.sh
. "$HERE/lib-allow.sh"
# shellcheck source=tests/lib/assert.sh
. "$HERE/../lib/assert.sh"
. "$HERE/../lib/tmpdir-guard.sh"

ALLOW_REL="tests/notify-route-gates/no-ntfy.allow"
ALLOW="$REPO_ROOT/$ALLOW_REL"
# The old names are put together at run time: this file must not match its own search.
OLD_SERVICE="nt""fy"
PATTERN="${OLD_SERVICE}\\.sh/|https://${OLD_SERVICE}|NT""FY_TOPIC_FILE|${OLD_SERVICE}-topic"

TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
T="$(tg_make_tmpdir gate-no-ntfy "$TMP_BASE")" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$T"' EXIT

# ---- the matcher itself: it must be binary (each case is a pair of a verdict and a reason) -------------------
printf '%s\t%s\n' 'a/x.sh' 'fixed one' > "$T/allow1"
matcher_verdict() { # <allow file> <hits text>  -> "ok" or the problem lines joined by ;
  printf '%s' "$2" > "$T/hits"
  local out; out="$(gate_allow_check "$1" "$T/hits")"; local rc=$?
  if [ "$rc" -eq 0 ]; then echo ok; else out="$(printf '%s' "$out" | tr '\n' ';')"; echo "${out%;}"; fi
}
t_assert_eq "matcher: a hit whose line holds the pair's string is allowed" ok \
  "$(matcher_verdict "$T/allow1" $'a/x.sh:3:echo fixed one here\n')"
t_assert_eq "matcher: the same string in ANOTHER file is not allowed (no cross-file allowance)" 'UNALLOWED b/y.sh:3;STALE a/x.sh fixed one' \
  "$(matcher_verdict "$T/allow1" $'b/y.sh:3:echo fixed one here\n')"
t_assert_eq "matcher: a second hit in the file that the string does not cover fails" 'UNALLOWED a/x.sh:9' \
  "$(matcher_verdict "$T/allow1" $'a/x.sh:3:fixed one\na/x.sh:9:something else\n')"
t_assert_eq "matcher: a pair with no hit is stale (old allowances are not kept)" 'STALE a/x.sh fixed one' \
  "$(matcher_verdict "$T/allow1" '')"
printf '%s\n' 'a/x.sh' > "$T/allow-bad1"
t_assert_eq "matcher: a line without a TAB and a string is a bad allow line" 'BADALLOW line 1' \
  "$(matcher_verdict "$T/allow-bad1" '')"
printf '%s\t%s\n' 'a/' 'whole dir' > "$T/allow-bad2"
t_assert_eq "matcher: a directory allowance is refused" 'BADALLOW line 1' \
  "$(matcher_verdict "$T/allow-bad2" '')"
printf '%s\t%s\n' 'a/*.sh' 'a glob' > "$T/allow-bad3"
t_assert_eq "matcher: a glob allowance is refused" 'BADALLOW line 1' \
  "$(matcher_verdict "$T/allow-bad3" '')"
printf '%s\t%s\n' 'a/x.sh' 'ab' > "$T/allow-bad4"
t_assert_eq "matcher: a too short string is refused" 'BADALLOW line 1' \
  "$(matcher_verdict "$T/allow-bad4" '')"
: > "$T/allow-empty"
t_assert_eq "matcher: an empty allow file is unreadable (fail)" 'UNREADABLE allow file' "$(matcher_verdict "$T/allow-empty" '')"
t_assert_eq "matcher: a missing allow file is unreadable (fail)" 'UNREADABLE allow file' "$(matcher_verdict "$T/none" '')"
t_assert_eq "matcher: a hit line that is not path:line:text fails" 'UNALLOWED garbage;STALE a/x.sh fixed one' \
  "$(matcher_verdict "$T/allow1" $'garbage\n')"

# ---- the real search -----------------------------------------------------------------------------------------
HITS="$T/hits-real"
if [ ! -f "$ALLOW" ]; then t_fail "the allow list exists" "$ALLOW_REL"; fi
if gate_grep_hits "$REPO_ROOT" "$HITS" -E "$PATTERN" -- scripts/ bin/ tests/ .github/ ":!$ALLOW_REL" ':!tests/notify-route-gates/one-notify.allow'; then
  t_pass "the search ran"
else
  t_fail "the search ran" "git grep failed: $(head -n 2 "$HITS.err" | tr '\n' ' ')"
fi
N_HITS="$(grep -c . "$HITS" 2>/dev/null || true)"
N_PAIRS="$(grep -cvE '^[[:space:]]*(#|$)' "$ALLOW" 2>/dev/null || true)"
echo "hits=${N_HITS:-0} allow_pairs=${N_PAIRS:-0}"
PROBLEMS="$(gate_allow_check "$ALLOW" "$HITS")"
if [ -z "$PROBLEMS" ]; then
  t_pass "every hit is a pair of the allow list and every pair hits"
else
  t_fail "every hit is a pair of the allow list and every pair hits" "$(printf '%s' "$PROBLEMS" | head -n 8 | tr '\n' ';')"
fi
if [ -s "$ALLOW" ] && ! grep -vE '^[[:space:]]*(#|$)' "$ALLOW" | grep -qvE "$(printf '^[^\t]+\t.{4,}$')"; then
  t_pass "form of no-ntfy.allow: only pairs"
else
  t_fail "form of no-ntfy.allow: only pairs" "a line is not <path><TAB><string>, or the file is empty"
fi

t_summary no-ntfy
