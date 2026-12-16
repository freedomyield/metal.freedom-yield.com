#!/usr/bin/env bash
# shellcheck disable=SC2016  # the mutant texts are literal on purpose
# tests/notify-callers/mutants-state-only-after-notify.sh — mutation net for property 16 (tier 2).
# What: copies the four state-advancing callers and scripts/lib/ to a temp dir, breaks ONE literal piece of one
#   copy per mutant, runs tests/notify-callers/test-state-only-after-notify.sh against that copy
#   (NOTIFY_CALLERS_SRC); every mutant must make it FAIL (killed).
# Gate: run by hand before merging, ALWAYS inside safe-run (constitution 6 #23):
#   /Users/admin/htdocs/00_INFRA_TOOLS/safe-run/bin/safe-run --write <this worktree> -- bash tests/notify-callers/mutants-state-only-after-notify.sh
# Not in the pre-push suite: the name is not test-*.sh so tests/run-all-tests.sh skips it.
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. Edits only temp copies; the real scripts are never written.
# PASS = the unmutated copy passes, every replacement really changed its copy, and every mutant is killed.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
. "$REPO_ROOT/tests/lib/tmpdir-guard.sh"
TEST="$REPO_ROOT/tests/notify-callers/test-state-only-after-notify.sh"
CALLERS='check-anomalies.sh check-watch-validators.sh external-watch.sh notify-anchor-transition.sh'
WORK="$(tg_make_tmpdir notify-callers-mutants "${TMPDIR:-/tmp}")" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'chmod -R u+rwx "$WORK" 2>/dev/null; tg_remove_tmpdir "$WORK"' EXIT

INDEX=0
SURVIVED=0
NOOP=0
KILLED=0

# copy_src <dir> — the callers and the whole lib dir, unmodified.
copy_src() {
  local dir="$1" f
  mkdir -p "$dir/lib"
  cp -R "$REPO_ROOT/scripts/lib/." "$dir/lib/"
  for f in $CALLERS; do cp "$REPO_ROOT/scripts/$f" "$dir/$f"; done
}

# mutant <name> <caller> <old text> <new text> — replaces the one literal <old text> in that copy of <caller>.
mutant() {
  local name="$1" caller="$2" old="$3" new="$4" dir rc
  INDEX=$((INDEX + 1))
  dir="$WORK/m$INDEX"
  copy_src "$dir"
  if ! OLD="$old" NEW="$new" python3 -I - "$dir/$caller" <<'PY'
import os, sys
path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old, new = os.environ["OLD"], os.environ["NEW"]
if text.count(old) != 1:
    sys.exit(1)
open(path, "w", encoding="utf-8").write(text.replace(old, new))
PY
  then
    NOOP=$((NOOP + 1)); printf 'NOOP    %s (the old text is not in %s exactly once)\n' "$name" "$caller"; return
  fi
  rc=0
  NOTIFY_CALLERS_SRC="$dir" bash "$TEST" > "$WORK/m$INDEX.log" 2>&1 || rc=$?
  if [ "$rc" -ne 0 ]; then
    KILLED=$((KILLED + 1)); printf 'KILLED  %s (by: %s)\n' "$name" "$(grep '^FAIL' "$WORK/m$INDEX.log" | head -2 | cut -c1-110 | tr '\n' '|')"
  else
    SURVIVED=$((SURVIVED + 1)); printf 'SURVIVED %s\n' "$name"
  fi
}

# control: the unmutated copy must pass, or "killed" means nothing.
copy_src "$WORK/control"
if NOTIFY_CALLERS_SRC="$WORK/control" bash "$TEST" > "$WORK/control.log" 2>&1; then
  printf 'CONTROL ok (the unmutated copy passes)\n'
else
  printf 'CONTROL FAILED (the unmutated copy does not pass):\n'; grep '^FAIL' "$WORK/control.log" | head -5; exit 1
fi

mutant "check-anomalies: the if is gone, the metalgo state advances whatever the notice did" check-anomalies.sh \
  'if fyd_notify urgent "metalgo 停止" "$body"; then candidate_set '"'.metalgo'"' "\"$OBS_METALGO\""; fi' \
  'fyd_notify urgent "metalgo 停止" "$body"; candidate_set '"'.metalgo'"' "\"$OBS_METALGO\""'
mutant "check-anomalies: the end-of-run read of FYD_NOTIFY_LOST_COUNT is off (no rc 6)" check-anomalies.sh \
  'if [ "${FYD_NOTIFY_LOST_COUNT:-0}" -gt 0 ]; then' 'if false; then'
mutant "check-anomalies: fyd_notify runs in a subshell, so its counts are lost (no rc 6)" check-anomalies.sh \
  'if fyd_notify urgent "metalgo 停止" "$body"; then' 'if (fyd_notify urgent "metalgo 停止" "$body"); then'
mutant "check-watch-validators: a notice that could not be kept still counts as confirmed" check-watch-validators.sh \
  '      NOTIFY_CONFIRMED=0' '      NOTIFY_CONFIRMED=1'
mutant "check-watch-validators: the baseline is written whatever NOTIFY_CONFIRMED says" check-watch-validators.sh \
  'if [ "$DRY" = "0" ] && [ "$NOTIFY_CONFIRMED" = "1" ]; then' 'if [ "$DRY" = "0" ]; then'
mutant "external-watch: the check goes to alerting whatever the notice did" external-watch.sh \
  'if [ "$SAVE_BLOCKED" != "1" ] && fyd_notify "$prio" "$title" "$body" && fyd_is_live; then status=alerting; fi' \
  '[ "$SAVE_BLOCKED" != "1" ] && fyd_notify "$prio" "$title" "$body"; status=alerting'
mutant "external-watch: the end ignores FYD_NOTIFY_LOST_COUNT (no exit 6)" external-watch.sh \
  '[ "$FYD_NOTIFY_LOST_COUNT" -gt 0 ] && exit 6' ':'
mutant "external-watch: fyd_notify runs in a subshell, so its counts are lost (no exit 6)" external-watch.sh \
  '&& fyd_notify "$prio" "$title" "$body" &&' '&& ( fyd_notify "$prio" "$title" "$body" ) &&'
mutant "notify-anchor-transition: a notice that could not be kept no longer ends 5" notify-anchor-transition.sh \
  'fyd_notify high "$TITLE" "$MSG" || exit 5' 'fyd_notify high "$TITLE" "$MSG" || true'

printf '\nkilled=%s survived=%s noop=%s\n' "$KILLED" "$SURVIVED" "$NOOP"
if [ "$SURVIVED" -eq 0 ] && [ "$NOOP" -eq 0 ] && [ "$KILLED" -gt 0 ]; then
  echo 'RESULT: PASS'
  exit 0
fi
echo 'RESULT: FAIL'
exit 1
