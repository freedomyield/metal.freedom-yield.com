#!/usr/bin/env bash
# tests/site-layout/test-site-layout-nav-presence.sh — 全ての HTML がナビを持つかを数で照らす（lane E3）。
# public/ を読むだけ（build は走らせない）。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec node --test "$here/nav-presence.test.mjs"
