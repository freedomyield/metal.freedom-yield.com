#!/usr/bin/env bash
# tests/site-layout/test-document-entry.sh — 項目の骨組みは site/_includes/document-entry.njk の 1 つだけ（document-entry.test.mjs）。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if node --test "$here/document-entry.test.mjs"; then echo "RESULT: PASS"; else echo "RESULT: FAIL"; exit 1; fi
