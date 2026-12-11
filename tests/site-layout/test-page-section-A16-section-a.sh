#!/usr/bin/env bash
# tests/site-layout/test-page-section-A16-section-a.sh — 節の骨組みは site/_includes/page-section.njk の 1 つだけ（page-section-A16-section-a.test.mjs）。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if node --test "$here/page-section-A16-section-a.test.mjs"; then echo "RESULT: PASS"; else echo "RESULT: FAIL"; exit 1; fi
