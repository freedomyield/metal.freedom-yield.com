#!/usr/bin/env bash
# install-metal-anchor-publish-health-cron.sh — install the /etc/cron.d/
# entry that runs check-anchor-publish-health.sh every 15 minutes on the
# validator host.
#
# Runs as root; writes to /etc/cron.d/metal-anchor-publish-health.
# Idempotent: identical content -> no change, no backup. A differing existing
# file is backed up OUTSIDE cron.d — under ${FYD_BACKUP_DIR:-/var/backups/metal-cron}
# as <name>.bak-<UTC ts> — before it is overwritten (a *.bak sidecar left in
# /etc/cron.d is clutter at best and a stray executable cron at worst). If the
# backup cannot be taken the cron is NOT written.
#
# Env overrides (test-time):
#   FYD_ANCHOR_PUBLISH_HEALTH_CRON  target cron path (default
#                          /etc/cron.d/metal-anchor-publish-health). When
#                          overridden, the root requirement, root ownership and
#                          the cron.d touch are waived (test harness mode).
#   FYD_BACKUP_DIR         where a differing prior cron is backed up, OUTSIDE
#                          cron.d (default /var/backups/metal-cron).
#   FYD_REPO_PATH          repo checkout holding check-anchor-publish-health.sh
#                          (default: the checkout this script is in).
#   FYD_CRON_USER          cron account (default: the owner of the checkout).
#
# 2026-08-06: env header now carries FY_LIVE=1. scripts/lib/side-effects.sh
# (the C3 rollout) gates the production side effects that route THROUGH it —
# a fyd_notify (ops put) notice, a /var/lib/freedom-yield state write — behind
# FY_LIVE=1; anything else is a loud dry no-op. check-anchor-publish-health.sh
# routes its failure alert through the library's fyd_notify and its state
# writes through fyd_live_* (measured 2026-08-17: 2 fyd_notify call sites,
# 4 fyd_live_*/fyd_state_dir), so without the flag on this cron both go dry.
# Enforced by check-cron-file.sh Rule 6.

set -euo pipefail

LIVE_CRON=/etc/cron.d/metal-anchor-publish-health
CRON_TARGET="${FYD_ANCHOR_PUBLISH_HEALTH_CRON:-$LIVE_CRON}"
# Backups live OUTSIDE cron.d so a *.bak sidecar never sits in /etc/cron.d.
BACKUP_DIR="${FYD_BACKUP_DIR:-/var/backups/metal-cron}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=SCRIPTDIR/lib/host-account.sh
. "${SCRIPT_DIR}/lib/host-account.sh"
REPO_PATH="${FYD_REPO_PATH:-$(dirname "$SCRIPT_DIR")}"

if [ "$CRON_TARGET" = "$LIVE_CRON" ] && [ "$(id -u)" -ne 0 ]; then
	echo "ERROR: this installer must run as root (needs to write /etc/cron.d/)" >&2
	echo "       usage: sudo bash scripts/install-metal-anchor-publish-health-cron.sh" >&2
	exit 2
fi

if [ ! -x "${REPO_PATH}/scripts/check-anchor-publish-health.sh" ]; then
	echo "ERROR: ${REPO_PATH}/scripts/check-anchor-publish-health.sh missing or not executable" >&2
	echo "       ensure the repo is up to date at ${REPO_PATH} (or override with FYD_REPO_PATH=...)" >&2
	exit 3
fi

CRON_USER="$(fyd_cron_user "$REPO_PATH")" || {
	echo "ERROR: cannot name the cron account: the owner of ${REPO_PATH} is root or unknown" >&2
	echo "       set FYD_CRON_USER=<deploy_user> to name it explicitly" >&2
	exit 5
}

read -r -d '' EXPECTED <<CRON || true
# Every 15 minutes, content-verify that the PUBLIC anchor-source.json is
# served (HTTP 200) and its dag_root_computed matches the on-chain anchored
# root recorded in anchor-receipt.json. Alert-only: on any failure (exit
# 2/3/4/5) the checker itself fires one high-priority notice via
# fyd_notify (ops put) naming the exit code, so the operator is alerted regardless of
# cron's own (non-functional — no MTA on this host) mail delivery. The
# \`2>&1 | logger\` here is a second, independent channel: if fyd_notify itself
# cannot keep the notice (e.g. no spool dir), the run's stderr is
# still captured via journalctl/syslog instead of vanishing into cron's dead
# mail queue. Non-broadcast, read-only HTTP GETs; see
# scripts/check-anchor-publish-health.sh for the full comparison logic and
# exit-code table.
#
# Motivation: this cron sat with zero output redirect and the checker had no
# notify call — a RED run could go unnoticed for days. Fixed 2026-07-08.
#
# The script performs NO recovery/regeneration; regeneration is
# operator-authorized (broadcast timing coupling).
SHELL=/bin/bash
PATH=/usr/local/bin:/usr/bin:/bin
FY_LIVE=1
*/15 * * * * ${CRON_USER} { echo "=== metal-anchor-publish-health start \$(date -u +\%FT\%TZ) ==="; bash ${REPO_PATH}/scripts/check-anchor-publish-health.sh; rc=\$?; echo "=== metal-anchor-publish-health end \$(date -u +\%FT\%TZ) rc=\$rc ==="; bash ${REPO_PATH}/scripts/notify-cron-rc.sh metal-anchor-publish-health "\$rc" 2,4,5; } 2>&1 | logger -t anchor-publish-health
CRON

# Name the template: a bare mktemp on macOS ignores TMPDIR (and so cannot run in a sandbox).
TMP="$(mktemp "${TMPDIR:-/tmp}/anchor-publish-health-cron.XXXXXX")"
trap 'rm -f "$TMP"' EXIT
printf '%s\n' "$EXPECTED" > "$TMP"

if [ -f "$CRON_TARGET" ] && cmp -s "$TMP" "$CRON_TARGET"; then
	echo "OK: ${CRON_TARGET} already up to date — no changes"
	exit 0
fi

if [ -f "$CRON_TARGET" ]; then
	# set -e: a backup that cannot be taken stops here, before the cron is written.
	STAMP="$(date -u +%Y%m%d-%H%M%S)"
	mkdir -p "$BACKUP_DIR"
	BACKUP_FILE="${BACKUP_DIR}/$(basename "$CRON_TARGET").bak-${STAMP}"
	cp -p "$CRON_TARGET" "$BACKUP_FILE"
	echo "backed up prior cron to ${BACKUP_FILE}"
fi

if [ "$CRON_TARGET" = "$LIVE_CRON" ]; then
	install -o root -g root -m 644 "$TMP" "$CRON_TARGET"
	# Trigger cron reload (Ubuntu cron re-reads /etc/cron.d on next minute anyway,
	# but touch the parent dir so any watching mtime is bumped).
	touch /etc/cron.d/
else
	# test harness mode: no root ownership enforcement, no touch of the real /etc
	install -m 644 "$TMP" "$CRON_TARGET"
fi

echo "OK: wrote ${CRON_TARGET}"
echo "next fire: within 15 minutes"
echo "alerts:    high-priority notice on any failure (exit 2/3/4/5), via fyd_notify (ops put)"
echo "log:       ${REPO_PATH}/logs/anchor-publish-health.log (repo-local; when writable) + journalctl -t anchor-publish-health"
