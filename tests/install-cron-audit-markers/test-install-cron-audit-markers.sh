#!/usr/bin/env bash
# test-install-cron-audit-markers.sh — suite for
# scripts/install-cron-audit-markers.sh (H2 task, 2026-08-06).
#
# CHAIN: none — the installer runs against a tempdir via FYD_CRON_DIR (root
#        requirement waived in harness mode); /etc/cron.d is never touched.
#
# Usage:
#   bash tests/install-cron-audit-markers/test-install-cron-audit-markers.sh
#
# Exit codes:
#   0  all cases PASS
#   1  any case FAILED

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "$REPO_ROOT/tests/lib/assert.sh"
INSTALLER="${REPO_ROOT}/scripts/install-cron-audit-markers.sh"
CHECKER="${REPO_ROOT}/scripts/check-cron-file.sh"

if [ ! -f "$INSTALLER" ]; then
	echo "FATAL: installer not found at $INSTALLER" >&2
	exit 1
fi

ok()  { t_pass "$1"; }
bad() { t_fail "$1"; }

# ---- fixtures ---------------------------------------------------------------
DIR=""
BK=""
. "$REPO_ROOT/tests/lib/tmpdir-guard.sh"
setup() {
	DIR="$(tg_make_tmpdir cron-markers-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
	BK="$(tg_make_tmpdir cron-markers-bk)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }

	# real production defect shape, quoted verbatim in the H2 brief: a
	# 3-command && chain whose >> redirect only ever covered the last
	# command (node-info.sh's own stdout/stderr never reached the log).
	cat > "$DIR/metal-node-info" <<'EOF'
SHELL=/bin/bash
PATH=/usr/local/bin:/usr/bin:/bin
FY_LIVE=1
*/5 * * * * cronuser cd /home/cronuser/metal.freedom-yield.com && bash scripts/node-info.sh && bash scripts/push-to-web-host.sh validator.json >> /var/log/node-info.log 2>&1
EOF

	# single command, no && chain, but still no markers (Rule 3 still
	# requires them for any line with >>) — the metal-server-status shape.
	cat > "$DIR/metal-server-status" <<'EOF'
SHELL=/bin/bash
PATH=/usr/local/bin:/usr/bin:/bin
FY_LIVE=1
* * * * * cronuser bash /home/cronuser/metal.freedom-yield.com/scripts/server-status.sh >> /var/log/server-status.log 2>&1
EOF

	# fully compliant already — must remain byte-identical.
	cat > "$DIR/metal-compliant" <<'EOF'
SHELL=/bin/bash
PATH=/usr/local/bin:/usr/bin:/bin
FY_LIVE=1
0 5 * * * cronuser { echo "=== metal-compliant start $(date -u +\%FT\%TZ) ==="; bash scripts/x.sh; rc=$?; echo "=== metal-compliant end $(date -u +\%FT\%TZ) rc=$rc ==="; } >> /home/cronuser/metal.freedom-yield.com/logs/x.log 2>&1
EOF

	# since 2026-11-30 "compliant" also means the failure-notice call sits
	# right after the end marker (docs/CRON_CONVENTIONS.md 7).
	NOTICE_CALL="bash ${REPO_ROOT}/scripts/notify-cron-rc.sh metal-compliant \"\$rc\";"
	sed -i.sedbak "s|rc=\$rc ===\"; }|rc=\$rc ===\"; ${NOTICE_CALL} }|" "$DIR/metal-compliant"
	rm -f "$DIR/metal-compliant.sedbak"

	# no >> at all (logger pipe) and no failure-notice call — the installer
	# cannot add a call to the logger form, so the file stays untouched and is
	# reported for operator review (2026-11-30; it used to count as compliant).
	cat > "$DIR/metal-host-drift" <<'EOF'
SHELL=/bin/bash
PATH=/usr/local/bin:/usr/bin:/bin
FY_LIVE=1
15 5 * * * cronuser bash /home/cronuser/metal.freedom-yield.com/scripts/check-host-drift.sh 2>&1 | logger -t host-drift
EOF

	# ambiguous partial marker attempt (has "echo" but no brace group /
	# rc capture) — must be left untouched, whole file flagged for
	# operator review, never guessed at.
	cat > "$DIR/metal-partial" <<'EOF'
SHELL=/bin/bash
PATH=/usr/local/bin:/usr/bin:/bin
0 3 * * * cronuser echo "start"; bash scripts/y.sh >> /var/log/y.log 2>&1
EOF

	# pipe-form Rule 2 violation: an unwrapped && chain piped straight to
	# logger, no >> anywhere on the line. Before the 2026-08-14 fix,
	# line_is_compliant() only ever looked at whether the line contained
	# `>>` and returned "compliant" immediately when it did not — so this
	# genuinely-broken, unwrapped chain (only the last command's output
	# reaches the tag; the earlier one is dropped, the exact defect Rule 2
	# exists to catch) was silently reported "ok: ... (no fix needed)"
	# instead of the "needs operator review" this installer gives every
	# other shape it cannot safely auto-fix. This script never learned to
	# REWRITE the pipe form (fix_line() only knows >>), so the correct
	# post-fix behavior is the review path, not a fix — same as
	# metal-partial above.
	cat > "$DIR/metal-pipe-chain" <<'EOF'
SHELL=/bin/bash
PATH=/usr/local/bin:/usr/bin:/bin
FY_LIVE=1
10 7 * * * cronuser cd /home/cronuser/metal.freedom-yield.com && bash scripts/check-anomalies.sh 2>&1 | logger -t anomalies-pipe-chain
EOF

	# freedom-yield-* orphan (no repo installer) — must be in scope. Real
	# deployed shape (confirmed on host, 2026-08-14 — see
	# docs/CRON_CONVENTIONS.md's "Alternative form: piping to logger"
	# section): a single bash -c "..." invocation piped to logger, NOT a
	# plain >>-redirecting command. The && chain inside bash -c's own
	# quoted argument is opaque to cron (a single token from its
	# perspective), so this line has no >> and no top-level && for Rule
	# 2 to check — it is already fully compliant and this installer must
	# leave it untouched, the same as metal-host-drift above.
	cat > "$DIR/freedom-yield-peer-geo" <<'EOF'
0 6 * * * cronuser bash -c "cd /home/cronuser/metal.freedom-yield.com && python3 scripts/peer-geo.py && bash scripts/push-to-web-host.sh peer-geo.json" 2>&1 | logger -t peer-geo
EOF

	# other project's file — out of scope, must never be touched.
	cat > "$DIR/otherproj-job" <<'EOF'
15 3 * * * someone bash /other/project.sh >> /var/log/other.log 2>&1
EOF

	# sidecar filenames (real 2026-08-06 defect classes seen with the
	# sibling install-cron-env-headers.sh) — cron.d never executes these;
	# "fixing" one would corrupt a point-in-time record.
	cp "$DIR/metal-node-info" "$DIR/metal-node-info.bak-20260101-000000"
	cp "$DIR/metal-node-info" "$DIR/metal-node-info.disabled"
	cp "$DIR/metal-node-info" "$DIR/metal-node-info.orig"
}
teardown() { tg_remove_tmpdir "$DIR"; tg_remove_tmpdir "$BK"; DIR=""; BK=""; }

run_installer() {
	FYD_CRON_DIR="$DIR" FYD_BACKUP_DIR="$BK" bash "$INSTALLER" "$@"
}

# ---- case 1: dry-run reports but modifies nothing ---------------------------
setup
BEFORE_NI="$(cat "$DIR/metal-node-info")"
BEFORE_SS="$(cat "$DIR/metal-server-status")"
OUT="$(run_installer --dry-run 2>&1)"
RC=$?
[ "$RC" -eq 0 ] \
	&& ok "dry-run: exit 0" \
	|| bad "dry-run: exit 0 (actual=$RC)"
[ "$(cat "$DIR/metal-node-info")" = "$BEFORE_NI" ] \
	&& ok "dry-run: chain file unmodified" \
	|| bad "dry-run: chain file unmodified"
[ "$(cat "$DIR/metal-server-status")" = "$BEFORE_SS" ] \
	&& ok "dry-run: single-command file unmodified" \
	|| bad "dry-run: single-command file unmodified"
echo "$OUT" | grep -q 'would fix: metal-node-info' \
	&& ok "dry-run: reports would-fix for chain file" \
	|| bad "dry-run: reports would-fix for chain file (out: $OUT)"
echo "$OUT" | grep -q 'would fix: metal-server-status' \
	&& ok "dry-run: reports would-fix for single-command file" \
	|| bad "dry-run: reports would-fix for single-command file"
[ -e "$BK/metal-node-info" ] \
	&& bad "dry-run: no backup written" \
	|| ok "dry-run: no backup written"
teardown

# ---- case 2: apply fixes the chain (real production defect shape) -----------
setup
run_installer >/dev/null 2>&1
RC=$?
[ "$RC" -eq 0 ] \
	&& ok "apply: exit 0" \
	|| bad "apply: exit 0 (actual=$RC)"
grep -qE 'echo "=== metal-node-info start' "$DIR/metal-node-info" \
	&& ok "apply: start marker added to chain file" \
	|| bad "apply: start marker added to chain file"
grep -qE 'echo "=== metal-node-info end' "$DIR/metal-node-info" \
	&& ok "apply: end marker added to chain file" \
	|| bad "apply: end marker added to chain file"
grep -qE 'rc=\$\?' "$DIR/metal-node-info" \
	&& ok "apply: rc=\$? capture added to chain file" \
	|| bad "apply: rc=\$? capture added to chain file"
grep -qE '\{[^}]*&&[^{]*\}[[:space:]]*>>' "$DIR/metal-node-info" \
	&& ok "apply: chain now brace-wrapped covering the whole && chain" \
	|| bad "apply: chain now brace-wrapped covering the whole && chain"
teardown

# ---- case 3: apply fixes the single-command (no &&) shape too ---------------
setup
run_installer >/dev/null 2>&1
grep -qE 'echo "=== metal-server-status start' "$DIR/metal-server-status" \
	&& grep -qE 'echo "=== metal-server-status end' "$DIR/metal-server-status" \
	&& grep -qE 'rc=\$\?' "$DIR/metal-server-status" \
	&& ok "apply: single-command file gets markers + rc capture too" \
	|| bad "apply: single-command file gets markers + rc capture too (content: $(cat "$DIR/metal-server-status"))"
teardown

# ---- case 4: command body / schedule / user / log target are unchanged ------
setup
run_installer >/dev/null 2>&1
FIXED="$(cat "$DIR/metal-node-info" | grep '\*/5')"
echo "$FIXED" | grep -qF '*/5 * * * * cronuser' \
	&& ok "invariance: schedule + user unchanged" \
	|| bad "invariance: schedule + user unchanged (line: $FIXED)"
echo "$FIXED" | grep -qF 'cd /home/cronuser/metal.freedom-yield.com && bash scripts/node-info.sh && bash scripts/push-to-web-host.sh validator.json' \
	&& ok "invariance: full && command chain preserved verbatim" \
	|| bad "invariance: full && command chain preserved verbatim (line: $FIXED)"
echo "$FIXED" | grep -qF '>> /var/log/node-info.log 2>&1' \
	&& ok "invariance: redirect target + fd redirection unchanged" \
	|| bad "invariance: redirect target + fd redirection unchanged (line: $FIXED)"
teardown

# ---- case 5: fixed file passes check-cron-file.sh in full ------------------
setup
run_installer >/dev/null 2>&1
if [ -x "$CHECKER" ]; then
	bash "$CHECKER" "$DIR/metal-node-info" >$BK/lint-ni.txt 2>&1
	RC=$?
	[ "$RC" -eq 0 ] \
		&& ok "lint: fixed chain file passes check-cron-file.sh in full" \
		|| bad "lint: fixed chain file passes check-cron-file.sh in full (rc=$RC, out: $(cat $BK/lint-ni.txt))"
	bash "$CHECKER" "$DIR/metal-server-status" >$BK/lint-ss.txt 2>&1
	RC=$?
	[ "$RC" -eq 0 ] \
		&& ok "lint: fixed single-command file passes check-cron-file.sh in full" \
		|| bad "lint: fixed single-command file passes check-cron-file.sh in full (rc=$RC, out: $(cat $BK/lint-ss.txt))"
else
	echo "SKIP  lint cases (check-cron-file.sh not executable)"
fi
teardown

# ---- case 6: already-compliant file stays byte-identical; no backup --------
setup
CBEFORE="$(cat "$DIR/metal-compliant")"
run_installer >/dev/null 2>&1
[ "$(cat "$DIR/metal-compliant")" = "$CBEFORE" ] \
	&& ok "compliant file: byte-identical after apply" \
	|| bad "compliant file: byte-identical after apply"
[ -e "$BK/metal-compliant" ] \
	&& bad "compliant file: no backup entry" \
	|| ok "compliant file: no backup entry"
teardown

# ---- case 7: a logger file without the call is untouched and reported for review
#              (expectation changed 2026-11-30: it was counted as compliant) ---
setup
HBEFORE="$(cat "$DIR/metal-host-drift")"
OUT="$(run_installer 2>&1)"
[ "$(cat "$DIR/metal-host-drift")" = "$HBEFORE" ] \
	&& ok "logger-pipe file: byte-identical (the installer cannot add a call to the logger form)" \
	|| bad "logger-pipe file: byte-identical (the installer cannot add a call to the logger form)"
echo "$OUT" | grep -q 'warn:    metal-host-drift ' \
	&& ok "logger-pipe file without a call: reported for operator review" \
	|| bad "logger-pipe file without a call: reported for operator review (out: $OUT)"
[ -e "$BK/metal-host-drift" ] \
	&& bad "logger-pipe file: no backup entry" \
	|| ok "logger-pipe file: no backup entry"
teardown

# ---- case 8: ambiguous partial-marker line -> whole file untouched, warned -
setup
PBEFORE="$(cat "$DIR/metal-partial")"
OUT="$(run_installer 2>&1)"
[ "$(cat "$DIR/metal-partial")" = "$PBEFORE" ] \
	&& ok "ambiguous line: file left byte-identical" \
	|| bad "ambiguous line: file left byte-identical"
echo "$OUT" | grep -q 'warn:.*metal-partial.*operator review required' \
	&& ok "ambiguous line: warn names the file + reason" \
	|| bad "ambiguous line: warn names the file + reason (out: $OUT)"
echo "$OUT" | grep -qF 'echo "start"; bash scripts/y.sh >> /var/log/y.log 2>&1' \
	&& ok "ambiguous line: the offending line itself is echoed for review" \
	|| bad "ambiguous line: the offending line itself is echoed for review"
echo "$OUT" | grep -q 'needs operator review 4' \
	&& ok "ambiguous line: summary counts 4 for operator review (metal-partial + metal-pipe-chain + the two logger files without a call)" \
	|| bad "ambiguous line: summary counts 4 for operator review (out: $OUT)"
[ -e "$BK/metal-partial" ] \
	&& bad "ambiguous line: no backup entry (file untouched)" \
	|| ok "ambiguous line: no backup entry (file untouched)"
teardown

# ---- case 8b: pipe-form Rule 2 violation -> flagged for review, not silently
#               marked compliant, and never auto-"fixed" into a wrong shape --
setup
CBEFORE_PC="$(cat "$DIR/metal-pipe-chain")"
OUT="$(run_installer 2>&1)"
[ "$(cat "$DIR/metal-pipe-chain")" = "$CBEFORE_PC" ] \
	&& ok "pipe-chain: file left byte-identical (this installer cannot rewrite pipe form)" \
	|| bad "pipe-chain: file left byte-identical"
echo "$OUT" | grep -qF 'ok:      metal-pipe-chain (no fix needed)' \
	&& bad "pipe-chain: must NOT be silently reported as already compliant" \
	|| ok "pipe-chain: not silently reported as already compliant"
echo "$OUT" | grep -q 'warn:.*metal-pipe-chain.*operator review required' \
	&& ok "pipe-chain: warn names the file + reason" \
	|| bad "pipe-chain: warn names the file + reason (out: $OUT)"
echo "$OUT" | grep -qF 'cd /home/cronuser/metal.freedom-yield.com && bash scripts/check-anomalies.sh 2>&1 | logger -t anomalies-pipe-chain' \
	&& ok "pipe-chain: the offending line itself is echoed for review" \
	|| bad "pipe-chain: the offending line itself is echoed for review (out: $OUT)"
[ -e "$BK/metal-pipe-chain" ] \
	&& bad "pipe-chain: no backup entry (file untouched)" \
	|| ok "pipe-chain: no backup entry (file untouched)"
teardown

# ---- case 9: freedom-yield-* prefix is in scope; its (bash -c | logger) file has
#              no failure-notice call, so it is reported for review, untouched
#              (expectation changed 2026-11-30: it was "already compliant") ----
setup
FYBEFORE="$(cat "$DIR/freedom-yield-peer-geo")"
OUT="$(run_installer 2>&1)"
[ "$(cat "$DIR/freedom-yield-peer-geo")" = "$FYBEFORE" ] \
	&& ok "freedom-yield-*: byte-identical (the installer cannot add a call to the logger form)" \
	|| bad "freedom-yield-*: byte-identical (the installer cannot add a call to the logger form) (content: $(cat "$DIR/freedom-yield-peer-geo"))"
echo "$OUT" | grep -q 'warn:    freedom-yield-peer-geo ' \
	&& ok "freedom-yield-*: prefix is in scope (installer actually examined it, reported it for review)" \
	|| bad "freedom-yield-*: prefix is in scope (out: $OUT)"
[ -e "$BK/freedom-yield-peer-geo" ] \
	&& bad "freedom-yield-*: no backup entry (file untouched)" \
	|| ok "freedom-yield-*: no backup entry (file untouched)"
teardown

# ---- case 10: other-project file stays out of scope, untouched -------------
setup
OBEFORE="$(cat "$DIR/otherproj-job")"
run_installer >/dev/null 2>&1
[ "$(cat "$DIR/otherproj-job")" = "$OBEFORE" ] \
	&& ok "non-metal/freedom-yield file out of scope, untouched" \
	|| bad "non-metal/freedom-yield file out of scope, untouched"
teardown

# ---- case 11: sidecar filenames are skipped loudly, never mutated ----------
setup
B1="$(cat "$DIR/metal-node-info.bak-20260101-000000")"
B2="$(cat "$DIR/metal-node-info.disabled")"
B3="$(cat "$DIR/metal-node-info.orig")"
OUT="$(run_installer 2>&1)"
[ "$(cat "$DIR/metal-node-info.bak-20260101-000000")" = "$B1" ] \
	&& ok "sidecar: .bak-<ts> file unmodified" \
	|| bad "sidecar: .bak-<ts> file unmodified"
[ "$(cat "$DIR/metal-node-info.disabled")" = "$B2" ] \
	&& ok "sidecar: .disabled file unmodified" \
	|| bad "sidecar: .disabled file unmodified"
[ "$(cat "$DIR/metal-node-info.orig")" = "$B3" ] \
	&& ok "sidecar: .orig file unmodified" \
	|| bad "sidecar: .orig file unmodified"
echo "$OUT" | grep -q 'skipped (not a cron-executed filename): metal-node-info.bak-20260101-000000' \
	&& ok "sidecar: skip reported for .bak-<ts>" \
	|| bad "sidecar: skip reported for .bak-<ts> (out: $OUT)"
echo "$OUT" | grep -q 'skipped (not a cron-executed filename): metal-node-info.disabled' \
	&& ok "sidecar: skip reported for .disabled" \
	|| bad "sidecar: skip reported for .disabled"
echo "$OUT" | grep -q 'skipped (not a cron-executed filename): metal-node-info.orig' \
	&& ok "sidecar: skip reported for .orig" \
	|| bad "sidecar: skip reported for .orig"
echo "$OUT" | grep -q 'skipped (not cron-executed) 3' \
	&& ok "sidecar: summary counts 3 skipped" \
	|| bad "sidecar: summary counts 3 skipped (out: $OUT)"
[ -e "$BK/metal-node-info.bak-20260101-000000" ] \
	&& bad "sidecar: no backup written for a skipped file" \
	|| ok "sidecar: no backup written for a skipped file"
teardown

# ---- case 12: backup preserves the pre-edit byte content --------------------
setup
ORIG="$(cat "$DIR/metal-node-info")"
run_installer >/dev/null 2>&1
[ -f "$BK/metal-node-info" ] && [ "$(cat "$BK/metal-node-info")" = "$ORIG" ] \
	&& ok "backup: pre-edit copy preserved for the fixed file" \
	|| bad "backup: pre-edit copy preserved for the fixed file"
teardown

# ---- case 13: idempotent — second run is a byte-identical no-op ------------
setup
run_installer >/dev/null 2>&1
SNAP_NI="$(cat "$DIR/metal-node-info")"
SNAP_SS="$(cat "$DIR/metal-server-status")"
OUT2="$(run_installer 2>&1)"
[ "$(cat "$DIR/metal-node-info")" = "$SNAP_NI" ] \
	&& ok "idempotent: chain file identical after second run" \
	|| bad "idempotent: chain file identical after second run"
[ "$(cat "$DIR/metal-server-status")" = "$SNAP_SS" ] \
	&& ok "idempotent: single-command file identical after second run" \
	|| bad "idempotent: single-command file identical after second run"
echo "$OUT2" | grep -q 'summary: fixed 0, already compliant 3, needs operator review 4, skipped (not cron-executed) 3' \
	&& ok "idempotent: second run reports fixed 0 / compliant 3 / review 4 / skipped 3" \
	|| bad "idempotent: second run reports fixed 0 / compliant 3 / review 4 / skipped 3 (out: $OUT2)"
teardown

# ---- case 14: unknown arg -> exit 1 ------------------------------------------
setup
run_installer --bogus >/dev/null 2>&1
RC=$?
[ "$RC" -eq 1 ] \
	&& ok "arg: unknown flag -> exit 1" \
	|| bad "arg: unknown flag -> exit 1 (actual=$RC)"
teardown

# ---- case 15: is_cron_executed_filename is REUSED (sourced), not duplicated -
# The H2 brief explicitly required reusing the existing guard rather than
# re-implementing it. Prove the installer actually sources
# scripts/lib/cron-filename-guard.sh (no inline `case "$1" in *[!A-Za-z...`
# pattern of its own) and that the shared lib's function is what gates the
# scope loop.
LIB="${REPO_ROOT}/scripts/lib/cron-filename-guard.sh"
[ -f "$LIB" ] \
	&& ok "reuse: shared lib scripts/lib/cron-filename-guard.sh exists" \
	|| bad "reuse: shared lib scripts/lib/cron-filename-guard.sh exists"
grep -qF 'is_cron_executed_filename() {' "$LIB" \
	&& ok "reuse: lib defines is_cron_executed_filename()" \
	|| bad "reuse: lib defines is_cron_executed_filename()"
grep -qE '^\s*\.\s+"\$\{SCRIPT_DIR\}/lib/cron-filename-guard\.sh"' "$INSTALLER" \
	&& ok "reuse: installer sources the shared lib" \
	|| bad "reuse: installer sources the shared lib"
grep -qE '^is_cron_executed_filename\(\)' "$INSTALLER" \
	&& bad "reuse: installer does NOT re-define is_cron_executed_filename() itself" \
	|| ok "reuse: installer does NOT re-define is_cron_executed_filename() itself"

# ---- case 16 (mutation check): the sourced guard, exercised directly -------
if bash -c "
	. '$LIB'
	is_cron_executed_filename 'metal-node-info.bak-20260101-000000' && exit 1
	is_cron_executed_filename 'metal-node-info.disabled' && exit 1
	is_cron_executed_filename 'metal-node-info.orig' && exit 1
	is_cron_executed_filename 'metal-node-info' || exit 1
	exit 0
"; then
	ok "mutation: sourced is_cron_executed_filename rejects sidecar names, accepts a normal one"
else
	bad "mutation: sourced is_cron_executed_filename rejects sidecar names, accepts a normal one"
fi

# ---- summary ------------------------------------------------------------------
t_summary install-cron-audit-markers
if [ "$FAIL" -eq 0 ]; then
	echo "RESULT: PASS"
	exit 0
fi
echo "RESULT: FAIL"
exit 1
