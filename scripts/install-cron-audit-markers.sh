#!/usr/bin/env bash
# install-cron-audit-markers.sh — add the missing brace-wrap + start/end
# markers + rc=$? capture (scripts/check-cron-file.sh Rules 2/3) to
# existing project cron files under /etc/cron.d/.
#
# Motivation (2026-08-06, H2 task): design spec docs/superpowers/specs/
# 2026-08-06-single-source-of-truth-design.md §8 places C3's "defense layer
# 1" on check-cron-file.sh being a binary, always-green gate. A same-day
# production audit found the opposite: Rule 6 (FY_LIVE) was 16/16 green,
# but 11 of 16 files violated Rule 3 (audit-visibility markers), several of
# them also Rule 2 (a chain redirecting only its last command — silently
# dropping the earlier commands' stdout/stderr, e.g. the live
# metal-node-info entry). The lint's exit code was non-zero from the start,
# so "lint is green" could never be used as a merge/deploy/reconciler
# signal. This script is the remediation path for a file ALREADY deployed;
# scripts/vps-bootstrap.sh (the generator for 4 of these) was fixed
# separately so a FRESH install no longer regresses.
#
# Design mirrors scripts/install-cron-env-headers.sh (the sibling
# remediation script for Rules 5/6, run against production the same day) —
# same flags, same idempotency contract, same summary shape, same
# is_cron_executed_filename() sidecar guard (reused from
# scripts/lib/cron-filename-guard.sh, not re-implemented here).
#
# Failure notice (2026-11-30): every command line that carries the markers
# also carries, right after the end marker and before the closing brace, one
# call `bash <repo>/scripts/notify-cron-rc.sh <cron file basename> "$rc";`
# (scripts/notify-cron-rc.sh sends one notice when a job starts failing and
# one when it recovers), optionally with a handled-codes list after "$rc"
# (`"$rc" 2,4,5;`, the shape NOTIFY_CRON_RC_HANDLED_RE says). <repo> is the
# checkout this script lives in. Verdict per command line (the safe side is
# the default: a line is "already compliant" only when ALL of these hold):
#   - KEEP: line_is_compliant, start/end markers + rc=$?, exactly one call
#     for this job right after the end marker, a well-formed list or none
#     (the `>>` form and the logger form alike)
#   - no call, `>>` form: fixed in place (markers and call added, or only the
#     call added to a marked line)
#   - no call, any other form (logger, no output target): REVIEW — the fixes
#     only know the `>>` form
#   - a call that fails any KEEP condition (another job, two calls, wrong
#     place, bad list, no markers): REVIEW
# A file counts as "already compliant" only when every command line is KEEP
# and it has a `FY_LIVE=1` line; without it the call would run DRY and stay
# silent, so the file is left untouched (with --dry-run too) and counted as
# "needs operator review" (adding that header is install-cron-env-headers.sh's
# job, so run that first). A file whose basename does not match the job-name
# shape is also left untouched and counted as review. --dry-run writes
# nothing and prints, per file, the `diff -u` of what an apply would change.
#
# Behavior:
#   - Scope: /etc/cron.d/metal-* and /etc/cron.d/freedom-yield-* only —
#     this project's two live cron.d prefixes (mirrors
#     install-cron-env-headers.sh's scope note: freedom-yield-peer-geo is a
#     repo-installer-less orphan that must still be reachable here).
#   - Idempotent: a file whose every >>-redirecting command line already
#     carries start/end markers + rc=$? capture (and, if it chains with
#     &&, is already brace-wrapped per Rule 2) is left byte-identical.
#   - Per-file granularity, like install-cron-env-headers.sh: each matched
#     file gets exactly one verdict (fixed / already compliant / needs
#     operator review / skipped-not-cron-executed).
#   - Skips (never reads-as-a-target-to-mutate) any matched path whose
#     basename is not a filename cron.d would actually execute — see
#     scripts/lib/cron-filename-guard.sh. Each skip is printed and counted.
#   - CONSERVATIVE by design: only rewrites a command line when its shape
#     is unambiguous — exactly one `>>` redirect, and NEITHER a `{ }` brace
#     group NOR an `echo` NOR an `rc=` assignment already present anywhere
#     on the line. Every violating line the 2026-08-06 production audit
#     actually found (and the metal-node-info example the H2 brief quotes)
#     is this shape: a bare command (chain) piped straight into `>>`, no
#     partial marker attempt. A line that does NOT match this shape (a
#     partial/custom marker attempt, multiple `>>` targets, etc.) is left
#     UNTOUCHED and the whole file is flagged "needs operator review" —
#     this script never guesses at how to merge into an already-nonstandard
#     line. This mirrors install-cron-env-headers.sh's WRONG-value-SHELL
#     fallback (leave it, warn, let a human decide).
#   - Rewrite preserves the schedule fields, the user field, the full
#     original command (including any internal `&&` chain, verbatim), and
#     the redirect target + any trailing fd redirection (e.g. `2>&1`)
#     UNCHANGED — only wraps the command in `{ ... }` and inserts the two
#     echo markers + `rc=$?` inside it. It never touches header lines
#     (SHELL=, PATH=, FY_LIVE=, or any other `^[A-Z_]+=` line) — that is
#     install-cron-env-headers.sh's job, not this script's.
#   - Every modified file is first copied to the backup dir.
#   - Post-edit self-verification re-checks only the lines this script
#     itself touched (not a full check-cron-file.sh run, which would also
#     report Rules 5/6 gaps this script never claims to close) — restores
#     the backup and aborts on any mismatch.
#   - cron picks up /etc/cron.d mtime changes automatically; no reload
#     needed.
#
# Usage (validator host, as root):
#   sudo bash scripts/install-cron-audit-markers.sh            # apply
#   sudo bash scripts/install-cron-audit-markers.sh --dry-run  # report only
#
# Env overrides (test-time):
#   FYD_CRON_DIR     cron dir to scan (default /etc/cron.d). When
#                    overridden, the root requirement is waived (test
#                    harness mode).
#   FYD_BACKUP_DIR   backup destination (default /var/backups/metal-cron-
#                    audit-markers-<UTC timestamp>)
#
# Exit codes:
#   0  success (including "nothing to do")
#   1  usage error
#   2  not root (and FYD_CRON_DIR not overridden)
#   3  a modified file failed post-edit self-verification (backup restored)

set -euo pipefail

DRY_RUN=0
for arg in "$@"; do
	case "$arg" in
		--dry-run) DRY_RUN=1 ;;
		-h|--help) sed -n '2,75p' "$0" | sed 's/^# \?//'; exit 0 ;;
		*) echo "ERROR: unknown arg: $arg" >&2; exit 1 ;;
	esac
done

CRON_DIR="${FYD_CRON_DIR:-/etc/cron.d}"
STAMP="$(date -u +%Y%m%d-%H%M%S)"
BACKUP_DIR="${FYD_BACKUP_DIR:-/var/backups/metal-cron-audit-markers-${STAMP}}"

if [ "$CRON_DIR" = "/etc/cron.d" ] && [ "$(id -u)" -ne 0 ]; then
	echo "ERROR: must run as root to edit /etc/cron.d (usage: sudo bash $0)" >&2
	exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# --- definition table
readonly FAILURE_NOTICE_SCRIPT_REL='scripts/notify-cron-rc.sh'
readonly CRON_JOB_NAME_RE='^[a-z0-9][a-z0-9-]{0,63}$'
# shellcheck disable=SC2016
readonly END_MARKER_TAIL='rc=$rc ==="; '
# Same pattern as check-cron-file.sh Rule 6: a bare FY_LIVE=1 line.
readonly LIVE_HEADER_RE='^FY_LIVE=1$'
# A copy of NOTIFY_CRON_RC_HANDLED_RE in scripts/notify-cron-rc.sh (the one source): the shape of the optional handled-codes list after "$rc".
# tests/install-cron-audit-markers/test-failure-notice.sh (P10) fails when the two differ.
readonly NOTIFY_CRON_RC_HANDLED_RE='^[1-9][0-9]{0,2}(,[1-9][0-9]{0,2})*$'
# shellcheck source=SCRIPTDIR/lib/cron-filename-guard.sh
. "${SCRIPT_DIR}/lib/cron-filename-guard.sh"

# ---------------------------------------------------------------------------
# Line classification — must stay behaviorally consistent with
# check-cron-file.sh Rules 2/3 (same repo, same regex shapes). Kept as a
# pre-check here (decides fixability), never the final arbiter: tests run
# check-cron-file.sh itself against this script's output.
# ---------------------------------------------------------------------------

is_comment_or_blank() { [[ "$1" =~ ^[[:space:]]*(#|$) ]]; }
is_env_assignment()   { [[ "$1" =~ ^[A-Z_]+= ]]; }

# has_start_end_markers <line> — true iff the line carries a start echo, an end echo and rc=$? (the same three tests line_is_compliant
# makes for a `>>` line; the logger form has no `>>`, so it needs them asked here).
has_start_end_markers() {
	printf '%s' "$1" | grep -qE 'echo[^|]*start' || return 1
	printf '%s' "$1" | grep -qE 'echo[^|]*end' || return 1
	# shellcheck disable=SC2016
	printf '%s' "$1" | grep -qE 'rc=\$\?' || return 1
}

# line_is_compliant <line> — true (rc 0) iff this line needs no fix: either
# it has no `>>` at all (Rule 3's marker requirement does not apply), or it
# already carries start/end markers + rc=$? capture; AND, independently, if
# it carries a top-level && chain with a scope-sensitive sink (>> OR a |
# pipe), that chain is already brace-wrapped. The two checks are independent
# because Rule 3 (markers) only ever applies to a `>>` line, while Rule 2
# (brace-wrap) applies to a `&&` chain regardless of which sink it uses —
# same split as check-cron-file.sh's own Rule 2/Rule 3 comments.
#
# 2026-08-14 fix: this used to gate the ENTIRE function on `case "$line" in
# *'>>'*)`, so a line with no `>>` at all returned "compliant" immediately —
# including an unwrapped && chain piped straight to `logger` (no >> in
# sight), which is exactly the shape check-cron-file.sh Rule 2 was widened
# 2026-08-07 to catch. That silently reported a genuine violation as
# "already compliant" instead of the "needs operator review" this installer
# gives every other shape it cannot safely auto-fix (fix_line() only knows
# how to rewrite the >> form). The check below runs BEFORE the `>>` gate and
# does its own quote-stripping first (mirroring check-cron-file.sh's UNQUOTED
# construction) so that a `bash -c "A && B" | logger` wrapper — whose && is
# opaque inside a quoted argument, not a real top-level chain — is not
# misclassified as a violation.
line_is_compliant() {
	local line="$1" unquoted probe
	unquoted="$(printf '%s' "$line" | sed -E "s/\"[^\"]*\"//g; s/'[^']*'//g")"
	probe="$(printf '%s' "$unquoted" | sed -E 's/[0-9]*>&[0-9]+//g')"
	if printf '%s' "$probe" | grep -q '&&' && printf '%s' "$probe" | grep -qE '[>|]'; then
		printf '%s' "$probe" | grep -qE '\{[^}]*&&[^{]*\}[[:space:]]*[>|]' || return 1
	fi

	case "$line" in
		*'>>'*) : ;;
		*) return 0 ;;
	esac
	has_start_end_markers "$line" || return 1
	return 0
}

# line_is_simple_fixable <line> — true (rc 0) iff the line is the plain,
# unambiguous shape this script knows how to rewrite safely: exactly one
# `>>`, and no pre-existing `{`, `}`, `echo`, or `rc=` anywhere on the line
# (i.e. no partial/custom marker attempt to merge with or clobber).
line_is_simple_fixable() {
	local line="$1" count
	count="$(printf '%s' "$line" | grep -o '>>' | wc -l | tr -d '[:space:]')"
	[ "$count" -eq 1 ] || return 1
	case "$line" in
		*'{'*|*'}'*) return 1 ;;
		*'echo'*) return 1 ;;
		*'rc='*) return 1 ;;
	esac
	return 0
}

# failure_notice_call <job> — the call text that follows the end marker.
failure_notice_call() {
	# shellcheck disable=SC2016
	printf 'bash %s/%s %s "$rc";' "$REPO_DIR" "$FAILURE_NOTICE_SCRIPT_REL" "$1"
}

# count_occurrences <text> <needle> — how many times needle appears in text.
count_occurrences() {
	local rest="${1//"$2"}"
	echo $(( (${#1} - ${#rest}) / ${#2} ))
}

# has_failure_notice <line> <job> — true iff the line carries exactly one call to the notice script, it is for <job>, and it sits right
# after the end marker: `<end marker tail>bash <repo>/scripts/notify-cron-rc.sh <job> "$rc"` followed by `; }`, or by one space, a
# handled-codes list in the shape of NOTIFY_CRON_RC_HANDLED_RE, and `; }`. Anything else is false.
has_failure_notice() {
	local line="$1" head after
	head="${END_MARKER_TAIL}bash ${REPO_DIR}/${FAILURE_NOTICE_SCRIPT_REL} $2 \"\$rc\""
	[ "$(count_occurrences "$line" "$FAILURE_NOTICE_SCRIPT_REL")" -eq 1 ] || return 1
	[[ "$line" == *"$head"* ]] || return 1
	after="${line#*"$head"}"
	[[ "$after" == '; }'* ]] && return 0
	[[ "$after" =~ ^\ ([^\;]*)\;\ \} ]] || return 1
	[[ "${BASH_REMATCH[1]}" =~ $NOTIFY_CRON_RC_HANDLED_RE ]]
}

# add_failure_notice <line> <job> — prints the line with the call inserted
# after the end marker. Returns 1 (prints nothing) unless the shape is unique:
# one `>>`, one `{`, one `}`, one `rc=$rc`, one end marker tail followed by `}`.
add_failure_notice() {
	local line="$1" job="$2" needle prefix suffix
	needle="${END_MARKER_TAIL}}"
	[ "$(count_occurrences "$line" '>>')" -eq 1 ] || return 1
	[ "$(count_occurrences "$line" '{')" -eq 1 ] || return 1
	[ "$(count_occurrences "$line" '}')" -eq 1 ] || return 1
	# shellcheck disable=SC2016
	[ "$(count_occurrences "$line" 'rc=$rc')" -eq 1 ] || return 1
	[ "$(count_occurrences "$line" "$needle")" -eq 1 ] || return 1
	prefix="${line%%"$needle"*}"
	suffix="${line#*"$needle"}"
	printf '%s%s%s }%s' "$prefix" "$END_MARKER_TAIL" "$(failure_notice_call "$job")" "$suffix"
}

# fix_line <line> <label> — rewrites a simple-fixable line: brace-wraps the
# original command (chain) verbatim, prefixes it with a start marker,
# suffixes it with rc=$? capture + an end marker, and re-attaches the
# original redirect target + trailing fd redirection unchanged. Schedule
# fields and user field (the first 6 whitespace-separated tokens) pass
# through unchanged.
fix_line() {
	local line="$1" label="$2"
	local prefix rest chain redirect
	prefix="$(awk '{printf "%s %s %s %s %s %s", $1,$2,$3,$4,$5,$6}' <<<"$line")"
	rest="$(awk '{for(i=7;i<=NF;i++){printf "%s%s", (i>7?" ":""), $i}}' <<<"$line")"
	chain="$(sed -E 's/^(.*)>>.*$/\1/' <<<"$rest" | sed -E 's/[[:space:]]+$//')"
	redirect="$(sed -E 's/^.*>>(.*)$/\1/' <<<"$rest" | sed -E 's/^[[:space:]]+//')"
	# The single-quoted $(...)/$?/$rc below are deliberate literal output
	# (this cron line's markers are meant to run at cron-firing time, not
	# now) — not a missed-expansion bug.
	# shellcheck disable=SC2016
	printf '%s { echo "=== %s start $(date -u +\%%FT\%%TZ) ==="; %s; rc=$?; echo "=== %s end $(date -u +\%%FT\%%TZ) rc=$rc ==="; %s } >> %s' \
		"$prefix" "$label" "$chain" "$label" "$(failure_notice_call "$label")" "$redirect"
}

CHANGED=0
SKIPPED=0
WARNED=0
SKIPPED_NOT_CRON=0

# Verdicts of rewrite_line (its return code; the line to keep goes to stdout).
readonly LINE_KEEP=0 LINE_REVIEW=1 LINE_CHANGED=10

# rewrite_line <line> <job> — decides one cron line. KEEP only when every condition holds: line_is_compliant, the start/end markers
# + rc=$?, and exactly one call for this job right after the end marker (has_failure_notice). A line with no call is fixed only in the
# `>>` form (fix_line / add_failure_notice); a line with no call and no `>>` (logger form, no output target) is REVIEW, because the
# fixes only know the `>>` form. Every other line is REVIEW (the safe side: org.md 5.3).
rewrite_line() {
	local line="$1" job="$2" out
	if is_comment_or_blank "$line" || is_env_assignment "$line"; then
		printf '%s' "$line"; return "$LINE_KEEP"
	fi
	if [[ "$line" == *"$FAILURE_NOTICE_SCRIPT_REL"* ]]; then
		printf '%s' "$line"
		line_is_compliant "$line" && has_start_end_markers "$line" && has_failure_notice "$line" "$job" && return "$LINE_KEEP"
		return "$LINE_REVIEW"
	fi
	if line_is_compliant "$line"; then
		case "$line" in
			*'>>'*) if out="$(add_failure_notice "$line" "$job")"; then printf '%s' "$out"; return "$LINE_CHANGED"; fi ;;
		esac
	elif line_is_simple_fixable "$line"; then
		fix_line "$line" "$job"; return "$LINE_CHANGED"
	fi
	printf '%s' "$line"
	return "$LINE_REVIEW"
}

# has_live_header <file> — true iff the file carries the FY_LIVE=1 line the
# notice call needs (check-cron-file.sh Rule 6). Without it the call runs DRY
# and stays silent, so this installer never adds a call to such a file.
has_live_header() { grep -qE "$LIVE_HEADER_RE" "$1"; }

# verify_rewritten_file <file> <job> — the file has FY_LIVE=1 and every command line is KEEP by rewrite_line's own decision (deliberately NOT
# a full check-cron-file.sh run — Rules 5/6 are not this script's job).
verify_rewritten_file() {
	local vline verdict
	has_live_header "$1" || return 1
	while IFS= read -r vline || [ -n "$vline" ]; do
		verdict=0
		rewrite_line "$vline" "$2" >/dev/null || verdict=$?
		[ "$verdict" -eq "$LINE_KEEP" ] || return 1
	done < "$1"
}

process_file() {
	local f="$1" bn
	bn="$(basename "$f")"

	if ! is_cron_executed_filename "$bn"; then
		SKIPPED_NOT_CRON=$((SKIPPED_NOT_CRON + 1))
		echo "skipped (not a cron-executed filename): $bn"
		return
	fi
	if ! [[ "$bn" =~ $CRON_JOB_NAME_RE ]]; then
		WARNED=$((WARNED + 1))
		echo "warn:    ${bn} is not a valid job name for the failure notice — left untouched; operator review required"
		return
	fi

	local any_review=0 any_fix=0 verdict new_line
	local -a OUT_LINES=()
	local -a REVIEW_LINES=()

	while IFS= read -r line || [ -n "$line" ]; do
		verdict=0
		new_line="$(rewrite_line "$line" "$bn")" || verdict=$?
		OUT_LINES+=("$new_line")
		case "$verdict" in
			"$LINE_CHANGED") any_fix=1 ;;
			"$LINE_REVIEW") any_review=1; REVIEW_LINES+=("$line") ;;
		esac
	done < "$f"

	if [ "$any_review" -eq 1 ]; then
		WARNED=$((WARNED + 1))
		echo "warn:    ${bn} has a command line this installer cannot safely auto-fix (partial/custom marker shape, or no failure-notice call it can add) — left untouched; operator review required"
		local rl
		for rl in "${REVIEW_LINES[@]}"; do
			echo "         ${rl}"
		done
		return
	fi

	if ! has_live_header "$f"; then
		WARNED=$((WARNED + 1))
		echo "warn:    ${bn} has no FY_LIVE=1 line, so the failure notice would stay silent — left untouched; run install-cron-env-headers.sh first, then this installer (operator review required)"
		return
	fi

	if [ "$any_fix" -eq 0 ]; then
		SKIPPED=$((SKIPPED + 1))
		echo "ok:      ${bn} (no fix needed)"
		return
	fi

	local tmp
	tmp="$(mktemp "${TMPDIR:-/tmp}/cron-audit-markers.XXXXXX")"
	printf '%s\n' "${OUT_LINES[@]}" > "$tmp"

	if [ "$DRY_RUN" -eq 1 ]; then
		echo "would fix: ${bn}"
		diff -u --label "a/${bn}" --label "b/${bn}" "$f" "$tmp" || true
		rm -f "$tmp"
		CHANGED=$((CHANGED + 1))
		return
	fi

	mkdir -p "$BACKUP_DIR"
	cp -p "$f" "$BACKUP_DIR/${bn}"

	if ! verify_rewritten_file "$tmp" "$bn"; then
		echo "ERROR: post-edit self-verification failed for $f — restoring backup" >&2
		rm -f "$tmp"
		cp -p "$BACKUP_DIR/${bn}" "$f"
		exit 3
	fi

	chmod --reference="$f" "$tmp" 2>/dev/null || chmod 644 "$tmp"
	chown --reference="$f" "$tmp" 2>/dev/null || true
	mv "$tmp" "$f"

	CHANGED=$((CHANGED + 1))
	echo "fixed:   ${bn}"
}

for f in "$CRON_DIR"/metal-* "$CRON_DIR"/freedom-yield-*; do
	[ -f "$f" ] || continue
	process_file "$f"
done

echo ""
if [ "$DRY_RUN" -eq 1 ]; then
	echo "DRY-RUN summary: would fix ${CHANGED}, already compliant ${SKIPPED}, needs operator review ${WARNED}, skipped (not cron-executed) ${SKIPPED_NOT_CRON}"
else
	echo "summary: fixed ${CHANGED}, already compliant ${SKIPPED}, needs operator review ${WARNED}, skipped (not cron-executed) ${SKIPPED_NOT_CRON}"
	[ "$CHANGED" -gt 0 ] && echo "backups: ${BACKUP_DIR}/"
fi
exit 0
