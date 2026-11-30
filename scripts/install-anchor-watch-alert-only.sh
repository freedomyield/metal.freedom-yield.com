#!/usr/bin/env bash
# install-anchor-watch-alert-only.sh — re-enable the anchor-watch cron in
# DETECTION / ALERT-ONLY mode (option a). Run as root on the validator host.
#
# Points watch-anchor-events.sh's DRIVER at notify-anchor-transition.sh via the
# ANCHOR_DRIVER env, so a presence transition fires a notice (run the MANUAL
# anchor from the Mac) instead of the stranded the validator host auto-broadcast path.
# BROADCASTS NOTHING. Idempotent. Removes the .disabled-cycle-transition marker.
#
# 2026-07-08: the generated cron redirected straight to /var/log/anchor-watch.log
# — the same class of failure that caused the 2026-06-19 metal-evidence incident
# (<deploy_user> user cannot create files under /var/log/). Reworked to the
# project-local logs/ pattern documented in docs/CRON_CONVENTIONS.md: the chain
# is brace-wrapped so the redirect covers every command, start/end markers +
# rc=$? capture make each run auditable, and the log lives under the repo's own
# logs/ dir (<deploy_user>:<deploy_user> owned). The generated file is linted with
# check-cron-file.sh before every install — a lint failure aborts the install.
#
# 2026-08-06: env header now carries FY_LIVE=1. scripts/lib/side-effects.sh
# (the C3 rollout) gates the production side effects that route THROUGH it —
# a fyd_notify notice, a /var/lib/freedom-yield state write — behind
# FY_LIVE=1; anything else is a loud dry no-op. This cron's whole chain is on
# the library already (measured 2026-08-17): watch-anchor-events.sh writes
# anchor-watcher-state.json through fyd_live_write / fyd_live_run, and its
# driver notify-anchor-transition.sh pushes through fyd_notify — so without
# the flag on this cron both go dry. Enforced by check-cron-file.sh Rule 6.
#
# Idempotent: identical content -> no change, no backup. A differing existing
# file is backed up OUTSIDE cron.d — under ${FYD_BACKUP_DIR:-/var/backups/metal-cron}
# as <name>.bak-<UTC ts> — before it is overwritten (a *.bak sidecar left in
# /etc/cron.d is clutter at best and a stray executable cron at worst). If the
# backup cannot be taken the cron is NOT written.
#
# Usage (validator host, as root):
#   sudo bash scripts/install-anchor-watch-alert-only.sh [--dry-run]
#   --dry-run  run the prerequisite, account and lint checks, print
#              "DRY-RUN: would write <cron>:" followed by the exact file
#              content, and write NOTHING (no logs/, chmod, chown, backup,
#              cron file or marker removal).
#
# Env overrides (test-time):
#   FYD_ANCHOR_WATCH_CRON  target cron path (default /etc/cron.d/metal-anchor-watch).
#                          When overridden, the root requirement and root/deploy
#                          ownership enforcement are waived (test harness mode).
#   REPO                   repo checkout on the host (default
#                          the checkout this script is in) — also where
#                          logs/anchor-watch.log is created.
#   FYD_CRON_CHECKER       path to check-cron-file.sh used for the pre-flight
#                          lint (default: the copy next to this script).
#   FYD_BACKUP_DIR         where a differing prior cron is backed up, OUTSIDE
#                          cron.d (default /var/backups/metal-cron).
#
# Exit codes:
#   0  installed / already up to date / dry-run
#   1  prerequisite missing (driver/notify lib), generated file failed the
#      check-cron-file.sh pre-flight lint, or unknown argument
#   2  not root (and FYD_ANCHOR_WATCH_CRON not overridden)
#   5  cannot name the cron account
#   other non-zero  the backup could not be taken (nothing is written)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=SCRIPTDIR/lib/host-account.sh
. "${SCRIPT_DIR}/lib/host-account.sh"
REPO="${REPO:-$(dirname "$SCRIPT_DIR")}"
CRON="${FYD_ANCHOR_WATCH_CRON:-/etc/cron.d/metal-anchor-watch}"
# Backups live OUTSIDE cron.d so a *.bak sidecar never sits in /etc/cron.d.
BACKUP_DIR="${FYD_BACKUP_DIR:-/var/backups/metal-cron}"
DRIVER="${REPO}/scripts/notify-anchor-transition.sh"
NOTIFY_SEND_LIB="${REPO}/scripts/lib/notify-send.sh"

DRY_RUN=0
for arg in "$@"; do
	case "$arg" in
		--dry-run) DRY_RUN=1 ;;
		-h|--help) sed -n '2,59p' "$0" | sed 's/^# \?//'; exit 0 ;;
		*)         echo "ERROR: unknown arg: $arg" >&2; exit 1 ;;
	esac
done

if [ "$CRON" = "/etc/cron.d/metal-anchor-watch" ] && [ "$(id -u)" -ne 0 ]; then
	echo "ERROR: must run as root to write ${CRON} (usage: sudo bash $0)" >&2
	exit 2
fi

# --- prerequisites (fail closed if the alert-only driver is not deployed) ---
[ -f "$DRIVER" ] || { echo "ERROR: notify driver missing: $DRIVER" >&2
                      echo "       run  sync-to-validator-host.sh  from the Mac first." >&2; exit 1; }
[ -f "$NOTIFY_SEND_LIB" ] || { echo "ERROR: notify lib missing: $NOTIFY_SEND_LIB" >&2; exit 1; }

# --- build the cron in alert-only mode ---
CRON_USER="$(fyd_cron_user "$REPO")" || {
	echo "ERROR: cannot name the cron account: the owner of ${REPO} is root or unknown" >&2
	echo "       set FYD_CRON_USER=<deploy_user> to name it explicitly" >&2
	exit 5
}

CONTENT="$(cat <<EOF
# Phase α anchor watcher — DETECTION / ALERT-ONLY mode (2026-07-04).
# Polls metalgo for our NodeID validator-presence flag every 5 min. On a
# transition (cyclestart / cycleend) it dispatches to notify-anchor-transition.sh,
# which fires a notice telling the operator to run the MANUAL anchor from the
# Mac. BROADCASTS NOTHING from this host — <anchor-account>@anchor key is Mac-only.
# State file: /var/lib/freedom-yield/anchor-watcher-state.json
#
# Log path is project-local (logs/), not /var/log/ — see docs/CRON_CONVENTIONS.md.
# The chain is brace-wrapped with start/end markers + rc capture (rules 1-3 of
# that doc) and this file is linted by check-cron-file.sh before every install.
SHELL=/bin/bash
PATH=/usr/local/bin:/usr/bin:/bin
FY_LIVE=1
ANCHOR_DRIVER=${DRIVER}
*/5 * * * * ${CRON_USER} { echo "=== metal-anchor-watch start \$(date -u +\%FT\%TZ) ==="; cd ${REPO} && bash scripts/watch-anchor-events.sh; rc=\$?; echo "=== metal-anchor-watch end \$(date -u +\%FT\%TZ) rc=\$rc ==="; bash ${REPO}/scripts/notify-cron-rc.sh metal-anchor-watch "\$rc"; } >> ${REPO}/logs/anchor-watch.log 2>&1
EOF
)"

# Name the template: a bare mktemp on macOS ignores TMPDIR (and so cannot run in a sandbox).
TMP="$(mktemp "${TMPDIR:-/tmp}/anchor-watch-cron.XXXXXX")"
printf '%s\n' "$CONTENT" > "$TMP"

CHECKER="${FYD_CRON_CHECKER:-$(cd "$(dirname "$0")" && pwd)/check-cron-file.sh}"
if [ -x "$CHECKER" ]; then
	if ! bash "$CHECKER" "$TMP"; then
		echo "ERROR: proposed cron file failed check-cron-file.sh pre-flight — not installing" >&2
		rm -f "$TMP"
		exit 1
	fi
fi

# --dry-run stops here: nothing below (chmod, logs/, backup, install, marker
# removal) runs, so a rehearsal can never leave a root-owned file in the checkout.
if [ "$DRY_RUN" -eq 1 ]; then
	echo "DRY-RUN: would write ${CRON}:"
	printf '%s\n' "$CONTENT"
	rm -f "$TMP"
	exit 0
fi

# sync-to-validator-host.sh does not preserve the +x bit, so ensure it here
# (watch-anchor-events.sh execs the driver directly and requires it executable).
chmod +x "$DRIVER" "${REPO}/scripts/watch-anchor-events.sh"
[ -x "$DRIVER" ] || { echo "ERROR: could not make notify driver executable: $DRIVER" >&2
                      rm -f "$TMP"; exit 1; }

# Ensure the project-local log directory + file exist ahead of the first
# firing — an absent logs/ dir would make the cron's redirect fail before
# watch-anchor-events.sh ever runs (same failure class this rework fixes).
# logs/ is tracked via logs/.gitkeep so a checkout normally already has it;
# this is belt-and-suspenders. Real-target ownership (<deploy_user>:<deploy_user>) is only
# enforced when installing to the actual cron.d path.
LOG_DIR="${REPO}/logs"
LOG_FILE="${LOG_DIR}/anchor-watch.log"
mkdir -p "$LOG_DIR"
touch "$LOG_FILE"
if [ "$CRON" = "/etc/cron.d/metal-anchor-watch" ]; then
	chown "${CRON_USER}:${CRON_USER}" "$LOG_DIR" "$LOG_FILE" 2>/dev/null || true
fi

# --- write (or leave) the cron ---
if [ -f "$CRON" ] && cmp -s "$TMP" "$CRON"; then
	echo "ok: ${CRON} already up to date (no change)"
	rm -f "$TMP"
else
	if [ -f "$CRON" ]; then
		# set -e: a backup that cannot be taken stops here, before the cron is written.
		STAMP="$(date -u +%Y%m%d-%H%M%S)"
		mkdir -p "$BACKUP_DIR"
		BACKUP_FILE="${BACKUP_DIR}/$(basename "$CRON").bak-${STAMP}"
		cp -p "$CRON" "$BACKUP_FILE"
		echo "backed up prior cron to ${BACKUP_FILE}"
	fi
	if [ "$CRON" = "/etc/cron.d/metal-anchor-watch" ]; then
		install -o root -g root -m 644 "$TMP" "$CRON"
	else
		# test harness mode: no root ownership enforcement
		install -m 644 "$TMP" "$CRON"
	fi
	rm -f "$TMP"
	echo "✓ wrote $CRON (alert-only, ANCHOR_DRIVER=notify-anchor-transition.sh)"
fi

# --- remove disabled marker(s) left by the transition ---
shopt -s nullglob
for f in "${CRON}".disabled-cycle-transition-*; do
	rm -f "$f"; echo "✓ removed disabled marker: $f"
done
shopt -u nullglob

echo
echo "── active cron (comments stripped) ──"
grep -vE '^[[:space:]]*#' "$CRON" | sed 's/^/  /'
echo
echo "Re-enabled in ALERT-ONLY mode. Next presence transition → notice (no broadcast)."
echo "Anchors remain Mac-signed + manually broadcast."
echo "Log:       $LOG_FILE"
