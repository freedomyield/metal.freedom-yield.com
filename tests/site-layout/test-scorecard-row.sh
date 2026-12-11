#!/usr/bin/env bash
# tests/site-layout/test-scorecard-row.sh — 表の行の骨組みは site/_includes/scorecard-row.njk の 1 つだけ（scorecard-row.test.mjs）。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if node --test "$here/scorecard-row.test.mjs"; then echo "RESULT: PASS"; else echo "RESULT: FAIL"; exit 1; fi
