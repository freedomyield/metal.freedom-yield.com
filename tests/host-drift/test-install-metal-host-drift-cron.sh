#!/usr/bin/env bash
# test-install-metal-host-drift-cron.sh — suite for
# scripts/install-metal-host-drift-cron.sh (PR #4 review 🟡 3: the installer
# previously had no unit test).
#
# CHAIN: none — the installer runs against a tempdir target via
#        FYD_CRON_TARGET (root requirement waived in harness mode);
#        /etc/cron.d is never touched.
#
# Usage:
#   bash tests/host-drift/test-install-metal-host-drift-cron.sh
#
# Exit codes:
#   0  all cases PASS
#   1  any case FAILED

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/lib/tmpdir-guard.sh
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"   # before any HOME change: it protects the real HOME
# Fixture account for the cron line (the installers name the checkout owner by default).
export FYD_CRON_USER=cronuser
INSTALLER="${REPO_ROOT}/scripts/install-metal-host-drift-cron.sh"

if [ ! -f "$INSTALLER" ]; then
	echo "FATAL: installer not found at $INSTALLER" >&2
	exit 1
fi

# shellcheck source=tests/lib/assert.sh
. "$REPO_ROOT/tests/lib/assert.sh"
ok()  { t_pass "$1"; }
bad() { t_fail "$1"; }

DIR=""
setup()    { DIR="$(tg_make_tmpdir drift-cron-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }; }
teardown() { tg_remove_tmpdir "$DIR"; DIR=""; }
run_installer() {
	FYD_CRON_TARGET="$DIR/metal-host-drift" FYD_BACKUP_DIR="$DIR/backups" \
		FYD_REPO_PATH="$REPO_ROOT" bash "$INSTALLER" "$@"
}

# ---- case 1: default target as non-root → exit 2, nothing written --------------
if [ "$(id -u)" -ne 0 ]; then
	FYD_REPO_PATH="$REPO_ROOT" bash "$INSTALLER" >/dev/null 2>&1
	RC=$?
	[ "$RC" -eq 2 ] \
		&& ok "non-root + default target: exit 2" \
		|| bad "non-root + default target: exit 2 (actual=$RC)"
else
	echo "SKIP  non-root case (suite running as root)"
fi

# ---- case 2: fresh install into harness target ----------------------------------
setup
OUT="$(run_installer 2>&1)"
RC=$?
[ "$RC" -eq 0 ] \
	&& ok "fresh install: exit 0" \
	|| bad "fresh install: exit 0 (actual=$RC)"
[ -f "$DIR/metal-host-drift" ] \
	&& ok "fresh install: target file created" \
	|| bad "fresh install: target file created"
grep -qE '^SHELL=/bin/bash$' "$DIR/metal-host-drift" && grep -qE '^PATH=' "$DIR/metal-host-drift" \
	&& ok "fresh install: SHELL/PATH headers present (rule 5)" \
	|| bad "fresh install: SHELL/PATH headers present"
# the whole line: markers, the script, the failure notice with its handled codes (1 = host-drift announces its own exit 1), logger tag
EXPECTED_LINE='15 5 * * * cronuser { echo "=== metal-host-drift start $(date -u +\%FT\%TZ) ==="; bash '"${REPO_ROOT}"'/scripts/check-host-drift.sh; rc=$?; echo "=== metal-host-drift end $(date -u +\%FT\%TZ) rc=$rc ==="; bash '"${REPO_ROOT}"'/scripts/notify-cron-rc.sh metal-host-drift "$rc" 1; } 2>&1 | logger -t host-drift'
grep -qxF "$EXPECTED_LINE" "$DIR/metal-host-drift" \
	&& ok "fresh install: the whole schedule line (markers, check-host-drift.sh via FYD_REPO_PATH, notify-cron-rc.sh handled 1, logger -t host-drift)" \
	|| bad "fresh install: the whole schedule line (file: $(grep -E '^15 5 ' "$DIR/metal-host-drift"))"
[ -d "$DIR/backups" ] \
	&& bad "fresh install: no backup dir for a fresh target" \
	|| ok "fresh install: no backup dir for a fresh target"
teardown

# ---- case 3: generated content passes the repo cron linter -----------------------
setup
run_installer >/dev/null 2>&1
if [ -x "$REPO_ROOT/scripts/check-cron-file.sh" ]; then
	bash "$REPO_ROOT/scripts/check-cron-file.sh" "$DIR/metal-host-drift" >/dev/null 2>&1
	RC=$?
	[ "$RC" -eq 0 ] \
		&& ok "lint: generated file passes check-cron-file.sh" \
		|| bad "lint: generated file passes check-cron-file.sh (rc=$RC)"
else
	echo "SKIP  lint case (check-cron-file.sh not executable)"
fi
teardown

# ---- case 4: idempotent — second run no change, no backup -------------------------
setup
run_installer >/dev/null 2>&1
SNAP="$(cat "$DIR/metal-host-drift")"
OUT2="$(run_installer 2>&1)"
RC=$?
[ "$RC" -eq 0 ] \
	&& ok "idempotent: exit 0" \
	|| bad "idempotent: exit 0 (actual=$RC)"
echo "$OUT2" | grep -q 'already up to date' \
	&& ok "idempotent: reports already up to date" \
	|| bad "idempotent: reports already up to date (out: $OUT2)"
[ "$(cat "$DIR/metal-host-drift")" = "$SNAP" ] \
	&& ok "idempotent: file byte-identical" \
	|| bad "idempotent: file byte-identical"
[ -d "$DIR/backups" ] \
	&& bad "idempotent: no backup on no-op run" \
	|| ok "idempotent: no backup on no-op run"
teardown

# ---- case 5: differing pre-existing target → backed up then replaced --------------
setup
mkdir -p "$(dirname "$DIR/metal-host-drift")"
echo "# stale prior content" > "$DIR/metal-host-drift"
OUT="$(run_installer 2>&1)"
RC=$?
[ "$RC" -eq 0 ] \
	&& ok "overwrite: exit 0" \
	|| bad "overwrite: exit 0 (actual=$RC)"
BK_FILE="$(ls "$DIR/backups"/metal-host-drift.bak-* 2>/dev/null | head -1)"
[ -n "$BK_FILE" ] && [ "$(cat "$BK_FILE")" = "# stale prior content" ] \
	&& ok "overwrite: prior bytes preserved in backup" \
	|| bad "overwrite: prior bytes preserved in backup"
grep -qE '^SHELL=/bin/bash$' "$DIR/metal-host-drift" \
	&& ok "overwrite: new content installed" \
	|| bad "overwrite: new content installed"
teardown

# ---- case 6: missing check-host-drift.sh at FYD_REPO_PATH → exit 3 ----------------
setup
EMPTY="$DIR/empty-repo"; mkdir -p "$EMPTY"
FYD_CRON_TARGET="$DIR/metal-host-drift" FYD_REPO_PATH="$EMPTY" bash "$INSTALLER" >/dev/null 2>&1
RC=$?
[ "$RC" -eq 3 ] \
	&& ok "missing checker: exit 3" \
	|| bad "missing checker: exit 3 (actual=$RC)"
[ -f "$DIR/metal-host-drift" ] \
	&& bad "missing checker: nothing installed" \
	|| ok "missing checker: nothing installed"
teardown

# ---- summary -----------------------------------------------------------------------
t_summary install-metal-host-drift-cron || true
if [ "$FAIL" -eq 0 ]; then
	echo "RESULT: PASS"
	exit 0
fi
echo "RESULT: FAIL"
exit 1
