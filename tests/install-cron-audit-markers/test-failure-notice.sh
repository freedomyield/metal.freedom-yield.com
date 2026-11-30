#!/usr/bin/env bash
# test-failure-notice.sh — the failure-notice call that scripts/install-cron-audit-markers.sh puts after the end marker
# (docs/CRON_CONVENTIONS.md 7). R1-R6 are the properties the mutation runs break; see the lane A2 brief.
#
# CHAIN: none — runs against a temp dir via FYD_CRON_DIR / FYD_BACKUP_DIR; /etc/cron.d is never touched.
# Usage: bash tests/install-cron-audit-markers/test-failure-notice.sh
set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "$REPO_ROOT/tests/lib/assert.sh"
INSTALLER="${REPO_ROOT}/scripts/install-cron-audit-markers.sh"
CHECKER="${REPO_ROOT}/scripts/check-cron-file.sh"

HEADER=$'SHELL=/bin/bash\nPATH=/usr/local/bin:/usr/bin:/bin\nFY_LIVE=1'
CALL_PREFIX="bash ${REPO_ROOT}/scripts/notify-cron-rc.sh"

DIR=""
BK=""
# mkfile <name> <command line> — one cron file: header + one command line.
mkfile() { printf '%s\n%s\n' "$HEADER" "$2" > "$DIR/$1"; }
# line_of <name> — the command line (4th line) of a fixture.
line_of() { sed -n '4p' "$DIR/$1"; }
# calls_in <name> — how many notice calls the file holds.
calls_in() { grep -o 'notify-cron-rc.sh' "$DIR/$1" | wc -l | tr -d '[:space:]'; }

setup() {
	DIR="$(mktemp -d "${TMPDIR:-/tmp}/cron-notice-test.XXXXXX")"
	BK="$(mktemp -d "${TMPDIR:-/tmp}/cron-notice-bk.XXXXXX")"
	local mk='{ echo "=== NAME start $(date -u +\%FT\%TZ) ==="; bash /x/run.sh; rc=$?; echo "=== NAME end $(date -u +\%FT\%TZ) rc=$rc ==="; ENDTAIL} >> /home/cronuser/metal.freedom-yield.com/logs/x.log 2>&1'
	mkfile metal-bare '0 1 * * * cronuser bash /x/run.sh >> /home/cronuser/metal.freedom-yield.com/logs/x.log 2>&1'
	# metal-marked: markers + rc, no call (R2). metal-done: already has the right call.
	printf '%s\n0 2 * * * cronuser %s\n' "$HEADER" "$(sed 's/NAME/metal-marked/g; s/ENDTAIL//' <<<"$mk")" > "$DIR/metal-marked"
	printf '%s\n0 3 * * * cronuser %s\n' "$HEADER" "$(sed "s|NAME|metal-done|g; s|ENDTAIL|${CALL_PREFIX} metal-done \"\$rc\"; |" <<<"$mk")" > "$DIR/metal-done"
	# the call names another job
	printf '%s\n0 4 * * * cronuser %s\n' "$HEADER" "$(sed "s|NAME|metal-wrongjob|g; s|ENDTAIL|${CALL_PREFIX} metal-other \"\$rc\"; |" <<<"$mk")" > "$DIR/metal-wrongjob"
	# shapes that are not unique
	mkfile metal-tworedir '0 5 * * * cronuser bash /x/a.sh >> /var/log/a.log 2>&1 && bash /x/b.sh >> /var/log/b.log 2>&1'
	printf '%s\n0 6 * * * cronuser %s\n' "$HEADER" "$(sed 's/NAME/metal-twoend/g; s/ENDTAIL//; s|rc=\$rc ===";|rc=$rc ==="; echo "=== again end ===";|' <<<"$mk")" > "$DIR/metal-twoend"
	printf '%s\n0 7 * * * cronuser %s\n' "$HEADER" 'echo "=== metal-nobrace start ==="; bash /x/run.sh; rc=$?; echo "=== metal-nobrace end rc=$rc ===" >> /home/cronuser/metal.freedom-yield.com/logs/x.log 2>&1' > "$DIR/metal-nobrace"
	# a name outside the job-name shape (underscore is a valid cron.d name, not a valid job name)
	mkfile metal-bad_name '0 8 * * * cronuser bash /x/run.sh >> /home/cronuser/metal.freedom-yield.com/logs/x.log 2>&1'
	cp "$DIR/metal-bare" "$DIR/metal-bare.bak"
}
teardown() { rm -rf "$DIR" "$BK"; }
run_installer() { FYD_CRON_DIR="$DIR" FYD_BACKUP_DIR="$BK" bash "$INSTALLER" "$@"; }
snap() { local f; for f in "$DIR"/*; do printf '%s\n' "$f"; cat "$f"; done; }

# ---- dry-run: writes nothing, makes no backup, prints a diff ------------------
setup
BEFORE="$(snap)"
OUT="$(run_installer --dry-run 2>&1)"
[ "$(snap)" = "$BEFORE" ] && t_pass "R4 dry-run: no file changed" || t_fail "R4 dry-run: no file changed"
[ -z "$(ls "$BK")" ] && t_pass "R4 dry-run: no backup written" || t_fail "R4 dry-run: no backup written"
grep -q '^--- a/metal-bare$' <<<"$OUT" && grep -q '^+++ b/metal-bare$' <<<"$OUT" \
	&& t_pass "R4 dry-run: unified diff printed for a bare line" || t_fail "R4 dry-run: unified diff printed for a bare line" "$OUT"
grep -qF "+0 2 * * * cronuser" <<<"$OUT" && grep -qF "${CALL_PREFIX} metal-marked \"\$rc\"; }" <<<"$OUT" \
	&& t_pass "R4 dry-run: diff shows the call added to a marked line" || t_fail "R4 dry-run: diff shows the call added to a marked line"
grep -q '^+++ b/metal-done$' <<<"$OUT" \
	&& t_fail "R4 dry-run: no diff for a line that already has the call" || t_pass "R4 dry-run: no diff for a line that already has the call"
teardown

# ---- apply ---------------------------------------------------------------------
setup
KEEP="metal-done metal-wrongjob metal-tworedir metal-twoend metal-nobrace metal-bad_name metal-bare.bak"
KEEP0="$(mktemp -d "${TMPDIR:-/tmp}/cron-notice-keep.XXXXXX")"
for k in $KEEP; do cp "$DIR/$k" "$KEEP0/$k"; done
OUT="$(run_installer 2>&1)"; RC=$?
[ "$RC" -eq 0 ] && t_pass "apply: exit 0" || t_fail "apply: exit 0" "rc=$RC"

# R1: a bare line gets markers, rc and exactly one call right after the end marker
[ "$(calls_in metal-bare)" -eq 1 ] && grep -qF "rc=\$rc ===\"; ${CALL_PREFIX} metal-bare \"\$rc\"; } >> /home/cronuser/metal.freedom-yield.com/logs/x.log 2>&1" "$DIR/metal-bare" \
	&& t_pass "R1 bare line: one call after the end marker, before the brace" || t_fail "R1 bare line: one call after the end marker, before the brace" "$(line_of metal-bare)"
# R2: markers already there, call missing -> only the call is added
[ "$(calls_in metal-marked)" -eq 1 ] && grep -qF "rc=\$rc ===\"; ${CALL_PREFIX} metal-marked \"\$rc\"; } >> /home/cronuser/metal.freedom-yield.com/logs/x.log 2>&1" "$DIR/metal-marked" \
	&& t_pass "R2 marked line without a call: one call added" || t_fail "R2 marked line without a call: one call added" "$(line_of metal-marked)"
grep -qF 'bash /x/run.sh; rc=$?; echo' "$DIR/metal-marked" \
	&& t_pass "R2 marked line: the rest of the line is untouched" || t_fail "R2 marked line: the rest of the line is untouched"
# R6: the job name is the file's basename (checked on the exact text, for every fixed file)
for n in metal-bare metal-marked; do
	grep -qF "notify-cron-rc.sh ${n} \"\$rc\";" "$DIR/$n" \
		&& t_pass "R6 $n: job name is the basename" || t_fail "R6 $n: job name is the basename"
done
# already fine / not unique / bad name / sidecar: byte-identical, never a second call
for k in $KEEP; do
	cmp -s "$DIR/$k" "$KEEP0/$k" && t_pass "R5 $k: left byte-identical" || t_fail "R5 $k: left byte-identical"
done
[ "$(calls_in metal-done)" -eq 1 ] && t_pass "R3 line with the call: still exactly one call" || t_fail "R3 line with the call: still exactly one call"
for k in metal-wrongjob metal-tworedir metal-twoend metal-nobrace metal-bad_name; do
	grep -q "warn:    ${k} " <<<"$OUT" && t_pass "R5 $k: reported as needing operator review" || t_fail "R5 $k: reported as needing operator review" "$OUT"
done
grep -q 'needs operator review 5' <<<"$OUT" && t_pass "R5 summary counts 5 for review" || t_fail "R5 summary counts 5 for review" "$OUT"
grep -q 'skipped (not cron-executed) 1' <<<"$OUT" && t_pass "sidecar .bak: still skipped" || t_fail "sidecar .bak: still skipped"
# the fixed files pass the repo's own lint in full
for n in metal-bare metal-marked; do
	bash "$CHECKER" "$DIR/$n" >/dev/null 2>&1 && t_pass "lint: $n passes check-cron-file.sh" || t_fail "lint: $n passes check-cron-file.sh"
done

# R3: a second run changes nothing and fixes nothing
SNAP2="$(snap)"
OUT2="$(run_installer 2>&1)"
[ "$(snap)" = "$SNAP2" ] && t_pass "R3 second run: every file identical" || t_fail "R3 second run: every file identical"
[ "$(calls_in metal-bare)" -eq 1 ] && [ "$(calls_in metal-marked)" -eq 1 ] \
	&& t_pass "R3 second run: still exactly one call per file" || t_fail "R3 second run: still exactly one call per file"
grep -q 'summary: fixed 0,' <<<"$OUT2" && t_pass "R3 second run: summary says fixed 0" || t_fail "R3 second run: summary says fixed 0" "$OUT2"
teardown
rm -rf "$KEEP0"

# ---- F1: a file with no FY_LIVE=1 line is never given the call (it would run DRY and stay silent) --------
DIR="$(mktemp -d "${TMPDIR:-/tmp}/cron-notice-live.XXXXXX")"
BK="$(mktemp -d "${TMPDIR:-/tmp}/cron-notice-livebk.XXXXXX")"
NOLIVE=$'SHELL=/bin/bash\nPATH=/usr/local/bin:/usr/bin:/bin'
MARKED='{ echo "=== X start $(date -u +\%FT\%TZ) ==="; bash /x/run.sh; rc=$?; echo "=== X end $(date -u +\%FT\%TZ) rc=$rc ==="; } >> /home/cronuser/metal.freedom-yield.com/logs/x.log 2>&1'
printf '%s\n0 1 * * * cronuser %s\n' "$NOLIVE" "${MARKED//X/metal-nolive}" > "$DIR/metal-nolive"
printf '%s\n0 2 * * * cronuser bash /x/run.sh >> /home/cronuser/metal.freedom-yield.com/logs/x.log 2>&1\n' "$NOLIVE" > "$DIR/metal-nolivebare"
printf '%s\n0 3 * * * cronuser %s\n' "$HEADER" "${MARKED//X/metal-done}" > "$DIR/metal-fix"
printf '%s\n0 4 * * * cronuser %s\n' "$HEADER" "${MARKED//X/metal-done}" | sed "s|rc=\$rc ===\"; }|rc=\$rc ===\"; ${CALL_PREFIX} metal-done \"\$rc\"; }|" > "$DIR/metal-done"
mkdir "$DIR/ref"; cp "$DIR/metal-nolive" "$DIR/metal-nolivebare" "$DIR/metal-done" "$DIR/ref/"
OUT="$(run_installer --dry-run 2>&1)"
for n in metal-nolive metal-nolivebare; do
	cmp -s "$DIR/$n" "$DIR/ref/$n" && grep -q "warn:    ${n} " <<<"$OUT" && ! grep -q "^+++ b/${n}\$" <<<"$OUT" \
		&& t_pass "F1 dry-run $n: no diff, warned" || t_fail "F1 dry-run $n: no diff, warned" "$OUT"
done
rm -rf "$DIR/ref"; mkdir "$DIR/ref"; cp "$DIR/metal-nolive" "$DIR/metal-nolivebare" "$DIR/ref/"
OUT="$(run_installer 2>&1)"; RC=$?
[ "$RC" -eq 0 ] && t_pass "F1 apply: exit 0" || t_fail "F1 apply: exit 0" "rc=$RC"
for n in metal-nolive metal-nolivebare; do
	cmp -s "$DIR/$n" "$DIR/ref/$n" && t_pass "F1 apply $n (no FY_LIVE=1): byte-identical" || t_fail "F1 apply $n (no FY_LIVE=1): byte-identical"
	grep -q "warn:    ${n} .*FY_LIVE=1" <<<"$OUT" && t_pass "F1 apply $n: warn names the missing FY_LIVE=1" || t_fail "F1 apply $n: warn names the missing FY_LIVE=1" "$OUT"
done
grep -q 'needs operator review 2' <<<"$OUT" && grep -q 'fixed 1,' <<<"$OUT" \
	&& t_pass "F1 summary: review 2, fixed 1 (the file with FY_LIVE=1)" || t_fail "F1 summary: review 2, fixed 1" "$OUT"
grep -q 'notify-cron-rc.sh metal-fix "\$rc"' "$DIR/metal-fix" && bash "$CHECKER" "$DIR/metal-fix" >/dev/null 2>&1 \
	&& t_pass "F1 a file with FY_LIVE=1 is still fixed and passes lint" || t_fail "F1 a file with FY_LIVE=1 is still fixed and passes lint"
grep -q "ok:      metal-done" <<<"$OUT" && ! grep -q "warn:    metal-done" <<<"$OUT" \
	&& t_pass "F1 metal-done (call present): ok, not warned" || t_fail "F1 metal-done (call present): ok, not warned" "$OUT"
teardown

t_summary failure-notice
[ "$FAIL" -eq 0 ] && { echo "RESULT: PASS"; exit 0; }
echo "RESULT: FAIL"
exit 1
