#!/usr/bin/env bash
# number-marks.js の試験（本文の数字と単位の切り分け。2026-12-11）。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -euo pipefail
cd "$(dirname "$0")/../.."
node --test tests/site-js/number-marks.test.mjs
