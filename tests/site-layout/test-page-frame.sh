#!/usr/bin/env bash
# tests/site-layout/test-page-frame.sh — 中のページの枠の幅と見出しの段（page-frame.test.mjs）。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if node --test "$here/page-frame.test.mjs"; then echo "RESULT: PASS"; else echo "RESULT: FAIL"; exit 1; fi
