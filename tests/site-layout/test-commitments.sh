#!/usr/bin/env bash
# tests/site-layout/test-commitments.sh — 約束の値の正本と claim.* の埋め（commitments.test.mjs）。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if node --test "$here/commitments.test.mjs"; then echo "RESULT: PASS"; else echo "RESULT: FAIL"; exit 1; fi
