#!/usr/bin/env bash
# scripts/notify-flush.sh — sends the waiting notices again (cron, every 15 minutes). It never makes a new notice.
# CHAIN: none — one HTTPS put per waiting item at most; no broadcast, no AI call.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe.
#
# Usage: scripts/notify-flush.sh      (no arguments)
# Not live (FY_LIVE is not exactly 1): prints one "DRY: would flush …" line, changes nothing, exit 0.
# Live: removes items older than the age limit (they add to dropped_count), then sends the waiting items oldest first,
#   at most FYD_NOTIFY_CRON_FLUSH_MAX per run; it stops at the first failure that hits every item (spec 5.4, 7).
# Exit: 0 (also when the spool is empty, locked by another flush, or not usable) / 2 libs not readable / 64 any argument.
#
# Where to connect: a cron line with FY_LIVE=1 (validator host: install-notify-route.sh; web host: the watcher installer).
# How to remove: delete the cron line and this file with the route (spec 8).

set -u

FLUSH_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/lib/side-effects.sh
. "$FLUSH_SCRIPT_DIR/lib/side-effects.sh"

if [ "$#" -ne 0 ]; then
	echo "usage: notify-flush.sh (no arguments)" >&2
	exit "$FYD_USAGE_RC"
fi
if ! fyd_is_live; then
	fyd_dry_note "flush the notify spool (up to ${FYD_NOTIFY_CRON_FLUSH_MAX:-?} items)"
	exit 0
fi
if [ "$FYD_NOTIFY_LIB_LOADED" -ne 1 ]; then
	fyd__notify_log_lost no_lib
	exit 2
fi
notify_spool_drop_expired
notify_spool_flush "$FYD_NOTIFY_CRON_FLUSH_MAX" notify_send_spooled_file >/dev/null
exit 0
