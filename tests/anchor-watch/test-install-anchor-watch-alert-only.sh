#!/usr/bin/env bash
# test-install-anchor-watch-alert-only.sh — suite for
# scripts/install-anchor-watch-alert-only.sh (2026-07-08 R3: the installer
# had no unit test at all — its unconditional `install -o root -g root`
# meant it could never even run outside a real root/host context).
#
# CHAIN: none — writes only to a tempdir target via FYD_ANCHOR_WATCH_CRON,
#        against a fake REPO tempdir; never touches /etc/cron.d or any real
#        cron, and never invokes watch-anchor-events.sh or the driver
#        (stubs only — the suite never polls metalgo).
#
# Usage:
#   bash tests/anchor-watch/test-install-anchor-watch-alert-only.sh

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# Fixture account for the cron line (the installers name the checkout owner by default).
export FYD_CRON_USER=cronuser
INSTALLER="${REPO_ROOT}/scripts/install-anchor-watch-alert-only.sh"
CHECKER="${REPO_ROOT}/scripts/check-cron-file.sh"

if [ ! -f "$INSTALLER" ]; then
	echo "FATAL: installer not found at $INSTALLER" >&2
	exit 1
fi

PASS=0
FAIL=0
. "${REPO_ROOT}/tests/lib/assert.sh"
ok()  { t_pass "$1"; }
bad() { t_fail "$1"; }

DIR=""
setup() {
	# ${TMPDIR} (not mktemp -t): under safe-run only ${TMPDIR} is writable. An
	# empty DIR would aim every later path at /, so a failed mktemp stops the suite.
	DIR="$(mktemp -d "${TMPDIR:-/tmp}/anchor-watch-cron-test.XXXXXX")" \
		|| { echo "FATAL: mktemp failed" >&2; exit 1; }
	# Stub prerequisites the installer checks for: DRIVER, the notify-send lib, and the
	# watcher script itself. Content is irrelevant — the installer only
	# checks existence / makes them executable, never runs them.
	mkdir -p "$DIR/repo/scripts/lib"
	printf '#!/usr/bin/env bash\ntrue\n' > "$DIR/repo/scripts/notify-anchor-transition.sh"
	printf '#!/usr/bin/env bash\ntrue\n' > "$DIR/repo/scripts/lib/notify-send.sh"
	printf '#!/usr/bin/env bash\ntrue\n' > "$DIR/repo/scripts/watch-anchor-events.sh"
}
teardown() { rm -rf "$DIR"; DIR=""; }
run_installer() {
	REPO="$DIR/repo" FYD_ANCHOR_WATCH_CRON="$DIR/cron-file" FYD_BACKUP_DIR="$DIR/backups" \
		bash "$INSTALLER" "$@"
}
# The mode string of a file (e.g. -rw-r--r--), portable across macOS and Linux.
mode_of() { ls -l "$1" | cut -c1-10; }
cron() { cat "$DIR/cron-file" 2>/dev/null; }

# ---- case 1: fresh install — alert-only content + project-local logging ------------
setup
OUT="$(run_installer 2>&1)"
RC=$?
[ "$RC" -eq 0 ] \
	&& ok "install: exit 0" \
	|| bad "install: exit 0 (actual=$RC, out: $OUT)"
[ -f "$DIR/cron-file" ] \
	&& ok "install: cron file written" \
	|| bad "install: cron file written"
cron | grep -qE '^\*/5 \* \* \* \* cronuser ' \
	&& ok "install: schedule is */5 as cronuser" \
	|| bad "install: schedule is */5 as cronuser (cron: $(cron))"
cron | grep -q "ANCHOR_DRIVER=${DIR}/repo/scripts/notify-anchor-transition.sh" \
	&& ok "install: ANCHOR_DRIVER points at notify-anchor-transition.sh" \
	|| bad "install: ANCHOR_DRIVER points at notify-anchor-transition.sh (cron: $(cron))"
cron | grep -q 'watch-anchor-events.sh' \
	&& ok "install: invokes watch-anchor-events.sh" \
	|| bad "install: invokes watch-anchor-events.sh"
# R3: log-redirect pattern (2026-07-08 rework of the /var/log/ redirect that
# would have failed check-cron-file.sh — same class as the 2026-06-19 incident).
cron | grep -qE '>>\s*/var/log/' \
	&& bad "install: no /var/log/ redirect remains" \
	|| ok "install: no /var/log/ redirect remains"
cron | grep -qF ">> ${DIR}/repo/logs/anchor-watch.log" \
	&& ok "install: redirects to project-local logs/anchor-watch.log" \
	|| bad "install: redirects to project-local logs/anchor-watch.log (cron: $(cron))"
cron | grep -qE '\{[^}]*&&[^{]*\}\s*>>' \
	&& ok "install: chain is brace-wrapped around the redirect" \
	|| bad "install: chain is brace-wrapped around the redirect (cron: $(cron))"
cron | grep -q 'rc=$?' \
	&& ok "install: captures rc=\$?" \
	|| bad "install: captures rc=\$? (cron: $(cron))"
cron | grep -qE 'echo[^|]*start' && cron | grep -qE 'echo[^|]*end' \
	&& ok "install: has start/end markers" \
	|| bad "install: has start/end markers (cron: $(cron))"
[ -f "$DIR/repo/logs/anchor-watch.log" ] \
	&& ok "install: creates the project-local log file" \
	|| bad "install: creates the project-local log file"
if [ -x "$CHECKER" ]; then
	bash "$CHECKER" "$DIR/cron-file" >/dev/null 2>&1
	RC=$?
	[ "$RC" -eq 0 ] \
		&& ok "install: generated cron passes check-cron-file.sh" \
		|| bad "install: generated cron passes check-cron-file.sh (rc=$RC)"
else
	echo "SKIP  lint case (check-cron-file.sh not executable)"
fi
[ -x "$DIR/repo/scripts/notify-anchor-transition.sh" ] \
	&& ok "install: driver made executable" \
	|| bad "install: driver made executable"
teardown

# ---- case 2: missing driver → exit 1, nothing written -------------------------------
setup
rm -f "$DIR/repo/scripts/notify-anchor-transition.sh"
OUT="$(run_installer 2>&1)"
RC=$?
[ "$RC" -eq 1 ] \
	&& ok "missing driver: exit 1" \
	|| bad "missing driver: exit 1 (actual=$RC)"
[ -f "$DIR/cron-file" ] \
	&& bad "missing driver: nothing installed" \
	|| ok "missing driver: nothing installed"
teardown

# ---- case 2b: missing notify-send lib → exit 1, nothing written ----------------------
setup
rm -f "$DIR/repo/scripts/lib/notify-send.sh"
OUT="$(run_installer 2>&1)"
RC=$?
[ "$RC" -eq 1 ] \
	&& ok "missing notify lib: exit 1" \
	|| bad "missing notify lib: exit 1 (actual=$RC)"
[ -f "$DIR/cron-file" ] \
	&& bad "missing notify lib: nothing installed" \
	|| ok "missing notify lib: nothing installed"
case "$OUT" in
	*'notify lib missing'*) ok "missing notify lib: the message names the lib" ;;
	*) bad "missing notify lib: the message names the lib (out: $OUT)" ;;
esac
teardown

# ---- case 3: non-root against the real default target → exit 2 ---------------------
if [ "$(id -u)" -ne 0 ]; then
	OUT="$(REPO="$REPO_ROOT" bash "$INSTALLER" 2>&1)"
	RC=$?
	[ "$RC" -eq 2 ] \
		&& ok "non-root + default target: exit 2" \
		|| bad "non-root + default target: exit 2 (actual=$RC)"
else
	echo "SKIP  non-root case (suite running as root)"
fi

# ---- case 4: check-cron-file.sh pre-flight gate blocks a bad candidate --------------
setup
STUB="$DIR/always-fail-checker.sh"
printf '#!/usr/bin/env bash\necho "stub: forced failure"\nexit 1\n' > "$STUB"
chmod +x "$STUB"
OUT="$(REPO="$DIR/repo" FYD_ANCHOR_WATCH_CRON="$DIR/cron-file" FYD_CRON_CHECKER="$STUB" \
	bash "$INSTALLER" 2>&1)"
RC=$?
[ "$RC" -eq 1 ] \
	&& ok "lint gate: exit 1 when check-cron-file.sh fails" \
	|| bad "lint gate: exit 1 when check-cron-file.sh fails (actual=$RC, out: $OUT)"
[ -f "$DIR/cron-file" ] \
	&& bad "lint gate: nothing installed on lint failure" \
	|| ok "lint gate: nothing installed on lint failure"
teardown

# ---- case 5: disabled-cycle-transition markers are removed --------------------------
setup
touch "${DIR}/cron-file.disabled-cycle-transition-20260704T000000Z"
OUT="$(run_installer 2>&1)"
echo "$OUT" | grep -q 'removed disabled marker' \
	&& ok "disabled marker: removed on install" \
	|| bad "disabled marker: removed on install (out: $OUT)"
[ -f "${DIR}/cron-file.disabled-cycle-transition-20260704T000000Z" ] \
	&& bad "disabled marker: file actually gone" \
	|| ok "disabled marker: file actually gone"
teardown

# ---- case 6 (P1): a differing cron is backed up before it is overwritten ------------
setup
printf '# old cron content\n' > "$DIR/cron-file"
cp "$DIR/cron-file" "$DIR/old-copy"
OUT="$(run_installer 2>&1)"
RC=$?
[ "$RC" -eq 0 ] \
	&& ok "backup: exit 0 over a differing cron" \
	|| bad "backup: exit 0 over a differing cron (actual=$RC, out: $OUT)"
N="$(find "$DIR/backups" -maxdepth 1 -name 'cron-file.bak-*' 2>/dev/null | wc -l | tr -d ' ')"
[ "$N" = "1" ] \
	&& ok "backup: exactly one backup under FYD_BACKUP_DIR" \
	|| bad "backup: exactly one backup under FYD_BACKUP_DIR (n=$N)"
BAK="$(find "$DIR/backups" -maxdepth 1 -name 'cron-file.bak-*' 2>/dev/null | head -n 1)"
[ -n "$BAK" ] && cmp -s "$BAK" "$DIR/old-copy" \
	&& ok "backup: the backup is byte-equal to the prior cron" \
	|| bad "backup: the backup is byte-equal to the prior cron"
cron | grep -q 'ANCHOR_DRIVER=' \
	&& ok "backup: the cron now holds the new content" \
	|| bad "backup: the cron now holds the new content"
case "$OUT" in
	*'backed up prior cron to '*) ok "backup: the message names the backup" ;;
	*) bad "backup: the message names the backup (out: $OUT)" ;;
esac
teardown

# ---- case 7 (P2): a backup that cannot be taken stops the write ----------------------
setup
printf '# old cron content\n' > "$DIR/cron-file"
cp "$DIR/cron-file" "$DIR/old-copy"
printf 'not a directory\n' > "$DIR/backups"
OUT="$(run_installer 2>&1)"
RC=$?
[ "$RC" -ne 0 ] \
	&& ok "backup failure: non-zero exit" \
	|| bad "backup failure: non-zero exit (actual=$RC, out: $OUT)"
cmp -s "$DIR/cron-file" "$DIR/old-copy" \
	&& ok "backup failure: the cron is left as it was" \
	|| bad "backup failure: the cron is left as it was"
teardown

# ---- case 7b (P2): a backup dir that exists but cannot be written stops the write ---
# (the mkdir succeeds, only the cp fails — guards the cp step on its own)
if [ "$(id -u)" -ne 0 ]; then
	setup
	printf '# old cron content\n' > "$DIR/cron-file"
	cp "$DIR/cron-file" "$DIR/old-copy"
	mkdir "$DIR/backups"
	chmod 555 "$DIR/backups"
	OUT="$(run_installer 2>&1)"
	RC=$?
	[ "$RC" -ne 0 ] \
		&& ok "unwritable backup dir: non-zero exit" \
		|| bad "unwritable backup dir: non-zero exit (actual=$RC, out: $OUT)"
	cmp -s "$DIR/cron-file" "$DIR/old-copy" \
		&& ok "unwritable backup dir: the cron is left as it was" \
		|| bad "unwritable backup dir: the cron is left as it was"
	chmod 755 "$DIR/backups"
	teardown
else
	echo "SKIP  unwritable backup dir case (suite running as root)"
fi

# ---- case 8 (P3): identical content writes nothing and takes no backup --------------
setup
run_installer >/dev/null 2>&1
touch -t 200001010000 "$DIR/cron-file"
touch -t 200001020000 "$DIR/ref"
OUT="$(run_installer 2>&1)"
RC=$?
[ "$RC" -eq 0 ] \
	&& ok "unchanged: exit 0" \
	|| bad "unchanged: exit 0 (actual=$RC, out: $OUT)"
case "$OUT" in
	*'already up to date'*) ok "unchanged: reports already up to date" ;;
	*) bad "unchanged: reports already up to date (out: $OUT)" ;;
esac
[ -e "$DIR/backups" ] \
	&& bad "unchanged: no backup directory or backup is created" \
	|| ok "unchanged: no backup directory or backup is created"
[ -z "$(find "$DIR/cron-file" -newer "$DIR/ref")" ] \
	&& ok "unchanged: the cron file is not rewritten (mtime kept)" \
	|| bad "unchanged: the cron file is not rewritten (mtime kept)"
echo "$OUT" | grep -q 'active cron' \
	&& ok "unchanged: still prints the active cron" \
	|| bad "unchanged: still prints the active cron (out: $OUT)"
teardown

# ---- case 9 (P4): --dry-run writes nothing at all ------------------------------------
setup
printf '# old cron content\n' > "$DIR/cron-file"
cp "$DIR/cron-file" "$DIR/old-copy"
touch "$DIR/cron-file.disabled-cycle-transition-20260704T000000Z"
touch "$DIR/marker"
# Age every existing path, then date the marker after them: anything the
# installer writes or removes in $DIR now has an mtime newer than the marker.
find "$DIR" -exec touch -t 200001010000 {} +
touch -t 200001020000 "$DIR/marker"
# every file under scripts/ with its mode: a chmod on ANY of them (the driver,
# the watcher, a lib) must show, since chmod leaves the mtime alone
modes_under() { (cd "$1" && find scripts -type f | LC_ALL=C sort | while read -r f; do printf '%s %s\n' "$(mode_of "$f")" "$f"; done); }
SCRIPT_MODES="$(modes_under "$DIR/repo")"
OUTF="$(mktemp "${TMPDIR:-/tmp}/anchor-watch-dry-out.XXXXXX")" || exit 1
run_installer --dry-run > "$OUTF" 2>&1
RC=$?
[ "$RC" -eq 0 ] \
	&& ok "dry-run: exit 0" \
	|| bad "dry-run: exit 0 (actual=$RC, out: $(cat "$OUTF"))"
[ "$(find "$DIR" -newer "$DIR/marker" | wc -l | tr -d ' ')" = "0" ] \
	&& ok "dry-run: nothing in the tree is created or changed" \
	|| bad "dry-run: nothing in the tree is created or changed ($(find "$DIR" -newer "$DIR/marker" | tr '\n' ' '))"
[ -e "$DIR/repo/logs" ] \
	&& bad "dry-run: no logs/ directory is made in the checkout" \
	|| ok "dry-run: no logs/ directory is made in the checkout"
[ "$(modes_under "$DIR/repo")" = "$SCRIPT_MODES" ] \
	&& ok "dry-run: no file under scripts/ changes mode" \
	|| bad "dry-run: no file under scripts/ changes mode"
cmp -s "$DIR/cron-file" "$DIR/old-copy" \
	&& ok "dry-run: the cron file is untouched" \
	|| bad "dry-run: the cron file is untouched"
[ -e "$DIR/backups" ] \
	&& bad "dry-run: no backup directory is made" \
	|| ok "dry-run: no backup directory is made"
[ -e "$DIR/cron-file.disabled-cycle-transition-20260704T000000Z" ] \
	&& ok "dry-run: the disabled marker is kept" \
	|| bad "dry-run: the disabled marker is kept"
rm -f "$OUTF"
teardown

# ---- case 10 (P5): the dry-run body equals the file a real run writes ----------------
setup
OUTF="$(mktemp "${TMPDIR:-/tmp}/anchor-watch-dry-out.XXXXXX")" || exit 1
run_installer --dry-run > "$OUTF" 2>/dev/null
RC=$?
[ "$RC" -eq 0 ] \
	&& ok "dry-run body: exit 0" \
	|| bad "dry-run body: exit 0 (actual=$RC)"
# (the pre-flight lint prints its own lines before the heading; the reader
# takes everything AFTER the heading, so only the heading's presence matters)
grep -qxF "DRY-RUN: would write ${DIR}/cron-file:" "$OUTF" \
	&& ok "dry-run body: the heading line is 'DRY-RUN: would write <cron>:'" \
	|| bad "dry-run body: the heading line is 'DRY-RUN: would write <cron>:'"
run_installer >/dev/null 2>&1
awk 'f{print} /^DRY-RUN: would write/{f=1}' "$OUTF" > "$OUTF.body"
diff "$OUTF.body" "$DIR/cron-file" >/dev/null 2>&1 \
	&& ok "dry-run body: every line after the heading is byte-equal to the written file" \
	|| bad "dry-run body: every line after the heading is byte-equal to the written file"
rm -f "$OUTF" "$OUTF.body"
teardown

# ---- case 11 (P6): an unknown argument writes nothing --------------------------------
setup
OUT="$(run_installer --dryrun 2>&1)"
RC=$?
[ "$RC" -eq 1 ] \
	&& ok "unknown arg: exit 1" \
	|| bad "unknown arg: exit 1 (actual=$RC, out: $OUT)"
[ -f "$DIR/cron-file" ] \
	&& bad "unknown arg: nothing installed" \
	|| ok "unknown arg: nothing installed"
case "$OUT" in
	*'unknown arg: --dryrun'*) ok "unknown arg: the message names the argument" ;;
	*) bad "unknown arg: the message names the argument (out: $OUT)" ;;
esac
teardown

# ---- case 12 (P7): --dry-run still fails on a missing prerequisite -------------------
setup
rm -f "$DIR/repo/scripts/notify-anchor-transition.sh"
OUT="$(run_installer --dry-run 2>&1)"
RC=$?
[ "$RC" -eq 1 ] \
	&& ok "dry-run missing driver: exit 1" \
	|| bad "dry-run missing driver: exit 1 (actual=$RC, out: $OUT)"
teardown

# ---- summary --------------------------------------------------------------------------
if t_summary install-anchor-watch-alert-only; then
	echo "RESULT: PASS"
	exit 0
fi
echo "RESULT: FAIL"
exit 1
