#!/usr/bin/env bash
# scripts/notify-cron-rc.sh <job> <rc> — turns one cron run's result into at most one notice, only when the state changes.
#
# Why: /etc/cron.d/metal-renewal-ics failed (rc=1) every morning for 24 days and no notice reached anyone, because a cron line that
# only logs its end marker tells nobody. A cron line calls this right after its end marker (docs/CRON_CONVENTIONS.md 7):
#     ...; rc=$?; echo "=== <name> end ... rc=$rc ==="; bash <repo>/scripts/notify-cron-rc.sh <name> "$rc"; } >> <log> 2>&1
#
# One state file per job, one line: `ok` or `fail <UTC time of the first failure>`.
#   rc 0,  before ok / none / unreadable -> nothing sent; `ok` is written when there was no readable state
#   rc !=0, before ok / none / unreadable -> one high notice; `fail <now>` is written only when fyd_notify returned 0
#   rc !=0, before fail                  -> nothing (a run of failures is one notice)
#   rc 0,  before fail <t>               -> one "recovered" notice; `ok` is written only when fyd_notify returned 0
# A notice that did not return 0 leaves the state alone, so the next run sends it again.
# rc is a success only when it is exactly the one character 0; anything else (empty, abc, -1, 1x) is a failure (safe side).
# Notice and state write are both gated by the same FY_LIVE (fyd_notify / fyd_live_write), so a dry run records nothing.
#
# Exit: 64 for a wrong argument list or job name; otherwise always 0 (a failed notice must not turn the cron line red) except
# when fyd_state_dir itself refuses (its number).
# CHAIN: none. PRIME_DIRECTIVE: TESTNET-FIRST — safe. No broadcast, no network of its own (fyd_notify is the one route), no AI call.
# Where to connect: the cron lines of the installers (docs/CRON_CONVENTIONS.md 7). How to remove: delete this file and those words.
set -u

NOTIFY_CRON_RC_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/side-effects.sh
. "${NOTIFY_CRON_RC_SCRIPT_DIR}/lib/side-effects.sh"

# --- definition table
readonly NOTIFY_CRON_RC_STATE_SUBDIR='cron-rc'
readonly NOTIFY_CRON_RC_STATE_SUFFIX='.state'
readonly NOTIFY_CRON_RC_OK='ok'
readonly NOTIFY_CRON_RC_FAIL='fail'
readonly NOTIFY_CRON_RC_JOB_RE='^[a-z0-9][a-z0-9-]{0,63}$'
readonly NOTIFY_CRON_RC_UTC_RE='[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z'
readonly NOTIFY_CRON_RC_TEXT_MAX_CHARS=64

cron_rc_utc_now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# cron_rc_read_failed_since_utc <state file> — prints the first-failure time when the file holds a well-formed `fail <time>`; prints nothing otherwise
# (no file, unreadable, empty, broken all read as "ok": a failure then notifies, a success then rewrites `ok`).
cron_rc_read_failed_since_utc() {
	local line=''
	[ -r "$1" ] && IFS= read -r line < "$1"
	if [[ "$line" =~ ^${NOTIFY_CRON_RC_FAIL}\ (${NOTIFY_CRON_RC_UTC_RE})$ ]]; then
		printf '%s\n' "${BASH_REMATCH[1]}"
	fi
	return 0
}

# cron_rc_write_state <state file> <line> — creates the dir and writes the one line, both behind FY_LIVE.
cron_rc_write_state() {
	fyd_live_run "make the cron-rc state dir" mkdir -p "$(dirname "$1")" || return 0
	printf '%s\n' "$2" | fyd_live_write "the cron-rc state of one job" "$1" || return 0
	return 0
}

# cron_rc_on_failure <job> <rc text> <state file> <failed since or empty>
cron_rc_on_failure() {
	local job="$1" rc_text="${2:0:NOTIFY_CRON_RC_TEXT_MAX_CHARS}" state_file="$3" failed_since_utc="$4" now_utc
	[ -z "$failed_since_utc" ] || return 0
	now_utc="$(cron_rc_utc_now)"
	if fyd_notify high "cron failed: ${job}" "${job} exited rc=${rc_text} at ${now_utc}. It stays quiet until it succeeds again."; then
		cron_rc_write_state "$state_file" "${NOTIFY_CRON_RC_FAIL} ${now_utc}"
	fi
	return 0
}

# cron_rc_on_success <job> <state file> <failed since or empty>
cron_rc_on_success() {
	local job="$1" state_file="$2" failed_since_utc="$3" now_utc
	now_utc="$(cron_rc_utc_now)"
	if [ -z "$failed_since_utc" ]; then
		[ -r "$state_file" ] && [ "$(head -n 1 "$state_file" 2>/dev/null)" = "$NOTIFY_CRON_RC_OK" ] && return 0
		cron_rc_write_state "$state_file" "$NOTIFY_CRON_RC_OK"
		return 0
	fi
	if fyd_notify default "cron recovered: ${job}" "${job} succeeded at ${now_utc} after failing since ${failed_since_utc}."; then
		cron_rc_write_state "$state_file" "$NOTIFY_CRON_RC_OK"
	fi
	return 0
}

cron_rc_main() {
	local job rc_text state_dir state_file failed_since_utc
	if [ "$#" -ne 2 ]; then
		echo "usage: notify-cron-rc.sh <job> <rc>" >&2
		return "$FYD_USAGE_RC"
	fi
	job="$1"
	rc_text="$2"
	if ! [[ "$job" =~ $NOTIFY_CRON_RC_JOB_RE ]]; then
		echo "notify-cron-rc: job must match ${NOTIFY_CRON_RC_JOB_RE}" >&2
		return "$FYD_USAGE_RC"
	fi
	state_dir="$(fyd_state_dir)" || return $?
	state_file="${state_dir}/${NOTIFY_CRON_RC_STATE_SUBDIR}/${job}${NOTIFY_CRON_RC_STATE_SUFFIX}"
	failed_since_utc="$(cron_rc_read_failed_since_utc "$state_file")"
	if [ "$rc_text" = "0" ]; then
		cron_rc_on_success "$job" "$state_file" "$failed_since_utc"
	else
		cron_rc_on_failure "$job" "$rc_text" "$state_file" "$failed_since_utc"
	fi
	return 0
}

cron_rc_main "$@"
exit $?
