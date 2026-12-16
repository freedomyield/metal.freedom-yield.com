#!/usr/bin/env bash
# shellcheck disable=SC2016  # the mutant texts are literal on purpose
# tests/notify-send/mutants-notify-send.sh — mutation net for the spool, the send, fyd_notify, notify-flush.sh and notify-report.sh (tier 2).
# What: copies the scripts of the route to a temp dir, breaks ONE literal piece of one copy per mutant, runs the four tests of
#   tests/notify-send/ against that copy (NOTIFY_SCRIPTS_UNDER_TEST); every mutant must make at least one test FAIL (killed).
#   The tests run in the order report, spool, send, flush and the first test that fails ends the mutant (it is killed).
# Gate: run by hand before merging, ALWAYS inside safe-run (constitution 6 #23):
#   /Users/admin/htdocs/00_INFRA_TOOLS/safe-run/bin/safe-run --write <this worktree> -- bash tests/notify-send/mutants-notify-send.sh
# Not in the pre-push suite: the name is not test-*.sh so tests/run-all-tests.sh skips it.
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. Edits only temp copies; the real scripts are never written.
# PASS = the unmutated copy passes all four tests, every replacement really changed its copy, and every mutant is killed.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SRC="$REPO_ROOT/scripts"
TEST_DIR="$REPO_ROOT/tests/notify-send"
. "$REPO_ROOT/tests/lib/tmpdir-guard.sh"
WORK="$(tg_make_tmpdir notify-send-mutants)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'chmod -R u+rwx "$WORK" 2>/dev/null; tg_remove_tmpdir "$WORK"' EXIT
NL=$'\n'
TAB=$'\t'

MUTANT_INDEX=0
SURVIVED=0
NOOP=0
KILLED=0
LIB_FILES="side-effects notify-config notify-text notify-put notify-spool notify-send"

# copy_tree <dir> — the scripts of the route, in the same shape as scripts/
copy_tree() {
  mkdir -p "$1/lib"
  local lib
  for lib in $LIB_FILES; do cp "$SRC/lib/$lib.sh" "$1/lib/$lib.sh"; done
  cp "$SRC/notify-flush.sh" "$SRC/notify-report.sh" "$1/"
}

# run_tests <scripts dir> <log prefix> — the names of the first test that fails (empty when all pass); with ALL=1 every failing test.
run_tests() {
  local dir="$1" prefix="$2" failed='' name
  for name in report spool send flush; do
    if ! NOTIFY_SCRIPTS_UNDER_TEST="$dir" bash "$TEST_DIR/test-notify-$name.sh" > "$prefix-$name.log" 2>&1; then
      failed="$failed $name"
      [ "${ALL:-0}" = 1 ] || break
    fi
  done
  printf '%s' "${failed# }"
}

# mutant <name> <file relative to scripts/> <old text> <new text> — replaces the first literal <old text> in that copy.
mutant() {
  local name="$1" file="$2" old="$3" new="$4" dir failed
  MUTANT_INDEX=$((MUTANT_INDEX + 1))
  dir="$WORK/m$MUTANT_INDEX"
  copy_tree "$dir"
  MUT_OLD="$old" MUT_NEW="$new" perl -0777 -i -pe 'BEGIN { $o = $ENV{MUT_OLD}; $n = $ENV{MUT_NEW}; } s/\Q$o\E/$n/' "$dir/$file"
  if cmp -s "$SRC/$file" "$dir/$file"; then
    echo "FAIL - mutant [$name]: the replacement did not change the copy (net would be empty)"
    NOOP=$((NOOP + 1))
    return
  fi
  failed="$(run_tests "$dir" "$WORK/log-$MUTANT_INDEX")"
  if [ -z "$failed" ]; then
    echo "FAIL - mutant [$name] SURVIVED (all four tests passed)"
    SURVIVED=$((SURVIVED + 1))
  else
    echo "ok   - mutant [$name] killed by: $failed"
    KILLED=$((KILLED + 1))
  fi
}

# the unmutated copy must pass first, otherwise "killed" means nothing
copy_tree "$WORK/base"
base_failed="$(ALL=1 run_tests "$WORK/base" "$WORK/log-base")"
if [ -n "$base_failed" ]; then
  echo "FAIL - baseline: the unmutated scripts fail: $base_failed"
  exit 1
fi
echo "ok   - baseline passes"

SEND=lib/notify-send.sh
SPOOL=lib/notify-spool.sh
SIDE=lib/side-effects.sh

# ---- the eleven the supervisor named (spec 11: properties 2, 3, 4, 5, 6, 7, 11, 12, 13)
mutant "n01 a 503 is dropped instead of kept (property 2)" "$SEND" \
  'notify_send_keep() {' "notify_send_keep() {${NL}  if [ \"\$4\" = http_503 ]; then return 0; fi"
mutant "n02 'cannot be kept' answers 0 instead of 2 (property 3)" "$SEND" \
  '  return 2' '  return 0'
mutant "n03 a failed resend is deleted anyway (property 4)" "$SPOOL" \
  '  notify_spool__record_failure "$path" "$word"' "  notify_spool__record_failure \"\$path\" \"\$word\"${NL}  rm -f \"\$path\""
mutant "n04 a 503 does not stop the flush (property 4)" "$SPOOL" \
  "  notify_log_line spooled \"\$word\"${NL}  return 1" "  notify_log_line spooled \"\$word\"${NL}  return 0"
mutant "n05 a 400 stops the flush (property 4)" "$SPOOL" \
  "&& notify_log_line dropped \"rejected_\$word\"${NL}    return 0" "&& notify_log_line dropped \"rejected_\$word\"${NL}    return 1"
mutant "n06 the repeat key has the footer in it (property 5)" "$SEND" \
  'if notify_spool_store "$1" "$2" "$3" "$4"; then' 'if notify_spool_store "$1" "$2" "$3$(notify_text_uptime_footer "$NOTIFY_SEND_REPO_ROOT")" "$4"; then'
mutant "n07 the 'may be a duplicate' mark is never set (property 6)" "$SPOOL" \
  '  if notify_put_is_ambiguous "$word"; then maybe=true; fi' '  :'
mutant "n08 the backlog line is not added (property 7)" "$SEND" \
  "notify_send_try_put \"\$priority\" \"\$title\" \"\$body\" '' \"\$note\"" "notify_send_try_put \"\$priority\" \"\$title\" \"\$body\" '' ''"
mutant "n09 the age limit is not checked (property 11)" "$SPOOL" \
  '    [ "$((now - epoch))" -gt "$limit" ] || continue' '    continue'
mutant "n10 the lock is not looked at (property 12)" "$SPOOL" \
  '  if mkdir "$lock" 2>/dev/null; then return 0; fi' '  return 0'
mutant "n11 a dry run keeps the notice (property 13)" "$SIDE" \
  '		fyd_dry_note "notify prio=' "		notify_spool_store \"\$1\" \"\$2\" \"\$3\" http_503${NL}${TAB}${TAB}fyd_dry_note \"notify prio="

# ---- more of the same properties
mutant "n12 a stale lock is never taken over (property 12)" "$SPOOL" \
  '-gt "$FYD_NOTIFY_FLUSH_LOCK_STALE_SECONDS" ]' '-gt 999999 ]'
mutant "n13 the flush limit is not applied" "$SPOOL" \
  '    [ "$NOTIFY_SPOOL_FLUSHED" -lt "$1" ] || break' '    :'
mutant "n14 the flush never gives the lock back" "$SPOOL" \
  '  rmdir "$(notify_spool_dir)/$FYD_NOTIFY_FLUSH_LOCK_NAME" 2>/dev/null || true' '  :'
mutant "n15 the 500 limit is one too many (property 3)" "$SPOOL" \
  '  if [ "$(notify_spool_count)" -ge "$FYD_NOTIFY_SPOOL_MAX_FILES" ]; then' '  if [ "$(notify_spool_count)" -gt "$FYD_NOTIFY_SPOOL_MAX_FILES" ]; then'
mutant "n16 a refused item is not counted as dropped" "$SPOOL" \
  "    notify_spool_bump_dropped 1${NL}    return 1" '    return 1'
mutant "n17 a link as the spool dir is accepted (property 3)" "$SPOOL" \
  ' && [ ! -L "$dir" ] && [ -w "$dir" ]' ' && [ -w "$dir" ]'
mutant "n18 a broken item is deleted, not moved to corrupt/ (property 4)" "$SPOOL" \
  'notify_spool__move_aside "$path" "$NOTIFY_SPOOL_CORRUPT_DIR_NAME" &&' 'rm -f "$path" &&'
mutant "n19 items are not checked before they are sent (property 4)" "$SPOOL" \
  '  if ! notify_spool_item_is_valid "$path"; then' '  if false; then'
mutant "n20 the dropped count is not reset after a 204 (property 7)" "$SEND" \
  'if [ "$(notify_spool_dropped_count)" -ge 1 ]; then notify_spool_reset_dropped; fi' ':'
mutant "n21 no resend after a 204 (property 7)" "$SEND" \
  'notify_spool_flush "$FYD_NOTIFY_INLINE_FLUSH_MAX" notify_send_spooled_file >/dev/null' ':'
mutant "n22 the late line is not added to a resent notice (property 7)" "$SEND" \
  "\"\${title%x}\" \"\${body%x}\" \"\$late\" ''" "\"\${title%x}\" \"\${body%x}\" '' ''"
mutant "n23 the 'x' of the exact-text trick leaks into the resent body" "$SEND" \
  '"${body%x}"' '"${body}"'
mutant "n24 a kept notice is not counted as sent" "$SIDE" \
  '		FYD_NOTIFY_SENT_COUNT=$((${FYD_NOTIFY_SENT_COUNT:-0} + 1))' '		:'
mutant "n25 an rc 2 is not counted as lost" "$SIDE" \
  "	else${NL}		FYD_NOTIFY_LOST_COUNT=\$((\${FYD_NOTIFY_LOST_COUNT:-0} + 1))" "	else${NL}		:"
mutant "n26 wrong argument count answers 0, not 64" "$SIDE" \
  "(exactly 3 arguments, no flags; got \$#)\"${NL}${TAB}${TAB}return \"\$FYD_USAGE_RC\"" "(exactly 3 arguments, no flags; got \$#)\"${NL}${TAB}${TAB}return 0"
mutant "n27 four arguments are accepted" "$SIDE" \
  'if [ "$#" -ne 3 ]; then' 'if [ "$#" -lt 3 ]; then'
mutant "n28 a missing lib answers 0 (the notice is lost silently)" "$SIDE" \
  "		fyd__notify_log_lost no_lib${NL}		FYD_NOTIFY_LOST_COUNT=\$((\${FYD_NOTIFY_LOST_COUNT:-0} + 1))${NL}		return 2" "		fyd__notify_log_lost no_lib${NL}		FYD_NOTIFY_LOST_COUNT=\$((\${FYD_NOTIFY_LOST_COUNT:-0} + 1))${NL}		return 0"
mutant "n29 notify-flush.sh flushes in a dry run (property 13)" notify-flush.sh \
  'if ! fyd_is_live; then' 'if false; then'
mutant "n30 notify-flush.sh takes arguments" notify-flush.sh \
  'if [ "$#" -ne 0 ]; then' 'if false; then'
mutant "n31 the one entry for sending again does not drop the expired (property 11; review-1 type A)" "$SPOOL" \
  "  notify_spool_drop_expired${NL}  notify_spool__flush_locked" '  notify_spool__flush_locked'
mutant "n32 notify-flush.sh sends more than the cron limit" notify-flush.sh \
  'notify_spool_flush "$FYD_NOTIFY_CRON_FLUSH_MAX"' 'notify_spool_flush 500'
mutant "n33 notify-report.sh writes into the spool" notify-report.sh \
  '	echo "溜めの件数: $(notify_spool_count)"' "	: > \"\$(notify_spool_dir)/.report-mark\"${NL}	echo \"溜めの件数: \$(notify_spool_count)\""
mutant "n34 the setgid dir gets the web host umask (mode)" "$SPOOL" \
  '  if notify_spool_is_setgid; then printf' '  if false; then printf'
mutant "n45 a moved-aside item's sub dir ignores the spool's umask" "$SPOOL" \
  '(umask "$(notify_spool_umask_value)" && mkdir -p "$target") 2>/dev/null' 'mkdir -p "$target" 2>/dev/null'
mutant "n35 an unknown priority is not noted" "$SEND" \
  'if [ "$priority" != "$1" ]; then notify_log_line put priority_defaulted; fi' ':'
mutant "n36 the oldest time is the newest item's" "$SPOOL" \
  'path="$(notify_spool_list | head -n 1)"' 'path="$(notify_spool_list | tail -n 1)"'
mutant "n37 the log line carries the body" "$SEND" \
  '    notify_log_line spooled "$4"' '    notify_log_line spooled "$4" "$3"'
mutant "n38 a repeat does not raise repeat_count (property 5)" "$SPOOL" \
  '.repeat_count += 1 | .attempts += 1' '.repeat_count += 0 | .attempts += 1'
mutant "n39 maybe_delivered is not sticky on a repeat (property 6)" "$SPOOL" \
  '.maybe_delivered = (.maybe_delivered or (env.NOTIFY_SPOOL_ENV_MAYBE == "true"))' '.maybe_delivered = (env.NOTIFY_SPOOL_ENV_MAYBE == "true")'
mutant "n40 an unsafe word is kept as it is" "$SPOOL" \
  '  [[ "$word" =~ $NOTIFY_SPOOL_WORD_PATTERN ]] || word="$NOTIFY_SPOOL_UNKNOWN_WORD"' '  :'
mutant "n41 a failed resend is not recorded (attempts, last_failure)" "$SPOOL" \
  '  notify_spool__record_failure "$path" "$word"' '  :'
mutant "n42 a no_spool_dir is reported as spool_full" "$SEND" \
  '    notify_log_line lost no_spool_dir' '    notify_log_line lost spool_full'
mutant "n43 an item is sent while the lock is not held (no lock for the cron run)" "$SPOOL" \
  '|| ! notify_spool_take_lock; then' '|| false; then'
mutant "n44 the dropped count is reset by a failed notice too" "$SEND" \
  "    return 0${NL}  fi${NL}  notify_send_keep" "    return 0${NL}  fi${NL}  notify_spool_reset_dropped${NL}  notify_send_keep"
mutant "n46 the moved-aside count is not on the next notice (review-1 type B)" "$SEND" \
  '"$(notify_spool_aside_count)"' '0'
mutant "n47 corrupt/ is not in the moved-aside count (review-1 type B)" "$SPOOL" \
  ' + $(notify_spool_count_dir "$NOTIFY_SPOOL_CORRUPT_DIR_NAME")' ''
mutant "n48 rejected/ is not in the moved-aside count (review-1 type B)" "$SPOOL" \
  '$(notify_spool_count_dir "$NOTIFY_SPOOL_REJECTED_DIR_NAME") + ' ''

echo "mutants: total=$MUTANT_INDEX killed=$KILLED survived=$SURVIVED noop=$NOOP"
[ "$SURVIVED" -eq 0 ] && [ "$NOOP" -eq 0 ]
