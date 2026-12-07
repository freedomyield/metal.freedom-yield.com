#!/usr/bin/env bash
# tests/site-layout/test-ledger-layout.sh — 証拠の台帳の型（lane W14E。設計書 6.8）。
# Nunjucks だけで描く（Eleventy の build は走らせない）。node_modules が要る（根に symlink を置く。commit しない）。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec node --test "$here/ledger-layout.test.mjs"
