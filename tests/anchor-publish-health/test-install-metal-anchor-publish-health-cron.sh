#!/usr/bin/env bash
# test-install-metal-anchor-publish-health-cron.sh — regression test for the
# unquoted-heredoc backtick command-substitution bug in
# scripts/install-metal-anchor-publish-health-cron.sh.
#
# CHAIN: none — extracts and renders the installer's `read -r -d '' EXPECTED
# <<CRON` heredoc in an isolated bash subshell. Never runs the installer
# itself (which requires root and writes to /etc/cron.d), never touches the
# network or any real cron.
#
# Why this exists: the heredoc must stay UNQUOTED (`<<CRON`, not `<<'CRON'`)
# so ${REPO_PATH} interpolates into the installed cron line. But in an
# unquoted heredoc, bare backticks anywhere — including inside a comment —
# are command substitution. A header comment once named `2>&1 | logger`
# literally: building EXPECTED executed "2>&1 | logger" as a side effect
# (piping a shell error into logger) AND corrupted the installed cron file's
# comment (the backtick span replaced by that command's output). Fixed by
# backslash-escaping the backticks (\` — literal in an unquoted heredoc,
# does not disturb ${REPO_PATH} interpolation).
#
# Usage:
#   bash tests/anchor-publish-health/test-install-metal-anchor-publish-health-cron.sh

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"
INSTALLER="${REPO_ROOT}/scripts/install-metal-anchor-publish-health-cron.sh"

if [ ! -f "$INSTALLER" ]; then
	echo "FATAL: installer not found at $INSTALLER" >&2
	exit 1
fi

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); echo "PASS  $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL  $1"; }

BASE="$(tg_make_tmpdir install-anchor-publish-health-cron-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$BASE"' EXIT

# Extract the `read -r -d '' EXPECTED <<CRON ... CRON` heredoc verbatim —
# line-number independent (matches the opening `<<CRON` line through the
# closing bare `CRON` delimiter line) — so this test tracks the installer's
# actual source instead of a copy-pasted duplicate that could drift.
HEREDOC_BLOCK="$BASE/heredoc-block.sh"
awk '/<<CRON/{flag=1} flag{print} /^CRON$/{if (flag && NR>1) exit}' "$INSTALLER" > "$HEREDOC_BLOCK"

[ -s "$HEREDOC_BLOCK" ] \
	&& ok "extract: found the EXPECTED heredoc in the installer" \
	|| bad "extract: found the EXPECTED heredoc in the installer"

# Render it in an isolated subshell with a fake REPO_PATH — exactly what the
# installer does internally, minus the root check and the /etc/cron.d write.
RENDER="$BASE/render.sh"
{
	printf '#!/usr/bin/env bash\nset -euo pipefail\n'
	printf 'REPO_PATH="/home/cronuser/metal.freedom-yield.com"\nCRON_USER="cronuser"\n'
	cat "$HEREDOC_BLOCK"
	printf 'printf "%%s\\n" "$EXPECTED"\n'
} > "$RENDER"

STDOUT="$BASE/stdout.txt"
STDERR="$BASE/stderr.txt"
bash "$RENDER" > "$STDOUT" 2> "$STDERR"
RC=$?

[ "$RC" -eq 0 ] \
	&& ok "render: heredoc renders without error" \
	|| bad "render: heredoc renders without error (rc=$RC, stderr: $(cat "$STDERR"))"

[ ! -s "$STDERR" ] \
	&& ok "render: no stderr side effect (no injected command output/errors)" \
	|| bad "render: no stderr side effect (stderr: $(cat "$STDERR"))"

grep -qF '/home/cronuser/metal.freedom-yield.com/scripts/check-anchor-publish-health.sh' "$STDOUT" \
	&& ok 'render: ${REPO_PATH} still interpolates into the cron line' \
	|| bad 'render: ${REPO_PATH} still interpolates into the cron line'

grep -qF '`2>&1 | logger`' "$STDOUT" \
	&& ok "render: literal backtick comment text survives verbatim" \
	|| bad "render: literal backtick comment text survives verbatim (out: $(cat "$STDOUT"))"

grep -qi 'not found\|no such file\|command not found' "$STDOUT" \
	&& bad "render: no stray command-substitution artifact in the rendered text" \
	|| ok "render: no stray command-substitution artifact in the rendered text"

# Regression guard: every backtick left in the heredoc source must be
# backslash-escaped (a bare, unescaped backtick in an unquoted heredoc is
# command substitution regardless of which comment it lands in).
TOTAL_BACKTICKS="$(grep -o '`' "$HEREDOC_BLOCK" | wc -l | tr -d ' ')"
ESCAPED_BACKTICKS="$(grep -o '\\`' "$HEREDOC_BLOCK" | wc -l | tr -d ' ')"
[ "$TOTAL_BACKTICKS" -gt 0 ] && [ "$TOTAL_BACKTICKS" -eq "$ESCAPED_BACKTICKS" ] \
	&& ok "source: every backtick in the heredoc is backslash-escaped ($TOTAL_BACKTICKS/$TOTAL_BACKTICKS)" \
	|| bad "source: every backtick in the heredoc is backslash-escaped (total=$TOTAL_BACKTICKS escaped=$ESCAPED_BACKTICKS)"

# No unintended $(...) command substitution anywhere in the heredoc either (a backslash-escaped \$( is the cron line's own literal date call).
grep -qE '(^|[^\\])\$\([^)]*\)' "$HEREDOC_BLOCK" \
	&& bad "source: no unintended \$(...) command substitution in the heredoc" \
	|| ok "source: no unintended \$(...) command substitution in the heredoc"

# The whole schedule line (as written in the heredoc, before interpolation): markers, the script, the failure notice with its handled codes
# (2,4,5 = the exits this checker announces itself), logger tag.
EXPECTED_LINE='*/15 * * * * ${CRON_USER} { echo "=== metal-anchor-publish-health start \$(date -u +\%FT\%TZ) ==="; bash ${REPO_PATH}/scripts/check-anchor-publish-health.sh; rc=\$?; echo "=== metal-anchor-publish-health end \$(date -u +\%FT\%TZ) rc=\$rc ==="; bash ${REPO_PATH}/scripts/notify-cron-rc.sh metal-anchor-publish-health "\$rc" 2,4,5; } 2>&1 | logger -t anchor-publish-health'
grep -qxF "$EXPECTED_LINE" "$HEREDOC_BLOCK" \
	&& ok "source: the whole schedule line (markers, notify-cron-rc.sh handled 2,4,5, logger -t anchor-publish-health)" \
	|| bad "source: the whole schedule line (heredoc has: $(grep -E '^\*/15 ' "$HEREDOC_BLOCK"))"

# ---------------------------------------------------------------------------
# Running the installer itself (no root, no /etc/cron.d, no /var/backups):
# the cron target and the backup dir are pointed into BASE by env, the repo is
# a fake tree holding an executable (empty) check-anchor-publish-health.sh.
# ---------------------------------------------------------------------------
RUN_BASE="$BASE/run"
mkdir -p "$RUN_BASE"
FAKE_REPO="$RUN_BASE/repo"
mkdir -p "$FAKE_REPO/scripts"
: > "$FAKE_REPO/scripts/check-anchor-publish-health.sh"
chmod +x "$FAKE_REPO/scripts/check-anchor-publish-health.sh"
CRON_DIR="$RUN_BASE/cron"
CRON_FILE="$CRON_DIR/metal-anchor-publish-health"
BACKUPS="$RUN_BASE/backups"
OLD_CONTENT='# an older cron body that differs from the current one'

reset_run() { rm -rf "$CRON_DIR" "$BACKUPS"; mkdir -p "$CRON_DIR"; }
run_installer() { # run_installer -> rc ; output in $RUN_BASE/out
	FYD_ANCHOR_PUBLISH_HEALTH_CRON="$CRON_FILE" FYD_BACKUP_DIR="$BACKUPS" \
		FYD_REPO_PATH="$FAKE_REPO" FYD_CRON_USER=cronuser \
		bash "$INSTALLER" > "$RUN_BASE/out" 2>&1
}
backup_count() { find "$BACKUPS" -maxdepth 1 -name 'metal-anchor-publish-health.bak-*' 2>/dev/null | wc -l | tr -d ' '; }

# P4: a fresh install writes the cron and takes no backup.
reset_run
run_installer; RC=$?
{ [ "$RC" -eq 0 ] && grep -qF "${FAKE_REPO}/scripts/check-anchor-publish-health.sh" "$CRON_FILE" && [ ! -e "$BACKUPS" ]; } \
	&& ok "install P4: no prior cron -> written, exit 0, no backup dir created" \
	|| bad "install P4: no prior cron -> written, exit 0, no backup dir created (rc=$RC: $(cat "$RUN_BASE/out"))"

# P3: the same content again writes nothing and takes no backup.
cp -p "$CRON_FILE" "$RUN_BASE/fresh-copy"
touch -t 200001010000 "$CRON_FILE"
run_installer; RC=$?
{ [ "$RC" -eq 0 ] && grep -q 'already up to date' "$RUN_BASE/out" && [ ! -e "$BACKUPS" ] \
	&& [ -z "$(find "$CRON_FILE" -newermt 2001-01-01)" ] && cmp -s "$CRON_FILE" "$RUN_BASE/fresh-copy"; } \
	&& ok "install P3: same content -> exit 0, 'already up to date', no backup, file untouched" \
	|| bad "install P3: same content -> exit 0, 'already up to date', no backup, file untouched (rc=$RC: $(cat "$RUN_BASE/out"))"

# P1: a differing cron is backed up OUTSIDE the cron dir, byte for byte, exactly once.
reset_run
printf '%s\n' "$OLD_CONTENT" > "$CRON_FILE"
cp -p "$CRON_FILE" "$RUN_BASE/old-copy"
run_installer; RC=$?
BAK_FILE="$(find "$BACKUPS" -maxdepth 1 -name 'metal-anchor-publish-health.bak-*' 2>/dev/null | head -1)"
{ [ "$RC" -eq 0 ] && [ "$(backup_count)" = 1 ] && [ -n "$BAK_FILE" ] && cmp -s "$BAK_FILE" "$RUN_BASE/old-copy" \
	&& [ "$(find "$CRON_DIR" -name '*bak*' | wc -l | tr -d ' ')" = 0 ] \
	&& grep -qF "${FAKE_REPO}/scripts/check-anchor-publish-health.sh" "$CRON_FILE" \
	&& grep -q "backed up prior cron to ${BACKUPS}/metal-anchor-publish-health.bak-" "$RUN_BASE/out"; } \
	&& ok "install P1: differing cron -> one byte-identical backup in the backup dir, none in the cron dir, new content written" \
	|| bad "install P1: differing cron -> one byte-identical backup in the backup dir, none in the cron dir, new content written (rc=$RC: $(cat "$RUN_BASE/out"))"

# P2: a backup that cannot be taken stops the write (backup dir is a plain file).
reset_run
printf '%s\n' "$OLD_CONTENT" > "$CRON_FILE"
cp -p "$CRON_FILE" "$RUN_BASE/old-copy"
: > "$BACKUPS"
run_installer; RC=$?
{ [ "$RC" -ne 0 ] && cmp -s "$CRON_FILE" "$RUN_BASE/old-copy"; } \
	&& ok "install P2: backup dir unwritable -> exit non-zero and the cron is left as it was" \
	|| bad "install P2: backup dir unwritable -> exit non-zero and the cron is left as it was (rc=$RC)"
rm -f "$BACKUPS"

# P5: root is demanded only when the target is the live /etc/cron.d path.
# (A non-root run that falls back to the live path must stop at exit 2 before
# anything is written; skipped when this suite itself runs as root.)
if [ "$(id -u)" -ne 0 ]; then
	reset_run
	env -u FYD_ANCHOR_PUBLISH_HEALTH_CRON FYD_BACKUP_DIR="$BACKUPS" FYD_REPO_PATH="$FAKE_REPO" FYD_CRON_USER=cronuser \
		bash "$INSTALLER" > "$RUN_BASE/out" 2>&1; RC=$?
	{ [ "$RC" -eq 2 ] && [ ! -e "$BACKUPS" ]; } \
		&& ok "install P5: live target (env unset) as non-root -> exit 2, nothing written" \
		|| bad "install P5: live target (env unset) as non-root -> exit 2, nothing written (rc=$RC)"
	FYD_ANCHOR_PUBLISH_HEALTH_CRON="" FYD_BACKUP_DIR="$BACKUPS" FYD_REPO_PATH="$FAKE_REPO" FYD_CRON_USER=cronuser \
		bash "$INSTALLER" > "$RUN_BASE/out" 2>&1; RC=$?
	{ [ "$RC" -eq 2 ] && [ ! -e "$BACKUPS" ]; } \
		&& ok "install P5: empty target env falls back to the live path -> exit 2 (root required)" \
		|| bad "install P5: empty target env falls back to the live path -> exit 2 (root required) (rc=$RC)"
else
	ok "install P5: skipped (suite runs as root)"
fi

echo "test-install-metal-anchor-publish-health-cron.sh summary: PASS=$PASS  FAIL=$FAIL"
if [ "$FAIL" -eq 0 ]; then
	echo "RESULT: PASS"
	exit 0
fi
echo "RESULT: FAIL"
exit 1
