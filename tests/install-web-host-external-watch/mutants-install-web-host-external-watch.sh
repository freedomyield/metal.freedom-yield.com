#!/usr/bin/env bash
# shellcheck disable=SC2016  # the mutant texts are literal on purpose
# tests/install-web-host-external-watch/mutants-install-web-host-external-watch.sh — mutation net for
# scripts/install-web-host-external-watch.sh (tier 2).
# What: copies the installer (with links to the real route files) to a temp tree, breaks ONE literal piece of the
#   copy per mutant, runs tests/install-web-host-external-watch/test-install-web-host-external-watch.sh against that
#   copy (INSTALLER_UNDER_TEST); every mutant must make it FAIL (killed).
# Gate: run by hand before merging, ALWAYS inside safe-run (constitution 6 #23):
#   /Users/admin/htdocs/00_INFRA_TOOLS/safe-run/bin/safe-run --write <this worktree> -- bash tests/install-web-host-external-watch/mutants-install-web-host-external-watch.sh
# Not in the pre-push suite: the name is not test-*.sh so tests/run-all-tests.sh skips it.
# CHAIN: none.
# PRIME_DIRECTIVE: safe. Edits only temp copies; the real scripts are never written.
# PASS = the unmutated copy passes the test, every replacement really changed its copy, and every mutant is killed.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
INSTALLER_SRC="$REPO_ROOT/scripts/install-web-host-external-watch.sh"
TEST="$REPO_ROOT/tests/install-web-host-external-watch/test-install-web-host-external-watch.sh"
. "$REPO_ROOT/tests/lib/tmpdir-guard.sh"
WORK="$(tg_make_tmpdir install-web-watch-mutants)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'chmod -R u+rwx "$WORK" 2>/dev/null; tg_remove_tmpdir "$WORK"' EXIT

MUTANT_INDEX=0
SURVIVED=0
NOOP=0
KILLED=0

# make_copy <dir> — the installer (a real copy) beside links to the real route files it reads from its own tree.
make_copy() {
  mkdir -p "$1/scripts"
  cp "$INSTALLER_SRC" "$1/scripts/install-web-host-external-watch.sh"
  ln -s "$REPO_ROOT/scripts/lib" "$1/scripts/lib"
  ln -s "$REPO_ROOT/scripts/external-watch.sh" "$1/scripts/external-watch.sh"
  ln -s "$REPO_ROOT/scripts/notify-flush.sh" "$1/scripts/notify-flush.sh"
}

# mutant <name> <old text> <new text> — replaces the first literal <old text> in the copy and starts the test on it in the
# background (at most MUTANT_JOBS at once; each run has its own temp tree). settle() reads the results.
MUTANT_JOBS=4
MUTANT_NAMES=()
mutant() {
  local name="$1" old="$2" new="$3" dir
  MUTANT_INDEX=$((MUTANT_INDEX + 1))
  MUTANT_NAMES[$MUTANT_INDEX]="$name"
  dir="$WORK/m$MUTANT_INDEX"
  make_copy "$dir"
  MUT_OLD="$old" MUT_NEW="$new" perl -0777 -i -pe 'BEGIN { $o = $ENV{MUT_OLD}; $n = $ENV{MUT_NEW}; } s/\Q$o\E/$n/' "$dir/scripts/install-web-host-external-watch.sh"
  if cmp -s "$INSTALLER_SRC" "$dir/scripts/install-web-host-external-watch.sh"; then
    echo noop > "$WORK/result-$MUTANT_INDEX"
  else
    ( if INSTALLER_UNDER_TEST="$dir/scripts/install-web-host-external-watch.sh" bash "$TEST" > "$WORK/log-$MUTANT_INDEX" 2>&1; then echo survived; else echo killed; fi > "$WORK/result-$MUTANT_INDEX" ) &
  fi
  if [ $((MUTANT_INDEX % MUTANT_JOBS)) -eq 0 ]; then wait; fi
}

# settle — waits for the last runs, then prints one line per mutant in order.
settle() {
  local i res
  wait
  i=1
  while [ "$i" -le "$MUTANT_INDEX" ]; do
    res="$(cat "$WORK/result-$i")"
    case "$res" in
      noop) echo "FAIL - mutant [${MUTANT_NAMES[$i]}]: the replacement did not change the copy (net would be empty)"; NOOP=$((NOOP + 1)) ;;
      survived) echo "FAIL - mutant [${MUTANT_NAMES[$i]}] SURVIVED (the test passed)"; SURVIVED=$((SURVIVED + 1)) ;;
      *) echo "ok   - mutant [${MUTANT_NAMES[$i]}] killed by: $(grep '^FAIL' "$WORK/log-$i" | head -n 1 | cut -c1-110)"; KILLED=$((KILLED + 1)) ;;
    esac
    i=$((i + 1))
  done
}

# the unmutated copy must pass first, otherwise "killed" means nothing
make_copy "$WORK/base"
if ! INSTALLER_UNDER_TEST="$WORK/base/scripts/install-web-host-external-watch.sh" bash "$TEST" > "$WORK/log-base" 2>&1; then
  echo "FAIL - baseline: the unmutated copy fails the test"
  grep '^FAIL' "$WORK/log-base" | head -n 5
  exit 1
fi
echo "ok   - baseline passes"

# ---- the crontab: the lines outside the block stay the same
mutant "k1 a co-tenant line outside the block is lost (the first line is dropped)" \
  'cat "$TMP/before" > "$TMP/new"' 'tail -n +2 "$TMP/before" > "$TMP/new"'

# ---- the files placed
mutant "f1 one lib is forgotten (notify-spool.sh is not in the list)" \
  ' lib/notify-spool.sh lib/notify-send.sh' ' lib/notify-send.sh'
mutant "f2 the flush script is forgotten" \
  'external-watch.sh notify-flush.sh lib/side-effects.sh' 'external-watch.sh lib/side-effects.sh'
mutant "f3 a lib is written world readable (600 becomes 644)" \
  'route_file_mode() { case "$1" in lib/*) echo 600 ;;' 'route_file_mode() { case "$1" in lib/*) echo 644 ;;'

# ---- the config before the scripts
mutant "o1 etc/watch.env is written after the scripts" \
  'plan_file etc/watch.env "$TMP/watch.env"
for rel in $ROUTE_FILES; do plan_file "bin/$rel" "$TMP/$rel"; done' 'for rel in $ROUTE_FILES; do plan_file "bin/$rel" "$TMP/$rel"; done
plan_file etc/watch.env "$TMP/watch.env"'
mutant "o2 the keys of an older install are carried over into the new watch.env" \
  '} > "$TMP/watch.env"' '} > "$TMP/watch.env"; as_account cat "$W/etc/watch.env" 2>/dev/null | grep -E "^[A-Z_]*(FILE|NOTIFY|LIVE)=" >> "$TMP/watch.env" || true'

# ---- the cron block
mutant "c1 the flush line is not armed" \
  'printf '"'"'%s\n'"'"' "$BEGIN_MARK" "$WATCH_CRON_LINE" "$FLUSH_CRON_LINE" "$END_MARK"' 'printf '"'"'%s\n'"'"' "$BEGIN_MARK" "$WATCH_CRON_LINE" "$END_MARK"'
mutant "c2 the cron lines lose FY_LIVE=1" \
  'CRON_ENV="FY_LIVE=1 FYD_NOTIFY_CONF_DIR' 'CRON_ENV="FYD_NOTIFY_CONF_DIR'

# ---- the self-test is never live and carries the cron's place env
mutant "s1 the self-test runs LIVE" \
  '	FYD_NOTIFY_CONF_DIR="$W/$CONF_REL" FYD_NOTIFY_SPOOL_DIR="$W/$SPOOL_REL" \' '	FY_LIVE=1 FYD_NOTIFY_CONF_DIR="$W/$CONF_REL" FYD_NOTIFY_SPOOL_DIR="$W/$SPOOL_REL" \'
mutant "s2 the self-test does not get the place env" \
  '	FYD_NOTIFY_CONF_DIR="$W/$CONF_REL" FYD_NOTIFY_SPOOL_DIR="$W/$SPOOL_REL" \' '	\'

# ---- the spool dir
mutant "p1 the spool dir is made world readable" \
  'as_account chmod "$FYD_NOTIFY_SPOOL_DIR_MODE_WEB_HOST" "$W/$SPOOL_REL"' 'as_account chmod 755 "$W/$SPOOL_REL"'
mutant "p2 a symlink at the spool path is followed" \
  'for rel in "" /etc /bin /bin/lib /state "/$SPOOL_REL"; do' 'for rel in "" /etc /bin /bin/lib /state; do'

# ---- nothing of the old route is written
mutant "n1 an extra key (with the old word) is written into watch.env" \
  '	echo "VALIDATOR_JSON=$VJSON"' '	echo "VALIDATOR_JSON=$VJSON"; echo "OLD_TOPIC=x"'
mutant "n2 the removed --copy-topic flag is accepted again" \
  '		--relay-secrets) SECRETS_ONLY=1 ;;' '		--relay-secrets) SECRETS_ONLY=1 ;;
		--copy-topic) ;;'

# ---- the secrets
mutant "r1 the group is read from the home, not from the watch dir" \
  "RS_GID=\"\$(stat -c '%g' \"\$W\" 2>/dev/null || stat -f '%g' \"\$W\" 2>/dev/null || true)\"" "RS_GID=\"\$(stat -c '%g' \"\$ACCT_HOME\" 2>/dev/null || stat -f '%g' \"\$ACCT_HOME\" 2>/dev/null || true)\""
mutant "r2 a watch dir in group 0 is accepted" \
  ' || [ "$RS_GID" = 0 ]; then' '; then'
mutant "r3 root chowns through the path, not the open descriptor" \
  'chown "0:$RS_GID" "/dev/fd/$fd" || rs_stop "chown failed"' 'chown "0:$RS_GID" "$RD" || rs_stop "chown failed"'
mutant "r4 a malformed token is accepted" \
  '[[ "$RS_TOKEN" =~ $FYD_NOTIFY_TOKEN_PATTERN ]] || { echo "ERROR (4): line 1 is not a valid token — nothing written" >&2; exit 4; }' ':'
mutant "r5 the file-type question (stat -c %F) is asked in the host's language, not in C" \
  "{ LC_ALL=C stat \$follow -c '%F|" "{ stat \$follow -c '%F|"
mutant "r6 the crontab is read in the host's language, so its no-crontab answer is not recognised" \
  'if LC_ALL=C crontab -u "$ACCT" -l' 'if crontab -u "$ACCT" -l'

settle
echo
echo "mutants: killed=$KILLED survived=$SURVIVED unchanged=$NOOP total=$MUTANT_INDEX"
if [ "$SURVIVED" -eq 0 ] && [ "$NOOP" -eq 0 ]; then
  echo "PASS - every mutant was killed"
  exit 0
fi
echo "FAIL - the net has holes"
exit 1
