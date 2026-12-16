#!/usr/bin/env bash
# shellcheck disable=SC2016  # the mutation texts are literal on purpose
# tests/notify-route-gates/mutants-gates.sh — mutation net for the notify route's gates (tier 2).
# What: copies scripts/ bin/ tests/ .github/ to a temp dir (a PLAIN copy: no .git, no worktree), breaks the copy by ONE thing per mutant,
#   runs the gate test of the COPY against it; every mutant must make that test FAIL (killed). A mutant that changed nothing, or that
#   a gate lets through, is a failure of this net.
# Gate: run by hand before merging, ALWAYS inside safe-run (constitution 6 #23):
#   /Users/admin/htdocs/00_INFRA_TOOLS/safe-run/bin/safe-run --write <this worktree> -- bash tests/notify-route-gates/mutants-gates.sh
# Not in the pre-push suite: the name is not test-*.sh so tests/run-all-tests.sh skips it.
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. Edits only temp copies; the real files are never written (the worktree is clean after the run).
# PASS = the unmutated copy passes all four gates, every mutation really changed its copy, and every mutant is killed.
# The old names are put together at run time, so this file matches none of the gates itself.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
. "$REPO_ROOT/tests/lib/tmpdir-guard.sh"
TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
WORK="$(tg_make_tmpdir gates-mutants "$TMP_BASE")" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'chmod -R u+rwx "$WORK" 2>/dev/null; tg_remove_tmpdir "$WORK"' EXIT

G_NTFY=tests/notify-route-gates/test-no-ntfy.sh
G_ONE=tests/notify-route-gates/test-one-notify-function.sh
G_HYG=tests/notify-route-gates/test-notify-hygiene.sh
G_E2E=tests/notify-route-gates/test-web-host-watch-end-to-end.sh
ALLOW_NTFY=tests/notify-route-gates/no-ntfy.allow
ALLOW_ONE=tests/notify-route-gates/one-notify.allow

OLD="nt""fy"; URL="https://${OLD}.sh/some-topic"
FN="fyd_""notify"
NT="NOTI""FY"
BASE="$WORK/base"
mkdir -p "$BASE"
for d in scripts bin tests .github; do cp -R "$REPO_ROOT/$d" "$BASE/$d"; done

# ---- mutation helpers (each works on the copy $D) -----------------------------------------------------------------
append_line() { printf '%s\n' "$2" >> "$D/$1"; }           # <file> <text>
replace_text() { MUT_OLD="$2" MUT_NEW="$3" perl -0777 -i -pe 'BEGIN { $o = $ENV{MUT_OLD}; $n = $ENV{MUT_NEW}; } s/\Q$o\E/$n/' "$D/$1"; }  # <file> <old> <new>
new_file() { mkdir -p "$(dirname "$D/$1")"; printf '%s\n' "$2" > "$D/$1"; }  # <file> <text>
drop_line() { grep -vF -- "$2" "$D/$1" > "$D/$1.new"; mv "$D/$1.new" "$D/$1"; }  # <file> <fixed text of the line to drop>

# a mutant that takes a tool away from the gate: a dir of links to every tool the gates need except the named one, used as the PATH of that run
MUT_PATH=""
make_path_without() {  # <tool to leave out>
  local c bin="$D/.path-without"
  mkdir -p "$bin"
  for c in bash env mktemp grep sed cat dirname pwd printf rm shasum seq find tr cut head tail awk od base64 jq git id date cp mv ls mkdir chmod wc sort uniq tee ln touch basename perl diff cmp xargs; do
    [ "$c" = "$1" ] && continue
    command -v "$c" > /dev/null 2>&1 && ln -sf "$(command -v "$c")" "$bin/$c"
  done
  MUT_PATH="$bin"
}

MUTANT_INDEX=0; SURVIVED=0; NOOP=0; KILLED=0
# mutant <name> <gate test> <mutation function name>
mutant() {
  local name="$1" test_rel="$2" fn="$3" out
  MUTANT_INDEX=$((MUTANT_INDEX + 1))
  D="$WORK/m$MUTANT_INDEX"
  cp -R "$BASE" "$D"
  "$fn"
  if diff -rq "$BASE" "$D" > /dev/null 2>&1; then
    echo "FAIL - mutant [$name]: the mutation did not change the copy (net would be empty)"
    NOOP=$((NOOP + 1)); return
  fi
  local run_path="${MUT_PATH:-$PATH}"; MUT_PATH=""
  if out="$(cd "$D" && env -u GATE_REPO_ROOT PATH="$run_path" bash "$D/$test_rel" 2>&1)"; then
    echo "FAIL - mutant [$name] SURVIVED (the gate passed)"
    SURVIVED=$((SURVIVED + 1))
  else
    echo "ok   - mutant [$name] killed by: $(printf '%s\n' "$out" | grep -m1 '^FAIL' | cut -c1-120)"
    KILLED=$((KILLED + 1))
  fi
}

# ---- the unmutated copy must pass every gate first, otherwise "killed" means nothing -------------------------------
for t in $G_NTFY $G_ONE $G_HYG $G_E2E; do
  if ! (cd "$BASE" && env -u GATE_REPO_ROOT bash "$BASE/$t" > "$WORK/base.log" 2>&1); then
    echo "FAIL - baseline: the unmutated copy fails $t"; grep '^FAIL' "$WORK/base.log" | head -n 5; exit 1
  fi
done
echo "ok   - baseline: the 4 gates pass on the unmutated copy"

# ==== gate 1: no direct ntfy, no topic =================================================================================
m_g1_notify_sh() { new_file scripts/notify.sh "curl -d x $URL"; }
mutant "g1 notify.sh is back with a URL of the old service" $G_NTFY m_g1_notify_sh
m_g1_topic_var() { append_line scripts/external-watch.sh "TOPIC_FILE_X=\"\${NT""FY_TOPIC_FILE:-/x}\""; }
mutant "g1 a script reads the old topic-file variable" $G_NTFY m_g1_topic_var
m_g1_topic_path() { append_line scripts/daily-status.sh "# the topic is at /etc/freedom-yield/${OLD}-topic"; }
mutant "g1 a script names the old topic file" $G_NTFY m_g1_topic_path
m_g1_in_tests() { append_line tests/lib/assert.sh "curl $URL"; }
mutant "g1 a test file holds the old URL" $G_NTFY m_g1_in_tests
m_g1_in_gh() { new_file .github/workflows/x.yml "run: curl $URL"; }
mutant "g1 a workflow holds the old URL" $G_NTFY m_g1_in_gh
m_g1_file_with_pair() { append_line scripts/install-notify-route.sh "curl $URL"; }
mutant "g1 a file that HAS a pair gets another hit (no whole-file allowance)" $G_NTFY m_g1_file_with_pair
m_g1_pair_dropped() { drop_line $ALLOW_NTFY "${OLD}-topic literal (redacted)"; }
mutant "g1 a pair of the list is gone (the hit stands alone)" $G_NTFY m_g1_pair_dropped
m_g1_pair_stale() { printf 'scripts/daily-status.sh\t%s\n' "a line that exists nowhere" >> "$D/$ALLOW_NTFY"; }
mutant "g1 an old pair that hits nothing is left in the list" $G_NTFY m_g1_pair_stale
m_g1_pair_dir() { printf 'scripts/\t%s\n' "whole directory" >> "$D/$ALLOW_NTFY"; }
mutant "g1 a whole-directory pair" $G_NTFY m_g1_pair_dir
m_g1_pair_glob() { printf 'scripts/*.sh\t%s\n' "glob of files" >> "$D/$ALLOW_NTFY"; }
mutant "g1 a glob pair" $G_NTFY m_g1_pair_glob
m_g1_list_empty() { : > "$D/$ALLOW_NTFY"; }
mutant "g1 the allow list is emptied" $G_NTFY m_g1_list_empty
m_g1_list_gone() { rm -f "$D/$ALLOW_NTFY"; }
mutant "g1 the allow list is deleted" $G_NTFY m_g1_list_gone
m_g1_search_dead() { replace_text $G_NTFY 'gate_grep_hits "$REPO_ROOT" "$HITS" -E "$PATTERN"' 'gate_grep_hits "$REPO_ROOT" "$HITS" -E "$PATTERN" --no-such-flag'; }
mutant "g1 the search cannot run (a bad git grep flag)" $G_NTFY m_g1_search_dead

# ==== gate 15: one notice function, one call shape =====================================================================
m_g15_alert() { append_line scripts/check-host-drift.sh 'alert() { :; }'; }
mutant "g15 an alert() definition comes back" $G_ONE m_g15_alert
m_g15_alert_kw() { append_line scripts/run-anchor-pipeline.sh 'function alert { :; }'; }
mutant "g15 a 'function alert' definition comes back" $G_ONE m_g15_alert_kw
m_g15_keep() { append_line scripts/external-watch.sh 'notify_or_keep() { :; }'; }
mutant "g15 notify_or_keep() comes back" $G_ONE m_g15_keep
m_g15_attempt() { append_line scripts/check-anomalies.sh '  attempt_notify() { :; }'; }
mutant "g15 attempt_notify() comes back (indented)" $G_ONE m_g15_attempt
m_g15_retry() { append_line scripts/check-watch-validators.sh 'retryable_notify_rc() { return 1; }'; }
mutant "g15 retryable_notify_rc() comes back" $G_ONE m_g15_retry
m_g15_fake_alert() { append_line tests/lib/notify-fakes.sh 'alert() { :; }'; }
mutant "g15 an alert() fake in a test helper" $G_ONE m_g15_fake_alert
m_g15_call_alert() { append_line scripts/check-host-drift.sh '  alert high "t" "b"'; }
mutant "g15 an alert call at a command position (no definition added)" $G_ONE m_g15_call_alert
m_g15_call_keep() { append_line scripts/external-watch.sh 'if notify_or_keep high t b; then :; fi'; }
mutant "g15 a notify_or_keep call after if (no definition added)" $G_ONE m_g15_call_keep
m_g15_second_def() { append_line scripts/daily-status.sh "${FN}() { :; }"; }
mutant "g15 a second definition of the notice function" $G_ONE m_g15_second_def
m_g15_strict() { append_line scripts/daily-status.sh "${FN} --strict high t b"; }
mutant "g15 a --strict call comes back" $G_ONE m_g15_strict
m_g15_tags() { append_line scripts/reward-tracker.sh "${FN} --tags=x high t b"; }
mutant "g15 a --tags call comes back" $G_ONE m_g15_tags
m_g15_cli() { append_line scripts/reward-tracker.sh "bash \"\$${NT}\" high t b"; }
mutant "g15 a sender CLI is run directly (variable)" $G_ONE m_g15_cli
m_g15_cli_file() { append_line scripts/daily-status.sh "bash \"\$SCRIPT_DIR/noti""fy.sh\" high t b"; }
mutant "g15 the old sender script is run directly" $G_ONE m_g15_cli_file
m_g15_env_fyd() { append_line scripts/vps-bootstrap.sh "FY""D_${NT}=/x/y.sh"; }
mutant "g15 the delegate env (FYD_) is written" $G_ONE m_g15_env_fyd
m_g15_env_watch() { append_line scripts/external-watch.sh 'x="${WATCH_'"${NT}"':-}"'; }
mutant "g15 the delegate env (WATCH_) is read" $G_ONE m_g15_env_watch
m_g15_env_bare() { append_line scripts/daily-status.sh "${NT}=/x/y.sh"; }
mutant "g15 the bare delegate name is written" $G_ONE m_g15_env_bare
m_g15_env_test() { append_line tests/lib/notify-fakes.sh "export ANCH""OR_${NT}=/x/y.sh"; }
mutant "g15 the delegate env in a test helper (the fakes count too)" $G_ONE m_g15_env_test
m_g15_args_two() { replace_text scripts/lib/side-effects.sh '[ "$#" -ne 3 ]' '[ "$#" -gt 3 ]'; }
mutant "g15 two arguments are accepted (usage check loosened)" $G_ONE m_g15_args_two
m_g15_args_four() { replace_text scripts/lib/side-effects.sh '[ "$#" -ne 3 ]' '[ "$#" -lt 3 ]'; }
mutant "g15 four arguments are accepted (usage check loosened)" $G_ONE m_g15_args_four
m_g15_pair_dropped() { drop_line $ALLOW_ONE 'a flag before the priority (4 arguments) rejected'; }
mutant "g15 a pair of the list is gone" $G_ONE m_g15_pair_dropped
m_g15_pair_stale() { printf 'env\tscripts/daily-status.sh\t%s\n' "a line that exists nowhere" >> "$D/$ALLOW_ONE"; }
mutant "g15 an old pair that hits nothing" $G_ONE m_g15_pair_stale
m_g15_pair_wrong_check() { printf 'cli\ttests/deploy/test-host-rsync-excludes.sh\t%s\n' "FY""D_${NT}=" >> "$D/$ALLOW_ONE"; drop_line $ALLOW_ONE "$(printf 'env\ttests/deploy/test-host-rsync-excludes.sh')"; }
mutant "g15 a pair under the wrong check id does not allow the hit" $G_ONE m_g15_pair_wrong_check
m_g15_list_empty() { : > "$D/$ALLOW_ONE"; }
mutant "g15 the allow list is emptied" $G_ONE m_g15_list_empty

# the one call shape: a closed form, so a wrapper that hands everything on, $*, a quoted dash word, a bad priority word, a missing title all fail
m_g15_wrap_all() { append_line scripts/check-anomalies.sh "send_it() {"; append_line scripts/check-anomalies.sh "  ${FN} \"\$@\""; append_line scripts/check-anomalies.sh "}"; }
mutant "g15 a wrapper hands everything on: send_it() { fn \"\$@\"; } (3 lines)" $G_ONE m_g15_wrap_all
m_g15_wrap_star() { append_line scripts/check-anomalies.sh "send_it() { ${FN} \$*; }"; }
mutant "g15 a wrapper hands everything on with \$*" $G_ONE m_g15_wrap_star
m_g15_quoted_flag() { append_line scripts/check-anomalies.sh "${FN} \"--strict\" high t"; }
mutant "g15 a dash word in quotes before the priority" $G_ONE m_g15_quoted_flag
m_g15_bad_prio() { append_line scripts/check-anomalies.sh "${FN} hig t b"; }
mutant "g15 a priority that is not one of the five words" $G_ONE m_g15_bad_prio
m_g15_no_title() { append_line scripts/check-anomalies.sh "${FN} high"; }
mutant "g15 a call with no title" $G_ONE m_g15_no_title
m_g15_second_on_line() { append_line scripts/check-anomalies.sh "${FN} high t b; ${FN} \"\$@\""; }
mutant "g15 a good call and a wrapper call on one line" $G_ONE m_g15_second_on_line
m_g15_in_bash_c() { append_line scripts/check-anomalies.sh "bash -c '${FN} \"\$@\"' _ high t b"; }
mutant "g15 a wrapper call inside a bash -c text" $G_ONE m_g15_in_bash_c
# review 6: every word of the call is checked, not only the first two (a whole hand-on in the title or body place, a continued name line)
m_g15_a10() { append_line scripts/check-anomalies.sh "f() { ${FN} \"\$prio\" \"\$@\"; }"; }
mutant "g15 A10 a wrapper with a priority variable and \"\$@\"" $G_ONE m_g15_a10
m_g15_a12() { append_line scripts/check-anomalies.sh "  ${FN}\\"; append_line scripts/check-anomalies.sh "   \"\$@\""; }
mutant "g15 A12 the name continued on the next line with \"\$@\"" $G_ONE m_g15_a12
m_g15_a13() { append_line scripts/check-anomalies.sh "${FN} high \"\$@\""; }
mutant "g15 A13 a priority word and \"\$@\"" $G_ONE m_g15_a13
m_g15_a14() { append_line scripts/check-anomalies.sh "${FN} \"\$prio\" \"\$@\""; }
mutant "g15 A14 a priority variable and \"\$@\"" $G_ONE m_g15_a14
m_g15_a15() { append_line scripts/check-anomalies.sh "${FN} high \$*"; }
mutant "g15 A15 a priority word and \$*" $G_ONE m_g15_a15
m_g15_a16() { append_line scripts/check-anomalies.sh "${FN} \"\$p\" \"\$*\""; }
mutant "g15 A16 a priority variable and \"\$*\"" $G_ONE m_g15_a16
m_g15_wrapper_pair_dropped() { drop_line $ALLOW_ONE 'notify() { '"${FN}"' "$@" 2> "$ERR"; RC=$?; }'; }
mutant "g15 the pair of the one test wrapper is gone" $G_ONE m_g15_wrapper_pair_dropped
m_g15_unknown_id() { printf 'evn\ttests/x/never.sh\t%s\n' "nothing here at all" >> "$D/$ALLOW_ONE"; }
mutant "g15 a pair with an id that no check has (a typo)" $G_ONE m_g15_unknown_id

# ==== hygiene ===========================================================================================================
m_hy_ai_key() { append_line scripts/lib/notify-put.sh 'k=${ANTHROPIC_API_KEY:-}'; }
mutant "hygiene an AI API key read in a lib" $G_HYG m_hy_ai_key
m_hy_ai_host() { append_line scripts/notify-flush.sh 'curl -s https://api.openai.com/v1/chat/completions -d x'; }
mutant "hygiene an AI API host in the flush" $G_HYG m_hy_ai_host
m_hy_ai_cli() { append_line scripts/notify-report.sh 'claude -p "summarize"'; }
mutant "hygiene an AI CLI in the report" $G_HYG m_hy_ai_cli
m_hy_ai_installer() { append_line scripts/install-notify-route.sh 'ollama run x'; }
mutant "hygiene an AI CLI in the installer" $G_HYG m_hy_ai_installer
m_hy_token() { append_line scripts/lib/notify-spool.sh "tok=$(printf 'B%.0s' $(seq 1 43))"; }
mutant "hygiene a token-shaped literal in a lib" $G_HYG m_hy_token
m_hy_token_test() { append_line tests/notify-lib/test-notify-put.sh "# $(printf 'C%.0s' $(seq 1 43))"; }
mutant "hygiene a token-shaped literal in a route test" $G_HYG m_hy_token_test
m_hy_path() { append_line scripts/notify-report.sh 'cat "/etc/some-file"'; }
mutant "hygiene a path string outside a definition line" $G_HYG m_hy_path
m_hy_path_rel() { append_line scripts/lib/notify-send.sh 'cat "./some-file"'; }
mutant "hygiene a relative path string outside a definition line" $G_HYG m_hy_path_rel
m_hy_part_gone() { rm -f "$D/scripts/notify-report.sh"; }
mutant "hygiene a part of the route is missing" $G_HYG m_hy_part_gone
m_hy_patterns() { replace_text tests/notify-route-gates/fixtures/no-ai.patterns.json '"version": 1' '"version": 2'; }
mutant "hygiene the pattern list changed (fingerprint)" $G_HYG m_hy_patterns
m_hy_patterns_gone() { rm -f "$D/tests/notify-route-gates/fixtures/no-ai.patterns.json"; }
mutant "hygiene the pattern list is missing" $G_HYG m_hy_patterns_gone
m_hy_nojq() { make_path_without jq; }
mutant "hygiene jq is not installed (the gate cannot run)" $G_HYG m_hy_nojq

# ==== web host end to end ===============================================================================================
m_e2e_exit6() { replace_text scripts/external-watch.sh '[ "$FYD_NOTIFY_LOST_COUNT" -gt 0 ] && exit 6' '[ "$FYD_NOTIFY_LOST_COUNT" -gt 0 ] && exit 0'; }
mutant "e2e the watch ends 0 when a notice is lost" $G_E2E m_e2e_exit6
m_e2e_nosend() { replace_text scripts/lib/side-effects.sh 'notify_send "$@" || rc=$?' 'true'; }
mutant "e2e fyd_notify does not send" $G_E2E m_e2e_nosend
m_e2e_flush() { replace_text scripts/notify-flush.sh 'set -u' 'set -u; exit 0'; }
mutant "e2e the flush does nothing" $G_E2E m_e2e_flush
m_e2e_list() { replace_text scripts/install-web-host-external-watch.sh "ROUTE_FILES='external-watch.sh notify-flush.sh lib/side-effects.sh lib/notify-config.sh lib/notify-text.sh lib/notify-put.sh lib/notify-spool.sh lib/notify-send.sh'" "ROUTE_FILES='external-watch.sh notify-flush.sh lib/side-effects.sh lib/notify-config.sh lib/notify-text.sh lib/notify-put.sh lib/notify-spool.sh'"; }
mutant "e2e the installer leaves one lib out of bin/" $G_E2E m_e2e_list
m_e2e_spool() { replace_text scripts/lib/notify-spool.sh '[ -n "$dir" ] && [ -d "$dir" ] && [ ! -L "$dir" ]' '[ -n "$dir" ] && { [ -d "$dir" ] || mkdir -p "$dir"; } && [ ! -L "$dir" ]'; }
mutant "e2e a missing spool dir is made on the web host (the lost case is hidden)" $G_E2E m_e2e_spool
m_e2e_nojq() { make_path_without jq; }
mutant "e2e jq is not installed (the gate cannot run)" $G_E2E m_e2e_nojq

echo "---"
echo "mutants: total=$MUTANT_INDEX killed=$KILLED survived=$SURVIVED unchanged=$NOOP"
[ "$SURVIVED" -eq 0 ] && [ "$NOOP" -eq 0 ] && [ "$KILLED" -eq "$MUTANT_INDEX" ]
