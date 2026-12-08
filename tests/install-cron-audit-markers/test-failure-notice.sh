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

. "$REPO_ROOT/tests/lib/tmpdir-guard.sh"
setup() {
	DIR="$(tg_make_tmpdir cron-notice-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
	BK="$(tg_make_tmpdir cron-notice-bk)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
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
teardown() { tg_remove_tmpdir "$DIR"; tg_remove_tmpdir "$BK"; }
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
KEEP0="$(tg_make_tmpdir cron-notice-keep)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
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
tg_remove_tmpdir "$KEEP0"

# ---- F1: a file with no FY_LIVE=1 line is never given the call (it would run DRY and stay silent) --------
DIR="$(tg_make_tmpdir cron-notice-live)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
BK="$(tg_make_tmpdir cron-notice-livebk)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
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

# ---- C2: the installer's verdict per command line and per file (P1-P11) ------------------------------------
# A line is KEEP only when markers + exactly one call for this job (right after the end marker, handled-codes list in the shape of
# notify-cron-rc.sh) are all there; a line without a call is auto-fixed only in the `>>` form; everything else is REVIEW.
# Every case runs on a one-file dir and checks: file bytes, the summary counts, no backup, and the warn line for a review.
V_JOB=metal-verdict
V_DIR="$(tg_make_tmpdir cron-verdict)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
V_BK="$(tg_make_tmpdir cron-verdict-bk)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
V_REF="$V_DIR.ref"
SINK_LOGGER='2>&1 | logger -t x'
SINK_APPEND='>> /home/cronuser/metal.freedom-yield.com/logs/x.log 2>&1'
# cron_line <job> <call text or empty> <sink> — the line shape the repo's installers write.
# shellcheck disable=SC2016
cron_line() { printf '0 1 * * * cronuser { echo "=== %s start $(date -u +\\%%FT\\%%TZ) ==="; bash /x/run.sh; rc=$?; echo "=== %s end $(date -u +\\%%FT\\%%TZ) rc=$rc ==="; %s} %s' "$1" "$1" "$2" "$3"; }
# call_text <job> <handled list with its leading space, or empty> — the call that goes right after the end marker.
# shellcheck disable=SC2016
call_text() { printf 'bash %s/scripts/notify-cron-rc.sh %s "$rc"%s; ' "$REPO_ROOT" "$1" "$2"; }
# put_file <header lines> <command line>... — one file named V_JOB, kept as a reference copy.
put_file() {
	local header="$1"; shift
	printf '%s\n' "$header" > "$V_DIR/$V_JOB"
	[ "$#" -gt 0 ] && printf '%s\n' "$@" >> "$V_DIR/$V_JOB"
	cp "$V_DIR/$V_JOB" "$V_REF"
}
# check_file <name> <compliant|review> — run the installer (apply) on the one-file dir and check the outcome.
check_file() {
	local name="$1" want="$2" out why="" counts
	tg_remove_tmpdir "$V_BK"
	out="$(FYD_CRON_DIR="$V_DIR" FYD_BACKUP_DIR="$V_BK" bash "$INSTALLER" 2>&1)" || why="exit $?"
	cmp -s "$V_DIR/$V_JOB" "$V_REF" || why="$why; file changed"
	[ -e "$V_BK" ] && why="$why; backup written"
	case "$want" in
		compliant) counts='fixed 0, already compliant 1, needs operator review 0,' ;;
		review) counts='fixed 0, already compliant 0, needs operator review 1,'
			grep -q "warn:    ${V_JOB} " <<<"$out" || why="$why; no warn line" ;;
	esac
	grep -qF "summary: $counts" <<<"$out" || why="$why; summary: $(grep '^summary:' <<<"$out")"
	if [ -z "$why" ]; then t_pass "$name"; else t_fail "$name" "$why"; fi
}
J="$V_JOB"
HDR="$HEADER"

# P1: the call with a handled-codes list is compliant, in the logger form and in the >> form (and the file stays byte-identical)
put_file "$HDR" "$(cron_line "$J" "$(call_text "$J" ' 2,4,5')" "$SINK_LOGGER")"; check_file "P1 logger line, call with handled codes: compliant" compliant
put_file "$HDR" "$(cron_line "$J" "$(call_text "$J" ' 2,4,5')" "$SINK_APPEND")"; check_file "P1 >> line, call with handled codes: compliant" compliant
put_file "$HDR" "$(cron_line "$J" "$(call_text "$J" ' 255')" "$SINK_LOGGER")"; check_file "P1 logger line, one handled code: compliant" compliant
# P2: the call without a list is compliant too
put_file "$HDR" "$(cron_line "$J" "$(call_text "$J" '')" "$SINK_LOGGER")"; check_file "P2 logger line, call without a list: compliant" compliant
put_file "$HDR" "$(cron_line "$J" "$(call_text "$J" '')" "$SINK_APPEND")"; check_file "P2 >> line, call without a list: compliant" compliant
# P3: three command lines, each with its right call
put_file "$HDR" "$(cron_line "$J" "$(call_text "$J" '')" "$SINK_LOGGER")" "$(cron_line "$J" "$(call_text "$J" ' 1,2')" "$SINK_LOGGER")" "$(cron_line "$J" "$(call_text "$J" ' 3')" "$SINK_APPEND")"
check_file "P3 three lines, each with its right call: compliant" compliant
# P4: a logger line without a call is never compliant and never rewritten (the installer only knows how to fix the >> form)
put_file "$HDR" '15 5 * * * cronuser bash /home/cronuser/metal.freedom-yield.com/scripts/check-host-drift.sh 2>&1 | logger -t host-drift'; check_file "P4 bare logger line without a call: review" review
put_file "$HDR" '0 6 * * * cronuser bash -c "cd /x && bash /x/a.sh && bash /x/b.sh" 2>&1 | logger -t peer-geo'; check_file "P4 bash -c logger line without a call: review" review
put_file "$HDR" "$(cron_line "$J" '' "$SINK_LOGGER")"; check_file "P4 marked logger line without a call: review" review
put_file "$HDR" '30 6 * * * cronuser bash /x/run.sh'; check_file "P4 line with no output target and no call: review" review
# P5: one line of three without a call
put_file "$HDR" "$(cron_line "$J" "$(call_text "$J" '')" "$SINK_LOGGER")" '15 5 * * * cronuser bash /x/run.sh 2>&1 | logger -t x' "$(cron_line "$J" "$(call_text "$J" '')" "$SINK_LOGGER")"
check_file "P5 three lines, the middle one has no call: review" review
# P6: the call names another job
put_file "$HDR" "$(cron_line "$J" "$(call_text metal-other ' 2')" "$SINK_LOGGER")"; check_file "P6 logger line, call for another job: review" review
put_file "$HDR" "$(cron_line "$J" "$(call_text metal-other '')" "$SINK_APPEND")"; check_file "P6 >> line, call for another job: review" review
put_file "$HDR" "$(cron_line "$J" "$(call_text "${J}x" '')" "$SINK_LOGGER")"; check_file "P6 logger line, call for a longer job name: review" review
# P7: a second call anywhere on the line (the first one is right, so only the count can catch it)
put_file "$HDR" "$(cron_line "$J" "$(call_text "$J" '')" "$SINK_LOGGER"); $(call_text "$J" '')"; check_file "P7 logger line, right call plus a second call after the brace: review" review
put_file "$HDR" "$(cron_line "$J" "$(call_text "$J" '')" "$SINK_APPEND"); $(call_text "$J" '')"; check_file "P7 >> line, right call plus a second call after the brace: review" review
put_file "$HDR" "$(cron_line "$J" "$(call_text "$J" '')$(call_text "$J" '')" "$SINK_LOGGER")"; check_file "P7 logger line, the call twice in a row: review" review
# P8: a handled-codes list in the wrong shape
for bad_list in '0,2' '2,' 'abc' '1000' '2 4' ',2' '02' '2,,4'; do
	put_file "$HDR" "$(cron_line "$J" "$(call_text "$J" " $bad_list")" "$SINK_LOGGER")"; check_file "P8 logger line, list '${bad_list}': review" review
done
put_file "$HDR" "$(cron_line "$J" "$(call_text "$J" ' 0,2')" "$SINK_APPEND")"; check_file "P8 >> line, list '0,2': review" review
put_file "$HDR" "$(cron_line "$J" "$(call_text "$J" '  2')" "$SINK_LOGGER")"; check_file "P8 logger line, two spaces before the list: review" review
# P9: every line is right but the file has no FY_LIVE=1 line (the notice would run DRY and stay silent)
NOLIVE_HDR=$'SHELL=/bin/bash\nPATH=/usr/local/bin:/usr/bin:/bin'
put_file "$NOLIVE_HDR" "$(cron_line "$J" "$(call_text "$J" ' 2')" "$SINK_LOGGER")"; check_file "P9 logger line, right call, no FY_LIVE=1: review" review
put_file "$NOLIVE_HDR" "$(cron_line "$J" "$(call_text "$J" '')" "$SINK_APPEND")"; check_file "P9 >> line, right call, no FY_LIVE=1: review" review
# P10: the handled-codes pattern copied into the installer is byte for byte the one in notify-cron-rc.sh
SRC_RE="$(grep -E "^readonly NOTIFY_CRON_RC_HANDLED_RE=" "$REPO_ROOT/scripts/notify-cron-rc.sh")"
COPY_RE="$(grep -E "^readonly NOTIFY_CRON_RC_HANDLED_RE=" "$INSTALLER")"
if [ -n "$SRC_RE" ] && [ "$SRC_RE" = "$COPY_RE" ]; then t_pass "P10 handled-codes pattern: the installer's copy equals notify-cron-rc.sh's"
else t_fail "P10 handled-codes pattern: the installer's copy equals notify-cron-rc.sh's" "src=[$SRC_RE] copy=[$COPY_RE]"; fi
# P11: the call is right but the markers are not (logger form: no start marker / no end echo / no rc=$?)
# shellcheck disable=SC2016
{
put_file "$HDR" "0 1 * * * cronuser { bash /x/run.sh; rc=\$?; echo \"=== ${J} end \$(date -u +\\%FT\\%TZ) rc=\$rc ===\"; $(call_text "$J" '')} ${SINK_LOGGER}"; check_file "P11 logger line without a start marker: review" review
put_file "$HDR" "0 1 * * * cronuser { echo \"=== ${J} start \$(date -u +\\%FT\\%TZ) ===\"; bash /x/run.sh; rc=\$?; echo \"=== ${J} rc=\$rc ===\"; $(call_text "$J" '')} ${SINK_LOGGER}"; check_file "P11 logger line without an end echo: review" review
put_file "$HDR" "0 1 * * * cronuser { echo \"=== ${J} start \$(date -u +\\%FT\\%TZ) ===\"; bash /x/run.sh; echo \"=== ${J} end \$(date -u +\\%FT\\%TZ) rc=\$rc ===\"; $(call_text "$J" '')} ${SINK_LOGGER}"; check_file "P11 logger line without rc=\$?: review" review
}
# the call sits somewhere else than right after the end marker
put_file "$HDR" "0 1 * * * cronuser { echo \"=== ${J} start ===\"; $(call_text "$J" '')bash /x/run.sh; rc=\$?; echo \"=== ${J} end rc=\$rc ===\"; } ${SINK_LOGGER}"; check_file "call before the markers: review" review
# the call is after the end marker but not right after it (another command sits between)
put_file "$HDR" "0 1 * * * cronuser { echo \"=== ${J} start ===\"; bash /x/run.sh; rc=\$?; echo \"=== ${J} end rc=\$rc ===\"; true; $(call_text "$J" '')} ${SINK_LOGGER}"; check_file "call after the end marker with another command between: review" review
tg_remove_tmpdir "$V_DIR"; tg_remove_tmpdir "$V_BK"; rm -rf "$V_REF"

# ---- C2: the cron files the repo's installers write are all compliant (read from the installers, not copied) ------
# Each installer's `<<CRON` heredoc is rendered with this checkout as REPO_PATH, put in a dir under the job name the installer gives it,
# and the audit installer is run on the dir with --dry-run: every one must be "already compliant" (the real shapes, logger and >>).
R_DIR="$(tg_make_tmpdir cron-real)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
R_COUNT=0
for inst in install-metal-anchor-publish-health-cron.sh install-metal-host-drift-cron.sh install-metal-pulsevm-watch-cron.sh; do
	job="${inst#install-}"; job="${job%-cron.sh}"
	{ printf '#!/usr/bin/env bash\nset -euo pipefail\nREPO_PATH=%q\nCRON_USER=cronuser\n' "$REPO_ROOT"
	  awk '/<<CRON/{flag=1} flag{print} /^CRON$/{if (flag) exit}' "$REPO_ROOT/scripts/$inst"
	  printf 'printf "%%s\\n" "$EXPECTED"\n'; } > "$R_DIR/render.sh"
	if bash "$R_DIR/render.sh" > "$R_DIR/$job" 2>/dev/null && [ -s "$R_DIR/$job" ]; then R_COUNT=$((R_COUNT + 1)); else t_fail "real shape: $inst renders"; fi
done
ROUT="$(FYD_CRON_DIR="$R_DIR" FYD_BACKUP_DIR="$R_DIR.bk" bash "$INSTALLER" --dry-run 2>&1)"
if [ "$R_COUNT" -eq 3 ] && grep -qF "DRY-RUN summary: would fix 0, already compliant 3, needs operator review 0," <<<"$ROUT"; then
	t_pass "real shapes: the 3 installers' cron files are all already compliant"
else t_fail "real shapes: the 3 installers' cron files are all already compliant" "rendered=$R_COUNT $ROUT"; fi
tg_remove_tmpdir "$R_DIR"; rm -rf "$R_DIR.bk"

t_summary failure-notice
[ "$FAIL" -eq 0 ] && { echo "RESULT: PASS"; exit 0; }
echo "RESULT: FAIL"
exit 1
