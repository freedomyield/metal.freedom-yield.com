#!/usr/bin/env bash
# tests/site-layout/test-policy-clause.sh — 条項の骨組みは site/_includes/policy-clause.njk の 1 つだけ（policy-clause.test.mjs）。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if node --test "$here/policy-clause.test.mjs"; then echo "RESULT: PASS"; else echo "RESULT: FAIL"; exit 1; fi
