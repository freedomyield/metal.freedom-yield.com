#!/usr/bin/env bash
# install-metal-identity-pins-cron.sh — install /etc/cron.d/metal-identity-pins,
# the daily run of check-identity-pins.sh --mode=live on the validator host.
#
# CHAIN: none — writes a cron file. The checker it schedules performs
#        read-only HTTP GETs only.
# PRIME_DIRECTIVE: TESTNET-FIRST — no broadcast pathway here or downstream.
#
# Why daily and why 01:00 UTC:
#   A git-tracked artifact pin can only break when a commit lands and deploys,
#   so a sub-daily cadence buys nothing. 01:00 UTC = 10:00 JST puts any push
#   inside the operator's working hours (09:30–18:30 JST) rather than at
#   night — the same reasoning that moved the anchor-watch cron off its
#   original overnight slot.
#
# Alert discipline (the reason this is safe to run daily):
#   check-identity-pins.sh alerts ONLY on a NEW break of a git-tracked pin.
#   The three push-owned feed pins that are permanently stale by construction
#   (evidence.json / validator.json / uptime-cycles.json) are logged and never
#   pushed, and the one known-broken tracked pin is acknowledged in
#   deploy/identity-pin-baseline.json. A steady state therefore produces zero
#   notifications. See the script header for the full alert/silence split.
#
# Usage:
#   sudo bash scripts/install-metal-identity-pins-cron.sh
#
# Env overrides:
#   FYD_REPO_PATH     repo path on the host (default: the checkout this script is in)
#   FYD_CRON_USER     account named in the cron line (default: the owner of the
#                     checkout; root or unknown stops the installer)
#   FYD_CRON_TARGET   cron file to write (default /etc/cron.d/metal-identity-pins).
#                     When overridden, the root requirement is waived (test
#                     harness mode) and root ownership is not enforced.
#   FYD_BACKUP_DIR    backup destination for a differing pre-existing target
#                     (default /var/backups)
#
# Exit codes:
#   0  installed or already up to date
#   2  not root (and FYD_CRON_TARGET not overridden)
#   3  check-identity-pins.sh missing at FYD_REPO_PATH
#   4  generated cron file failed the check-cron-file.sh pre-flight
#   5  the cron account cannot be named (see FYD_CRON_USER)
#
# Operator-gated: this installer is committed so the host action is one
# command; running it on the host is a validator-host change (Constitution
# §5 v0.7 / Operating Model W7): the AI runs it only after the operator has
# approved that run explicitly in chat (or the operator runs it). CI never
# runs it.

set -euo pipefail

CRON_TARGET="${FYD_CRON_TARGET:-/etc/cron.d/metal-identity-pins}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=SCRIPTDIR/lib/host-account.sh
. "${SCRIPT_DIR}/lib/host-account.sh"
REPO_PATH="${FYD_REPO_PATH:-$(dirname "$SCRIPT_DIR")}"
BACKUP_DIR="${FYD_BACKUP_DIR:-/var/backups}"

if [ "$CRON_TARGET" = "/etc/cron.d/metal-identity-pins" ] && [ "$(id -u)" -ne 0 ]; then
	echo "ERROR: this installer must run as root (needs to write /etc/cron.d/)" >&2
	echo "       usage: sudo bash scripts/install-metal-identity-pins-cron.sh" >&2
	exit 2
fi

if [ ! -f "${REPO_PATH}/scripts/check-identity-pins.sh" ]; then
	echo "ERROR: ${REPO_PATH}/scripts/check-identity-pins.sh missing" >&2
	echo "       ensure the repo is up to date at ${REPO_PATH} (or override with FYD_REPO_PATH=...)" >&2
	exit 3
fi

CRON_USER="$(fyd_cron_user "$REPO_PATH")" || {
	echo "ERROR: cannot name the cron account: the owner of ${REPO_PATH} is root or unknown" >&2
	echo "       set FYD_CRON_USER=<deploy_user> to name it explicitly" >&2
	exit 5
}

read -r -d '' EXPECTED <<CRON || true
# Daily, verify that every artifact pin inside the operator-SIGNED
# public/api/identity.json still describes the bytes actually served. A
# git-tracked pin can only break when a commit changes the pinned file, and
# on 2026-08-05 exactly that happened (7dfc3c4 edited
# cycle-history.schema.v1.json one day after 90bcdd9 signed a manifest
# pinning its previous bytes) with no pre-push check or cron noticing for two
# days. This cron is the ops half of that fix; the pre-push half is the
# --mode=repo gate (the `identity-pins` check of scripts/check-commit.sh).
#
# Alert discipline: only a NEW break of a GIT-TRACKED pin pushes (high).
# Push-owned feeds (evidence/validator/uptime-cycles) drift by construction
# and are logged silently; the known-broken tracked pin is acknowledged in
# deploy/identity-pin-baseline.json. Steady state = zero notifications.
#
# 01:00 UTC = 10:00 JST so any push lands inside operator working hours.
# Read-only HTTP GETs; no broadcast, no recovery. Exit codes: 0 clean,
# 3 new tracked break, 4 unverifiable, 2 cannot run, 5 library missing.
#
# FY_LIVE=1 is required for the push to be DELIVERED: scripts/lib/side-
# effects.sh (C3 rollout, 2026-08-06) makes every production side effect
# opt-in, and check-identity-pins.sh routes its alerts through it. Without
# this line the daily run still checks and still exits non-zero on a break,
# but the operator's phone stays silent — a monitor that looks healthy
# because it cannot speak. check-cron-file.sh Rule 6 enforces the line.
SHELL=/bin/bash
PATH=/usr/local/bin:/usr/bin:/bin
FY_LIVE=1
0 1 * * * ${CRON_USER} { echo "=== metal-identity-pins start \$(date -u +\%FT\%TZ) ==="; bash ${REPO_PATH}/scripts/check-identity-pins.sh --mode=live; rc=\$?; echo "=== metal-identity-pins end \$(date -u +\%FT\%TZ) rc=\$rc ==="; bash ${REPO_PATH}/scripts/notify-cron-rc.sh metal-identity-pins "\$rc" 2,4; } 2>&1 | logger -t identity-pin-drift
CRON

if [ -f "$CRON_TARGET" ] && [ "$(cat "$CRON_TARGET")" = "$EXPECTED" ]; then
	echo "ok: ${CRON_TARGET} already up to date (no change)"
	exit 0
fi

TMP="$(mktemp "${TMPDIR:-/tmp}/identity-pins-cron.XXXXXX")"
printf '%s\n' "$EXPECTED" > "$TMP"

# Pre-flight lint when the repo's linter is available.
if [ -x "${REPO_PATH}/scripts/check-cron-file.sh" ]; then
	if ! bash "${REPO_PATH}/scripts/check-cron-file.sh" "$TMP"; then
		echo "ERROR: proposed cron file failed check-cron-file.sh — not installing" >&2
		rm -f "$TMP"
		exit 4
	fi
fi

if [ -f "$CRON_TARGET" ]; then
	STAMP="$(date -u +%Y%m%d-%H%M%S)"
	mkdir -p "$BACKUP_DIR"
	cp -p "$CRON_TARGET" "${BACKUP_DIR}/$(basename "$CRON_TARGET").bak-${STAMP}"
	echo "backed up prior target to ${BACKUP_DIR}/$(basename "$CRON_TARGET").bak-${STAMP}"
fi

if [ "$CRON_TARGET" = "/etc/cron.d/metal-identity-pins" ]; then
	install -m 0644 -o root -g root "$TMP" "$CRON_TARGET"
	rm -f "$TMP"
else
	# test harness mode: no root ownership enforcement
	install -m 0644 "$TMP" "$CRON_TARGET"
	rm -f "$TMP"
fi
echo "installed: ${CRON_TARGET} (daily 01:00 UTC = 10:00 JST)"
echo "alerts:    high-priority notice (fyd_notify, ops put) ONLY on a new git-tracked pin break"
echo "log:       ${REPO_PATH}/logs/identity-pin-drift.log + journalctl -t identity-pin-drift"
