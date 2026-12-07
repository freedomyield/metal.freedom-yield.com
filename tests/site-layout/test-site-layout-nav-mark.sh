#!/usr/bin/env bash
# tests/site-layout/test-site-layout-nav-mark.sh — 組み上がった全ページのヘッダーのロゴのマークが、正本どおり中身ごと入っているか（lane S7-W1）。
# public/ を読むだけ（build は走らせない）。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec node --test "$here/nav-mark.test.mjs"
