#!/usr/bin/env bash
# shellcheck disable=SC2016  # sed expressions are literal on purpose
# tests/publish-guard/mutants-publish-guard.sh — mutation net for the heredoc-body allow-list in scripts/publish-guard.sh (tier 3, a gate part).
# What: breaks a temp copy of the guard one way at a time (see the mutant list) and runs the heredoc section of test-publish-guard.sh on it (a trimmed copy); every break must make it FAIL.
# Gate: run `bash tests/publish-guard/mutants-publish-guard.sh` by hand before merging a change to pg_strip_heredocs and see PASS (a pre-merge gate, not a unit test).
# Not in the pre-push suite: the name is not test-*.sh so tests/run-all-tests.sh skips it; a run takes about a minute (mutants run in parallel, PG_MUTANT_JOBS=8).
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. Edits only temp copies; runs the guard test against each (FYD_PUBLISH_GUARD_UNDER_TEST).
# PASS = every mutant makes test-publish-guard.sh FAIL, and every sed really changed the copy.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
GUARD_REPO="$REPO_ROOT/scripts/publish-guard.sh"
SUITE_SRC="$REPO_ROOT/tests/publish-guard/test-publish-guard.sh"
# shellcheck source=tests/lib/tmpdir-guard.sh
. "$REPO_ROOT/tests/lib/tmpdir-guard.sh"
WORK="$(tg_make_tmpdir pg-mutants)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$WORK"' EXIT

# The mutants are judged on the heredoc section only: a trimmed copy of the suite
# (its header + the heredoc section), so the rest of the suite, which makes temp
# repos and writes outside the work dir, is not run inside the safe-run sandbox.
# REPO_ROOT is pinned to this checkout. The override variable still reaches GUARD.
GUARD_TEST="$WORK/hd-suite.sh"
{
  sed -n '1,/^echo "== IP =="/p' "$SUITE_SRC" | sed '$d' | sed "s|^REPO_ROOT=.*|REPO_ROOT=\"${REPO_ROOT}\"|"
  sed -n '/^echo "== Bash hook-bypass: heredoc/,/^echo "== shared state/p' "$SUITE_SRC" | sed '$d'
  echo 'echo "hd-suite summary: PASS=$PASS FAIL=$FAIL"'
  echo '[ "$FAIL" -eq 0 ]'
} > "$GUARD_TEST"

MUTANT_JOBS="${PG_MUTANT_JOBS:-8}"
MUTANT_INDEX=0
MUTANT_ONLY="${PG_MUTANT_ONLY:-}"   # a mutant name: run only that one (empty = all)

# mutant <name> <sed -E expression> — applies the expression to a copy and runs the guard test on it.
mutant() {
  local name="$1" expr="$2" index
  if [ -n "$MUTANT_ONLY" ] && [ "$name" != "$MUTANT_ONLY" ]; then return 0; fi
  MUTANT_INDEX=$((MUTANT_INDEX + 1))
  index="$MUTANT_INDEX"
  while [ "$(jobs -rp | wc -l | tr -d ' ')" -ge "$MUTANT_JOBS" ]; do sleep 1; done
  mutant_run "$index" "$name" "$expr" &
}

mutant_run() { # <index> <name> <expr>
  local index="$1" name="$2" expr="$3" copy log fails
  copy="$WORK/guard-$index.sh"
  log="$WORK/log-$index.txt"
  sed -E -e "$expr" "$GUARD_REPO" > "$copy"
  chmod 755 "$copy"
  if cmp -s "$GUARD_REPO" "$copy"; then
    echo "FAIL - mutant [$name]: the sed did not change the copy (net would be empty)"
    echo "noop $name" > "$WORK/res-$index"
    return
  fi
  if FYD_PUBLISH_GUARD_UNDER_TEST="$copy" bash "$GUARD_TEST" > "$log" 2>&1; then
    echo "FAIL - mutant [$name] SURVIVED (all tests passed)"
    echo "survived $name" > "$WORK/res-$index"
  else
    fails="$(grep -c '^FAIL' "$log")"
    echo "ok   - mutant [$name] killed ($fails failing checks)"
    echo "killed $name" > "$WORK/res-$index"
  fi
}

# the unmutated guard must pass first, otherwise "killed" means nothing
if ! bash "$GUARD_TEST" > "$WORK/baseline.txt" 2>&1; then
  echo "FAIL - baseline: the unmutated guard does not pass its own tests"
  tail -5 "$WORK/baseline.txt"
  exit 1
fi
echo "ok   - baseline passes"

# 1. the exemption leaks into the content scan (host identifier / PII would stop seeing bodies)
mutant exempt-in-content-scan 's#printf .%s. "\$1" \| SHAPES=#printf "%s" "$(printf "%s" "$1" | pg_strip_heredocs)" | SHAPES=#'
# (2026-12-09: pg_strip_heredocs reads the whole command with its quoting; the mutants
# below follow its new text. "any command word" moved to mutants-publish-guard-scope.sh
# M3: the raw whole-line fallback also refuses it, so it is caught only by a named test
# with the decision set to ALLOW.)
# 2. a heredoc with no delimiter line is skipped to the end
mutant unclosed-is-skipped 's#return 0 if \$nl eq "";#return 1 if $nl eq "";#'
# 3. the delimiter test loosens to "the line starts with the word"
mutant delimiter-starts-with 's#if \(\$cmp eq \$word\)#if ($cmp =~ /^\\Q$word\\E/)#'
# 4. the dash-form leading-tab handling is gone
mutant dash-tab-handling-removed 's#my \$cmp = \$dash \? \(\$line =~ s/\^\\t\+//r\) : \$line;#my $cmp = $line;#'
# 5. the exemption is switched off (the false positive comes back)
mutant exemption-off 's#PG_HD_OK\) SCAN_CMD#PG_HD_NEVER) SCAN_CMD#'
# 6. a body line that only resembles the delimiter no longer makes the shape ambiguous
mutant lookalike-line-ignored 's#return 0 if \$line =~ /\^\[ \\t\]\*\\Q\$word\\E/;##'
# 7. what follows the delimiter line is dropped (a later command is not judged)
mutant after-delimiter-dropped 's#pos\(\$\$s\) -= length \$nl; return 1;#pos($$s) = length $$s; return 1;#'
# 9. an unquoted delimiter (expanded body) is accepted
mutant unquoted-delimiter-accepted 's#\(\?:\\x27\(\[A-Za-z0-9_\]\+\)\\x27\|#(?:\\x27?([A-Za-z0-9_]+)\\x27?|#'$'\n''s#<<-\?\(\?:\\x27\[A-Za-z0-9_\]\+\\x27\|#<<-?(?:\\x27?[A-Za-z0-9_]+\\x27?|#'
# 10. the end of a cat/tee write is not anchored (a redirect may follow it)
mutant operator-line-tail-ignored 's#\$PATHRE\[ \\t\]\+\$HD\)\[ \\t\]\*\\z/;#$PATHRE[ \\t]+$HD)[ \\t]*/;#'
# 11. a carriage return is accepted (the \r refusal is gone and a write may end in any space)
mutant operator-line-cr-accepted 's#return undef if \$s =~ /\\r/;##'$'\n''s#\$PATHRE\[ \\t\]\+\$HD\)\[ \\t\]\*\\z/;#$PATHRE[ \\t]+$HD)\\s*\\z/;#'
# 12. the dash form is no longer recognised
mutant dash-form-removed 's#\(<<\(-\?\)#(<<()#'
# 13. the swapped order (cat <<D > PATH) is no longer recognised
mutant swapped-order-removed 's#\|cat\[ \\t\]\+\$HD#|catX[ \\t]+$HD#'
# 14. tee is no longer recognised
mutant tee-removed 's#\|tee\[ \\t\]#|teeX[ \\t]#'

wait
survived=0; noop=0; killed=0
for f in "$WORK"/res-*; do
  [ -e "$f" ] || continue
  case "$(cut -d' ' -f1 "$f")" in
    killed) killed=$((killed + 1)) ;;
    survived) survived=$((survived + 1)) ;;
    noop) noop=$((noop + 1)) ;;
  esac
done
echo "mutants: killed=$killed survived=$survived no-op=$noop"
if [ "$survived" -gt 0 ] || [ "$noop" -gt 0 ] || [ "$killed" -eq 0 ]; then echo "RESULT: FAIL"; exit 1; fi
echo "RESULT: PASS"
