#!/usr/bin/env bash
# check-keystore-unlocked.sh — shows, before an authorization is asked for,
# whether the project keystore of the chosen chain is unlocked right now.
#
# CHAIN: none — READ ONLY. It only reads `key:list` through
#        scripts/lib/keystore-unlock-probe.sh; it never signs, pushes,
#        unlocks or locks.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe (no broadcast).
#
# Usage:
#   check-keystore-unlocked.sh --chain=<mainnet-a|testnet-a>
#
# HOME is NOT taken from the caller: it is built from --chain with the names in
# scripts/lib/operator-paths.sh and given only to the probe call, so a caller
# whose HOME points at the other network's keystore cannot fake "unlocked".
#
# Exit codes:
#   0   unlocked — stdout: UNLOCKED keystore=<mainnet|testnet> keys=<n>
#   2   not unlocked, or cannot tell (locked, timed out, no keys, a tool or
#       library missing, the login home unknown) — stderr asks the operator
#       to unlock; stdout is empty
#   1   usage error
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib/require-keystore-home.sh
. "${REPO_ROOT}/scripts/lib/require-keystore-home.sh"
# shellcheck source=scripts/lib/keystore-unlock-probe.sh
. "${REPO_ROOT}/scripts/lib/keystore-unlock-probe.sh"

if [ "$#" -ne 1 ]; then
	echo "usage: $0 --chain=<mainnet-a|testnet-a>" >&2
	exit 1
fi
case "$1" in
	--chain=mainnet-a) keystore_label=mainnet; keystore_rel="$FYD_KEYSTORE_MAINNET_REL" ;;
	--chain=testnet-a) keystore_label=testnet; keystore_rel="$FYD_KEYSTORE_TESTNET_REL" ;;
	*) echo "usage: $0 --chain=<mainnet-a|testnet-a>" >&2; exit 1 ;;
esac

# Anything that stops the check from running is "cannot tell" = exit 2.
if [ "${FYD_OPERATOR_PATHS_LOADED:-0}" != "1" ] || [ "${KSP_LOADED:-0}" != "1" ] || [ -z "$keystore_rel" ]; then
	echo "check-keystore-unlocked: a library could not be read — cannot tell if the keystore is unlocked" >&2
	exit 2
fi
login_home="$(fyd_login_home)" || login_home=""
if [ -z "$login_home" ]; then
	echo "check-keystore-unlocked: the login home is unknown — cannot tell if the keystore is unlocked" >&2
	exit 2
fi

if key_count="$(HOME="${login_home}/${keystore_rel}" ksp_keystore_is_unlocked)"; then
	printf 'UNLOCKED keystore=%s keys=%s\n' "$keystore_label" "$key_count"
	exit 0
fi
echo "check-keystore-unlocked: keystore is locked or unreadable — ask the operator to unlock it (not a new step: stop 4(a) unlock has not taken effect)" >&2
exit 2
