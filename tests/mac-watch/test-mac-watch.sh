#!/usr/bin/env bash
# tests/mac-watch/test-mac-watch.sh — runs the unit tests of scripts/operator-local/mac-watch.py.
# CHAIN: none. PRIME_DIRECTIVE: TESTNET-FIRST — safe. No network, no real notify, no real HOME state.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd -P)"
# -I: no user site, no cwd on the path. HOME is not used by the tests (they use temp dirs).
exec python3 -I -B "$HERE/test_mac_watch.py" -v
