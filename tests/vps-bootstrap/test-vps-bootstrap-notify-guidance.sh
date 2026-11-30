#!/usr/bin/env bash
# tests/vps-bootstrap/test-vps-bootstrap-notify-guidance.sh — scripts/vps-bootstrap.sh no longer makes a topic;
# its step 6d points at install-notify-route.sh, and every mode it names is one the installer accepts.
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. Static reading of two scripts; nothing is run on a host.
# VPS_BOOTSTRAP_OVERRIDE=<path> tries another copy of the bootstrap (the mutation net uses it).
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
BOOTSTRAP="${VPS_BOOTSTRAP_OVERRIDE:-$REPO_ROOT/scripts/vps-bootstrap.sh}"
INSTALLER="$REPO_ROOT/scripts/install-notify-route.sh"

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); echo "ok   - $1"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL - $1"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else fail "$1 (expected [$2] got [$3])"; fi; }

eq "no topic file is made or named" 0 "$(grep -c 'ntfy' "$BOOTSTRAP")"
eq "no random secret is generated for a topic" 0 "$(grep -c 'openssl rand' "$BOOTSTRAP")"
eq "the secrets mode is named" 1 "$(grep -c 'install-notify-route.sh --install-secrets' "$BOOTSTRAP")"
eq "the spool mode is named" 1 "$(grep -c 'install-notify-route.sh --install-spool' "$BOOTSTRAP")"
eq "the resend cron mode is named" 1 "$(grep -c 'install-notify-route.sh --install-flush-cron' "$BOOTSTRAP")"

named="$(grep -o 'install-notify-route.sh --[a-z-]*' "$BOOTSTRAP" | sed 's/.* //' | sort -u)"
count=0; unknown=''
for mode in $named; do
  count=$((count + 1))
  grep -qE "^[[:space:]]*(.*\|)?${mode}(\|.*)?\)" "$INSTALLER" || unknown="$unknown $mode"
done
eq "every mode the bootstrap names is a mode of the installer ($count named)" "" "${unknown# }"

echo "SUMMARY: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
