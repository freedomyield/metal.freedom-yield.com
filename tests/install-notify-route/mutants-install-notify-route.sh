#!/usr/bin/env bash
# shellcheck disable=SC2016  # the mutant texts are literal on purpose
# tests/install-notify-route/mutants-install-notify-route.sh — mutation net for scripts/install-notify-route.sh (tier 2).
# What: copies the installer (with a link to the real lib dir) to a temp tree, breaks ONE literal piece of the copy per
#   mutant, runs tests/install-notify-route/test-install-notify-route.sh against that copy; every mutant must make it FAIL (killed).
# Gate: run by hand before merging, ALWAYS inside safe-run (constitution 6 #23):
#   /Users/admin/htdocs/00_INFRA_TOOLS/safe-run/bin/safe-run --write <this worktree> -- bash tests/install-notify-route/mutants-install-notify-route.sh
# Not in the pre-push suite: the name is not test-*.sh so tests/run-all-tests.sh skips it.
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. Edits only temp copies; the real scripts are never written.
# PASS = the unmutated copy passes the test, every replacement really changed its copy, and every mutant is killed.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tests/lib/tmpdir-guard.sh
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"   # before any HOME change: it protects the real HOME
INSTALLER_SRC="$REPO_ROOT/scripts/install-notify-route.sh"
TEST="$REPO_ROOT/tests/install-notify-route/test-install-notify-route.sh"
WORK="$(tg_make_tmpdir install-route-mutants)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'chmod -R u+rwx "$WORK" 2>/dev/null; tg_remove_tmpdir "$WORK"' EXIT

MUTANT_INDEX=0
SURVIVED=0
NOOP=0
KILLED=0

# make_copy <dir> — scripts/install-notify-route.sh (a real copy) beside scripts/lib (a link to the real lib dir).
make_copy() {
  mkdir -p "$1/scripts"
  cp "$INSTALLER_SRC" "$1/scripts/install-notify-route.sh"
  ln -s "$REPO_ROOT/scripts/lib" "$1/scripts/lib"
}

# mutant <name> <old text> <new text> — replaces the first literal <old text> in the copy.
mutant() {
  local name="$1" old="$2" new="$3" dir
  MUTANT_INDEX=$((MUTANT_INDEX + 1))
  dir="$WORK/m$MUTANT_INDEX"
  make_copy "$dir"
  MUT_OLD="$old" MUT_NEW="$new" perl -0777 -i -pe 'BEGIN { $o = $ENV{MUT_OLD}; $n = $ENV{MUT_NEW}; } s/\Q$o\E/$n/' "$dir/scripts/install-notify-route.sh"
  if cmp -s "$INSTALLER_SRC" "$dir/scripts/install-notify-route.sh"; then
    echo "FAIL - mutant [$name]: the replacement did not change the copy (net would be empty)"
    NOOP=$((NOOP + 1))
    return
  fi
  if INSTALL_NOTIFY_ROUTE_OVERRIDE="$dir/scripts/install-notify-route.sh" bash "$TEST" > "$WORK/log-$MUTANT_INDEX" 2>&1; then
    echo "FAIL - mutant [$name] SURVIVED (the test passed)"
    SURVIVED=$((SURVIVED + 1))
  else
    echo "ok   - mutant [$name] killed by: $(grep '^FAIL' "$WORK/log-$MUTANT_INDEX" | head -n 1 | cut -c1-110)"
    KILLED=$((KILLED + 1))
  fi
}

# the unmutated copy must pass first, otherwise "killed" means nothing
make_copy "$WORK/base"
if ! INSTALL_NOTIFY_ROUTE_OVERRIDE="$WORK/base/scripts/install-notify-route.sh" bash "$TEST" > "$WORK/log-base" 2>&1; then
  echo "FAIL - baseline: the unmutated copy fails the test"
  grep '^FAIL' "$WORK/log-base" | head -n 5
  exit 1
fi
echo "ok   - baseline passes"

# ---- strip-old-env: the two old lines and nothing else (property 14)
mutant "s1 one line too many: any name that merely starts with FYD_NOTIFY goes" \
  ')[[:space:]]*="' ')"'
mutant "s2 a third name (ANCHOR_NOTIFY) goes too" \
  "ROUTE_OLD_ENV_NAMES='FYD_NOTIFY NTFY_TOPIC_FILE'" "ROUTE_OLD_ENV_NAMES='FYD_NOTIFY NTFY_TOPIC_FILE ANCHOR_NOTIFY'"
mutant "s3 the last line loses its missing newline" \
  "else printf '%s' \"\$line\"; fi" "else printf '%s\\n' \"\$line\"; fi"
mutant "s4 the dry run of strip-old-env writes" \
  'if [ "$ROUTE_DRY_RUN" -eq 1 ]; then echo "would strip: ${bn} (${removed} line(s))"; return 0; fi' ':'
mutant "s5 the cron-name guard is gone (sidecar files are stripped)" \
  'if ! is_cron_executed_filename "$bn"; then' 'if false; then'
mutant "s6 no backup is taken before a file is changed" \
  '	route_install_backup_file "$f"
	ROUTE_TMP_PATH="$(mktemp "${TMPDIR:-/tmp}/${ROUTE_TMP_NAME}")"
	route_install_strip_old_lines' '	ROUTE_TMP_PATH="$(mktemp "${TMPDIR:-/tmp}/${ROUTE_TMP_NAME}")"
	route_install_strip_old_lines'
mutant "s7 a stripped file loses its mode" \
  'chmod "$(route_install_mode_of "$1")" "$2" 2>/dev/null || chmod "$ROUTE_CRON_FILE_MODE" "$2"' 'chmod "$ROUTE_CRON_FILE_MODE" "$2"'

# ---- dry runs change nothing
mutant "d1 the dry run of remove-topic-file removes the file" \
  'if [ "$ROUTE_DRY_RUN" -eq 1 ]; then echo "would remove: old topic file"; return 0; fi' ':'
mutant "d2 the dry run of install-spool makes the dir" \
  '	if [ "$ROUTE_DRY_RUN" -eq 1 ]; then
		echo "would install: spool dir' '	if false; then
		echo "would install: spool dir'
mutant "d3 the dry run of install-flush-cron writes the file" \
  '	if [ "$ROUTE_DRY_RUN" -eq 1 ]; then
		echo "would install: ${FYD_NOTIFY_FLUSH_CRON_FILE}' '	if false; then
		echo "would install: ${FYD_NOTIFY_FLUSH_CRON_FILE}'
mutant "d4 the dry run of install-secrets writes the secrets" \
  '	if [ "$ROUTE_DRY_RUN" -eq 1 ]; then
		echo "would install: ${FYD_NOTIFY_TOKEN_FILE_NAME}' '	if false; then
		echo "would install: ${FYD_NOTIFY_TOKEN_FILE_NAME}'

# ---- the group comes from the checkout, and 0 stops the installer
mutant "g1 group 0 is accepted (the pattern allows a leading 0)" \
  "ROUTE_GROUP_ID_PATTERN='^[1-9][0-9]*\$'" "ROUTE_GROUP_ID_PATTERN='^[0-9]+\$'"
mutant "g2 the group is read from the installer dir, not from the checkout" \
  "stat -c '%g' -- \"\$ROUTE_REPO\" 2>/dev/null || stat -f '%g' -- \"\$ROUTE_REPO\" 2>/dev/null" "stat -c '%g' -- \"\$ROUTE_SCRIPT_DIR\" 2>/dev/null || stat -f '%g' -- \"\$ROUTE_SCRIPT_DIR\" 2>/dev/null"
mutant "g3 the group check is gone (a malformed group is accepted)" \
  '[[ "$gid" =~ $ROUTE_GROUP_ID_PATTERN ]] || route_install_fail 5 "checkout group unusable"' ':'

# ---- modes and shapes
mutant "m1 the spool mode loses setgid" \
  'chmod "$FYD_NOTIFY_SPOOL_DIR_MODE_VALIDATOR_HOST" "$dir"' 'chmod 770 "$dir"'
mutant "m1b chmod runs before chown (chown clears setgid on a real host)" \
  '	mkdir -p "$dir"
	if ! chown "${ROUTE_OWNER_UID}:${ROUTE_GROUP_ID}" "$dir" 2>/dev/null; then
		if [ "$created" -eq 1 ]; then rmdir "$dir" 2>/dev/null || true; fi
		route_install_fail 3 "chown failed — nothing left behind"
	fi
	chmod "$FYD_NOTIFY_SPOOL_DIR_MODE_VALIDATOR_HOST" "$dir"' '	mkdir -p "$dir"
	chmod "$FYD_NOTIFY_SPOOL_DIR_MODE_VALIDATOR_HOST" "$dir"
	if ! chown "${ROUTE_OWNER_UID}:${ROUTE_GROUP_ID}" "$dir" 2>/dev/null; then
		if [ "$created" -eq 1 ]; then rmdir "$dir" 2>/dev/null || true; fi
		route_install_fail 3 "chown failed — nothing left behind"
	fi'
mutant "m2 the secret files are world readable" \
  'chmod "$FYD_NOTIFY_CONF_FILE_MODE" "$ROUTE_TMP_PATH"' 'chmod 644 "$ROUTE_TMP_PATH"'
mutant "m3 a symlink at the spool path is followed" \
  'if [ -L "$dir" ] || { [ -e "$dir" ] && [ ! -d "$dir" ]; }; then' 'if { [ -e "$dir" ] && [ ! -d "$dir" ]; }; then'
mutant "m4 a malformed token is accepted" \
  '[[ "$ROUTE_TOKEN_VALUE" =~ $FYD_NOTIFY_TOKEN_PATTERN ]] || route_install_fail 4 "line 1 is not a valid token"' ':'
mutant "m5 a failed chown is ignored" \
  'if ! chown "${ROUTE_OWNER_UID}:${ROUTE_GROUP_ID}" "$1" 2>/dev/null; then' 'if false; then'

# ---- the flush cron
mutant "c1 the env head loses FY_LIVE=1" \
  '
FY_LIVE=1
${FYD_NOTIFY_FLUSH_CRON_SCHEDULE}' '
${FYD_NOTIFY_FLUSH_CRON_SCHEDULE}'
mutant "c2 the pre-flight lint is skipped" \
  '	route_install_lint_flush_cron "$ROUTE_TMP_PATH"' '	:'
mutant "c3 a cron account outside the group of the checkout is accepted" \
  'route_install_user_in_group "$cron_user" || route_install_fail 9 "the cron account is not in the group of the checkout"' ':'
mutant "c4 a missing flush script is accepted" \
  '[ -f "${ROUTE_REPO}/${ROUTE_FLUSH_SCRIPT_REL}" ] || route_install_fail 7' ':; #'
mutant "c5 a missing checker is skipped, not refused" \
  '[ -x "$checker" ] || route_install_fail 6 "cron checker missing or not executable: ${ROUTE_CRON_CHECKER_REL}"' '[ -x "$checker" ] || return 0'
mutant "c6 an unchanged file is rewritten and backed up again" \
  'if [ -f "$target" ] && cmp -s "$target" "$ROUTE_TMP_PATH"; then' 'if false; then'

# ---- root
mutant "r1 root is never required" \
  '	if [ -z "$1" ] && [ "$(id -u)" -ne 0 ]; then' '	if false; then'

echo "---"
echo "mutants: killed=$KILLED survived=$SURVIVED no-op=$NOOP of $MUTANT_INDEX"
[ "$SURVIVED" -eq 0 ] && [ "$NOOP" -eq 0 ]
