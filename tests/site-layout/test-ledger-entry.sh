#!/usr/bin/env bash
# tests/site-layout/test-ledger-entry.sh — 台帳の項目・章の区切りは site/_includes/ledger-entry.njk の 1 つだけ（ledger-entry.test.mjs）。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if node --test "$here/ledger-entry.test.mjs"; then echo "RESULT: PASS"; else echo "RESULT: FAIL"; exit 1; fi
